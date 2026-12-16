/* KPP 驾考 App 里的登录页、账号、充值（三个底部弹层）。只在 App 里用（native.ts 的 IN_APP）；网页上登录、账号、钱包还是去 luckylab.cc。
 * 别处用 native.ts 的 goLogin() / goAccount() / goTopup() 打开（网页上这几个是去 luckylab.cc），弹层本身由 App.tsx 里的 <AppSheets /> 画。 */
import { useEffect, useState } from 'react';
import { t } from './i18n';
import { appInfo, appleAuth, appPost, googleAuth, iapBuy, iapLoad, iapSweep, Pack, sheets } from './native';
import { CoinIcon, confirmBox, Sheet, toast, useApp } from './ui';

type Which = '' | 'login' | 'account' | 'topup' | 'pw' | 'mail';

/** 账号中心回的错误码 → 给人看的话（文案在 i18n.ts 的 e_*） */
const ERRS = ['bad_login', 'too_many', 'bad_password', 'bad_email', 'bad_code', 'email_taken', 'wait', 'mail_off', 'mail_failed', 'bad_old', 'bad_login_name', 'login_taken', 'same_email', 'ident_taken'];
const authErr = (code?: string) => toast(t(code && ERRS.includes(code) ? 'e_' + code : 'e_other'));
const isMail = (s: string) => /^\S+@\S+\.\S+$/.test(s);

/** 「发送验证码」按钮：发完倒数，倒数完才能再发 */
function useSend(send: (email: string) => Promise<{ ok: boolean; code?: string; wait?: number } | null>) {
  const [wait, setWait] = useState(0), [busy, setBusy] = useState(false);
  useEffect(() => { if (wait <= 0) return; const tm = setTimeout(() => setWait((w) => w - 1), 1000); return () => clearTimeout(tm); }, [wait]);
  const go = async (email: string) => {
    if (busy || wait > 0) return;
    if (!isMail(email)) return authErr('bad_email');
    setBusy(true); const r = await send(email); setBusy(false);
    if (r && r.ok) toast(t('codeSent')); else authErr(r?.code);
    if (r && (r.ok || r.code === 'wait')) setWait(r.wait || 60);
  };
  return { go, label: wait > 0 ? t('resendIn', { n: wait }) : t('sendCode'), disabled: busy || wait > 0 };
}

export function AppSheets() {
  const [w, setW] = useState<Which>('');
  useEffect(() => { sheets.open = setW; }, []);
  const close = () => setW('');
  return (
    <>
      <LoginSheet open={w === 'login'} onClose={close} />
      <AccountSheet open={w === 'account'} onClose={close} go={setW} />
      <PwSheet open={w === 'pw'} onClose={() => setW('account')} />
      <MailSheet open={w === 'mail'} onClose={() => setW('account')} />
      <TopupSheet open={w === 'topup'} onClose={close} />
    </>
  );
}

