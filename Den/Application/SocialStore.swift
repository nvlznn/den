import Foundation
import Observation

/// 朋友系統的流程與目前狀態。資料放在公開資料庫（`SocialDatabase`），只有建立者能改：
/// 邀請是單向的，兩邊都有就是朋友（見 `FriendGraph`）。
@MainActor
@Observable
final class SocialStore {
    enum Phase: Equatable {
        /// 還沒檢查過。
        case unknown
        case loading
        /// 沒登入 iCloud。
        case noAccount
        /// 還沒建立社交檔案。
        case needsProfile
        case ready
        case failed
    }

    enum HandleAvailability: Equatable {
        case available
        case taken
        case invalid(HandleRules.Problem)
    }

    enum SaveError: Error {
        case taken
        case invalid
        case failed
    }

    private(set) var phase = Phase.unknown
    private(set) var me: FriendProfile?
    private(set) var friends: [FriendProfile] = []
    private(set) var requests: [FriendProfile] = []
    /// 我送出、對方還沒回的邀請（只用在搜尋結果的 `Requested`）。
    private(set) var outgoing: Set<String> = []
    private(set) var blocked: [BlockedPerson]
    /// 朋友和邀請的清單抓到了沒。自己的檔案抓到沒看 `phase`。
    private(set) var firstLoad = FirstLoad.loading
    /// 從 QR code 或連結打開、等著顯示的人（檔案 ID）。Friends 分頁看到就跳出卡片。
    var linkedProfileID: String?

    var pendingCount: Int { requests.count }

    /// 這個 iCloud 帳號建過社交檔案（任何一台裝置）。沒建過的人啟動時不連社交資料。
    var hasProfileFlag: Bool { memory.hasProfile }

    @ObservationIgnored private let database: any SocialDatabase
    @ObservationIgnored private let memory: any SocialMemory
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh: Task<Void, Never>?
    /// 排在上一次後面、還沒開始的那一次。
    @ObservationIgnored private var nextRefresh: Task<Void, Never>?
    @ObservationIgnored private var lastPublished: ProfileChanges?
    #if DEBUG
    @ObservationIgnored private var isPreview = false
    #endif

    init(database: any SocialDatabase, memory: any SocialMemory) {
        self.database = database
        self.memory = memory
        blocked = memory.blockedPeople
    }

    // MARK: 載入

    /// 找自己的檔案和朋友。打開 Friends 分頁時呼叫；啟動時只有建過檔案的人才呼叫。
    /// 已經在載入就等那一次。放在自己的 Task 裡，切走分頁才不會把載入取消掉。
    func load() async {
        #if DEBUG
        if isPreview { return }
        #endif
        if let loading { return await loading.value }
        let task = Task {
            await loadMyProfile()
            loading = nil
        }
        loading = task
        await task.value
    }

    private func loadMyProfile() async {
        if phase != .ready { phase = .loading }
        firstLoad.begin()
        do {
            guard let id = try await database.currentProfileID() else {
                phase = .noAccount
                return
            }
            guard let profile = try await database.profiles(ids: [id]).first else {
                forgetEveryone()
                memory.hasProfile = false
                phase = .needsProfile
                return
            }
            me = profile
            memory.hasProfile = true
            phase = .ready
            await refresh()
        } catch {
            if phase == .ready { firstLoad.finish(succeeded: false) } else { phase = .failed }
        }
    }

    /// 重抓朋友和邀請。正在重抓就排在後面再抓一次，才看得到剛剛的改變；已經有人排了就一起等。
    func refresh() async {
        #if DEBUG
        if isPreview { return }
        #endif
        if let nextRefresh { return await nextRefresh.value }
        let previous = lastRefresh
        let task = Task {
            await previous?.value
            nextRefresh = nil
            await loadPeople()
        }
        nextRefresh = task
        lastRefresh = task
        await task.value
    }

    private func loadPeople() async {
        guard let myID = me?.id else { return }
        blocked = memory.blockedPeople
        do {
            // 查詢有延遲，剛送的邀請、剛接受的朋友可能還查不到；只拿來發現新的人。
            // 每個可能有關係的人都再用 ID 直接讀，結果才即時、準確。
            var candidates = memory.knownPeople.union(friends.map(\.id)).union(requests.map(\.id)).union(outgoing)
            if let found = try? await database.edges(from: myID) { candidates.formUnion(found.map(\.to)) }
            if let found = try? await database.edges(to: myID) { candidates.formUnion(found.map(\.from)) }
            candidates.remove(myID)

            let edges = try await database.edges(between: myID, and: candidates)
            let graph = FriendGraph.resolve(
                myID: myID, edges: edges, dismissed: memory.dismissedPeople, blocked: blockedIDs
            )
            let profiles = try await database.profiles(ids: graph.friends.union(graph.incoming))
            // 等待的時候檔案被刪掉了：抓回來的是舊的。
            guard me?.id == myID else { return }
            // 只更新這次讀過的人：等待的時候可能又送了新的邀請。
            memory.knownPeople = memory.knownPeople.subtracting(candidates).union(edges.flatMap { [$0.from, $0.to] }).subtracting([myID])
            friends = profiles.filter { graph.friends.contains($0.id) }.sorted(by: FriendProfile.byName)
            requests = profiles.filter { graph.incoming.contains($0.id) }.sorted(by: FriendProfile.byName)
            outgoing = graph.outgoing
            firstLoad.finish(succeeded: true)
        } catch {
            // 抓過的話保留上次的清單，下次再試；第一次就抓不到，畫面會顯示無法載入。
            firstLoad.finish(succeeded: false)
        }
    }

