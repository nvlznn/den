import AlarmKit
import AppIntents
import Foundation
import SwiftUI

/// 鬧鐘模式：倒數時間到時用系統鬧鐘一直響，直到使用者處理。只有 iOS 26 以上有。
///
/// 系統的停止鍵只關鬧鐘，專注繼續算超時；另一顆 `End` 鍵打開 app 結束這次專注。
@MainActor
enum DenAlarm {
    nonisolated static let modeKey = "alarmMode"
    /// `End` 鍵按下時寫入那次專注的開始時間，app 看到後才結束；0 表示沒有。
    nonisolated static let endRequestKey = "alarmEndRequest"

    /// 在 Mac 上跑的 iPhone app 沒有系統鬧鐘。
    static var isSupported: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return !ProcessInfo.processInfo.isiOSAppOnMac
    }

    static var isAuthorized: Bool {
        guard #available(iOS 26.0, *), isSupported else { return false }
        return AlarmManager.shared.authorizationState == .authorized
    }

    /// 還沒問過就跳系統的授權視窗；回傳最後有沒有權限。
    static func requestAuthorization() async -> Bool {
        guard #available(iOS 26.0, *), isSupported else { return false }
        if AlarmManager.shared.authorizationState == .notDetermined {
            _ = try? await AlarmManager.shared.requestAuthorization()
        }
        return isAuthorized
    }

    static func schedule(at date: Date, sessionStart: Date) async throws {
        guard #available(iOS 26.0, *) else { return }

        let end = AlarmButton(text: "End", textColor: .white, systemImageName: "stop.fill")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(
                title: "Time's up",
                secondaryButton: end,
                secondaryButtonBehavior: .custom
            )
        } else {
            alert = AlarmPresentation.Alert(
                title: "Time's up",
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "xmark"),
                secondaryButton: end,
                secondaryButtonBehavior: .custom
            )
        }
        let attributes = AlarmAttributes<DenAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            tintColor: .accentColor
        )
        let configuration = AlarmManager.AlarmConfiguration<DenAlarmMetadata>.alarm(
            schedule: .fixed(date),
            attributes: attributes,
            secondaryIntent: EndFocusIntent(sessionStart: sessionStart)
        )
        _ = try await AlarmManager.shared.schedule(id: UUID(), configuration: configuration)
    }

    /// 取消排好的、停掉正在響的。這個 app 的鬧鐘只有倒數這一種，全部清掉就好。
    static func cancel() {
        guard #available(iOS 26.0, *), isSupported else { return }
        for alarm in (try? AlarmManager.shared.alarms) ?? [] {
            if alarm.state == .alerting {
                try? AlarmManager.shared.stop(id: alarm.id)
            } else {
                try? AlarmManager.shared.cancel(id: alarm.id)
            }
        }
    }
}

@available(iOS 26.0, *)
struct DenAlarmMetadata: AlarmMetadata {}

/// 鬧鐘畫面上的 `End`。系統會先打開 app，再在 app 的行程裡執行。
@available(iOS 26.0, *)
struct EndFocusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End"
    static let openAppWhenRun = true
    static let isDiscoverable = false

    @Parameter(title: "Session Start")
    var sessionStart: Double

    init() {}

    init(sessionStart: Date) {
        self.sessionStart = sessionStart.timeIntervalSinceReferenceDate
    }

    func perform() async throws -> some IntentResult {
        // app 可能是剛被叫起來的，這裡拿不到畫面上的物件，所以留一個要求給 `RootView` 處理。
        UserDefaults.standard.set(sessionStart, forKey: DenAlarm.endRequestKey)
        return .result()
    }
}
