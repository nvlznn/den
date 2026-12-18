import Testing
import UIKit
@testable import Den

/// 分享圖片每一種都畫得出來，而且是 1080 × 1920（9:16）。
@MainActor
struct ShareCardTests {
    private let character = PetSprites.character(id: "mochi")
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func focus(_ period: StatsPeriod, isCurrent: Bool = true, sessions: Int = 6,
                       name: String = "Mochi", duration: TimeInterval = 15_900) -> ShareCard {
        .focus(duration: duration, sessions: sessions, character: character, characterName: name,
               range: StatsRange(period: period, containing: date), isCurrent: isCurrent)
    }

    /// 一般值和極端值（名字塞滿最寬的字、數字很大）。日、週、月的本期和過去都畫得出來。
    @Test(arguments: ["day", "week", "month", "pastDay", "pastWeek", "pastMonth", "hatch", "levelUp",
                      "focus-extreme", "hatch-extreme", "levelUp-extreme"])
    func everyCardIsA1080By1920Image(kind: String) throws {
        let longName = Extreme.text(CharacterCollection.maxNameLength)
        let cards: [String: ShareCard] = [
            "day": focus(.day),
            "week": focus(.week),
            "month": focus(.month),
            "pastDay": focus(.day, isCurrent: false),
            "pastWeek": focus(.week, isCurrent: false),
            "pastMonth": focus(.month, isCurrent: false),
            "hatch": .hatch(character: character, name: "Mochi", date: date),
            "levelUp": .levelUp(level: 12, character: character, totalFocus: 310_200, date: date),
            "focus-extreme": focus(.day, sessions: 120, name: longName, duration: Extreme.hugeSeconds),
            "hatch-extreme": .hatch(character: character, name: longName, date: date),
            "levelUp-extreme": .levelUp(level: 100_000, character: character, totalFocus: Extreme.hugeSeconds, date: date),
        ]
        let image = try #require(cards[kind]?.image())
        try image.saveScreenshot(named: "share-\(kind)")
        #expect(image.size.width * image.scale == 1080)
        #expect(image.size.height * image.scale == 1920)
    }

    /// 本期寫 Today / This Week / This Month，過去的寫 Day / Week / Month；底部是那段期間。
    @Test(arguments: [(StatsPeriod.day, "Today", "Day"), (.week, "This Week", "Week"), (.month, "This Month", "Month")])
    func focusCardNamesItsPeriod(period: StatsPeriod, current: String.LocalizationValue, past: String.LocalizationValue) {
        let range = StatsRange(period: period, containing: date)
        let currentCard = ShareCardImage.Content(focus(period))
        let pastCard = ShareCardImage.Content(focus(period, isCurrent: false))
        #expect(currentCard.label == String(localized: current))
        #expect(pastCard.label == String(localized: past))
        #expect(currentCard.footer == StatsFormat.rangeTitle(range))
        #expect(pastCard.footer == StatsFormat.rangeTitle(range))
    }

    /// 角色真的畫在 LCD 上：換一隻角色，圖就不一樣。
    @Test func theCharacterIsDrawn() throws {
        func png(_ id: String) throws -> Data {
            let character = PetSprites.character(id: id)
            let card = ShareCard.hatch(character: character, name: "Pal", date: date)
            return try #require(card.image()?.pngData())
        }
        #expect(try png("mochi") != png("pingu"))
    }

    /// 孵化優先（孵化也算升級），名字用畫面上目前的；只升級就用升級那張，都沒有就不能分享。
    @Test func celebrationPicksItsCard() {
        func card(levelAfter: Int, didHatch: Bool) -> ShareCard? {
            let celebration = Celebration(characterID: "mochi", duration: 1800, levelBefore: 1, levelAfter: levelAfter,
                                          characterName: "Mochi", totalFocus: 9000, didHatch: didHatch)
            return ShareCard(celebration: celebration, name: "Pal", character: character, day: date)
        }
        #expect(card(levelAfter: 2, didHatch: true) == .hatch(character: character, name: "Pal", date: date))
        #expect(card(levelAfter: 2, didHatch: false) == .levelUp(level: 2, character: character, totalFocus: 9000, date: date))
        #expect(card(levelAfter: 1, didHatch: false) == nil)
    }
}
