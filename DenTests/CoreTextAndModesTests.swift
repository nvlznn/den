import Foundation
import Testing
@testable import Den

/// 一般格式在 LevelTests 的 DurationTextTests；這裡只補負數（時鐘往回調時可能出現）。
struct DurationTextEdgeTests {
    @Test func negativeDurationsShowZero() {
        #expect(DurationText.clock(-30) == "0:00")
        #expect(DurationText.hoursAndMinutes(-100) == DurationText.hoursAndMinutes(0))
        #expect(DurationText.spoken(-5) == DurationText.spoken(0))
    }
}

struct CountdownAlertTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func countdownAlertsAtPlannedEnd() {
        let session = ActiveSession(startedAt: start, mode: .countdown(planned: 1500))
        #expect(CountdownAlerts.alertDate(for: session, now: start, isOn: true) == start.addingTimeInterval(1500))
    }

    @Test func pausesPushTheAlertLater() {
        let session = ActiveSession(startedAt: start, mode: .countdown(planned: 1500), pausedTotal: 120)
        #expect(CountdownAlerts.alertDate(for: session, now: start, isOn: true) == start.addingTimeInterval(1620))
    }

    @Test func noAlertWhenPausedStopwatchOrOver() {
        #expect(CountdownAlerts.alertDate(for: nil, now: start, isOn: true) == nil)
        #expect(CountdownAlerts.alertDate(for: ActiveSession(startedAt: start, mode: .stopwatch), now: start, isOn: true) == nil)
        let paused = ActiveSession(startedAt: start, mode: .countdown(planned: 1500), pausedAt: start.addingTimeInterval(10))
        #expect(CountdownAlerts.alertDate(for: paused, now: start.addingTimeInterval(20), isOn: true) == nil)
        let running = ActiveSession(startedAt: start, mode: .countdown(planned: 1500))
        #expect(CountdownAlerts.alertDate(for: running, now: start.addingTimeInterval(1500), isOn: true) == nil)
    }
}

struct TimerModeTests {
    @Test func minutesMapToModes() {
        #expect(TimerMode(focusMinutes: TimerMode.unlimitedMinutes) == .stopwatch)
        #expect(TimerMode(focusMinutes: 25) == .countdown(planned: 1500))
        #expect(TimerMode(focusMinutes: TimerMode.debugThirtySeconds) == .countdown(planned: 30))
    }

    @Test func choicesStartWithStopwatchAndReachThreeHours() {
        let choices = TimerMode.focusMinuteChoices
        #expect(choices.first == TimerMode.unlimitedMinutes)
        #expect(choices.last == 180)
        #expect(choices.contains(5))
        #expect(Set(choices).count == choices.count)
    }

    @Test func modeSurvivesSaving() throws {
        for mode in [TimerMode.stopwatch, .countdown(planned: 2700)] {
            let data = try JSONEncoder().encode(mode)
            #expect(try JSONDecoder().decode(TimerMode.self, from: data) == mode)
        }
    }
}

struct CelebrationTests {
    @Test func levelUpIsDetected() {
        let up = Celebration(characterID: "mochi", duration: 3600, levelBefore: 2, levelAfter: 3, characterName: "Mochi", totalFocus: 3 * Level.secondsPerLevel)
        #expect(up.didLevelUp)
        #expect(up.message.contains("3"))
        let same = Celebration(characterID: "mochi", duration: 60, levelBefore: 2, levelAfter: 2, characterName: "Mochi", totalFocus: 2 * Level.secondsPerLevel)
        #expect(!same.didLevelUp)
        #expect(!same.message.isEmpty)
    }

    @Test func hatchMessageWinsOverLevelUp() {
        let hatch = Celebration(characterID: "mochi", duration: 3600, levelBefore: 0, levelAfter: 1, characterName: "Mochi", totalFocus: Level.secondsPerLevel, didHatch: true)
        let plainLevelUp = Celebration(characterID: "mochi", duration: 3600, levelBefore: 0, levelAfter: 1, characterName: "Mochi", totalFocus: Level.secondsPerLevel)
        #expect(hatch.didHatch)
        #expect(hatch.message != plainLevelUp.message)
    }
}
