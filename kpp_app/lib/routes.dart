/// 哪些地址留在 App 里、哪些交给系统浏览器，以及登录页的地址。
library;

/// 这个地址是不是驾考自己的页面（留在 App 里显示；只有这些页面能调 App 的能力）。
bool inside(Uri home, Uri u) =>
    u.scheme == home.scheme && u.host == home.host && u.port == home.port;

/// 网页自己在页面里处理的地址（不是去别的地方）。
bool inPage(Uri u) => const {'about', 'blob', 'data'}.contains(u.scheme);

/// 在系统的登录窗口里打开的登录页。[challenge] 是网页生成的随机数的 SHA-256（十六进制），不对就不登录。
Uri? loginUrl(Uri origin, String challenge, String lang) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(challenge)) return null;
  return origin.replace(
    path: '/applogin',
    queryParameters: {
      'c': challenge,
      if (RegExp(r'^[A-Za-z-]{2,8}$').hasMatch(lang)) 'lang': lang,
    },
  );
}

/// 登录窗口跳回来的地址（luckykpp://auth?code=…）里的一次性的码；不是这个样子的一律当没登录。
String codeOf(String scheme, String back) {
  final u = Uri.tryParse(back);
  if (u == null || u.scheme != scheme || u.host != 'auth') return '';
  final code = u.queryParameters['code'] ?? '';
  return RegExp(r'^[a-z0-9]{8,40}$').hasMatch(code) ? code : '';
}
