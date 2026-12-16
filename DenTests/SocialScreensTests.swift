import SwiftUI
import Testing
import UIKit
@testable import Den

/// 朋友和房間分頁等 iCloud 時要有轉圈圈，不能是空白。
@Suite(.serialized)
@MainActor
struct SocialScreensTests {
    private let cloud = FakeSocialCloud()

    /// 把畫面放進真的視窗，先擋住網路看載入中的樣子，再放行看載入完的樣子。
    private func check(_ screen: some View, for person: FakePerson) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: screen
            .environment(person.social)
            .environment(person.rooms)
            .environment(NetworkMonitor()))
        window.isHidden = false
        defer { window.isHidden = true }

        cloud.isHeld = true
        try await wait(for: true, in: window)
        cloud.isHeld = false
        try await wait(for: false, in: window)
    }

    private func wait(for visible: Bool, in window: UIWindow) async throws {
        for _ in 0..<100 where hasSpinner(window) != visible { try await Task.sleep(for: .milliseconds(50)) }
        #expect(hasSpinner(window) == visible, visible ? "No spinner while loading" : "Spinner never went away")
    }

    private func hasSpinner(_ view: UIView) -> Bool {
        view is UIActivityIndicatorView || view.subviews.contains(where: hasSpinner)
    }

    @Test func friendsShowASpinnerWhileSigningIn() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud).relaunched()
        try await check(FriendsView(), for: amy)
        #expect(amy.social.firstLoad == .loaded)
    }

    /// 已經登入，只有朋友清單還沒抓回來。
    @Test func friendsShowASpinnerWhileTheListLoads() async throws {
        let amy = FakePerson("amy", on: cloud)
        try await amy.social.createProfile(handle: "amy", displayName: "Amy", stats: .empty, characterID: "mochi")
        try await check(FriendsView(), for: amy)
        #expect(amy.social.firstLoad == .loaded)
    }

    /// 已經登入，只有房間還沒抓回來：以前是一片空白。
    @Test func roomsShowASpinnerWhileTheListLoads() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        try await check(RoomsView(), for: amy)
        #expect(amy.rooms.firstLoad == .loaded)
    }

    /// 在房間分頁建立檔案：建好之後房間要自己載入，不能一直轉。
    @Test func roomsLoadAfterCreatingAProfileThere() async throws {
        let amy = FakePerson("amy", on: cloud)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: RoomsView()
            .environment(amy.social).environment(amy.rooms).environment(NetworkMonitor())
            .modelContainer(for: [FocusSession.self, CharacterLibrary.self], inMemory: true))
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<100 where amy.social.phase != .needsProfile { try await Task.sleep(for: .milliseconds(50)) }
        try await amy.social.createProfile(handle: "amy", displayName: "Amy", stats: .empty, characterID: "mochi")
        for _ in 0..<100 where amy.rooms.firstLoad != .loaded { try await Task.sleep(for: .milliseconds(50)) }
        #expect(amy.rooms.firstLoad == .loaded)
    }
}
