import CloudKit
import Foundation
@testable import Den

/// 大家共用的假公開資料庫，照 CloudKit 的規則做：
/// 1. 紀錄名稱不分類型，一個名稱只能有一筆。
/// 2. 只有建立者能改或刪。
/// 3. 查詢有延遲，剛寫的查不到；用名稱讀才即時（`queriesLag`）。
@MainActor
final class FakeSocialCloud {
    enum Value {
        case profile(FriendProfile)
        case handle(String)
        case edge(FriendEdge)
        case report
        case config(RoomConfig)
        case entry(RoomMemberEntry)
        case invite(RoomInvite)

        func isSameKind(as other: Value) -> Bool {
            switch (self, other) {
            case (.profile, .profile), (.handle, .handle), (.edge, .edge), (.report, .report),
                 (.config, .config), (.entry, .entry), (.invite, .invite): true
            default: false
            }
        }
    }

    struct Stored {
        var value: Value
        let creator: String
    }

    enum Failure: Error {
        case offline
        case permission
    }

    private(set) var records: [String: Stored] = [:]
    /// 存成功、會觸發推播的紀錄：app 真的寫給 iCloud 的那份，和它是新建還是修改。
    private(set) var pushes: [(record: CKRecord, isNew: Bool)] = []
    /// 收到幾個請求、寫進去幾次。
    private(set) var requests = 0
    private(set) var writes = 0
    var isOffline = false
    /// 查詢全部落空，像剛寫完還沒建好索引的時候。
    var queriesLag = false
    /// 擋住所有請求，像網路很慢的時候。跟 CloudKit 一樣，呼叫的 Task 被取消就丟錯。
    var isHeld = false
    /// 先放行這麼多個請求，只卡住再下一個；其他的照常通過。
    private var passesBeforeHold: Int?
    private var isSingleHeld = false
    private var held = 0

    func holdOne(after passes: Int) {
        passesBeforeHold = passes
        isSingleHeld = true
    }

    func releaseOne() { isSingleHeld = false }

    func arrive() async throws {
        requests += 1
        if let passes = passesBeforeHold {
            passesBeforeHold = passes == 0 ? nil : passes - 1
            if passes == 0 {
                held += 1
                defer { held -= 1 }
                while isSingleHeld { try await Task.sleep(for: .milliseconds(2)) }
            }
        }
        if isHeld {
            held += 1
            defer { held -= 1 }
            while isHeld { try await Task.sleep(for: .milliseconds(2)) }
        }
        if isOffline { throw Failure.offline }
        await Task.yield()
    }

    /// 等到有這麼多個請求被擋住。
    func waitUntilHeld(_ count: Int) async throws {
        while held < count { try await Task.sleep(for: .milliseconds(2)) }
    }

    func save(_ value: Value, named name: String, as user: String, sending record: CKRecord? = nil) throws {
        if let existing = records[name], existing.creator != user || !existing.value.isSameKind(as: value) { throw Failure.permission }
        let isNew = records[name] == nil
        records[name] = Stored(value: value, creator: user)
        writes += 1
        if let record { pushes.append((record, isNew)) }
    }

    func delete(_ name: String, as user: String) throws {
        guard let existing = records[name] else { return }
        guard existing.creator == user else { throw Failure.permission }
        records[name] = nil
    }

    func query() -> [Stored] { queriesLag ? [] : Array(records.values) }

    func creator(of name: String) -> String? { records[name]?.creator }
}

/// 一個 iCloud 帳號看到的公開資料庫。檔案 ID 就是帳號名稱。
@MainActor
final class FakeSocialDatabase {
    let cloud: FakeSocialCloud
    let user: String
    var isSignedIn = true

    init(cloud: FakeSocialCloud, user: String) {
        self.cloud = cloud
        self.user = user
    }
}

extension FakeSocialDatabase: SocialDatabase {
    func currentProfileID() async throws -> String? {
        try await cloud.arrive()
        return isSignedIn ? user : nil
    }

