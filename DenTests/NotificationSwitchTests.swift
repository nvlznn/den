import SwiftUI
import Testing
import UIKit
@testable import Den

/// 設定 › Notifications 的開關：真的按下去，iCloud 的訂閱跟著變。按開關會寫 iCloud 的設定同步，所以不在 Mac 上跑。
@Suite(.serialized, .enabled(if: !ProcessInfo.processInfo.isiOSAppOnMac))
@MainActor
struct NotificationSwitchTests {
    @Test func turningOffFriendRequestsUnsubscribes() async throws {
        let app = try TestApp()
        try await app.me.social.createProfile(handle: "myself", displayName: "Me", stats: .empty, characterID: "mochi")
        await app.notifications.sync(try #require(app.me.social.pushTarget))
        #expect(app.subscriptions.current[app.me.id] == Set(SocialNotice.allCases))
        try await app.show(SettingsView()) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Notifications")
            try await screen.press("Friend Requests")
            _ = try await screen.wait(for: "the subscription to go") {
                app.subscriptions.current[app.me.id] == Set(SocialNotice.allCases).subtracting([.friendRequests]) ? true : nil
            }
            try await screen.press("Friend Requests")
            _ = try await screen.wait(for: "the subscription to come back") {
                app.subscriptions.current[app.me.id] == Set(SocialNotice.allCases) ? true : nil
            }
        }
    }

    @Test func socialSwitchesNeedAProfile() async throws {
        let app = try TestApp()
        try await app.show(SettingsView()) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Notifications")
            _ = try await screen.wait(for: "Timer Ends") { screen.isShowing("Timer Ends") ? true : nil }
            #expect(!screen.isShowing("Friend Requests"))
        }
    }

    /// 在朋友頁封鎖某人（或別台同步過來）：訂閱馬上改成排除他，不用等下次打開 app。
    @Test func blockingSomeoneResubscribes() async throws {
        let app = try TestApp()
        try await app.fill()
        app.permission.state = .allowed
        try await app.show(RootView()) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the first subscription") {
                app.subscriptions.current[app.me.id] == Set(SocialNotice.allCases) ? true : nil
            }
            let amy = try #require(app.me.social.friends.first)
            #expect(await app.me.social.block(amy))
            _ = try await screen.wait(for: "amy to be muted") {
                app.subscriptions.muted[app.me.id] == [amy.id] ? true : nil
            }
        }
    }

    /// 去系統設定打開通知再回來：「Notifications Are Off」馬上消失。
    @Test func offRowGoesAwayAfterAllowingInSystemSettings() async throws {
        let app = try TestApp()
        app.permission.state = .denied
        try await app.show(NavigationStack { NotificationsView() }) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the off row") { screen.isShowing("Notifications Are Off") ? true : nil }
            app.permission.state = .allowed
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            _ = try await screen.wait(for: "the off row to go") { screen.isShowing("Notifications Are Off") ? nil : true }
        }
    }

    /// 倒數中，別台把「Timer Ends」關掉同步過來：這台排好的提醒要跟著取消。
    @Test func switchesFromAnotherDeviceRescheduleTheCountdown() async throws {
        let app = try TestApp()
        try await app.fill()
        app.controller.start(focusMinutes: 25, tag: nil, character: PetSprites.character(id: "mochi"))
        try await app.show(RootView()) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the running timer") { screen.isShowing("End") ? true : nil }
            let before = app.presence.alertSyncs
            app.defaults.set(false, forKey: NotificationSettings.timerEndsKey)
            _ = try await screen.wait(for: "the alerts to be rescheduled") {
                app.presence.alertSyncs > before ? true : nil
            }
        }
    }
}