    // MARK: 檔案

    /// 這個 ID 能不能用。自己目前的 ID 算可以用。
    func availability(of rawHandle: String) async -> HandleAvailability {
        let handle = HandleRules.normalize(rawHandle)
        if let problem = HandleRules.problem(handle: handle) { return .invalid(problem) }
        do {
            guard let owner = try await database.profileID(handle: handle), owner != me?.id else { return .available }
            return owner == (try await database.currentProfileID()) ? .available : .taken
        } catch {
            return .available // 查不到就先讓他按，真正建立時還會再擋一次。
        }
    }

    func createProfile(handle rawHandle: String, displayName rawName: String, stats: PublicStats, characterID: String) async throws(SaveError) {
        let handle = HandleRules.normalize(rawHandle)
        let name = HandleRules.cleanName(rawName)
        guard HandleRules.problem(handle: handle) == nil, HandleRules.problem(displayName: name) == nil else { throw .invalid }
        do {
            guard let id = try await database.currentProfileID() else { throw SaveError.failed }
            try await claim(handle, profileID: id)
            let published = ProfileChanges(characterID: characterID, stats: stats, status: FocusStatus())
            var changes = published
            changes.handle = handle
            changes.displayName = name
            try await database.saveProfile(id: id, changes: changes)
            me = FriendProfile(id: id, handle: handle, displayName: name, characterID: characterID, stats: stats)
            lastPublished = published
            memory.hasProfile = true
            phase = .ready
        } catch let error as SaveError {
            throw error
        } catch {
            throw .failed
        }
    }

    /// 改 ID：先搶到新的，再改檔案，最後放掉舊的。
    func updateHandle(_ rawHandle: String) async throws(SaveError) {
        guard let me else { throw .failed }
        let handle = HandleRules.normalize(rawHandle)
        guard handle != me.handle else { return }
        guard HandleRules.problem(handle: handle) == nil else { throw .invalid }
        do {
            try await claim(handle, profileID: me.id)
            try await database.saveProfile(id: me.id, changes: ProfileChanges(handle: handle))
        } catch let error as SaveError {
            throw error
        } catch {
            throw .failed
        }
        self.me?.handle = handle
        // 沒放掉也不影響：舊的 ID 只是繼續留給自己用。
        try? await database.deleteHandle(me.handle)
    }

    func updateDisplayName(_ rawName: String) async throws(SaveError) {
        guard let me else { throw .failed }
        let name = HandleRules.cleanName(rawName)
        guard HandleRules.problem(displayName: name) == nil else { throw .invalid }
        guard name != me.displayName else { return }
        do {
            try await database.saveProfile(id: me.id, changes: ProfileChanges(displayName: name))
        } catch {
            throw .failed
        }
        self.me?.displayName = name
    }

    /// 刪掉檔案、ID、自己送出的所有邀請，清空名單。朋友關係無法復原。
    func deleteProfile() async throws(SaveError) {
        guard let me else { return }
        do {
            let people = memory.knownPeople.union(try await database.edges(from: me.id).map(\.to))
            try await database.deleteProfile(me, edgesTo: people)
        } catch {
            throw .failed
        }
        memory.knownPeople = []
        memory.dismissedPeople = []
        memory.blockedPeople = []
        memory.hasProfile = false
        forgetEveryone()
        phase = .needsProfile
    }

    private func forgetEveryone() {
        me = nil
        friends = []
        requests = []
        outgoing = []
        blocked = memory.blockedPeople
        firstLoad = .loading
        lastPublished = nil
    }

    /// 建立 ID。已經存在就是被用過了（除非本來就是我的）。
    private func claim(_ handle: String, profileID: String) async throws {
        if try await database.claimHandle(handle, profileID: profileID) { return }
        guard try await database.profileID(handle: handle) == profileID else { throw SaveError.taken }
    }

