import Foundation

/// 讀一個房間現在的設定和成員。別人的紀錄只能查詢，剛寫的要過一陣子才看得到；自己的即時。
@MainActor
struct RoomReader {
    let database: any RoomDatabase

    /// 目前的設定：所有版本裡照規則挑出真的那一筆（見 `RoomConfig.current`）。
    func config(of roomID: String) async throws -> RoomConfig? {
        RoomConfig.current(of: try await database.configs(roomID: roomID))
    }

    /// 有效成員。
    func members(of config: RoomConfig) async throws -> [RoomMemberEntry] {
        RoomMembership.members(config: config, entries: try await database.entries(roomID: config.roomID))
    }
}
