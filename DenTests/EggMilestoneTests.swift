import Testing
@testable import Den

struct EggMilestoneTests {
    @Test func friendGoals() {
        #expect((0..<7).map(EggMilestone.friends.goal) == [2, 5, 15, 20, 25, 30, 35])
    }

    @Test func levelGoals() {
        #expect((0..<8).map(EggMilestone.level.goal) == [1, 5, 15, 30, 50, 75, 100, 125])
    }

    @Test func reachedCountsEveryGoalAtOrBelow() {
        #expect(EggMilestone.friends.reached(at: 0) == 0)
        #expect(EggMilestone.friends.reached(at: 1) == 0)
        #expect(EggMilestone.friends.reached(at: 2) == 1)
        #expect(EggMilestone.friends.reached(at: 14) == 2)
        #expect(EggMilestone.friends.reached(at: 26) == 5)
        #expect(EggMilestone.level.reached(at: 0) == 0)
        #expect(EggMilestone.level.reached(at: 1) == 1)
        #expect(EggMilestone.level.reached(at: 74) == 5)
        #expect(EggMilestone.level.reached(at: 125) == 8)
    }
}
