import AppKit

// App Store 宣傳圖：swift previews/app-store/source/render.swift
// 每張 1206 × 2622 px（603 × 1311 pt，兩倍），RGB、不含 alpha。
// 放角色的位置都會用全部角色檢查一次：放不下、互相重疊、超出畫面或壓到標題，就停下來說是哪裡。

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let source = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let output = source.deletingLastPathComponent()

struct Sprite: Decodable {
    let id: String
    let name: String
    let idle: [String]
    let happy: [String]

    var columns: Int { (idle + happy).map(\.count).max() ?? 0 }
    var rows: Int { max(idle.count, happy.count) }
    var isEgg: Bool { id.hasPrefix("egg.") }
}

guard let spriteData = try? Data(contentsOf: source.appendingPathComponent("sprites.json")),
      let allSprites = try? JSONDecoder().decode([Sprite].self, from: spriteData) else {
    fail("source/sprites.json is missing or unreadable: run scripts/sprite-snapshots")
}
let spritesByID = Dictionary(uniqueKeysWithValues: allSprites.map { ($0.id, $0) })
let characters = allSprites.filter { !$0.isEgg }

func sprite(_ id: String) -> Sprite {
    guard let found = spritesByID[id] else { fail("no sprite “\(id)” in sprites.json") }
    return found
}

func screenshot(_ name: String) -> NSImage {
    guard let image = NSImage(contentsOf: source.appendingPathComponent(name + ".png")) else { fail("missing source/\(name).png") }
    return image
}

func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255,
            blue: CGFloat(value & 255) / 255, alpha: alpha)
}

let ink = hex(0x2F3A30), muted = hex(0x5F6B58), cream = hex(0xFBF8F1), lcd = hex(0xA6B58D), pixel = hex(0x1F271F)

struct Palette {
    let background: NSColor
    let shape: NSColor
}

let sage = Palette(background: hex(0xDCE3D2), shape: hex(0xCBD5BE))
let butter = Palette(background: hex(0xF3EAD3), shape: hex(0xE9DCBB))
let mist = Palette(background: hex(0xD8E3E7), shape: hex(0xC6D6DC))
let lavender = Palette(background: hex(0xE1DDEA), shape: hex(0xD2CCE0))
let peach = Palette(background: hex(0xF2E1D2), shape: hex(0xE8CFBA))
let rose = Palette(background: hex(0xEEDCD7), shape: hex(0xE3C9C2))
let paleSage = Palette(background: hex(0xE7EBDF), shape: hex(0xD5DDC8))

let width: CGFloat = 603, height: CGFloat = 1311, scale: CGFloat = 2
let page = NSRect(x: 0, y: 0, width: width, height: height)

// MARK: - 檢查

/// 一個放角色的位置。檢查時把每一隻角色都放進去看看。
struct Slot {
    let picture: String
    let rect: NSRect
    let cell: CGFloat
    let allowsEggs: Bool
    /// 名字寫在角色下面的位置：名字的寬度也要放得下。
    let nameWidth: CGFloat?
    let nameSize: CGFloat
}

var slots: [Slot] = []
var blocked: [(picture: String, rect: NSRect, what: String)] = []
var problems: [String] = []

func check(_ picture: String) {
    let mine = slots.filter { $0.picture == picture }
    for (index, slot) in mine.enumerated() {
        if !page.contains(slot.rect) { problems.append("\(picture): a character slot leaves the picture at \(slot.rect)") }
        for other in mine[(index + 1)...] where slot.rect.intersects(other.rect) {
            problems.append("\(picture): two character slots overlap at \(slot.rect) and \(other.rect)")
        }
        for block in blocked where block.picture == picture && slot.rect.intersects(block.rect) {
            problems.append("\(picture): a character slot covers the \(block.what)")
        }
        for candidate in allSprites where slot.allowsEggs || !candidate.isEgg {
            let size = NSSize(width: CGFloat(candidate.columns) * slot.cell, height: CGFloat(candidate.rows) * slot.cell)
            if size.width > slot.rect.width || size.height > slot.rect.height {
                problems.append("\(picture): \(candidate.name) (\(candidate.columns)×\(candidate.rows)) does not fit a \(slot.rect.size) slot")
            }
            if let nameWidth = slot.nameWidth, textWidth(candidate.name, size: slot.nameSize, weight: .semibold) > nameWidth {
                problems.append("\(picture): the name “\(candidate.name)” is wider than its tile")
            }
        }
    }
}

