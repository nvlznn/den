import Foundation

/// Internal positions in a color's shuffled deck; old product IDs remain for migration.
/// Both free and purchased eggs consume the same three positions per color.
struct EggSlot: Hashable, Codable, Sendable, Identifiable {
    let color: EggColor
    let number: Int
    var id: String { "\(color.rawValue).\(number)" }
    var productID: String { "dev.noky.den.egg.\(id)" }

    static let all: [EggSlot] = EggColor.allCases.flatMap { color in
        (1...color.characterIDs.count).map { EggSlot(color: color, number: $0) }
    }

    init(color: EggColor, number: Int) {
        self.color = color
        self.number = number
    }

    init?(productID: String) {
        guard let slot = Self.all.first(where: { $0.productID == productID }) else { return nil }
        self = slot
    }
}

/// The random order is saved once. An egg's species stays hidden until it hatches;
/// reserving it at acquisition prevents two unhatched eggs drawing duplicates.
struct CharacterCollection: Codable, Equatable, Sendable {
    var order: [String]
    private(set) var freeIDs: [String]
    private(set) var legacyIDs: Set<String>
    var paidEggs: Set<EggSlot> = [] // Previous non-consumable development purchases.
    var purchasedIDs: Set<String> = []
    /// 朋友數過門檻領到的蛋（以前是每 5 個朋友一顆，領過的照算）。
    private(set) var friendEggIDs: [String] = []
    /// 等級過門檻領到的蛋。
    private(set) var levelEggIDs: [String] = []
    var revealed: Set<String>
    /// Names the user gave after hatching. Missing means the species name.
    private(set) var nicknames: [String: String] = [:]
    /// 舊版的手動排序，現在不用了。只原樣讀進來、寫回去：舊版 app 還共用同一份 iCloud 資料，
    /// 新版把它洗掉的話，舊版會一直重寫它。舊版都淘汰後可以拿掉。
    private var legacyDisplayOrder: [String] = []

    static let maxNameLength = 20

    init(legacyIDs: [String] = [], shuffledIDs: [String]) {
        var seen = Set<String>()
        let deck = shuffledIDs.filter { EggColor.of(characterID: $0) != nil && seen.insert($0).inserted }
        order = deck
        let legacy = legacyIDs.filter { deck.contains($0) }
        self.legacyIDs = Set(legacy)
        var free = [String]()
        for id in legacy where !free.contains(id) && free.count < 2 { free.append(id) }
        freeIDs = free
        revealed = []
    }

    var ownedIDs: [String] {
        let owned = ownedWithoutPurchaseIDs.union(purchasedIDs)
        return order.filter { owned.contains($0) }
    }

    var ownedWithoutPurchaseIDs: Set<String> {
        Set(freeIDs).union(legacyIDs).union(friendEggIDs).union(levelEggIDs).union(paidEggs.compactMap(characterID(for:)))
    }

    /// 角色列表的順序：專注時間由多到少，時間一樣就照蛋的抽取順序（`order`）。使用者不能自己排。
    func rankedIDs(totals: [String: TimeInterval]) -> [String] {
        CharacterRanking.sorted(ownedIDs, totals: totals)
    }

    /// 只有第一顆蛋免費，而且只給一隻角色都沒有的人（開 app 時的「選第一顆蛋」）。
    /// 已經有角色的人（不管角色怎麼來的）不會再有免費蛋。
    var needsFirstEgg: Bool { ownedIDs.isEmpty }
    var isFull: Bool { ownedIDs.count == order.count }

    func claimedIDs(_ milestone: EggMilestone) -> [String] {
        switch milestone {
        case .friends: friendEggIDs
        case .level: levelEggIDs
        }
    }

    /// 還能領幾顆：過了的門檻扣掉已經領的。朋友變少不會收回已經領的蛋，也不會多給。
    func eggsAvailable(_ milestone: EggMilestone, at value: Int) -> Int {
        guard !isFull else { return 0 }
        return max(0, milestone.reached(at: value) - claimedIDs(milestone).count)
    }

    /// 紅點：還有蛋可領，而且達成的門檻比 `seen`（上次打開 Add Egg 時達成的數目）多。
    func hasNewEggs(_ milestone: EggMilestone, at value: Int, seen: Int) -> Bool {
        eggsAvailable(milestone, at: value) > 0 && milestone.reached(at: value) > seen
    }

    /// 下一顆蛋要達到的數字。
    func nextGoal(_ milestone: EggMilestone) -> Int {
        milestone.goal(claimedIDs(milestone).count)
    }

    /// 第一顆免費蛋要先領。
    mutating func claimEgg(_ milestone: EggMilestone, at value: Int, color: EggColor) -> String? {
        guard !needsFirstEgg, eggsAvailable(milestone, at: value) > 0,
              let slot = nextSlot(of: color), let id = characterID(for: slot) else { return nil }
        switch milestone {
        case .friends: friendEggIDs.append(id)
        case .level: levelEggIDs.append(id)
        }
        return id
    }

    func characterID(for slot: EggSlot) -> String? {
        let pool = order.filter { slot.color.characterIDs.contains($0) }
        guard (1...pool.count).contains(slot.number) else { return nil }
        return pool[slot.number - 1]
    }

    func remainingCount(of color: EggColor) -> Int {
        order.filter { color.characterIDs.contains($0) && !ownedIDs.contains($0) }.count
    }

