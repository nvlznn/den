import Foundation

/// 讀書房間的公開資料庫。規則跟 `SocialDatabase` 一樣：只有建立者能改、查詢有延遲、偽造的不會回傳。
@MainActor
protocol RoomDatabase {
    /// 查詢：他加入的房間。
    func roomIDs(joinedBy profileID: String) async throws -> [String]

    /// 這個房間的所有版本：查詢到的，加上我自己寫的（即時，剛改的、剛接手的都在）。
    func configs(roomID: String) async throws -> [RoomConfig]
    /// `config.creatorID` 是我。
    func saveConfig(_ config: RoomConfig) async throws

    /// 這個房間的所有成員紀錄：查詢到的，加上我自己的（即時）。
    func entries(roomID: String) async throws -> [RoomMemberEntry]
    /// `notice` 給房主的推播用；房主自己的成員紀錄不會通知。
    func saveEntry(_ entry: RoomMemberEntry, notice: RoomNotice) async throws
    /// 刪掉我在這個房間的成員紀錄，舊版 app 存的也一起刪。
    func deleteMyEntry(roomID: String) async throws

    /// 查詢：送給他的邀請。
    func invites(to profileID: String) async throws -> [RoomInvite]
    /// 有任何一筆沒存成功就丟錯。
    /// `senderHandle`、`roomName` 給收到邀請的人的推播用。
    func saveInvites(_ invites: [RoomInvite], senderHandle: String, roomName: String) async throws
}