    /// 朋友看得到的時數、等級、角色，和同房間的人看得到的計時狀態。跟上次一樣就不寫。
    ///
    /// 全部寫進同一筆、一次存檔：按 End 時「不在讀了」和「多了這段時數」同時出現，
    /// 房間裡別人看到的時間才不會先往回掉再補上。
    func publish(_ session: ActiveSession?, stats: PublicStats, characterID: String) async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard phase == .ready, let id = me?.id else { return }
        let status = FocusStatus(focusStart: session?.effectiveStart, pausedAt: session?.pausedAt)
        let changes = ProfileChanges(characterID: characterID, stats: stats, status: status)
        guard changes != lastPublished else { return }
        do {
            try await database.saveProfile(id: id, changes: changes)
        } catch {
            return // 下次有變化或回到前景時再試。
        }
        guard me?.id == id else { return }
        lastPublished = changes
        me = me.map(changes.applied)
    }

    // MARK: 朋友

    func profiles(ids: Set<String>) async throws -> [FriendProfile] {
        try await database.profiles(ids: ids)
    }

    /// 用 ID 找人。找不到、是自己、或被我封鎖都回傳 nil；連不上會丟錯。
    func search(handle rawHandle: String) async throws -> FriendProfile? {
        let handle = HandleRules.normalize(rawHandle)
        guard HandleRules.handleLength.contains(handle.count),
              let id = try await database.profileID(handle: handle) else { return nil }
        return try await person(id: id)
    }

    private var blockedIDs: Set<String> { Set(blocked.map(\.id)) }

    /// 社交通知要送給我、但不收被我封鎖的人的。
    var pushTarget: PushTarget? { me.map { PushTarget(profileID: $0.id, muted: blockedIDs) } }

    /// 用檔案 ID 找人（掃 QR code）。是自己或被我封鎖都回傳 nil；連不上會丟錯。
    func person(id: String) async throws -> FriendProfile? {
        guard id != me?.id, !blockedIDs.contains(id) else { return nil }
        return try await database.profiles(ids: [id]).first
    }

    /// 送邀請，或接受對方的邀請（兩個動作都是建一條我→他的邊）。
    func sendRequest(to id: String) async -> Bool {
        guard let me else { return false }
        do {
            // 對方已經加過我（包括我拒絕過、或清單還沒載入）：這次是接受。用 iCloud 上的為準。
            let theirs = try await database.edges(between: me.id, and: [id]).contains { $0.from == id }
            let notice = FriendNotice(senderHandle: me.handle, accepts: theirs)
            try await database.saveEdge(FriendEdge(from: me.id, to: id), notice: notice)
        } catch {
            return false
        }
        memory.dismissedPeople.remove(id)
        memory.knownPeople.insert(id)
        outgoing.insert(id)
        await refresh()
        return true
    }

    func decline(_ id: String) {
        memory.dismissedPeople.insert(id)
        requests.removeAll { $0.id == id }
    }

    /// 刪好友。對方那條邊刪不掉，所以記進「已移除」，不會又變成邀請。
    func remove(_ id: String) async -> Bool {
        guard await deleteMyEdge(to: id) else { return false }
        decline(id)
        friends.removeAll { $0.id == id }
        return true
    }

    func block(_ person: FriendProfile) async -> Bool {
        guard await deleteMyEdge(to: person.id) else { return false }
        // 以記住的名單為準：別台裝置封鎖的人可能還沒讀進來，不能蓋掉。
        memory.blockedPeople = memory.blockedPeople.filter { $0.id != person.id }
            + [BlockedPerson(id: person.id, handle: person.handle, displayName: person.displayName)]
        blocked = memory.blockedPeople
        friends.removeAll { $0.id == person.id }
        requests.removeAll { $0.id == person.id }
        outgoing.remove(person.id)
        return true
    }

    /// 解除封鎖。如果對方之前送過邀請，會重新出現在 Requests。
    func unblock(_ id: String) async {
        memory.blockedPeople.removeAll { $0.id == id }
        blocked = memory.blockedPeople
        await refresh()
    }

    func report(_ id: String, reason: ReportReason) async -> Bool {
        guard let me else { return false }
        do {
            try await database.report(id, by: me.id, reason: reason)
            return true
        } catch {
            return false
        }
    }

    private func deleteMyEdge(to id: String) async -> Bool {
        guard let me else { return false }
        do {
            try await database.deleteEdge(FriendEdge(from: me.id, to: id))
            return true
        } catch {
            return false
        }
    }
}

#if DEBUG
// MARK: - 開發用的假資料

extension SocialStore {
    /// 截圖用：不連線，直接放好自己的檔案、朋友和一個邀請。
    func startPreview(me: FriendProfile, friends: [FriendProfile], requests: [FriendProfile]) {
        isPreview = true
        self.me = me
        self.friends = friends.sorted(by: FriendProfile.byName)
        self.requests = requests
        phase = .ready
        firstLoad = .loaded
    }
}
#endif
