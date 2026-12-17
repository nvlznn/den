import SwiftUI

extension OpenURLAction {
    /// 系統設定裡 Den 的那一頁：語言、通知、相機權限都在那裡。
    func appSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { callAsFunction(url) }
    }
}

/// 帶使用者去系統設定的一列：標題靠左、值靠右、最右邊一個 ›。
/// 用具體的顏色：`.secondary` 這類樣式在 Form 的按鈕裡會被換成 tint 色（藍色）。
struct SystemSettingsRow: View {
    @Environment(\.openURL) private var openURL
    let title: LocalizedStringKey
    var value = Text(verbatim: "")

    var body: some View {
        Button { openURL.appSettings() } label: {
            HStack {
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer()
                value
                    .foregroundStyle(Color(.secondaryLabel))
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
            .contentShape(Rectangle())
        }
    }
}
