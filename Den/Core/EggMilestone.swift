/// 免費蛋的兩條路：朋友數和等級。每過一個門檻可以領一顆，每個門檻只能領一次。
enum EggMilestone: Sendable, CaseIterable {
    case friends, level

    /// 前面幾個門檻寫死，之後照最後的間隔一直加下去。
    private var firstGoals: [Int] {
        switch self {
        case .friends: [2, 5, 15, 20]
        case .level: [1, 5, 15, 30, 50]
        }
    }

    private var step: Int {
        switch self {
        case .friends: 5
        case .level: 25
        }
    }

    /// 第 `index` 個門檻（從 0 開始）。
    func goal(_ index: Int) -> Int {
        let fixed = firstGoals
        guard index >= fixed.count, let last = fixed.last else { return fixed[max(0, index)] }
        return last + (index - fixed.count + 1) * step
    }

    /// `value` 過了幾個門檻。
    func reached(at value: Int) -> Int {
        var count = 0
        while goal(count) <= value { count += 1 }
        return count
    }
}
