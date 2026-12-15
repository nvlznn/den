import Foundation
import Testing
@testable import Den

/// 角色、蛋、房間動作與 LCD 疊圖。
struct SpriteTests {
    private static let allSprites = PetSprites.characters + [PetSprites.whiteEgg, PetSprites.blackEgg]

    private func isValid(_ sprite: [String], width: Int = PetSprites.size) -> Bool {
        !sprite.isEmpty && sprite.allSatisfy { $0.count == width && $0.allSatisfy { $0 == "#" || $0 == "." } }
    }

    private func litCount(_ sprite: [String]) -> Int {
        sprite.joined().filter { $0 == "#" }.count
    }

    // MARK: - 蛋與角色

    @Test func everyCharacterHatchesFromExactlyOneEggColor() {
        let ids = PetSprites.characters.map(\.id)
        for id in ids {
            #expect(EggColor.allCases.filter { $0.characterIDs.contains(id) }.count == 1, "\(id)")
        }
        // 蛋裡的每一隻都是真的角色，不多不少。
        let inEggs = EggColor.allCases.flatMap(\.characterIDs)
        #expect(Set(inEggs) == Set(ids))
        #expect(inEggs.count == Set(inEggs).count)
    }

    @Test func eggSpritesAreValid() {
        for egg in [PetSprites.whiteEgg, PetSprites.blackEgg] {
            #expect(egg.isEgg)
            for sprite in [egg.idle, egg.blink, egg.sleep, egg.happy] {
                #expect(isValid(sprite) && sprite.count == PetSprites.size, "\(egg.id)")
            }
        }
        for color in EggColor.allCases {
            #expect(PetSprites.character(id: color.spriteID).isEgg)
        }
        let anyEgg = PetSprites.characters.contains { $0.isEgg }
        #expect(!anyEgg)
    }

    @Test func characterNamesAreUniqueAndPresent() {
        let names = PetSprites.characters.map(\.name)
        #expect(names.allSatisfy { !$0.isEmpty })
        #expect(Set(names).count == names.count)
    }

    // MARK: - 房間裡的動作

    @Test(arguments: allSprites)
    func walkAndRestKeepTheSpriteShape(character: PetCharacter) {
        // 寬度跟角色自己的圖一樣（大部分 16，Chikko 18）。
        let width = character.idle.first?.count ?? PetSprites.size
        for frames in [RoomSprites.walk(character), RoomSprites.rest(character)] {
            #expect(frames.count == 2)
            for frame in frames {
                #expect(isValid(frame, width: width), "\(character.id)")
                #expect(frame.count == character.idle.count, "\(character.id)")
            }
        }
        // 走路一定看得出在動；坐下不會多出亮點。
        let walk = RoomSprites.walk(character)
        #expect(walk[0] != walk[1], "\(character.id)")
        #expect(litCount(RoomSprites.rest(character)[0]) <= litCount(character.idle), "\(character.id)")
    }

    @Test func legsAreFoundOnlyForTwoSmallFeet() {
        let legged = [
            "................",
            "....########....",
            "....#......#....",
            "....########....",
            ".....#....#.....",
            ".....#....#.....",
        ]
        let legs = RoomSprites.legs(of: legged)
        #expect(legs == RoomSprites.Legs(rows: 4...5, columns: [5...5, 10...10]))

        let blob = ["................", "....########....", "....########...."]
        #expect(RoomSprites.legs(of: blob) == nil)
        #expect(RoomSprites.legs(of: ["................"]) == nil)
    }

    @Test func dotsGrowEveryHalfSecond() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        #expect(RoomSprites.dots(at: start) == ["#"])
        #expect(RoomSprites.dots(at: start.addingTimeInterval(0.5)) == ["#.#"])
        #expect(RoomSprites.dots(at: start.addingTimeInterval(1.0)) == ["#.#.#"])
        #expect(RoomSprites.dots(at: start.addingTimeInterval(1.5)) == ["#"])
    }

    @Test func topRowIsFirstLitRow() {
        #expect(RoomSprites.topRow(of: ["....", "..#.", "####"]) == 1)
        #expect(RoomSprites.topRow(of: ["....", "...."]) == 0)
    }

    // MARK: - 名字小字

    @Test func pixelTextLaysOutGlyphs() {
        let text = PixelText.render("ab_1", maxCharacters: 10)
        #expect(text.count == PixelText.height)
        // 4 個字各 3 格寬，中間空 3 格。
        #expect(text.allSatisfy { $0.count == 4 * 3 + 3 })
        #expect(text == PixelText.render("AB_1", maxCharacters: 10))
    }

    @Test func pixelTextDropsUnknownCharactersAndTruncates() {
        #expect(PixelText.render("a!b", maxCharacters: 10) == PixelText.render("ab", maxCharacters: 10))
        #expect(PixelText.render("", maxCharacters: 10).isEmpty)
        #expect(PixelText.render("!!", maxCharacters: 10).isEmpty)
        // 超過就留前面幾個，最後一個換成「.」。
        let cut = PixelText.render("abcdef", maxCharacters: 4)
        #expect(cut == PixelText.render("abc.", maxCharacters: 4))
        #expect(cut.allSatisfy { $0.count == 4 * 3 + 3 })
    }

    // MARK: - LCD 疊圖

    @Test func stampClipsAtTheEdges() {
        var grid = PixelGrid(columns: 4, rows: 3)
        grid.stamp(["###", "###"], at: PixelPoint(x: 2, y: 2))
        #expect(grid[2, 2] && grid[3, 2])
        #expect(!grid[1, 2] && !grid[0, 0])
        grid.stamp(["#"], at: PixelPoint(x: -5, y: -5))
        #expect(!grid[0, 0])
    }

    @Test func frontCharacterHidesTheOneBehind() {
        var grid = PixelGrid(columns: 5, rows: 5)
        grid.stamp(Array(repeating: "#####", count: 5), at: PixelPoint(x: 0, y: 0))
        let ring = ["#####", "#...#", "#...#", "#...#", "#####"]
        grid.stampOpaque(ring, at: PixelPoint(x: 0, y: 0))
        // 空心的內部也擋住後面，所以是暗的；線條本身是亮的。
        #expect(!grid[2, 2] && !grid[1, 1] && !grid[3, 3])
        #expect(grid[0, 0] && grid[4, 4] && grid[2, 0])
    }

    @Test func bodyIncludesEnclosedInsideButNotOutside() {
        let cup = ["#...#", "#...#", "#####"]
        // 上面開口，裡面填得到，所以不算身體。
        #expect(Set(PixelGrid.body(of: cup)).count == litCount(cup))
        let ring = ["###", "#.#", "###"]
        #expect(Set(PixelGrid.body(of: ring)).count == 9)
        #expect(PixelGrid.body(of: []).isEmpty)
    }
}
