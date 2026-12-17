import Foundation

/// 讀書房間的純邏輯：不碰網路，方便測試。流程見 `RoomStore`，CloudKit 的讀寫見 `CloudKitSocialDatabase`。
///
/// 公開資料庫的記錄只有建立者能改，所以房間拆成幾種記錄：
/// - `RoomConfig`：房主寫的設定（房名、簡介、加入碼、成員名單、踢掉的人）。轉讓房主時，
///   舊房主把自己那筆的 `ownerID` 改成新房主，新房主再寫一筆新版本。只認「上一版指定的房主」寫的下一版。
///   第 1 版只認最早建的：成員都知道房間 ID，也寫得出一筆「第 1 版」，但不會比房主早
///   （紀錄名稱裡要有房間 ID，不能拿更早建的紀錄改過來，見 `SocialRecord.firstConfigName`）。
/// - `RoomMember`：每個成員自己建的一筆「我在這個房間」，帶著加入時用的加入碼。
/// - `RoomInvite`：房主建給某個人的邀請，裡面有加入碼。

enum RoomRules {
    static let maxMembers = 8
    static let maxRooms = 10
    static let descriptionLength = 0...80

    /// 房名跟顯示名稱同一套規則。
    static func problem(name: String) -> HandleRules.Problem? {
        HandleRules.problem(displayName: name)
    }

    static func problem(description: String) -> HandleRules.Problem? {
        guard descriptionLength.contains(description.count) else { return .length }
        return HandleRules.isInappropriate(description) ? .inappropriate : nil
    }

    /// 新的加入碼：重設 QR code 時換掉，舊的就失效。
    static func newJoinCode() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
    }
}

// MARK: - 連結

struct RoomLink: Hashable, Sendable, Identifiable {
    let roomID: String
    let joinCode: String
    var id: String { url }

    var url: String { "\(SocialID.linkScheme)://room/\(roomID)/\(joinCode)" }

    init(roomID: String, joinCode: String) {
        self.roomID = roomID
        self.joinCode = joinCode
    }

    /// 不是 Den 的房間連結就是 nil。
    init?(link: String) {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == SocialID.linkScheme, url.host() == "room" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2,
              UUID(uuidString: parts[0]) != nil,
              (8...32).contains(parts[1].count), parts[1].allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        roomID = parts[0].uppercased()
        joinCode = parts[1].lowercased()
    }
}

// MARK: - 設定

struct RoomConfig: Hashable, Sendable {
    var roomID: String
    var version: Int
    /// 寫這一筆的人（由 iCloud 帳號驗證過）。
    var creatorID: String
    /// 目前的房主。轉讓時舊房主把它改成新房主。
    var ownerID: String
    var name: String
    var description: String
    var joinCode: String
    /// 房主確認過的成員。重設 QR code 前會把當時的成員都寫進來，他們才不會因為換碼被踢掉。
    var members: [String]
    var banned: [String]
    var deleted: Bool
    /// iCloud 伺服器記下的建立、最後修改時間，誰都改不了。還沒存的是現在。
    var createdAt: Date
    var updatedAt: Date

    /// 這一版是轉讓：前房主寫的、房主欄位已經是別人。新房主接手後寫的版本不算。
    var handedOverTo: String? { ownerID != creatorID ? ownerID : nil }

    /// 房主同步名單：只加人、不刪人。查詢有延遲，這次沒查到的人不代表離開了；刪人只能靠「移除」。
    func addingMembers(_ ids: [String]) -> RoomConfig {
        var copy = self
        for id in ids where !copy.members.contains(id) && !copy.banned.contains(id) { copy.members.append(id) }
        return copy
    }

    func isOwned(by profileID: String) -> Bool { ownerID == profileID }

    /// 能不能加入。被房主邀請（已經在名單上）不需要加入碼；人數上限另外檢查。
    func admits(_ profileID: String, joinCode code: String) -> Bool {
        !banned.contains(profileID) && (joinCode == code || members.contains(profileID))
    }


