import CloudKit
import Foundation
import Observation

/// 讀書房間的 CloudKit 讀寫。記錄怎麼拆、為什麼這樣拆，見 `RoomModels.swift` 開頭。
///
/// 房間靠 `SocialStore` 的社交檔案運作：沒有檔案就不能開房或加入。
@MainActor
@Observable
final class RoomStore {
    struct Room: Identifiable, Hashable {
        var config: RoomConfig
        /// 有效成員，房主第一個，其他依加入時間。
        var members: [FriendProfile]
        var id: String { config.roomID }
        var name: String { config.name }
        var link: RoomLink { RoomLink(roomID: config.roomID, joinCode: config.joinCode) }

        func isOwner(_ profileID: String?) -> Bool { config.ownerID == profileID }

        var studyingCount: Int { members.filter { $0.status.pose != .away }.count }
    }

    struct Invite: Identifiable, Hashable {
        /// 邀請記錄的 recordName。
        var id: String
        var roomID: String
        var roomName: String
        var from: FriendProfile?
        var memberCount: Int
    }

    enum JoinError: Error {
        case tooManyRooms
        case full
        case notAllowed
        case notFound
        case failed

        var title: String {
            switch self {
            case .tooManyRooms: String(localized: "You can be in up to 10 rooms")
            case .full: String(localized: "Room Is Full")
            case .notAllowed: String(localized: "Can’t Join This Room")
            case .notFound: String(localized: "Room Not Found")
            case .failed: String(localized: "Couldn’t Save")
            }
        }
    }

    let social: SocialStore
    private(set) var rooms: [Room] = []
    private(set) var invites: [Invite] = []
    private(set) var isLoaded = false
    /// 從 QR code 或連結打開、等著顯示的房間。
    var linkedRoom: RoomLink?

    var pendingCount: Int { invites.count }

    @ObservationIgnored private let cloud = NSUbiquitousKeyValueStore.default
    private static let dismissedKey = "rooms.dismissedInvites"
    /// 這次開 app 已經清過舊邀請的房間。
    @ObservationIgnored private var cleanedInvites: Set<String> = []

    #if DEBUG
    @ObservationIgnored var isPreview = false
    @ObservationIgnored var previewTask: Task<Void, Never>?
    #endif

    init(social: SocialStore) {
        self.social = social
    }

    private var myID: String? { social.me?.id }

    // MARK: 我加入的房間

    /// 我加入的房間：房間 ID → 最後知道的設定紀錄名稱。存在 iCloud key-value，跨裝置同步。
    /// CloudKit 的查詢有延遲（剛寫的要過一陣子才查得到），用 ID 直接讀才即時，所以房間清單不能只靠查詢。
    private static let mineKey = "rooms.mine"

    private var mine: [String: String] {
        get { cloud.dictionary(forKey: Self.mineKey) as? [String: String] ?? [:] }
        set {
            cloud.set(newValue, forKey: Self.mineKey)
            cloud.synchronize()
        }
    }

    private func remember(_ config: RoomConfig) {
        guard mine[config.roomID] != config.recordName else { return }
        mine[config.roomID] = config.recordName
    }

    private func forget(_ roomID: String) {
        guard mine[roomID] != nil else { return }
        mine[roomID] = nil
    }

    /// 讀一個房間的結果。只有「確定」不在房間裡才是 gone；網路錯誤或查詢還沒跟上是 unavailable，畫面保持原樣。
    private enum Loaded {
        case room(Room)
        case gone
        case unavailable
    }

    // MARK: 載入

