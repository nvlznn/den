import Foundation

/// 朋友系統的公開資料庫。誰都能讀，但每筆資料只有建立的人能改。
///
/// 「查詢」有延遲，剛寫的要過一陣子才查得到；用 ID 直接讀才即時。
/// 建立者跟內容對不上的（偽造的）不會回傳。
@MainActor
protocol SocialDatabase {
    /// 目前 iCloud 帳號的檔案 ID；沒登入是 nil。
    func currentProfileID() async throws -> String?

    /// 用 ID 讀。已經刪掉檔案的人直接略過。
    func profiles(ids: Set<String>) async throws -> [FriendProfile]
    /// 只寫有設定的欄位；還沒有檔案就建立。
    func saveProfile(id: String, changes: ProfileChanges) async throws
    /// 刪掉檔案、User ID 和送給 `people` 的邀請。
    func deleteProfile(_ profile: FriendProfile, edgesTo people: Set<String>) async throws

    /// 用 ID 讀：這個 User ID 是誰的。
    func profileID(handle: String) async throws -> String?
    /// 搶一個 User ID；已經存在就不寫、回傳 false。
    func claimHandle(_ handle: String, profileID: String) async throws -> Bool
    func deleteHandle(_ handle: String) async throws

    /// 查詢：他送出的邀請。
    func edges(from id: String) async throws -> [FriendEdge]
    /// 查詢：別人送給他的邀請。
    func edges(to id: String) async throws -> [FriendEdge]
    /// 用 ID 讀：他跟這些人之間的邀請，兩個方向都有。
    func edges(between id: String, and others: Set<String>) async throws -> [FriendEdge]
    /// `senderHandle` 是給對方推播顯示的。
    func saveEdge(_ edge: FriendEdge, senderHandle: String) async throws
    func deleteEdge(_ edge: FriendEdge) async throws

    func report(_ target: String, by reporter: String, reason: ReportReason) async throws
}
