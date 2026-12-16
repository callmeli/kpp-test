/// KPP 驾考 App（iOS / 安卓）。
///
/// App 里显示的就是 kpp.luckylab.cc 的网页（仓库里的 web/），网页在 App 里做不到的事由 App 补上，做法照天意 App（meantobe 仓库 meantobe_app/）：
///   · 登录：全在 App 里，不跳去 luckylab.cc。登录页是网页自己的（默认邮箱 + 密码，直接问后端，见 worker/app.js），App 帮两种快捷登录：
///     「通过 Apple 登录」弹系统的 Apple 登录（[_appleSignIn]），「通过 Google 登录」在系统的登录窗口里开 Google 的登录页（[_googleSignIn]）；
///   · 买幸运币：上架 App Store 的 App 里卖虚拟币只能走 Apple 的内购（[_iapCall]，原生那头是 ios/Runner/IAP.swift）；
///   · 去别的网站：交给系统浏览器。
/// 网页那边的入口是 web/src/native.ts 的 IN_APP，靠浏览器标识里的 KppApp/<版本> 认出自己在 App 里。
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'routes.dart';

/// 驾考的地址。本地调试：flutter run --dart-define=KPP_ORIGIN=http://localhost:8787
const _origin = String.fromEnvironment(
  'KPP_ORIGIN',
  defaultValue: 'https://kpp.luckylab.cc',
);
const _version = '1.0.0';

/// 通到原生那边、弹「通过 Apple 登录」的通道（ios/Runner/AppleSignIn.swift，和天意 App 同一份）。
const _apple = MethodChannel('cc.luckylab.kpp/apple');

/// 通到原生那边、做 Apple 内购（App 里买幸运币）的通道（ios/Runner/IAP.swift）。
const _iap = MethodChannel('cc.luckylab.kpp/iap');

/// 网页的底色和金色（web/src/styles.css 的 --g-main / --action）
const _ink = Color(0xFF0F0E0C);
const _gold = Color(0xFFE8C26A);

/// 界面上只有两三句话，不值得上一整套多语言：中文系统显示中文，其余显示英文。
String _t(String zh, String en) =>
    PlatformDispatcher.instance.locale.languageCode == 'zh' ? zh : en;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const KppApp());
}

