import StoreKit
import UIKit

/// App 里买幸运币：Apple 内购（StoreKit 2）。和天意 App（meantobe 仓库 meantobe_app/ios/Runner/IAP.swift）是同一份，只是商品挂在驾考的包名下
/// （cc.luckylab.kpp.coin100 / coin500 / coin1000 / coin3000，账号中心 src/iap.js 的 IAP_SHOPS）。
///
/// 卖的是「消耗型」商品（买一次给一次币）。这里只管和 Apple 打交道，发币不在这里：
/// 买成以后把 Apple 签了名的交易记录（JWS）原样交给网页（web/src/native.ts 的 iapBuy），网页发给后端验真、发币（worker/app.js 的 /api/app/iap/apple，
/// 验真在账号中心的 src/iap.js），后端说发了，网页再回头叫 finish 把这笔收尾。没收尾的交易 Apple 会一直留着，
/// 所以中途断网、App 被关都不会丢：下次 pending 还能取到，再走一遍，后端同一笔只发一次。
/// 商品要先在 App Store Connect 里建好；没建、协议没签的时候 products 是空的，网页会显示「暂时买不了」。
enum IAP {
  /// 付款框关了以后才到的交易（家长批准了、断网后补上的）到了就叫一声
  static var onUpdate: (() -> Void)?
  private static var listener: Task<Void, Never>?

  /// App 一启动就开始听 Apple 那边后到的交易。到了不在这里处理，叫网页去走完（pending → 后端 → finish）。
  static func listen() {
    guard listener == nil else { return }
    listener = Task.detached {
      for await _ in Transaction.updates {
        await MainActor.run { onUpdate?() }
      }
    }
  }

  /// 这些编号里，商店里现在买得到的消耗型商品：[["id": 编号, "price": 当地价钱（带货币符号）, "title": 商店里的名字]]
  static func products(_ ids: [String]) async throws -> [[String: Any]] {
    try await Product.products(for: ids).filter { $0.type == .consumable }
      .map { ["id": $0.id, "price": $0.displayPrice, "title": $0.displayName] }
  }

  /// 买一件。token 是后端给的账号记号，Apple 会写进交易记录，后端凭它认这笔是谁买的。
  /// 返回 status：ok（另带 jws、tx）/ pending（等批准，比如家长）/ cancelled（自己关了）/ none（没有这件商品）/ failed
  @MainActor
  static func buy(_ id: String, token: UUID) async throws -> [String: Any] {
    guard let product = try await Product.products(for: [id]).first, product.type == .consumable else { return ["status": "none"] }
    let options: Set<Product.PurchaseOption> = [.appAccountToken(token)]
    let result: Product.PurchaseResult
    if #available(iOS 17.0, *), let scene = scene() {
      result = try await product.purchase(confirmIn: scene, options: options)
    } else {
      result = try await product.purchase(options: options)
    }
    switch result {
    case .success(let v):
      // 本机验没验过都交给后端去验（它只认 Apple 的签名）；这里不收尾，等后端发了币再 finish
      return ["status": "ok", "jws": v.jwsRepresentation, "tx": String(v.unsafePayloadValue.id)]
    case .pending: return ["status": "pending"]
    case .userCancelled: return ["status": "cancelled"]
    @unknown default: return ["status": "failed"]
    }
  }

  /// 付了钱但还没收尾的：[["jws": 交易记录, "tx": 交易号, "id": 商品编号]]
  static func pending() async -> [[String: Any]] {
    var out: [[String: Any]] = []
    for await v in Transaction.unfinished {
      let t = v.unsafePayloadValue
      if t.productType == .consumable { out.append(["jws": v.jwsRepresentation, "tx": String(t.id), "id": t.productID]) }
    }
    return out
  }

  /// 后端发完币了：把这笔收尾。找到并收尾了返回 true
  static func finish(_ tx: String) async -> Bool {
    for await v in Transaction.unfinished {
      let t = v.unsafePayloadValue
      if String(t.id) == tx {
        await t.finish()
        return true
      }
    }
    return false
  }

  @MainActor
  private static func scene() -> UIWindowScene? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
  }
}
