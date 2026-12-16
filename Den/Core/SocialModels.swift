import Foundation

/// 社交功能的純邏輯：不碰網路，方便測試。流程見 `SocialStore`，資料怎麼存在 CloudKit 見 `CloudKitSocialDatabase`。

// MARK: - ID 與名稱

/// User ID（例如 `ino_study`）與顯示名稱的規則。
enum HandleRules {
    static let handleLength = 3...20
    static let nameLength = 1...20

    enum Problem: Equatable, Sendable {
        case length
        case characters
        case inappropriate
    }

    /// 使用者輸入的 ID：去掉空白和開頭的 @，轉小寫。
    static func normalize(_ handle: String) -> String {
        var text = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while text.hasPrefix("@") { text.removeFirst() }
        return text
    }

    /// `handle` 要先 `normalize`。沒問題就是 nil。
    static func problem(handle: String) -> Problem? {
        guard handleLength.contains(handle.count) else { return .length }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_")
        guard handle.allSatisfy(allowed.contains) else { return .characters }
        if reservedHandles.contains(handle) || isInappropriate(handle) { return .inappropriate }
        return nil
    }

    static func cleanName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `name` 要先 `cleanName`。
    static func problem(displayName name: String) -> Problem? {
        guard nameLength.contains(name.count) else { return .length }
        guard !name.contains(where: \.isNewline) else { return .characters }
        if isInappropriate(name) { return .inappropriate }
        return nil
    }

    /// 不雅字過濾。比對前把常見的替代字元換回字母，並拿掉空白、符號，避免「f.u.c.k」「sh1t」這類寫法。
    static func isInappropriate(_ text: String) -> Bool {
        let substitutions: [Character: Character] = ["0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s", "!": "i"]
        let folded = String(text.lowercased().compactMap { character -> Character? in
            if let replaced = substitutions[character] { return replaced }
            return character.isLetter || character.isNumber ? character : nil
        })
        return blockedWords.contains { folded.contains($0) }
    }

    /// 看起來像官方帳號的 ID。
    private static let reservedHandles: Set<String> = [
        "admin", "administrator", "den", "den_app", "official", "support", "help", "moderator", "mod", "apple", "staff", "system",
    ]

    private static let blockedWords: [String] = [
        // English
        "fuck", "fuk", "shit", "bitch", "cunt", "dick", "cock", "pussy", "asshole", "bastard", "whore", "slut",
        "nigger", "nigga", "faggot", "retard", "rape", "porn", "nazi", "hitler", "penis", "vagina",
        // 中文
        "幹你", "幹妳", "操你", "肏", "屌", "雞巴", "鸡巴", "婊子", "賤人", "贱人", "王八蛋", "他媽的", "他妈的",
        "去死", "智障", "白癡", "白痴", "色情", "做愛", "做爱", "強姦", "强奸", "支那",
    ]
}

// MARK: - 檔案 ID

enum SocialID {
    /// 朋友邊的 recordName。
    static func edgeName(from: String, to: String) -> String {
        "\(from)_\(to)"
    }

    /// QR code 裡的連結。放不會變的檔案 ID，對方改 ID 之後舊的 QR code 還能用。
    /// 用 iPhone 內建相機掃到也會打開 Den。
    static let linkScheme = "denapp"

    static func friendLink(profileID: String) -> String {
        "\(linkScheme)://friend/\(profileID)"
    }

    /// 從掃到的文字或打開的網址取出檔案 ID；不是 Den 的連結就是 nil。
    static func profileID(fromLink link: String) -> String? {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == linkScheme, url.host() == "friend" else { return nil }
        let id = url.lastPathComponent.lowercased()
        guard id.count == 64, id.allSatisfy(\.isHexDigit) else { return nil }
        return id
    }
}

// MARK: - 朋友關係

/// 單向的「我想跟你當朋友」。只有 A→B 是邀請，A→B 和 B→A 都有就是朋友。
struct FriendEdge: Hashable, Sendable {
    let from: String
    let to: String
}

struct FriendGraph: Equatable, Sendable {
    var friends: Set<String> = []
    /// 別人送給我、我還沒回的邀請。
    var incoming: Set<String> = []
    /// 我送出、對方還沒回的邀請。
    var outgoing: Set<String> = []

    /// - Parameters:
    ///   - dismissed: 我拒絕過或移除過的人。他那邊的邊還在（我刪不掉），但不再當成新邀請。
    ///   - blocked: 封鎖的人，哪裡都不顯示。
    static func resolve(myID: String, edges: [FriendEdge], dismissed: Set<String>, blocked: Set<String>) -> FriendGraph {
        let mine = Set(edges.filter { $0.from == myID && $0.to != myID }.map(\.to)).subtracting(blocked)
        let theirs = Set(edges.filter { $0.to == myID && $0.from != myID }.map(\.from)).subtracting(blocked)
        return FriendGraph(
            friends: mine.intersection(theirs),
            incoming: theirs.subtracting(mine).subtracting(dismissed),
            outgoing: mine.subtracting(theirs)
        )
    }
}

