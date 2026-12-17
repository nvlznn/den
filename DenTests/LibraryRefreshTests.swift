import Foundation
import SwiftData
import Testing
@testable import Den

/// 補齊角色資料、決定選哪隻角色，以及領蛋與取名。
@MainActor
struct LibraryRefreshTests {
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private let library: CharacterLibrary
    private let firstID: String
    /// 還沒擁有的另一隻白蛋角色。
    private let unownedID: String

    init() throws {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self, EggPurchase.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = CharacterLibrary(collection: CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id)))
        container.mainContext.insert(library)
        let claimed = try library.claimFirstEgg(color: .white, context: container.mainContext)
        let first = try #require(claimed)
        firstID = first
        unownedID = try #require(library.collection.order.first { $0 != first && EggColor.white.characterIDs.contains($0) })
    }

    private func refresh(selected: String, synced: String? = nil, legacyEggs: Set<EggSlot> = [],
                         purchases: [EggPurchase] = [], sessions: [FocusSession] = []) throws -> String {
        try LibraryRefresh.run(selectedCharacterID: selected, syncedSelection: synced, legacyEggs: legacyEggs,
                               purchases: purchases, sessions: sessions, context: context)
    }

    @Test func keepsAnOwnedSelection() throws {
        #expect(try refresh(selected: firstID) == firstID)
    }

    @Test func fallsBackToTheFirstOwnedCharacter() throws {
        #expect(try refresh(selected: "missing") == firstID)
    }

    @Test func syncedChoiceWinsOnlyOnceItIsOwned() throws {
        let friendEgg = try library.claimEgg(.friends, at: 5, color: .black, context: context)
        let second = try #require(friendEgg)
        #expect(try refresh(selected: firstID, synced: second) == second)
        #expect(try refresh(selected: firstID, synced: "not-here-yet") == firstID)
    }

    @Test func addsLegacyEggsAndPurchases() throws {
        let slot = try #require(library.collection.nextPaidEgg(of: .black))
        let purchase = EggPurchase(color: .white, characterID: unownedID)
        purchase.state = "delivered"
        context.insert(purchase)
        _ = try refresh(selected: firstID, legacyEggs: [slot], purchases: [purchase])
        #expect(library.collection.paidEggs.contains(slot))
        #expect(library.collection.purchasedIDs == [purchase.characterID])
    }

    /// 別台買了角色並選它，購買紀錄和選擇同時同步過來：要直接換成那隻，不能先退回第一隻。
    @Test func syncedChoiceBoughtInTheSameSyncIsSelected() throws {
        let purchase = EggPurchase(color: .white, characterID: unownedID)
        purchase.state = "delivered"
        context.insert(purchase)
        #expect(try refresh(selected: firstID, synced: unownedID, purchases: [purchase]) == unownedID)
    }

    @Test func recordsAreCountedForTheCommunityOnce() throws {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let session = FocusSession(startedAt: start, endedAt: start.addingTimeInterval(600), characterID: firstID)
        context.insert(session)
        _ = try refresh(selected: firstID, sessions: [session])
        _ = try refresh(selected: firstID, sessions: [session])
        #expect(try context.fetchCount(FetchDescriptor<FocusContribution>()) == 1)
    }

    @Test func secondFreeEggNeedsTwoFriends() throws {
        #expect(try library.claimEgg(.friends, at: 1, color: .white, context: context) == nil)
        #expect(library.collection.ownedIDs == [firstID])
        #expect(try library.claimEgg(.friends, at: 2, color: .white, context: context) != nil)
        #expect(library.collection.ownedIDs.count == 2)
    }

    @Test func levelOneEarnsAnEgg() throws {
        #expect(try library.claimEgg(.level, at: 0, color: .black, context: context) == nil)
        let earned = try #require(try library.claimEgg(.level, at: 1, color: .black, context: context))
        context.rollback()
        #expect(library.collection.ownedIDs.contains(earned))
    }

    @Test func renamingIsSaved() throws {
        var collection = library.collection
        _ = collection.hatch(firstID)
        library.collection = collection
        try library.rename(firstID, to: "Pal", context: context)
        let reread = try #require(CharacterLibrary.current(in: ModelContext(container)))
        #expect(reread.collection.name(for: firstID) == "Pal")
    }
}
