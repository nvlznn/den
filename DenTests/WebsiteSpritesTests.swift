import Foundation
import Testing
@testable import Den

/// 網站的角色圖（website/assets/sprites.js）跟 app 的 PetSprites 一樣。改了角色就跑 `scripts/website-sprites` 更新。
/// Mac 上的 app 有沙盒，讀不到 repo 裡的檔案。
@Suite(.enabled(if: !ProcessInfo.processInfo.isiOSAppOnMac))
struct WebsiteSpritesTests {
    private struct Sprite: Encodable {
        let name: String
        let idle: [String]
        let blink: [String]
        let happy: [String]
    }

    private static var file: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("website/assets/sprites.js")
    }

    /// 照 app 選角色的順序；網站的輪播和角色牆都照這個順序。
    private static func script() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let entries = try PetSprites.characters.map { character in
            let sprite = Sprite(name: character.name, idle: character.idle, blink: character.blink, happy: character.happy)
            let json = String(decoding: try encoder.encode(sprite), as: UTF8.self)
            return "  \"\(character.id)\": \(json.replacingOccurrences(of: "\n", with: "\n  "))"
        }
        return "// 由 DenTests/WebsiteSpritesTests.swift 從 Den/Pet/PetSprites.swift 產生，不要手改：跑 scripts/website-sprites。\n"
            + "window.DEN_SPRITES = {\n" + entries.joined(separator: ",\n") + "\n};\n"
    }

    @Test func websiteShowsEveryCharacterAsInTheApp() throws {
        let expected = try Self.script()
        if ProcessInfo.processInfo.environment["DEN_UPDATE_WEBSITE"] == "1" {
            try expected.write(to: Self.file, atomically: true, encoding: .utf8)
        }
        let actual = try String(contentsOf: Self.file, encoding: .utf8)
        #expect(actual == expected, "website/assets/sprites.js is out of date: run scripts/website-sprites")
    }
}
