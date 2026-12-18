import Foundation
import Observation
import SwiftData

/// 計時的動作與副作用：存檔、通知、Live Activity、寵物反應。
///
/// 放在最外層常駐，切到「紀錄」分頁時倒數到期也照樣處理。
@MainActor
@Observable
final class FocusController {
    let timer: FocusTimer
    /// 其他裝置的計時狀態；這台的狀態一變就寫上去。
    let otherDevices: any OtherDevices
    @ObservationIgnored private let presence: any TimerPresence
    @ObservationIgnored private let defaults: UserDefaults

    var happySince: Date?
    /// 專注結束後要顯示的慶祝畫面。
    var celebration: Celebration?
    /// 要請 App Store 跳評分視窗的時機。每個時機各問一次。
    enum ReviewMoment: String {
        /// 新手導覽最後的 Welcome to Den 之後。
        case welcome = "reviewRequestedAfterWelcome"
        /// 第一次孵化、取完名字之後。
        case hatch = "reviewRequested"
        /// 孵化以外的第一次升級（例如 Lv 1 → Lv 2）之後。
        case levelUp = "reviewRequestedAfterLevelUp"
    }

    /// 等著問評分的時機；RootView 等畫面收完才真的問。
    var pendingReview: ReviewMoment?

    func askForReview(after moment: ReviewMoment) {
        guard !defaults.bool(forKey: moment.rawValue) else { return }
        pendingReview = moment
    }

    /// 問過了，同一個時機不再問。
    func reviewRequested() {
        guard let pendingReview else { return }
        defaults.set(true, forKey: pendingReview.rawValue)
        self.pendingReview = nil
    }

    // Haptic 觸發器
    private(set) var petTaps = 0
    private(set) var celebrations = 0
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var pauseToggles = 0

    /// 現在的時間。正式版用系統時鐘；測試傳固定的時間，結果才不會隨機器快慢變動。
    @ObservationIgnored private let now: @MainActor () -> Date

    init(timer: FocusTimer, presence: any TimerPresence, otherDevices: any OtherDevices,
         defaults: UserDefaults = .standard, now: @escaping @MainActor () -> Date = { .now }) {
        self.timer = timer
        self.presence = presence
        self.otherDevices = otherDevices
        self.defaults = defaults
        self.now = now
    }

    // MARK: 開始與結束

    func start(focusMinutes: Int, tag: FocusTag?, character: PetCharacter, displayCharacterID: String? = nil) {
        let mode = TimerMode(focusMinutes: focusMinutes)
        timer.start(mode, tagID: tag?.id, characterID: character.id, at: now())
        starts += 1
        otherDevices.publish(timer.active)

        guard let active = timer.active else { return }
        presence.show(active, tagName: tag?.name, displayCharacterID: displayCharacterID)
        presence.syncAlerts(active)
    }

    /// 專注中換標籤，紀錄會歸在最後選的標籤。
    func changeTag(to tag: FocusTag?) {
        guard timer.active != nil else { return }
        timer.setTag(tag?.id)
        if let active = timer.active {
            presence.update(active, tagName: tag?.name)
        }
    }

    /// Live Activity 的外觀設定改了，正在顯示的那個跟著換。
    func appearanceChanged() {
        guard let active = timer.active else { return }
        presence.update(active, tagName: nil)
    }

    /// 提醒相關的設定改了（Timer Ends、鬧鐘模式、勿擾）：正在倒數的提醒照新設定重排。
    func alertSettingsChanged() {
        presence.syncAlerts(timer.active)
    }

    /// 暫停或繼續。暫停時取消倒數的提醒（時間凍結了），繼續時依剩餘時間重新排。
    func togglePause() {
        guard let active = timer.active else { return }
        pauseToggles += 1

        if active.isPaused {
            timer.resume(at: now())
            guard let resumed = timer.active else { return }
            presence.update(resumed, tagName: nil)
        } else {
            timer.pause(at: now())
            if let paused = timer.active {
                presence.update(paused, tagName: nil)
            }
        }
        presence.syncAlerts(timer.active)
    }

