import 'package:flutter_test/flutter_test.dart';
import 'package:kpp/routes.dart';

void main() {
  final prod = Uri.parse('https://kpp.luckylab.cc');
  final local = Uri.parse('http://localhost:8787');

  test('只有驾考自己的页面留在 App 里', () {
    expect(inside(prod, Uri.parse('https://kpp.luckylab.cc/')), isTrue);
    expect(
      inside(prod, Uri.parse('https://kpp.luckylab.cc/?lang=ms#exam')),
      isTrue,
    );
    expect(inside(prod, Uri.parse('https://luckylab.cc/wallet')), isFalse);
    expect(
      inside(
        prod,
        Uri.parse(
          'https://luckylab.cc/login?next=https%3A%2F%2Fkpp.luckylab.cc%2F',
        ),
      ),
      isFalse,
    );
    expect(inside(prod, Uri.parse('https://meantobe.luckylab.cc/')), isFalse);
    expect(inside(prod, Uri.parse('http://kpp.luckylab.cc/')), isFalse);
    expect(
      inside(prod, Uri.parse('https://kpp.luckylab.cc.evil.io/')),
      isFalse,
    );
    expect(
      inside(prod, Uri.parse('https://kpp.luckylab.workers.dev/')),
      isFalse,
    );
    expect(inside(prod, Uri.parse('mailto:hi@example.com')), isFalse);
    expect(inside(local, Uri.parse('http://localhost:8787/')), isTrue);
    expect(inside(local, Uri.parse('http://localhost:8788/')), isFalse);
  });

  test('页面里自己处理的地址', () {
    expect(inPage(Uri.parse('about:blank')), isTrue);
    expect(inPage(Uri.parse('blob:https://kpp.luckylab.cc/x')), isTrue);
    expect(inPage(Uri.parse('data:image/png;base64,AAAA')), isTrue);
    expect(inPage(Uri.parse('https://luckylab.cc/')), isFalse);
    expect(inPage(Uri.parse('weixin://dl/chat')), isFalse);
  });

  test('登录页地址：随机数的摘要不对就不登录', () {
    final c = 'ab' * 32;
    expect(
      loginUrl(prod, c, 'zh').toString(),
      'https://kpp.luckylab.cc/applogin?c=$c&lang=zh',
    );
    expect(loginUrl(prod, c, '"><script>').toString(), endsWith('c=$c'));
    expect(loginUrl(prod, 'xyz', 'zh'), isNull);
    expect(loginUrl(prod, '$c&next=https://evil.io', 'zh'), isNull);
    expect(
      loginUrl(local, c, 'ms').toString(),
      'http://localhost:8787/applogin?c=$c&lang=ms',
    );
  });

  test('登录窗口带回来的码', () {
    expect(
      codeOf('luckykpp', 'luckykpp://auth?code=abc123def456'),
      'abc123def456',
    );
    expect(codeOf('luckykpp', 'luckykpp://auth'), '');
    expect(codeOf('luckykpp', 'luckykpp://other?code=abc123def456'), '');
    expect(codeOf('luckykpp', 'meantobe://auth?code=abc123def456'), '');
    expect(codeOf('luckykpp', 'luckykpp://auth?code=../../etc'), '');
    expect(codeOf('luckykpp', 'luckykpp://auth?code=${'a' * 41}'), '');
    expect(codeOf('luckykpp', 'not a url'), '');
  });
}
