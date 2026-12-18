import Testing
import UIKit
@testable import Den

/// 分享圖片三種都畫得出來，而且是 1080 × 1920（9:16）。
@MainActor
struct ShareCardTests {
    private let character = PetSprites.character(id: "mochi")
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    /// 一般值和極端值（名字塞滿最寬的字、數字很大）。
    @Test(arguments: ["today", "hatch", "levelUp", "today-extreme", "hatch-extreme", "levelUp-extreme"])
    func everyCardIsA1080By1920Image(kind: String) throws {
        let longName = Extreme.text(CharacterCollection.maxNameLength)
        let cards: [String: ShareCard] = [
            "today": .today(duration: 15_900, sessions: 6, character: character, characterName: "Mochi", date: date),
            "hatch": .hatch(character: character, name: "Mochi", date: date),
            "levelUp": .levelUp(level: 12, character: character, totalFocus: 310_200, date: date),
            "today-extreme": .today(duration: 86_340, sessions: 120, character: character, characterName: longName, date: date),
            "hatch-extreme": .hatch(character: character, name: longName, date: date),
            "levelUp-extreme": .levelUp(level: 100_000, character: character, totalFocus: Extreme.hugeSeconds, date: date),
        ]
        let image = try #require(cards[kind]?.image())
        try image.saveScreenshot(named: "share-\(kind)")
        #expect(image.size.width * image.scale == 1080)
        #expect(image.size.height * image.scale == 1920)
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