// MARK: - 畫圖

func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let system = NSFont.systemFont(ofSize: size, weight: weight)
    guard let rounded = system.fontDescriptor.withDesign(.rounded), let font = NSFont(descriptor: rounded, size: size) else { return system }
    return font
}

func textWidth(_ string: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
    (string as NSString).size(withAttributes: [.font: font(size, weight)]).width
}

var currentPicture = ""

/// 文字放不下（任何一行比框寬）就記成問題。
func text(_ string: String, in rect: NSRect, size: CGFloat, weight: NSFont.Weight = .bold, color: NSColor = ink,
          alignment: NSTextAlignment = .center) {
    for line in string.split(separator: "\n") where textWidth(String(line), size: size, weight: weight) > rect.width {
        problems.append("\(currentPicture): “\(line)” is wider than its \(Int(rect.width)) pt box")
    }
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineHeightMultiple = 0.92
    (string as NSString).draw(in: rect, withAttributes: [.font: font(size, weight), .foregroundColor: color, .paragraphStyle: style])
}

var context: CGContext {
    guard let current = NSGraphicsContext.current?.cgContext else { fail("no drawing context") }
    return current
}

func fill(_ rect: NSRect, radius: CGFloat = 0, _ color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

func circle(_ center: CGPoint, _ radius: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
}

/// 一組東西一起投影，才不會每一格各自有影子。
func shadowed(blur: CGFloat = 22, drop: CGFloat = 12, alpha: CGFloat = 0.16, _ body: () -> Void) {
    let cg = context
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -drop * scale), blur: blur * scale, color: NSColor(white: 0, alpha: alpha).cgColor)
    cg.beginTransparencyLayer(auxiliaryInfo: nil)
    body()
    cg.endTransparencyLayer()
    cg.restoreGState()
}

func rotated(around center: CGPoint, by degrees: CGFloat, _ body: () -> Void) {
    let cg = context
    cg.saveGState()
    cg.translateBy(x: center.x, y: center.y)
    cg.rotate(by: degrees * .pi / 180)
    cg.translateBy(x: -center.x, y: -center.y)
    body()
    cg.restoreGState()
}

/// 像素畫不抗鋸齒：格子之間才不會有細縫。
func pixels(_ rows: [String], at origin: CGPoint, cell: CGFloat, color: NSColor, grow: CGFloat = 0) {
    let cg = context
    cg.saveGState()
    defer { cg.restoreGState() }
    cg.setShouldAntialias(false)
    color.setFill()
    for (y, row) in rows.enumerated() {
        for (x, character) in row.enumerated() where character == "#" {
            NSRect(x: origin.x + CGFloat(x) * cell - grow, y: origin.y + CGFloat(y) * cell - grow,
                   width: cell + grow * 2, height: cell + grow * 2).fill()
        }
    }
}

/// 角色置中放在 `rect` 裡；每一隻都用實際的寬高（Chikko 比較寬）。
func place(_ id: String, frame: String = "happy", in rect: NSRect, cell: CGFloat, color: NSColor = pixel, outline: NSColor? = nil,
           allowsEggs: Bool = false, nameWidth: CGFloat? = nil, nameSize: CGFloat = 13) {
    slots.append(Slot(picture: currentPicture, rect: rect, cell: cell, allowsEggs: allowsEggs, nameWidth: nameWidth, nameSize: nameSize))
    let shown = sprite(id)
    let rows = frame == "idle" ? shown.idle : shown.happy
    let origin = CGPoint(x: rect.midX - CGFloat(shown.columns) * cell / 2, y: rect.midY - CGFloat(shown.rows) * cell / 2)
    if let outline { pixels(rows, at: origin, cell: cell, color: outline, grow: max(3, cell * 0.45)) }
    pixels(rows, at: origin, cell: cell, color: color)
}

