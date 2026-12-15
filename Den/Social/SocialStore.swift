import CloudKit
import Foundation
import Observation

/// 朋友系統的 CloudKit 讀寫。全部放在公開資料庫，只有建立者能改。
///
/// - `Profile`：公開檔案，recordName 由 iCloud 帳號推導（`SocialID.profileID`）。
/// - `Handle`：recordName 是 `h_` 加 ID，用來保證 ID 不重複、用 ID 搜尋。
/// - `FriendEdge`：單向的邀請；兩邊都有就是朋友（見 `FriendGraph`）。
/// - `Report`：檢舉，只給開發者在 CloudKit Console 看。
///
/// 拒絕過、移除過、封鎖的人存在 iCloud key-value，跨裝置同步。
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

    /// 封鎖名單裡顯示用的名字，封鎖的當下記下來。
    struct BlockedPerson: Codable, Hashable, Identifiable {
        var id: String
        var handle: String
        var displayName: String
    }

    private(set) var phase = Phase.unknown
    private(set) var me: FriendProfile?
    private(set) var friends: [FriendProfile] = []
    private(set) var requests: [FriendProfile] = []
    /// 我送出、對方還沒回的邀請（只用在搜尋結果的 `Requested`）。
    private(set) var outgoing: Set<String> = []
    private(set) var blocked: [BlockedPerson] = []
    private(set) var isRefreshing = false
    #if DEBUG
    @ObservationIgnored var isPreview = false
    #endif
    /// 從 QR code 或連結打開、等著顯示的人（檔案 ID）。Friends 分頁看到就跳出卡片。
    var linkedProfileID: String?

    var pendingCount: Int { requests.count }

    // 第一次連線才建立：單元測試載入 app 時不會碰到 CloudKit。
    @ObservationIgnored private lazy var container = CKContainer(identifier: DenApp.cloudContainerID)
    @ObservationIgnored var database: CKDatabase { container.publicCloudDatabase }
    @ObservationIgnored private let cloud = NSUbiquitousKeyValueStore.default
    @ObservationIgnored private var myID: String?
    @ObservationIgnored private var lastPublished: PublicStats?
    @ObservationIgnored private var lastPublishedCharacter: String?
    @ObservationIgnored private var lastPublishedStatus: FocusStatus?

    private enum Key {
        static let hasProfile = "social.hasProfile"
        static let dismissed = "social.dismissed"
        static let blocked = "social.blocked"
        /// 跟我有關係的人（送過或收過邀請），讓查詢慢了也找得到。
        static let known = "social.known"
    }

    init() {
        blocked = loadBlocked()
    }

    /// 這個 iCloud 帳號建過社交檔案（任何一台裝置）。沒建過的人啟動時不連社交資料。
    var hasProfileFlag: Bool { cloud.bool(forKey: Key.hasProfile) }

    // MARK: 載入

    /// 找自己的檔案。打開 Friends 分頁時呼叫；啟動時只有建過檔案的人才呼叫。
    func load() async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard phase != .loading else { return }
        if phase != .ready { phase = .loading }
        do {
            guard try await container.accountStatus() == .available else {
                phase = .noAccount
                return
            }
            let id = try await profileID()
            if let record = try await fetch(CKRecord.ID(recordName: id)), let profile = Self.profile(from: record) {
                me = profile
                setFlag(true)
                phase = .ready
                await refresh()
            } else {
                me = nil
                setFlag(false)
                phase = .needsProfile
            }
        } catch {
            if phase != .ready { phase = .failed }
        }
    }

    /// 重抓朋友和邀請。
    func refresh() async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard let myID, me != nil, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            // CloudKit 的查詢有延遲，剛送的邀請、剛接受的朋友可能還查不到；只拿來發現新的人。
            // 兩個方向的邊名稱都是固定的，所以對每個可能有關係的人都用 ID 直接讀，結果才即時、準確。
            var candidates = loadKnown()
                .union(friends.map(\.id)).union(requests.map(\.id)).union(outgoing)
            if let found = try? await edges(matching: NSPredicate(format: "from == %@", myID)) {
                candidates.formUnion(found.map(\.to))
            }
            if let found = try? await edgeRecords(matching: NSPredicate(format: "to == %@", myID)) {
                candidates.formUnion(found.compactMap { $0["from"] as? String })
            }
            candidates.remove(myID)

            var mine: [FriendEdge] = []
            var theirs: [FriendEdge] = []
            let names = candidates.flatMap { [SocialID.edgeName(from: myID, to: $0), SocialID.edgeName(from: $0, to: myID)] }
            for record in try await existingRecords(names) {
                guard let edge = Self.edge(from: record) else { continue }
                if edge.from == myID, record.recordID.recordName == SocialID.edgeName(from: myID, to: edge.to) {
                    mine.append(edge)
                } else if edge.to == myID, let creator = social(creatorOf: record),
                          edge.isAuthentic(creatorUserRecordName: creator) {
                    // 別人建的邊要驗證建立者，公開資料庫誰都能寫。
                    theirs.append(edge)
                }
            }
            saveKnown(Set(mine.map(\.to)).union(theirs.map(\.from)))

            let graph = FriendGraph.resolve(
                myID: myID,
                edges: mine + theirs,
                dismissed: loadDismissed(),
                blocked: Set(blocked.map(\.id))
            )
            let profiles = try await profiles(ids: graph.friends.union(graph.incoming))
            friends = profiles.filter { graph.friends.contains($0.id) }.sorted(by: FriendProfile.byName)
            requests = profiles.filter { graph.incoming.contains($0.id) }.sorted(by: FriendProfile.byName)
            outgoing = graph.outgoing
        } catch {
            // 保留上次的列表，下次再試。
        }
    }

    // MARK: 檔案

    /// 這個 ID 能不能用。自己目前的 ID 算可以用。
    func availability(of rawHandle: String) async -> HandleAvailability {
        let handle = HandleRules.normalize(rawHandle)
        if let problem = HandleRules.problem(handle: handle) { return .invalid(problem) }
        do {
            guard let record = try await fetch(Self.handleRecordID(handle)) else { return .available }
            return record["profileID"] as? String == (try await profileID()) ? .available : .taken
        } catch {
            return .available // 查不到就先讓他按，真正建立時還會再擋一次。
        }
    }

    enum SaveError: Error {
        case taken
        case invalid
        case failed
    }

    func createProfile(handle rawHandle: String, displayName rawName: String, stats: PublicStats, characterID: String) async throws(SaveError) {
        let handle = HandleRules.normalize(rawHandle)
        let name = HandleRules.cleanName(rawName)
        guard HandleRules.problem(handle: handle) == nil, HandleRules.problem(displayName: name) == nil else { throw .invalid }
        do {
            let id = try await profileID()
            try await claim(handle: handle, profileID: id)
            let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: id))
            record["handle"] = handle
            record["displayName"] = name
            Self.write(stats: stats, characterID: characterID, to: record)
            try await save(record)
            me = FriendProfile(id: id, handle: handle, displayName: name, characterID: characterID, stats: stats)
            lastPublished = stats
            lastPublishedCharacter = characterID
            setFlag(true)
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
            try await claim(handle: handle, profileID: me.id)
            let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: me.id))
            record["handle"] = handle
            try await save(record)
            _ = try? await database.modifyRecords(saving: [], deleting: [Self.handleRecordID(me.handle)])
            self.me?.handle = handle
        } catch let error as SaveError {
            throw error
        } catch {
            throw .failed
        }
    }

    func updateDisplayName(_ rawName: String) async throws(SaveError) {
        guard let me else { throw .failed }
        let name = HandleRules.cleanName(rawName)
        guard HandleRules.problem(displayName: name) == nil else { throw .invalid }
        guard name != me.displayName else { return }
        let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: me.id))
        record["displayName"] = name
        do {
            try await save(record)
            self.me?.displayName = name
        } catch {
            throw .failed
        }
    }

    /// 刪掉檔案、ID、自己送出的所有邊，清空本機名單。朋友關係無法復原。
    func deleteProfile() async throws(SaveError) {
        guard let me else { return }
        do {
            let mine = try await edges(matching: NSPredicate(format: "from == %@", me.id))
            let ids = mine.map { CKRecord.ID(recordName: SocialID.edgeName(from: me.id, to: $0.to)) }
                + [Self.handleRecordID(me.handle), CKRecord.ID(recordName: me.id)]
            _ = try await database.modifyRecords(saving: [], deleting: ids)
        } catch {
            throw .failed
        }
        self.me = nil
        friends = []
        requests = []
        outgoing = []
        blocked = []
        lastPublished = nil
        cloud.removeObject(forKey: Key.dismissed)
        cloud.removeObject(forKey: Key.blocked)
        cloud.removeObject(forKey: Key.known)
        setFlag(false)
        phase = .needsProfile
    }

    /// 把今天、本週、等級、角色寫上去。跟上次一樣就不寫。
    func publishStats(_ stats: PublicStats, characterID: String) async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard phase == .ready, let me else { return }
        guard stats != lastPublished || characterID != lastPublishedCharacter else { return }
        let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: me.id))
        Self.write(stats: stats, characterID: characterID, to: record)
        do {
            try await save(record)
            lastPublished = stats
            lastPublishedCharacter = characterID
            self.me?.stats = stats
            self.me?.characterID = characterID
        } catch {
            // 下次有變化時再試。
        }
    }

    /// 正在讀書、暫停或沒在讀。只有同一個房間的人看得到。跟上次一樣就不寫。
    ///
    /// 有給 `stats` 就跟時數寫進同一筆、一次存檔：按 End 時「不在讀了」和「多了這段時數」同時出現，
    /// 房間裡別人看到的時間才不會先往回掉再補上。
    func publishStatus(_ session: ActiveSession?, stats: PublicStats? = nil, characterID: String? = nil) async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard phase == .ready, let me else { return }
        let status = FocusStatus(focusStart: session?.effectiveStart, pausedAt: session?.pausedAt)
        let statsChanged = stats.map { $0 != lastPublished || (characterID ?? lastPublishedCharacter) != lastPublishedCharacter } ?? false
        guard status != lastPublishedStatus || statsChanged else { return }
        let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: me.id))
        Self.write(status: status, to: record)
        if let stats, statsChanged {
            Self.write(stats: stats, characterID: characterID ?? me.characterID, to: record)
        }
        do {
            try await save(record)
            lastPublishedStatus = status
            self.me?.status = status
            if let stats, statsChanged {
                lastPublished = stats
                lastPublishedCharacter = characterID ?? me.characterID
                self.me?.stats = stats
                self.me?.characterID = characterID ?? me.characterID
            }
        } catch {
            // 下次狀態改變或回到前景時再試。
        }
    }

    // MARK: 朋友

    /// 用 ID 找人。找不到、是自己、或被我封鎖都回傳 nil。
    func search(handle rawHandle: String) async -> FriendProfile? {
        let handle = HandleRules.normalize(rawHandle)
        guard HandleRules.handleLength.contains(handle.count),
              let record = try? await fetch(Self.handleRecordID(handle)),
              let id = record["profileID"] as? String,
              id != me?.id, !blocked.contains(where: { $0.id == id }),
              let profile = try? await profiles(ids: [id]).first else { return nil }
        return profile
    }

    /// 用檔案 ID 找人（掃 QR code）。是自己或被我封鎖都回傳 nil。
    func person(id: String) async -> FriendProfile? {
        guard id != me?.id, !blocked.contains(where: { $0.id == id }) else { return nil }
        return try? await profiles(ids: [id]).first
    }

    /// 送邀請，或接受對方的邀請（兩個動作都是建一條我→他的邊）。
    func sendRequest(to id: String) async -> Bool {
        guard let me else { return false }
        let record = Self.edgeRecord(from: me.id, to: id)
        do {
            try await save(record)
        } catch let error as CKError where error.code == .serverRecordChanged {
            // 已經送過了。
        } catch {
            return false
        }
        var dismissed = loadDismissed()
        dismissed.remove(id)
        saveDismissed(dismissed)
        saveKnown(loadKnown().union([id]))
        outgoing.insert(id)
        await refresh()
        return true
    }

    func decline(_ id: String) {
        var dismissed = loadDismissed()
        dismissed.insert(id)
        saveDismissed(dismissed)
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
        blocked.removeAll { $0.id == person.id }
        blocked.append(BlockedPerson(id: person.id, handle: person.handle, displayName: person.displayName))
        saveBlocked()
        friends.removeAll { $0.id == person.id }
        requests.removeAll { $0.id == person.id }
        outgoing.remove(person.id)
        return true
    }

    /// 解除封鎖。如果對方之前送過邀請，會重新出現在 Requests。
    func unblock(_ id: String) async {
        blocked.removeAll { $0.id == id }
        saveBlocked()
        await refresh()
    }

    func report(_ id: String, reason: ReportReason) async -> Bool {
        guard let me else { return false }
        let record = CKRecord(recordType: "Report")
        record["reporter"] = me.id
        record["target"] = id
        record["reason"] = reason.rawValue
        do {
            try await save(record)
            return true
        } catch {
            return false
        }
    }

    // MARK: CloudKit

    func profileID() async throws -> String {
        if let myID { return myID }
        let id = SocialID.profileID(forUserRecordName: try await container.userRecordID().recordName)
        myID = id
        return id
    }

    private static func handleRecordID(_ handle: String) -> CKRecord.ID {
        // recordName 不能用底線開頭，所以加前綴。
        CKRecord.ID(recordName: "h_" + handle)
    }

    /// 建立 ID 記錄。已經存在就是被用過了（除非本來就是我的）。
    private func claim(handle: String, profileID: String) async throws {
        let record = CKRecord(recordType: "Handle", recordID: Self.handleRecordID(handle))
        record["profileID"] = profileID
        do {
            let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
            _ = try result.saveResults[record.recordID]?.get()
        } catch let error as CKError where error.code == .serverRecordChanged {
            let existing = try await fetch(record.recordID)
            guard existing?["profileID"] as? String == profileID else { throw SaveError.taken }
        }
    }

    /// 只寫有設定的欄位，不用先抓下來。
    func save(_ record: CKRecord) async throws {
        let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys)
        _ = try result.saveResults[record.recordID]?.get()
    }

    func fetch(_ id: CKRecord.ID) async throws -> CKRecord? {
        do {
            return try await database.record(for: id)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    private func edgeRecords(matching predicate: NSPredicate) async throws -> [CKRecord] {
        try await query("FriendEdge", predicate)
    }

    /// 一種記錄裡符合條件的全部（自動翻頁）。
    func query(_ recordType: String, _ predicate: NSPredicate) async throws -> [CKRecord] {
        var records: [CKRecord] = []
        var page = try await database.records(matching: CKQuery(recordType: recordType, predicate: predicate))
        while true {
            records += page.matchResults.compactMap { try? $0.1.get() }
            guard let cursor = page.queryCursor else { break }
            page = try await database.records(continuingMatchFrom: cursor)
        }
        return records
    }

    /// 記錄的建立者換算成檔案 ID。自己建的記錄，CloudKit 給的是預設名稱，換成自己的 ID。
    func creatorProfileID(of record: CKRecord) -> String? {
        guard let name = record.creatorUserRecordID?.recordName else { return nil }
        return name == CKCurrentUserDefaultName ? myID : SocialID.profileID(forUserRecordName: name)
    }

    private func edges(matching predicate: NSPredicate) async throws -> [FriendEdge] {
        try await edgeRecords(matching: predicate).compactMap(Self.edge(from:))
    }

    /// 這些紀錄裡實際存在的（用 ID 讀，即時）。一次最多 200 筆。讀不到的（沒網路）就丟錯，畫面保持原樣。
    private func existingRecords(_ names: [String]) async throws -> [CKRecord] {
        var found: [CKRecord] = []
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

    private func social(creatorOf record: CKRecord) -> String? {
        record.creatorUserRecordID?.recordName
    }

    private func deleteMyEdge(to id: String) async -> Bool {
        guard let me else { return false }
        do {
            _ = try await database.modifyRecords(saving: [], deleting: [CKRecord.ID(recordName: SocialID.edgeName(from: me.id, to: id))])
            return true
        } catch {
            return false
        }
    }

    /// 已經刪掉檔案的人直接略過。
    func profiles(ids: Set<String>) async throws -> [FriendProfile] {
        guard !ids.isEmpty else { return [] }
        var found: [FriendProfile] = []
        let all = Array(ids)
        // 一次最多抓 200 筆。
        for start in stride(from: 0, to: all.count, by: 200) {
            let batch = all[start..<min(start + 200, all.count)].map { CKRecord.ID(recordName: $0) }
            let results = try await database.records(for: batch)
            found += results.values.compactMap { try? $0.get() }.compactMap(Self.profile(from:))
        }
        return found
    }

    static func edgeRecord(from: String, to: String) -> CKRecord {
        let record = CKRecord(recordType: "FriendEdge", recordID: CKRecord.ID(recordName: SocialID.edgeName(from: from, to: to)))
        record["from"] = from
        record["to"] = to
        return record
    }

    static func edge(from record: CKRecord) -> FriendEdge? {
        guard let from = record["from"] as? String, let to = record["to"] as? String else { return nil }
        return FriendEdge(from: from, to: to)
    }

    static func profile(from record: CKRecord) -> FriendProfile? {
        guard let handle = record["handle"] as? String, let name = record["displayName"] as? String else { return nil }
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
            id: record.recordID.recordName,
            handle: handle,
            displayName: name,
            characterID: record["characterID"] as? String ?? "egg",
            stats: stats,
            status: FocusStatus(focusStart: record["focusStart"] as? Date, pausedAt: record["pausedAt"] as? Date)
        )
    }

    /// 欄位名稱要跟 `profile(from:)` 讀的一致（測試會來回檢查）。
    static func write(status: FocusStatus, to record: CKRecord) {
        record["focusStart"] = status.focusStart
        record["pausedAt"] = status.pausedAt
    }

    static func write(stats: PublicStats, characterID: String, to record: CKRecord) {
        record["characterID"] = characterID
        record["level"] = stats.level
        record["todaySeconds"] = stats.todaySeconds
        record["todayEnds"] = stats.todayEnds
        record["weekSeconds"] = stats.weekSeconds
        record["weekEnds"] = stats.weekEnds
        record["monthSeconds"] = stats.monthSeconds
        record["monthEnds"] = stats.monthEnds
        record["updatedAt"] = Date.now
    }

    // MARK: iCloud key-value

    private func setFlag(_ value: Bool) {
        guard cloud.bool(forKey: Key.hasProfile) != value else { return }
        cloud.set(value, forKey: Key.hasProfile)
        cloud.synchronize()
    }

    private func loadKnown() -> Set<String> {
        Set(cloud.array(forKey: Key.known) as? [String] ?? [])
    }

    private func saveKnown(_ ids: Set<String>) {
        guard ids != loadKnown() else { return }
        cloud.set(Array(ids).sorted(), forKey: Key.known)
        cloud.synchronize()
    }

    private func loadDismissed() -> Set<String> {
        Set(cloud.array(forKey: Key.dismissed) as? [String] ?? [])
    }

    private func saveDismissed(_ ids: Set<String>) {
        cloud.set(Array(ids).sorted(), forKey: Key.dismissed)
        cloud.synchronize()
    }

    private func loadBlocked() -> [BlockedPerson] {
        guard let data = cloud.data(forKey: Key.blocked) else { return [] }
        return (try? JSONDecoder().decode([BlockedPerson].self, from: data)) ?? []
    }

    private func saveBlocked() {
        cloud.set(try? JSONEncoder().encode(blocked), forKey: Key.blocked)
        cloud.synchronize()
    }
}

#if DEBUG
// MARK: - 開發用的假資料

extension SocialStore {
    /// 截圖用：不碰 CloudKit，直接放好自己的檔案、朋友和一個邀請。
    func startPreview(me: FriendProfile, friends: [FriendProfile], requests: [FriendProfile]) {
        isPreview = true
        self.me = me
        self.friends = friends.sorted(by: FriendProfile.byName)
        self.requests = requests
        phase = .ready
    }
}
#endif

