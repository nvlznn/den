import CloudKit
import Foundation
@testable import Den

/// 大家共用的假公開資料庫，照 CloudKit 的規則做：
/// 1. 紀錄名稱不分類型，一個名稱只能有一筆。
/// 2. 只有建立者能改或刪。
/// 3. 查詢有延遲：`queriesLag` 打開時，查詢看到的停在打開那一刻；用名稱讀才即時。
/// 4. 一次刪好幾筆時，名稱不能重複。
/// 5. 伺服器記下每筆的建立、最後修改時間。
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
        let created: Date
        var modified: Date
    }

    enum Failure: Error {
        case offline
        case permission
        case duplicate
        case signedOut
    }

    private(set) var records: [String: Stored] = [:]
    /// 查詢延遲時，查詢看到的那份。
    private var indexed: [String: Stored] = [:]
    /// 存成功、會觸發推播的紀錄：app 真的寫給 iCloud 的那份，和它是新建還是修改。
    private(set) var pushes: [(record: CKRecord, isNew: Bool)] = []
    /// 收到幾個請求、寫進去幾次。
    private(set) var requests = 0
    private(set) var writes = 0
    var isOffline = false
    var queriesLag = false {
        didSet { indexed = records }
    }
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
        // 每次寫入時間都往後一格，先後才分得出來。
        let now = Date(timeIntervalSinceReferenceDate: Double(writes))
        records[name] = Stored(value: value, creator: user, created: records[name]?.created ?? now, modified: now)
        writes += 1
        if let record { pushes.append((record, isNew)) }
    }

    func delete(_ name: String, as user: String) throws {
        guard let existing = records[name] else { return }
        guard existing.creator == user else { throw Failure.permission }
        records[name] = nil
    }

    func delete(_ names: [String], as user: String) throws {
        guard Set(names).count == names.count else { throw Failure.duplicate }
        for name in names { try delete(name, as: user) }
    }

    func query() -> [(name: String, stored: Stored)] {
        (queriesLag ? indexed : records).map { ($0.key, $0.value) }
    }

    func creator(of name: String) -> String? { records[name]?.creator }
}

/// 一個 iCloud 帳號看到的公開資料庫。檔案 ID 就是帳號名稱。
/// 跟 `CloudKitSocialDatabase` 一樣：自己的紀錄用自己的密語取名，別人的只能查詢。
@MainActor
final class FakeSocialDatabase {
    typealias Found = (name: String, stored: FakeSocialCloud.Stored)

    let cloud: FakeSocialCloud
    let user: String
    let names: PrivateNames
    var isSignedIn = true
    private var isProfileMoved = false

    init(cloud: FakeSocialCloud, user: String) {
        self.cloud = cloud
        self.user = user
        names = PrivateNames(secret: "secret of \(user)")
    }

    /// 跟 CloudKit 一樣：沒登入 iCloud 不知道哪些是自己的，讀不了。
    private func me() throws -> String {
        guard isSignedIn else { throw FakeSocialCloud.Failure.signedOut }
        return user
    }

    private func query(_ isMatch: (FakeSocialCloud.Value) -> Bool) -> [Found] {
        cloud.query().filter { isMatch($0.stored.value) }
    }

    /// 查詢只找名稱，內容用名稱直接讀。
    private func current(_ queried: [Found], plus myNames: [String] = []) -> [FakeSocialCloud.Stored] {
        Set(queried.map(\.name) + myNames).compactMap { cloud.records[$0] }
    }

    private func delete(_ myNames: [String], andMineAmong queried: [Found]) throws {
        try cloud.delete(Array(Set(myNames + queried.filter { $0.stored.creator == user }.map(\.name))), as: user)
    }
}

extension FakeSocialDatabase: SocialDatabase {
    func currentProfileID() async throws -> String? {
        try await cloud.arrive()
        return isSignedIn ? user : nil
    }

    private func profile(_ stored: FakeSocialCloud.Stored) -> FriendProfile? {
        guard case .profile(let profile) = stored.value, profile.id == stored.creator else { return nil }
        return profile
    }

    func profiles(ids: Set<String>) async throws -> [FriendProfile] {
        try await cloud.arrive()
        guard !ids.isEmpty else { return [] }
        let mine = ids.contains(try me()) ? [try myProfileName()] : []
        // 查詢的是 `profileID` 欄位，16.0 的檔案沒有（名稱就是 ID），查不到。
        let queried = cloud.query().filter {
            if case .profile(let profile) = $0.stored.value { ids.contains(profile.id) && $0.name != profile.id } else { false }
        }
        return current(queried, plus: mine).compactMap(profile)
    }

    /// 16.0 的檔案用 ID 當名稱：第一次用到時搬到密語名稱。
    private func myProfileName() throws -> String {
        if !isProfileMoved, let old = cloud.records[user], old.creator == user, profile(old) != nil {
            if cloud.records[names.profile] == nil { try cloud.save(old.value, named: names.profile, as: user) }
            try cloud.delete(user, as: user)
        }
        isProfileMoved = true
        return names.profile
    }

    func saveProfile(id: String, changes: ProfileChanges) async throws {
        try await cloud.arrive()
        let name = try myProfileName()
        var profile = FriendProfile(id: id, handle: "", displayName: "", characterID: "egg", stats: .empty)
        if case .profile(let existing)? = cloud.records[name]?.value { profile = existing }
        try cloud.save(.profile(changes.applied(to: profile)), named: name, as: user)
    }

