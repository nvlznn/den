import Foundation
import Observation

/// 這個版本還能不能用。舊版跟新版不相容時（例如 iCloud 的紀錄改了格式），開發者把最低版本調高，舊版就要求更新。
@MainActor
@Observable
final class UpdateRequirement {
    /// 上次查到的最低版本：離線重開也照樣擋。存最低版本而不是「擋不擋」，更新完就不會被舊答案擋住。
    static let minimumKey = "minimumVersion"

    private(set) var isOutdated: Bool
    private let current: AppVersion?
    private let source: any MinimumVersionSource
    private let defaults: UserDefaults
    /// 啟動時兩個地方會同時查：比已採用的答案更早發出的就不用，慢回來的舊答案才不會蓋掉新的。
    /// 失敗不算答案：新的那次沒網路，舊的那次回來的答案照用。
    private var asked = 0
    private var applied = 0

    /// `current` 讀不到就不擋。
    init(current: AppVersion?, source: any MinimumVersionSource, defaults: UserDefaults = .standard) {
        self.current = current
        self.source = source
        self.defaults = defaults
        isOutdated = Self.isOutdated(current, below: defaults.string(forKey: Self.minimumKey).flatMap(AppVersion.init))
    }

    func check() async {
        asked += 1
        let ask = asked
        // 連不上（沒網路、網站掛了）就照上次的結果，不因此擋人。
        guard let minimum = try? await source.minimumVersion(), ask > applied else { return }
        applied = ask
        defaults.set(minimum.description, forKey: Self.minimumKey)
        isOutdated = Self.isOutdated(current, below: minimum)
    }

    private static func isOutdated(_ current: AppVersion?, below minimum: AppVersion?) -> Bool {
        guard let current, let minimum else { return false }
        return current < minimum
    }
}
