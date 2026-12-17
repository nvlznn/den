import SwiftUI
import UIKit

extension View {
    /// 版本太舊時整個 app 換成更新畫面（連開著的 sheet 一起收掉），只能去 App Store 更新。每次回到 app 都再查一次。
    func updateGate(_ requirement: UpdateRequirement) -> some View {
        modifier(UpdateGate(requirement: requirement))
    }
}

private struct UpdateGate: ViewModifier {
    let requirement: UpdateRequirement

    func body(content: Content) -> some View {
        Group {
            if requirement.isOutdated { UpdateRequiredView() } else { content }
        }
        .task { await requirement.check() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await requirement.check() }
        }
    }
}

struct UpdateRequiredView: View {
    static let appStore = URL(string: "itms-apps://apps.apple.com/app/id6819673877")

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "arrow.down.app")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Please Update")
                .font(.title2.bold())
            if let appStore = Self.appStore {
                Button("Update") { openURL(appStore) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
