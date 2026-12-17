import Foundation
@testable import Den

/// 記下雲端現在訂閱了哪幾種通知，不碰 CloudKit。
@MainActor
final class FakePushSubscriptions: PushSubscriptions {
    private(set) var current: [String: Set<SocialNotice>] = [:]
    /// 每個人的訂閱排除了誰。
    private(set) var muted: [String: Set<String>] = [:]
    private(set) var saves = 0
    var isOffline = false
    /// 第一次寫入要等這麼久才回來，像網路慢的時候。
    var firstSaveDelay: Duration = .zero

    func replace(with notices: Set<SocialNotice>, for target: PushTarget) async throws {
        if isOffline { throw URLError(.notConnectedToInternet) }
        saves += 1
        if saves == 1 { try await Task.sleep(for: firstSaveDelay) }
        current[target.profileID] = notices
        muted[target.profileID] = target.muted
    }
}

/// 系統的通知權限：預設還沒問過，問了就允許。
@MainActor
final class FakeNotificationPermission: NotificationPermission {
    var state = NotificationStatus.notAsked
    /// 跳出詢問時使用者按哪個。
    var allowsWhenAsked = true
    private(set) var requests = 0

    func status() async -> NotificationStatus { state }

    func request() async -> Bool {
        requests += 1
        if state == .notAsked { state = allowsWhenAsked ? .allowed : .denied }
        return state == .allowed
    }
}
