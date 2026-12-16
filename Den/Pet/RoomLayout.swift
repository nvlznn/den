import Foundation

/// 房間 LCD：上面讀書區、下面休息區，每區 2 排、每排 4 個位置，8 個人都放得下。
/// 每個人在兩區的位置一樣（同一欄、同一排），走進走出只是上下移動。
enum RoomLayout {
    static let columns = 72
    static let rows = 116
    static let perRow = 4
    /// 每個位置寬 18 格：16 格的角色左右各留 1 格。
    static let slotWidth = columns / perRow
    /// 名字（小字約 3 格高）＋ 1 格空隙 ＋ 看書時最高 21 格的角色 ＋ 2 格空隙。
    static let slotHeight = 27
    /// 兩區之間的分隔線在第幾列。
    static let dividerRow = 2 + slotHeight * 2 + 1

    enum Zone: Hashable, Sendable {
        case study
        case rest
    }

    /// 第 `index` 個人在某一區時，角色的左上角（不含名字）。
    static func origin(index: Int, zone: Zone) -> PixelPoint {
        let column = index % perRow
        let row = index / perRow
        let top = zone == .study ? 2 : dividerRow + 3
        return PixelPoint(
            x: column * slotWidth + (slotWidth - PetSprites.size) / 2,
            y: top + row * slotHeight + 4
        )
    }

    static func zone(for pose: FocusStatus.Pose) -> Zone {
        pose == .away ? .rest : .study
    }
}
