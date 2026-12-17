import Foundation
import StoreKit
import UIKit

@MainActor
final class StoreKitGateway: PaymentGateway {
    private var loaded: [Product] = []

    func products(for ids: [String]) async throws -> [StoreProduct] {
        loaded = try await Product.products(for: ids)
        return loaded.map { StoreProduct(id: $0.id, displayPrice: $0.displayPrice) }
    }

    /// 前景的畫面（先找使用中的，再找暫時被蓋住的）。都不在前景就交給系統決定，不要掛在看不見的視窗上。
    private static var activeScene: UIScene? {
        let scenes = UIApplication.shared.connectedScenes
        return scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
    }

    func purchase(productID: String, token: UUID) async throws -> PurchaseOutcome {
        guard let product = loaded.first(where: { $0.id == productID }) else { throw PaymentError.productUnavailable }
        let options: Set<Product.PurchaseOption> = [.appAccountToken(token)]
        // 明確指定確認視窗要掛在哪個畫面；沒指定時系統要自己猜，猜不到（例如測試）就會一直等。
        let result = if let scene = Self.activeScene {
            try await product.purchase(confirmIn: scene, options: options)
        } else {
            try await product.purchase(options: options)
        }
        switch result {
        case .success(.verified(let transaction)): return .success(PaymentTransaction(transaction))
        case .success(.unverified): return .unverified
        case .pending: return .pending
        case .userCancelled: return .cancelled
        @unknown default: return .unknown
        }
    }

    func updates() -> AsyncStream<PaymentTransaction> {
        AsyncStream { continuation in
            let task = Task {
                for await result in Transaction.updates {
                    if case .verified(let transaction) = result { continuation.yield(PaymentTransaction(transaction)) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func allTransactions() async -> [PaymentTransaction] {
        var list: [PaymentTransaction] = []
        for await result in Transaction.all {
            if case .verified(let transaction) = result { list.append(PaymentTransaction(transaction)) }
        }
        return list
    }

    func unfinishedTransactions() async -> [PaymentTransaction] {
        var list: [PaymentTransaction] = []
        for await result in Transaction.unfinished {
            if case .verified(let transaction) = result { list.append(PaymentTransaction(transaction)) }
        }
        return list
    }

    func currentEntitlements() async -> [PaymentTransaction] {
        var list: [PaymentTransaction] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result { list.append(PaymentTransaction(transaction)) }
        }
        return list
    }
}

private extension PaymentTransaction {
    init(_ transaction: Transaction) {
        self.init(
            id: transaction.id,
            productID: transaction.productID,
            appAccountToken: transaction.appAccountToken,
            revocationDate: transaction.revocationDate,
            finish: { await transaction.finish() }
        )
    }
}
