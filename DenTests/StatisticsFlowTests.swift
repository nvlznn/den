import Testing
import UIKit
@testable import Den

/// Statistics 的日、週、月都能分享；翻到過去會出現「Today」，按下去回到本期；過去的期間也能分享。
@Suite(.serialized)
@MainActor
struct StatisticsFlowTests {
    @Test func everyPeriodSharesAndTodayJumpsBack() async throws {
        let app = try TestApp()
        try await app.fill()
        try await app.show(StatisticsView()) { window in
            let screen = ScreenDriver(window)
            for (period, summary) in [("Week", "Weekly Focus Days"), ("Month", "Monthly Summary"), ("Day", nil)] {
                try await screen.press(period)
                _ = try await screen.wait(for: "the \(period) view") {
                    let shown = ["Weekly Focus Days", "Monthly Summary"].filter(screen.isShowing)
                    return shown == [summary].compactMap { $0 } ? true : nil
                }
                #expect(screen.isShowing("Share"))
                #expect(!screen.isShowing("Today"))
            }
            try await screen.press("Previous")
            _ = try await screen.wait(for: "the Today button") { screen.isShowing("Today") ? true : nil }
            try window.saveScreenshot(named: "statistics-past")
            try await screen.press("Today")
            _ = try await screen.wait(for: "back to today") { screen.isShowing("Today") ? nil : true }
            try await screen.press("Previous")
            try await screen.press("Share")
            try await screen.waitForPresented(UIActivityViewController.self)
        }
    }
}
