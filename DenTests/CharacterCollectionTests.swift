import Foundation
import SwiftData
import Testing
@testable import Den

struct CharacterCollectionTests {
    /// 打的名字整理成暱稱：去頭尾空白、最多 maxNameLength 字；空白或跟原名一樣就用原名（nil）。
    @Test func nicknameFromTypedName() {
        let long = String(repeating: "a", count: CharacterCollection.maxNameLength + 5)
        #expect(CharacterCollection.nickname(from: "  Pal \n", for: "mochi") == "Pal")
        #expect(CharacterCollection.nickname(from: long, for: "mochi")?.count == CharacterCollection.maxNameLength)
        #expect(CharacterCollection.nickname(from: "   ", for: "mochi") == nil)
        #expect(CharacterCollection.nickname(from: PetSprites.character(id: "mochi").name, for: "mochi") == nil)
    }

    let ids = ["fangfang", "doudou", "mochi", "drop", "cloud", "orb"]

    @Test func firstLaunchWaitsForAnExplicitColorChoice() {
        var collection = CharacterCollection(shuffledIDs: ids)
        #expect(collection.needsFirstEgg)
        #expect(collection.ownedIDs.isEmpty)
        let chosen = collection.claimFreeEgg(color: .white)
        #expect(chosen == "mochi")
        #expect(collection.ownedIDs == ["mochi"])
        #expect(collection.displayID(for: "mochi") == "egg.white")
        #expect(!collection.needsFirstEgg)
    }

    @Test func onlyTheFirstEggIsFreeAndFriendsEarnMore() {
        for first in EggColor.allCases {
            for second in EggColor.allCases {
                var collection = CharacterCollection(shuffledIDs: ids)
                let one = collection.claimFreeEgg(color: first)
                #expect(collection.claimFreeEgg(color: second) == nil)
                #expect(collection.eggsAvailable(.friends, at: 1) == 0)
                #expect(collection.claimEgg(.friends, at: 1, color: second) == nil)
                let two = collection.claimEgg(.friends, at: 2, color: second)
                #expect(one != two)
                #expect(one.map { first.characterIDs.contains($0) } == true)
                #expect(two.map { second.characterIDs.contains($0) } == true)
                // 每個門檻只領一次；朋友少了也不收回。
                #expect(collection.claimEgg(.friends, at: 2, color: .white) == nil)
                #expect(collection.eggsAvailable(.friends, at: 0) == 0)
                #expect(collection.ownedIDs.count == 2)
            }
        }
    }

    /// 紅點：舊使用者第一次更新就亮；看過就熄，有沒有領都一樣；達成新的門檻再亮。
    @Test func newEggDotFollowsWhatWasSeen() {
        var collection = CharacterCollection(shuffledIDs: ids)
        _ = collection.claimFreeEgg(color: .white)
        #expect(collection.hasNewEggs(.friends, at: 5, seen: 0))
        #expect(!collection.hasNewEggs(.friends, at: 5, seen: 2))
        #expect(collection.hasNewEggs(.friends, at: 15, seen: 2))
        // 都領完了就不亮，就算沒看過。
        _ = collection.claimEgg(.friends, at: 5, color: .black)
        _ = collection.claimEgg(.friends, at: 5, color: .black)
        #expect(!collection.hasNewEggs(.friends, at: 5, seen: 0))
    }

    @Test func milestoneEggsAccumulateUntilFullAndSurviveCoding() throws {
        var collection = CharacterCollection(shuffledIDs: ids)
        // 第一顆還沒領之前，不能用門檻換（那顆是免費的）。
        #expect(collection.claimEgg(.friends, at: 50, color: .white) == nil)
        _ = collection.claimFreeEgg(color: .white)
        #expect(collection.eggsAvailable(.friends, at: 15) == 3)
        _ = collection.claimEgg(.friends, at: 15, color: .black)
        #expect(collection.eggsAvailable(.friends, at: 15) == 2)
        // 等級另外算，不會吃掉朋友的。
        #expect(collection.eggsAvailable(.level, at: 16) == 3)
        _ = collection.claimEgg(.level, at: 16, color: .white)
        #expect(collection.eggsAvailable(.level, at: 16) == 2)
        #expect(collection.eggsAvailable(.friends, at: 15) == 2)
        let decoded = try JSONDecoder().decode(CharacterCollection.self, from: JSONEncoder().encode(collection))
        #expect(decoded == collection)
        #expect(decoded.eggsAvailable(.level, at: 16) == 2)
        for color in EggColor.allCases {
            while collection.claimEgg(.friends, at: 1000, color: color) != nil {}
        }
        #expect(collection.isFull)
        #expect(collection.eggsAvailable(.friends, at: 1000) == 0)
        #expect(collection.eggsAvailable(.level, at: 1000) == 0)
    }