    /// 重抓我所有的房間和邀請。讀不到的房間保留上次的樣子，不會從清單消失。
    func load() async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard let myID else { return }
        // 查詢用來發現別台裝置加入的房間；查不到沒關係，記住的房間照樣讀。
        let found = (try? await social.query("RoomMember", NSPredicate(format: "profileID == %@", myID)))?
            .filter { social.creatorProfileID(of: $0) == myID }
            .compactMap { $0["roomID"] as? String } ?? []
        var updated = rooms
        for roomID in Set(mine.keys).union(found) {
            switch await loadRoom(roomID) {
            case .room(let room):
                updated.removeAll { $0.id == roomID }
                updated.append(room)
            case .gone:
                updated.removeAll { $0.id == roomID }
                forget(roomID)
            case .unavailable:
                break
            }
        }
        rooms = updated.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let found = try? await loadInvites() { invites = found }
        isLoaded = true
    }

    /// 重抓一個房間（房間畫面每 10 秒呼叫）。讀不到就保持原樣。
    func reload(_ roomID: String) async {
        #if DEBUG
        if isPreview { return }
        #endif
        switch await loadRoom(roomID) {
        case .room(let room):
            if let index = rooms.firstIndex(where: { $0.id == roomID }) {
                rooms[index] = room
            } else {
                rooms.append(room)
            }
        case .gone:
            rooms.removeAll { $0.id == roomID }
            forget(roomID)
        case .unavailable:
            break
        }
    }

    /// 用 ID 直接讀：我的成員紀錄、房間設定（順著轉讓往下）、名單上每個人。查詢只拿來補新加入的人。
    /// 我是房主時順便：接手新的設定版本、把新成員加進名單（只加不刪）。
    private func loadRoom(_ roomID: String) async -> Loaded {
        guard let myID else { return .unavailable }
        do {
            // 我自己的成員紀錄不見了：在別台離開、或被清掉了。
            guard try await social.fetch(CKRecord.ID(recordName: RoomConfig.memberRecordName(roomID: roomID, profileID: myID))) != nil else {
                return .gone
            }
            guard var config = try await resolveConfig(roomID) else { return .unavailable }
            remember(config)
            if config.deleted || config.banned.contains(myID) {
                await deleteMyEntry(roomID)
                return .gone
            }

            let known = Set(config.members + (rooms.first { $0.id == roomID }?.members.map(\.id) ?? []) + [myID])
            var entries = try await memberEntries(roomID, ids: known)
            // 查詢補上剛掃 QR code 加入、還不在名單上的人；查不到就算了。
            for entry in (try? await queriedEntries(roomID)) ?? [] where !entries.contains(where: { $0.profileID == entry.profileID }) {
                entries.append(entry)
            }
            let valid = RoomMembership.members(config: config, entries: entries)
            // 加入碼換掉、我又不在名單上，或房間已滿：我不算成員。
            guard valid.contains(where: { $0.profileID == myID }) else { return .gone }

            if config.ownerID == myID {
                var updated = config.addingMembers(valid.map(\.profileID))
                if config.creatorID != myID {
                    // 剛被轉讓：寫一筆自己的新版本，之後由我管理。
                    updated.version += 1
                    updated.creatorID = myID
                }
                if updated != config, (try? await saveConfig(updated)) != nil {
                    config = updated
                    remember(config)
                }
                // 15.0 以前的邀請擋著還沒加入的人。邀請只有房主會建（前任房主在 `transfer` 離開前自己清），
                // 不是自己建的，CloudKit 會拒絕（那筆失敗，不會丟錯）。
                // 每次開 app 每個房間試一次，整個請求失敗（沒網路）才會再試。
                let stale = Self.staleInviteIDs(config: config, valid: valid)
                if !stale.isEmpty, !cleanedInvites.contains(roomID),
                   (try? await social.database.modifyRecords(saving: [], deleting: stale)) != nil {
                    cleanedInvites.insert(roomID)
                }
            }

            let profiles = try await social.profiles(ids: Set(valid.map(\.profileID)))
            let byID = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return .room(Room(config: config, members: valid.compactMap { byID[$0.profileID] }))
        } catch {
            return .unavailable
        }
    }

    /// 目前的房間設定。記得紀錄名稱就用 ID 讀；不記得（別台加入的、剛掃 QR code）才用查詢找第一筆。
    /// 轉讓過的話，下一版的名稱是固定的，一路用 ID 讀下去。
    private func resolveConfig(_ roomID: String) async throws -> RoomConfig? {
        var config: RoomConfig?
        if let name = mine[roomID], let record = try await social.fetch(CKRecord.ID(recordName: name)) {
            config = self.config(from: record)
        }
        if config == nil {
            let records = try await social.query("RoomConfig", NSPredicate(format: "roomID == %@", roomID))
            config = RoomConfig.current(of: records.compactMap(self.config(from:)))
        }
        while let current = config, let next = current.successorRecordName,
              let record = try await social.fetch(CKRecord.ID(recordName: next)),
              let successor = self.config(from: record), successor.creatorID == current.ownerID {
            config = successor
        }
        return config
    }

    /// 用 ID 讀這些人在這個房間的成員紀錄。
    private func memberEntries(_ roomID: String, ids: Set<String>) async throws -> [RoomMemberEntry] {
        let names = ids.map { CKRecord.ID(recordName: RoomConfig.memberRecordName(roomID: roomID, profileID: $0)) }
        guard !names.isEmpty else { return [] }
        var entries: [RoomMemberEntry] = []
        for (_, result) in try await social.database.records(for: names) {
            switch result {
            case .success(let record):
                if let entry = entry(from: record, roomID: roomID) { entries.append(entry) }
            case .failure(let error as CKError) where error.code == .unknownItem:
                continue
            case .failure(let error):
                throw error
            }
        }
        return entries
    }

    private func queriedEntries(_ roomID: String) async throws -> [RoomMemberEntry] {
        try await social.query("RoomMember", NSPredicate(format: "roomID == %@", roomID)).compactMap { entry(from: $0, roomID: roomID) }
    }

    private func entry(from record: CKRecord, roomID: String) -> RoomMemberEntry? {
        guard let profileID = record["profileID"] as? String,
              social.creatorProfileID(of: record) == profileID else { return nil }
        return RoomMemberEntry(
            roomID: roomID,
            profileID: profileID,
            joinCode: record["joinCode"] as? String ?? "",
            joinedAt: record["joinedAt"] as? Date ?? record.creationDate ?? .distantFuture
        )
    }

    /// 只認目前房主送的邀請。
    private func loadInvites() async throws -> [Invite] {
        guard let myID else { return [] }
        let dismissed = Set(cloud.array(forKey: Self.dismissedKey) as? [String] ?? [])
        let joined = Set(rooms.map(\.id)).union(mine.keys)
        var found: [Invite] = []
        for record in try await social.query("RoomInvite", NSPredicate(format: "to == %@", myID)) {
            let id = record.recordID.recordName
            guard !dismissed.contains(id),
                  let roomID = record["roomID"] as? String, !joined.contains(roomID),
                  let from = record["from"] as? String, social.creatorProfileID(of: record) == from,
                  !social.blocked.contains(where: { $0.id == from }),
                  let config = try await resolveConfig(roomID), !config.deleted, config.ownerID == from,
                  !config.banned.contains(myID) else { continue }
            let entries = try await memberEntries(roomID, ids: Set(config.members))
            let count = RoomMembership.members(config: config, entries: entries).count
            let sender = try await social.profiles(ids: [from]).first
            found.append(Invite(id: id, roomID: roomID, roomName: config.name, from: sender, memberCount: count))
        }
        return found
    }

    /// 掃到 QR code 時顯示的房間摘要（還沒加入）。
    func preview(_ link: RoomLink) async -> (name: String, memberCount: Int)? {
        guard let config = try? await resolveConfig(link.roomID), !config.deleted else { return nil }
        var entries = (try? await memberEntries(link.roomID, ids: Set(config.members))) ?? []
        for entry in (try? await queriedEntries(link.roomID)) ?? [] where !entries.contains(where: { $0.profileID == entry.profileID }) {
            entries.append(entry)
        }
        return (config.name, RoomMembership.members(config: config, entries: entries).count)
    }

    // MARK: 開房、加入、離開

    func createRoom(name rawName: String, description rawDescription: String) async throws(JoinError) -> Room {
        guard let myID, let me = social.me else { throw .failed }
        guard rooms.count < RoomRules.maxRooms else { throw .tooManyRooms }
        let name = HandleRules.cleanName(rawName)
        let description = rawDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RoomRules.problem(name: name) == nil, RoomRules.problem(description: description) == nil else { throw .notAllowed }
        let config = RoomConfig(
            roomID: UUID().uuidString, version: 1, creatorID: myID, ownerID: myID, name: name, description: description,
            joinCode: RoomRules.newJoinCode(), members: [myID], banned: [], deleted: false
        )
        do {
            try await saveConfig(config)
            try await saveMyEntry(roomID: config.roomID, joinCode: config.joinCode)
        } catch {
            throw .failed
        }
        // 剛存的東西查詢還查不到，直接用手上的資料顯示。
        remember(config)
        let room = Room(config: config, members: [me])
        rooms.append(room)
        return room
    }

    func join(_ link: RoomLink) async throws(JoinError) {
        guard let myID, let me = social.me else { throw .failed }
        if rooms.contains(where: { $0.id == link.roomID }) { return }
        guard rooms.count < RoomRules.maxRooms else { throw .tooManyRooms }
        let config: RoomConfig
        do {
            let resolved = try await resolveConfig(link.roomID)
            if let problem = Self.accessProblem(config: resolved, myID: myID, joinCode: link.joinCode) { throw problem }
            guard let found = resolved else { throw JoinError.notFound }
            var entries = try await memberEntries(link.roomID, ids: Set(found.members))
            for entry in (try? await queriedEntries(link.roomID)) ?? [] where !entries.contains(where: { $0.profileID == entry.profileID }) {
                entries.append(entry)
            }
            guard RoomMembership.members(config: found, entries: entries).count < RoomRules.maxMembers else { throw JoinError.full }
            try await saveMyEntry(roomID: link.roomID, joinCode: link.joinCode)
            config = found
        } catch let error as JoinError {
            throw error
        } catch {
            throw .failed
        }
        remember(config)
        invites.removeAll { $0.roomID == link.roomID }
        // 先用手上的資料放進清單，再補上其他成員。
        if !rooms.contains(where: { $0.id == link.roomID }) {
            rooms.append(Room(config: config, members: [me]))
        }
        await reload(link.roomID)
    }

    /// 接受邀請：房主邀請時已經把我寫進名單，不需要加入碼。
    func accept(_ invite: Invite) async throws(JoinError) {
        try await join(RoomLink(roomID: invite.roomID, joinCode: ""))
    }

    func decline(_ invite: Invite) {
        var dismissed = Set(cloud.array(forKey: Self.dismissedKey) as? [String] ?? [])
        dismissed.insert(invite.id)
        cloud.set(Array(dismissed).sorted(), forKey: Self.dismissedKey)
        cloud.synchronize()
        invites.removeAll { $0.id == invite.id }
    }

    /// 一般成員離開。房主要先刪房間或轉讓。
    func leave(_ room: Room) async {
        await deleteMyEntry(room.id)
        forget(room.id)
        rooms.removeAll { $0.id == room.id }
    }

    // MARK: 房主

    func deleteRoom(_ room: Room) async -> Bool {
        var config = room.config
        config.deleted = true
        guard await ownerSave(config) else { return false }
        await leave(room)
        return true
    }

    /// 轉讓給另一個成員，然後自己離開。新房主下次打開房間時接手。
    func transfer(_ room: Room, to newOwner: String) async -> Bool {
        var config = room.config
        config.ownerID = newOwner
        config.members.removeAll { $0 == myID }
        // 我建的舊版邀請只有我刪得掉，離開之後就沒人能清了，所以轉讓前先清；連不上就整個不轉讓，讓房主重試。
        let joined = room.members.map { RoomMemberEntry(roomID: room.id, profileID: $0.id, joinCode: "", joinedAt: .now) }
        let stale = Self.staleInviteIDs(config: room.config, valid: joined)
        if !stale.isEmpty {
            guard (try? await social.database.modifyRecords(saving: [], deleting: stale)) != nil else { return false }
        }
        guard await ownerSave(config) else { return false }
        await leave(room)
        return true
    }

    func kick(_ memberID: String, from room: Room) async -> Bool {
        var config = room.config
        config.members.removeAll { $0 == memberID }
        if !config.banned.contains(memberID) { config.banned.append(memberID) }
        guard await ownerSave(config) else { return false }
        if let index = rooms.firstIndex(where: { $0.id == room.id }) { rooms[index].members.removeAll { $0.id == memberID } }
        return true
    }

    /// 換新的加入碼。現在的成員都已經在名單上，不受影響；舊的 QR code 失效。
    func resetQRCode(_ room: Room) async -> Bool {
        var config = room.config
        config = config.addingMembers(room.members.map(\.id))
        config.joinCode = RoomRules.newJoinCode()
        guard await ownerSave(config) else { return false }
        await reload(room.id)
        return true
    }

    func updateInfo(_ room: Room, name rawName: String, description rawDescription: String) async -> Bool {
        let name = HandleRules.cleanName(rawName)
        let description = rawDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RoomRules.problem(name: name) == nil, RoomRules.problem(description: description) == nil else { return false }
        var config = room.config
        config.name = name
        config.description = description
        guard await ownerSave(config) else { return false }
        await reload(room.id)
        return true
    }

    /// 邀請朋友：先寫進成員名單（解除封鎖），再送邀請。
    func invite(_ friendIDs: [String], to room: Room) async -> Bool {
        guard let myID, room.isOwner(myID), !friendIDs.isEmpty else { return false }
        var config = room.config
        for id in friendIDs where !config.members.contains(id) { config.members.append(id) }
        config.banned.removeAll { friendIDs.contains($0) }
        guard await ownerSave(config) else { return false }
        let plan = Self.invitePlan(roomID: room.id, from: myID, to: friendIDs)
        // 刪舊邀請自己一個請求：刪不掉（不存在、或其實是對方自己的成員紀錄）都不影響存新邀請。
        _ = try? await social.database.modifyRecords(saving: [], deleting: plan.delete)
        var allSaved = true
        do {
            let result = try await social.database.modifyRecords(saving: plan.save, deleting: [], savePolicy: .changedKeys)
            // 一次存好幾筆時，個別失敗不會丟出錯誤，要一筆一筆看。
            allSaved = plan.save.allSatisfy { (try? result.saveResults[$0.recordID]?.get()) != nil }
        } catch {
            allSaved = false
        }
        // 成員名單已經存了，部分邀請失敗也要更新畫面。
        await reload(room.id)
        return allSaved
    }

    // MARK: CloudKit

    private func ownerSave(_ config: RoomConfig) async -> Bool {
        guard config.ownerID == myID || config.creatorID == myID else { return false }
        do {
            try await saveConfig(config)
            if let index = rooms.firstIndex(where: { $0.id == config.roomID }) { rooms[index].config = config }
            return true
        } catch {
            return false
        }
    }

    /// 只寫自己建的那一版（recordName 含建立者），別人改不了。
    private func saveConfig(_ config: RoomConfig) async throws {
        try await social.save(Self.configRecord(config))
    }

    /// 邀請要存的紀錄，和要順手刪掉的舊版邀請。
    /// 舊版的邀請佔著對方成員紀錄的名稱，對方會加不進來。那個名稱如果其實是對方自己的成員紀錄，
    /// 房主沒有權限刪，CloudKit 會拒絕，不會誤刪。
    static func invitePlan(roomID: String, from: String, to friendIDs: [String]) -> (save: [CKRecord], delete: [CKRecord.ID]) {
        (friendIDs.map { inviteRecord(roomID: roomID, from: from, to: $0) },
         friendIDs.map { CKRecord.ID(recordName: RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: $0)) })
    }

    /// 房主載入房間時要清的舊版邀請：在名單上、但還沒有自己成員紀錄的人。
    /// 這些名稱上如果有東西，只可能是 15.0 以前房主建的邀請，正好擋著對方加入。
    /// 前提：CloudKit Dashboard 裡 RoomMember 維持「只有建立者能寫」。開放給其他人寫的話，這裡會刪掉別人真的成員紀錄。
    static func staleInviteIDs(config: RoomConfig, valid: [RoomMemberEntry]) -> [CKRecord.ID] {
        let joined = Set(valid.map(\.profileID))
        return config.members
            .filter { $0 != config.ownerID && !joined.contains($0) && !config.banned.contains($0) }
            .map { CKRecord.ID(recordName: RoomConfig.legacyInviteRecordName(roomID: config.roomID, profileID: $0)) }
    }

    /// 能不能加入。被房主邀請（已經在名單上）不需要加入碼；人數上限另外檢查。
    static func accessProblem(config: RoomConfig?, myID: String, joinCode: String) -> JoinError? {
        guard let config, !config.deleted else { return .notFound }
        guard !config.banned.contains(myID),
              config.joinCode == joinCode || config.members.contains(myID) else { return .notAllowed }
        return nil
    }

    /// 我自己的成員紀錄。名稱固定是 `房間_我`，只有我能寫。
    static func memberRecord(roomID: String, profileID: String, joinCode: String, joinedAt: Date = .now) -> CKRecord {
        let record = CKRecord(recordType: "RoomMember", recordID: CKRecord.ID(recordName: RoomConfig.memberRecordName(roomID: roomID, profileID: profileID)))
        record["roomID"] = roomID
        record["profileID"] = profileID
        record["joinCode"] = joinCode
        record["joinedAt"] = joinedAt
        return record
    }

    /// 房主送給 `to` 的邀請。`loadInvites` 用 `to` 查、用 `roomID`、`from` 驗證。
    static func inviteRecord(roomID: String, from: String, to: String) -> CKRecord {
        let record = CKRecord(recordType: "RoomInvite",
                              recordID: CKRecord.ID(recordName: RoomConfig.inviteRecordName(roomID: roomID, from: from, to: to)))
        record["roomID"] = roomID
        record["from"] = from
        record["to"] = to
        return record
    }

    /// 欄位名稱要跟 `config(from:creatorID:)` 讀的一致（測試會來回檢查）。
    static func configRecord(_ config: RoomConfig) -> CKRecord {
        let record = CKRecord(recordType: "RoomConfig", recordID: CKRecord.ID(recordName: config.recordName))
        record["roomID"] = config.roomID
        record["version"] = config.version
        record["ownerID"] = config.ownerID
        record["name"] = config.name
        record["about"] = config.description
        record["joinCode"] = config.joinCode
        record["members"] = config.members
        record["banned"] = config.banned
        record["deleted"] = config.deleted ? 1 : 0
        return record
    }

    private func config(from record: CKRecord) -> RoomConfig? {
        social.creatorProfileID(of: record).flatMap { Self.config(from: record, creatorID: $0) }
    }

    /// `creatorID` 由 iCloud 帳號驗證過（`SocialStore.creatorProfileID(of:)`），不信 record 裡寫的。
    static func config(from record: CKRecord, creatorID: String) -> RoomConfig? {
        guard let roomID = record["roomID"] as? String,
              let version = (record["version"] as? NSNumber)?.intValue,
              let ownerID = record["ownerID"] as? String else { return nil }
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
            deleted: (record["deleted"] as? NSNumber)?.boolValue ?? false
        )
    }

    private func saveMyEntry(roomID: String, joinCode: String) async throws {
        guard let myID else { return }
        try await social.save(Self.memberRecord(roomID: roomID, profileID: myID, joinCode: joinCode))
    }

    private func deleteMyEntry(_ roomID: String) async {
        guard let myID else { return }
        _ = try? await social.database.modifyRecords(saving: [], deleting: [CKRecord.ID(recordName: RoomConfig.memberRecordName(roomID: roomID, profileID: myID))])
    }
}

