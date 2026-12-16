import Foundation
import SwiftData
import Testing
@testable import Den

/// 開始 → 結束 → 存檔 → 升級／孵化 → 取名 → 問評分，整條流程用記憶體資料庫跑。
@Suite(.serialized)
@MainActor
struct FocusControllerTests {
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private let defaults: UserDefaults
    private let controller: FocusController
    private let library: CharacterLibrary
    private let tag: FocusTag
    private let characterID: String

    init() throws {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self, EggPurchase.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        defaults = UserDefaults(suiteName: "FocusControllerTests-\(UUID().uuidString)")!
        controller = FocusController(timer: FocusTimer(defaults: defaults),
                                     otherDevices: OtherDeviceTimers(defaults: defaults))
        var collection = CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))
        let claimed = collection.claimFreeEgg(color: .white)
        characterID = try #require(claimed)
        library = CharacterLibrary(collection: collection)
        tag = FocusTag(name: "Study", order: 0)
        container.mainContext.insert(library)
        container.mainContext.insert(tag)
        try container.mainContext.save()
        for moment in [FocusController.ReviewMoment.welcome, .hatch, .levelUp] {
            UserDefaults.standard.removeObject(forKey: moment.rawValue)
        }
    }

    private func sessions() throws -> [FocusSession] {
        try context.fetch(FetchDescriptor<FocusSession>(sortBy: [SortDescriptor(\.startedAt)]))
    }

    /// 從 `minutesAgo` 分鐘前開始計時，然後按 End。回傳按完 End 之後量到的時間：
    /// 實際的結束時間一定不晚於它，所以時長有確定的上下限，機器再慢也不會讓測試時好時壞。
    @discardableResult
    private func focus(minutesAgo: Double, tagID: UUID? = nil, character: String? = nil) -> Date {
        controller.timer.start(.stopwatch, tagID: tagID ?? tag.id, characterID: character ?? characterID,
                               at: .now.addingTimeInterval(-minutesAgo * 60))
        controller.endTapped(context: context)
        return .now
    }

    @Test func endSavesTheSessionAndCelebrates() throws {
        let before = Date.now
        let measuredAfter = focus(minutesAgo: 30)
        let saved = try sessions()
        #expect(saved.count == 1)
        #expect(saved.first?.tag?.id == tag.id)
        #expect(saved.first?.characterID == characterID)
        // 開始時間在 `before` 之後算起的 30 分鐘前，所以至少 30 分鐘；最多是量到的實際經過時間。
        let duration = saved.first?.duration ?? 0
        #expect(duration >= 1800 - 1)
        #expect(duration <= measuredAfter.timeIntervalSince(before) + 1800 + 1)
        #expect(saved.first?.isManual == false)
        #expect(try context.fetchCount(FetchDescriptor<FocusContribution>()) == 1)

        let celebration = try #require(controller.celebration)
        #expect(!celebration.didHatch && !celebration.didLevelUp)
        #expect(celebration.characterID == EggColor.white.spriteID)
        #expect(controller.timer.active == nil)
        #expect(controller.stops == 1 && controller.celebrations == 1)
    }

    @Test func tooShortSessionsAreDropped() throws {
        controller.timer.start(.stopwatch, tagID: tag.id, characterID: characterID, at: .now.addingTimeInterval(-5))
        controller.endTapped(context: context)
        #expect(try sessions().isEmpty)
        #expect(controller.celebration == nil)
        #expect(controller.timer.active == nil)
    }

    @Test func abortLeavesNoRecord() throws {
        controller.timer.start(.stopwatch, tagID: tag.id, characterID: characterID, at: .now.addingTimeInterval(-1800))
        controller.abort()
        #expect(controller.timer.active == nil)
        #expect(try sessions().isEmpty)
        #expect(controller.celebration == nil)
        // 沒在計時時按 End 什麼都不做。
        controller.endTapped(context: context)
        #expect(controller.stops == 1)
    }

    @Test func deletedTagFallsBackToTheFirstTag() throws {
        focus(minutesAgo: 10, tagID: UUID())
        #expect(try sessions().first?.tag?.id == tag.id)
    }

    @Test func onlyTheGapNextToAnotherDevicesRecordIsSaved() throws {
        // 另一台已經存了前半段。
        let otherStart = Date.now.addingTimeInterval(-1800)
        let otherEnd = otherStart.addingTimeInterval(900)
        context.insert(FocusSession(startedAt: otherStart, endedAt: otherEnd, tag: tag, characterID: characterID))
        try context.save()
        let measuredAfter = focus(minutesAgo: 30)
        let saved = try sessions()
        #expect(saved.count == 2)
        // 只存接在另一台紀錄後面的那一段：從 otherEnd 到按下 End，至少 15 分鐘，最多是量到的實際經過時間。
        let upper = measuredAfter.timeIntervalSince(otherEnd) + 1
        #expect(saved[1].duration >= 900 - 1)
        #expect(saved[1].duration <= upper)
        let celebrated = controller.celebration?.duration ?? 0
        #expect(celebrated >= 900 - 1)
        #expect(celebrated <= upper)
    }

    @Test func crossingALevelHatchesTheEggAndNamingIsSaved() throws {
        // 已經 4 小時 50 分，再 20 分鐘就跨過 Lv 1。
        let earlier = Date.now.addingTimeInterval(-86_400)
        context.insert(FocusSession(startedAt: earlier, endedAt: earlier.addingTimeInterval(Level.secondsPerLevel - 600),
                                    tag: tag, characterID: characterID))
        try context.save()

        focus(minutesAgo: 20)
        let celebration = try #require(controller.celebration)
        #expect(celebration.didHatch)
        #expect(celebration.levelBefore == 0 && celebration.levelAfter == 1)
        #expect(celebration.characterID == characterID)
        #expect(library.collection.displayID(for: characterID) == characterID)

        controller.finishCelebration(naming: "Pal", context: context)
        #expect(controller.celebration == nil)
        #expect(library.collection.name(for: characterID) == "Pal")
        #expect(controller.pendingReview == .hatch)
    }

    @Test func manualRecordsDoNotCountTowardLevels() throws {
        let earlier = Date.now.addingTimeInterval(-86_400)
        let manual = FocusSession(startedAt: earlier, endedAt: earlier.addingTimeInterval(Level.secondsPerLevel),
                                  tag: tag, characterID: characterID, isManual: true)
        context.insert(manual)
        try context.save()
        focus(minutesAgo: 20)
        #expect(controller.celebration?.levelAfter == 0)
        #expect(controller.celebration?.didHatch == false)
    }

    @Test func levelUpWithoutHatchAsksAfterLevelUp() throws {
        // 這隻已經孵化過，再升一級只是升級。
        var collection = library.collection
        _ = collection.hatch(characterID)
        library.collection = collection
        let earlier = Date.now.addingTimeInterval(-86_400)
        context.insert(FocusSession(startedAt: earlier, endedAt: earlier.addingTimeInterval(2 * Level.secondsPerLevel - 600),
                                    tag: tag, characterID: characterID))
        try context.save()

        focus(minutesAgo: 20)
        let celebration = try #require(controller.celebration)
        #expect(celebration.didLevelUp && !celebration.didHatch)
        controller.finishCelebration(naming: "Ignored", context: context)
        #expect(controller.pendingReview == .levelUp)
        // 沒孵化就不改名。
        #expect(library.collection.name(for: characterID) == PetSprites.character(id: characterID).name)
    }

    @Test func reviewIsAskedOnlyOncePerMoment() {
        FocusController.ReviewMoment.welcome.markAsked()
        controller.askForReview(after: .welcome)
        #expect(controller.pendingReview == nil)
        UserDefaults.standard.removeObject(forKey: FocusController.ReviewMoment.welcome.rawValue)
        controller.askForReview(after: .welcome)
        #expect(controller.pendingReview == .welcome)
    }

    @Test func changingTagWhileFocusingKeepsTheLastTag() throws {
        let work = FocusTag(name: "Work", order: 1)
        context.insert(work)
        try context.save()
        controller.timer.start(.stopwatch, tagID: tag.id, characterID: characterID, at: .now.addingTimeInterval(-600))
        controller.changeTag(to: work)
        #expect(controller.timer.active?.tagID == work.id)
        controller.endTapped(context: context)
        #expect(try sessions().first?.tag?.id == work.id)
    }

    @Test func petTapMakesThePetHappy() {
        controller.petTapped()
        #expect(controller.happySince != nil)
        #expect(controller.petTaps == 1)
    }
}