    func profiles(ids: Set<String>) async throws -> [FriendProfile] {
        try await cloud.arrive()
        return ids.compactMap { if case .profile(let profile)? = cloud.records[$0]?.value { profile } else { nil } }
    }

    func saveProfile(id: String, changes: ProfileChanges) async throws {
        try await cloud.arrive()
        var profile = FriendProfile(id: id, handle: "", displayName: "", characterID: "egg", stats: .empty)
        if case .profile(let existing)? = cloud.records[id]?.value { profile = existing }
        try cloud.save(.profile(changes.applied(to: profile)), named: id, as: user)
    }

    func deleteProfile(_ profile: FriendProfile, edgesTo people: Set<String>) async throws {
        try await cloud.arrive()
        for name in people.map({ SocialID.edgeName(from: profile.id, to: $0) }) + ["h_" + profile.handle, profile.id] {
            try cloud.delete(name, as: user)
        }
    }

    func profileID(handle: String) async throws -> String? {
        try await cloud.arrive()
        guard case .handle(let id)? = cloud.records["h_" + handle]?.value else { return nil }
        return id
    }

    func claimHandle(_ handle: String, profileID: String) async throws -> Bool {
        try await cloud.arrive()
        guard cloud.records["h_" + handle] == nil else { return false }
        try cloud.save(.handle(profileID), named: "h_" + handle, as: user)
        return true
    }

    func deleteHandle(_ handle: String) async throws {
        try await cloud.arrive()
        try cloud.delete("h_" + handle, as: user)
    }

    private func edge(_ stored: FakeSocialCloud.Stored) -> FriendEdge? {
        guard case .edge(let edge) = stored.value, edge.from == stored.creator else { return nil }
        return edge
    }

    func edges(from id: String) async throws -> [FriendEdge] {
        try await cloud.arrive()
        return cloud.query().compactMap(edge).filter { $0.from == id }
    }

    func edges(to id: String) async throws -> [FriendEdge] {
        try await cloud.arrive()
        return cloud.query().compactMap(edge).filter { $0.to == id }
    }

    func edges(between id: String, and others: Set<String>) async throws -> [FriendEdge] {
        try await cloud.arrive()
        return others.flatMap { [SocialID.edgeName(from: id, to: $0), SocialID.edgeName(from: $0, to: id)] }
            .compactMap { cloud.records[$0].flatMap(edge) }
    }

    func saveEdge(_ edge: FriendEdge, senderHandle: String) async throws {
        try await cloud.arrive()
        try cloud.save(.edge(edge), named: SocialID.edgeName(from: edge.from, to: edge.to), as: user,
                       sending: SocialRecord.edge(edge, senderHandle: senderHandle))
    }

    func deleteEdge(_ edge: FriendEdge) async throws {
        try await cloud.arrive()
        try cloud.delete(SocialID.edgeName(from: edge.from, to: edge.to), as: user)
    }

    func report(_ target: String, by reporter: String, reason: ReportReason) async throws {
        try await cloud.arrive()
        try cloud.save(.report, named: "report_\(target)", as: user)
    }
}

extension FakeSocialDatabase: RoomDatabase {
    private func config(_ stored: FakeSocialCloud.Stored) -> RoomConfig? {
        guard case .config(var config) = stored.value else { return nil }
        config.creatorID = stored.creator
        return config
    }

    private func entry(_ stored: FakeSocialCloud.Stored) -> RoomMemberEntry? {
        guard case .entry(let entry) = stored.value, entry.profileID == stored.creator else { return nil }
        return entry
    }

    func roomIDs(joinedBy profileID: String) async throws -> [String] {
        try await cloud.arrive()
        return cloud.query().compactMap(entry).filter { $0.profileID == profileID }.map(\.roomID)
    }

    func config(named recordName: String) async throws -> RoomConfig? {
        try await cloud.arrive()
        return cloud.records[recordName].flatMap(config)
    }

