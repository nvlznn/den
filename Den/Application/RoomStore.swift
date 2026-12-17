import Foundation
import Observation

/// 讀書房間的流程與目前狀態。記錄怎麼拆、為什麼這樣拆，見 `RoomModels.swift` 開頭。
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

    private(set) var rooms: [Room] = []
    private(set) var invites: [Invite] = []
    private(set) var firstLoad = FirstLoad.loading
    /// 從 QR code 或連結打開、等著顯示的房間。
    var linkedRoom: RoomLink?

    var pendingCount: Int { invites.count }

    @ObservationIgnored private let social: SocialStore
    @ObservationIgnored private let database: any RoomDatabase
    @ObservationIgnored private let memory: any SocialMemory
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// 離開過幾次房間。讀到一半時離開的話，讀回來的是舊的，要丟掉。
    @ObservationIgnored private var departures = 0
    /// 這次開 app 已經清過舊邀請的房間。
    @ObservationIgnored private var cleanedInvites: Set<String> = []
    #if DEBUG
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    #endif

    init(social: SocialStore, database: any RoomDatabase, memory: any SocialMemory) {
        self.social = social
        self.database = database
        self.memory = memory
    }

    private var myID: String? { social.me?.id }
    private var reader: RoomReader { RoomReader(database: database, memory: memory) }

    private func remember(_ config: RoomConfig) {
        memory.joinedRooms[config.roomID] = config.recordName
    }

    private func drop(_ roomID: String) {
        memory.joinedRooms[roomID] = nil
        rooms.removeAll { $0.id == roomID }
    }

    private func show(_ room: Room) {
        rooms = (rooms.filter { $0.id != room.id } + [room])
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: 載入

    /// 重抓我所有的房間和邀請，抓到一個就顯示一個。讀不到的房間保留上次的樣子，不會從清單消失。
    /// 已經在載入就等那一次。放在自己的 Task 裡，切走分頁才不會把載入取消掉。
    func load() async {
        #if DEBUG
        if previewTask != nil { return }
        #endif
        guard let myID else { return }
        if let loading { return await loading.value }
        let task = Task {
            await loadAll(myID: myID)
            loading = nil
        }
        loading = task
        await task.value
    }

    private func loadAll(myID: String) async {
        firstLoad.begin()
        // 查詢用來發現別台裝置加入的房間。查詢失敗時，記住的房間照樣讀；一個都沒有的話不能說「沒有房間」。
        let found = try? await database.roomIDs(joinedBy: myID)
        var isComplete = found != nil
        for roomID in Set(memory.joinedRooms.keys).union(found ?? []) {
            if await !update(roomID) { isComplete = false }
        }
        do { invites = try await loadInvites() } catch { isComplete = false }
        firstLoad.finish(succeeded: isComplete || !rooms.isEmpty)
    }

    /// 重抓一個房間（房間畫面每 10 秒呼叫）。讀不到就保持原樣。
    func reload(_ roomID: String) async {
        #if DEBUG
        if previewTask != nil { return }
        #endif
        _ = await update(roomID)
    }

    /// 連不上回傳 false。
    private func update(_ roomID: String) async -> Bool {
        let before = departures
        let result: Loaded
        do { result = try await read(roomID) } catch { return false }
        guard departures == before else { return true }
        switch result {
        case .room(let room):
            remember(room.config)
            show(room)
        case .gone:
            drop(roomID)
        case .unknown:
            break
        }
        return true
    }

    private enum Loaded {
        case room(Room)
        /// 確定不在房間裡了。
        case gone
        /// 查詢還沒跟上，找不到設定：保持原樣。
        case unknown
    }

    /// 用 ID 直接讀：我的成員紀錄、房間設定（順著轉讓往下）、名單上每個人。
    private func read(_ roomID: String) async throws -> Loaded {
        guard let myID else { return .unknown }
        // 我自己的成員紀錄不見了：在別台離開、或被清掉了。
        guard try await !database.entries(roomID: roomID, profileIDs: [myID]).isEmpty else { return .gone }
        guard var config = try await reader.config(of: roomID) else { return .unknown }
        if config.deleted || config.banned.contains(myID) {
            // 沒刪掉也沒關係，下次查詢又會找到它、再刪一次。
            try? await database.deleteEntry(roomID: roomID, profileID: myID)
            return .gone
        }
        let shown = rooms.first { $0.id == roomID }?.members.map(\.id) ?? []
        let valid = try await reader.members(of: config, others: Set(shown + [myID])).map(\.profileID)
        // 加入碼換掉、我又不在名單上，或房間已滿：我不算成員。
        guard valid.contains(myID) else { return .gone }
        if config.isOwned(by: myID) { config = await maintain(config, members: valid, myID: myID) }

        let profiles = try await social.profiles(ids: Set(valid))
        let byID = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return .room(Room(config: config, members: valid.compactMap { byID[$0] }))
    }

    /// 我是房主時順便做：接手剛轉讓來的房間、把新成員加進名單（只加不刪）、清掉舊邀請。
    /// 沒存成功就照原本的設定顯示，下次載入再試。
    private func maintain(_ config: RoomConfig, members: [String], myID: String) async -> RoomConfig {
        var current = config
        var updated = config.addingMembers(members)
        if config.creatorID != myID {
            // 剛被轉讓：寫一筆自己的新版本，之後由我管理。
            updated.version += 1
            updated.creatorID = myID
        }
        if updated != config, (try? await database.saveConfig(updated)) != nil { current = updated }

        // 邀請只有房主會建（前任房主在 `transfer` 離開前自己清）。每次開 app 每個房間清一次，連不上才會再試。
        // 前提：CloudKit Dashboard 裡 RoomMember 維持「只有建立者能寫」，不然會刪掉別人真的成員紀錄。
        let pending = current.pendingMembers(joined: members)
        if !pending.isEmpty, !cleanedInvites.contains(current.roomID),
           (try? await database.deleteLegacyInvites(roomID: current.roomID, to: pending)) != nil {
            cleanedInvites.insert(current.roomID)
        }
        return current
    }

    /// 只認目前房主送的邀請。
    private func loadInvites() async throws -> [Invite] {
        guard let myID else { return [] }
        var found: [Invite] = []
        for invite in try await database.invites(to: myID) {
            guard isOpen(inviteID: invite.id, roomID: invite.roomID), !social.blocked.contains(where: { $0.id == invite.from }),
                  let config = try await reader.config(of: invite.roomID), !config.deleted, config.isOwned(by: invite.from),
                  !config.banned.contains(myID) else { continue }
            let count = try await reader.members(of: config).count
            let sender = try await social.profiles(ids: [invite.from]).first
            found.append(Invite(id: invite.id, roomID: invite.roomID, roomName: config.name, from: sender, memberCount: count))
        }
        // 等待的時候可能已經接受或拒絕了。
        return found.filter { isOpen(inviteID: $0.id, roomID: $0.roomID) }
    }

    /// 還沒接受、也沒拒絕。
    private func isOpen(inviteID: String, roomID: String) -> Bool {
        !memory.dismissedInvites.contains(inviteID) && memory.joinedRooms[roomID] == nil
    }

    /// 掃到 QR code 時顯示的房間摘要（還沒加入）。房間不存在是 nil；連不上會丟錯。
    func preview(_ link: RoomLink) async throws -> (name: String, memberCount: Int)? {
        guard let config = try await reader.config(of: link.roomID), !config.deleted else { return nil }
        return (config.name, try await reader.members(of: config).count)
    }

    // MARK: 開房、加入、離開

    func createRoom(name rawName: String, description rawDescription: String) async throws(JoinError) -> Room {
        guard let me = social.me else { throw .failed }
        guard rooms.count < RoomRules.maxRooms else { throw .tooManyRooms }
        let name = HandleRules.cleanName(rawName)
        let description = rawDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RoomRules.problem(name: name) == nil, RoomRules.problem(description: description) == nil else { throw .notAllowed }
        let config = RoomConfig(
            roomID: UUID().uuidString, version: 1, creatorID: me.id, ownerID: me.id, name: name, description: description,
            joinCode: RoomRules.newJoinCode(), members: [me.id], banned: [], deleted: false
        )
        do {
            try await database.saveConfig(config)
            try await database.saveEntry(RoomMemberEntry(roomID: config.roomID, profileID: me.id, joinCode: config.joinCode, joinedAt: .now),
                                         notice: RoomNotice(senderHandle: me.handle, roomName: config.name, notifyTo: nil))
        } catch {
            throw .failed
        }
        // 剛存的東西查詢還查不到，直接用手上的資料顯示。
        remember(config)
        let room = Room(config: config, members: [me])
        show(room)
        return room
    }

    func join(_ link: RoomLink) async throws(JoinError) {
        guard let me = social.me else { throw .failed }
        if rooms.contains(where: { $0.id == link.roomID }) { return }
        guard rooms.count < RoomRules.maxRooms else { throw .tooManyRooms }
        let config: RoomConfig
        do {
            guard let found = try await reader.config(of: link.roomID), !found.deleted else { throw JoinError.notFound }
            guard found.admits(me.id, joinCode: link.joinCode) else { throw JoinError.notAllowed }
            guard try await reader.members(of: found).count < RoomRules.maxMembers else { throw JoinError.full }
            try await database.saveEntry(RoomMemberEntry(roomID: link.roomID, profileID: me.id, joinCode: link.joinCode, joinedAt: .now),
                                         notice: RoomNotice(senderHandle: me.handle, roomName: found.name,
                                                              notifyTo: found.ownerID == me.id ? nil : found.ownerID))
            config = found
        } catch let error as JoinError {
            throw error
        } catch {
            throw .failed
        }
        remember(config)
        invites.removeAll { $0.roomID == link.roomID }
        // 先用手上的資料放進清單，再補上其他成員。
        show(Room(config: config, members: [me]))
        await reload(link.roomID)
    }

    /// 接受邀請：房主邀請時已經把我寫進名單，不需要加入碼。
    func accept(_ invite: Invite) async throws(JoinError) {
        try await join(RoomLink(roomID: invite.roomID, joinCode: ""))
    }

    func decline(_ invite: Invite) {
        memory.dismissedInvites.insert(invite.id)
        invites.removeAll { $0.id == invite.id }
    }

    /// 一般成員離開。房主要先刪房間或轉讓。沒刪成就還在房間裡。
    func leave(_ room: Room) async -> Bool {
        guard let myID else { return false }
        do {
            try await database.deleteEntry(roomID: room.id, profileID: myID)
        } catch {
            return false
        }
        didLeave(room.id)
        return true
    }

    private func didLeave(_ roomID: String) {
        departures += 1
        drop(roomID)
    }

    // MARK: 房主

    func deleteRoom(_ room: Room) async -> Bool {
        var config = room.config
        config.deleted = true
        guard await ownerSave(config) else { return false }
        // 房間已經刪掉了，自己的成員紀錄沒清成也不會再出現。
        if await !leave(room) { didLeave(room.id) }
        return true
    }

    /// 轉讓給另一個成員，然後自己離開。新房主下次打開房間時接手。
    func transfer(_ room: Room, to newOwner: String) async -> Bool {
        var config = room.config
        config.ownerID = newOwner
        config.members.removeAll { $0 == myID }
        // 我建的舊版邀請只有我刪得掉，離開之後就沒人能清了，所以轉讓前先清；連不上就整個不轉讓，讓房主重試。
        let pending = room.config.pendingMembers(joined: room.members.map(\.id))
        if !pending.isEmpty {
            guard (try? await database.deleteLegacyInvites(roomID: room.id, to: pending)) != nil else { return false }
        }
        guard await ownerSave(config) else { return false }
        return await leave(room)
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
        var config = room.config.addingMembers(room.members.map(\.id))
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
        guard let me = social.me, room.isOwner(me.id), !friendIDs.isEmpty else { return false }
        var config = room.config
        for id in friendIDs where !config.members.contains(id) { config.members.append(id) }
        config.banned.removeAll { friendIDs.contains($0) }
        guard await ownerSave(config) else { return false }
        // 舊邀請佔著對方成員紀錄的名稱；刪不掉不影響存新邀請。
        try? await database.deleteLegacyInvites(roomID: room.id, to: friendIDs)
        let invites = friendIDs.map { RoomInvite(roomID: room.id, from: me.id, to: $0) }
        let isSent = (try? await database.saveInvites(invites, senderHandle: me.handle, roomName: config.name)) != nil
        // 成員名單已經存了，部分邀請失敗也要更新畫面。
        await reload(room.id)
        return isSent
    }

    /// 只寫自己建的那一版（recordName 含建立者），別人改不了。
    private func ownerSave(_ config: RoomConfig) async -> Bool {
        guard config.ownerID == myID || config.creatorID == myID else { return false }
        do {
            try await database.saveConfig(config)
        } catch {
            return false
        }
        if let index = rooms.firstIndex(where: { $0.id == config.roomID }) { rooms[index].config = config }
        return true
    }
}

#if DEBUG
// MARK: - 開發用的假房間

extension RoomStore {
    /// Preview 選單用：放一個 8 人的假房間，每 5 秒有兩個人換狀態。不連線，重開 app 就消失。
    func startPreview() {
        rooms = [.preview(step: 0)]
        firstLoad = .loaded
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            var step = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                step += 1
                self?.rooms = [.preview(step: step)]
            }
        }
    }
}
#endif