/// 白邊貼紙：角色有白色外框和影子，疊在手機上面。
func sticker(_ id: String, center: CGPoint, cell: CGFloat, allowsEggs: Bool = false) {
    let side = CGFloat(18) * cell + 8
    shadowed(blur: 14, drop: 8, alpha: 0.18) {
        place(id, in: NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side), cell: cell,
              outline: cream, allowsEggs: allowsEggs)
    }
}

/// LCD 方塊裡的角色，可以寫名字。
func tile(_ id: String, _ rect: NSRect, cell: CGFloat, name: Bool) {
    shadowed(blur: 12, drop: 6, alpha: 0.14) { fill(rect, radius: 22, lcd) }
    let spriteArea = name ? NSRect(x: rect.minX + 6, y: rect.minY + 8, width: rect.width - 12, height: rect.height - 40) : rect.insetBy(dx: 8, dy: 8)
    place(id, in: spriteArea, cell: cell, allowsEggs: true, nameWidth: name ? rect.width - 12 : nil)
    if name { text(sprite(id).name, in: NSRect(x: rect.minX + 6, y: rect.maxY - 30, width: rect.width - 12, height: 20), size: 13, weight: .semibold, color: pixel) }
}

func sparkle(_ center: CGPoint, _ size: CGFloat, _ color: NSColor = ink.withAlphaComponent(0.55)) {
    fill(NSRect(x: center.x - size / 2, y: center.y - size * 1.5, width: size, height: size * 3), color)
    fill(NSRect(x: center.x - size * 1.5, y: center.y - size / 2, width: size * 3, height: size), color)
}