#if DEBUG
// MARK: - 開發用的假房間

extension RoomStore {
    /// Preview 選單用：放一個 8 人的假房間，每 5 秒有兩個人換狀態（走進或走出讀書區）。
    /// 不碰 CloudKit，重開 app 就消失。
    func startPreview() {
        isPreview = true
        rooms = [Self.previewRoom(step: 0)]
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            var step = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                step += 1
                self?.rooms = [Self.previewRoom(step: step)]
            }
        }
    }

    private static func previewRoom(step: Int) -> Room {
        let people: [(String, String, String, TimeInterval)] = [
            ("ino", "Ino", "raymii", 5.2), ("amy_lin", "Amy", "pingu", 3.8), ("kevin", "Kevin", "chikko", 2.5),
            ("study_bot", "Study Bot", "poopy", 6.1), ("mei", "小美", "fluff", 1.2), ("jason_wu", "Jason", "nova", 4.4),
            ("yuki", "Yuki", "mushii", 0.7), ("longname_reader", "Reader", "egg.black", 2.9),
        ]
        var poses: [FocusStatus.Pose] = [.studying, .studying, .paused, .away, .studying, .away, .studying, .away]
        for t in 0..<step {
            for i in [t % 8, (t + 3) % 8] {
                poses[i] = poses[i] == .away ? .studying : (poses[i] == .studying ? .paused : .away)
            }
        }
        let start = Date.now.addingTimeInterval(-1800)
        let members = people.enumerated().map { index, person in
            let hours = person.3
            let status: FocusStatus = switch poses[index] {
            case .studying: FocusStatus(focusStart: start)
            case .paused: FocusStatus(focusStart: start, pausedAt: .now)
            case .away: FocusStatus()
            }
            return FriendProfile(
                id: "preview\(index)", handle: person.0, displayName: person.1, characterID: person.2,
                stats: PublicStats(todaySeconds: hours * 3600, todayEnds: .distantFuture, weekSeconds: hours * 5 * 3600,
                                   weekEnds: .distantFuture, level: Int(hours * 3), monthSeconds: hours * 18 * 3600, monthEnds: .distantFuture),
                status: status
            )
        }
        let config = RoomConfig(roomID: "PREVIEW", version: 1, creatorID: "preview0", ownerID: "preview0", name: "Finals Week",
                                description: "Library crew 📚", joinCode: "preview1", members: members.map(\.id), banned: [], deleted: false)
        return Room(config: config, members: members)
    }
}
#endif

