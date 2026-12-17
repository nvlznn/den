import Foundation

/// 所有使用者的專注總時數。公開的只有秒數和看不出是誰的 ID。
@MainActor
protocol CommunityDatabase {
    /// 現在登入的 iCloud 帳號；沒登入就是 nil。
    func accountID() async throws -> String?
    /// 加上一段時數。同一個帳號的同一個 `key` 只會算一次，重傳也不會多加。
    func add(seconds: Double, key: String, accountID: String) async throws
    func totalSeconds() async throws -> Double
}
