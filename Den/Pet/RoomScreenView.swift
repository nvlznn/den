import SwiftUI

/// 房間 LCD 上的一個人。`index` 決定位置，兩區的位置一樣。
struct RoomScreenMember: Identifiable, Hashable {
    let id: String
    let handle: String
    let characterID: String
    let pose: FocusStatus.Pose
}

/// 房間的大 LCD：上面讀書區、下面休息區，中間一條虛線。
/// 開始讀書的人走進讀書區看書；暫停的人留在讀書區坐著冒「…」；沒在讀的人在休息區。
/// 狀態一變，角色花 2 秒走過去。
struct RoomScreenView: View {
    let members: [RoomScreenMember]

    @State private var zones: [String: RoomLayout.Zone] = [:]
    @State private var moves: [String: Move] = [:]

    private struct Move: Equatable {
        var from: RoomLayout.Zone
        var to: RoomLayout.Zone
        var start: Date
    }

    static let walkDuration: TimeInterval = 2
    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1)) { context in
            Canvas { graphics, size in
                draw(in: graphics, size: size, date: context.date)
            }
        }
        .aspectRatio(CGFloat(RoomLayout.columns) / CGFloat(RoomLayout.rows), contentMode: .fit)
        .padding(12)
        .background(LCDPalette.background, in: shape)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
        .onChange(of: members, initial: true) { _, members in
            updateZones(members)
        }
    }

    /// 第一次出現的人直接放在該在的區；之後換區才走過去。
    private func updateZones(_ members: [RoomScreenMember]) {
        let now = Date.now
        for member in members {
            let target = RoomLayout.zone(for: member.pose)
            if let current = zones[member.id], current != target {
                moves[member.id] = Move(from: current, to: target, start: now)
            }
            zones[member.id] = target
        }
    }

    private var accessibilityText: String {
        let studying = members.filter { $0.pose != .away }.count
        return String(localized: "\(studying) of \(members.count) studying")
    }

    // MARK: 畫

    private func draw(in graphics: GraphicsContext, size: CGSize, date: Date) {
        let cell = size.width / CGFloat(RoomLayout.columns)
        guard cell > 0 else { return }
        var grid = PixelGrid(columns: RoomLayout.columns, rows: RoomLayout.rows)

        // 兩區之間的虛線。
        let dashes = [String(repeating: "#.", count: RoomLayout.columns / 2)]
        grid.stamp(dashes, at: PixelPoint(x: 0, y: RoomLayout.dividerRow))

        var labels: [(text: [String], center: CGPoint)] = []
        var figures: [(sprite: [String], origin: PixelPoint)] = []
        for (index, member) in members.prefix(RoomRules.maxMembers).enumerated() {
            let character = PetSprites.character(id: member.characterID)
            var (sprite, origin, showsDots) = frame(for: member, character: character, index: index, date: date)
            // 比 16 格寬的角色（例如 Chikko 看書時）往左移，維持在位置中間。
            origin.x -= ((sprite.first?.count ?? PetSprites.size) - PetSprites.size) / 2
            figures.append((sprite, origin))

            // ID 寫在頭上，用比 LCD 格子小一半的像素畫，不對齊格子。
            let text = PixelText.render(member.handle, maxCharacters: 8)
            let top = origin.y + RoomSprites.topRow(of: sprite)
            let middle = CGFloat(origin.x) + CGFloat(sprite.first?.count ?? PetSprites.size) / 2
            labels.append((text, CGPoint(x: middle * cell, y: CGFloat(top - 2) * cell)))
            // 暫停時頭的右上方冒「…」，也用小像素，才不會撞到名字。
            if showsDots {
                labels.append((RoomSprites.dots(at: date), CGPoint(x: (CGFloat(origin.x) + 15) * cell, y: CGFloat(top + 2) * cell)))
            }
        }

        // 重疊時不要混在一起：腳比較低（畫面比較下面）的人在前面，所以由上往下畫，每個人擋住後面的人。
        for figure in figures.sorted(by: { $0.origin.y + $0.sprite.count < $1.origin.y + $1.sprite.count }) {
            grid.stampOpaque(figure.sprite, at: figure.origin)
        }

        let gap = max(0.5, cell * 0.1)
        var lit = Path()
        var unlit = Path()
        for row in 0..<RoomLayout.rows {
            for column in 0..<RoomLayout.columns {
                let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell - gap, height: cell - gap)
                if grid[column, row] { lit.addRect(rect) } else { unlit.addRect(rect) }
            }
        }
        graphics.fill(unlit, with: .color(LCDPalette.pixelOff))
        graphics.fill(lit, with: .color(LCDPalette.pixelOn))

        // 名字：小一半的像素，畫在角色頭頂上方。
        let small = cell * 0.5
        var names = Path()
        for label in labels {
            guard let width = label.text.first?.count else { continue }
            let originX = label.center.x - CGFloat(width) * small / 2
            let originY = label.center.y - CGFloat(PixelText.height) * small
            for (row, line) in label.text.enumerated() {
                for (column, character) in line.enumerated() where character == "#" {
                    names.addRect(CGRect(x: originX + CGFloat(column) * small, y: originY + CGFloat(row) * small,
                                         width: small * 0.9, height: small * 0.9))
                }
            }
        }
        graphics.fill(names, with: .color(LCDPalette.pixelOn))
    }

    /// 這一刻要畫的影格、位置，以及要不要冒「…」。
    private func frame(
        for member: RoomScreenMember,
        character: PetCharacter,
        index: Int,
        date: Date
    ) -> ([String], PixelPoint, Bool) {
        // 每個人錯開一點，動作才不會整齊劃一。
        let phase = Double(index) * 0.37
        let tick = Int(((date.timeIntervalSinceReferenceDate + phase) / PetState.frameInterval).rounded(.down))

        if let move = moves[member.id], date.timeIntervalSince(move.start) < Self.walkDuration {
            let progress = max(0, date.timeIntervalSince(move.start)) / Self.walkDuration
            let from = RoomLayout.origin(index: index, zone: move.from)
            let to = RoomLayout.origin(index: index, zone: move.to)
            let y = from.y + Int((Double(to.y - from.y) * progress).rounded())
            let step = Int((date.timeIntervalSinceReferenceDate / 0.25).rounded(.down)) % 2
            let frames = RoomSprites.walk(character)
            return (frames[step], PixelPoint(x: from.x, y: y - (step == 0 ? 1 : 0)), false)
        }

        let zone = RoomLayout.zone(for: member.pose)
        let origin = RoomLayout.origin(index: index, zone: zone)
        switch member.pose {
        case .studying:
            return (tick % 2 == 0 ? character.study1 : character.study2, origin, false)
        case .paused:
            let frames = RoomSprites.rest(character)
            // 每 9 格眨一次眼，頭上的「…」一直冒。
            return (tick % 9 == 4 ? frames[1] : frames[0], origin, true)
        case .away:
            let pose = character.frame(for: .idle, at: date.addingTimeInterval(phase), happySince: nil)
            return (pose.sprite, PixelPoint(x: origin.x, y: origin.y + pose.offsetY), false)
        }
    }
}
