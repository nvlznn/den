import Foundation
import Testing
@testable import Den

struct FocusStatsTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        calendar.firstWeekday = 1 // 週日開始
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func item(_ start: Date, minutes: Double, tag: String) -> FocusStats.Item {
        FocusStats.Item(startedAt: start, duration: minutes * 60, tagName: tag)
    }

    /// 參考截圖的那一週：週日 5:25、週二 1:06，今天是週二。
    private var weekItems: [FocusStats.Item] {
        [
            item(date(10, 4, 13, 0), minutes: 200, tag: "Kill Debts"),
            item(date(10, 4, 13, 30), minutes: 125, tag: "Kill Debts"),
            item(date(10, 6, 10, 31), minutes: 28, tag: "Kill Debts"),
            item(date(10, 6, 11, 33), minutes: 38, tag: "Tech"),
            item(date(10, 12, 9), minutes: 600, tag: "Tech"), // 下一週，不算
        ]
    }

    /// Statistics 只有選今天時才能分享。
    @Test func onlyTodaysDayRangeIsToday() {
        let now = date(10, 6, 15)
        #expect(StatsRange(period: .day, containing: now, calendar: calendar).isToday(now: now, calendar: calendar))
        #expect(!StatsRange(period: .day, containing: date(10, 5, 15), calendar: calendar).isToday(now: now, calendar: calendar))
        #expect(!StatsRange(period: .week, containing: now, calendar: calendar).isToday(now: now, calendar: calendar))
        #expect(!StatsRange(period: .month, containing: now, calendar: calendar).isToday(now: now, calendar: calendar))
    }

    @Test func weekOverviewAndFocusDays() {
        let range = StatsRange(period: .week, containing: date(10, 6, 12), calendar: calendar)
        let stats = FocusStats(items: weekItems, range: range, now: date(10, 6, 20), calendar: calendar)

        #expect(stats.totalSessions == 4)
        #expect(stats.totalDuration == (200 + 125 + 28 + 38) * 60)
        #expect(stats.days.count == 7)
        #expect(stats.days.map { $0.duration / 60 } == [325, 0, 66, 0, 0, 0, 0])
        #expect(stats.focusDays == 2)
        #expect(stats.elapsedDays == 3) // 週日、週一、週二
        #expect(stats.dailyAverage == stats.totalDuration / 3)
        #expect(stats.perActiveDay == stats.totalDuration / 2)
        #expect(stats.bestDay == date(10, 4))
        #expect(stats.bestHour == 13)
        #expect(stats.buckets.count == 7)
    }

    @Test func tagBreakdownSortedByDuration() {
        let range = StatsRange(period: .week, containing: date(10, 6, 12), calendar: calendar)
        let stats = FocusStats(items: weekItems, range: range, now: date(10, 6, 20), calendar: calendar)

        #expect(stats.tags.map(\.name) == ["Kill Debts", "Tech"])
        #expect(stats.tags[0].count == 3)
        #expect(stats.tags[0].duration == 353 * 60)
        #expect(abs(stats.tags.map(\.fraction).reduce(0, +) - 1) < 0.000_001)
    }

    @Test func foldsSmallTagsIntoOther() throws {
        let items = (0..<10).map { item(date(10, 6, 9), minutes: Double(10 - $0), tag: "T\($0)") }
        let range = StatsRange(period: .day, containing: date(10, 6, 12), calendar: calendar)
        let folded = FocusStats(items: items, range: range, now: date(10, 6, 20), calendar: calendar).foldedTags(limit: 7)

        #expect(folded.count == 8)
        let other = try #require(folded.last)
        let expected: TimeInterval = (3 + 2 + 1) * 60
        #expect(other.name == "Other")
        #expect(other.count == 3)
        #expect(other.duration == expected)
    }

    @Test func dayHasHourlyBuckets() {
        let range = StatsRange(period: .day, containing: date(10, 6, 12), calendar: calendar)
        let stats = FocusStats(items: weekItems, range: range, now: date(10, 6, 20), calendar: calendar)
        #expect(stats.buckets.count == 24)
        #expect(stats.buckets[10].duration == 28 * 60)
        #expect(stats.buckets[11].duration == 38 * 60)
    }

    @Test func monthBuckets() {
        let month = StatsRange(period: .month, containing: date(10, 6), calendar: calendar)
        let monthStats = FocusStats(items: weekItems, range: month, now: date(10, 6, 20), calendar: calendar)
        #expect(monthStats.buckets.count == 31)
        #expect(monthStats.elapsedDays == 6)
        #expect(monthStats.totalSessions == 5)
    }

    // MARK: 熱力圖

    @Test func dayPageIsOneMonthOfDays() {
        let page = StatsPage(period: .day, containing: date(10, 6, 12), calendar: calendar)
        let cells = page.cells(items: weekItems, calendar: calendar)
        #expect(page.interval.start == date(10, 1))
        #expect(cells.count == 31)
        #expect(cells[3].duration == 325 * 60)
        #expect(cells[5].duration == 66 * 60)
        #expect(page.shifted(by: 1, calendar: calendar).interval.start == date(11, 1))
    }

    @Test func weekPageCoversThreeMonthsOfOverlappingWeeks() {
        let page = StatsPage(period: .week, containing: date(11, 20), calendar: calendar)
        let starts = page.cellStarts(calendar: calendar)
        #expect(page.interval.start == date(10, 1))
        #expect(page.interval.end == calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!)
        // 10/1 是週四，所以第一格是 9/27 那一週；12/27 那一週跨到明年也算。
        #expect(starts.first == date(9, 27))
        #expect(starts.last == date(12, 27))
        #expect(starts.count == 14)

        let cells = page.cells(items: weekItems, calendar: calendar)
        #expect(cells[1].duration == 391 * 60)
        #expect(cells[2].duration == 600 * 60)

        let next = page.shifted(by: 1, calendar: calendar)
        #expect(next.cellStarts(calendar: calendar).first == date(12, 27))
        #expect(page.shifted(by: -1, calendar: calendar).interval.start == date(7, 1))
    }

    @Test func monthPageIsOneYear() {
        let page = StatsPage(period: .month, containing: date(10, 6), calendar: calendar)
        let cells = page.cells(items: weekItems, calendar: calendar)
        #expect(cells.count == 12)
        #expect(cells[9].duration == weekItems.reduce(0) { $0 + $1.duration })
        #expect(page.latestCell(atOrBefore: date(10, 6, 20), calendar: calendar) == date(10, 1))
    }

    @Test func heatLevelsCompareWithThePeak() {
        #expect(StatsPage.heatLevel(0, peak: 100) == 0)
        #expect(StatsPage.heatLevel(1, peak: 100) == 1)
        #expect(StatsPage.heatLevel(25, peak: 100) == 1)
        #expect(StatsPage.heatLevel(26, peak: 100) == 2)
        #expect(StatsPage.heatLevel(75, peak: 100) == 3)
        #expect(StatsPage.heatLevel(100, peak: 100) == 4)
    }

    @Test func pastPeriodCountsEveryDay() {
        let lastWeek = StatsRange(period: .week, containing: date(10, 6), calendar: calendar).shifted(by: -1, calendar: calendar)
        let stats = FocusStats(items: weekItems, range: lastWeek, now: date(10, 6, 20), calendar: calendar)
        #expect(lastWeek.interval.start == date(9, 27))
        #expect(stats.elapsedDays == 7)
        #expect(stats.totalSessions == 0)
        #expect(stats.dailyAverage == 0)
        #expect(stats.bestDay == nil)
        #expect(stats.bestHour == nil)
    }
}