    @Test func nextGoalFollowsClaimedEggs() {
        var collection = CharacterCollection(shuffledIDs: ids)
        _ = collection.claimFreeEgg(color: .white)
        #expect(collection.nextGoal(.friends) == 2)
        #expect(collection.nextGoal(.level) == 1)
        _ = collection.claimEgg(.level, at: 5, color: .white)
        _ = collection.claimEgg(.level, at: 5, color: .black)
        #expect(collection.nextGoal(.level) == 15)
        #expect(collection.nextGoal(.friends) == 2)
    }

    /// 舊格式裡免費蛋和舊角色是分開記的：有舊角色、免費蛋 0 顆的人也不能再領免費蛋，買蛋和門檻蛋都照常。
    @Test func playersFromBeforeEggsHaveNoFreeEgg() throws {
        let json = #"{"order":["fangfang","mochi","orb","drop","cloud","doudou"],"revealed":["fangfang"],"freeCount":0,"legacyCount":1,"paidSlots":[]}"#
        var collection = try JSONDecoder().decode(CharacterCollection.self, from: Data(json.utf8))
        #expect(collection.ownedIDs == ["fangfang"])
        #expect(!collection.needsFirstEgg)
        #expect(collection.claimFreeEgg(color: .white) == nil)
        #expect(collection.nextPaidEgg(of: .white) != nil)
        #expect(collection.claimEgg(.level, at: 1, color: .white) != nil)
    }

    /// 角色只有買來的（很早期的開發版本）：也不能再領免費蛋。
    @Test func playersWithOnlyBoughtEggsHaveNoFreeEgg() throws {
        let json = #"{"order":["fangfang","mochi","orb","drop","cloud","doudou"],"revealed":[],"freeCount":0,"legacyCount":0,"paidSlots":[0]}"#
        var collection = try JSONDecoder().decode(CharacterCollection.self, from: Data(json.utf8))
        #expect(!collection.ownedIDs.isEmpty)
        #expect(!collection.needsFirstEgg)
        #expect(collection.claimFreeEgg(color: .white) == nil)
    }

    @Test func playersWhoClaimedTwoFreeEggsKeepThem() throws {
        let json = #"{"order":["fangfang","mochi","orb","drop","cloud","doudou"],"freeIDs":["mochi","orb"],"legacyIDs":[],"paidEggs":[],"purchasedIDs":[],"revealed":[]}"#
        let collection = try JSONDecoder().decode(CharacterCollection.self, from: Data(json.utf8))
        #expect(Set(collection.ownedIDs) == ["mochi", "orb"])
        #expect(!collection.needsFirstEgg)
        #expect(collection.eggsAvailable(.friends, at: 5) == 2)
    }

    /// 舊規則（每 5 個朋友一顆）領過的蛋照算，換新規則後 5 個朋友還能再領一顆。
    @Test func friendEggsFromTheOldRuleStillCount() throws {
        let json = #"{"order":["fangfang","mochi","orb","drop","cloud","doudou"],"freeIDs":["mochi"],"legacyIDs":[],"paidEggs":[],"purchasedIDs":[],"friendEggIDs":["orb"],"revealed":[]}"#
        let collection = try JSONDecoder().decode(CharacterCollection.self, from: Data(json.utf8))
        #expect(Set(collection.ownedIDs) == ["mochi", "orb"])
        #expect(collection.eggsAvailable(.friends, at: 5) == 1)
        #expect(collection.nextGoal(.friends) == 5)
    }

    @Test func unhatchedEggsReserveColorCapacity() {
        var collection = CharacterCollection(shuffledIDs: ids)
        _ = collection.claimFreeEgg(color: .white)
        _ = collection.claimEgg(.friends, at: 5, color: .white)
        #expect(collection.remainingCount(of: .white) == 1)
        let paid = collection.nextPaidEgg(of: .white)!
        collection.paidEggs.insert(paid)
        #expect(collection.revealed.isEmpty)
        #expect(collection.remainingCount(of: .white) == 0)
        #expect(collection.nextPaidEgg(of: .white) == nil)
        #expect(collection.remainingCount(of: .black) == 3)
        #expect(!collection.isFull)
    }

