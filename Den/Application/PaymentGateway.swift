import Foundation

struct StoreProduct: Sendable, Equatable {
    let id: String
    let displayPrice: String
}

/// 已驗證過的交易。`finish` 通知 Apple 這筆已交付。
struct PaymentTransaction: Sendable {
    let id: UInt64
    let productID: String
    let appAccountToken: UUID?
    let revocationDate: Date?
    let finish: @MainActor @Sendable () async -> Void
}

enum PaymentError: Error {
    /// 商品還沒載入，沒有發起付款。
    case productUnavailable
}

enum PurchaseOutcome: Sendable {
    case success(PaymentTransaction)
    case unverified
    case pending
    case cancelled
    /// StoreKit 回了這個版本不認得的結果：不知道有沒有扣款。
    case unknown
}

/// EggStore 跟付款系統之間唯一的接口；測試用記憶體裡的假付款，不碰真正的 StoreKit。
@MainActor
protocol PaymentGateway: AnyObject {
    func products(for ids: [String]) async throws -> [StoreProduct]
    func purchase(productID: String, token: UUID) async throws -> PurchaseOutcome
    func updates() -> AsyncStream<PaymentTransaction>
    func allTransactions() async -> [PaymentTransaction]
    func unfinishedTransactions() async -> [PaymentTransaction]
    func currentEntitlements() async -> [PaymentTransaction]
}
