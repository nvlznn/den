import Foundation
@testable import Den

/// 記憶體裡的假付款：不碰 StoreKit，所以在任何 iOS 版本結果都一樣。
@MainActor
final class FakePaymentGateway: PaymentGateway {
    enum Behavior { case succeed, cancel, pending, fail, returnPrevious }

    struct Record {
        let id: UInt64
        let token: UUID?
        var revoked = false
        var finished = false
    }

    var behavior = Behavior.succeed
    var catalog = [StoreProduct(id: EggStore.productID, displayPrice: "$0.99", isConsumable: true)]
    var loadFails = false
    private(set) var records: [Record] = []
    private(set) var lastToken: UUID?
    private var nextID: UInt64 = 1000
    private var continuation: AsyncStream<PaymentTransaction>.Continuation?

    struct Failure: Error {}

    /// 模擬一筆已付款的交易（未完成，直到 App 呼叫 finish）。
    @discardableResult
    func buy(token: UUID?) -> PaymentTransaction {
        let record = Record(id: nextID, token: token)
        nextID += 1
        records.append(record)
        return snapshot(record)
    }

    /// 家長核准之前卡住的購買。
    @discardableResult
    func approvePending() -> PaymentTransaction { buy(token: lastToken) }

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
            productID: EggStore.productID,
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

    func allTransactions() async -> [PaymentTransaction] { records.map(snapshot) }
    func unfinishedTransactions() async -> [PaymentTransaction] { records.filter { !$0.finished }.map(snapshot) }
    func currentEntitlements() async -> [PaymentTransaction] { [] }
}