    @Test func hatchesOnlyOwnedEggsAndNeverRepeats() {
        var collection = CharacterCollection(shuffledIDs: ids)
        _ = collection.claimFreeEgg(color: .black)
        #expect(collection.displayID(for: "fangfang") == "egg.black")
        let unowned = collection.hatch("mochi")
        let hatched = collection.hatch("fangfang")
        #expect(!unowned)
        #expect(hatched)
        #expect(collection.displayID(for: "fangfang") == "fangfang")
        let repeated = collection.hatch("fangfang")
        #expect(!repeated)
        #expect(collection.displayID(for: "fangfang") == "fangfang")
    }

    @Test func onlyHatchedCharactersCanBeNamedAndBlankRestoresTheOriginal() throws {
        var collection = CharacterCollection(shuffledIDs: ids)
        let claimed = collection.claimFreeEgg(color: .white)
        let id = try #require(claimed)
        let species = PetSprites.character(id: id).name
        collection.rename(id, to: "Pebble")
        #expect(collection.name(for: id) == PetSprites.character(id: "egg.white").name)

        _ = collection.hatch(id)
        #expect(collection.name(for: id) == species)
        collection.rename(id, to: "  Pebble  ")
        #expect(collection.name(for: id) == "Pebble")
        collection.rename(id, to: String(repeating: "a", count: 40))
        #expect(collection.name(for: id).count == CharacterCollection.maxNameLength)

        let decoded = try JSONDecoder().decode(CharacterCollection.self, from: JSONEncoder().encode(collection))
        #expect(decoded == collection)

        collection.rename(id, to: "   ")
        #expect(collection.name(for: id) == species)
        collection.rename(id, to: species)
        #expect(collection.nicknames.isEmpty)
    }

    @Test func purchasingEveryRemainingEggProducesSixDistinctCharacters() {
        for _ in 0..<30 {
            var collection = CharacterCollection(shuffledIDs: ids.shuffled())
            _ = collection.claimFreeEgg(color: .black)
            _ = collection.claimEgg(.friends, at: 5, color: .white)
            for color in EggColor.allCases {
                while let slot = collection.nextPaidEgg(of: color) {
                    collection.paidEggs.insert(slot)
                    collection.paidEggs.insert(slot) // duplicate delivery
                }
            }
            #expect(collection.isFull)
            #expect(collection.ownedIDs.count == 6)
            #expect(Set(collection.ownedIDs).count == 6)
            #expect(collection.paidEggs.count == 4)
            #expect(collection.nextPaidEgg(of: .white) == nil)
            #expect(collection.nextPaidEgg(of: .black) == nil)
        }
    }

    @Test func refundAndRestoreKeepTheSameColorAndSpecies() throws {
        var collection = CharacterCollection(shuffledIDs: ids.shuffled())
        _ = collection.claimFreeEgg(color: .black)
        _ = collection.claimEgg(.friends, at: 5, color: .black)
        let slot = collection.nextPaidEgg(of: .white)!
        let species = collection.characterID(for: slot)
        collection.paidEggs.insert(slot)
        let data = try JSONEncoder().encode(collection)
        var restored = try JSONDecoder().decode(CharacterCollection.self, from: data)
        restored.paidEggs.remove(slot)
        #expect(!restored.ownedIDs.contains(species!))
        restored.paidEggs.insert(slot)
        #expect(restored.characterID(for: slot) == species)
        #expect(restored.displayID(for: species!) == "egg.white")
    }

    @Test func legacyCharactersKeepProgressAndMatchTheirEggColor() {
        var collection = CharacterCollection(legacyIDs: ["mochi", "mochi", "orb"], shuffledIDs: ids)
        #expect(Set(collection.ownedIDs) == ["mochi", "orb"])
        #expect(!collection.needsFirstEgg)
        #expect(collection.displayID(for: "mochi") == "egg.white")
        #expect(collection.displayID(for: "orb") == "egg.black")
        let hatched = collection.hatch("orb")
        #expect(hatched)
        #expect(collection.displayID(for: "orb") == "orb")
        #expect(collection.remainingCount(of: .white) == 2)
        #expect(collection.remainingCount(of: .black) == 2)
    }

    @Test func allSixLegacyCharactersStayUnlockedWithoutPurchases() {
        let collection = CharacterCollection(legacyIDs: ids, shuffledIDs: ids.shuffled())
        #expect(collection.isFull)
        #expect(collection.paidEggs.isEmpty)
        #expect(!collection.needsFirstEgg)
    }