    func deleteProfile(_ profile: FriendProfile, edgesTo people: Set<String>) async throws {
        try await cloud.arrive()
        let oldProfile = cloud.records[profile.id].map { [(name: profile.id, stored: $0)] } ?? []
        try delete([names.profile, "h_" + profile.handle] + people.map(names.edge(to:)),
                   andMineAmong: query { if case .edge(let edge) = $0 { edge.from == profile.id } else { false } } + oldProfile)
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

    func edges(to id: String) async throws -> [FriendEdge] {
        try await cloud.arrive()
        _ = try me()
        return current(query { if case .edge(let edge) = $0 { edge.to == id } else { false } }).compactMap(edge)
    }

    func myEdges(including people: Set<String>) async throws -> [FriendEdge] {
        try await cloud.arrive()
        let me = try me()
        let queried = query { if case .edge(let edge) = $0 { edge.from == me } else { false } }
        return current(queried, plus: people.map(names.edge(to:))).compactMap(edge)
    }

    func saveEdge(_ edge: FriendEdge, notice: FriendNotice) async throws {
        try await cloud.arrive()
        let name = names.edge(to: edge.to)
        try cloud.save(.edge(edge), named: name, as: user, sending: SocialRecord.edge(edge, named: name, notice: notice))
    }

    func deleteEdge(to id: String) async throws {
        try await cloud.arrive()
        try delete([names.edge(to: id)],
                   andMineAmong: query { if case .edge(let edge) = $0 { edge.from == user && edge.to == id } else { false } })
    }

    func report(_ target: String, by reporter: String, reason: ReportReason) async throws {
        try await cloud.arrive()
        try cloud.save(.report, named: "report_\(target)", as: user)
    }
}

extension FakeSocialDatabase: RoomDatabase {
    private func config(_ found: Found) -> RoomConfig? {
        let stored = found.stored
        guard case .config(var config) = stored.value else { return nil }
        if config.version == 1,
           ![SocialRecord.firstConfigName(roomID: config.roomID), SocialRecord.oldFirstConfigName(roomID: config.roomID, creatorID: stored.creator)]
            .contains(found.name) { return nil }
        config.creatorID = stored.creator
        config.createdAt = stored.created
        config.updatedAt = stored.modified
        return config
    }

    private func entry(_ stored: FakeSocialCloud.Stored) -> RoomMemberEntry? {
        guard case .entry(let entry) = stored.value, entry.profileID == stored.creator else { return nil }
        return entry
    }

    func roomIDs(joinedBy profileID: String) async throws -> [String] {
        try await cloud.arrive()
        _ = try me()
        return cloud.query().compactMap { entry($0.stored) }.filter { $0.profileID == profileID }.map(\.roomID)
    }

    func configs(roomID: String) async throws -> [RoomConfig] {
        try await cloud.arrive()
        _ = try me()
        let queried = query { if case .config(let config) = $0 { config.roomID == roomID } else { false } }
        let versions = Set(queried.compactMap { found in config(found).map(\.version) })
        let mine = versions.union([(versions.max() ?? 0) + 1]).filter { $0 > 1 }.map { names.config(roomID: roomID, version: $0) }
        return Set(queried.map(\.name) + mine + [SocialRecord.firstConfigName(roomID: roomID)])
            .compactMap { name in cloud.records[name].flatMap { config((name, $0)) } }
    }

    func saveConfig(_ config: RoomConfig) async throws {
        try await cloud.arrive()
        var written = config
        written.creatorID = user
        let name = if config.version > 1 {
            names.config(roomID: config.roomID, version: config.version)
        } else {
            try firstConfigName(roomID: config.roomID)
        }
        try cloud.save(.config(config), named: name, as: user, sending: SocialRecord.config(written, named: name))
    }

    /// 16.0 開的房間繼續寫我原本那筆。
    private func firstConfigName(roomID: String) throws -> String {
        let old = SocialRecord.oldFirstConfigName(roomID: roomID, creatorID: try me())
        return cloud.records[old]?.creator == user ? old : SocialRecord.firstConfigName(roomID: roomID)
    }

    func entries(roomID: String) async throws -> [RoomMemberEntry] {
        try await cloud.arrive()
        _ = try me()
        let queried = query { if case .entry(let entry) = $0 { entry.roomID == roomID } else { false } }
        return current(queried, plus: [names.entry(roomID: roomID)]).compactMap(entry)
    }

    func saveEntry(_ entry: RoomMemberEntry, notice: RoomNotice) async throws {
        try await cloud.arrive()
        let name = names.entry(roomID: entry.roomID)
        try cloud.save(.entry(entry), named: name, as: user, sending: SocialRecord.entry(entry, named: name, notice: notice))
    }

    func deleteMyEntry(roomID: String) async throws {
        try await cloud.arrive()
        try delete([names.entry(roomID: roomID)], andMineAmong: query {
            if case .entry(let entry) = $0 { entry.roomID == roomID && entry.profileID == user } else { false }
        })
    }

    func invites(to profileID: String) async throws -> [RoomInvite] {
        try await cloud.arrive()
        _ = try me()
        return current(query { if case .invite(let invite) = $0 { invite.to == profileID } else { false } }).compactMap {
            guard case .invite(let invite) = $0.value, invite.from == $0.creator else { return nil }
            return invite
        }
    }

    func saveInvites(_ invites: [RoomInvite], senderHandle: String, roomName: String) async throws {
        try await cloud.arrive()
        for invite in invites {
            let name = names.invite(roomID: invite.roomID, to: invite.to)
            try cloud.save(.invite(invite), named: name, as: user,
                           sending: SocialRecord.invite(invite, named: name, senderHandle: senderHandle, roomName: roomName))
        }
    }
}

@MainActor
final class FakeSocialMemory: SocialMemory {
    var hasProfile = false
    var knownPeople: Set<String> = []
    var dismissedPeople: Set<String> = []
    var blockedPeople: [BlockedPerson] = []
    var joinedRooms: Set<String> = []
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
