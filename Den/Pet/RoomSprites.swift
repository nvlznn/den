import Foundation

/// 房間 LCD 用的新動作：走路、坐下休息（暫停時），以及頭上的「…」和寫 ID 的小字。
///
/// 從每隻角色現有的影格變出來，不另外存一套圖：
/// - 有腳的：走路時左右腳輪流抬起一格；坐下時腳收起來、身體往下坐。
/// - 沒有腳的：走路時一壓一彈；坐下時身體壓扁一格。
/// 有沒有腳從待機圖判斷（見 `legs(of:)`），新角色不用另外設定。
/// - 蛋：走路時上半部左右搖晃著滾；休息時往下沉一格。
enum RoomSprites {
    struct Legs: Equatable {
        /// 腳佔的兩列（最底下兩列）。
        var rows: ClosedRange<Int>
        /// 左腳、右腳各在哪幾欄。
        var columns: [ClosedRange<Int>]
    }

    /// 最底下兩列都剛好是兩段、每段不超過 3 格寬、位置對得上，就是兩隻腳。
    static func legs(of sprite: [String]) -> Legs? {
        guard let bottom = sprite.lastIndex(where: { $0.contains("#") }), bottom >= 1 else { return nil }
        func runs(_ line: String) -> [ClosedRange<Int>] {
            var result: [ClosedRange<Int>] = []
            var start: Int?
            for (index, character) in line.enumerated() {
                if character == "#" { start = start ?? index } else if let s = start { result.append(s...(index - 1)); start = nil }
            }
            if let start { result.append(start...(line.count - 1)) }
            return result
        }
        let lower = runs(sprite[bottom]), upper = runs(sprite[bottom - 1])
        guard lower.count == 2, upper.count == 2,
              lower.allSatisfy({ $0.count <= 3 }), upper.allSatisfy({ $0.count <= 3 }),
              zip(lower, upper).allSatisfy({ $0.overlaps($1) }) else { return nil }
        return Legs(rows: (bottom - 1)...bottom, columns: lower)
    }

    /// 走路的兩格，交替播放。
    static func walk(_ character: PetCharacter) -> [[String]] {
        if character.isEgg {
            return [shear(character.idle, by: -1), shear(character.idle, by: 1)]
        }
        if let legs = legs(of: character.idle) {
            // 抬起的那隻腳只剩上面一格。
            return [clear(character.idle, row: legs.rows.upperBound, columns: legs.columns[1]),
                    clear(character.idle, row: legs.rows.upperBound, columns: legs.columns[0])]
        }
        return [character.idle, squash(character.idle)]
    }

    /// 坐著休息的兩格（第二格眨眼），頭上另外疊「…」。
    static func rest(_ character: PetCharacter) -> [[String]] {
        if character.isEgg {
            return [shiftDown(character.idle, by: 1), shiftDown(character.blink, by: 1)]
        }
        if let legs = legs(of: character.idle) {
            return [sit(character.idle, legs: legs.rows), sit(character.blink, legs: legs.rows)]
        }
        return [squash(character.idle), squash(character.blink)]
    }

    /// 頭上的「…」：一點一點冒出來，每 0.5 秒多一點。
    static func dots(at date: Date) -> [String] {
        let count = Int((date.timeIntervalSinceReferenceDate / 0.5).rounded(.down)) % 3 + 1
        return [(0..<count).map { _ in "#" }.joined(separator: ".")]
    }

    /// 最上面一列有亮的是第幾列（「…」畫在它上面）。
    static func topRow(of sprite: [String]) -> Int {
        sprite.firstIndex { $0.contains("#") } ?? 0
    }

    // MARK: 變形

    private static func clear(_ sprite: [String], row: Int, columns: ClosedRange<Int>) -> [String] {
        var lines = sprite.map(Array.init)
        guard lines.indices.contains(row) else { return sprite }
        for column in columns where lines[row].indices.contains(column) { lines[row][column] = "." }
        return lines.map { String($0) }
    }

    /// 拿掉腳，身體往下坐到原本腳底的位置。
    private static func sit(_ sprite: [String], legs: ClosedRange<Int>) -> [String] {
        guard legs.upperBound < sprite.count else { return sprite }
        var lines = sprite
        lines.removeSubrange(legs)
        let blank = String(repeating: ".", count: sprite.first?.count ?? 16)
        return Array(repeating: blank, count: legs.count) + lines
    }

