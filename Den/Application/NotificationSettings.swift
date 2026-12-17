import Foundation
import Observation

/// 設定裡的通知開關，全部預設開著。開關本身由畫面用 `@AppStorage` 讀寫，這裡負責讓 iCloud 的訂閱跟上。
@MainActor
@Observable
final class NotificationSettings {
    // 鍵名不能有點：`@AppStorage` 會把點當成路徑，別台同步過來的改變就看不到。
    /// 倒數結束的提醒（通知或鬧鐘）。
    static let timerEndsKey = "notifyTimerEnds"
    static func key(_ notice: SocialNotice) -> String { "notify" + notice.rawValue.prefix(1).uppercased() + notice.rawValue.dropFirst() }
    /// 上次存到 iCloud 的「誰：哪幾種」；一樣就不再寫。
    private static let savedKey = "notifySaved"

    static func isOn(_ key: String, in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    /// 使用者在系統設定裡不讓 Den 發通知。
    private(set) var isDenied = false
    private let subscriptions: PushSubscriptions
    private let permission: NotificationPermission
    private let defaults: UserDefaults
    /// 一次只同步一個：連按兩個開關時，晚按的那次才不會被早按、晚回來的蓋掉。
    private var running: Task<Void, Never>?

    init(subscriptions: PushSubscriptions, permission: NotificationPermission, defaults: UserDefaults = .standard) {
        self.subscriptions = subscriptions
        self.permission = permission
        self.defaults = defaults
    }

    /// 有社交檔案時呼叫（打開 Friends、改開關）：要收通知又還沒問過就問權限，再把雲端的訂閱對上開關。
    func sync(_ target: PushTarget) async {
        await serially {
            let wanted = self.wanted
            self.isDenied = wanted.isEmpty ? await self.permission.status() == .denied : await !self.permission.request()
            await self.save(wanted, for: target)
        }
    }

    /// App 啟動、封鎖名單改變時：已經允許通知才對一次訂閱，不會跳出詢問。
    func syncIfAllowed(_ target: PushTarget) async {
        guard await permission.status() == .allowed else { return }
        await sync(target)
    }

    /// 打開設定時：看看使用者有沒有在系統設定裡關掉通知（不會跳詢問）。
    func refresh() async {
        isDenied = await permission.status() == .denied
    }

    /// 刪掉社交檔案前：取消全部訂閱。連不上就丟錯，讓畫面告訴使用者。
    func clear(_ target: PushTarget) async throws {
        let outcome: Result<Void, any Error> = await serially {
            do {
                try await self.subscriptions.replace(with: [], for: target)
                self.defaults.removeObject(forKey: Self.savedKey)
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        try outcome.get()
    }

    private var wanted: Set<SocialNotice> {
        Set(SocialNotice.allCases.filter { Self.isOn(Self.key($0), in: defaults) })
    }

    private func save(_ wanted: Set<SocialNotice>, for target: PushTarget) async {
        let saved = [target.profileID, wanted.map(\.rawValue).sorted().joined(separator: ","), target.muted.sorted().joined(separator: ",")]
            .joined(separator: ":")
        guard defaults.string(forKey: Self.savedKey) != saved else { return }
        // 沒存成就不記，下次回到 app 再試。
        if (try? await subscriptions.replace(with: wanted, for: target)) != nil {
            defaults.set(saved, forKey: Self.savedKey)
        }
    }

    private func serially<Value: Sendable>(_ work: @escaping @MainActor () async -> Value) async -> Value {
        let previous = running
        let task = Task {
            await previous?.value
            return await work()
        }
        running = Task { _ = await task.value }
        return await task.value
    }
}