/* ---------- 登录页：邮箱 + 密码（登录 / 用邮箱注册 / 忘记密码），下面是快捷登录 ---------- */
function LoginSheet({ open, onClose }: { open: boolean; onClose: () => void }) {
  const { refresh } = useApp();
  const [mode, setMode] = useState<'in' | 'up' | 're'>('in');
  const [email, setEmail] = useState(''), [pw, setPw] = useState(''), [pw2, setPw2] = useState(''), [code, setCode] = useState('');
  const [busy, setBusy] = useState(false), [quick, setQuick] = useState({ apple: false, google: '' });
  const send = useSend((e) => appPost('/email/code', { email: e, purpose: mode === 're' ? 'reset' : 'signup' }));
  useEffect(() => {
    if (!open) return;
    appInfo.then(async (i) => {
      const google = i.google ? ((await appPost<{ google: string }>('/conf'))?.google || '') : '';   // Google 还要后端登记了客户端编号才出
      setQuick({ apple: !!i.apple, google });
    });
  }, [open]);
  const done = async () => { onClose(); setPw(''); setPw2(''); setCode(''); await refresh(); toast(t('signedIn')); };
  const submit = async () => {
    if (busy) return;
    if (!email.trim() || !pw) return toast(t('needMailPw'));
    if (mode !== 'in') {
      if (!isMail(email.trim())) return authErr('bad_email');
      if (pw.length < 8) return authErr('bad_password');
      if (pw !== pw2) return toast(t('pwMismatch'));
      if (!code.trim()) return toast(t('needCode'));
    }
    setBusy(true);
    try {
      const r = mode === 'in' ? await appPost('/pw/login', { login: email.trim(), password: pw })
        : await appPost(mode === 'up' ? '/email/signup' : '/email/reset', { email: email.trim(), code: code.trim(), password: pw });
      if (r && r.ok) return await done();
      authErr(r?.code);
    } finally { setBusy(false); }
  };
  const viaQuick = async (fn: () => Promise<{ ok: boolean } | null>) => {
    if (busy) return; setBusy(true);
    try { const r = await fn(); if (!r) return; if (r.ok) return await done(); toast(t('e_signin')); }
    finally { setBusy(false); }
  };
  const anyQuick = quick.apple || !!quick.google;
  return (
    <Sheet open={open} onClose={onClose} title={t('login')}>
      <p className="muted sheet-sub">{t('lkOne')}</p>
      <form className="auth" noValidate onSubmit={(e) => { e.preventDefault(); submit(); }}>
        <input className="input" type="email" name="username" inputMode="email" autoComplete="username" autoCapitalize="off" spellCheck={false} maxLength={254} placeholder={t('email')} value={email} onChange={(e) => setEmail(e.target.value)} />
        {mode !== 'in' && (
          <div className="auth-code">
            <input className="input" inputMode="numeric" autoComplete="one-time-code" maxLength={8} placeholder={t('code')} value={code} onChange={(e) => setCode(e.target.value)} />
            <button type="button" className="btn sm" disabled={send.disabled} onClick={() => send.go(email.trim())}>{send.label}</button>
          </div>
        )}
        <input className="input" type="password" name="password" autoComplete={mode === 'in' ? 'current-password' : 'new-password'} maxLength={72} placeholder={t(mode === 're' ? 'newPw8' : mode === 'up' ? 'pw8' : 'password')} value={pw} onChange={(e) => setPw(e.target.value)} />
        {mode !== 'in' && <input className="input" type="password" autoComplete="new-password" maxLength={72} placeholder={t('pwAgain')} value={pw2} onChange={(e) => setPw2(e.target.value)} />}
        <button className="btn primary block" disabled={busy}>{t(mode === 're' ? 'resetPw' : mode === 'up' ? 'signUp' : 'login')}</button>
        <div className="auth-links">
          {mode === 'in' ? <button type="button" className="link" onClick={() => setMode('re')}>{t('forgotPw')}</button> : <span />}
          <button type="button" className="link" onClick={() => setMode(mode === 'in' ? 'up' : 'in')}>{t(mode === 'in' ? 'createAcct' : 'haveAcct')}</button>
        </div>
      </form>
      {mode !== 're' && anyQuick && (
        <>
          <div className="auth-or"><span>{t('orWith')}</span></div>
          <div className={'auth-quick' + (quick.apple && quick.google ? ' two' : '')}>
            {quick.apple && <button className="btn apple" disabled={busy} onClick={() => viaQuick(() => appleAuth())}>{''} {t('withApple')}</button>}
            {quick.google && <button className="btn" disabled={busy} onClick={() => viaQuick(() => googleAuth(quick.google))}>{t('withGoogle')}</button>}
          </div>
        </>
      )}
    </Sheet>
  );
}

