import AuthenticationServices
import UIKit

/// 「通过 Apple 登录」：弹出系统的登录窗口，把 Apple 发的身份令牌交回去。
///
/// nonce 是网页给的随机数的 SHA-256（十六进制），原样带给 Apple，Apple 会把它写进令牌；后端验令牌时拿网页留着的随机数核对
/// （worker/app.js 的 /api/app/apple；验令牌在账号中心的 oidc.js，认哪些包名写在它的 APPLE_AUDS）。不向 Apple 要姓名和邮箱：认人只用令牌里的编号。
/// 要开「Sign in with Apple」这项能力：Runner.entitlements 里的 com.apple.developer.applesignin，自动签名会在 App ID 上打开它。
final class AppleSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
  static let shared = AppleSignIn()
  private var done: ((Result<[String: String]?, Error>) -> Void)?

  /// 结果：登录成功是 ["token": 身份令牌]；自己把窗口关了是 nil；别的情况是错误
  func start(nonce: String, completion: @escaping (Result<[String: String]?, Error>) -> Void) {
    if done != nil { return completion(.success(nil)) }   // 上一次的窗口还开着
    done = completion
    let request = ASAuthorizationAppleIDProvider().createRequest()
    request.requestedScopes = []
    request.nonce = nonce
    let controller = ASAuthorizationController(authorizationRequests: [request])
    controller.delegate = self
    controller.presentationContextProvider = self
    controller.performRequests()
  }

  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first ?? ASPresentationAnchor()
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
    var out: [String: String]?
    if let credential = authorization.credential as? ASAuthorizationAppleIDCredential, let data = credential.identityToken,
      let token = String(data: data, encoding: .utf8) {
      out = ["token": token]
    }
    finish(.success(out))
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
    if let e = error as? ASAuthorizationError, e.code == .canceled { finish(.success(nil)) } else { finish(.failure(error)) }
  }

  private func finish(_ result: Result<[String: String]?, Error>) {
    let callback = done
    done = nil
    callback?(result)
  }
}
