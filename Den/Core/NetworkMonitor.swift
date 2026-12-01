import Network
import Observation
import SwiftUI

/// 手機現在有沒有連上網路。朋友、房間這些要連 CloudKit 的畫面，沒網路時顯示一個圖示。
///
/// 只知道「有沒有連上」：連著 Wi-Fi 但上不了網、或 iCloud 本身出問題時看不出來。
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isOnline = true

    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                if self?.isOnline != online { self?.isOnline = online }
            }
        }
        monitor.start(queue: DispatchQueue(label: "dev.noky.den.network"))
    }
}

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
