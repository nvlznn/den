import Foundation

/// 倒數時間到的提醒：鬧鐘模式開著用系統鬧鐘，否則用本機通知。
@MainActor
enum CountdownAlerts {
    private static var pending: Task<Void, Never>?

    /// 讓排好的提醒跟目前的計時一致；`nil` 表示沒有計時，全部取消。
    ///
    /// 排程是非同步的，所以一次接一次做：剛開始就暫停時，晚到的舊排程才不會留下一個沒人取消的鬧鐘。
    static func sync(_ session: ActiveSession?) {
        let previous = pending
        pending = Task {
            await previous?.value
            await apply(session)
        }
    }

    /// 這次計時該在什麼時候提醒；設定裡關掉、正計時、暫停中、時間已經到了都不提醒。
    nonisolated static func alertDate(for session: ActiveSession?, now: Date, isOn: Bool) -> Date? {
        guard isOn, let session, !session.isPaused, let end = session.plannedEnd, end > now else { return nil }
        return end
    }

    private static func apply(_ session: ActiveSession?) async {
        CountdownNotifier.shared.cancel()
        DenAlarm.cancel()

        let isOn = NotificationSettings.isOn(NotificationSettings.timerEndsKey, in: .standard)
        guard let session, case .countdown(let planned) = session.mode,
              let end = alertDate(for: session, now: .now, isOn: isOn) else { return }

        if UserDefaults.standard.bool(forKey: DenAlarm.modeKey), DenAlarm.isAuthorized {
            do {
                try await DenAlarm.schedule(at: end)
                return
            } catch {
                // 鬧鐘排不上就退回通知，不能完全沒提醒。
            }
        }
        await CountdownNotifier.shared.schedule(at: end, planned: planned)
    }
}
