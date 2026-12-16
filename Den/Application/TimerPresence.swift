import Foundation

/// 計時狀態要同步到 app 外面的地方：Live Activity 與倒數提醒。
@MainActor
protocol TimerPresence {
    func show(_ session: ActiveSession, tagName: String?, displayCharacterID: String?)
    /// `tagName` 是 nil 時維持原本顯示的標籤。
    func update(_ session: ActiveSession, tagName: String?)
    func hide()
    /// 讓排好的提醒跟計時一致；`nil` 表示沒有計時，全部取消。
    func syncAlerts(_ session: ActiveSession?)
    /// 鬧鐘權限在系統設定被撤掉時關掉鬧鐘模式；真的有關掉才回傳 true。
    func turnOffAlarmModeIfRevoked() -> Bool
}