/// 現在的 iPhone：黑色窄邊框、置中的動態島。
func phone(_ name: String, center: CGPoint, width phoneWidth: CGFloat, angle: CGFloat = 0) {
    let image = screenshot(name)
    let phoneHeight = phoneWidth * image.size.height / image.size.width
    let screen = NSRect(x: center.x - phoneWidth / 2, y: center.y - phoneHeight / 2, width: phoneWidth, height: phoneHeight)
    let radius = phoneWidth * 0.135
    rotated(around: center, by: angle) {
        shadowed(blur: 30, drop: 18, alpha: 0.2) {
            fill(screen.insetBy(dx: -9, dy: -9), radius: radius + 9, hex(0x1B1F1B))
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: screen, xRadius: radius, yRadius: radius).addClip()
        image.draw(in: screen, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        fill(NSRect(x: center.x - phoneWidth * 0.155, y: screen.minY + phoneWidth * 0.032, width: phoneWidth * 0.31, height: phoneWidth * 0.088),
             radius: phoneWidth * 0.044, hex(0x050505))
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 標題和副標題；回傳占用的範圍，角色不能壓到。
@discardableResult
func heading(_ title: String, _ subtitle: String, top: CGFloat = 70) -> NSRect {
    let lines = CGFloat(title.split(separator: "\n").count)
    let titleHeight = lines * 52
    text(title, in: NSRect(x: 30, y: top, width: width - 60, height: titleHeight + 10), size: 50)
    text(subtitle, in: NSRect(x: 40, y: top + titleHeight + 14, width: width - 80, height: 30), size: 21, weight: .medium, color: muted)
    let area = NSRect(x: 30, y: top, width: width - 60, height: titleHeight + 48)
    blocked.append((currentPicture, area, "heading"))
    return area
}

/// 分享預覽截圖裡的卡片位置：找畫面正中間那條線上 LCD 綠色的範圍。
func cardRect(in image: NSImage) -> NSRect {
    guard let bitmap = image.representations.first as? NSBitmapImageRep else { fail("share.png is not a bitmap") }
    func isLCD(_ x: Int, _ y: Int) -> Bool {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
        return color.greenComponent > color.redComponent + 0.04 && color.greenComponent > color.blueComponent + 0.1 && color.greenComponent > 0.5
    }
    let midX = bitmap.pixelsWide / 2, midY = bitmap.pixelsHigh / 2
    let ys = (0..<bitmap.pixelsHigh).filter { isLCD(midX, $0) }
    let xs = (0..<bitmap.pixelsWide).filter { isLCD($0, midY) }
    guard let top = ys.first, let bottom = ys.last, let left = xs.first, let right = xs.last else { fail("no share card found in share.png") }
    let unit = image.size.width / CGFloat(bitmap.pixelsWide)
    return NSRect(x: CGFloat(left) * unit, y: CGFloat(top) * unit, width: CGFloat(right - left + 1) * unit, height: CGFloat(bottom - top + 1) * unit)
}

// MARK: - 一張圖

func picture(_ file: String, _ palette: Palette, _ body: () -> Void) {
    currentPicture = file
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let base = NSGraphicsContext(bitmapImageRep: bitmap) else { fail("cannot make a canvas") }
    let cg = base.cgContext
    cg.translateBy(x: 0, y: height * scale)
    cg.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    fill(page, palette.background)
    circle(CGPoint(x: width * 0.85, y: height * 0.42), 300, palette.shape)
    circle(CGPoint(x: width * 0.08, y: height * 0.86), 220, palette.shape)
    body()
    NSGraphicsContext.restoreGraphicsState()
    check(file)
    save(bitmap, to: output.appendingPathComponent("screenshots/\(file).png"))
}

/// 存成不含 alpha 的 RGB PNG（App Store 要的格式）。
func save(_ bitmap: NSBitmapImageRep, to url: URL) {
    guard let image = bitmap.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
          let rgb = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fail("cannot flatten \(url.lastPathComponent)") }
    rgb.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let flat = rgb.makeImage(), let png = NSBitmapImageRep(cgImage: flat).representation(using: .png, properties: [:]) else {
        fail("cannot encode \(url.lastPathComponent)")
    }
    do { try png.write(to: url) } catch { fail("cannot write \(url.path): \(error)") }
}

// MARK: - 八張圖

try? FileManager.default.removeItem(at: output.appendingPathComponent("screenshots"))
do { try FileManager.default.createDirectory(at: output.appendingPathComponent("screenshots"), withIntermediateDirectories: true) } catch {
    fail("cannot make screenshots/: \(error)")
}

picture("01-focus-with-a-friend", sage) {
    heading("Focus with\na tiny friend.", "A calm timer with a pixel buddy.")
    phone("focus", center: CGPoint(x: 316, y: 830), width: 360, angle: 4)
    sticker("raymii", center: CGPoint(x: 92, y: 430), cell: 7)
    sticker("poopy", center: CGPoint(x: 520, y: 1110), cell: 6)
    sparkle(CGPoint(x: 540, y: 400), 7)
    sparkle(CGPoint(x: 60, y: 1180), 6)
}

picture("02-hatch-a-surprise", butter) {
    heading("Every egg is\na surprise.", "Focus to hatch your next friend.")
    phone("hatch", center: CGPoint(x: 301, y: 905), width: 360)
    sticker("egg.white", center: CGPoint(x: 92, y: 470), cell: 6, allowsEggs: true)
    sticker("egg.black", center: CGPoint(x: 512, y: 560), cell: 6, allowsEggs: true)
    for (x, y, size) in [(48.0, 700.0, 7.0), (560, 820, 6), (70, 1050, 5), (540, 1230, 7), (300, 340, 5)] { sparkle(CGPoint(x: x, y: y), size) }
}

picture("03-stopwatch-or-countdown", mist) {
    phone("focusing", center: CGPoint(x: 301, y: 380), width: 410, angle: -4)
    sticker("poopy", center: CGPoint(x: 492, y: 830), cell: 7)
    sparkle(CGPoint(x: 70, y: 880), 7)
    heading("Stopwatch\nor countdown.", "Pause, end or abort any time.", top: 1000)
}

picture("04-study-rooms", lavender) {
    heading("Study rooms.\nStudy together.", "See who's focusing right now.")
    phone("friends", center: CGPoint(x: 190, y: 900), width: 290, angle: -6)
    phone("room-focus", center: CGPoint(x: 410, y: 760), width: 300, angle: 5)
    sticker("pingu", center: CGPoint(x: 80, y: 1200), cell: 6)
    sparkle(CGPoint(x: 560, y: 1200), 7)
}

picture("05-collect-17-friends", peach) {
    heading("17 friends\nto collect.", "Who will hatch next?")
    phone("characters", center: CGPoint(x: 301, y: 700), width: 360)
    let tileSize = NSSize(width: 108, height: 128)
    var positions: [CGPoint] = []
    for row in 0..<6 {
        positions.append(CGPoint(x: 14, y: 312 + CGFloat(row) * 136))
        positions.append(CGPoint(x: width - 14 - tileSize.width, y: 312 + CGFloat(row) * 136))
    }
    for column in 0..<5 { positions.append(CGPoint(x: 11.5 + CGFloat(column) * 118, y: 1146)) }
    if positions.count != characters.count { fail("05: \(positions.count) tiles for \(characters.count) characters") }
    for (character, origin) in zip(characters, positions) {
        tile(character.id, NSRect(origin: origin, size: tileSize), cell: 5, name: true)
    }
}

picture("06-your-focus-at-a-glance", rose) {
    heading("Your focus,\nat a glance.", "Day, week and month calendars.")
    phone("statistics", center: CGPoint(x: 290, y: 860), width: 370, angle: -4)
    sticker("chikko", center: CGPoint(x: 512, y: 1150), cell: 6)
    sparkle(CGPoint(x: 70, y: 420), 7)
}

picture("07-share-your-day", paleSage) {
    heading("Share your\nday, week or month.", "A 9:16 card, saved to Photos.")
    let shot = screenshot("share")
    phone("share", center: CGPoint(x: 172, y: 880), width: 290, angle: -6)
    // 卡片從預覽截圖裁出來，放大疊在手機上。
    let card = cardRect(in: shot)
    let cardWidth: CGFloat = 270
    let cardHeight = cardWidth * card.height / card.width
    let target = NSRect(x: 318, y: 540, width: cardWidth, height: cardHeight)
    rotated(around: CGPoint(x: target.midX, y: target.midY), by: 6) {
        shadowed(blur: 26, drop: 16, alpha: 0.22) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: target, xRadius: 20, yRadius: 20).addClip()
            shot.draw(in: target, from: card, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    sticker("raymii", center: CGPoint(x: 520, y: 1170), cell: 6)
}

picture("08-widgets", mist) {
    heading("Little friends.\nRight here.", "Home Screen & Lock Screen widgets.")
    let dark = hex(0x252925), panel = hex(0x3A4337), soft = hex(0xB9C6A6)
    shadowed { fill(NSRect(x: 42, y: 330, width: 519, height: 240), radius: 34, dark) }
    tile("raymii", NSRect(x: 58, y: 346, width: 208, height: 208), cell: 10, name: false)
    text("Lv 18", in: NSRect(x: 74, y: 356, width: 80, height: 22), size: 16, color: pixel, alignment: .left)
    text("1 hr 35 min", in: NSRect(x: 288, y: 382, width: 253, height: 40), size: 32, color: cream, alignment: .left)
    text("2 sessions", in: NSRect(x: 288, y: 430, width: 230, height: 26), size: 20, weight: .medium, color: soft, alignment: .left)
    fill(NSRect(x: 290, y: 494, width: 237, height: 6), radius: 3, hex(0x474D43))
    fill(NSRect(x: 290, y: 494, width: 180, height: 6), radius: 3, soft)

    shadowed { fill(NSRect(x: 42, y: 600, width: 247, height: 277), radius: 34, dark) }
    tile("pingu", NSRect(x: 58, y: 616, width: 215, height: 182), cell: 9.5, name: false)
    text("1 hr 35 min", in: NSRect(x: 58, y: 818, width: 215, height: 32), size: 24, color: cream)
    shadowed { fill(NSRect(x: 314, y: 600, width: 247, height: 277), radius: 34, dark) }
    tile("poopy", NSRect(x: 330, y: 616, width: 215, height: 182), cell: 9.5, name: false)
    text("2 sessions", in: NSRect(x: 330, y: 818, width: 215, height: 32), size: 24, color: cream)

    text("9:41", in: NSRect(x: 65, y: 920, width: 473, height: 120), size: 104, weight: .semibold, color: ink)
    shadowed { circle(CGPoint(x: 150, y: 1150), 70, panel) }
    place("chikko", frame: "idle", in: NSRect(x: 110, y: 1090, width: 80, height: 76), cell: 4.2, color: cream)
    text("1:35", in: NSRect(x: 100, y: 1166, width: 100, height: 28), size: 22, color: cream)
    shadowed { fill(NSRect(x: 240, y: 1080, width: 300, height: 140), radius: 30, panel) }
    place("mochi", frame: "idle", in: NSRect(x: 254, y: 1108, width: 84, height: 84), cell: 4.6, color: cream)
    text("1 hr 35 min", in: NSRect(x: 350, y: 1112, width: 180, height: 30), size: 23, color: cream, alignment: .left)
    text("2 sessions", in: NSRect(x: 350, y: 1150, width: 180, height: 24), size: 17, weight: .medium, color: soft, alignment: .left)
}

// MARK: - 給人看的檢查圖（不上傳）

/// 每一種角色位置都放進全部角色（加上蛋，如果那裡可以放蛋）。
func fitSheet() {
    let kinds = Dictionary(grouping: slots) { "\($0.rect.size)-\($0.cell)-\($0.allowsEggs)" }.values.compactMap(\.first)
        .sorted { $0.rect.width * $0.cell > $1.rect.width * $1.cell }
    let columnCount = allSprites.count
    let gap: CGFloat = 12
    let rowHeights = kinds.map { $0.rect.height + 28 }
    let sheetWidth = (kinds.map(\.rect.width).max() ?? 0) * CGFloat(columnCount) + gap * CGFloat(columnCount + 1)
    let sheetHeight = rowHeights.reduce(gap, +) + gap * CGFloat(kinds.count)
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sheetWidth), pixelsHigh: Int(sheetHeight), bitsPerSample: 8,
                                        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let base = NSGraphicsContext(bitmapImageRep: bitmap) else { fail("cannot make the fit sheet") }
    let cg = base.cgContext
    cg.translateBy(x: 0, y: sheetHeight)
    cg.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    currentPicture = "fit-sheet"
    fill(NSRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight), hex(0xF4F1EA))
    var y = gap
    for kind in kinds {
        for (column, candidate) in allSprites.enumerated() where kind.allowsEggs || !candidate.isEgg {
            let rect = NSRect(x: gap + CGFloat(column) * (kind.rect.width + gap), y: y, width: kind.rect.width, height: kind.rect.height)
            fill(rect, radius: 8, lcd)
            hex(0xD0473C).setStroke()
            NSBezierPath(rect: rect).stroke()
            place(candidate.id, in: rect, cell: kind.cell, allowsEggs: true)
            text(candidate.name, in: NSRect(x: rect.minX - 6, y: rect.maxY + 4, width: rect.width + 12, height: 20), size: 12, weight: .semibold, color: muted)
        }
        y += kind.rect.height + 28 + gap
    }
    slots.removeAll { $0.picture == "fit-sheet" }
    NSGraphicsContext.restoreGraphicsState()
    save(bitmap, to: output.appendingPathComponent("character-fit.png"))
}
fitSheet()

/// 總覽，放在上傳資料夾外面。
func overview() {
    let folder = output.appendingPathComponent("screenshots")
    guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter({ $0.pathExtension == "png" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) else { fail("cannot list screenshots/") }
    let sheetWidth = CGFloat(files.count) * 307 + 25
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sheetWidth), pixelsHigh: 720, bitsPerSample: 8, samplesPerPixel: 4,
                                        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let base = NSGraphicsContext(bitmapImageRep: bitmap) else { fail("cannot make the overview") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = base
    fill(NSRect(x: 0, y: 0, width: sheetWidth, height: 720), hex(0xEDEAE3))
    for (index, file) in files.enumerated() {
        guard let image = NSImage(contentsOf: file) else { fail("cannot read \(file.lastPathComponent)") }
        image.draw(in: NSRect(x: CGFloat(index) * 307 + 16, y: 40, width: 291, height: 633))
    }
    NSGraphicsContext.restoreGraphicsState()
    save(bitmap, to: output.appendingPathComponent("overview.png"))
}
overview()

if !problems.isEmpty { fail("Layout problems:\n" + problems.joined(separator: "\n")) }
print("8 pictures, every character fits")