    /// 不管提早結束、剛好到、還是超時，已經過的時間都照樣存。
    /// 先存好才結束：存不進去就丟出錯誤，計時繼續，時間不會不見，可以再按一次 End。
    func endTapped(context: ModelContext) throws {
        guard let active = timer.active else { return }
        let saved = try record(active.finished(at: now()), context: context)
        stops += 1
        presence.syncAlerts(nil)
        presence.hide()
        timer.clear()
        otherDevices.publish(nil)
        guard let saved else { return }
        celebration = saved
        celebrations += 1
    }

    /// 放棄這次專注：不留下任何紀錄，也不顯示慶祝畫面。
    func abort() {
        guard timer.active != nil else { return }
        stops += 1
        presence.syncAlerts(nil)
        presence.hide()
        timer.clear()
        otherDevices.publish(nil)
    }

    /// App 啟動或回到前景。倒數時間到了不會自動結束，只有使用者按 End 才結束。
    func sceneBecameActive() {
        timer.restore()
        // 修正上次沒寫到的狀態（例如計時中 app 被砍掉），順便拉一次別台的。
        otherDevices.publish(timer.active)
        otherDevices.reload()
        if !timer.isRunning {
            presence.hide()
        }
        // 鬧鐘用不了了，這次倒數改用通知。
        if presence.turnOffAlarmModeIfRevoked() {
            presence.syncAlerts(timer.active)
        }
    }

    // MARK: 寵物

    func petTapped() {
        happySince = now()
        petTaps += 1
    }

    // MARK: 存檔

    /// 紀錄和孵化一起存。太短的直接丟掉，回傳 nil；存好回傳要顯示的慶祝畫面。
    private func record(_ finished: FinishedSession, context: ModelContext) throws -> Celebration? {
        guard finished.isWorthKeeping else { return nil }

        // 等級是玩家的，所有角色共用；時間還是記在陪著專注的這一隻身上。
        let characterID = finished.characterID ?? PetSprites.defaultCharacterID
        let sessions = try FocusSession.all(in: context)

        // 兩台裝置同時計時時，已經同步進來的紀錄是完整的，這一筆只填剩下的空檔。
        let taken = sessions.filter { !$0.isManual && $0.endedAt > $0.startedAt }
            .map { DateInterval(start: $0.startedAt, end: $0.endedAt) }
        let pieces = finished.fillingGaps(around: taken)
        guard !pieces.isEmpty else { return nil }
        let duration = pieces.reduce(0) { $0 + $1.duration }
        let before = Level(sessions: sessions)

        // 標籤被刪掉了或找不到時，補第一個，每筆紀錄一定要有標籤。
        let sessionTag = TagMaintenance.tagOrFallback(id: finished.tagID, context: context)
        for piece in pieces {
            let record = FocusSession(
                startedAt: piece.startedAt,
                endedAt: piece.endedAt,
                tag: sessionTag,
                characterID: characterID
            )
            context.insert(record)
            FocusContribution.capture(record, context: context)
        }

        let after = Level(totalSeconds: before.totalSeconds + duration)
        var didHatch = false
        var displayID = "egg"
        var name = PetSprites.character(id: displayID).name
        if let library = CharacterLibrary.current(in: context) {
            var collection = library.collection
            // 蛋升級就是孵化：只有陪著這次專注的蛋會孵。專注中跨過一級也不會先孵，按 End 才孵。
            didHatch = after.number > before.number && collection.hatch(characterID)
            library.collection = collection
            displayID = collection.displayID(for: characterID)
            name = collection.name(for: characterID)
        }
        try context.saveOrRollback()
        return Celebration(
            characterID: displayID,
            duration: duration,
            levelBefore: before.number,
            levelAfter: after.number,
            characterName: name,
            totalFocus: after.totalSeconds,
            didHatch: didHatch
        )
    }

    /// 關掉慶祝畫面。剛孵化的話順便存使用者取的名字（nil 就是沒取，維持原名）。
    /// 名字存不進去就丟出錯誤，畫面留著；不取名一定關得掉。
    func finishCelebration(naming name: String?, context: ModelContext) throws {
        guard let celebration else { return }
        if celebration.didHatch {
            if let name, let library = CharacterLibrary.current(in: context) {
                try library.rename(celebration.characterID, to: name, context: context)
            }
            askForReview(after: .hatch)
        } else if celebration.didLevelUp {
            askForReview(after: .levelUp)
        }
        self.celebration = nil
    }
}
