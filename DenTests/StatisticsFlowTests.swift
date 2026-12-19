import Testing
import UIKit
@testable import Den

/// Statistics 的日、週、月都能分享；翻到過去會出現「Today」，按下去回到本期；過去的期間也能存成圖片。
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
            try await screen.press("Download")
            _ = try await screen.wait(for: "the saved image") { screen.isShowing("Saved") ? true : nil }
            let png = try #require(app.photoLibrary.saved.first)
            let image = try #require(UIImage(data: png))
            #expect(app.photoLibrary.saved.count == 1)
            #expect(image.size.width * image.scale == 1080 && image.size.height * image.scale == 1920)
        }
    }

    /// 權限詢問還沒回答時不能再按，不然會存成兩張。
    @Test func downloadingTwiceSavesOnce() async throws {
        let app = try TestApp()
        try await app.fill()
        app.photoLibrary.holds = true
        try await app.show(StatisticsView()) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Share")
            try await screen.press("Download")
            _ = try await screen.wait(for: "Download to wait") { screen.canPress("Download") ? nil : true }
            app.photoLibrary.answer()
            _ = try await screen.wait(for: "the saved image") { screen.isShowing("Saved") ? true : nil }
            #expect(app.photoLibrary.saved.count == 1)
        }
    }

    /// 預覽直接放卡片本身（讀螢幕也念得到），不是先畫好的大張圖：先畫圖會讓按下分享卡一下。
    @Test func sharingShowsTheCardItselfRightAway() async throws {
        let app = try TestApp()
        try await app.fill()
        try await app.show(StatisticsView()) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Share")
            _ = try await screen.wait(for: "the preview") { screen.canPress("Download") ? true : nil }
            #expect(screen.isShowing("DEN"))
            #expect(screen.isShowing("TODAY"))
        }
    }

    /// 沒給照片權限：說存不了，還能再按 Download。
    @Test func aRefusedDownloadSaysSo() async throws {
        let app = try TestApp()
        try await app.fill()
        app.photoLibrary.refuses = true
        try await app.show(StatisticsView()) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Share")
            try await screen.press("Download")
            try await screen.waitForAlert(String.couldntSave)
            try await screen.press("OK")
            #expect(screen.isShowing("Download"))
            #expect(app.photoLibrary.saved.isEmpty)
        }
    }
}
