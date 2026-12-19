#if DEBUG
import Foundation
import SwiftData

/// App Store 截圖用的示範模式：用 `-screenshotDemo` 啟動才會開，只在 Debug build 存在。
///
/// 資料庫在記憶體裡、不連 iCloud；朋友和房間是假資料，不碰 CloudKit。關掉 app 就消失。
@MainActor
enum ScreenshotDemo {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-screenshotDemo") }

    /// 跳過新手導覽、評分視窗、紅點和各種一次性的提示；用正計時，開始專注時不會跳通知權限。
    static func prepareDefaults() {
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: "onboardingGuidePending")
        SharedLevelNotice.markDone(defaults: defaults)
        for moment in [FocusController.ReviewMoment.welcome, .hatch, .levelUp] { defaults.set(true, forKey: moment.rawValue) }
        defaults.set(TimerMode.unlimitedMinutes, forKey: "focusMinutes")
        defaults.set("raymii", forKey: "characterID")
        defaults.set(LiveActivityAppearance.glass, forKey: LiveActivityAppearance.key)
        // 免費蛋的門檻都算看過：截圖上不要有紅點。
        defaults.set(Int.max, forKey: "seenFriendEggs")
        defaults.set(Int.max, forKey: "seenLevelEggs")
    }

    static let tags = ["Study", "Reading", "Deep Work", "Writing", "Languages", "Creative"]

    /// 最近 70 天的紀錄（每天 0–3 段、20–90 分鐘），加上已經孵出來的幾隻角色。
    static func seed(_ context: ModelContext) {
        let tagModels = tags.enumerated().map { FocusTag(name: $1, order: $0) }
        tagModels.forEach(context.insert)

        var random = DemoRandom(seed: 7)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let characters = ["raymii", "fangfang", "chikko", "mochi", "poopy", "pingu"]
        for dayOffset in 0..<70 {
            guard let day = calendar.date(byAdding: .day, value: -dayOffset, to: today) else { continue }
            let count = dayOffset == 0 ? 2 : Int(random.next() % 4)
            var hour = 8 + Int(random.next() % 3)
            for _ in 0..<count {
                let minutes = 20 + Int(random.next() % 71)
                guard let start = calendar.date(byAdding: .minute, value: hour * 60 + Int(random.next() % 40), to: day) else { continue }
                let end = start.addingTimeInterval(TimeInterval(minutes * 60))
                guard end < .now else { continue }
                // 標籤比例不平均，圓餅圖才好看：Study 最多。
                let weights = [0, 0, 0, 1, 1, 2, 2, 3, 4, 5]
                let tag = tagModels[weights[Int(random.next() % UInt64(weights.count))]]
                let character = characters[Int(random.next() % UInt64(characters.count))]
                context.insert(FocusSession(startedAt: start, endedAt: end, tag: tag, characterID: character))
                hour += 2 + Int(random.next() % 3)
            }
        }

        // 已經擁有並孵化的角色；還有一顆沒孵的黑蛋。
        var collection = CharacterCollection(legacyIDs: characters + ["bun"], shuffledIDs: PetSprites.characters.map(\.id))
        for id in characters { _ = collection.hatch(id) }
        context.insert(CharacterLibrary(collection: collection))
        try? context.save()
    }

    static func startSocial(_ social: SocialStore, rooms: RoomStore) {
        func person(_ id: String, _ handle: String, _ name: String, _ character: String, today: Double, week: Double, level: Int) -> FriendProfile {
            FriendProfile(
                id: id, handle: handle, displayName: name, characterID: character,
                stats: PublicStats(todaySeconds: today * 3600, todayEnds: .distantFuture, weekSeconds: week * 3600,
                                   weekEnds: .distantFuture, level: level, monthSeconds: week * 4 * 3600, monthEnds: .distantFuture)
            )
        }
        let me = person("preview0", "ino", "Ino", "raymii", today: 2.4, week: 14, level: 19)
        let friends = [
            person("f1", "amy_lin", "Amy", "pingu", today: 3.8, week: 21, level: 24),
            person("f2", "kevin", "Kevin", "chikko", today: 2.5, week: 12, level: 9),
            person("f3", "study_bot", "Study Bot", "poopy", today: 6.1, week: 30, level: 41),
            person("f4", "mei", "小美", "fluff", today: 1.2, week: 8, level: 6),
            person("f5", "jason_wu", "Jason", "nova", today: 4.4, week: 18, level: 15),
            person("f6", "yuki", "Yuki", "mushii", today: 0.7, week: 5, level: 3),
        ]
        // 不放邀請：截圖的分頁上不要有紅色數字。
        social.startPreview(me: me, friends: friends, requests: [])
        rooms.startPreview()
    }
}

/// 固定種子的亂數，每次截圖的資料都一樣。
private struct DemoRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
#endif
