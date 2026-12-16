import Foundation

/// 朋友和房間要記住、但不公開的事，同一個帳號的裝置共用。
@MainActor
protocol SocialMemory: AnyObject {
    /// 這個帳號建過社交檔案。
    var hasProfile: Bool { get set }
    /// 跟我有關係的人（送過或收過邀請），讓查詢慢了也找得到。
    var knownPeople: Set<String> { get set }
    /// 拒絕過或移除過的人。
    var dismissedPeople: Set<String> { get set }
    var blockedPeople: [BlockedPerson] { get set }
    /// 我加入的房間：房間 ID → 最後知道的設定紀錄名稱。
    var joinedRooms: [String: String] { get set }
    /// 拒絕過的房間邀請。
    var dismissedInvites: Set<String> { get set }
}
