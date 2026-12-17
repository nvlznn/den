import Foundation

/// 讀書房間的公開資料庫。規則跟 `SocialDatabase` 一樣：只有建立者能改、查詢有延遲、偽造的不會回傳。
@MainActor
protocol RoomDatabase {
    /// 查詢：他加入的房間。
    func roomIDs(joinedBy profileID: String) async throws -> [String]

    /// 用紀錄名稱讀一版設定。
    func config(named recordName: String) async throws -> RoomConfig?
    /// 查詢：這個房間的所有版本。
    func configs(roomID: String) async throws -> [RoomConfig]
    func saveConfig(_ config: RoomConfig) async throws

    /// 用 ID 讀這些人的成員紀錄。
    func entries(roomID: String, profileIDs: Set<String>) async throws -> [RoomMemberEntry]
    /// 查詢：這個房間的所有成員紀錄。
    func entries(roomID: String) async throws -> [RoomMemberEntry]
    /// `notice` 給房主的推播用；房主自己的成員紀錄不會通知。
    func saveEntry(_ entry: RoomMemberEntry, notice: RoomNotice) async throws
    func deleteEntry(roomID: String, profileID: String) async throws

    /// 查詢：送給他的邀請。
    func invites(to profileID: String) async throws -> [RoomInvite]
    /// 有任何一筆沒存成功就丟錯。
    /// `senderHandle`、`roomName` 給收到邀請的人的推播用。
    func saveInvites(_ invites: [RoomInvite], senderHandle: String, roomName: String) async throws
    /// 刪掉 15.0 以前的邀請：它們佔著對方成員紀錄的名稱，對方會加不進來。
    /// 不是自己建的會被拒絕（例如那其實是對方自己的成員紀錄），略過不算失敗；連不上才丟錯。
    func deleteLegacyInvites(roomID: String, to profileIDs: [String]) async throws
}
