import SwiftData
import SwiftUI

/// 有新的免費蛋可以領、還沒打開 Add Egg 看過：Character 和 Add New Egg 顯示紅點。
/// 打開一次就算看過，有沒有領都一樣。看過的門檻數只記在這台裝置。
@MainActor
struct FreeEggBadge: DynamicProperty {
    @AppStorage("seenFriendEggs") private var seenFriends = 0
    @AppStorage("seenLevelEggs") private var seenLevel = 0
    @Environment(SocialStore.self) private var social
    @Query private var sessions: [FocusSession]

    /// 沒建社交檔案就是 0 個朋友。
    func value(for milestone: EggMilestone) -> Int {
        switch milestone {
        case .friends: social.friends.count
        case .level: Level(sessions: sessions).number
        }
    }

    func isShowing(for collection: CharacterCollection) -> Bool {
        EggMilestone.allCases.contains { collection.hasNewEggs($0, at: value(for: $0), seen: seen($0)) }
    }

    /// 現在達成的門檻都算看過。朋友變少不會倒退，加回來也不會再亮。
    func markSeen() {
        seenFriends = max(seenFriends, EggMilestone.friends.reached(at: value(for: .friends)))
        seenLevel = max(seenLevel, EggMilestone.level.reached(at: value(for: .level)))
    }

    /// 給 `.task(id:)` 用：朋友晚一點才載入時，看過的數目要跟著更新。
    var values: [Int] { EggMilestone.allCases.map(value(for:)) }

    private func seen(_ milestone: EggMilestone) -> Int {
        switch milestone {
        case .friends: seenFriends
        case .level: seenLevel
        }
    }
}

/// 紅點本身；讀螢幕的人聽到的是「免費的蛋」。
struct FreeEggDot: View {
    var body: some View {
        Circle()
            .fill(.red)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    static var accessibilityValue: String { String(localized: "Free Eggs") }
}
