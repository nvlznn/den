import Foundation
import Testing
@testable import Den

@MainActor
struct StatsFormatTests {
    private let date = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 15)) ?? .now

    /// 中文的日曆格子只寫數字，不寫「15日」；用自己數字的語言照用。
    @Test(arguments: [("en_US", "15"), ("zh_Hant_TW", "15"), ("ja_JP", "15"), ("ar_EG", "١٥")])
    func dayCellsAreJustTheNumber(locale: String, expected: String) {
        #expect(StatsFormat.cellLabel(date, period: .day, locale: Locale(identifier: locale)) == expected)
    }

    @Test func weekAndMonthCellsNameTheMonth() {
        let chinese = Locale(identifier: "zh_Hant_TW")
        #expect(StatsFormat.cellLabel(date, period: .week, locale: chinese) == "10/15")
        #expect(StatsFormat.cellLabel(date, period: .month, locale: chinese) == "10月")
        #expect(StatsFormat.cellLabel(date, period: .month, locale: Locale(identifier: "en_US")) == "Oct")
    }
}
