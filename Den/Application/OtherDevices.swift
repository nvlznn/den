import Foundation

/// 同一個帳號的其他裝置：告訴它們這台在計時，也知道它們是不是在計時。
@MainActor
protocol OtherDevices {
    /// `nil` 表示這台沒有在計時。
    func publish(_ session: ActiveSession?)
    func reload()
    /// 別台正在計時時，首頁顯示的那行字。
    func notice(at now: Date) -> String?
}
