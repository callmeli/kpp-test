import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()

    // 「通过 Apple 登录」（lib/main.dart 的 kpp_apple）：弹系统的登录窗口，回 ["token": 身份令牌]；自己关掉了回 nil。见 AppleSignIn.swift（和天意 App 同一份）
    let apple = FlutterMethodChannel(name: "cc.luckylab.kpp/apple", binaryMessenger: messenger)
    apple.setMethodCallHandler { call, result in
      guard call.method == "signIn" else { return result(FlutterMethodNotImplemented) }
      guard let a = call.arguments as? [String: Any], let nonce = a["nonce"] as? String,
        nonce.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
      else { return result(nil) }
      AppleSignIn.shared.start(nonce: nonce) { r in
        switch r {
        case .success(let out): result(out)
        case .failure(let e): result(FlutterError(code: "apple", message: e.localizedDescription, details: nil))
        }
      }
    }

    // App 里买幸运币（lib/main.dart 的 kpp_iap）：Apple 内购，见 IAP.swift。后到的交易（比如家长刚批准）来了，回头叫 Dart 一声（updated）
    let iap = FlutterMethodChannel(name: "cc.luckylab.kpp/iap", binaryMessenger: messenger)
    IAP.onUpdate = { iap.invokeMethod("updated", arguments: nil) }
    IAP.listen()
    iap.setMethodCallHandler { call, result in
      let a = call.arguments as? [String: Any] ?? [:]
      Task { @MainActor in
        do {
          switch call.method {
          case "products": result(try await IAP.products(a["ids"] as? [String] ?? []))
          case "buy":
            guard let id = a["id"] as? String, let token = UUID(uuidString: a["token"] as? String ?? "") else { return result(nil) }
            result(try await IAP.buy(id, token: token))
          case "pending": result(await IAP.pending())
          case "finish": result(await IAP.finish(a["tx"] as? String ?? ""))
          default: result(FlutterMethodNotImplemented)
          }
        } catch {
          result(FlutterError(code: "iap", message: error.localizedDescription, details: nil))
        }
      }
    }
  }
}