class KppApp extends StatelessWidget {
  const KppApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KPP',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: _gold,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: _ink,
      ),
      home: const Shell(),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  final _home = Uri.parse(_origin);

  InAppWebViewController? _web;
  double _progress = 0;
  bool _failed = false;
  Uri? _last;

  /// 安卓上网页的渲染进程没了（崩了，或者内存紧张被系统收走）：这一层网页不能再用，得整个重建。
  bool _dead = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Apple 那边有后到的交易（付款框关了以后才批准的、断网后补上的）：告诉网页一声，让它去走完
    _iap.setMethodCallHandler((call) async {
      if (call.method == 'updated') {
        _web?.evaluateJavascript(
          source: 'window.kppIapUpdate && window.kppIapUpdate()',
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /* ---------- 网页能调的能力 ---------- */

  void _handlers(InAppWebViewController web) {
    void on(String name, Future<dynamic> Function(Map<String, dynamic> a) fn) {
      web.addJavaScriptHandler(
        handlerName: name,
        callback: (args) async {
          final at = await web.getUrl();
          if (at == null || !inside(_home, at)) return null; // 只给驾考自己的页面用
          final a = args.isNotEmpty && args.first is Map
              ? Map<String, dynamic>.from(args.first as Map)
              : <String, dynamic>{};
          try {
            return await fn(a);
          } catch (e) {
            debugPrint('$name: $e');
            return null;
          }
        },
      );
    }

    // apple / google：这一版能不能「通过 Apple 登录」「通过 Google 登录」（网页据此决定出不出那两个按钮）
    // iap：这一版能不能在 App 里买幸运币（Apple 内购；没有的话网页去 LuckyLab 的钱包）
    on(
      'kpp_info',
      (_) async => {
        'v': _version,
        'os': Platform.operatingSystem,
        'apple': Platform.isIOS,
        'google': Platform.isIOS,
        'iap': Platform.isIOS,
      },
    );
    on('kpp_apple', (a) => _appleSignIn('${a['c'] ?? ''}'));
    on(
      'kpp_google',
      (a) => _googleSignIn(
        '${a['client'] ?? ''}',
        '${a['c'] ?? ''}',
        '${a['cc'] ?? ''}',
        '${a['lang'] ?? ''}',
      ),
    );
    on('kpp_iap', _iapCall);
  }

  /// 弹系统的「通过 Apple 登录」，返回 { token: Apple 发的身份令牌 }；自己关掉了、没成，都返回 null。
  /// [nonce] 是网页生成的随机数的 SHA-256，带给 Apple 写进令牌里，后端拿它核对。
  Future<Map<String, String>?> _appleSignIn(String nonce) async {
    if (!Platform.isIOS || !isDigest(nonce)) return null;
    try {
      final r = await _apple.invokeMapMethod<String, String>('signIn', {
        'nonce': nonce,
      });
      final token = r?['token'] ?? '';
      return token.isEmpty ? null : {'token': token};
    } on PlatformException catch (e) {
      debugPrint('apple: ${e.code} ${e.message}');
      return null;
    }
  }

  /// 在系统的登录窗口里打开 Google 的登录页，返回 { code: Google 给的一次性授权码 }；自己关掉了、参数不像样，都返回 null。
  /// [client] 是 Google 那边登记的 iOS 客户端编号（网页从后端问来的），[nonce]、[challenge] 见 routes.dart 的 googleAuthUrl。
  Future<Map<String, String>?> _googleSignIn(
    String client,
    String nonce,
    String challenge,
    String lang,
  ) async {
    final scheme = googleScheme(client), state = _nonce(24);
    final url = googleAuthUrl(client, nonce, challenge, state, lang);
    if (scheme == null || url == null) return null;
    try {
      final back = await FlutterWebAuth2.authenticate(
        url: url.toString(),
        callbackUrlScheme: scheme,
      );
      final code = googleCode(scheme, back, state);
      return code.isEmpty ? null : {'code': code};
    } on PlatformException {
      return null;
    }
  }

  /// 一串随机的小写字母和数字
  static String _nonce(int n) {
    final r = Random.secure();
    return List.generate(
      n,
      (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[r.nextInt(36)],
    ).join();
  }

  /// App 里买幸运币：Apple 内购（原生那头见 ios/Runner/IAP.swift，发币在后端）。网页用 op 说要做什么：
  ///   products { ids }   商店里现在买得到哪些、各多少钱 → { ok, list: [{ id, price, title }] }
  ///   buy { id, token }  拉起 Apple 的付款框 → { status: ok | pending | cancelled | none | failed }，ok 时另带 jws（Apple 签名的交易记录）、tx（交易号）
  ///   pending            付了钱还没收尾的 → { ok, list: [{ jws, tx, id }] }
  ///   finish { tx }      后端发完币了，把这笔收尾 → { ok }
  /// 这里不验交易、不发币：交易记录原样交给网页，网页发给后端。和天意 App 的 mt_iap 一样。
  Future<Map<String, dynamic>?> _iapCall(Map<String, dynamic> a) async {
    if (!Platform.isIOS) return null;
    final op = '${a['op'] ?? ''}';
    try {
      switch (op) {
        case 'products':
          final ids = iapIds(a['ids']);
          if (ids.isEmpty) return {'ok': true, 'list': <Object>[]};
          final list = await _iap.invokeListMethod<Object?>('products', {
            'ids': ids,
          });
          return {'ok': true, 'list': list ?? <Object>[]};
        case 'buy':
          final id = '${a['id'] ?? ''}', token = '${a['token'] ?? ''}';
          if (!isProductId(id) || !isUuid(token)) return {'status': 'failed'};
          final r = await _iap.invokeMapMethod<String, dynamic>('buy', {
            'id': id,
            'token': token,
          });
          return r ?? {'status': 'failed'};
        case 'pending':
          final list = await _iap.invokeListMethod<Object?>('pending');
          return {'ok': true, 'list': list ?? <Object>[]};
        case 'finish':
          final tx = '${a['tx'] ?? ''}';
          if (!isTxId(tx)) return {'ok': false};
          return {
            'ok': await _iap.invokeMethod<bool>('finish', {'tx': tx}) ?? false,
          };
      }
    } on PlatformException catch (e) {
      debugPrint('iap $op: ${e.code} ${e.message}');
      return op == 'buy' ? {'status': 'failed'} : {'ok': false};
    }
    return null;
  }

  /* ---------- 去哪儿 ---------- */

  /// 驾考自己的页面留在 App 里；别的网站和 mailto: 这些交给系统。
  Future<NavigationActionPolicy> _route(
    InAppWebViewController web,
    NavigationAction action,
  ) async {
    final u = action.request.url;
    if (u == null || !action.isForMainFrame) {
      return NavigationActionPolicy.ALLOW;
    }
    if (inPage(u) || inside(_home, u)) return NavigationActionPolicy.ALLOW;
    unawaited(_out(u));
    return NavigationActionPolicy.CANCEL;
  }

  Future<void> _out(Uri u) async {
    try {
      await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('open $u: $e');
    }
  }

  /// 返回（安卓的返回键 / 手势）：网页里开着弹层就先关掉它；关不掉就退出 App（单页应用，没有上一页可回）。
  Future<void> _goBack() async {
    final web = _web;
    if (web == null || _failed) return SystemNavigator.pop();
    final closed = await web.evaluateJavascript(source: _closeOverlay);
    if (closed == true) return;
    return SystemNavigator.pop();
  }

  Future<void> _open(Uri url) async {
    await _web?.loadUrl(urlRequest: URLRequest(url: WebUri.uri(url)));
  }

  /// 网页的弹层都听 Esc：发一个 Esc，看有没有东西真的关掉了。
  static const _closeOverlay = '''
(function () {
  var n = document.querySelectorAll('.mask').length;
  if (!n) return false;
  document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
  window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
  return document.querySelectorAll('.mask').length < n;
})()''';

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: _ink,
        systemNavigationBarColor: _ink,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _goBack();
        },
        child: Scaffold(
          backgroundColor: _ink,
          body: SafeArea(
            child: Stack(
              children: [
                if (!_dead)
                  InAppWebView(
                    key: ValueKey(_generation),
                    initialUrlRequest: URLRequest(
                      url: WebUri.uri(
                        _generation == 0 ? _home : _last ?? _home,
                      ),
                    ),
                    initialSettings: InAppWebViewSettings(
                      // iOS 上这一项会顶掉默认的 Mobile/15E148，所以一起写上
                      applicationNameForUserAgent: Platform.isIOS
                          ? 'Mobile/15E148 KppApp/$_version'
                          : 'KppApp/$_version',
                      useShouldOverrideUrlLoading: true,
                      supportMultipleWindows: false,
                      javaScriptCanOpenWindowsAutomatically: false,
                      mediaPlaybackRequiresUserGesture: true,
                      allowsInlineMediaPlayback: true,
                      allowsBackForwardNavigationGestures: false, // 单页应用，侧滑返回只会把页面刷掉
                      allowsLinkPreview: false,
                      supportZoom: false,
                      geolocationEnabled: false,
                      transparentBackground: true, // 页面出来以前露出底色，不闪白
                      isInspectable: kDebugMode,
                    ),
                    onWebViewCreated: (web) {
                      _web = web;
                      _handlers(web);
                    },
                    shouldOverrideUrlLoading: _route,
                    // 要开新窗口的链接（target="_blank"）：App 里只有一个窗口，自己的页面就地打开，别的交给系统
                    onCreateWindow: (web, action) async {
                      final u = action.request.url;
                      if (u != null) {
                        unawaited(inside(_home, u) ? _open(u) : _out(u));
                      }
                      return false;
                    },
                    onLoadStart: (web, url) {
                      if (url != null && inside(_home, url)) _last = url;
                    },
                    onProgressChanged: (web, p) {
                      setState(() => _progress = p / 100);
                    },
                    onReceivedError: (web, request, error) {
                      if (request.isForMainFrame != true) return;
                      if (error.type == WebResourceErrorType.CANCELLED) return;
                      setState(() => _failed = true);
                    },
                    // 安卓：不接这个的话，渲染进程一没，整个 App 会跟着被系统杀掉
                    onRenderProcessGone: (web, detail) {
                      _web = null;
                      setState(() {
                        _dead = true;
                        _failed = true;
                      });
                    },
                    // iOS：网页进程被系统收走以后页面是白的，重新加载就好
                    onWebContentProcessDidTerminate: (web) => web.reload(),
                  ),
                if (_progress < 1 && !_failed)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(
                      value: _progress,
                      minHeight: 2,
                      color: _gold,
                      backgroundColor: Colors.transparent,
                    ),
                  ),
                if (_failed)
                  _Offline(
                    onRetry: () {
                      final rebuild = _dead;
                      setState(() {
                        _failed = false;
                        _progress = 0;
                        if (rebuild) {
                          _dead = false;
                          _generation++; // 换一层新的网页，从上次的地址接着开
                        }
                      });
                      if (!rebuild) _open(_last ?? _home);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 页面打不开（没网、服务器连不上）时盖住整个页面。
class _Offline extends StatelessWidget {
  const _Offline({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ColoredBox(
        color: _ink,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off, size: 44, color: _gold),
                const SizedBox(height: 16),
                Text(
                  _t(
                    '页面没打开，看看网络是不是通的',
                    "Couldn't load the page. Check your connection.",
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFF4EFE6),
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: onRetry,
                  style: FilledButton.styleFrom(
                    backgroundColor: _gold,
                    foregroundColor: _ink,
                  ),
                  child: Text(_t('再试一次', 'Try again')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
