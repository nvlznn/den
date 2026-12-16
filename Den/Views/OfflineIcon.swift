import SwiftUI

/// 沒網路時的圖示；有網路時什麼都不畫。
struct OfflineIcon: View {
    @Environment(NetworkMonitor.self) private var network

    var body: some View {
        if !network.isOnline {
            Image(systemName: "wifi.slash")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Offline")
        }
    }
}

/// 放在導覽列右上角的版本；有網路時不佔位置。
struct OfflineToolbarItem: ToolbarContent {
    @Environment(NetworkMonitor.self) private var network

    var body: some ToolbarContent {
        if !network.isOnline {
            ToolbarItem(placement: .topBarTrailing) {
                OfflineIcon()
            }
        }
    }
}
