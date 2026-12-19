import Foundation
import Testing
@testable import Den

/// 網站（website/assets/sprites.js）和 App Store 宣傳圖（previews/app-store/source/sprites.json）用的角色圖跟 app 的 PetSprites 一樣。
/// 改了角色就跑 `scripts/sprite-snapshots` 更新。Mac 上的 app 有沙盒，讀不到 repo 裡的檔案。
@Suite(.enabled(if: !ProcessInfo.processInfo.isiOSAppOnMac))
struct SpriteSnapshotsTests {
    private struct Sprite: Encodable {
        let name: String
        let idle: [String]
        let blink: [String]
        let happy: [String]
    }

    private struct PreviewSprite: Encodable {
        let id: String
        let name: String
        let idle: [String]
        let happy: [String]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// 照 app 選角色的順序；網站的輪播和角色牆都照這個順序。
    private static func websiteScript() throws -> String {
        let entries = try PetSprites.characters.map { character in
            let sprite = Sprite(name: character.name, idle: character.idle, blink: character.blink, happy: character.happy)
            let json = String(decoding: try encoder.encode(sprite), as: UTF8.self)
            return "  \"\(character.id)\": \(json.replacingOccurrences(of: "\n", with: "\n  "))"
        }
        return "// 由 DenTests/SpriteSnapshotsTests.swift 從 Den/Pet/PetSprites.swift 產生，不要手改：跑 scripts/sprite-snapshots。\n"
            + "window.DEN_SPRITES = {\n" + entries.joined(separator: ",\n") + "\n};\n"
    }

    /// 角色照 app 的順序，最後是兩顆蛋。
    private static func previewJSON() throws -> String {
        let all = PetSprites.characters + [PetSprites.whiteEgg, PetSprites.blackEgg]
        let sprites = all.map { PreviewSprite(id: $0.id, name: $0.name, idle: $0.idle, happy: $0.happy) }
        return String(decoding: try encoder.encode(sprites), as: UTF8.self) + "\n"
    }

    private static func check(_ expected: String, at path: String) throws {
        let file = root.appendingPathComponent(path)
        if ProcessInfo.processInfo.environment["DEN_UPDATE_SPRITES"] == "1" {
            try expected.write(to: file, atomically: true, encoding: .utf8)
        }
        let actual = try String(contentsOf: file, encoding: .utf8)
        #expect(actual == expected, "\(path) is out of date: run scripts/sprite-snapshots")
    }

    @Test func websiteShowsEveryCharacterAsInTheApp() throws {
        try Self.check(try Self.websiteScript(), at: "website/assets/sprites.js")
    }

    @Test func appStorePicturesShowEveryCharacterAndEggAsInTheApp() throws {
        try Self.check(try Self.previewJSON(), at: "previews/app-store/source/sprites.json")
    }
}
