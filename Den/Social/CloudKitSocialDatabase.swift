import CloudKit
import Foundation

/// 朋友和房間的 CloudKit 讀寫，全部放在公開資料庫。欄位見 `SocialRecord`。
@MainActor
final class CloudKitSocialDatabase {
    private let containerID: String
    // 第一次連線才建立：單元測試載入 app 時不會碰到 CloudKit。
    private lazy var container = CKContainer(identifier: containerID)
    private var database: CKDatabase { container.publicCloudDatabase }
    private var myID: String?

    init(containerID: String) {
        self.containerID = containerID
    }

    // MARK: 讀

    /// 用名稱直接讀（即時），不存在的略過；其他錯誤（例如沒網路）就丟錯。
    private func records(_ names: [String]) async throws -> [CKRecord] {
        var found: [CKRecord] = []
        // 一次最多抓 200 筆。
        for start in stride(from: 0, to: names.count, by: 200) {
            let batch = names[start..<min(start + 200, names.count)].map { CKRecord.ID(recordName: $0) }
            for (_, result) in try await database.records(for: batch) {
                switch result {
                case .success(let record): found.append(record)
                case .failure(let error as CKError) where error.code == .unknownItem: continue
                case .failure(let error): throw error
                }
            }
        }
        return found
    }

    /// 某個欄位等於 `value` 的全部紀錄（自動翻頁）。
    private func query(_ kind: SocialRecord.Kind, _ field: String, is value: String) async throws -> [CKRecord] {
        let query = CKQuery(recordType: kind.rawValue, predicate: NSPredicate(format: "%K == %@", field, value))
        var records: [CKRecord] = []
        var page = try await database.records(matching: query)
        while true {
            records += page.matchResults.compactMap { try? $0.1.get() }
            guard let cursor = page.queryCursor else { return records }
            page = try await database.records(continuingMatchFrom: cursor)
        }
    }

    /// 記錄的建立者換算成檔案 ID。自己建的記錄，CloudKit 給的是預設名稱，換成自己的 ID。
    private func creatorID(of record: CKRecord) -> String? {
        guard let name = record.creatorUserRecordID?.recordName else { return nil }
        return name == CKCurrentUserDefaultName ? myID : SocialID.profileID(forUserRecordName: name)
    }

    // MARK: 寫

    /// 一次存好幾筆時，個別失敗不會丟出錯誤，要一筆一筆看。預設只寫有設定的欄位，不用先抓下來。
    private func save(_ records: [CKRecord], policy: CKModifyRecordsOperation.RecordSavePolicy = .changedKeys) async throws {
        let result = try await database.modifyRecords(saving: records, deleting: [], savePolicy: policy)
        for record in records { _ = try result.saveResults[record.recordID]?.get() }
    }

    /// 本來就不存在的算刪成功。
    private func delete(_ names: [String]) async throws {
        let result = try await database.modifyRecords(saving: [], deleting: names.map { CKRecord.ID(recordName: $0) })
        for case .failure(let error) in result.deleteResults.values where (error as? CKError)?.code != .unknownItem { throw error }
    }
}

extension CloudKitSocialDatabase: SocialDatabase {
    func currentProfileID() async throws -> String? {
        guard try await container.accountStatus() == .available else { return nil }
        let id = SocialID.profileID(forUserRecordName: try await container.userRecordID().recordName)
        myID = id
        return id
    }

    func profiles(ids: Set<String>) async throws -> [FriendProfile] {
        try await records(Array(ids)).compactMap(SocialRecord.profile(from:))
    }

    func saveProfile(id: String, changes: ProfileChanges) async throws {
        try await save([SocialRecord.profile(id: id, changes: changes)])
    }

    func deleteProfile(_ profile: FriendProfile, edgesTo people: Set<String>) async throws {
        try await delete(people.map { SocialID.edgeName(from: profile.id, to: $0) } + [SocialRecord.handleName(profile.handle), profile.id])
    }

    func profileID(handle: String) async throws -> String? {
        try await records([SocialRecord.handleName(handle)]).first?["profileID"] as? String
    }

