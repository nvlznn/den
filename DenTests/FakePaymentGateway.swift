import Foundation
@testable import Den

/// 記憶體裡的假付款：不碰 StoreKit，所以在任何 iOS 版本結果都一樣。
@MainActor
final class FakePaymentGateway: PaymentGateway {
    enum Behavior { case succeed, cancel, pending, fail, returnPrevious, unverified, unknown, productMissing }

    struct Record {
        let id: UInt64
        let token: UUID?
        let productID: String
        var revoked = false
        var finished = false
    }

    var behavior = Behavior.succeed
    var catalog = [StoreProduct(id: EggStore.productID, displayPrice: "$0.99")]
    var loadFails = false
    /// 模擬「舊版商品只會出現在目前權益裡」，用來單獨測 currentEntitlements 這條路。
    var hidesLegacyFromHistory = false
    private(set) var records: [Record] = []
    private(set) var lastToken: UUID?
    private var nextID: UInt64 = 1000
    private var continuation: AsyncStream<PaymentTransaction>.Continuation?

    struct Failure: Error {}

    /// 模擬一筆已付款的交易（未完成，直到 App 呼叫 finish）。
    @discardableResult
    func buy(token: UUID?, productID: String = EggStore.productID) -> PaymentTransaction {
        let record = Record(id: nextID, token: token, productID: productID)
        nextID += 1
        records.append(record)
        return snapshot(record)
    }

    /// 家長核准之前卡住的購買。
    @discardableResult
    func approvePending() -> PaymentTransaction { buy(token: lastToken) }

    /// 這筆交易現在的樣子（退款後會帶退款日期）。
    func current(_ id: UInt64) -> PaymentTransaction? {
        records.first { $0.id == id }.map(snapshot)
    }

    func refund(_ id: UInt64) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].revoked = true
    }

    /// 模擬 Apple 在 App 開著時推來的交易更新。
    func emit(_ transaction: PaymentTransaction) { continuation?.yield(transaction) }

    var finishedCount: Int { records.filter(\.finished).count }

    private func snapshot(_ record: Record) -> PaymentTransaction {
        PaymentTransaction(
            id: record.id,
            productID: record.productID,
            appAccountToken: record.token,
            revocationDate: record.revoked ? Date() : nil,
            finish: { [weak self] in self?.markFinished(record.id) }
        )
    }

    private func markFinished(_ id: UInt64) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].finished = true
    }

    func products(for ids: [String]) async throws -> [StoreProduct] {
        if loadFails { throw Failure() }
        return catalog.filter { ids.contains($0.id) }
    }

    func purchase(productID: String, token: UUID) async throws -> PurchaseOutcome {
        lastToken = token
        switch behavior {
        case .succeed: return .success(buy(token: token))
        case .cancel: return .cancelled
        case .pending: return .pending
        case .fail: throw Failure()
        case .unverified: return .unverified
        case .unknown: return .unknown
        case .productMissing: throw PaymentError.productUnavailable
        case .returnPrevious:
            guard let previous = records.last else { throw Failure() }
            return .success(snapshot(previous))
        }
    }

    func updates() -> AsyncStream<PaymentTransaction> {
        let (stream, continuation) = AsyncStream.makeStream(of: PaymentTransaction.self)
        self.continuation = continuation
        return stream
    }

    func allTransactions() async -> [PaymentTransaction] { history.map(snapshot) }
    func unfinishedTransactions() async -> [PaymentTransaction] { history.filter { !$0.finished }.map(snapshot) }

    private var history: [Record] {
        hidesLegacyFromHistory ? records.filter { $0.productID == EggStore.productID } : records
    }
    /// 舊版買的蛋（不是現在這個商品）且沒被退款的，才算目前的權益。
    func currentEntitlements() async -> [PaymentTransaction] {
        records.filter { $0.productID != EggStore.productID && !$0.revoked }.map(snapshot)
    }
}
