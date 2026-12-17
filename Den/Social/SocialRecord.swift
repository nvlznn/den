import CloudKit
import CryptoKit
import Foundation

extension SocialID {
    /// 公開檔案的 recordName，由 iCloud 帳號推導：換裝置或重裝都會得到同一個，不用查詢。
    static func profileID(forUserRecordName userRecordName: String) -> String {
        SHA256.hash(data: Data((userRecordName + ":profile").utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// CloudKit 紀錄和 app 資料的互相轉換。寫和讀的欄位名稱要一致（測試會來回檢查）。
///
/// 公開資料庫誰都能建紀錄，所以內容寫的是誰不算數，要跟 `creatorID`（iCloud 帳號驗證過的建立者）對得上；
/// 對不上的是偽造的，回傳 nil。
enum SocialRecord {
    enum Kind: String {
        case profile = "Profile"
        case handle = "Handle"
        case edge = "FriendEdge"
        case report = "Report"
        case roomConfig = "RoomConfig"
        case roomMember = "RoomMember"
        case roomInvite = "RoomInvite"
    }

    /// 推播用的欄位。訂閱的條件一律是「`notifyTo` 是我」：沒寫的（自己的動作、16.0 以前的紀錄）不會通知。
    enum Push {
        static let notifyTo = "notifyTo"
        static let senderHandle = "senderHandle"
        static let roomName = "roomName"
        /// 好友關係：1 是接受了對方的邀請，0 是新的邀請。
        static let accepts = "accepts"
    }

    private static func make(_ kind: Kind, _ name: String) -> CKRecord {
        CKRecord(recordType: kind.rawValue, recordID: CKRecord.ID(recordName: name))
    }

    // MARK: 朋友

    static func handleName(_ handle: String) -> String {
        // recordName 不能用底線開頭，所以加前綴。
        "h_" + handle
    }

    static func handle(_ handle: String, profileID: String) -> CKRecord {
        let record = make(.handle, handleName(handle))
        record["profileID"] = profileID
        return record
    }

    static func edge(_ edge: FriendEdge, named name: String, notice: FriendNotice) -> CKRecord {
        let record = make(.edge, name)
        record["from"] = edge.from
        record["to"] = edge.to
        record[Push.notifyTo] = edge.to
        record[Push.senderHandle] = notice.senderHandle
        record[Push.accepts] = notice.accepts ? 1 : 0
        return record
    }

    static func edge(from record: CKRecord, creatorID: String?) -> FriendEdge? {
        guard let from = record["from"] as? String, let to = record["to"] as? String, from == creatorID else { return nil }
        return FriendEdge(from: from, to: to)
    }

    static func report(_ target: String, by reporter: String, reason: ReportReason) -> CKRecord {
        let record = make(.report, UUID().uuidString)
        record["reporter"] = reporter
        record["target"] = target
        record["reason"] = reason.rawValue
        return record
    }

    /// 只放有設定的欄位，其他欄位在伺服器上不會變。
    static func profile(named name: String, id: String, changes: ProfileChanges) -> CKRecord {
        let record = make(.profile, name)
        record["profileID"] = id
        if let handle = changes.handle { record["handle"] = handle }
        if let displayName = changes.displayName { record["displayName"] = displayName }
        if let characterID = changes.characterID { record["characterID"] = characterID }
        if let stats = changes.stats {
            record["level"] = stats.level
            record["todaySeconds"] = stats.todaySeconds
            record["todayEnds"] = stats.todayEnds
            record["weekSeconds"] = stats.weekSeconds
            record["weekEnds"] = stats.weekEnds
            record["monthSeconds"] = stats.monthSeconds
            record["monthEnds"] = stats.monthEnds
            record["updatedAt"] = Date.now
        }
        if let status = changes.status {
            record["focusStart"] = status.focusStart
            record["pausedAt"] = status.pausedAt
        }
        return record
    }

    static func profile(from record: CKRecord, creatorID: String?) -> FriendProfile? {
        guard let id = record["profileID"] as? String, id == creatorID,
              let handle = record["handle"] as? String, let name = record["displayName"] as? String else { return nil }
        let stats = PublicStats(
            todaySeconds: (record["todaySeconds"] as? NSNumber)?.doubleValue ?? 0,
            todayEnds: record["todayEnds"] as? Date ?? .distantPast,
            weekSeconds: (record["weekSeconds"] as? NSNumber)?.doubleValue ?? 0,
            weekEnds: record["weekEnds"] as? Date ?? .distantPast,
            level: (record["level"] as? NSNumber)?.intValue ?? 0,
            monthSeconds: (record["monthSeconds"] as? NSNumber)?.doubleValue ?? 0,
            monthEnds: record["monthEnds"] as? Date ?? .distantPast
        )
        return FriendProfile(
            id: id,
            handle: handle,
            displayName: name,
            characterID: record["characterID"] as? String ?? "egg",
            stats: stats,
            status: FocusStatus(focusStart: record["focusStart"] as? Date, pausedAt: record["pausedAt"] as? Date)
        )
    }

    /// 16.0 的檔案用 ID 當名稱，別人算得出來：內容原封不動搬到新名稱。
    static func movedProfile(_ old: CKRecord, named name: String) -> CKRecord {
        let record = make(.profile, name)
        for key in old.allKeys() { record[key] = old[key] }
        record["profileID"] = old.recordID.recordName
        return record
    }

    // MARK: 房間

    /// 房間的第 1 版用房間 ID 取名。房間 ID 是房主建房時才產生的，沒人能先佔走；名稱也改不了。
    static func firstConfigName(roomID: String) -> String { "\(roomID)_v1" }
    /// 16.0 存的第 1 版。
    static func oldFirstConfigName(roomID: String, creatorID: String) -> String { "\(roomID)_v1_\(creatorID)" }

    static func config(_ config: RoomConfig, named name: String) -> CKRecord {
        let record = make(.roomConfig, name)
        record["roomID"] = config.roomID
        record["version"] = config.version
        record["ownerID"] = config.ownerID
        record["name"] = config.name
        record["about"] = config.description
        record["joinCode"] = config.joinCode
        record["members"] = config.members
        record["banned"] = config.banned
        record["deleted"] = config.deleted ? 1 : 0
        record[Push.notifyTo] = config.handedOverTo
        return record
    }

    static func config(from record: CKRecord, creatorID: String?) -> RoomConfig? {
        guard let creatorID,
              let roomID = record["roomID"] as? String,
              let version = (record["version"] as? NSNumber)?.intValue,
              let ownerID = record["ownerID"] as? String else { return nil }
        // 第 1 版只認名稱裡就有這個房間 ID 的（16.0 存的是「房間ID_v1_建立者」）：
        // 欄位改得了，別人不能把自己更早建的紀錄改指到這個房間。
        if version == 1, ![firstConfigName(roomID: roomID), oldFirstConfigName(roomID: roomID, creatorID: creatorID)].contains(record.recordID.recordName) {
            return nil
        }
        return RoomConfig(
            roomID: roomID,
            version: version,
            creatorID: creatorID,
            ownerID: ownerID,
            name: record["name"] as? String ?? "",
            description: record["about"] as? String ?? "",
            joinCode: record["joinCode"] as? String ?? "",
            members: record["members"] as? [String] ?? [],
            banned: record["banned"] as? [String] ?? [],
            deleted: (record["deleted"] as? NSNumber)?.boolValue ?? false,
            // 伺服器一定會給；萬一沒有，建立時間當作最晚、修改時間當作最早，都不會蓋過別人。
            createdAt: record.creationDate ?? .distantFuture,
            updatedAt: record.modificationDate ?? .distantPast
        )
    }

    static func entry(_ entry: RoomMemberEntry, named name: String, notice: RoomNotice) -> CKRecord {
        let record = make(.roomMember, name)
        record["roomID"] = entry.roomID
        record["profileID"] = entry.profileID
        record["joinCode"] = entry.joinCode
        record["joinedAt"] = entry.joinedAt
        record[Push.notifyTo] = notice.notifyTo
        record[Push.senderHandle] = notice.senderHandle
        record[Push.roomName] = notice.roomName
        return record
    }

    static func entry(from record: CKRecord, creatorID: String?) -> RoomMemberEntry? {
        guard let roomID = record["roomID"] as? String,
              let profileID = record["profileID"] as? String, profileID == creatorID else { return nil }
        return RoomMemberEntry(
            roomID: roomID,
            profileID: profileID,
            joinCode: record["joinCode"] as? String ?? "",
            joinedAt: record["joinedAt"] as? Date ?? record.creationDate ?? .distantFuture
        )
    }

    static func invite(_ invite: RoomInvite, named name: String, senderHandle: String, roomName: String) -> CKRecord {
        let record = make(.roomInvite, name)
        record["roomID"] = invite.roomID
        record["from"] = invite.from
        record["to"] = invite.to
        record[Push.notifyTo] = invite.to
        record[Push.senderHandle] = senderHandle
        record[Push.roomName] = roomName
        return record
    }

    static func invite(from record: CKRecord, creatorID: String?) -> RoomInvite? {
        guard let roomID = record["roomID"] as? String, let to = record["to"] as? String,
              let from = record["from"] as? String, from == creatorID else { return nil }
        return RoomInvite(roomID: roomID, from: from, to: to)
    }
}
