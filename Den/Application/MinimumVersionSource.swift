import Foundation

/// 開發者設定的最低版本。連不上就丟錯。
@MainActor
protocol MinimumVersionSource {
    func minimumVersion() async throws -> AppVersion
}
