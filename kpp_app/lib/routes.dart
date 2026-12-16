/// 哪些地址留在 App 里、哪些交给系统浏览器，通过 Google 登录的地址怎么拼，以及网页交过来的东西怎么验。
/// 照天意 App（meantobe 仓库 meantobe_app/lib/routes.dart）抄的，两边要一起改。
library;

/// 这个地址是不是驾考自己的页面（留在 App 里显示；只有这些页面能调 App 的能力）。
bool inside(Uri home, Uri u) =>
    u.scheme == home.scheme && u.host == home.host && u.port == home.port;

/// 网页自己在页面里处理的地址（不是去别的地方）。
bool inPage(Uri u) => const {'about', 'blob', 'data'}.contains(u.scheme);

/// 是不是一个 SHA-256 的十六进制写法（网页交过来的随机数摘要都是这个样子）。
bool isDigest(String s) => RegExp(r'^[0-9a-f]{64}$').hasMatch(s);

/* ---------- 通过 Google 登录 ----------
 * 在系统的登录窗口里打开 Google 的登录页，登录完 Google 跳回一个只有这个 App 认的地址，带着一次性的授权码。
 * 授权码交给网页，网页交给后端去换身份令牌（worker/app.js 的 /api/app/google）。这里只管地址怎么拼、跳回来的怎么认。
 */
const _googleSuffix = '.apps.googleusercontent.com';

/// Google 给 iOS App 的客户端编号长这样：`数字-一串小写字母数字.apps.googleusercontent.com`。不是这个样子的不认。
bool isGoogleClient(String s) =>
    RegExp(r'^[0-9]{6,20}-[a-z0-9]{16,48}\.apps\.googleusercontent\.com$')
        .hasMatch(s);

/// 登录完 Google 跳回 App 用的地址开头（Google 规定的写法：客户端编号倒过来）。后端那头是 worker/app.js 的 googleRedirect，两边要一样。
String? googleScheme(String client) => isGoogleClient(client)
    ? 'com.googleusercontent.apps.${client.substring(0, client.length - _googleSuffix.length)}'
    : null;

/// 是不是一个 SHA-256 的 base64url 写法（43 位，网页给的 PKCE 摘要是这个样子）。
bool isChallenge(String s) => RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(s);

/// 在系统的登录窗口里打开的 Google 登录页。[nonce] 是网页生成的随机数的 SHA-256（十六进制），Google 会写进身份令牌；
/// [challenge] 是另一个随机数的摘要（PKCE），换令牌时要拿原文来对；[state] 是这一次登录的记号，跳回来时原样带着。
/// 只要一个身份令牌（openid），不要姓名、邮箱。参数不像样就返回 null，不开窗口。
Uri? googleAuthUrl(
  String client,
  String nonce,
  String challenge,
  String state,
  String lang,
) {
  final scheme = googleScheme(client);
  if (scheme == null ||
      !isDigest(nonce) ||
      !isChallenge(challenge) ||
      !RegExp(r'^[a-z0-9]{16,64}$').hasMatch(state)) {
    return null;
  }
  return Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
    'client_id': client,
    'redirect_uri': '$scheme:/oauth2redirect',
    'response_type': 'code',
    'scope': 'openid',
    'code_challenge': challenge,
    'code_challenge_method': 'S256',
    'nonce': nonce,
    'state': state,
    if (RegExp(r'^[A-Za-z-]{2,8}$').hasMatch(lang)) 'hl': lang,
  });
}

/// Google 跳回来的地址（`[scheme]:/oauth2redirect?code=…&state=…`）里的授权码；记号对不上、没有码（自己取消了）的一律当没登录。
String googleCode(String scheme, String back, String state) {
  final u = Uri.tryParse(back);
  if (u == null || u.scheme != scheme || u.path != '/oauth2redirect') return '';
  if (u.queryParameters['state'] != state) return '';
  final code = u.queryParameters['code'] ?? '';
  return code.isNotEmpty && code.length <= 2000 && !code.contains(RegExp(r'\s'))
      ? code
      : '';
}

/* ---------- App 里买幸运币（Apple 内购） ----------
 * 网页说要买哪件、带哪个账号记号，这里先看像不像样，像样的才交给原生那头（ios/Runner/IAP.swift）。
 */

/// 商店里的商品编号：字母、数字、点、下划线，最长 100 位。
bool isProductId(String s) => RegExp(r'^[A-Za-z0-9._]{1,100}$').hasMatch(s);

/// 网页交过来的一串商品编号：只留像样的，去掉重复的，最多 20 个。不是列表就当没有。
List<String> iapIds(Object? v) => v is List
    ? v.whereType<String>().where(isProductId).toSet().take(20).toList()
    : const [];

/// 是不是一个 UUID（后端给的账号记号是这个样子，Apple 只收这个样子的）。
bool isUuid(String s) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(s);

/// Apple 的交易号：一串数字。
bool isTxId(String s) => RegExp(r'^[0-9]{1,40}$').hasMatch(s);
