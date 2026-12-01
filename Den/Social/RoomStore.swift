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

    #if DEBUG
    @ObservationIgnored var isPreview = false
    @ObservationIgnored var previewTask: Task<Void, Never>?
    #endif

    init(social: SocialStore) {
        self.social = social
    }

    private var myID: String? { social.me?.id }

    // MARK: 載入

    /// 重抓我所有的房間和邀請。
    func load() async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard let myID else { return }
        do {
            let mine = try await social.query("RoomMember", NSPredicate(format: "profileID == %@", myID))
                .filter { social.creatorProfileID(of: $0) == myID }
                .compactMap { $0["roomID"] as? String }
            var loaded: [Room] = []
            for roomID in Set(mine) {
                if let room = try await loadRoom(roomID) { loaded.append(room) }
            }
            rooms = loaded.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            invites = try await loadInvites()
            isLoaded = true
        } catch {
            isLoaded = true // 保留上次的列表。
        }
    }

    /// 重抓一個房間（房間畫面每 10 秒呼叫）。
    func reload(_ roomID: String) async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard let room = try? await loadRoom(roomID) else {
            if isLoaded { rooms.removeAll { $0.id == roomID } }
            return
        }
        if let index = rooms.firstIndex(where: { $0.id == roomID }) {
            rooms[index] = room
        } else {
            rooms.append(room)
        }
    }

    /// 抓設定、成員和成員的檔案。房間被刪、或我已經不是成員，就清掉我的成員記錄並回傳 nil。
    /// 我是房主時順便做房主的工作：接手新的設定版本、把目前成員寫進名單。
    private func loadRoom(_ roomID: String) async throws -> Room? {
        guard let myID else { return nil }
        guard var config = try await currentConfig(roomID) else { return nil }
        let entries = try await memberEntries(roomID)
        let valid = RoomMembership.members(config: config, entries: entries)

        guard !config.deleted, valid.contains(where: { $0.profileID == myID }) else {
            if entries.contains(where: { $0.profileID == myID }) { await deleteMyEntry(roomID) }
            return nil
        }

        if config.ownerID == myID {
            let validIDs = valid.map(\.profileID)
            var updated = config
            if config.creatorID != myID {
                // 剛被轉讓：寫一筆自己的新版本，之後由我管理。
                updated.version += 1
                updated.creatorID = myID
            }
            updated.members = validIDs
            if updated != config {
                try? await saveConfig(updated)
                config = updated
            }
        }

        let profiles = try await social.profiles(ids: Set(valid.map(\.profileID)))
        let byID = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Room(config: config, members: valid.compactMap { byID[$0.profileID] })
    }

    private func currentConfig(_ roomID: String) async throws -> RoomConfig? {
        let records = try await social.query("RoomConfig", NSPredicate(format: "roomID == %@", roomID))
        return RoomConfig.current(of: records.compactMap(config(from:)))
    }

    private func memberEntries(_ roomID: String) async throws -> [RoomMemberEntry] {
        try await social.query("RoomMember", NSPredicate(format: "roomID == %@", roomID)).compactMap { record in
            guard let profileID = record["profileID"] as? String,
                  social.creatorProfileID(of: record) == profileID else { return nil }
            return RoomMemberEntry(
                roomID: roomID,
                profileID: profileID,
                joinCode: record["joinCode"] as? String ?? "",
                joinedAt: record["joinedAt"] as? Date ?? record.creationDate ?? .distantFuture
            )
        }
    }

    /// 只認目前房主送的邀請。
    private func loadInvites() async throws -> [Invite] {
        guard let myID else { return [] }
        let dismissed = Set(cloud.array(forKey: Self.dismissedKey) as? [String] ?? [])
        let joined = Set(rooms.map(\.id))
        var found: [Invite] = []
        for record in try await social.query("RoomInvite", NSPredicate(format: "to == %@", myID)) {
            let id = record.recordID.recordName
            guard !dismissed.contains(id),
                  let roomID = record["roomID"] as? String, !joined.contains(roomID),
                  let from = record["from"] as? String, social.creatorProfileID(of: record) == from,
                  !social.blocked.contains(where: { $0.id == from }),
                  let config = try await currentConfig(roomID), !config.deleted, config.ownerID == from,
                  !config.banned.contains(myID) else { continue }
            let entries = try await memberEntries(roomID)
            let count = RoomMembership.members(config: config, entries: entries).count
            let sender = try await social.profiles(ids: [from]).first
            found.append(Invite(id: id, roomID: roomID, roomName: config.name, from: sender, memberCount: count))
        }
        return found
    }

    /// 掃到 QR code 時顯示的房間摘要（還沒加入）。
    func preview(_ link: RoomLink) async -> (name: String, memberCount: Int)? {
        guard let config = try? await currentConfig(link.roomID), !config.deleted else { return nil }
        let entries = (try? await memberEntries(link.roomID)) ?? []
        return (config.name, RoomMembership.members(config: config, entries: entries).count)
    }

    // MARK: 開房、加入、離開

    func createRoom(name rawName: String, description rawDescription: String) async throws(JoinError) -> Room {
        guard let myID else { throw .failed }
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
        await reload(config.roomID)
        guard let room = rooms.first(where: { $0.id == config.roomID }) else { throw .failed }
        return room
    }

    func join(_ link: RoomLink) async throws(JoinError) {
        guard let myID else { throw .failed }
        if rooms.contains(where: { $0.id == link.roomID }) { return }
        guard rooms.count < RoomRules.maxRooms else { throw .tooManyRooms }
        do {
            guard let config = try await currentConfig(link.roomID), !config.deleted else { throw JoinError.notFound }
            guard !config.banned.contains(myID),
                  config.joinCode == link.joinCode || config.members.contains(myID) else { throw JoinError.notAllowed }
            let entries = try await memberEntries(link.roomID)
            guard RoomMembership.members(config: config, entries: entries).count < RoomRules.maxMembers else { throw JoinError.full }
            try await saveMyEntry(roomID: link.roomID, joinCode: link.joinCode)
        } catch let error as JoinError {
            throw error
        } catch {
            throw .failed
        }
        await reload(link.roomID)
        invites.removeAll { $0.roomID == link.roomID }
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
        guard await ownerSave(config) else { return false }
        await leave(room)
        return true
    }

    func kick(_ memberID: String, from room: Room) async -> Bool {
        var config = room.config
        config.members.removeAll { $0 == memberID }
        if !config.banned.contains(memberID) { config.banned.append(memberID) }
        guard await ownerSave(config) else { return false }
        await reload(room.id)
        return true
    }

    /// 換新的加入碼。現在的成員都已經在名單上，不受影響；舊的 QR code 失效。
    func resetQRCode(_ room: Room) async -> Bool {
        var config = room.config
        config.members = room.members.map(\.id)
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
        do {
            let records = friendIDs.map { id in
                let record = CKRecord(recordType: "RoomInvite", recordID: CKRecord.ID(recordName: "\(room.id)_\(id)"))
                record["roomID"] = room.id
                record["from"] = myID
                record["to"] = id
                return record
            }
            _ = try await social.database.modifyRecords(saving: records, deleting: [], savePolicy: .changedKeys)
        } catch {
            return false
        }
        await reload(room.id)
        return true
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
        let name = RoomConfig.recordName(roomID: config.roomID, version: config.version, creatorID: config.creatorID)
        let record = CKRecord(recordType: "RoomConfig", recordID: CKRecord.ID(recordName: name))
        record["roomID"] = config.roomID
        record["version"] = config.version
        record["ownerID"] = config.ownerID
        record["name"] = config.name
        record["about"] = config.description
        record["joinCode"] = config.joinCode
        record["members"] = config.members
        record["banned"] = config.banned
        record["deleted"] = config.deleted ? 1 : 0
        try await social.save(record)
    }

    private func config(from record: CKRecord) -> RoomConfig? {
        guard let roomID = record["roomID"] as? String,
              let version = (record["version"] as? NSNumber)?.intValue,
              let ownerID = record["ownerID"] as? String,
              let creatorID = social.creatorProfileID(of: record) else { return nil }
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
        let record = CKRecord(recordType: "RoomMember", recordID: CKRecord.ID(recordName: "\(roomID)_\(myID)"))
        record["roomID"] = roomID
        record["profileID"] = myID
        record["joinCode"] = joinCode
        record["joinedAt"] = Date.now
        try await social.save(record)
    }

    private func deleteMyEntry(_ roomID: String) async {
        guard let myID else { return }
        _ = try? await social.database.modifyRecords(saving: [], deleting: [CKRecord.ID(recordName: "\(roomID)_\(myID)")])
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
            ("ino", "Ino", "fangfang", 5.2), ("amy_lin", "Amy", "doudou", 3.8), ("kevin", "Kevin", "mochi", 2.5),
            ("study_bot", "Study Bot", "drop", 6.1), ("mei", "小美", "cloud", 1.2), ("jason_wu", "Jason", "orb", 4.4),
            ("yuki", "Yuki", "egg.white", 0.7), ("longname_reader", "Reader", "egg.black", 2.9),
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

