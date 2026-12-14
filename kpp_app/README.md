# KPP 驾考 App（iOS）

Flutter 写的壳。App 里显示的就是 kpp.luckylab.cc 的网页（仓库里的 `web/`），所以改题库、功能和界面只要改网页、照常发布，不用重新发 App；只有下面这几件事的做法变了才要发新版。

| 事 | 网页在 App 里为什么做不到 | App 怎么做 |
| --- | --- | --- |
| 登录 | LuckyLab 的登录态（Cookie）和通行密钥都在系统浏览器里，App 里的网页拿不到 | 打开系统的登录窗口，登录完带一次性的码回来换令牌（`lib/main.dart` 的 `_login`） |
| 让开刘海和底部横条 | 网页嵌在 App 里时量到的 `env(safe-area-inset-*)` 是 0 | App 把网页放在安全区里面，四边让出来的地方是和网页一样的底色（`lib/main.dart` 里包着网页的 `Padding`），网页不用管 |
| 去别的网站 | App 里只有一个窗口；LuckyLab 的钱包、账号页要用系统浏览器里的登录态 | 驾考自己的页面留在 App 里，别的都交给系统浏览器；回到 App 时发 `kpp-resume`，网页刷新余额 |

网页不拍照、不定位、不存图，所以 `ios/Runner/Info.plist` 里没有任何权限说明。

## 两头怎么对上

- App 的浏览器标识里带 `KppApp/<版本>`，网页靠它知道自己在 App 里（`web/src/lib.ts` 的 `inApp`）。
- 网页调 App：`window.flutter_inappwebview.callHandler('kpp_xxx', 参数)`，都在 `lib/main.dart` 的 `_handlers` 里登记，只给驾考自己的页面用（每次调用都看当前页面的地址）：

  | 名字 | 做什么 |
  | --- | --- |
  | `kpp_login` | 在系统的登录窗口里登录，返回一次性的码（自己关掉了返回空串） |
  | `kpp_info` | App 版本和系统 |

- 登录的中转页是 `web/public/applogin.html`（地址 `/applogin`），发码、换令牌、退出的接口在 `worker/index.js` 的「App 登录」。令牌放在脚本读不到的 Cookie `kpp_at` 里，网页的接口照常调。跳回 App 用的地址前缀是 `luckykpp://`，`lib/main.dart` 和 `applogin.html` 两处要一致。
- App 里点「退出登录」只退这台设备上的 App（`POST /api/app/logout`），LuckyLab 那边的登录不动。
- 网页的底色（`web/src/styles.css` 的 `--g-main`）改了的话，`lib/main.dart` 的 `_bg` 和 `ios/Runner/Base.lproj/LaunchScreen.storyboard` 的底色要跟着改。

## 本地跑

```sh
flutter pub get
flutter analyze && flutter test
flutter test integration_test -d <设备>      # 装到模拟器 / 真机上测：网页开不开得起来、网页调 App、有没有让开刘海和底部横条
flutter run                                  # 连正式的 kpp.luckylab.cc
flutter run --dart-define=KPP_ORIGIN=http://localhost:8787   # 连本地的 wrangler dev
```

## 打包

只能在 Mac 上打，要苹果开发者账号。包名 `cc.luckylab.kpp`；Team ID 不写进工程，打包时在命令行给（`DEVELOPMENT_TEAM=<Team ID>`）。

```sh
flutter build ios --release --config-only --no-codesign --build-number "$(date +%y%m%d%H%M)"
# 直接装到连着的 iPhone（开发签名）
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release -destination "id=<手机的 UDID>" \
  -derivedDataPath build/dd DEVELOPMENT_TEAM=<Team ID> -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
xcrun devicectl device install app --device <手机的 UDID> build/dd/Build/Products/Release-iphoneos/Runner.app
# 传 TestFlight：先在 App Store Connect 网页上建好这个包名的 App，再 archive + exportArchive（method 填 app-store-connect）
```

用 App Store Connect API 密钥签名的话，两条 `xcodebuild` 后面各加 `-authenticationKeyPath / -authenticationKeyID / -authenticationKeyIssuerID`，不用在 Xcode 里登录 Apple ID。

## 图标

和网页的 `web/public/icon.svg` 是同一张「L 牌」，原稿在 `tool/icon/icon.svg`（底铺满整个方块，圆角由 iOS 自己切）。改了原稿以后：

```sh
python3 tool/icon/make_icon.py                 # 重新画 tool/icon/icon.png + 切出各个尺寸（要 rsvg-convert 和 pillow）
python3 tool/icon/make_icon.py --resize-only   # 只把现成的 icon.png 重新切一遍
```
