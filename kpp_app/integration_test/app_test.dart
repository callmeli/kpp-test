// 装在模拟器或真机上跑的测试：网页开不开得起来、网页和 App 之间这条桥、有没有让开刘海和底部横条，只有在设备上才测得出来。
//
//   flutter test integration_test -d <设备>
//   flutter test integration_test -d <设备> --dart-define=KPP_HOLD=true   # 最后停 20 秒，方便截图看版面
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kpp/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('网页开得起来，带着 App 的标识，调得到 App，并且让开了刘海和底部横条', (t) async {
    InAppWebViewController? web;
    await t.pumpWidget(KppApp(onWeb: (w) => web = w));

    // 等题库加载好（出现底部导航）、App 的桥注入完
    Object? ready;
    for (var i = 0; i < 120 && ready != true; i++) {
      await t.pump(const Duration(seconds: 1));
      ready = await web?.evaluateJavascript(
        source: "document.readyState === 'complete' && !!document.querySelector('.tabbar') && !!(window.flutter_inappwebview && window.flutter_inappwebview.callHandler)",
      );
    }
    expect(ready, isTrue, reason: '页面没加载出来');
    final w = web!;

    final at = await w.getUrl();
    debugPrint('KPP-TEST url $at');
    final ua = await w.evaluateJavascript(source: 'navigator.userAgent');
    debugPrint('KPP-TEST ua $ua');
    expect('$ua', contains('KppApp/'));
    expect('$ua', contains('Mobile/'));

    Future<dynamic> js(String body) async {
      final r = await w.callAsyncJavaScript(functionBody: body);
      expect(r?.error, isNull);
      return r?.value;
    }

    final info = await js(
      "return await window.flutter_inappwebview.callHandler('kpp_info', {});",
    );
    debugPrint('KPP-TEST kpp_info $info');
    expect(info['os'], defaultTargetPlatform.name.toLowerCase());
    expect('${info['v']}', isNotEmpty);

    // 随机数的摘要不对：不开登录窗口，直接当没登录
    final code = await js(
      "return await window.flutter_inappwebview.callHandler('kpp_login', { c: 'nope', lang: 'zh' });",
    );
    expect(code, '');

    // App 把网页放在安全区里面：网页的高 = 屏幕的高 − 上下让开的；网页自己量到的 env(safe-area-inset-*) 应该是 0（不然底栏会让两次）
    final view = t.view, r = view.devicePixelRatio;
    final top = view.viewPadding.top / r, bottom = view.viewPadding.bottom / r;
    final area = await js('''
      var d = document.createElement('div');
      d.style.cssText = 'position:fixed;left:0;top:0;width:1px;height:env(safe-area-inset-top);padding-bottom:env(safe-area-inset-bottom)';
      document.body.appendChild(d);
      var bar = document.querySelector('.tabbar').getBoundingClientRect(), head = document.querySelector('.top').getBoundingClientRect();
      var out = [d.getBoundingClientRect().height, parseFloat(getComputedStyle(d).paddingBottom) || 0, window.innerWidth, window.innerHeight, screen.width, screen.height, bar.bottom, bar.height, head.top];
      d.remove();
      return out;''');
    debugPrint(
      'KPP-TEST env top / bottom, inner w/h, screen w/h, tabbar bottom / height, header top $area (app pads top $top bottom $bottom)',
    );
    double n(int i) => (area[i] as num).toDouble();
    expect(n(0), 0, reason: '网页又量到了刘海，顶上会空两次');
    expect(n(1), 0, reason: '网页又量到了底部横条，底栏会让两次');
    expect(n(3), closeTo(n(5) - top - bottom, 1), reason: '网页没有正好放在安全区里');
    expect(n(6), closeTo(n(3), 1), reason: '底部导航没有贴着网页的底边');

    // 记一下：网页那边配合 App 登录的改动上线了没有（看登录中转页在不在；没上线时这个地址回的是首页）
    final live = await js(
      "var r = await fetch('/applogin?c=x'); return (await r.text()).indexOf('luckykpp://auth') >= 0;",
    );
    debugPrint('KPP-TEST 登录中转页 /applogin 已上线 $live');

    // 带 --dart-define=KPP_HOLD=true 跑的时候：停一会儿给外面截图看版面
    if (const bool.fromEnvironment('KPP_HOLD')) {
      debugPrint('KPP-TEST hold');
      await t.pump(const Duration(seconds: 20));
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
