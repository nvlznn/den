import CloudKit
import Foundation

/// 朋友和房間的 CloudKit 讀寫，全部放在公開資料庫。欄位見 `SocialRecord`。
///
/// 自己建的紀錄名稱用 `PrivateNames` 算，別人搶不走。別人的紀錄只能查詢。
@MainActor
final class CloudKitSocialDatabase {
    private let containerID: String
    // 第一次連線才建立：單元測試載入 app 時不會碰到 CloudKit。
    private lazy var container = CKContainer(identifier: containerID)
    private var database: CKDatabase { container.publicCloudDatabase }
    private let secret: NameSecret
    /// 換帳號時清掉，下次用到再問。
    private var myID: String?
    private var isProfileMoved = false
    /// 換帳號就加一：做到一半換了帳號的，要重來。
    private var account = 0
    private var accountObserver: (any NSObjectProtocol)?

    init(containerID: String, secret: NameSecret) {
        self.containerID = containerID
        self.secret = secret
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.myID = nil
                self?.isProfileMoved = false
                self?.account += 1
            }
        }
    }

    // MARK: 讀

    /// 一次請求最多 200 筆。
    private static func batches<T>(_ items: [T]) -> [ArraySlice<T>] {
        stride(from: 0, to: items.count, by: 200).map { items[$0..<min($0 + 200, items.count)] }
    }

    /// 用名稱直接讀（即時），不存在的略過；其他錯誤（例如沒網路）就丟錯。
    private func records(_ names: [String]) async throws -> [CKRecord] {
        var found: [CKRecord] = []
        for batch in Self.batches(names) {
            for (_, result) in try await database.records(for: batch.map { CKRecord.ID(recordName: $0) }) {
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
        try await query(kind, NSPredicate(format: "%K == %@", field, value))
    }

    private func query(_ kind: SocialRecord.Kind, _ predicate: NSPredicate) async throws -> [CKRecord] {
        let query = CKQuery(recordType: kind.rawValue, predicate: predicate)
        var records: [CKRecord] = []
        var page = try await database.records(matching: query)
        while true {
            records += try page.matchResults.map { try $0.1.get() }
            guard let cursor = page.queryCursor else { return records }
            page = try await database.records(continuingMatchFrom: cursor)
        }
    }

    /// 記錄的建立者換算成檔案 ID。自己建的記錄，CloudKit 給的是預設名稱，換成自己的 ID。
    private func creatorID(of record: CKRecord, me: String) -> String? {
        guard let name = record.creatorUserRecordID?.recordName else { return nil }
        return name == CKCurrentUserDefaultName ? me : SocialID.profileID(forUserRecordName: name)
    }

    private func isMine(_ record: CKRecord) -> Bool {
        record.creatorUserRecordID?.recordName == CKCurrentUserDefaultName
    }

    private func me() async throws -> String {
        if let myID { return myID }
        guard let id = try await currentProfileID() else { throw CKError(.notAuthenticated) }
        return id
    }

    /// 查詢到的可能是舊的（剛改、剛刪的還在），只拿來找名稱；內容一律用名稱直接讀。
    /// `myNames` 是我用密語取名、查詢可能還找不到的紀錄。
    private func current(_ queried: [CKRecord], plus myNames: [String] = []) async throws -> [CKRecord] {
        try await records(Array(Set(queried.map(\.recordID.recordName) + myNames)))
    }

    // MARK: 寫

    /// 一次存好幾筆時，個別失敗不會丟出錯誤，要一筆一筆看。預設只寫有設定的欄位，不用先抓下來。
    private func save(_ records: [CKRecord], policy: CKModifyRecordsOperation.RecordSavePolicy = .changedKeys) async throws {
        let result = try await database.modifyRecords(saving: records, deleting: [], savePolicy: policy)
        for record in records { _ = try result.saveResults[record.recordID]?.get() }
    }

    /// 名稱已經有紀錄就不寫，回傳 false。
    private func create(_ record: CKRecord) async throws -> Bool {
        do {
            try await save([record], policy: .ifServerRecordUnchanged)
            return true
        } catch let error as CKError where error.code == .serverRecordChanged {
            return false
        }
    }

    /// 本來就不存在的算刪成功。
    private func delete(_ names: [String]) async throws {
        let result = try await database.modifyRecords(saving: [], deleting: names.map { CKRecord.ID(recordName: $0) })
        for case .failure(let error) in result.deleteResults.values where (error as? CKError)?.code != .unknownItem { throw error }
    }

    /// 刪掉用密語取名的，加上查詢找到的自己的（舊版 app 取的名稱）。同一筆可能兩邊都有，只刪一次。
    private func delete(_ names: [String], andMineAmong queried: [CKRecord]) async throws {
        try await delete(Array(Set(names + queried.filter(isMine).map(\.recordID.recordName))))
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
        guard !ids.isEmpty else { return [] }
        let me = try await self.me()
        let mine = ids.contains(me) ? [try await myProfileName()] : []
        var queried: [CKRecord] = []
        for batch in Self.batches(Array(ids)) {
            queried += try await query(.profile, NSPredicate(format: "profileID IN %@", Array(batch)))
        }
        var seen: Set<String> = []
        return try await current(queried, plus: mine)
            .compactMap { SocialRecord.profile(from: $0, creatorID: creatorID(of: $0, me: me)) }
            .filter { seen.insert($0.id).inserted }
    }

    /// 自己檔案的名稱。16.0 的檔案用 ID 當名稱、別人算得出來，第一次用到時搬過去。
    private func myProfileName() async throws -> String {
        while true {
            let started = account
            let id = try await me()
            let name = try await secret.names().profile
            if isProfileMoved { return name }
            let found = try await records([name, id])
            let old = found.first { $0.recordID.recordName == id && isMine($0) }
            if let old, !found.contains(where: { $0.recordID.recordName == name }) {
                // 另一台裝置剛好先搬好的話，就用它的。
                _ = try await create(SocialRecord.movedProfile(old, named: name))
            }
            guard started == account else { continue }
            if old != nil { try await delete([id]) }
            guard started == account else { continue }
            isProfileMoved = true
            return name
        }
    }

    func saveProfile(id: String, changes: ProfileChanges) async throws {
        try await save([SocialRecord.profile(named: myProfileName(), id: id, changes: changes)])
    }

    func deleteProfile(_ profile: FriendProfile, edgesTo people: Set<String>) async throws {
        let names = try await secret.names()
        // 16.0 的檔案用檔案 ID 取名，別人可能先佔走：只刪自己建的，否則刪除永遠失敗。
        let oldProfile = try await records([profile.id])
        try await delete([names.profile, SocialRecord.handleName(profile.handle)] + people.map(names.edge(to:)),
                         andMineAmong: query(.edge, "from", is: profile.id) + oldProfile)
    }

    func profileID(handle: String) async throws -> String? {
        try await records([SocialRecord.handleName(handle)]).first?["profileID"] as? String
    }

    func claimHandle(_ handle: String, profileID: String) async throws -> Bool {
        try await create(SocialRecord.handle(handle, profileID: profileID))
    }

    func deleteHandle(_ handle: String) async throws {
        try await delete([SocialRecord.handleName(handle)])
    }

    func edges(to id: String) async throws -> [FriendEdge] {
        let me = try await self.me()
        return try await current(query(.edge, "to", is: id)).compactMap { SocialRecord.edge(from: $0, creatorID: creatorID(of: $0, me: me)) }
    }

    func myEdges(including people: Set<String>) async throws -> [FriendEdge] {
        let me = try await self.me()
        let names = try await secret.names()
        return try await current(query(.edge, "from", is: me), plus: people.map(names.edge(to:)))
            .compactMap { SocialRecord.edge(from: $0, creatorID: creatorID(of: $0, me: me)) }
    }

    func saveEdge(_ edge: FriendEdge, notice: FriendNotice) async throws {
        let names = try await secret.names()
        try await save([SocialRecord.edge(edge, named: names.edge(to: edge.to), notice: notice)])
    }

    func deleteEdge(to id: String) async throws {
        let names = try await secret.names()
        let found = try await query(.edge, NSPredicate(format: "from == %@ AND to == %@", me(), id))
        try await delete([names.edge(to: id)], andMineAmong: found)
    }

    func report(_ target: String, by reporter: String, reason: ReportReason) async throws {
        try await save([SocialRecord.report(target, by: reporter, reason: reason)])
    }
}

extension CloudKitSocialDatabase: RoomDatabase {
    func roomIDs(joinedBy profileID: String) async throws -> [String] {
        let me = try await self.me()
        return try await query(.roomMember, "profileID", is: profileID)
            .compactMap { SocialRecord.entry(from: $0, creatorID: creatorID(of: $0, me: me)) }.map(\.roomID)
    }

    func configs(roomID: String) async throws -> [RoomConfig] {
        let me = try await self.me()
        let names = try await secret.names()
        let queried = try await query(.roomConfig, "roomID", is: roomID)
        // 我可能寫過、查詢還找不到的版本：剛建的第 1 版、改過的現有版本、剛接手的下一版。
        let versions = Set(queried.compactMap { ($0["version"] as? NSNumber)?.intValue })
        let mine = versions.union([(versions.max() ?? 0) + 1]).filter { $0 > 1 }.map { names.config(roomID: roomID, version: $0) }
        return try await current(queried, plus: mine + [SocialRecord.firstConfigName(roomID: roomID)])
            .compactMap { SocialRecord.config(from: $0, creatorID: creatorID(of: $0, me: me)) }
    }

    func saveConfig(_ config: RoomConfig) async throws {
        try await save([SocialRecord.config(config, named: configName(config))])
    }

    private func configName(_ config: RoomConfig) async throws -> String {
        guard config.version == 1 else { return try await secret.names().config(roomID: config.roomID, version: config.version) }
        // 16.0 開的房間：繼續寫原本那筆，新名稱可能已經被成員先佔走。
        let old = SocialRecord.oldFirstConfigName(roomID: config.roomID, creatorID: try await me())
        return try await records([old]).contains(where: isMine) ? old : SocialRecord.firstConfigName(roomID: config.roomID)
    }

    func entries(roomID: String) async throws -> [RoomMemberEntry] {
        let me = try await self.me()
        let names = try await secret.names()
        return try await current(query(.roomMember, "roomID", is: roomID), plus: [names.entry(roomID: roomID)])
            .compactMap { SocialRecord.entry(from: $0, creatorID: creatorID(of: $0, me: me)) }
    }

    func saveEntry(_ entry: RoomMemberEntry, notice: RoomNotice) async throws {
        let names = try await secret.names()
        try await save([SocialRecord.entry(entry, named: names.entry(roomID: entry.roomID), notice: notice)])
    }

    func deleteMyEntry(roomID: String) async throws {
        let names = try await secret.names()
        let found = try await query(.roomMember, NSPredicate(format: "roomID == %@ AND profileID == %@", roomID, me()))
        try await delete([names.entry(roomID: roomID)], andMineAmong: found)
    }

    func invites(to profileID: String) async throws -> [RoomInvite] {
        let me = try await self.me()
        return try await current(query(.roomInvite, "to", is: profileID))
            .compactMap { SocialRecord.invite(from: $0, creatorID: creatorID(of: $0, me: me)) }
    }

    func saveInvites(_ invites: [RoomInvite], senderHandle: String, roomName: String) async throws {
        let names = try await secret.names()
        try await save(invites.map {
            SocialRecord.invite($0, named: names.invite(roomID: $0.roomID, to: $0.to), senderHandle: senderHandle, roomName: roomName)
        })
    }
}
