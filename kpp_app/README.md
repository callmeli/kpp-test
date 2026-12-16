# KPP 驾考 App（iOS / 安卓）

Flutter 写的壳。App 里显示的就是 kpp.luckylab.cc 的网页（仓库里的 `web/`），做法照天意 App（meantobe 仓库 `meantobe_app/`）和好运相册 App：改刷题、考试、驾校行情的功能和界面只要改网页、照常发布，不用重新发 App；只有下面这几件事的做法变了才要发新版。

| 事 | 网页在 App 里为什么做不到 | App 怎么做 |
| --- | --- | --- |
| 登录 | App 里的网页拿不到 luckylab.cc 的登录态；「通过 Apple / Google 登录」要系统的登录窗口 | 登录页是网页自己的（`web/src/AppSheets.tsx`：默认邮箱 + 密码，直接问后端），App 只帮两种快捷登录——弹系统的窗口，把拿到的身份令牌 / 授权码交回网页（`kpp_apple` / `kpp_google`） |
| 买幸运币 | 上架 App Store 的 App 里卖虚拟币只能走 Apple 的内购 | App 调 StoreKit 拉起 Apple 的付款框，把 Apple 签名的交易记录交回网页（`kpp_iap`） |
| 去别的网站 | App 里只有一个窗口 | 驾考自己的页面留在 App 里，别的交给系统浏览器 |

## 两头怎么对上

- App 的浏览器标识里带 `KppApp/<版本>`，网页靠它知道自己在 App 里（`web/src/native.ts` 的 `IN_APP`）。
- 网页调 App：`window.flutter_inappwebview.callHandler('kpp_xxx', 参数)`，都在 `lib/main.dart` 的 `_handlers` 里登记，只给驾考自己的页面用（每次调用都看当前页面的地址）：

  | 名字 | 做什么 |
  | --- | --- |
  | `kpp_info` | App 版本、系统，以及这一版会什么：`apple` / `google`（出不出那两个登录按钮）、`iap`（能不能在 App 里买幸运币，没有就去网页钱包） |
  | `kpp_apple` | 弹系统的「通过 Apple 登录」，返回 `{ token }`；参数 `c` 是网页留着的随机数的 SHA-256，带给 Apple 写进令牌，后端核对用 |
  | `kpp_google` | 在系统的登录窗口里打开 Google 的登录页，返回 `{ code }`（`lib/routes.dart` 的 `googleAuthUrl`）。后端登记了 Google 的客户端编号（`worker/app.js` 的 `GOOGLE_IOS_CLIENT`）才会出这个按钮，现在还没登记 |
  | `kpp_iap` | 买幸运币。`op`：`products { ids }` / `buy { id, token }` / `pending` / `finish { tx }`，和天意 App 的 `mt_iap` 一样 |

- App 叫网页：Apple 那边有后到的交易时调 `window.kppIapUpdate()`；回到 App 时网页自己听 `visibilitychange` 刷新余额、走完没走完的内购。

## 登录和账号（后端 `worker/app.js`）

驾考不发自己的令牌，账号就是 LuckyLab 的登录态（Cookie `lk_s`）。App 里登录时，后端请账号中心认人并开一个登录态，把 Cookie 种给 App 里的网页，之后照常靠 Cookie 认人——和网页版一样。
「我的 → 账号与登录」在 App 里：邮箱、密码、Apple 的绑定和修改，退出登录（只退这台手机），注销账号（整个 LuckyLab 账号，驾考里这个人的记录一起清）。

## 通过 Apple 登录

`ios/Runner/AppleSignIn.swift`（和天意 App 同一份）。`ios/Runner/Runner.entitlements` 开了「Sign in with Apple」，自动签名会在 App ID `cc.luckylab.kpp` 上打开它。账号中心认这个包名：holdem 仓库 `paycenter/wrangler.jsonc` 的 `APPLE_AUDS`（已加）。

## App 里买幸运币（Apple 内购）

`ios/Runner/IAP.swift`（和天意 App 同一份），网页那头是 `web/src/native.ts` 的 `iapLoad` / `iapBuy` / `iapSweep`，后端 `/api/app/iap/conf`、`/api/app/iap/apple` 转给账号中心验真、发币（账本上记 `kpp`）。

**要在 App Store Connect 里先准备好，付款框才出得来**：
- 建好 `cc.luckylab.kpp` 这个 App；付费 App 协议要生效（和天意、好运相册共用一份）。
- 建四个**消耗型**商品：`cc.luckylab.kpp.coin100`、`coin500`、`coin1000`、`coin3000`（100 / 500 / 1000 / 3000 幸运币），编号和账号中心 `paycenter/src/iap.js` 的 `IAP_SHOPS` 一致。价钱在 App Store Connect 里定（天意是 $0.99 / $4.99 / $9.99 / $29.99）。
- 没建好之前，充值弹层显示「暂时买不了」。

安卓上没有 Apple 登录和内购：登录页只出邮箱 + 密码，充值还是去 LuckyLab 的钱包（在浏览器里打开）。

## 本地跑、打包

```sh
flutter pub get
flutter analyze && flutter test
flutter run                                            # 连正式的 kpp.luckylab.cc
flutter run --dart-define=KPP_ORIGIN=http://localhost:8787
flutter build ipa --release                            # iOS，在 Mac 上、用苹果开发者账号签名；包名 cc.luckylab.kpp
flutter build apk --release --split-per-abi            # 安卓（现在用的是调试签名，上架前要换）
```

- 图标：底图在 `tool/icon/`（照网页的 `web/public/icon.svg` 画的），改完跑 `dart run flutter_launcher_icons` 重新生成各个尺寸。
- 这个目录是照好运相册 App 搭的，`pubspec.lock` 第一次 `flutter pub get` 时生成。
