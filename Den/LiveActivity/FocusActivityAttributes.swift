import ActivityKit
import Foundation

/// Live Activity 的樣式。預設是 Liquid Glass：只有明確選 Classic 才是 Classic，
/// 沒有值（更新 app 前就開始的 Live Activity）或不認得的值都當 Glass。
enum LiveActivityAppearance {
    static let key = "liveActivityAppearance"
    static let glass = "glass"
    static let classic = "classic"
    static let `default` = glass
}

/// 鎖定畫面與動態島上的計時。時間由系統用 `Text(timerInterval:)` 自己更新；
/// 只有暫停、繼續的時候 app 才會更新一次內容。
struct FocusActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 扣掉暫停時間之後的開始時間，計時從這裡算起。
        var startedAt: Date
        /// 倒數的預定結束時間（已把暫停的時間順延）；正計時為 nil。
        var endsAt: Date?
        /// 暫停開始的時間；沒有暫停就是 nil。
        var pausedAt: Date?
        /// 暫停時要顯示的固定文字（例如 `12:34`、`+0:45`）。暫停時不靠任何計時元件，直接顯示它，數字才一定不動。
        var pausedText: String?
        var appearance: String? = nil
        /// 只代表「沒選 Classic」。真正套用 Glass 還要 iOS 26 且沒開「降低透明度」（見 widget）。
        var usesGlass: Bool { appearance != LiveActivityAppearance.classic }
        var displayCharacterID: String? = nil
        /// 專注中換標籤後的名字；沒有就用 `FocusActivityAttributes.tagName`。
        var tagName: String? = nil
    }

    /// 開始時選的標籤（中途換標籤看 `ContentState.tagName`）。
    var tagName: String?
    /// 陪著專注的角色，動態島上畫的就是牠。
    var characterID: String?
}
