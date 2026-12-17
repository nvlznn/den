import Foundation
import Testing
@testable import Den

@MainActor
struct NotificationSettingsTests {
    private let subscriptions = FakePushSubscriptions()
    private let permission = FakeNotificationPermission()
    private let defaults: UserDefaults
    private let settings: NotificationSettings
    private let me = PushTarget(profileID: "me", muted: [])

    init() throws {
        defaults = try TemporaryDefaults.make()
        settings = NotificationSettings(subscriptions: subscriptions, permission: permission, defaults: defaults)
    }

    @Test func everythingIsOnByDefaultAndSavedOnce() async {
        await settings.sync(me)
        #expect(permission.requests == 1)
        #expect(subscriptions.current["me"] == Set(SocialNotice.allCases))
        await settings.sync(me)
        #expect(subscriptions.saves == 1)
    }

    @Test func turningOneOffKeepsTheRest() async {
        await settings.sync(me)
        defaults.set(false, forKey: NotificationSettings.key(.newMembers))
        await settings.sync(me)
        #expect(subscriptions.current["me"] == [.friendRequests, .friendAccepts, .roomInvites, .roomOwnership])
    }

    @Test func offlineSyncIsRetriedNextTime() async {
        subscriptions.isOffline = true
        await settings.sync(me)
        #expect(subscriptions.current["me"] == nil)
        subscriptions.isOffline = false
        await settings.sync(me)
        #expect(subscriptions.current["me"] == Set(SocialNotice.allCases))
    }

    @Test func deniedPermissionIsShown() async {
        permission.allowsWhenAsked = false
        await settings.sync(me)
        #expect(settings.isDenied)
        await settings.refresh()
        #expect(settings.isDenied)
    }

    /// 啟動時不跳詢問：還沒問過的人等打開 Friends 再問。
    @Test func launchSyncNeverAsks() async {
        await settings.syncIfAllowed(me)
        #expect(permission.requests == 0 && subscriptions.saves == 0)
        permission.state = .allowed
        await settings.syncIfAllowed(me)
        #expect(subscriptions.current["me"] == Set(SocialNotice.allCases))
    }

    /// 連按兩個開關：先按的那次比較慢回來，也不能蓋掉後按的。
    @Test func quickSwitchesEndWithTheLatestChoice() async {
        subscriptions.firstSaveDelay = .milliseconds(100)
        defaults.set(false, forKey: NotificationSettings.key(.newMembers))
        async let first: Void = settings.sync(me)
        try? await Task.sleep(for: .milliseconds(10))
        defaults.set(false, forKey: NotificationSettings.key(.roomInvites))
        await settings.sync(me)
        await first
        #expect(subscriptions.current["me"] == [.friendRequests, .friendAccepts, .roomOwnership])
    }

    @Test func deletingTheProfileUnsubscribesEverything() async throws {
        await settings.sync(me)
        try await settings.clear(me)
        #expect(subscriptions.current["me"] == [])
        // 下次建好檔案要重新訂閱。
        await settings.sync(me)
        #expect(subscriptions.current["me"] == Set(SocialNotice.allCases))
    }

    /// 全部關掉就不需要權限：不能因為「關」通知而跳出「允許通知？」。
    @Test func turningEverythingOffNeverAsks() async {
        for notice in SocialNotice.allCases { defaults.set(false, forKey: NotificationSettings.key(notice)) }
        await settings.sync(me)
        #expect(permission.requests == 0)
        #expect(subscriptions.current["me"] == [])
    }

    /// 封鎖名單變了就要重新訂閱，就算開關都沒動。
    @Test func blockingSomeoneResubscribesWithoutThem() async {
        await settings.sync(me)
        await settings.sync(PushTarget(profileID: "me", muted: ["ben"]))
        #expect(subscriptions.saves == 2)
        #expect(subscriptions.muted["me"] == ["ben"])
    }

    /// 開關還在同步時就刪檔案：慢回來的那次不能把訂閱又加回去。
    @Test func deletingWaitsForASlowSwitch() async throws {
        subscriptions.firstSaveDelay = .milliseconds(100)
        async let slow: Void = settings.sync(me)
        try await Task.sleep(for: .milliseconds(10))
        try await settings.clear(me)
        await slow
        #expect(subscriptions.current["me"] == [])
    }

    /// 有點的鍵名 `@AppStorage` 看不到別台同步過來的改變。
    @Test func switchKeysHaveNoDots() {
        let keys = [NotificationSettings.timerEndsKey] + SocialNotice.allCases.map(NotificationSettings.key)
        #expect(keys.allSatisfy { !$0.contains(".") })
        #expect(NotificationSettings.key(.friendRequests) == "notifyFriendRequests")
    }

    @Test func switchesSyncAcrossDevicesUnderTheSameNames() {
        #expect(SettingsSync.Key(rawValue: NotificationSettings.timerEndsKey) != nil)
        for notice in SocialNotice.allCases {
            #expect(SettingsSync.Key(rawValue: NotificationSettings.key(notice)) != nil)
        }
    }
}