/* ---------- 账号：邮箱、密码、Apple 在这里绑定和修改；退出登录；注销账号 ---------- */
type Acct = { email: string; pw: boolean; login: string; ids: string[] };
let acctCache: Acct | null = null;
function AccountSheet({ open, onClose, go }: { open: boolean; onClose: () => void; go: (w: Which) => void }) {
  const { me, refresh } = useApp();
  const [a, setA] = useState<Acct | null | false>(acctCache);
  const [apple, setApple] = useState(false);
  useEffect(() => {
    if (!open) return;
    appInfo.then((i) => setApple(!!i.apple));
    appPost<Acct>('/account').then((r) => { const v = r && r.ok ? { email: r.email || '', pw: !!r.pw, login: r.login || '', ids: r.ids || [] } : false; acctCache = v || null; setA(v); });
  }, [open]);
  const signOut = async () => {
    // 这个账号在 App 里没有别的登回来的办法时先问一句
    if (a && !a.pw && !a.email && !a.ids.length && !(await confirmBox(t('noWayBack'), t('logout'), true))) return;
    await appPost('/logout'); acctCache = null; onClose(); await refresh();
  };
  const del = async () => {
    if (!(await confirmBox(t('deleteAsk'), t('deleteOk'), true))) return;
    const r = await appPost('/delete');
    if (!r || !r.ok) return toast(t('e_later'));
    acctCache = null; onClose();
    try { Object.keys(localStorage).filter((k) => k.startsWith('kpp_') && k !== 'kpp_set' && k !== 'kpp_bank').forEach((k) => localStorage.removeItem(k)); } catch { /* 存不了就算了 */ }
    await refresh(); toast(t('deleted'));
  };
  const linkApple = async () => {
    const r = await appleAuth(true);
    if (r && r.ok) { if (a && !a.ids.includes('apple')) setA({ ...a, ids: [...a.ids, 'apple'] }); toast(t('appleLinked')); }
    else if (r) authErr(r.code === 'ident_taken' ? 'ident_taken' : '');
  };
  const row = (name: string, state: string, label: string, fn?: () => void) => (
    <div className="acct-row"><span><small>{name}</small>{state}</span>{fn && <button className="btn sm" onClick={fn}>{label}</button>}</div>
  );
  return (
    <Sheet open={open} onClose={onClose} title={me?.user?.name || t('account')}>
      <p className="muted sheet-sub">{t('lkOne')}</p>
      {a === null ? <p className="muted">{t('loadingShort')}</p> : a && (
        <div className="acct">
          {row(t('email'), a.email || t('notAdded'), t(a.email ? 'change' : 'add'), () => go('mail'))}
          {row(t('password'), a.pw ? t('isSet') + (a.login ? ' · ' + t('loginName', { n: a.login }) : '') : t('notSet'), t(a.pw ? 'change' : 'set'), () => go('pw'))}
          {apple && row('Apple', t(a.ids.includes('apple') ? 'linked' : 'notLinked'), t('add'), a.ids.includes('apple') ? undefined : linkApple)}
        </div>
      )}
      <button className="btn block" onClick={signOut}>{t('logout')}</button>
      <button className="link danger center block acct-del" onClick={del}>{t('deleteAcct')}</button>
    </Sheet>
  );
}

/** 设密码 / 改密码。设过的要给原来的；没设过也没邮箱的（只通过 Apple 登录的）要定一个登录名 */
function PwSheet({ open, onClose }: { open: boolean; onClose: () => void }) {
  const a = acctCache, needName = !!a && !a.pw && !a.email && !a.login;
  const [old, setOld] = useState(''), [name, setName] = useState(''), [pw, setPw] = useState(''), [pw2, setPw2] = useState(''), [busy, setBusy] = useState(false);
  const save = async () => {
    if (pw.length < 8) return authErr('bad_password');
    if (pw !== pw2) return toast(t('pwMismatch'));
    if (a?.pw && !old) return toast(t('needOldPw'));
    if (needName && !name.trim()) return toast(t('needLoginName'));
    setBusy(true);
    const r = await appPost<{ relogin: boolean }>('/pw/set', { old, password: pw, login: name.trim().toLowerCase() });
    setBusy(false);
    if (!r || !r.ok) return authErr(r?.code);
    toast(t(a?.pw ? 'pwChanged' : 'pwSet'));
    setOld(''); setPw(''); setPw2('');
    onClose();
  };
  return (
    <Sheet open={open} onClose={onClose} title={t(a?.pw ? 'changePw' : 'setPw')}>
      {needName && <p className="muted sheet-sub">{t('needNameHint')}</p>}
      <div className="auth">
        {needName && <input className="input" autoComplete="username" autoCapitalize="off" spellCheck={false} maxLength={40} placeholder={t('loginNamePh')} value={name} onChange={(e) => setName(e.target.value)} />}
        {a?.pw && <input className="input" type="password" autoComplete="current-password" maxLength={72} placeholder={t('oldPw')} value={old} onChange={(e) => setOld(e.target.value)} />}
        <input className="input" type="password" autoComplete="new-password" maxLength={72} placeholder={t('newPw8')} value={pw} onChange={(e) => setPw(e.target.value)} />
        <input className="input" type="password" autoComplete="new-password" maxLength={72} placeholder={t('pwAgain')} value={pw2} onChange={(e) => setPw2(e.target.value)} />
        <div className="btn-row"><button className="btn" onClick={onClose}>{t('cancel')}</button><button className="btn primary" disabled={busy} onClick={save}>{t('save')}</button></div>
      </div>
    </Sheet>
  );
}

