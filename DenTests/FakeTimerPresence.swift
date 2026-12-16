import Foundation
@testable import Den

/// 記下計時狀態同步了什麼出去，不碰系統的通知、鬧鐘和 Live Activity。
@MainActor
final class FakeTimerPresence: TimerPresence {
    private(set) var shown: ActiveSession?
    private(set) var tagName: String?
    private(set) var alerts: ActiveSession?
    private(set) var alertSyncs = 0
    private(set) var updates = 0
    var isAlarmRevoked = false

    func show(_ session: ActiveSession, tagName: String?, displayCharacterID: String?) {
        shown = session
        self.tagName = tagName
    }

    func update(_ session: ActiveSession, tagName: String?) {
        shown = session
        self.tagName = tagName ?? self.tagName
        updates += 1
    }

    func hide() { shown = nil }

    func syncAlerts(_ session: ActiveSession?) {
        alerts = session
        alertSyncs += 1
    }

    func turnOffAlarmModeIfRevoked() -> Bool { isAlarmRevoked }
}
