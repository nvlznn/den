import Testing
import UIKit
@testable import Den

/// Statistics 的日、週、月都打開過；只有看今天時能分享，按下去跳出系統分享選單。
@Suite(.serialized)
@MainActor
struct StatisticsFlowTests {
    @Test func everyPeriodOpensAndOnlyTodayShares() async throws {
        let app = try TestApp()
        try await app.fill()
        try await app.show(StatisticsView()) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the share button") { screen.isShowing("Share") ? true : nil }
            try await screen.press("Week")
            _ = try await screen.wait(for: "the week without sharing") { screen.isShowing("Share") ? nil : true }
            try await screen.press("Month")
            _ = try await screen.wait(for: "the month without sharing") { screen.isShowing("Share") ? nil : true }
            try await screen.press("Day")
            try await screen.press("Share")
            try await screen.waitForPresented(UIActivityViewController.self)
        }
    }
}
