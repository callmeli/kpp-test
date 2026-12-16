/* KPP 驾考 App（kpp_app/，Flutter 写的壳，App 里显示的就是这个网页）的登录、账号、充值：照天意 App 的做法（meantobe 仓库 worker/lk.js 的 appIdApi）。
 *
 * 和天意不一样的地方：驾考不发自己的令牌，账号就是 LuckyLab 的登录态（Cookie lk_s，见 index.js 的 who）。
 * 所以这里登录成功时请账号中心开一个 LuckyLab 登录态（RPC 不带 session: false），把它的 Cookie 种给 App 里的网页；之后照常靠 Cookie 认人。
 * App 里的网页没有 luckylab.cc 的登录态（Cookie 在系统浏览器那边），登录页、账号、充值都在 App 里做，不跳去 luckylab.cc。
 *
 * 登录（失败是 200 + { ok: false, code }，code 见账号中心 id.js；成功 { ok: true, user, isNew }，同时 Set-Cookie）：
 *   POST /api/app/pw/login      { login（邮箱或账号名）, password, lang }
 *   POST /api/app/email/code    { email, purpose: signup | reset, lang } → { ok, ttl, wait }
 *   POST /api/app/email/signup  { email, code, password, lang }
 *   POST /api/app/email/reset   { email, code, password }
 *   POST /api/app/apple         { token, v, lang }：通过 Apple 登录。v 是网页留着的随机数，它的 SHA-256 经 App 带给 Apple 写进了令牌，这里核对
 *   POST /api/app/conf                             → { ok, google: Google 的 iOS 客户端编号，没登记就是 '' }
 *   POST /api/app/google        { code, cv, v, lang }：通过 Google 登录（拿授权码 + cv 向 Google 换身份令牌）
 * 登录以后（靠 Cookie 认人）：
 *   POST /api/app/account                          → { ok, email, pw, login, ids }
 *   POST /api/app/pw/set        { old, password, login }：设密码 / 改密码。账号中心会把这个账号的 LuckyLab 登录态全部退出，这里马上用新密码给这台手机再开一个
 *   POST /api/app/email/bind/code { email, lang } / POST /api/app/email/bind { email, code }：绑定 / 更换邮箱
 *   POST /api/app/apple/link    { token, v }：给这个账号绑上 Apple
 *   POST /api/app/logout                           → 退出这台手机（删掉这个登录态）
 *   POST /api/app/delete                           → 注销账号：整个 LuckyLab 账号删掉，驾考这边这个人的记录一起清
 *   POST /api/app/iap/conf                         → { ok, packs: [{ id, coins }], token }：App 里卖哪几档幸运币（账号中心 src/iap.js 的 IAP_SHOPS）
 *   POST /api/app/iap/apple     { jws }            → 交上 Apple 签名的交易记录，验真、发币 { ok, coins, lc, tx, dup }
 * 账号中心要认这个 App：holdem 仓库 paycenter/wrangler.jsonc 的 APPLE_AUDS 里有 cc.luckylab.kpp，src/iap.js 的 IAP_SHOPS 里有它的四档。
 */
import { lt } from './lt.js';

export const IOS_BUNDLE = 'cc.luckylab.kpp';
const GOOGLE_IOS_CLIENT = '';   // Google 的 iOS 客户端编号（公开的标识，不是密钥）。空着 = 登录页上不出 Google 按钮；也可以用 Worker 变量 GOOGLE_IOS_CLIENT
const googleRedirect = (client) => 'com.googleusercontent.apps.' + String(client).replace(/\.apps\.googleusercontent\.com$/, '') + ':/oauth2redirect';

const json = (d, s = 200, h = {}) => new Response(JSON.stringify(d), { status: s, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...h } });
async function sha(s) { const b = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)); return [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, '0')).join(''); }
const str = (x, max) => (typeof x === 'string' && x.length <= max ? x : '');

