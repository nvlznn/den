import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Den

@MainActor
final class FakeMinimumVersion: MinimumVersionSource {
    var minimum: AppVersion?
    private(set) var asked = 0

    init(_ minimum: String?) { self.minimum = minimum.flatMap(AppVersion.init) }

    func minimumVersion() async throws -> AppVersion {
        asked += 1
        guard let minimum else { throw URLError(.notConnectedToInternet) }
        return minimum
    }
}

/// 每次查詢都等測試決定什麼時候、用什麼答案回來。
@MainActor
final class HeldMinimumVersion: MinimumVersionSource {
    private(set) var waiting: [CheckedContinuation<AppVersion, any Error>] = []

    func minimumVersion() async throws -> AppVersion {
        try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    func answer(_ index: Int, _ text: String) throws {
        waiting[index].resume(returning: try #require(AppVersion(text)))
    }

    func fail(_ index: Int) {
        waiting[index].resume(throwing: URLError(.notConnectedToInternet))
    }
}

struct AppVersionTests {
    @Test func comparesPartByPart() throws {
        let v = { (text: String) in try #require(AppVersion(text)) }
        #expect(try v("16.0") < v("17.0"))
        #expect(try v("9.0") < v("10.0"))
        #expect(try v("17.0") < v("17.0.1"))
        #expect(try v("17.9") < v("18"))
        #expect(try v("17") == v("17.0"))
        #expect(try !(v("17.0") < v("17")))
    }

    @Test func onlyDigitsAndDots() {
        #expect(AppVersion("") == nil)
        #expect(AppVersion("17.") == nil)
        #expect(AppVersion("17.0b") == nil)
        #expect(AppVersion("-1") == nil)
        #expect(AppVersion("+18") == nil)
        #expect(AppVersion("99999999999999999999") == nil)
    }

    /// 手改檔案多打的空白、換行不能讓開關失效。
    @Test func spacesAroundDoNotCount() {
        #expect(AppVersion(" 18.0\n") == AppVersion("18.0"))
        #expect(AppVersion("18.0\n")?.description == "18.0")
    }
}

@MainActor
struct UpdateRequirementTests {
    private func requirement(_ current: String?, _ source: any MinimumVersionSource, defaults: UserDefaults? = nil) throws -> UpdateRequirement {
        UpdateRequirement(current: current.flatMap(AppVersion.init), source: source, defaults: try defaults ?? TemporaryDefaults.make())
    }

    @Test func olderThanTheMinimumMustUpdate() async throws {
        let update = try requirement("16.0", FakeMinimumVersion("17.0"))
        await update.check()
        #expect(update.isOutdated)
    }

    @Test func theMinimumItselfIsFine() async throws {
        let update = try requirement("17.0", FakeMinimumVersion("17.0"))
        await update.check()
        #expect(!update.isOutdated)
    }

    /// 沒網路或網站掛了：照上次的結果，不會因為連不上就擋人，也不會因此放行。
    @Test func unreachableKeepsTheLastAnswer() async throws {
        let source = FakeMinimumVersion("18.0")
        let update = try requirement("17.0", source)
        await update.check()
        source.minimum = nil
        await update.check()
        #expect(update.isOutdated)

        let fresh = try requirement("17.0", FakeMinimumVersion(nil))
        await fresh.check()
        #expect(!fresh.isOutdated)
    }

    /// 被擋過的人關掉 app、離線再打開：還是擋。
    @Test func offlineRelaunchStillBlocks() async throws {
        let defaults = try TemporaryDefaults.make()
        await (try requirement("17.0", FakeMinimumVersion("18.0"), defaults: defaults)).check()
        let relaunched = try requirement("17.0", FakeMinimumVersion(nil), defaults: defaults)
        #expect(relaunched.isOutdated)
        await relaunched.check()
        #expect(relaunched.isOutdated)
    }

    /// 更新到要求的版本後離線打開：不能被更新前存的答案擋住。
    @Test func updatingLetsItInEvenOffline() async throws {
        let defaults = try TemporaryDefaults.make()
        await (try requirement("17.0", FakeMinimumVersion("18.0"), defaults: defaults)).check()
        #expect(!(try requirement("18.0", FakeMinimumVersion(nil), defaults: defaults)).isOutdated)
    }

    /// 開發者把最低版本調回來：下次查就放行。
    @Test func loweringTheMinimumLetsItBackIn() async throws {
        let source = FakeMinimumVersion("18.0")
        let update = try requirement("17.0", source)
        await update.check()
        source.minimum = AppVersion("17.0")
        await update.check()
        #expect(!update.isOutdated)
    }

    /// 啟動時同時查兩次，先發的那次比較慢回來：用後發的答案。
    @Test func aSlowOlderAnswerDoesNotWin() async throws {
        let source = HeldMinimumVersion()
        let update = try requirement("17.0", source)
        let first = Task { await update.check() }
        let second = Task { await update.check() }
        for _ in 0..<1000 where source.waiting.count < 2 { await Task.yield() }
        try #require(source.waiting.count == 2)
        try source.answer(1, "17.0")
        await second.value
        try source.answer(0, "18.0")
        await first.value
        #expect(!update.isOutdated)
    }

    /// 後發的那次沒網路、先發的那次慢慢回來說要更新：還是要擋。
    @Test func aNewerFailureKeepsAnOlderAnswer() async throws {
        let source = HeldMinimumVersion()
        let update = try requirement("17.0", source)
        let first = Task { await update.check() }
        let second = Task { await update.check() }
        for _ in 0..<1000 where source.waiting.count < 2 { await Task.yield() }
        try #require(source.waiting.count == 2)
        source.fail(1)
        await second.value
        try source.answer(0, "18.0")
        await first.value
        #expect(update.isOutdated)
    }

    @Test func unknownOwnVersionNeverBlocks() async throws {
        let update = try requirement(nil, FakeMinimumVersion("18.0"))
        await update.check()
        #expect(!update.isOutdated)
    }

    /// 真的打開 app：太舊就整個換成更新畫面，按 Update 打開 Den 在 App Store 的頁面。
    @Test func updateButtonOpensTheAppStore() async throws {
        let app = try TestApp()
        let update = try requirement("17.0", FakeMinimumVersion("18.0"))
        var opened: URL?
        let gated = RootView()
            .updateGate(update)
            .environment(\.openURL, OpenURLAction { url in
                opened = url
                return .handled
            })
        try await app.show(gated) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "Please Update") { screen.isShowing("Please Update") ? true : nil }
            try await screen.press("Update")
            #expect(opened == URL(string: "itms-apps://apps.apple.com/app/id6819673877"))
        }
    }

    @Test func upToDateShowsTheApp() async throws {
        let app = try TestApp()
        let source = FakeMinimumVersion("17.0")
        let update = try requirement("17.0", source)
        try await app.show(RootView().updateGate(update)) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the check") { source.asked > 0 ? true : nil }
            _ = try await screen.wait(for: "the app") { screen.isShowing("Let’s go!") ? true : nil }
            #expect(!screen.isShowing("Please Update"))
        }
    }

