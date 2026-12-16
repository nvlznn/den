import Foundation
import SwiftData
import Testing
@testable import Den

@MainActor
struct SnapshotAndSyncTests {
    private let boundary = DayBoundary(hour: 4)
    private let now: Date
    private let ids = PetSprites.characters.map(\.id)

    init() {
        now = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!
    }

    private func at(dayOffset: Int, hour: Int) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: dayOffset, to: now)!
        return Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    }

    private func session(_ start: Date, minutes: Double, manual: Bool = false, character: String? = nil) -> FocusSession {
        FocusSession(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), characterID: character, isManual: manual)
    }

    // MARK: - Widget

    @Test func widgetCountsTodayIncludingManualButLevelExcludesIt() {
        let sessions = [
            session(at(dayOffset: 0, hour: 9), minutes: 60),
            session(at(dayOffset: 0, hour: 10), minutes: 30, manual: true),
            session(at(dayOffset: -1, hour: 9), minutes: 120),
        ]
        let snapshot = WidgetSnapshot.make(sessions: sessions, collection: nil, selectedCharacterID: "mochi",
                                           boundary: boundary, now: now)
        #expect(snapshot.todaySeconds == 90 * 60)
        #expect(snapshot.todaySessions == 2)
        #expect(snapshot.level == 0)
        #expect(abs(snapshot.progressToNext - 0.6) < 0.0001)
        #expect(snapshot.secondsToNext == 2 * 3600)
        #expect(snapshot.day == boundary.startOfDay(now))
        #expect(snapshot.characterID == "egg")
    }

    @Test func widgetShowsEggUntilHatched() throws {
        var collection = CharacterCollection(shuffledIDs: ids)
        let claimed = collection.claimFreeEgg(color: .white)
        let id = try #require(claimed)
        let egg = WidgetSnapshot.make(sessions: [], collection: collection, selectedCharacterID: id, boundary: boundary, now: now)
        #expect(egg.characterID == EggColor.white.spriteID)
        _ = collection.hatch(id)
        let hatched = WidgetSnapshot.make(sessions: [], collection: collection, selectedCharacterID: id, boundary: boundary, now: now)
        #expect(hatched.characterID == id)
    }

    @Test func earlyMorningBelongsToYesterday() {
        // 換日時間是 4 點：凌晨 2 點的紀錄算前一天。
        let late = session(at(dayOffset: 1, hour: 2), minutes: 30)
        let snapshot = WidgetSnapshot.make(sessions: [late], collection: nil, selectedCharacterID: "mochi",
                                           boundary: boundary, now: at(dayOffset: 1, hour: 3))
        #expect(snapshot.todaySeconds == 30 * 60)
        #expect(snapshot.day == boundary.startOfDay(now))
    }

    @Test func snapshotResetsTodayOnANewDay() throws {
        let snapshot = WidgetSnapshot(day: boundary.startOfDay(now), todaySeconds: 3600, todaySessions: 2,
                                      characterID: "mochi", level: 3, progressToNext: 0.5, secondsToNext: 9000)
        #expect(snapshot.asOf(now, boundary: boundary) == snapshot)
        let tomorrow = snapshot.asOf(at(dayOffset: 1, hour: 12), boundary: boundary)
        #expect(tomorrow.todaySeconds == 0 && tomorrow.todaySessions == 0)
        #expect(tomorrow.level == 3 && tomorrow.characterID == "mochi")

        let data = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: data) == snapshot)
    }

    @Test func emptySnapshotIsAnEggAtLevelZero() {
        let empty = WidgetSnapshot.empty(on: now, boundary: boundary)
        #expect(empty.characterID == "egg")
        #expect(empty.level == 0 && empty.todaySeconds == 0)
        #expect(empty.secondsToNext == Level.secondsPerLevel)
    }

    // MARK: - 跨裝置設定

    @Test func settingsPullOnlyWritesDifferences() {
        let cloud: [SettingsSync.Key: Any] = [.characterID: "mochi", .focusMinutes: 25, .selectedTagID: "abc"]
        let local: [SettingsSync.Key: Any] = [.characterID: "orb", .focusMinutes: 25]
        let updates = SettingsSync.updates(cloud: { cloud[$0] }, local: { local[$0] })
        let keys = Set(updates.map(\.key))
        #expect(keys == [.characterID, .selectedTagID])
        #expect(updates.first { $0.key == .characterID }?.value as? String == "mochi")
    }

    @Test func settingsPullClampsDayStartHour() {
        let clamped = SettingsSync.updates(cloud: { $0 == .dayStartHour ? 9 : nil }, local: { _ in nil })
        #expect(clamped.count == 1)
        #expect(clamped.first?.value as? Int == DayBoundary.hours.upperBound)

        // 不是整數的換日時間不收。
        #expect(SettingsSync.updates(cloud: { $0 == .dayStartHour ? "4" : nil }, local: { _ in nil }).isEmpty)
        // 修正後跟本機一樣就不寫。
        #expect(SettingsSync.updates(cloud: { $0 == .dayStartHour ? 9 : nil }, local: { _ in 5 }).isEmpty)
    }

    @Test func nothingInTheCloudChangesNothing() {
        #expect(SettingsSync.updates(cloud: { _ in nil }, local: { _ in "x" }).isEmpty)
    }

    // MARK: - 朋友看到的角色與數字

    @Test func friendsSeeEggUntilHatched() throws {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        #expect(SocialSnapshot.characterID(libraries: [], selected: "mochi") == "egg")

        var collection = CharacterCollection(shuffledIDs: ids)
        let claimed = collection.claimFreeEgg(color: .black)
        let id = try #require(claimed)
        let library = CharacterLibrary(collection: collection)
        container.mainContext.insert(library)
        #expect(SocialSnapshot.characterID(libraries: [library], selected: id) == EggColor.black.spriteID)
        _ = collection.hatch(id)
        library.collection = collection
        #expect(SocialSnapshot.characterID(libraries: [library], selected: id) == id)
    }

    @Test func friendsStatsSkipManualRecords() {
        let sessions = [
            session(at(dayOffset: 0, hour: 9), minutes: 60),
            session(at(dayOffset: 0, hour: 11), minutes: 45, manual: true),
        ]
        let stats = SocialSnapshot.stats(sessions: sessions, boundary: boundary, now: now)
        #expect(stats.today(at: now) == 3600)
    }

    // MARK: - Live Activity

    @Test func liveActivityStateSurvivesSaving() throws {
        let state = FocusActivityAttributes.ContentState(
            startedAt: now, endsAt: now.addingTimeInterval(1500), pausedAt: nil, pausedText: nil,
            appearance: "glass", displayCharacterID: "egg.white", tagName: "Study"
        )
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(FocusActivityAttributes.ContentState.self, from: data) == state)
    }

    @Test func oldLiveActivityStateWithoutNewFieldsStillDecodes() throws {
        // 舊版只存了開始時間；後來加的欄位都要能缺。
        let json = #"{"startedAt": 700000000}"#
        let state = try JSONDecoder().decode(FocusActivityAttributes.ContentState.self, from: Data(json.utf8))
        #expect(state.endsAt == nil && state.appearance == nil && state.tagName == nil)
        // 沒有樣式欄位的舊 Live Activity 也要是 Liquid Glass。
        #expect(state.usesGlass)
    }

    @Test func liveActivityIsGlassUnlessClassicIsChosen() {
        func state(_ appearance: String?) -> FocusActivityAttributes.ContentState {
            .init(startedAt: now, endsAt: nil, pausedAt: nil, pausedText: nil, appearance: appearance)
        }
        #expect(state(nil).usesGlass)
        #expect(state("glass").usesGlass)
        #expect(state("something-new").usesGlass)
        #expect(!state("classic").usesGlass)
        #expect(LiveActivityAppearance.default == LiveActivityAppearance.glass)
    }
}