    /// 身體中間少一列，底部不動，看起來被壓扁。
    private static func squash(_ sprite: [String]) -> [String] {
        let lit = sprite.indices.filter { sprite[$0].contains("#") }
        guard let top = lit.first, let bottom = lit.last, bottom - top > 4 else { return sprite }
        var lines = sprite
        lines.remove(at: (top + bottom) / 2)
        let blank = String(repeating: ".", count: sprite.first?.count ?? 16)
        return [blank] + lines
    }

    private static func shiftDown(_ sprite: [String], by count: Int) -> [String] {
        let blank = String(repeating: ".", count: sprite.first?.count ?? 16)
        return Array(repeating: blank, count: count) + sprite.dropLast(count)
    }

    /// 上半部往左或往右偏一格，像在搖晃。
    private static func shear(_ sprite: [String], by offset: Int) -> [String] {
        let half = sprite.count / 2
        return sprite.enumerated().map { row, line in
            guard row < half else { return line }
            return offset < 0 ? String(line.dropFirst()) + "." : "." + String(line.dropLast())
        }
    }
}

/// 3×5 的小像素字，寫房間裡每個人的 ID。只有大寫字母、數字和底線（ID 只會用到這些）。
enum PixelText {
    static let height = 5

    private static let glyphs: [Character: [String]] = [
        "A": [".#.", "#.#", "###", "#.#", "#.#"], "B": ["##.", "#.#", "##.", "#.#", "##."],
        "C": [".##", "#..", "#..", "#..", ".##"], "D": ["##.", "#.#", "#.#", "#.#", "##."],
        "E": ["###", "#..", "##.", "#..", "###"], "F": ["###", "#..", "##.", "#..", "#.."],
        "G": [".##", "#..", "#.#", "#.#", ".##"], "H": ["#.#", "#.#", "###", "#.#", "#.#"],
        "I": ["###", ".#.", ".#.", ".#.", "###"], "J": ["..#", "..#", "..#", "#.#", ".#."],
        "K": ["#.#", "#.#", "##.", "#.#", "#.#"], "L": ["#..", "#..", "#..", "#..", "###"],
        "M": ["#.#", "###", "###", "#.#", "#.#"], "N": ["##.", "#.#", "#.#", "#.#", "#.#"],
        "O": [".#.", "#.#", "#.#", "#.#", ".#."], "P": ["##.", "#.#", "##.", "#..", "#.."],
        "Q": [".#.", "#.#", "#.#", "##.", ".##"], "R": ["##.", "#.#", "##.", "#.#", "#.#"],
        "S": [".##", "#..", ".#.", "..#", "##."], "T": ["###", ".#.", ".#.", ".#.", ".#."],
        "U": ["#.#", "#.#", "#.#", "#.#", "###"], "V": ["#.#", "#.#", "#.#", "#.#", ".#."],
        "W": ["#.#", "#.#", "###", "###", "#.#"], "X": ["#.#", "#.#", ".#.", "#.#", "#.#"],
        "Y": ["#.#", "#.#", ".#.", ".#.", ".#."], "Z": ["###", "..#", ".#.", "#..", "###"],
        "0": ["###", "#.#", "#.#", "#.#", "###"], "1": [".#.", "##.", ".#.", ".#.", "###"],
        "2": ["###", "..#", "###", "#..", "###"], "3": ["###", "..#", ".##", "..#", "###"],
        "4": ["#.#", "#.#", "###", "..#", "..#"], "5": ["###", "#..", "###", "..#", "###"],
        "6": ["###", "#..", "###", "#.#", "###"], "7": ["###", "..#", ".#.", ".#.", ".#."],
        "8": ["###", "#.#", "###", "#.#", "###"], "9": ["###", "#.#", "###", "..#", "###"],
        "_": ["...", "...", "...", "...", "###"], ".": ["...", "...", "...", "...", ".#."],
    ]

    /// 排成一張像素圖，字與字之間空一格。超過 `maxCharacters` 就截短，最後一個字換成「.」。
    static func render(_ text: String, maxCharacters: Int) -> [String] {
        var characters = Array(text.uppercased()).filter { glyphs[$0] != nil }
        if characters.count > maxCharacters {
            characters = Array(characters.prefix(maxCharacters - 1)) + ["."]
        }
        let shapes = characters.compactMap { glyphs[$0] }
        guard !shapes.isEmpty else { return [] }
        return (0..<height).map { row in shapes.map { $0[row] }.joined(separator: ".") }
    }
}
