/* KPP 驾考 App（kpp_app/，Flutter 写的壳）：网页在 App 里做不到的事叫 App 做，照天意 App 的做法（meantobe 仓库 public/index.html 的 appCall / LK / IAP）。
 * App 的浏览器标识里带 KppApp/<版本>，IN_APP 就是 true。登录、账号、充值都不出 App（页面在 AppSheets.tsx，后端是 worker/app.js 的 /api/app/*）：
 *   · 登录：默认邮箱 + 密码，直接问后端；下面是快捷登录——通过 Apple 登录（kpp_apple）、通过 Google 登录（kpp_google）。
 *   · 充值：Apple 内购（kpp_iap）。上架 App Store 的 App 里卖虚拟币只能这样，所以 App 里不跳去 LuckyLab 的钱包。
 * App 会不会这几样看 kpp_info 回的 apple / google / iap（安卓、老版本没有，就当不会）。 */
import { getLang } from './i18n';
import { loginUrl, walletUrl } from './lib';
import { ltHeaders } from './utils/analytics';

export const IN_APP = /\bKppApp\//.test(navigator.userAgent || '');

/** 调 App 的能力（flutter_inappwebview 的 callHandler，App 那头在 kpp_app/lib/main.dart 登记）。桥可能还没注入完，等一等（最多 5 秒） */
export const appCall = <T = any>(name: string, arg?: unknown): Promise<T> => new Promise((res, rej) => {
  let n = 0;
  (function wait() {
    const b = (window as any).flutter_inappwebview;
    if (b && b.callHandler) b.callHandler(name, arg || {}).then(res, rej);
    else if (++n > 100) rej(new Error('no_app'));
    else setTimeout(wait, 50);
  })();
});

/* ---------- 去登录 / 充值 / 账号：App 里弹 AppSheets.tsx 的弹层，网页上去 luckylab.cc ---------- */
export const sheets = { open: (_w: 'login' | 'account' | 'topup') => {} };   // AppSheets 画出来以后换成真的
export const goLogin = () => { if (IN_APP) sheets.open('login'); else location.href = loginUrl(); };
export const goAccount = () => sheets.open('account');
/** 充值：App 会内购就弹内购的档位；网页上、安卓上（不会内购）去 LuckyLab 的钱包 */
export const goTopup = async () => { if (IN_APP && (await appInfo).iap) sheets.open('topup'); else location.href = walletUrl(); };

export type AppInfo = { v?: string; os?: string; apple?: boolean; google?: boolean; iap?: boolean };
/** App 这一版会些什么：打开页面时问一次 */
export const appInfo: Promise<AppInfo> = IN_APP ? appCall<AppInfo>('kpp_info').then((i) => (i && typeof i === 'object' ? i : {}), () => ({})) : Promise.resolve({});

/** 账号中心发的邮件只有中文和英文 */
const apiLang = () => (getLang() === 'zh' ? 'zh' : 'en');
/** 调 /api/app 下的接口。连不上返回 null，出错返回 { ok: false, code } */
export async function appPost<T = any>(path: string, body: Record<string, unknown> = {}): Promise<(T & { ok: boolean; code?: string }) | null> {
  try {
    const r = await fetch('/api/app' + path, { method: 'POST', credentials: 'include', headers: { 'content-type': 'application/json', ...ltHeaders() }, body: JSON.stringify({ lang: apiLang(), ...body }) });
    return await r.json();
  } catch { return null; }
}

/** 一串随机的小写字母和数字 */
export const rnd = (n: number) => { const a = new Uint8Array(n); crypto.getRandomValues(a); return [...a].map((x) => (x % 36).toString(36)).join(''); };
/** SHA-256：默认十六进制；b64 = true 是 base64url（Google 要的那种写法） */
export async function sha(text: string, b64 = false) {
  const d = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)));
  return b64 ? btoa(String.fromCharCode(...d)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') : [...d].map((x) => x.toString(16).padStart(2, '0')).join('');
}

/** 通过 Apple 登录（link = true：给已经登录的账号绑上 Apple）。随机数 v 的摘要经 App 带给 Apple 写进身份令牌，后端拿 v 核对。
 * 返回后端的回复；自己把 Apple 的窗口关了返回 null */
