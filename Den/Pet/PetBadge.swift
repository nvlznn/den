import SwiftUI

/// 小小一塊 LCD：淺綠底、深色像素，跟 app 裡的螢幕一樣。
/// 動態島和 Mac 選單列是黑底，直接畫淺色像素的話，實心的黑蛋會變成一顆白蛋。
struct PetBadge: View {
    let pixels: [String]

    /// 40pt 以上的縮圖固定 8pt 邊、10pt 圓角；動態島那種 20pt 的小圖跟著縮，角色才不會被擠掉。
    static func inset(side: CGFloat) -> CGFloat { min(8, side * 0.2) }
    static func cornerRadius(side: CGFloat) -> CGFloat { min(10, side * 0.25) }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            PixelSprite(pixels: pixels)
                .fill(LCDPalette.pixelOn)
                .padding(Self.inset(side: side))
                .frame(width: side, height: side)
                .background(LCDPalette.background, in: RoundedRectangle(cornerRadius: Self.cornerRadius(side: side), style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
