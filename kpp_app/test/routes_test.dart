import 'package:flutter_test/flutter_test.dart';
import 'package:kpp/routes.dart';

void main() {
  final prod = Uri.parse('https://kpp.luckylab.cc');
  final local = Uri.parse('http://localhost:8787');

  test('只有驾考自己的页面留在 App 里', () {
    expect(inside(prod, Uri.parse('https://kpp.luckylab.cc/')), isTrue);
    expect(inside(prod, Uri.parse('https://kpp.luckylab.cc/?lang=ms#exam')), isTrue);
    expect(inside(prod, Uri.parse('https://luckylab.cc/wallet')), isFalse);
    expect(inside(prod, Uri.parse('https://meantobe.luckylab.cc/')), isFalse);
    expect(inside(prod, Uri.parse('http://kpp.luckylab.cc/')), isFalse);
    expect(inside(prod, Uri.parse('https://kpp.luckylab.cc.evil.io/')), isFalse);
    expect(inside(prod, Uri.parse('https://kpp-test.luckylab.workers.dev/')), isFalse);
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

  test('随机数的摘要：64 位小写十六进制', () {
    expect(isDigest('ab' * 32), isTrue);
    expect(isDigest('AB' * 32), isFalse);
    expect(isDigest('ab' * 31), isFalse);
    expect(isDigest('${'ab' * 32} '), isFalse);
    expect(isDigest(''), isFalse);
  });

  test('通过 Google 登录：客户端编号、跳回来的地址开头', () {
    const client =
        '123456789012-abcdefghijklmnopqrstuvwxyz012345.apps.googleusercontent.com';
    expect(isGoogleClient(client), isTrue);
    expect(
      googleScheme(client),
      'com.googleusercontent.apps.123456789012-abcdefghijklmnopqrstuvwxyz012345',
    );
    for (final bad in [
      '',
      'abc',
      '123456789012-abc.apps.googleusercontent.com', // 太短
      '123456789012-ABCDEFGHIJKLMNOPQRSTUVWXYZ012345.apps.googleusercontent.com',
      '123456789012-abcdefghijklmnopqrstuvwxyz012345.apps.googleusercontent.com.evil.io',
      'x123456789012-abcdefghijklmnopqrstuvwxyz012345.apps.googleusercontent.com',
      '123456789012-abcdefghijklmnopqrstuvwxyz012345.apps.googleusercontent.com/x',
    ]) {
      expect(isGoogleClient(bad), isFalse, reason: bad);
      expect(googleScheme(bad), isNull, reason: bad);
    }
  });

  test('通过 Google 登录：登录页的地址，参数不像样就不开', () {
    const client =
        '123456789012-abcdefghijklmnopqrstuvwxyz012345.apps.googleusercontent.com';
    final nonce = 'ab' * 32, challenge = 'A1b2-_' * 7 + 'x', state = 'st' * 12;
    final u = googleAuthUrl(client, nonce, challenge, state, 'zh')!;
    expect(u.scheme, 'https');
    expect(u.host, 'accounts.google.com');
    expect(u.path, '/o/oauth2/v2/auth');
    expect(u.queryParameters, {
      'client_id': client,
      'redirect_uri': 'com.googleusercontent.apps.123456789012-abcdefghijklmnopqrstuvwxyz012345:/oauth2redirect',
      'response_type': 'code',
      'scope': 'openid',
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'nonce': nonce,
      'state': state,
      'hl': 'zh',
    });
    expect(
      googleAuthUrl(
        client,
        nonce,
        challenge,
        state,
        'zh&x=1',
      )!.queryParameters.containsKey('hl'),
      isFalse,
    );
    expect(
      googleAuthUrl('evil.example.com', nonce, challenge, state, 'zh'),
      isNull,
    );
    expect(googleAuthUrl(client, 'nope', challenge, state, 'zh'), isNull);
    expect(googleAuthUrl(client, nonce, 'too-short', state, 'zh'), isNull);
    expect(googleAuthUrl(client, nonce, '$challenge=', state, 'zh'), isNull);
    expect(googleAuthUrl(client, nonce, challenge, 'short', 'zh'), isNull);
    expect(
      googleAuthUrl(client, nonce, challenge, 'has space and CAPS 1234', 'zh'),
      isNull,
    );
  });

  test('通过 Google 登录：跳回来的授权码', () {
    const scheme =
        'com.googleusercontent.apps.123456789012-abcdefghijklmnopqrstuvwxyz012345';
    final state = 'st' * 12;
    expect(
      googleCode(
        scheme,
        '$scheme:/oauth2redirect?state=$state&code=4%2F0AbC-dEf_123&scope=openid',
        state,
      ),
      '4/0AbC-dEf_123',
    );
    // 自己取消了、Google 报错：没有码
    expect(
      googleCode(
        scheme,
        '$scheme:/oauth2redirect?state=$state&error=access_denied',
        state,
      ),
      '',
    );
    // 记号对不上（不是这一次登录）
    expect(
      googleCode(
        scheme,
        '$scheme:/oauth2redirect?state=other&code=4%2F0AbC',
        state,
      ),
      '',
    );
    expect(
      googleCode(scheme, '$scheme:/oauth2redirect?code=4%2F0AbC', state),
      '',
    );
    // 别的地址
    expect(
      googleCode(scheme, 'meantobe://auth?state=$state&code=abc', state),
      '',
    );
    expect(
      googleCode(scheme, '$scheme:/other?state=$state&code=abc', state),
      '',
    );
    expect(
      googleCode(
        scheme,
        'https://evil.example.com/oauth2redirect?state=$state&code=abc',
        state,
      ),
      '',
    );
    expect(
      googleCode(
        scheme,
        '$scheme:/oauth2redirect?state=$state&code=a%20b',
        state,
      ),
      '',
    );
    expect(
      googleCode(
        scheme,
        '$scheme:/oauth2redirect?state=$state&code=${'x' * 2001}',
        state,
      ),
      '',
    );
    expect(googleCode(scheme, 'not a url at all', state), '');
  });

  test('Apple 内购：商品编号、账号记号、交易号，不像样的不往原生那头送', () {
    expect(isProductId('cc.luckylab.kpp.coin100'), isTrue);
    expect(isProductId(''), isFalse);
    expect(isProductId('coin 100'), isFalse);
    expect(isProductId('coin/100'), isFalse);
    expect(isProductId('a' * 101), isFalse);

    expect(iapIds(['cc.luckylab.kpp.coin100', 'b', 'b', 3, null, 'x y']), [
      'cc.luckylab.kpp.coin100',
      'b',
    ]);
    expect(iapIds('cc.luckylab.kpp.coin100'), isEmpty);
    expect(iapIds(null), isEmpty);
    expect(iapIds(List.generate(30, (i) => 'p$i')).length, 20);

    expect(isUuid('7f3c2a10-9b1d-4e5f-8a6b-0c1d2e3f4a5b'), isTrue);
    expect(isUuid('7F3C2A10-9B1D-4E5F-8A6B-0C1D2E3F4A5B'), isTrue);
    expect(isUuid('7f3c2a109b1d4e5f8a6b0c1d2e3f4a5b'), isFalse);
    expect(isUuid('7f3c2a10-9b1d-4e5f-8a6b-0c1d2e3f4a5'), isFalse);
    expect(isUuid(''), isFalse);

    expect(isTxId('2000000123456789'), isTrue);
    expect(isTxId(''), isFalse);
    expect(isTxId('12a'), isFalse);
    expect(isTxId('1' * 41), isFalse);
  });
}