    func configs(roomID: String) async throws -> [RoomConfig] {
        try await cloud.arrive()
        return cloud.query().compactMap(config).filter { $0.roomID == roomID }
    }

    func saveConfig(_ config: RoomConfig) async throws {
        try await cloud.arrive()
        var written = config
        written.creatorID = user
        try cloud.save(.config(config), named: config.recordName, as: user, sending: SocialRecord.config(written))
    }

    func entries(roomID: String, profileIDs: Set<String>) async throws -> [RoomMemberEntry] {
        try await cloud.arrive()
        return profileIDs.compactMap { cloud.records[RoomConfig.memberRecordName(roomID: roomID, profileID: $0)].flatMap(entry) }
    }

    func entries(roomID: String) async throws -> [RoomMemberEntry] {
        try await cloud.arrive()
        return cloud.query().compactMap(entry).filter { $0.roomID == roomID }
    }

    func saveEntry(_ entry: RoomMemberEntry, notice: RoomNotice) async throws {
        try await cloud.arrive()
        try cloud.save(.entry(entry), named: RoomConfig.memberRecordName(roomID: entry.roomID, profileID: entry.profileID), as: user,
                       sending: SocialRecord.entry(entry, notice: notice))
    }

    func deleteEntry(roomID: String, profileID: String) async throws {
        try await cloud.arrive()
        try cloud.delete(RoomConfig.memberRecordName(roomID: roomID, profileID: profileID), as: user)
    }

    func invites(to profileID: String) async throws -> [RoomInvite] {
        try await cloud.arrive()
        return cloud.query().compactMap {
            guard case .invite(let invite) = $0.value, invite.to == profileID, invite.from == $0.creator else { return nil }
            return invite
        }
    }

    func saveInvites(_ invites: [RoomInvite], senderHandle: String, roomName: String) async throws {
        try await cloud.arrive()
        for invite in invites {
            try cloud.save(.invite(invite), named: invite.id, as: user,
                           sending: SocialRecord.invite(invite, senderHandle: senderHandle, roomName: roomName))
        }
    }

    func deleteLegacyInvites(roomID: String, to profileIDs: [String]) async throws {
        try await cloud.arrive()
        for id in profileIDs { try? cloud.delete(RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: id), as: user) }
    }
}

@MainActor
final class FakeSocialMemory: SocialMemory {
    var hasProfile = false
    var knownPeople: Set<String> = []
    var dismissedPeople: Set<String> = []
    var blockedPeople: [BlockedPerson] = []
    var joinedRooms: [String: String] = [:]
    var dismissedInvites: Set<String> = []
}

/// 一個使用者：自己的帳號、裝置上的朋友和房間。
@MainActor
struct FakePerson {
    let id: String
    let database: FakeSocialDatabase
    let memory: FakeSocialMemory
    let social: SocialStore
    let rooms: RoomStore

    init(_ id: String, on cloud: FakeSocialCloud, memory: FakeSocialMemory = FakeSocialMemory()) {
        self.id = id
        self.memory = memory
        database = FakeSocialDatabase(cloud: cloud, user: id)
        social = SocialStore(database: database, memory: memory)
        rooms = RoomStore(social: social, database: database, memory: memory)
    }

    /// 已經建好社交檔案的人。
    static func signedUp(_ id: String, on cloud: FakeSocialCloud) async throws -> FakePerson {
        let person = FakePerson(id, on: cloud)
        try await person.social.createProfile(handle: id, displayName: id, stats: .empty, characterID: "mochi")
        await person.social.load()
        return person
    }

    /// 同一個帳號重開 app：iCloud key-value 還在，其他都要重抓。
    func relaunched() -> FakePerson { FakePerson(id, on: database.cloud, memory: memory) }

    func reload() async {
        await social.load()
        await rooms.load()
    }
}

extension PublicStats {
    static let empty = PublicStats(todaySeconds: 0, todayEnds: .distantPast, weekSeconds: 0, weekEnds: .distantPast, level: 0)
}
