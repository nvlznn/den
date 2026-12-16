import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class EggStore {
    static let productID = "dev.noky.den.egg"
    static let productIDs = [productID]
    private(set) var products: [StoreProduct] = []
    private(set) var legacyEggs = Set<EggSlot>()
    private(set) var isBusy = false
    private(set) var isLoading = false
    var message: String?
    @ObservationIgnored private let gateway: PaymentGateway
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var isRetrying = false

    var product: StoreProduct? { products.first { $0.id == Self.productID } }

    init(gateway: PaymentGateway = StoreKitGateway()) {
        self.gateway = gateway
        let updates = gateway.updates()
        listener = Task { [weak self] in
            for await transaction in updates {
                // 還沒 load 就收到的更新先放著不 finish；load() 會把未完成的交易全部補交付。
                guard let self, let context = self.context else { continue }
                if self.deliver(transaction, context: context) { await transaction.finish() }
            }
        }
    }

    deinit { listener?.cancel() }

    func load(context: ModelContext) async {
        self.context = context
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        await retryUnfinished(context: context)
        // Compatibility only: new purchases always use the single consumable.
        for transaction in await gateway.currentEntitlements() {
            if transaction.revocationDate == nil, let slot = EggSlot(productID: transaction.productID) {
                legacyEggs.insert(slot)
            }
        }
        do { products = try await gateway.products(for: Self.productIDs) }
        catch { message = String(localized: "Store unavailable.") }
    }

    func retryUnfinished(context: ModelContext) async {
        self.context = context
        guard !isRetrying else { return }
        isRetrying = true
        defer { isRetrying = false }
        // Finished consumable history is enabled in Info.plist. Refresh saved
        // receipts as well, so refunds received while Den was closed are applied.
        for transaction in await gateway.allTransactions() {
            _ = deliver(transaction, context: context)
        }
        for transaction in await gateway.unfinishedTransactions() {
            if deliver(transaction, context: context) { await transaction.finish() }
        }
    }

    func purchase(color: EggColor, library: CharacterLibrary, context: ModelContext) async -> String? {
        self.context = context
        guard !isBusy, product != nil, !library.collection.canClaimFreeEgg else { return nil }
        isBusy = true
        defer { isBusy = false }
        let intent: EggPurchase
        do {
            let purchases = try context.fetch(FetchDescriptor<EggPurchase>())
            let reserved = EggPurchase.reservedIDs(in: purchases)
            let collection = library.collection
            guard let id = collection.order.first(where: {
                color.characterIDs.contains($0) && !collection.ownedIDs.contains($0) && !reserved.contains($0)
            }) else { return nil }
            intent = EggPurchase(color: color, characterID: id)
            context.insert(intent)
            try context.save()
        } catch {
            message = String(localized: "Couldn’t save. No purchase started.")
            return nil
        }
        do {
            switch try await gateway.purchase(productID: Self.productID, token: intent.id) {
            case .unverified:
                if intent.isDelivered { return intent.characterID }
                // 沒通過驗證的交易不會被交付（只收驗證過的），所以不要一直預留這顆蛋。
                // 款項若之後以驗證過的身分到達，deliver 會依 token 補交付；角色被佔走時改配同色的另一隻。
                intent.state = "cancelled"
                try? context.save()
                message = String(localized: "Purchase verification failed.")
                return nil
            case .success(let transaction):
                guard deliver(transaction, context: context) else { return nil }
                await transaction.finish()
                if intent.isDelivered { return intent.characterID }
                // 回傳的是別筆（例如上一次）的交易：這次沒有新的付款，不要讓這顆蛋一直被預留。
                if transaction.appAccountToken != intent.id, intent.state == "requested" {
                    intent.state = "cancelled"
                    try? context.save()
                    message = String(localized: "Purchase failed.")
                }
                return nil
            case .pending:
                if intent.isDelivered { return intent.characterID }
                intent.state = "pending"
                try context.save()
                message = String(localized: "Awaiting approval.")
            case .cancelled:
                if intent.isDelivered { return intent.characterID }
                intent.state = "cancelled"
                try context.save()
            case .unknown:
                // 不知道有沒有扣款：這顆蛋維持預留，款項之後到了會依 token 補交付。
                if intent.isDelivered { return intent.characterID }
                message = String(localized: "Purchase failed.")
            }
        } catch {
            if intent.isDelivered { return intent.characterID }
            // A thrown purchase did not deliver a verified transaction. Any later
            // unfinished transaction still has its intent for recovery.
            intent.state = "cancelled"
            try? context.save()
            message = String(localized: "Purchase failed.")
        }
        return nil
    }

    /// Called by success, updates and recovery. The transaction ID is the delivery
    /// key; the persisted token fixes its character before Apple charges.
    @discardableResult
    func deliver(_ transaction: PaymentTransaction, context: ModelContext) -> Bool {
        if let slot = EggSlot(productID: transaction.productID) {
            if transaction.revocationDate == nil { legacyEggs.insert(slot) }
            return true
        }
        guard transaction.productID == Self.productID else { return false }
        do {
            let purchases = try context.fetch(FetchDescriptor<EggPurchase>())
            let transactionID = String(transaction.id)
            guard let intent = purchases.first(where: { $0.transactionID == transactionID })
                    ?? purchases.first(where: { $0.id == transaction.appAccountToken }),
                  intent.transactionID.isEmpty || intent.transactionID == transactionID,
                  let library = CharacterLibrary.current(in: context) else {
                // Its private iCloud intent may not have downloaded yet.
                return false
            }
            if !intent.isDelivered {
                intent.characterID = characterID(for: intent, among: purchases, in: library)
            }
            intent.transactionID = transactionID
            intent.state = "delivered"
            intent.revoked = transaction.revocationDate != nil
            try library.reconcile(purchases: purchases, context: context)
            try context.save()
            return true
        } catch {
            message = String(localized: "Purchase saved by Apple. Reopen Den to finish.")
            return false
        }
    }

    /// 晚到的款項（取消或釋放預留之後才到）要交付時，原本那隻角色可能已被別次購買或別的方式佔走：
    /// 改配同顏色的另一隻，不讓兩筆款項對到同一隻（付了錢卻沒多一隻）。
    private func characterID(for intent: EggPurchase, among purchases: [EggPurchase], in library: CharacterLibrary) -> String {
        let others = purchases.filter { $0.id != intent.id }
        let taken = Set(library.collection.ownedIDs)
            .union(EggPurchase.reservedIDs(in: others))
            .union(others.filter(\.isDelivered).map(\.characterID))
        guard taken.contains(intent.characterID), let color = EggColor(rawValue: intent.colorRaw) else { return intent.characterID }
        return library.collection.order.first { color.characterIDs.contains($0) && !taken.contains($0) } ?? intent.characterID
    }
}