    @Test func listIsRankedByFocusTimeAndTiesFollowTheDeck() {
        let collection = CharacterCollection(legacyIDs: ["mochi", "drop", "orb", "cloud"], shuffledIDs: ids)
        let owned = collection.ownedIDs
        #expect(owned.count == 4)
        // 沒有時間：照擁有順序。
        #expect(collection.rankedIDs(totals: [:]) == owned)
        // 時間多的在前；兩隻一樣多（不是 0）的照擁有順序；沒擁有的角色的時間不影響。
        let tied = [owned[1], owned[2]]
        let ranked = collection.rankedIDs(totals: [owned[3]: 900, tied[0]: 60, tied[1]: 60, "doudou": 99999])
        #expect(ranked == [owned[3], tied[0], tied[1], owned[0]])
        #expect(collection.order == ids)
    }

    @Test func savesWithAnOldCustomOrderIgnoreItButKeepItForOlderApps() throws {
        // 舊版存過手動排序（displayOrder）。新版不使用，但要原樣寫回，舊版 app 才不會一直重寫。
        let json = #"{"order":["fangfang","mochi","orb","drop","cloud","doudou"],"freeIDs":["mochi"],"legacyIDs":["drop"],"paidEggs":[],"purchasedIDs":[],"revealed":[],"displayOrder":["drop","mochi"]}"#
        let collection = try JSONDecoder().decode(CharacterCollection.self, from: Data(json.utf8))
        #expect(collection.rankedIDs(totals: [:]) == collection.ownedIDs)
        let text = try String(decoding: JSONEncoder().encode(collection), as: UTF8.self)
        #expect(text.contains(#""displayOrder":["drop","mochi"]"#))
    }

    @Test func oldSingleColorDevelopmentSaveMigratesWithoutLosingSpecies() throws {
        let json = #"{"order":["fangfang","mochi","orb","drop","cloud","doudou"],"freeCount":2,"legacyCount":0,"paidSlots":[2],"revealed":["fangfang"]}"#
        let collection = try JSONDecoder().decode(CharacterCollection.self, from: Data(json.utf8))
        #expect(Set(collection.ownedIDs) == ["fangfang", "mochi", "orb"])
        #expect(collection.displayID(for: "fangfang") == "fangfang")
        #expect(collection.displayID(for: "mochi") == "egg.white")
        #expect(collection.displayID(for: "orb") == "egg.black")
    }

    /// Eggs hatch only on a level-up while focusing with them, never from saved time alone.
    @Test @MainActor func migrationPreservesRecordsAndKeepsEggsUnhatched() throws {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        context.insert(FocusSession(startedAt: .distantPast, endedAt: Date.distantPast.addingTimeInterval(1800), characterID: "mochi"))
        context.insert(FocusSession(startedAt: .distantPast, endedAt: Date.distantPast.addingTimeInterval(36_000), characterID: "orb"))
        context.insert(FocusSession(startedAt: .distantPast, endedAt: Date.distantPast.addingTimeInterval(99_999), characterID: "mochi", isManual: true))
        let library = try CharacterLibrary.prepare(in: context)
        #expect(Set(library.collection.ownedIDs) == ["mochi", "orb"])
        #expect(library.collection.displayID(for: "mochi") == "egg.white")
        #expect(library.collection.displayID(for: "orb") == "egg.black")
        #expect(try context.fetchCount(FetchDescriptor<FocusSession>()) == 3)
        #expect(try CharacterLibrary.prepare(in: context).id == library.id)
    }

