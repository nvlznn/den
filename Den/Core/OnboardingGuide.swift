import Foundation

/// 新手導覽什麼時候出現。
///
/// 一般是在選蛋頁選完第一顆蛋之後跳出來。但 iCloud 裡已經有 Den 資料的人
/// （刪掉重裝、換新手機、同一個 Apple ID 的 iPad）不會經過選蛋頁，以前就永遠看不到導覽；
/// iCloud 比較慢時，選蛋頁也可能在按下去之前就被同步進來的舊資料換掉。這些人在這裡補看一次。
enum OnboardingGuide {
    /// `true` 表示導覽正在等著顯示，`false` 表示看過了；不存在表示這台裝置還沒開始過導覽。
    /// 存在本機，不會從 iCloud 同步，所以每台新裝置各看一次。
    static let key = "onboardingGuidePending"

    static func hasStarted(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) != nil
    }

    /// 要不要補看導覽。
    /// - Parameters:
    ///   - startedEmpty: 這次打開時手機上還沒有角色資料（新安裝、重新安裝）。從舊版更新的人一打開資料就在，不會補看。
    ///   - alreadyStarted: 這台裝置已經開始過導覽（`hasStarted`）。
    ///   - hasLibrary: 角色資料已經準備好。
    ///   - needsFirstEgg: 還要選第一顆蛋；選蛋頁選完會自己跳導覽，這裡不插手。
    ///   - waitingDone: 等 iCloud 的畫面已經播完，導覽才不會疊在蛋飛過來的動畫上。
    static func needsCatchUp(startedEmpty: Bool, alreadyStarted: Bool, hasLibrary: Bool,
                             needsFirstEgg: Bool, waitingDone: Bool) -> Bool {
        startedEmpty && !alreadyStarted && hasLibrary && !needsFirstEgg && waitingDone
    }
}
