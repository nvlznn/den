import Foundation
import SwiftData
import Testing
@testable import Den

/// 手機空間滿了、存不進去時：要丟出錯誤（畫面會跳提示），而且資料維持原樣。
/// 以前會假裝成功，重開 app 才發現沒存到。
@Suite(.serialized)
@MainActor
struct SaveFailureTests {
    private let container: ModelContainer
    private let defaults: UserDefaults
    /// 已經孵化、可以改名的角色。
    private let characterID: String
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var context: ModelContext { container.mainContext }

    init() throws {
        defaults = try TemporaryDefaults.make()
        var hatched = ""
        container = try FullDisk.container { context in
            let study = FocusTag(name: "Study", order: 0), work = FocusTag(name: "Work", order: 1)
            [study, work].forEach(context.insert)
            let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
            // 再 10 分鐘就升級、孵化。
            context.insert(FocusSession(startedAt: start, endedAt: start.addingTimeInterval(Level.secondsPerLevel - 600),
                                        tag: work, characterID: "mochi"))
            let orphan = FocusSession(startedAt: start.addingTimeInterval(-600), endedAt: start, tag: nil, isManual: true)
            orphan.tagName = "Gym"
            context.insert(orphan)
            var collection = CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))
            hatched = collection.claimFreeEgg(color: .white) ?? ""
            _ = collection.hatch(hatched)
            context.insert(CharacterLibrary(collection: collection))
        }
        characterID = hatched
    }

    private func tags() throws -> [FocusTag] { try context.fetch(FetchDescriptor<FocusTag>(sortBy: [SortDescriptor(\.order)])) }
    private func sessions() throws -> [FocusSession] { try context.fetch(FetchDescriptor<FocusSession>(sortBy: [SortDescriptor(\.startedAt)])) }
    private func library() throws -> CharacterLibrary { try #require(CharacterLibrary.current(in: context)) }

    @Test func recordsStayAsTheyWere() throws {
        #expect(throws: (any Error).self) { try RecordEditing.add(startedAt: start, minutes: 25, tagID: nil, context: context) }
        #expect(try sessions().count == 2)

        let record = try #require(try sessions().last)
        let study = try #require(try tags().first)
        #expect(throws: (any Error).self) {
            try RecordEditing.update(record, startedAt: start.addingTimeInterval(60), minutes: 5, tagID: study.id, context: context)
        }
        #expect(record.startedAt == start && record.duration == Level.secondsPerLevel - 600)
        #expect(record.tag?.name == "Work" && record.tagName == "Work")

        #expect(throws: (any Error).self) { try RecordEditing.delete(record, context: context) }
        #expect(try sessions().count == 2)
        #expect(!context.hasChanges)
    }

    @Test func tagsStayAsTheyWere() throws {
        #expect(throws: (any Error).self) { try TagMaintenance.add(name: "Gym", context: context) }
        #expect(try sessions().first?.tag == nil)
        let work = try #require(try tags().last)
        #expect(throws: (any Error).self) { try TagMaintenance.rename(work, to: "Job", context: context) }
        #expect(work.name == "Work")
        #expect(try sessions().last?.tagName == "Work")
        #expect(throws: (any Error).self) { try TagMaintenance.reorder(try tags().reversed(), context: context) }
        #expect(throws: (any Error).self) { try TagMaintenance.delete(work, context: context) }
        #expect(try tags().map(\.name) == ["Study", "Work"])
        #expect(try sessions().last?.tag?.name == "Work")
        #expect(!context.hasChanges)
    }

    @Test func charactersStayAsTheyWere() throws {
        let library = try library()
        let before = library.collection
        #expect(throws: (any Error).self) { try library.claimEgg(.friends, at: 5, color: .black, context: context) }
        #expect(library.collection == before)
        #expect(throws: (any Error).self) { try library.rename(characterID, to: "Pal", context: context) }
        #expect(library.collection == before)
    }

    /// 按 End 存不進去：計時、提醒、Live Activity 都繼續，時間不會不見。
    @Test func endingKeepsTheTimerRunning() throws {
        let presence = FakeTimerPresence(), otherDevices = FakeOtherDevices()
        var now = start.addingTimeInterval(86_400)
        let controller = FocusController(timer: FocusTimer(defaults: defaults), presence: presence,
                                         otherDevices: otherDevices, defaults: defaults, now: { now })
        controller.start(focusMinutes: 25, tag: try tags().first, character: PetSprites.character(id: "mochi"))
        let running = controller.timer.active
        now += 1800

        #expect(throws: (any Error).self) { try controller.endTapped(context: context) }
        #expect(running != nil && controller.timer.active == running)
        #expect(presence.shown == running && presence.alerts == running && otherDevices.published == running)
        #expect(controller.celebration == nil && controller.stops == 0)
        #expect(try sessions().count == 2)
        #expect(FocusTimer(defaults: defaults).active == running, "reopening Den must still show the timer")
    }

    /// 幫新夥伴取的名字存不進去：慶祝畫面留著，可以再試一次。
    @Test func namingKeepsTheCelebrationOpen() throws {
        let controller = FocusController(timer: FocusTimer(defaults: defaults), presence: FakeTimerPresence(),
                                         otherDevices: FakeOtherDevices(), defaults: defaults)
        let hatched = Celebration(characterID: characterID, duration: 1800, levelBefore: 0, levelAfter: 1, characterName: "Mochi", totalFocus: Level.secondsPerLevel, didHatch: true)
        controller.celebration = hatched
        #expect(throws: (any Error).self) { try controller.finishCelebration(naming: "Pal", context: context) }
        #expect(controller.celebration != nil && controller.pendingReview == nil)
    }

    /// 付了錢但存不進去：不能跟 Apple 說已經交付，不然這顆蛋就不見了。
    @Test func paidEggIsNotFinishedUntilItIsSaved() async throws {
        let intent = EggPurchase(color: .black, characterID: try #require(EggColor.black.characterIDs.first))
        let token = intent.id
        let container = try FullDisk.container {
            $0.insert(CharacterLibrary(collection: CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))))
            $0.insert(intent)
        }
        let context = container.mainContext
        let gateway = FakePaymentGateway()
        gateway.buy(token: token)
        let store = EggStore(gateway: gateway)
        await store.load(context: context)
        #expect(gateway.finishedCount == 0)
        #expect(store.message != nil)
        let saved = try #require(try context.fetch(FetchDescriptor<EggPurchase>()).first)
        #expect(!saved.isDelivered && saved.transactionID.isEmpty)
        #expect(CharacterLibrary.current(in: context)?.collection.purchasedIDs.isEmpty == true)
    }

    /// 打開 app 補資料時存不進去：丟出錯誤，角色資料維持原樣。
    @Test func openingDenKeepsCharactersAsTheyWere() throws {
        let before = try library().collection
        #expect(throws: (any Error).self) {
            try LibraryRefresh.run(selectedCharacterID: characterID, syncedSelection: nil, legacyEggs: [],
                                   purchases: [], sessions: try sessions(), context: context)
        }
        #expect(try library().collection == before)
        #expect(try context.fetchCount(FetchDescriptor<FocusContribution>()) == 0)
        #expect(!context.hasChanges)
    }
}
