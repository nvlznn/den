import Foundation
import Network
import Observation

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
