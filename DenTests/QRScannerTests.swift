import SwiftUI
import Testing
@testable import Den

/// 掃描頁。鏡頭換成假的：畫面上一顆按鈕就是「掃到這個 QR code」。
@Suite(.serialized, .enabled(if: !ProcessInfo.processInfo.isiOSAppOnMac))
@MainActor
struct QRScannerTests {
    private func camera(scanning text: String) -> QRCamera {
        QRCamera { true } preview: { onScan in AnyView(Button("Scan") { onScan(text) }) }
    }

    private func scan(_ text: String) async throws -> (opened: String?, showsInvalid: Bool) {
        var opened: String?
        var showsInvalid = false
        let sheet = QRScannerSheet(camera: camera(scanning: text)) { text in
            opened = SocialID.profileID(fromLink: text)
            return opened != nil
        }
        try await TestApp().show(sheet) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Scan")
            try await Task.sleep(for: .milliseconds(300))
            showsInvalid = screen.isShowing("Not a Den QR Code")
        }
        return (opened, showsInvalid)
    }

    @Test func aFriendsCodeIsOpened() async throws {
        let id = String(repeating: "a1", count: 32)
        let result = try await scan(SocialID.friendLink(profileID: id))
        #expect(result.opened == id && !result.showsInvalid)
    }

    @Test func otherCodesShowAMessage() async throws {
        let result = try await scan("https://example.com")
        #expect(result.opened == nil && result.showsInvalid)
    }

    /// 真的相機設定。模擬器沒有鏡頭，跟使用者不給權限時一樣要告訴他，也不能跳權限視窗卡住。
    @Test func withoutACameraItSaysSo() async throws {
        try await TestApp().show(QRScannerSheet { _ in true }) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the message") { screen.isShowing("Camera Unavailable") ? true : nil }
        }
    }
}