/** 删掉一个人在驾考里的记录（注销账号时）：解锁、错题、考试、打赏、晒的学费和补充；纠错记录留着题目那一半，去掉人 */
export async function wipeKppUser(db, uid) {
  const q = (sql) => db.prepare(sql).bind(uid);
  await db.batch([q('DELETE FROM unlocks WHERE uid = ?'), q('DELETE FROM wrong WHERE uid = ?'), q('DELETE FROM exams WHERE uid = ?'), q('DELETE FROM tips WHERE uid = ?'),
    q('DELETE FROM prices WHERE uid = ?'), q('DELETE FROM comments WHERE uid = ?'), q('UPDATE reports SET uid = NULL WHERE uid = ?'), q('UPDATE schools SET uid = NULL WHERE uid = ?')]);
}

/**
 * /api/app/* 的处理。pay = 账号中心（env.PAY），me = 现在登录的人（who 的结果，没登录是 null），b = 请求体（index.js 已经读过了）。
 */
export async function appApi(env, req, url, pay, me, b) {
  if (!pay) return json({ ok: false, error: 'unavailable', code: 'unavailable' }, 503);
  const db = env.DB, path = url.pathname.slice('/api/app'.length);
  b = b || {};
  const ip = req.headers.get('cf-connecting-ip') || '', ua = str(req.headers.get('user-agent') || '', 300) || '', lang = String(b.lang || '').slice(0, 8), host = url.hostname;
  const base = { ip, ua, lang, host };
  const ext = async (provider, token) => (typeof b.v === 'string' && b.v.length >= 32 && b.v.length <= 128 && typeof token === 'string' && token && token.length < 6000
    ? { provider: env.EXT_TEST_PROVIDER || provider, token, nonce: await sha(b.v), ...base } : null);
  /** 账号中心认出人了，并开了 LuckyLab 登录态（r = { ok, user, cookie, isNew }）：种 Cookie，记一笔用过驾考（注册的埋点照旧在 /api/me 第一次用驾考时记） */
  const enter = async (r, method, fail = 200) => {
    if (!r || !r.ok || !r.user) return json({ ok: false, code: (r && r.code) || 'invalid' }, fail);
    try { await pay.link(r.user.id, 'kpp'); } catch (e) { /* 只影响导流页的「玩过」 */ }
    return json({ ok: true, user: { id: r.user.id, name: r.user.name }, isNew: !!r.isNew }, 200, r.cookie ? { 'set-cookie': r.cookie } : {});
  };
  try {
    if (path === '/pw/login') return await enter(await pay.pwLogin({ login: str(b.login, 254), password: str(b.password, 200), ...base }), 'password');
    if (path === '/email/code') {
      if (b.purpose !== 'signup' && b.purpose !== 'reset') return json({ ok: false, code: 'invalid' });
      return json(await pay.emailCode({ email: str(b.email, 254), purpose: b.purpose, lang, ip }));
    }
    if (path === '/email/signup') return await enter(await pay.emailSignup({ email: str(b.email, 254), code: str(b.code, 20), password: str(b.password, 200), ...base }), 'email');
    if (path === '/email/reset') return await enter(await pay.emailReset({ email: str(b.email, 254), code: str(b.code, 20), password: str(b.password, 200), ...base }), 'email');
    if (path === '/apple') {
      const o = await ext('apple', b.token);
      if (!o) return json({ ok: false, code: 'bad_request' }, 400);
      return await enter(await pay.extSignIn(o), 'apple', 400);
    }
    const gClient = env.GOOGLE_IOS_CLIENT || GOOGLE_IOS_CLIENT;
    if (path === '/conf') return json({ ok: true, google: gClient });
    if (path === '/google') {
      if (!gClient) return json({ ok: false, code: 'not_configured' }, 400);
      let token = b.code;
      if (!env.EXT_TEST_PROVIDER) {
        if (!str(b.code, 2000) || !/^[A-Za-z0-9._~-]{43,128}$/.test(str(b.cv, 128))) return json({ ok: false, code: 'bad_request' }, 400);
        const t = await fetch('https://oauth2.googleapis.com/token', { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
          body: new URLSearchParams({ grant_type: 'authorization_code', client_id: gClient, code: b.code, code_verifier: b.cv, redirect_uri: googleRedirect(gClient) }) }).then((x) => x.json()).catch(() => null);
        if (!t || typeof t.id_token !== 'string') { console.error('google token', t && (t.error || t.error_description)); return json({ ok: false, code: 'google_exchange' }, 400); }
        token = t.id_token;
      }
      const o = await ext('google', token);
      if (!o) return json({ ok: false, code: 'bad_request' }, 400);
      return await enter(await pay.extSignIn(o), 'google', 400);
    }
    if (path === '/logout') {
      let cookie = '';
      try { cookie = await pay.logout(req.headers.get('cookie') || '', host); } catch (e) { console.error('logout', e); }
      return json({ ok: true }, 200, cookie ? { 'set-cookie': cookie } : {});
    }
    if (!me) return json({ ok: false, error: 'login', code: 'unauthorized' }, 401);
    if (path === '/account') { const a = await pay.account(me.id); return a ? json({ ok: true, ...a }) : json({ ok: false, code: 'no_account' }, 400); }
    if (path === '/pw/set') {
      const r = await pay.pwSet(me.id, { password: str(b.password, 200), old: str(b.old, 200), login: str(b.login, 60) });
      if (!r.ok) return json({ ok: false, code: r.code || 'invalid' });
      // 改了密码，账号中心把这个账号的登录态全退了（包括这台手机的）：用新密码马上再开一个，这台手机不用重新登录
      const a = await pay.account(me.id), login = (a && (a.email || a.login)) || r.login || '';
      const again = login ? await pay.pwLogin({ login, password: str(b.password, 200), ...base }) : null;
      return json({ ok: true, relogin: !(again && again.ok) }, 200, again && again.ok && again.cookie ? { 'set-cookie': again.cookie } : {});
    }
    if (path === '/email/bind/code') return json(await pay.emailCode({ email: str(b.email, 254), purpose: 'bind', uid: me.id, lang, ip }));
    if (path === '/email/bind') { const r = await pay.emailBind(me.id, { email: str(b.email, 254), code: str(b.code, 20), ip }); return json(r.ok ? { ok: true, email: r.email } : { ok: false, code: r.code || 'invalid' }); }
    if (path === '/apple/link') {
      const o = await ext('apple', b.token);
      if (!o) return json({ ok: false, code: 'bad_request' }, 400);
      const r = await pay.extLink(me.id, o);
      return json(r.ok ? { ok: true } : { ok: false, code: r.code || 'invalid' }, r.ok ? 200 : 400);
    }
    if (path === '/delete') {
      let r = null;
      try { r = await pay.deleteAccount(me.id); } catch (e) { console.error('lk delete', e); }
      if (!r || !(r.ok || r.code === 'no_user')) return json({ ok: false, code: 'account_center' }, 502);
      await wipeKppUser(db, me.id);
      let cookie = '';
      try { cookie = await pay.logout(req.headers.get('cookie') || '', host); } catch (e) { /* 账号已经没了，登录态跟着作废 */ }
      return json({ ok: true }, 200, cookie ? { 'set-cookie': cookie } : {});
    }
    if (path === '/iap/conf') { const c = await pay.iapConf(me.id, IOS_BUNDLE); return json(c ? { ok: true, packs: c.packs, token: c.token } : { ok: false, code: 'not_configured' }); }
    if (path === '/iap/apple') {
      const r = await pay.iapApple(me.id, { jws: str(b.jws, 20000) });
      if (r.ok && !r.dup && r.env === 'Production') lt('pay_success', me.id, { method: 'apple', pack: r.product, coins: r.coins, order_id: 'apple:' + r.tx, amount: r.currency === 'USD' && r.price > 0 ? r.price / 1000 : r.coins / 100, currency: r.currency || null, price: r.price });
      return json(r.ok ? { ok: true, coins: r.coins, lc: r.lc, tx: r.tx, dup: r.dup } : { ok: false, code: r.code || 'invalid' });
    }
  } catch (e) { console.error('app', e); return json({ ok: false, code: 'unavailable' }, 502); }
  return json({ ok: false, code: 'not_found' }, 404);
}
