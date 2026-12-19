import SwiftUI
import Testing
@testable import Den

/// 專注中整個畫面同一個底色：上面狀態列、中間、下面按鈕那一帶都一樣，不會一段灰一段白。
@Suite(.serialized, .enabled(if: !ProcessInfo.processInfo.isiOSAppOnMac))
@MainActor
struct FocusBackgroundTests {
    @Test(arguments: [false, true])
    func focusingFillsTheScreenWithOneBackground(inRooms: Bool) async throws {
        let app = try TestApp()
        if inRooms { app.me.rooms.startPreview() }
        app.controller.timer.start(.stopwatch, characterID: "mochi", at: .now.addingTimeInterval(-60))
        try await app.show(HomeView()) { window in
            window.overrideUserInterfaceStyle = .light
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "End") { screen.canPress("End") ? true : nil }
            let height = window.bounds.height
            // 左邊的留白：碰不到 LCD 和按鈕，看到的就是底色。
            let samples = [0.02, 0.5, 0.97].map { window.color(at: CGPoint(x: 3, y: height * $0)) }
            #expect(samples.allSatisfy { $0 == [255, 255, 255, 255] }, "\(samples)")
        }
    }
}