    func claimHandle(_ handle: String, profileID: String) async throws -> Bool {
        do {
            try await save([SocialRecord.handle(handle, profileID: profileID)], policy: .ifServerRecordUnchanged)
            return true
        } catch let error as CKError where error.code == .serverRecordChanged {
            return false
        }
    }

    func deleteHandle(_ handle: String) async throws {
        try await delete([SocialRecord.handleName(handle)])
    }

    func edges(from id: String) async throws -> [FriendEdge] {
        try await query(.edge, "from", is: id).compactMap(edge(from:))
    }

    func edges(to id: String) async throws -> [FriendEdge] {
        try await query(.edge, "to", is: id).compactMap(edge(from:))
    }

    func edges(between id: String, and others: Set<String>) async throws -> [FriendEdge] {
        try await records(others.flatMap { [SocialID.edgeName(from: id, to: $0), SocialID.edgeName(from: $0, to: id)] })
            .compactMap(edge(from:))
    }

    private func edge(from record: CKRecord) -> FriendEdge? {
        SocialRecord.edge(from: record, creatorID: creatorID(of: record))
    }

    func saveEdge(_ edge: FriendEdge, senderHandle: String) async throws {
        try await save([SocialRecord.edge(edge, senderHandle: senderHandle)])
    }

    func deleteEdge(_ edge: FriendEdge) async throws {
        try await delete([SocialID.edgeName(from: edge.from, to: edge.to)])
    }

    func report(_ target: String, by reporter: String, reason: ReportReason) async throws {
        try await save([SocialRecord.report(target, by: reporter, reason: reason)])
    }
}

extension CloudKitSocialDatabase: RoomDatabase {
    func roomIDs(joinedBy profileID: String) async throws -> [String] {
        try await query(.roomMember, "profileID", is: profileID).compactMap(entry(from:)).map(\.roomID)
    }

    func config(named recordName: String) async throws -> RoomConfig? {
        try await records([recordName]).first.flatMap(config(from:))
    }

    func configs(roomID: String) async throws -> [RoomConfig] {
        try await query(.roomConfig, "roomID", is: roomID).compactMap(config(from:))
    }

    private func config(from record: CKRecord) -> RoomConfig? {
        SocialRecord.config(from: record, creatorID: creatorID(of: record))
    }

    func saveConfig(_ config: RoomConfig) async throws {
        try await save([SocialRecord.config(config)])
    }

    func entries(roomID: String, profileIDs: Set<String>) async throws -> [RoomMemberEntry] {
        try await records(profileIDs.map { RoomConfig.memberRecordName(roomID: roomID, profileID: $0) }).compactMap(entry(from:))
    }

    func entries(roomID: String) async throws -> [RoomMemberEntry] {
        try await query(.roomMember, "roomID", is: roomID).compactMap(entry(from:))
    }

    private func entry(from record: CKRecord) -> RoomMemberEntry? {
        SocialRecord.entry(from: record, creatorID: creatorID(of: record))
    }

    func saveEntry(_ entry: RoomMemberEntry, notice: RoomNotice) async throws {
        try await save([SocialRecord.entry(entry, notice: notice)])
    }

    func deleteEntry(roomID: String, profileID: String) async throws {
        try await delete([RoomConfig.memberRecordName(roomID: roomID, profileID: profileID)])
    }

    func invites(to profileID: String) async throws -> [RoomInvite] {
        try await query(.roomInvite, "to", is: profileID).compactMap { SocialRecord.invite(from: $0, creatorID: creatorID(of: $0)) }
    }

    func saveInvites(_ invites: [RoomInvite], senderHandle: String, roomName: String) async throws {
        try await save(invites.map { SocialRecord.invite($0, senderHandle: senderHandle, roomName: roomName) })
    }

    func deleteLegacyInvites(roomID: String, to profileIDs: [String]) async throws {
        let names = profileIDs.map { RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: $0) }
        // 個別被拒絕的放在結果裡、不會丟錯；整個請求失敗才會。
        _ = try await database.modifyRecords(saving: [], deleting: names.map { CKRecord.ID(recordName: $0) })
    }
}
