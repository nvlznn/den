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
    /// 每次回到前景都會重試，同一筆只提示一次。
    @ObservationIgnored private var reportedFullIDs = Set<String>()

    var product: StoreProduct? { products.first { $0.id == Self.productID } }

    init(gateway: PaymentGateway) {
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
            let reserved = EggPurchase.reservedIDs(in: purchases, at: .now)
            let collection = library.collection
            guard let id = collection.order.first(where: {
                color.characterIDs.contains($0) && !collection.ownedIDs.contains($0) && !reserved.contains($0)
            }) else { return nil }
            intent = EggPurchase(color: color, characterID: id)
            context.insert(intent)
            try context.saveOrRollback()
        } catch {
            message = String(localized: "Couldn’t save. No purchase started.")
            return nil
        }
        do {
            switch try await gateway.purchase(productID: Self.productID, token: intent.id) {
            case .unverified:
                if intent.isDelivered { return intent.characterID }
                // 沒通過驗證的交易不會被交付（只收驗證過的），所以不要一直預留這顆蛋。
                // 款項若之後以驗證過的身分到達，deliver 會依 token 補交付。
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
    /// key. The character is reserved before Apple charges and normally stays the same;
    /// if a late payment finds it taken meanwhile, another free one is delivered instead.
    @discardableResult
    func deliver(_ transaction: PaymentTransaction, context: ModelContext) -> Bool {
        if let slot = EggSlot(productID: transaction.productID) {
            // 舊版（開發期）的非消耗型購買，沒有真實使用者買過：只在載入時加進來，App 開著時收到退款不撤回。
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
            // 交付過的收據不能再被改寫；已退款的不需要角色。
            if intent.state != "delivered", transaction.revocationDate == nil {
                guard let characterID = freeCharacterID(for: intent, among: purchases, in: library) else {
                    // 圖鑑已經沒有空位可以給這筆款項：不結案，款項留在 Apple 那邊，讓問題看得到，不要吞掉。
                    if reportedFullIDs.insert(transactionID).inserted {
                        message = String(localized: "Collection full. Purchase saved by Apple.")
                    }
                    return false
                }
                intent.characterID = characterID
            }
            intent.transactionID = transactionID
            intent.state = "delivered"
            intent.revoked = transaction.revocationDate != nil
            try library.reconcile(purchases: purchases, context: context)
            try context.saveOrRollback()
            return true
        } catch {
            message = String(localized: "Purchase saved by Apple. Reopen Den to finish.")
            return false
        }
    }

    /// 通常就是付款前預留的那隻；被佔走時改配同色的另一隻，再來是別的顏色。沒有空位時回傳 nil。
    private func freeCharacterID(for intent: EggPurchase, among purchases: [EggPurchase], in library: CharacterLibrary) -> String? {
        let others = purchases.filter { $0.id != intent.id }
        let collection = library.collection
        let claimedByOthers = EggPurchase.reservedIDs(in: others, at: .now).union(others.filter(\.isDelivered).map(\.characterID))
        // 圖鑑可能比收據先從別台同步過來：還在預留中的那隻若只出現在 purchasedIDs，就是這筆款項自己的。
        // 其他情況，purchasedIDs 裡的可能屬於別筆還沒同步到的收據，不能用。
        let ownedByOthers = intent.reservesCharacter(at: .now) ? collection.ownedWithoutPurchaseIDs : Set(collection.ownedIDs)
        if !ownedByOthers.union(claimedByOthers).contains(intent.characterID) { return intent.characterID }
        let free = collection.order.filter { !collection.ownedIDs.contains($0) && !claimedByOthers.contains($0) }
        let sameColor = EggColor(rawValue: intent.colorRaw)?.characterIDs ?? []
        return free.first { sameColor.contains($0) } ?? free.first
    }
}