// MARK: - 公開的時數

/// 朋友看得到的數字。只算實際計時（手動補的不算，跟等級一樣），照擁有者自己的換日時間。
struct PublicStats: Hashable, Sendable {
    struct Item: Sendable {
        var startedAt: Date
        var duration: TimeInterval
        var isManual: Bool
    }

    var todaySeconds: TimeInterval
    /// 擁有者的「今天」結束的時間。過了之後朋友看到的今天是 0。
    var todayEnds: Date
    var weekSeconds: TimeInterval
    var weekEnds: Date
    var level: Int
    var monthSeconds: TimeInterval = 0
    var monthEnds: Date = .distantPast

    static func make(items: [Item], boundary: DayBoundary, now: Date, calendar: Calendar = .current) -> PublicStats {
        let measured = items.filter { !$0.isManual && $0.duration > 0 && $0.duration.isFinite }
        let shiftedNow = boundary.shift(now)

        let dayStart = calendar.startOfDay(for: shiftedNow)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(24 * 3600)
        let week = RecordWeek(containing: shiftedNow, calendar: calendar).interval
        let month = calendar.dateInterval(of: .month, for: shiftedNow)
            ?? DateInterval(start: dayStart, duration: 31 * 24 * 3600)

        func total(in interval: DateInterval) -> TimeInterval {
            measured
                .filter { interval.start <= boundary.shift($0.startedAt) && boundary.shift($0.startedAt) < interval.end }
                .reduce(0) { $0 + $1.duration }
        }

        return PublicStats(
            todaySeconds: total(in: DateInterval(start: dayStart, end: dayEnd)),
            todayEnds: boundary.unshift(dayEnd),
            weekSeconds: total(in: week),
            weekEnds: boundary.unshift(week.end),
            level: Level(totalSeconds: measured.reduce(0) { $0 + $1.duration }).number,
            monthSeconds: total(in: month),
            monthEnds: boundary.unshift(month.end)
        )
    }

    func today(at now: Date) -> TimeInterval { now < todayEnds ? todaySeconds : 0 }
    func week(at now: Date) -> TimeInterval { now < weekEnds ? weekSeconds : 0 }
    func month(at now: Date) -> TimeInterval { now < monthEnds ? monthSeconds : 0 }
}

/// 朋友（或搜尋到的人）的公開檔案。
struct FriendProfile: Identifiable, Hashable, Sendable {
    let id: String
    var handle: String
    var displayName: String
    var characterID: String
    var stats: PublicStats
    /// 正在讀書、暫停中或沒在讀。只有同一個房間的人看得到（朋友頁不顯示）。
    var status = FocusStatus()

    /// 朋友列表依顯示名稱排序，同名再看 ID。
    static func byName(_ a: FriendProfile, _ b: FriendProfile) -> Bool {
        switch a.displayName.localizedStandardCompare(b.displayName) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: a.handle < b.handle
        }
    }
}

/// 封鎖名單裡顯示用的名字，封鎖的當下記下來。
struct BlockedPerson: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var handle: String
    var displayName: String
}

/// 公開檔案要改的欄位；nil 表示不動。
struct ProfileChanges: Hashable, Sendable {
    var handle: String?
    var displayName: String?
    var characterID: String?
    var stats: PublicStats?
    var status: FocusStatus?

    func applied(to profile: FriendProfile) -> FriendProfile {
        var copy = profile
        if let handle { copy.handle = handle }
        if let displayName { copy.displayName = displayName }
        if let characterID { copy.characterID = characterID }
        if let stats { copy.stats = stats }
        if let status { copy.status = status }
        return copy
    }
}

/// 一個人現在的計時狀態，存在公開檔案上，房間用來決定角色在哪一區。
struct FocusStatus: Hashable, Sendable {
    enum Pose: Hashable, Sendable {
        case studying
        case paused
        case away
    }

    /// 扣掉暫停時間之後的開始時間（`ActiveSession.effectiveStart`）；沒在計時就是 nil。
    var focusStart: Date?
    var pausedAt: Date?

    var pose: Pose {
        guard focusStart != nil else { return .away }
        return pausedAt == nil ? .studying : .paused
    }

    /// 已經讀了多久（暫停中就停在暫停那一刻）。
    func elapsed(at now: Date) -> TimeInterval {
        guard let focusStart else { return 0 }
        return max(0, (pausedAt ?? now).timeIntervalSince(focusStart))
    }
}

/// 檢舉原因。存進 CloudKit 的是 rawValue。
enum ReportReason: String, CaseIterable, Identifiable, Sendable {
    case inappropriateName
    case spam
    case other

    var id: Self { self }

    var title: String {
        switch self {
        case .inappropriateName: String(localized: "Inappropriate Name")
        case .spam: String(localized: "Spam")
        case .other: String(localized: "Other")
        }
    }
}