    /// 從所有版本裡找出真的那一筆：第 1 版認最早建的那個人寫的；
    /// 之後每一版都必須由上一版指定的房主寫，而且上一版真的轉讓了（房主不是自己）。
    /// 同一個人同一版有兩份（舊版 app 用的名稱和現在的）時，內容看最後改的那份。
    static func current(of configs: [RoomConfig]) -> RoomConfig? {
        let byVersion = Dictionary(grouping: configs, by: \.version)
        guard let founder = byVersion[1]?.min(by: { $0.createdAt < $1.createdAt })?.creatorID,
              var current = latest(byVersion[1], by: founder) else { return nil }
        while let next = current.handedOverTo, let successor = latest(byVersion[current.version + 1], by: next) {
            current = successor
        }
        return current
    }

    private static func latest(_ configs: [RoomConfig]?, by creatorID: String) -> RoomConfig? {
        configs?.filter { $0.creatorID == creatorID }.max { $0.updatedAt < $1.updatedAt }
    }
}

// MARK: - 成員

struct RoomMemberEntry: Hashable, Sendable {
    var roomID: String
    var profileID: String
    var joinCode: String
    var joinedAt: Date
}

/// 房主給某個人的邀請。
struct RoomInvite: Hashable, Sendable {
    let roomID: String
    let from: String
    let to: String

    /// 記住拒絕過哪些邀請用的。寫法跟 16.0 以前的紀錄名稱一樣，那時拒絕過的才不會又跑出來。
    var id: String { "\(roomID)_invite_\(from)_\(to)" }
}

enum RoomMembership {
    /// 有效成員，依加入時間排。房主一定算；其他人要在名單上或加入碼對，而且沒被踢。最多 8 人。
    /// `entries` 都驗證過建立者（見 `RoomDatabase`）。
    static func members(config: RoomConfig, entries: [RoomMemberEntry]) -> [RoomMemberEntry] {
        let listed = Set(config.members)
        let banned = Set(config.banned)
        var seen = Set<String>()
        let valid = entries
            .filter { $0.roomID == config.roomID }
            .sorted { ($0.joinedAt, $0.profileID) < ($1.joinedAt, $1.profileID) }
            .filter { entry in
                guard seen.insert(entry.profileID).inserted else { return false }
                if entry.profileID == config.ownerID { return true }
                guard !banned.contains(entry.profileID) else { return false }
                return listed.contains(entry.profileID) || entry.joinCode == config.joinCode
            }
        // 房主排第一，其他人依加入時間。
        let owner = valid.filter { $0.profileID == config.ownerID }
        return Array((owner + valid.filter { $0.profileID != config.ownerID }).prefix(RoomRules.maxMembers))
    }
}

// MARK: - 排行榜

enum RoomPeriod: String, CaseIterable, Identifiable, Sendable {
    case today, week, month
    var id: Self { self }

    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .week: String(localized: "This Week")
        case .month: String(localized: "This Month")
        }
    }

    func seconds(of stats: PublicStats, at now: Date) -> TimeInterval {
        switch self {
        case .today: stats.today(at: now)
        case .week: stats.week(at: now)
        case .month: stats.month(at: now)
        }
    }
}

enum RoomRanking {
    /// 即時的時間：已經存檔的時數，加上正在讀的這一段（暫停時停在暫停那一刻）。
    static func liveSeconds(of person: FriendProfile, period: RoomPeriod, at now: Date) -> TimeInterval {
        period.seconds(of: person.stats, at: now) + person.status.elapsed(at: now)
    }

    /// 時間多的在前（含正在讀的這一段）；一樣多就比名字。
    static func ranked(_ people: [FriendProfile], period: RoomPeriod, at now: Date) -> [FriendProfile] {
        people.sorted { a, b in
            let x = liveSeconds(of: a, period: period, at: now)
            let y = liveSeconds(of: b, period: period, at: now)
            return x != y ? x > y : FriendProfile.byName(a, b)
        }
    }
}
