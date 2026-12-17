import Foundation
import SwiftData

/// Private iCloud data, including the shuffle and the once-only free egg claim.
@Model
final class CharacterLibrary {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var payload: Data = Data()

    init(collection: CharacterCollection) {
        payload = (try? JSONEncoder().encode(collection)) ?? Data()
    }

    var collection: CharacterCollection {
        get {
            (try? JSONDecoder().decode(CharacterCollection.self, from: payload))
                ?? CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))
        }
        set {
            guard newValue != collection else { return }
            payload = (try? JSONEncoder().encode(newValue)) ?? payload
        }
    }

    @MainActor
    static func current(in context: ModelContext) -> CharacterLibrary? {
        let descriptor = FetchDescriptor<CharacterLibrary>(sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.id)])
        return try? context.fetch(descriptor).first
    }

    @MainActor
    static func prepare(in context: ModelContext) throws -> CharacterLibrary {
        if let current = current(in: context) {
            var collection = current.collection
            let additions = PetSprites.characters.map(\.id).filter { !collection.order.contains($0) }
            if !additions.isEmpty {
                var generator = SystemRandomNumberGenerator()
                collection.addToDeck(additions, using: &generator)
                current.collection = collection
                try context.saveOrRollback()
            }
            return current
        }
        let sessions = try context.fetch(FetchDescriptor<FocusSession>(sortBy: [SortDescriptor(\.startedAt)]))
        let legacy = sessions.filter { !$0.isManual }.map { $0.characterID ?? PetSprites.defaultCharacterID }
        let library = CharacterLibrary(collection: CharacterCollection(
            legacyIDs: legacy,
            shuffledIDs: PetSprites.characters.map(\.id).shuffled()
        ))
        context.insert(library)
        try context.saveOrRollback()
        return library
    }

    /// 新手的第一顆免費蛋。領不到回傳 nil，存不進去就還原並丟出錯誤。
    @MainActor
    func claimFirstEgg(color: EggColor, context: ModelContext) throws -> String? {
        try claim(context: context) { $0.claimFreeEgg(color: color) }
    }

    /// 朋友數或等級過門檻送的蛋。領不到回傳 nil，存不進去就還原並丟出錯誤。
    @MainActor
    func claimEgg(_ milestone: EggMilestone, at value: Int, color: EggColor, context: ModelContext) throws -> String? {
        try claim(context: context) { $0.claimEgg(milestone, at: value, color: color) }
    }

    @MainActor
    private func claim(context: ModelContext, _ change: (inout CharacterCollection) -> String?) throws -> String? {
        var updated = collection
        guard let claimed = change(&updated) else { return nil }
        collection = updated
        try context.saveOrRollback()
        return claimed
    }

    /// 存不進去就維持原本的名字並丟出錯誤。
    @MainActor
    func rename(_ characterID: String, to name: String, context: ModelContext) throws {
        var updated = collection
        updated.rename(characterID, to: name)
        collection = updated
        try context.saveOrRollback()
    }

    @MainActor
    func reconcile(purchases: [EggPurchase], context: ModelContext) throws {
        var updated = collection
        let delivered = Set(purchases.filter(\.isDelivered).map(\.characterID))
        updated.purchasedIDs.formUnion(delivered)
        // Keep previously synced grants while their receipts download. Remove only
        // explicit revocations, and keep grants backed by another valid receipt.
        for purchase in purchases where purchase.revoked && !delivered.contains(purchase.characterID) {
            updated.purchasedIDs.remove(purchase.characterID)
        }
        if updated != collection {
            collection = updated
            try context.saveOrRollback()
        }
    }
}
