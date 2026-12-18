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
    private let presence = FakeTimerPresence()
    private let otherDevices = FakeOtherDevices()
    private let library: CharacterLibrary
    private let tag: FocusTag
    private let characterID: String
    /// 這個測試裡的「現在」：固定不動，所以時長是精確的，跟機器快慢無關。
    private let now: Date

    init() throws {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self, EggPurchase.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        defaults = try TemporaryDefaults.make()
        let clock = Date.now
        now = clock
        controller = FocusController(timer: FocusTimer(defaults: defaults), presence: presence,
                                     otherDevices: otherDevices,
                                     defaults: defaults, now: { clock })
        var collection = CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))
        let claimed = collection.claimFreeEgg(color: .white)
        characterID = try #require(claimed)
        library = CharacterLibrary(collection: collection)
        tag = FocusTag(name: "Study", order: 0)
        container.mainContext.insert(library)
        container.mainContext.insert(tag)
        try container.mainContext.save()
    }

    private func sessions() throws -> [FocusSession] {
        try context.fetch(FetchDescriptor<FocusSession>(sortBy: [SortDescriptor(\.startedAt)]))
    }

    /// 從 `minutesAgo` 分鐘前開始計時，然後按 End。
    private func focus(minutesAgo: Double, tagID: UUID? = nil, character: String? = nil) throws {
        controller.timer.start(.stopwatch, tagID: tagID ?? tag.id, characterID: character ?? characterID,
                               at: now.addingTimeInterval(-minutesAgo * 60))
        try controller.endTapped(context: context)
    }

    @Test func endSavesTheSessionAndCelebrates() throws {
        try focus(minutesAgo: 30)
        let saved = try sessions()
        #expect(saved.count == 1)
        #expect(saved.first?.tag?.id == tag.id)
        #expect(saved.first?.characterID == characterID)
        #expect(saved.first?.duration == 1800)
        #expect(saved.first?.isManual == false)
        #expect(try context.fetchCount(FetchDescriptor<FocusContribution>()) == 1)

        let celebration = try #require(controller.celebration)
        #expect(!celebration.didHatch && !celebration.didLevelUp)
        #expect(celebration.characterID == EggColor.white.spriteID)
        #expect(controller.timer.active == nil)
        #expect(controller.stops == 1 && controller.celebrations == 1)
    }

    @Test func pausingAndEndingKeepAlertsAndLiveActivityInSync() throws {
        controller.start(focusMinutes: 25, tag: tag, character: PetSprites.character(id: characterID))
        #expect(presence.shown == controller.timer.active)
        #expect(presence.alerts == controller.timer.active)
        #expect(presence.tagName == "Study")
        #expect(otherDevices.published == controller.timer.active)

        controller.togglePause()
        #expect(presence.shown?.isPaused == true)
        #expect(presence.alerts?.isPaused == true)
        controller.togglePause()
        #expect(presence.alerts?.isPaused == false)
        #expect(presence.tagName == "Study")

        try controller.endTapped(context: context)
        #expect(presence.shown == nil)
        #expect(presence.alerts == nil)
        #expect(otherDevices.published == nil)
    }

    @Test func abortingCancelsAlertsAndLiveActivity() {
        controller.start(focusMinutes: 25, tag: tag, character: PetSprites.character(id: characterID))
        controller.abort()
        #expect(presence.shown == nil)
        #expect(presence.alerts == nil)
        #expect(otherDevices.published == nil)
    }

    @Test func changingTheAppearanceRefreshesOnlyARunningTimer() {
        controller.appearanceChanged()
        #expect(presence.updates == 0)
        controller.start(focusMinutes: 25, tag: tag, character: PetSprites.character(id: characterID))
        controller.appearanceChanged()
        #expect(presence.updates == 1)
        #expect(presence.tagName == "Study")
    }

    @Test func revokedAlarmPermissionReschedulesTheAlert() {
        controller.start(focusMinutes: 25, tag: tag, character: PetSprites.character(id: characterID))
        controller.sceneBecameActive()
        #expect(presence.alertSyncs == 1)
        presence.isAlarmRevoked = true
        controller.sceneBecameActive()
        #expect(presence.alertSyncs == 2)
        #expect(presence.alerts == controller.timer.active)
    }

    @Test func changingAlertSettingsReschedulesTheRunningCountdown() {
        controller.start(focusMinutes: 25, tag: tag, character: PetSprites.character(id: characterID))
        #expect(presence.alertSyncs == 1)
        controller.alertSettingsChanged()
        #expect(presence.alertSyncs == 2)
        #expect(presence.alerts == controller.timer.active)
    }

    @Test func tooShortSessionsAreDropped() throws {
        controller.timer.start(.stopwatch, tagID: tag.id, characterID: characterID, at: now.addingTimeInterval(-5))
        try controller.endTapped(context: context)
        #expect(try sessions().isEmpty)
        #expect(controller.celebration == nil)
        #expect(controller.timer.active == nil)
    }

    @Test func abortLeavesNoRecord() throws {
        controller.timer.start(.stopwatch, tagID: tag.id, characterID: characterID, at: now.addingTimeInterval(-1800))
        controller.abort()
        #expect(controller.timer.active == nil)
        #expect(try sessions().isEmpty)
        #expect(controller.celebration == nil)
        // 沒在計時時按 End 什麼都不做。
        try controller.endTapped(context: context)
        #expect(controller.stops == 1)
    }

    @Test func deletedTagFallsBackToTheFirstTag() throws {
        try focus(minutesAgo: 10, tagID: UUID())
        #expect(try sessions().first?.tag?.id == tag.id)
    }

    @Test func onlyTheGapNextToAnotherDevicesRecordIsSaved() throws {
        // 另一台已經存了前半段。
        let otherStart = now.addingTimeInterval(-1800)
        let otherEnd = otherStart.addingTimeInterval(900)
        context.insert(FocusSession(startedAt: otherStart, endedAt: otherEnd, tag: tag, characterID: characterID))
        try context.save()
        try focus(minutesAgo: 30)
        let saved = try sessions()
        #expect(saved.count == 2)
        // 只存接在另一台紀錄後面的那一段：15 分鐘。
        #expect(saved[1].duration == 900)
        #expect(controller.celebration?.duration == 900)
    }

    @Test func crossingALevelHatchesTheEggAndNamingIsSaved() throws {
        // 已經 4 小時 50 分，再 20 分鐘就跨過 Lv 1。
        let earlier = now.addingTimeInterval(-86_400)
        context.insert(FocusSession(startedAt: earlier, endedAt: earlier.addingTimeInterval(Level.secondsPerLevel - 600),
                                    tag: tag, characterID: characterID))
        try context.save()

        try focus(minutesAgo: 20)
        let celebration = try #require(controller.celebration)
        #expect(celebration.didHatch)
        #expect(celebration.levelBefore == 0 && celebration.levelAfter == 1)
        #expect(celebration.characterID == characterID)
        // 升級的分享圖片寫的總時間：之前的 4 小時 50 分加這次 20 分。
        #expect(celebration.totalFocus == Level.secondsPerLevel + 600)
        #expect(library.collection.displayID(for: characterID) == characterID)

        try controller.finishCelebration(naming: "Pal", context: context)
        #expect(controller.celebration == nil)
        #expect(library.collection.name(for: characterID) == "Pal")
        #expect(controller.pendingReview == .hatch)
    }

    @Test func manualRecordsDoNotCountTowardLevels() throws {
        let earlier = now.addingTimeInterval(-86_400)
        let manual = FocusSession(startedAt: earlier, endedAt: earlier.addingTimeInterval(Level.secondsPerLevel),
                                  tag: tag, characterID: characterID, isManual: true)
        context.insert(manual)
        try context.save()
        try focus(minutesAgo: 20)
        #expect(controller.celebration?.levelAfter == 0)
        #expect(controller.celebration?.didHatch == false)
    }

    @Test func levelUpWithoutHatchAsksAfterLevelUp() throws {
        // 這隻已經孵化過，再升一級只是升級。
        var collection = library.collection
        _ = collection.hatch(characterID)
        library.collection = collection
        let earlier = now.addingTimeInterval(-86_400)
        context.insert(FocusSession(startedAt: earlier, endedAt: earlier.addingTimeInterval(2 * Level.secondsPerLevel - 600),
                                    tag: tag, characterID: characterID))
        try context.save()

        try focus(minutesAgo: 20)
        let celebration = try #require(controller.celebration)
        #expect(celebration.didLevelUp && !celebration.didHatch)
        try controller.finishCelebration(naming: "Ignored", context: context)
        #expect(controller.pendingReview == .levelUp)
        // 沒孵化就不改名。
        #expect(library.collection.name(for: characterID) == PetSprites.character(id: characterID).name)
    }

    @Test func reviewIsAskedOnlyOncePerMoment() {
        controller.askForReview(after: .welcome)
        #expect(controller.pendingReview == .welcome)
        controller.reviewRequested()
        #expect(controller.pendingReview == nil)
        controller.askForReview(after: .welcome)
        #expect(controller.pendingReview == nil)
        controller.askForReview(after: .hatch)
        #expect(controller.pendingReview == .hatch)
    }

    @Test func changingTagWhileFocusingKeepsTheLastTag() throws {
        let work = FocusTag(name: "Work", order: 1)
        context.insert(work)
        try context.save()
        controller.timer.start(.stopwatch, tagID: tag.id, characterID: characterID, at: now.addingTimeInterval(-600))
        controller.changeTag(to: work)
        #expect(controller.timer.active?.tagID == work.id)
        try controller.endTapped(context: context)
        #expect(try sessions().first?.tag?.id == work.id)
    }

    @Test func petTapMakesThePetHappy() {
        controller.petTapped()
        #expect(controller.happySince == now)
        #expect(controller.petTaps == 1)
    }

    @Test func startAndPauseUseTheInjectedClock() throws {
        let character = try #require(PetSprites.characters.first)
        controller.start(focusMinutes: TimerMode.unlimitedMinutes, tag: tag, character: character)
        #expect(controller.timer.active?.startedAt == now)
        controller.togglePause()
        #expect(controller.timer.active?.pausedAt == now)
        controller.togglePause()
        #expect(controller.timer.active?.pausedTotal == 0)
        controller.abort()
    }
}
