import Foundation

/// 從這台的紀錄算出要公開給朋友的數字與角色。
@MainActor
enum SocialSnapshot {
    static func stats(sessions: [FocusSession], boundary: DayBoundary, now: Date = .now) -> PublicStats {
        PublicStats.make(
            items: sessions.map { PublicStats.Item(startedAt: $0.startedAt, duration: $0.duration, isManual: $0.isManual) },
            boundary: boundary,
            now: now
        )
    }

    /// 朋友看到的是目前選的角色；還沒孵化就是蛋。跟 Widget 一樣的算法。
    static func characterID(libraries: [CharacterLibrary], selected: String) -> String {
        libraries.first?.collection.displayID(for: PetSprites.character(id: selected).id) ?? "egg"
    }
}
