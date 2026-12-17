import StoreKit
import SwiftUI

extension View {
    /// `controller.pendingReview` 有值時請 App Store 跳評分視窗。
    func requestsReview(for controller: FocusController) -> some View {
        modifier(ReviewRequest(controller: controller))
    }
}

private struct ReviewRequest: ViewModifier {
    let controller: FocusController
    @Environment(\.requestReview) private var requestReview

    func body(content: Content) -> some View {
        // 等慶祝畫面收完再問，太早會被正在關的畫面擋掉。
        content.task(id: controller.pendingReview) {
            guard controller.pendingReview != nil else { return }
            do { try await Task.sleep(for: .seconds(0.8)) } catch { return }
            requestReview()
            controller.reviewRequested()
        }
    }
}
