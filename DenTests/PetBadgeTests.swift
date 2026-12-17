import SwiftUI
import Testing
@testable import Den

/// 動態島和 Mac 選單列上的小角色：要跟 app 裡一樣是淺底深色，黑蛋才不會變成白蛋。
@MainActor
struct PetBadgeTests {
    /// 畫成 `pixels` × `pixels` 的圖，量 `box`（0 到 1 的比例）裡的平均亮度：0 是黑，1 是白。
    private func brightness(of characterID: String, side: CGFloat, pixels: Int = 160, in box: CGRect) throws -> Double {
        let renderer = ImageRenderer(content: PetBadge(pixels: PetSprites.character(id: characterID).study1).frame(width: side, height: side))
        renderer.scale = CGFloat(pixels) / side
        let image = try #require(renderer.cgImage)
        let context = try #require(CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let scale = Double(pixels)
        var total = 0.0
        var count = 0.0
        for y in Int(box.minY * scale)..<Int(box.maxY * scale) {
            for x in Int(box.minX * scale)..<Int(box.maxX * scale) {
                let i = (y * pixels + x) * 4
                total += (Double(data[i]) + Double(data[i + 1]) + Double(data[i + 2])) / (3 * 255)
                count += 1
            }
        }
        return total / count
    }

    private let center = CGRect(x: 0.4, y: 0.45, width: 0.2, height: 0.2)
    /// 上緣、角色上面的那條底色。
    private let border = CGRect(x: 0.4, y: 0.01, width: 0.2, height: 0.03)

    @Test(arguments: [20.0, 52.0])
    func blackEggIsDarkOnTheLightScreen(side: Double) throws {
        #expect(try brightness(of: EggColor.black.spriteID, side: side, in: center) < 0.35)
        #expect(try brightness(of: EggColor.black.spriteID, side: side, in: border) > 0.5)
    }

    @Test func whiteEggIsHollow() throws {
        #expect(try brightness(of: EggColor.white.spriteID, side: 52, in: center) > 0.5)
    }

    /// 已經上線的縮圖（40pt 以上）長得跟以前一樣；只有更小的跟著縮。
    @Test func largeBadgesKeepTheirShape() {
        for side in [40.0, 44, 52, 88, 116] {
            #expect(PetBadge.inset(side: side) == 8)
            #expect(PetBadge.cornerRadius(side: side) == 10)
        }
        #expect(PetBadge.inset(side: 20) == 4)
        #expect(PetBadge.cornerRadius(side: 20) == 5)
    }
}
