import Foundation

/// 朋友系統的公開資料庫。誰都能讀，但每筆資料只有建立的人能改。
///
/// 「查詢」有延遲，剛寫的要過一陣子才查得到。自己的紀錄名稱只有自己算得出來（別人搶不走），
/// 所以自己的用名稱直接讀、即時；別人的只能查詢。
/// 建立者跟內容對不上的（偽造的）不會回傳。
@MainActor
protocol SocialDatabase {
    /// 目前 iCloud 帳號的檔案 ID；沒登入是 nil。
    func currentProfileID() async throws -> String?

    /// 用 ID 讀。已經刪掉檔案的人直接略過；剛建的要過一陣子才找得到（自己的即時）。
    func profiles(ids: Set<String>) async throws -> [FriendProfile]
    /// 只寫有設定的欄位；還沒有檔案就建立。
    func saveProfile(id: String, changes: ProfileChanges) async throws
    /// 刪掉檔案、User ID 和我送出的所有邀請（`people` 是查詢可能還沒找到的）。
    func deleteProfile(_ profile: FriendProfile, edgesTo people: Set<String>) async throws

    /// 用 ID 讀：這個 User ID 是誰的。
    func profileID(handle: String) async throws -> String?
    /// 搶一個 User ID；已經存在就不寫、回傳 false。
    func claimHandle(_ handle: String, profileID: String) async throws -> Bool
    func deleteHandle(_ handle: String) async throws

    /// 查詢：別人送給他的邀請。
    func edges(to id: String) async throws -> [FriendEdge]
    /// 我送出的所有邀請，即時。`people` 是剛送、查詢可能還找不到的對象。
    func myEdges(including people: Set<String>) async throws -> [FriendEdge]
    /// `edge.from` 是我。
    func saveEdge(_ edge: FriendEdge, notice: FriendNotice) async throws
    /// 刪掉我送給他的邀請，舊版 app 存的也一起刪。
    func deleteEdge(to id: String) async throws

    func report(_ target: String, by reporter: String, reason: ReportReason) async throws
}
