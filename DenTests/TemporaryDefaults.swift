import Foundation
import Testing

@MainActor
enum TemporaryDefaults {
    private static var count = 0

    /// 空的、沒有別的測試在用的設定。清掉之後系統還是會留一個空檔案，
    /// 所以用編號重複使用同一批：Mac 上測試跟平常用的 Den 放在一起，用亂數取名會一直累積。
    static func make() throws -> UserDefaults {
        count += 1
        let name = "DenTests-\(count)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
