import AlarmKit
import AppIntents
import Foundation
import SwiftUI

/// 鬧鐘模式：倒數時間到時用系統鬧鐘一直響，直到使用者處理。只有 iOS 26 以上有。
///
/// 鬧鐘畫面只有系統的滑動停止：關掉鬧鐘並打開 app，要不要結束在專注畫面決定；
/// 不按 `End` 就是繼續，超時照算。
@MainActor
enum DenAlarm {
    nonisolated static let modeKey = "alarmMode"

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

    static func schedule(at date: Date) async throws {
        guard #available(iOS 26.0, *) else { return }

        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: "Time's up")
        } else {
            alert = AlarmPresentation.Alert(
                title: "Time's up",
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "xmark")
            )
        }
        let attributes = AlarmAttributes<DenAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            tintColor: .accentColor
        )
        let configuration = AlarmManager.AlarmConfiguration<DenAlarmMetadata>.alarm(
            schedule: .fixed(date),
            attributes: attributes,
            stopIntent: OpenDenIntent()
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

/// 停掉鬧鐘時順便打開 app。計時中 app 只有專注畫面，打開就到了。
@available(iOS 26.0, *)
struct OpenDenIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Open Den"
    static let openAppWhenRun = true
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        .result()
    }
}
