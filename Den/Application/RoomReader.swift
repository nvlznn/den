import Foundation

/// 讀一個房間現在的設定和成員。用 ID 讀才即時，查詢只用來補還不知道的部分。
@MainActor
struct RoomReader {
    let database: any RoomDatabase
    let memory: any SocialMemory

    /// 目前的設定。記得紀錄名稱就用 ID 讀；不記得（別台加入的、剛掃 QR code）才用查詢找第一筆。
    /// 轉讓過的話，下一版的名稱是固定的，一路用 ID 讀下去。
    func config(of roomID: String) async throws -> RoomConfig? {
        var config: RoomConfig?
        if let name = memory.joinedRooms[roomID] { config = try await database.config(named: name) }
        if config == nil { config = RoomConfig.current(of: try await database.configs(roomID: roomID)) }
        while let current = config, let next = current.successorRecordName,
              let successor = try await database.config(named: next), successor.creatorID == current.ownerID {
            config = successor
        }
        return config
    }

    /// 有效成員。名單和 `others` 用 ID 讀，查詢補上剛掃 QR code 加入、還不在名單上的人；查不到就算了。
    func members(of config: RoomConfig, others: Set<String> = []) async throws -> [RoomMemberEntry] {
        var entries = try await database.entries(roomID: config.roomID, profileIDs: others.union(config.members))
        let queried = (try? await database.entries(roomID: config.roomID)) ?? []
        entries += queried.filter { found in !entries.contains { $0.profileID == found.profileID } }
        return RoomMembership.members(config: config, entries: entries)
    }
}
