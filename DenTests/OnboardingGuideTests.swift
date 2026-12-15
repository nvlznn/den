import Foundation
import SwiftData
import Testing
@testable import Den

/// 新手導覽什麼時候出現；以前 iCloud 帶回舊資料的新安裝會整個跳過導覽。
struct OnboardingGuideTests {
    private func freshDefaults() -> UserDefaults {
        let name = "OnboardingGuideTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func catchUp(startedEmpty: Bool = true, alreadyStarted: Bool = false, hasLibrary: Bool = true,
                         needsFirstEgg: Bool = false, waitingDone: Bool = true) -> Bool {
        OnboardingGuide.needsCatchUp(startedEmpty: startedEmpty, alreadyStarted: alreadyStarted,
                                     hasLibrary: hasLibrary, needsFirstEgg: needsFirstEgg, waitingDone: waitingDone)
    }

    // MARK: - 補看的條件

    @Test func reinstallWithICloudDataCatchesUp() {
        #expect(catchUp())
    }

    @Test func brandNewUserWaitsForTheEggPage() {
        // 選蛋頁選完會自己跳導覽。
        #expect(!catchUp(needsFirstEgg: true))
    }

    @Test func updatingUserNeverCatchesUp() {
        // 從舊版更新：打開時資料就在，不會出現等待畫面。
        #expect(!catchUp(startedEmpty: false))
    }

    @Test func guideAlreadyStartedOnThisDevice() {
        #expect(!catchUp(alreadyStarted: true))
    }

    @Test func waitsForLibraryAndWaitingAnimation() {
        #expect(!catchUp(hasLibrary: false))
        #expect(!catchUp(waitingDone: false))
    }

    // MARK: - 這台裝置有沒有開始過導覽

    @Test func hasStartedOnlyWhenKeyExists() {
        let defaults = freshDefaults()
        #expect(!OnboardingGuide.hasStarted(defaults: defaults))
        defaults.set(true, forKey: OnboardingGuide.key)
        #expect(OnboardingGuide.hasStarted(defaults: defaults))
        // 看完導覽會寫回 false，仍然算開始過，不會再補看。
        defaults.set(false, forKey: OnboardingGuide.key)
        #expect(OnboardingGuide.hasStarted(defaults: defaults))
    }

    // MARK: - 舊版更新才提示「Levels Are Now Shared」

    @Test func sharedLevelNoticeSkipsFreshInstalls() {
        let defaults = freshDefaults()
        SharedLevelNotice.prepare(defaults: defaults)
        #expect(!SharedLevelNotice.isPending(defaults: defaults))
    }

    @Test func sharedLevelNoticeIsPendingForUpdates() {
        let defaults = freshDefaults()
        defaults.set(false, forKey: OnboardingGuide.key)
        SharedLevelNotice.prepare(defaults: defaults)
        #expect(SharedLevelNotice.isPending(defaults: defaults))
        SharedLevelNotice.markDone(defaults: defaults)
        #expect(!SharedLevelNotice.isPending(defaults: defaults))
    }

    @Test func sharedLevelNoticeDecidesOnlyOnce() {
        let defaults = freshDefaults()
        SharedLevelNotice.prepare(defaults: defaults)
        // 之後選蛋寫入了導覽的 key，下次打開也不會變成「更新」。
        defaults.set(false, forKey: OnboardingGuide.key)
        SharedLevelNotice.prepare(defaults: defaults)
        #expect(!SharedLevelNotice.isPending(defaults: defaults))
    }

    @Test func levelChangedNeedsTwoCharacters() {
        #expect(!SharedLevelNotice.levelChanged(totals: [:]))
        #expect(!SharedLevelNotice.levelChanged(totals: ["mochi": 3600, "orb": 0]))
        #expect(SharedLevelNotice.levelChanged(totals: ["mochi": 3600, "orb": 60]))
    }

    // MARK: - 實際的資料：誰會經過選蛋頁

    @MainActor
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    @Test @MainActor func emptyDeviceGoesThroughEggPage() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let library = try CharacterLibrary.prepare(in: context)
        #expect(library.collection.needsFirstEgg)
        #expect(!catchUp(needsFirstEgg: library.collection.needsFirstEgg))
    }

    @Test @MainActor func syncedRecordsSkipEggPageSoGuideCatchesUp() throws {
        let container = try makeContainer()
        let context = container.mainContext
        // iCloud 先帶回了以前的專注紀錄。
        context.insert(FocusSession(startedAt: .distantPast, endedAt: Date.distantPast.addingTimeInterval(1800), characterID: "mochi"))
        let library = try CharacterLibrary.prepare(in: context)
        #expect(!library.collection.needsFirstEgg)
        #expect(catchUp(needsFirstEgg: library.collection.needsFirstEgg))
    }

    @Test @MainActor func manualRecordsAloneStillShowEggPage() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(FocusSession(startedAt: .distantPast, endedAt: Date.distantPast.addingTimeInterval(1800), characterID: "mochi", isManual: true))
        #expect(try CharacterLibrary.prepare(in: context).collection.needsFirstEgg)
    }

    @Test @MainActor func olderSyncedLibraryReplacesEggPageMidChoice() throws {
        let container = try makeContainer()
        let context = container.mainContext
        // 等太久先建了一份新的，正在選蛋……
        let local = try CharacterLibrary.prepare(in: context)
        #expect(local.collection.needsFirstEgg)
        // ……這時 iCloud 才把以前那份（已經選過蛋）同步進來。
        var synced = CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))
        _ = synced.claimFreeEgg(color: .white)
        let old = CharacterLibrary(collection: synced)
        old.createdAt = .distantPast
        context.insert(old)
        try context.save()
        let current = try #require(CharacterLibrary.current(in: context))
        #expect(current.id == old.id)
        // 選蛋頁消失了，導覽要補看。
        #expect(catchUp(needsFirstEgg: current.collection.needsFirstEgg))
    }
}