    func nextSlot(of color: EggColor) -> EggSlot? {
        EggSlot.all.first { slot in
            slot.color == color && characterID(for: slot).map { !ownedIDs.contains($0) } == true
        }
    }

    func nextPaidEgg(of color: EggColor) -> EggSlot? {
        guard !needsFirstEgg else { return nil }
        return nextSlot(of: color)
    }

    mutating func claimFreeEgg(color: EggColor) -> String? {
        guard needsFirstEgg, let slot = nextSlot(of: color), let id = characterID(for: slot) else { return nil }
        freeIDs.append(id)
        return id
    }

    /// 新角色加進牌堆，跟還沒拿到的舊角色一起重新洗：新舊沒有先後，下一顆蛋從全部沒拿到的裡面抽。
    /// 已經擁有的角色在同色裡的名次不動（舊版的購買紀錄是用「這個顏色的第幾隻」記的）。
    mutating func addToDeck<G: RandomNumberGenerator>(_ ids: [String], using generator: inout G) {
        var seen = Set(order)
        let additions = ids.filter { EggColor.of(characterID: $0) != nil && seen.insert($0).inserted }
        guard !additions.isEmpty else { return }
        let owned = Set(ownedIDs)
        var updated = order + additions
        for color in EggColor.allCases {
            let open = updated.indices.filter { color.characterIDs.contains(updated[$0]) && !owned.contains(updated[$0]) }
            let shuffled = open.map { updated[$0] }.shuffled(using: &generator)
            for (index, id) in zip(open, shuffled) { updated[index] = id }
        }
        order = updated
    }

    /// Only records the hatch; callers decide when an egg is due.
    mutating func hatch(_ characterID: String) -> Bool {
        guard ownedIDs.contains(characterID) else { return false }
        return revealed.insert(characterID).inserted
    }

    func displayID(for characterID: String) -> String {
        if revealed.contains(characterID) { return characterID }
        return (EggColor.of(characterID: characterID) ?? .white).spriteID
    }

    /// The nickname once hatched; otherwise the species (or egg) name.
    func name(for characterID: String) -> String {
        if revealed.contains(characterID), let nickname = nicknames[characterID] { return nickname }
        return PetSprites.character(id: displayID(for: characterID)).name
    }

    /// Blank, or the species name itself, goes back to the default name.
    mutating func rename(_ characterID: String, to name: String) {
        guard revealed.contains(characterID) else { return }
        nicknames[characterID] = Self.nickname(from: name, for: characterID)
    }

    /// 使用者打的名字整理成暱稱；空白或跟原名一樣就是 nil，用原名。
    static func nickname(from name: String, for characterID: String) -> String? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
        return trimmed.isEmpty || trimmed == PetSprites.character(id: characterID).name ? nil : trimmed
    }

    // Preserve data from the earlier single-color development build as well.
    private enum CodingKeys: String, CodingKey {
        case order, freeIDs, legacyIDs, paidEggs, purchasedIDs, friendEggIDs, levelEggIDs, revealed, nicknames, displayOrder, freeCount, legacyCount, paidSlots
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        order = try data.decode([String].self, forKey: .order)
        revealed = try data.decode(Set<String>.self, forKey: .revealed)
        purchasedIDs = try data.decodeIfPresent(Set<String>.self, forKey: .purchasedIDs) ?? []
        friendEggIDs = try data.decodeIfPresent([String].self, forKey: .friendEggIDs) ?? []
        levelEggIDs = try data.decodeIfPresent([String].self, forKey: .levelEggIDs) ?? []
        nicknames = try data.decodeIfPresent([String: String].self, forKey: .nicknames) ?? [:]
        legacyDisplayOrder = try data.decodeIfPresent([String].self, forKey: .displayOrder) ?? []
        if let free = try data.decodeIfPresent([String].self, forKey: .freeIDs) {
            freeIDs = free
            legacyIDs = try data.decode(Set<String>.self, forKey: .legacyIDs)
            paidEggs = try data.decode(Set<EggSlot>.self, forKey: .paidEggs)
        } else {
            freeIDs = Array(order.prefix(try data.decode(Int.self, forKey: .freeCount)))
            legacyIDs = Set(order.prefix(try data.decode(Int.self, forKey: .legacyCount)))
            let indices = try data.decode(Set<Int>.self, forKey: .paidSlots)
            paidEggs = Set(EggSlot.all.filter { slot in
                guard let id = characterID(for: slot), let index = order.firstIndex(of: id) else { return false }
                return indices.contains(index)
            })
        }
    }

    func encode(to encoder: Encoder) throws {
        var data = encoder.container(keyedBy: CodingKeys.self)
        try data.encode(order, forKey: .order)
        try data.encode(freeIDs, forKey: .freeIDs)
        try data.encode(legacyIDs, forKey: .legacyIDs)
        try data.encode(paidEggs, forKey: .paidEggs)
        try data.encode(purchasedIDs, forKey: .purchasedIDs)
        if !friendEggIDs.isEmpty { try data.encode(friendEggIDs, forKey: .friendEggIDs) }
        if !levelEggIDs.isEmpty { try data.encode(levelEggIDs, forKey: .levelEggIDs) }
        try data.encode(revealed, forKey: .revealed)
        if !nicknames.isEmpty { try data.encode(nicknames, forKey: .nicknames) }
        if !legacyDisplayOrder.isEmpty { try data.encode(legacyDisplayOrder, forKey: .displayOrder) }
    }
}