/** 绑定 / 更换邮箱：验证码发到新邮箱 */
function MailSheet({ open, onClose }: { open: boolean; onClose: () => void }) {
  const [email, setEmail] = useState(''), [code, setCode] = useState(''), [busy, setBusy] = useState(false);
  const send = useSend((e) => appPost('/email/bind/code', { email: e }));
  const save = async () => {
    if (!isMail(email.trim())) return authErr('bad_email');
    if (!code.trim()) return toast(t('needCode'));
    setBusy(true); const r = await appPost('/email/bind', { email: email.trim(), code: code.trim() }); setBusy(false);
    if (!r || !r.ok) return authErr(r?.code);
    toast(t('mailBound')); setCode(''); onClose();
  };
  return (
    <Sheet open={open} onClose={onClose} title={t(acctCache?.email ? 'changeMail' : 'addMail')}>
      <p className="muted sheet-sub">{t('mailHint')}</p>
      <div className="auth">
        <input className="input" type="email" inputMode="email" autoComplete="email" autoCapitalize="off" spellCheck={false} maxLength={254} placeholder={t('newEmail')} value={email} onChange={(e) => setEmail(e.target.value)} />
        <div className="auth-code">
          <input className="input" inputMode="numeric" autoComplete="one-time-code" maxLength={8} placeholder={t('code')} value={code} onChange={(e) => setCode(e.target.value)} />
          <button type="button" className="btn sm" disabled={send.disabled} onClick={() => send.go(email.trim())}>{send.label}</button>
        </div>
        <div className="btn-row"><button className="btn" onClick={onClose}>{t('cancel')}</button><button className="btn primary" disabled={busy} onClick={save}>{t('save')}</button></div>
      </div>
    </Sheet>
  );
}

/* ---------- 充值：Apple 内购的四档 ---------- */
function TopupSheet({ open, onClose }: { open: boolean; onClose: () => void }) {
  const { me, setCoins, refresh } = useApp();
  const [packs, setPacks] = useState<Pack[] | 'load' | 'err' | 'none'>('load'), [busy, setBusy] = useState('');
  const load = () => { setPacks('load'); iapLoad().then(setPacks); };
  useEffect(() => { if (open) load(); }, [open]);
  const buy = async (id: string) => {
    if (busy) return; setBusy(id);
    const r = await iapBuy(id); setBusy('');
    if (r.lc !== null) setCoins(r.lc);
    if (r.status === 'ok' && r.got) { toast(t('topupOk', { n: r.got })); refresh(); }
    else if (r.status === 'ok' && r.dup) toast(t('iapDup'));
    else if (r.status === 'ok') toast(t('iapLater'));
    else if (r.status === 'pending') toast(t('iapPending'));
    else if (r.status !== 'cancelled') toast(t('iapFail'));
  };
  return (
    <Sheet open={open} onClose={onClose} title={t('topUp')}>
      <p className="muted sheet-sub">{t('iapIntro', { n: me?.coins ?? 0 })}</p>
      {packs === 'load' ? <p className="muted">{t('loadingShort')}</p>
        : packs === 'none' ? <p className="muted">{t('iapNone')}</p>
        : packs === 'err' ? <><p className="muted">{t('iapErr')}</p><button className="btn block" onClick={load}>{t('retry')}</button></>
        : (
          <div className="packs">
            {packs.map((p) => (
              <button key={p.id} className={'btn block' + (busy === p.id ? ' primary' : '')} disabled={!!busy} onClick={() => buy(p.id)}>
                <span><CoinIcon size={18} /> {p.coins}</span><b>{busy === p.id ? t('paying') : p.price}</b>
              </button>
            ))}
          </div>
        )}
    </Sheet>
  );
}

/** App 里：打开时和回到 App 时把付了钱没走完的内购走完；App 那头有新的交易时（window.kppIapUpdate）也走一遍 */
export function useIapSweep() {
  const { me, setCoins } = useApp();
  useEffect(() => {
    if (!me?.user) return;
    const run = async () => { const r = await iapSweep(); if (r.lc !== null) setCoins(r.lc); if (r.got) toast(t('iapGot', { n: r.got })); };
    run();
    (window as any).kppIapUpdate = run;
    const v = () => document.visibilityState === 'visible' && run();
    document.addEventListener('visibilitychange', v);
    return () => { document.removeEventListener('visibilitychange', v); (window as any).kppIapUpdate = undefined; };
  }, [me?.user?.id]);   // eslint-disable-line react-hooks/exhaustive-deps
}
