extension Level {
    /// 玩家的等級只算真的計時的紀錄，手動補的不算。
    init(sessions: [FocusSession]) {
        self.init(totalSeconds: Level.totalSeconds(in: sessions, isManual: \.isManual, duration: \.duration))
    }
}
