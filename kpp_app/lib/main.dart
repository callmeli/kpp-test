/// KPP 驾考 App（iOS）。
///
/// App 里显示的就是 kpp.luckylab.cc 的网页（仓库里的 web/），网页在 App 里做不到的事由 App 补上：
///   · 登录：LuckyLab 的登录态和通行密钥都在系统浏览器里，App 打开系统的登录窗口，登录完带回一次性的码
///     （中转页是 web/public/applogin.html，发码、换令牌的接口见 worker/index.js 的「App 登录」）；
///   · 去别的网站（LuckyLab 的钱包、账号页……）：交给系统浏览器，回来时告诉网页一声，让它刷新余额；
///   · 刘海和底部横条：App 把网页放在安全区里面，四边让出来的地方是和网页一样的底色，网页不用管。
/// 网页那边的入口是 web/src/lib.ts 里的 `inApp`，靠浏览器标识里的 KppApp/<版本> 认出自己在 App 里。
library;

import 'dart:async';
import 'dart:io' show Platform;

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

/// 登录完跳回 App 用的地址前缀（luckykpp://auth?code=…），和 web/public/applogin.html 里的要一致。
const _scheme = 'luckykpp';

/// 网页的底色、字色和金色（web/src/styles.css 的 --g-main / --ink / --action）
const _bg = Color(0xFF0F0E0C);
const _ink = Color(0xFFF4EFE6);
const _gold = Color(0xFFE8C26A);

/// 界面上只有两三句话，不值得上一整套多语言：跟着系统语言显示中文 / 马来文，其余显示英文。
String _t(String zh, String en, String ms) =>
    switch (PlatformDispatcher.instance.locale.languageCode) {
      'zh' => zh,
      'ms' => ms,
      _ => en,
    };

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const KppApp());
}

class KppApp extends StatelessWidget {
  const KppApp({super.key, this.onWeb});

  /// 网页那一层建好以后告诉外面一声（装在设备上跑的测试要拿它在页面里执行脚本，见 integration_test/）。
  final ValueChanged<InAppWebViewController>? onWeb;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KPP 驾考',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: _gold,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: _bg,
      ),
      home: Shell(onWeb: onWeb),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key, this.onWeb});

  final ValueChanged<InAppWebViewController>? onWeb;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  final _home = Uri.parse(_origin);

  InAppWebViewController? _web;
  double _progress = 0;
  bool _failed = false;
  Uri? _last;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 从别的 App 回来（比如去浏览器买了幸运币）：告诉网页一声，让它刷新余额和账号状态（web/src/App.tsx 听 kpp-resume）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _web?.evaluateJavascript(
      source: "window.dispatchEvent(new Event('kpp-resume'))",
    );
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

    on(
      'kpp_info',
      (_) async => {'v': _version, 'os': Platform.operatingSystem},
    );
    on('kpp_login', (a) => _login('${a['c'] ?? ''}', '${a['lang'] ?? ''}'));
  }

  /// 在系统的登录窗口里登录 LuckyLab，返回一次性的码；没登录（自己关掉了）返回空串。
  Future<String> _login(String challenge, String lang) async {
    final url = loginUrl(_home, challenge, lang);
    if (url == null) return '';
    try {
      final back = await FlutterWebAuth2.authenticate(
        url: url.toString(),
        callbackUrlScheme: _scheme,
      );
      return codeOf(_scheme, back);
    } on PlatformException {
      return '';
    }
  }

  /* ---------- 去哪儿 ---------- */

  /// 交给系统：别的网站用系统浏览器开（LuckyLab 的登录态在那边），mailto: 这些交给对应的 App。
  Future<void> _out(Uri u) async {
    try {
      await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('open $u: $e');
    }
  }

  /// 驾考自己的页面留在 App 里，别的都交给系统。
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

  Future<void> _open(Uri url) async {
    await _web?.loadUrl(urlRequest: URLRequest(url: WebUri.uri(url)));
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _bg,
        // 键盘弹出来时不挤网页，和在浏览器里一样由网页自己滚到输入框
        resizeToAvoidBottomInset: false,
        body: Padding(
          // 让开刘海 / 灵动岛、底部横条、横屏时的两侧。用 viewPadding：键盘弹出来时它不变，网页不会跟着跳一下。
          // 网页的底栏和顶栏是不透明的同一个底色（_bg），所以让出来的这几条和网页连成一片。
          padding: MediaQuery.viewPaddingOf(context),
          child: Stack(
            children: [
              InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri.uri(_home)),
                initialSettings: InAppWebViewSettings(
                  // 接在浏览器标识的最后面（系统默认的 Mobile/15E148 后面），网页靠它认出自己在 App 里
                  applicationNameForUserAgent: 'KppApp/$_version',
                  useShouldOverrideUrlLoading: true,
                  supportMultipleWindows: false,
                  javaScriptCanOpenWindowsAutomatically: false,
                  mediaPlaybackRequiresUserGesture: true,
                  allowsInlineMediaPlayback: true,
                  // 单页应用，侧滑返回只会把页面刷掉
                  allowsBackForwardNavigationGestures: false,
                  allowsLinkPreview: false,
                  supportZoom: false,
                  disallowOverScroll: true,
                  contentInsetAdjustmentBehavior:
                      ScrollViewContentInsetAdjustmentBehavior.NEVER,
                  transparentBackground: true, // 页面出来以前露出底色，不闪白
                  isInspectable: kDebugMode,
                ),
                onWebViewCreated: (web) {
                  _web = web;
                  _handlers(web);
                  widget.onWeb?.call(web);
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
                // 网页进程被系统收走以后页面是白的，重新加载就好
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
                    setState(() {
                      _failed = false;
                      _progress = 0;
                    });
                    _open(_last ?? _home);
                  },
                ),
            ],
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
        color: _bg,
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
                    'Halaman tidak dapat dibuka. Semak sambungan anda.',
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _ink, fontSize: 16),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: onRetry,
                  style: FilledButton.styleFrom(
                    backgroundColor: _gold,
                    foregroundColor: const Color(0xFF1D1403),
                  ),
                  child: Text(_t('再试一次', 'Try again', 'Cuba lagi')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