    /// 開著 sheet 時被擋：sheet 也要收掉，不然它疊在更新畫面上面，app 還能繼續用。
    @Test func anOpenSheetGoesAwayToo() async throws {
        let app = try TestApp()
        let source = FakeMinimumVersion("17.0")
        let update = try requirement("17.0", source)
        let withSheet = Color.clear.sheet(isPresented: .constant(true)) { Text("Open Sheet") }
        try await app.show(withSheet.updateGate(update)) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the sheet") { screen.isShowing("Open Sheet") ? true : nil }
            source.minimum = AppVersion("18.0")
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            _ = try await screen.wait(for: "the sheet to go") { screen.isShowing("Open Sheet") ? nil : true }
            #expect(screen.isShowing("Please Update"))
        }
    }

    /// app 放在背景時最低版本調高了：切回來就要更新，不用重開。
    @Test func returningToTheAppChecksAgain() async throws {
        let app = try TestApp()
        let source = FakeMinimumVersion("17.0")
        let update = try requirement("17.0", source)
        try await app.show(RootView().updateGate(update)) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the first check") { source.asked > 0 ? true : nil }
            source.minimum = AppVersion("18.0")
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            _ = try await screen.wait(for: "Please Update") { screen.isShowing("Please Update") ? true : nil }
        }
    }
}

/// 網站回的內容：每種回應一個類別，不用共用可變的狀態。
class SiteReply: URLProtocol {
    class var status: Int { 200 }
    class var body: String { #"{"minimum": "18.0"}"# }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let reply = type(of: self)
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class SiteWithSpaces: SiteReply {
    override class var body: String { #"{"minimum": " 18.0\n"}"# }
}

final class SiteNotFound: SiteReply {
    override class var status: Int { 404 }
}

final class SiteGarbage: SiteReply {
    override class var body: String { "<html>" }
}

struct WebMinimumVersionTests {
    private func minimum(from reply: SiteReply.Type) async throws -> AppVersion {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [reply]
        return try await WebMinimumVersion(session: URLSession(configuration: configuration)).minimumVersion()
    }

    @Test func readsTheMinimum() async throws {
        #expect(try await minimum(from: SiteReply.self) == AppVersion("18.0"))
        #expect(try await minimum(from: SiteWithSpaces.self) == AppVersion("18.0"))
    }

    @Test func aBrokenSiteIsAnError() async {
        await #expect(throws: URLError.self) { try await minimum(from: SiteNotFound.self) }
        await #expect(throws: DecodingError.self) { try await minimum(from: SiteGarbage.self) }
    }
}