    @Test func previousColoredEggSaveKeepsItsPurchases() throws {
        var previous = CharacterCollection(shuffledIDs: ids)
        _ = previous.claimFreeEgg(color: .white)
        _ = previous.claimEgg(.friends, at: 5, color: .black)
        let slot = previous.nextPaidEgg(of: .white)!
        previous.paidEggs.insert(slot)
        let encoded = try JSONEncoder().encode(previous)
        var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "purchasedIDs")
        let oldData = try JSONSerialization.data(withJSONObject: json)
        let restored = try JSONDecoder().decode(CharacterCollection.self, from: oldData)
        #expect(restored.ownedIDs == previous.ownedIDs)
        #expect(restored.paidEggs == [slot])
        #expect(restored.purchasedIDs.isEmpty)
    }

    @Test @MainActor func partialCloudDownloadDoesNotEraseSavedPurchases() throws {
        let container = try ModelContainer(for: CharacterLibrary.self, EggPurchase.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        var collection = CharacterCollection(shuffledIDs: ids)
        _ = collection.claimFreeEgg(color: .white)
        _ = collection.claimEgg(.friends, at: 5, color: .black)
        collection.purchasedIDs.insert("drop")
        let library = CharacterLibrary(collection: collection)
        context.insert(library)
        try context.save()
        try library.reconcile(purchases: [], context: context)
        #expect(library.collection.purchasedIDs == ["drop"])
        let receipt = EggPurchase(color: .white, characterID: "drop")
        receipt.transactionID = "100"
        receipt.state = "delivered"
        context.insert(receipt)
        try library.reconcile(purchases: [receipt, receipt], context: context)
        #expect(library.collection.purchasedIDs == ["drop"])
        receipt.revoked = true
        try library.reconcile(purchases: [receipt], context: context)
        #expect(library.collection.purchasedIDs.isEmpty)
        #expect(library.collection.ownedIDs.count == 2)
    }

    @Test func newCharactersShuffleWithUnownedOnesAndKeepOwnedPlaces() throws {
        // 舊的牌堆：只有原本六隻，已經擁有白蛋第一隻（免費）和黑蛋第一隻（舊版購買，用名次記）。
        var collection = CharacterCollection(shuffledIDs: ids)
        let claimed = collection.claimFreeEgg(color: .white)
        let free = try #require(claimed)
        let paid = try #require(collection.nextPaidEgg(of: .black))
        collection.paidEggs.insert(paid)
        let paidID = try #require(collection.characterID(for: paid))
        let ownedBefore = collection.ownedIDs

        var firstDraws = Set<String>()
        for seed in 0..<40 {
            var copy = collection
            var generator = SeededGenerator(seed: UInt64(seed))
            copy.addToDeck(PetSprites.characters.map(\.id), using: &generator)
            #expect(Set(copy.order) == Set(PetSprites.characters.map(\.id)))
            #expect(copy.order.count == PetSprites.characters.count)
            #expect(copy.ownedIDs == ownedBefore)
            #expect(copy.characterID(for: paid) == paidID)
            #expect(copy.ownedIDs.contains(free))
            if let next = copy.nextSlot(of: .white), let id = copy.characterID(for: next) { firstDraws.insert(id) }
        }
        // 下一顆白蛋有時是新角色、有時是舊角色，沒有固定順序。
        #expect(firstDraws.contains { ["mochi", "drop", "cloud"].contains($0) })
        #expect(firstDraws.contains { !["mochi", "drop", "cloud"].contains($0) })
    }

    @Test func eggPoolsCoverEveryCharacterAndEggPixelsAreValid() {
        #expect(EggColor.white.characterIDs.count == 9)
        #expect(EggColor.black.characterIDs.count == 8)
        #expect(Set(EggColor.white.characterIDs).isDisjoint(with: EggColor.black.characterIDs))
        #expect(Set(EggColor.allCases.flatMap(\.characterIDs)) == Set(PetSprites.characters.map(\.id)))
        for egg in [PetSprites.whiteEgg, PetSprites.blackEgg] {
            for frame in [egg.idle, egg.blink, egg.study1, egg.study2, egg.sleep, egg.happy] {
                #expect(frame.count == 16)
                #expect(frame.allSatisfy { $0.count == 16 && $0.allSatisfy { $0 == "." || $0 == "#" } })
            }
            #expect(egg.isEgg)
        }
        #expect(EggSlot.all.count == 17)
        #expect(EggSlot(productID: "dev.noky.den.egg.white.2")?.color == .white)
        #expect(EggSlot(productID: "unknown") == nil)
    }
}

struct FocusContributionTests {
    @Test @MainActor func originalDurationIsCapturedOnceAndManualEntriesAreExcluded() throws {
        let schema = Schema([FocusSession.self, FocusTag.self, FocusContribution.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let session = FocusSession(startedAt: .distantPast, endedAt: Date.distantPast.addingTimeInterval(1800))
        let manual = FocusSession(startedAt: .distantPast, endedAt: Date.distantPast.addingTimeInterval(99_999), isManual: true)
        context.insert(session)
        context.insert(manual)
        FocusContribution.capture(session, context: context)
        FocusContribution.capture(manual, context: context)
        session.endedAt = session.startedAt.addingTimeInterval(9999)
        FocusContribution.capture(session, context: context)
        try context.save()
        let contributions = try context.fetch(FetchDescriptor<FocusContribution>())
        #expect(contributions.count == 1)
        #expect(contributions.first?.seconds == 1800)
        context.delete(session)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<FocusContribution>()) == 1)
    }
}

/// 測試用：固定種子的亂數，結果可以重現。
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

