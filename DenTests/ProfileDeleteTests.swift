import SwiftUI
import Testing
@testable import Den

/// 刪除社交檔案：先取消通知訂閱，檔案刪不掉時再訂回來，不然刪掉的人還會收到通知，或留下的人收不到。
@Suite(.serialized, .enabled(if: !ProcessInfo.processInfo.isiOSAppOnMac))
@MainActor
struct ProfileDeleteTests {
    private func subscribedApp() async throws -> TestApp {
        let app = try TestApp()
        try await app.me.social.createProfile(handle: "myself", displayName: "Me", stats: .empty, characterID: "mochi")
        await app.notifications.sync(try #require(app.me.social.pushTarget))
        return app
    }

    private func delete(in screen: ScreenDriver) async throws {
        try await screen.press("Delete Profile")
        try await screen.waitForAlert("Delete Profile?")
        try await screen.press("Delete")
    }

    @Test func deletingUnsubscribesFirst() async throws {
        let app = try await subscribedApp()
        try await app.show(ProfileSheet()) { window in
            try await delete(in: ScreenDriver(window))
            _ = try await ScreenDriver(window).wait(for: "the profile to go") { app.me.social.me == nil ? true : nil }
        }
        #expect(app.subscriptions.current[app.me.id] == [])
    }

    /// 取消不了訂閱就不刪檔案：刪了之後就沒人能取消了。
    @Test func offlineUnsubscribeKeepsTheProfile() async throws {
        let app = try await subscribedApp()
        app.subscriptions.isOffline = true
        try await app.show(ProfileSheet()) { window in
            let screen = ScreenDriver(window)
            try await delete(in: screen)
            try await screen.waitForAlert(String.couldntSave)
        }
        #expect(app.me.social.me != nil)
        #expect(app.subscriptions.current[app.me.id] == Set(SocialNotice.allCases))
    }

    /// 檔案刪不掉：剛取消的通知要訂回來。
    @Test func failedDeleteSubscribesAgain() async throws {
        let app = try await subscribedApp()
        try await app.show(ProfileSheet()) { window in
            let screen = ScreenDriver(window)
            app.cloud.isOffline = true
            try await delete(in: screen)
            try await screen.waitForAlert(String.couldntSave)
            _ = try await screen.wait(for: "the subscriptions to come back") {
                app.subscriptions.current[app.me.id] == Set(SocialNotice.allCases) ? true : nil
            }
        }
        #expect(app.me.social.me != nil)
    }
}
