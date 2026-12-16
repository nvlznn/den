import StoreKit
import SwiftUI

extension View {
    /// `pending` 有值時請 App Store 跳評分視窗，問完清掉。
    func requestsReview(_ pending: Binding<FocusController.ReviewMoment?>) -> some View {
        modifier(ReviewRequest(pending: pending))
    }
}

private struct ReviewRequest: ViewModifier {
    @Binding var pending: FocusController.ReviewMoment?
    @Environment(\.requestReview) private var requestReview

    func body(content: Content) -> some View {
        // 等慶祝畫面收完再問，太早會被正在關的畫面擋掉。
        content.task(id: pending) {
            guard let moment = pending else { return }
            do { try await Task.sleep(for: .seconds(0.8)) } catch { return }
            requestReview()
            moment.markAsked()
            pending = nil
        }
    }
}