export async function appleAuth(link = false) {
  const v = rnd(40), got = await appCall<{ token?: string } | null>('kpp_apple', { c: await sha(v) }).catch(() => null);
  if (!got || !got.token) return null;
  return (await appPost(link ? '/apple/link' : '/apple', { token: got.token, v })) || { ok: false };
}
/** 通过 Google 登录：另一个随机数 cv 只把摘要带给 Google，授权码要连同 cv 才换得出身份令牌（后端去换） */
export async function googleAuth(client: string) {
  const v = rnd(40), cv = rnd(64);
  const got = await appCall<{ code?: string } | null>('kpp_google', { client, c: await sha(v), cc: await sha(cv, true), lang: apiLang() }).catch(() => null);
  if (!got || !got.code) return null;
  return (await appPost('/google', { code: got.code, cv, v })) || { ok: false };
}

/* ---------- Apple 内购 ----------
 * 问后端卖哪几档（/api/app/iap/conf）→ 让 App 去商店问价钱（kpp_iap products）→ 点一档，App 拉起 Apple 的付款框（kpp_iap buy）
 * → 付完 App 交回 Apple 签了名的交易记录 → 发给后端验真、发币（/api/app/iap/apple）→ 发了币才告诉 App 这笔收尾了（kpp_iap finish）。
 * 付了钱没走完的（断网、App 被关、家长晚批准）留在 App 那头，下次打开或 App 通知时接着走完（iapSweep）。同一笔后端只发一次币。 */
export type Pack = { id: string; coins: number; price: string };
type Tx = { jws?: string; tx?: string; status?: string };
const iap = <T = any>(arg: Record<string, unknown>) => appCall<T>('kpp_iap', arg).catch(() => null as T | null);
let token = '';
/** 有得卖的档位和商店给的价钱。'err' = 没连上，'none' = 商店里还没有商品 */
export async function iapLoad(): Promise<Pack[] | 'err' | 'none'> {
  const c = await appPost<{ packs: { id: string; coins: number }[]; token: string }>('/iap/conf');
  if (!c || !c.ok || !Array.isArray(c.packs)) return 'err';
  token = c.token;
  const r = await iap<{ ok: boolean; list: { id: string; price: string }[] }>({ op: 'products', ids: c.packs.map((p) => p.id) });
  if (!r || !r.ok) return 'err';
  const got = new Map((r.list || []).map((x) => [x.id, x]));
  const packs = c.packs.filter((p) => got.has(p.id)).map((p) => ({ ...p, price: String(got.get(p.id)!.price || '') }));
  return packs.length ? packs : 'none';
}
/** 把一批交易记录交给后端；发了币（或早就发过）的告诉 App 收尾。返回 { got: 新到账多少, dup: 早就发过的几笔, lc: 现在的余额 } */
async function settle(list: Tx[] | undefined) {
  let got = 0, dup = 0; let lc: number | null = null;
  for (const t of list || []) {
    if (!t || !t.jws) continue;
    const r = await appPost<{ coins: number; lc: number; dup: boolean }>('/iap/apple', { jws: t.jws });
    if (!r) continue;   // 没连上：留着，下次再交
    if (r.ok) { if (r.dup) dup++; else got += r.coins; if (typeof r.lc === 'number') lc = r.lc; }
    // 退了款的、不是我们卖的：留着也没用，收尾。别的账号买的（wrong_account）留着，等那个账号登录时再走
    if (r.ok || r.code === 'revoked' || r.code === 'bad_product') await iap({ op: 'finish', tx: t.tx });
  }
  return { got, dup, lc };
}
let sweeping = false;
/** 把付了钱没走完的走完。返回 { got, lc } */
export async function iapSweep() {
  if (sweeping || !(await appInfo).iap) return { got: 0, dup: 0, lc: null };
  sweeping = true;
  try { const r = await iap<{ list: Tx[] }>({ op: 'pending' }); return await settle(r?.list); }
  finally { sweeping = false; }
}
/** 买一档。返回 status（ok / pending / cancelled / failed）和到账情况 */
export async function iapBuy(id: string) {
  await iapSweep();   // 上回没走完的先走完：同一件商品还有没收尾的交易时，商店不会开新的一笔
  const r = await iap<Tx>({ op: 'buy', id, token });
  const status = (r && r.status) || 'failed';
  const s = status === 'ok' ? await settle([r!]) : { got: 0, dup: 0, lc: null };
  return { status, ...s };
}
