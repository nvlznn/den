import SwiftUI
import UIKit

/// 分享出去的 9:16 圖片：一天、一週或一個月的專注，孵化，升級。
enum ShareCard: Equatable {
    case focus(duration: TimeInterval, sessions: Int, character: PetCharacter, characterName: String, range: StatsRange, isCurrent: Bool)
    case hatch(character: PetCharacter, name: String, date: Date)
    case levelUp(level: Int, character: PetCharacter, totalFocus: TimeInterval, date: Date)

    /// 孵化或升級才能分享；孵化也算升級，用孵化那張。
    /// `name` 是慶祝畫面上目前的名字，剛孵化的可能已經改過。
    init?(celebration: Celebration, name: String, character: PetCharacter, day: Date) {
        if celebration.didHatch {
            self = .hatch(character: character, name: name, date: day)
        } else if celebration.didLevelUp {
            self = .levelUp(level: celebration.levelAfter, character: character, totalFocus: celebration.totalFocus, date: day)
        } else {
            return nil
        }
    }

    /// 畫成 1080 × 1920 的圖。
    @MainActor
    func image() -> UIImage? {
        let renderer = ImageRenderer(content: ShareCardImage(card: self))
        renderer.scale = ShareCardImage.scale
        return renderer.uiImage
    }
}

/// 角色和沒亮的格線畫在同一張點陣上，像素才會對齊。
struct ShareCardImage: View {
    static let size = CGSize(width: 360, height: 640)
    static let scale: CGFloat = 3
    private static let screenSize = CGSize(width: 300, height: 440)
    private static let columns = 40
    private static var cell: CGFloat { screenSize.width / CGFloat(columns) }
    private static let spriteRow = 10
    static let surround = Color(red: 0.118, green: 0.133, blue: 0.110)

    let card: ShareCard

    var body: some View {
        let content = Content(card)
        let textTop = CGFloat(Self.spriteRow + PetSprites.size) * Self.cell + 20
        ZStack(alignment: .top) {
            Canvas { graphics, size in
                let sprite = content.character.happy
                var grid = PixelGrid(columns: Self.columns, rows: Int((size.height / Self.cell).rounded(.up)))
                grid.stamp(sprite, at: PixelPoint(x: (Self.columns - (sprite.first?.count ?? PetSprites.size)) / 2, y: Self.spriteRow))
                grid.fill(graphics, cell: Self.cell)
            }
            Text(verbatim: "DEN")
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .tracking(5)
                .padding(.top, 24)
            VStack(spacing: 0) {
                if let label = content.label {
                    Text(label.uppercased())
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .tracking(2)
                        .padding(.bottom, 2)
                }
                Text(content.headline)
                    .font(.system(size: 50, weight: .heavy, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(content.detail)
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 10)
            }
            .padding(.top, textTop)
            .padding(.horizontal, 20)
            Text(content.footer)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 20)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 24)
        }
        .foregroundStyle(LCDPalette.pixelOn)
        .frame(width: Self.screenSize.width, height: Self.screenSize.height)
        .background(LCDPalette.background)
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Self.surround)
    }

    /// 每種卡片共用同一個版面，只有文字不同。
    struct Content {
        let character: PetCharacter
        let label: String?
        let headline: String
        let detail: String
        let footer: String

        init(_ card: ShareCard) {
            switch card {
            case let .focus(duration, sessions, character, characterName, range, isCurrent):
                self.character = character
                label = isCurrent ? Self.currentLabel(range.period) : StatsFormat.title(range.period)
                headline = DurationText.hoursAndMinutes(duration)
                detail = "\(RecordFormat.sessions(sessions)) · \(characterName)"
                footer = StatsFormat.rangeTitle(range)
            case let .hatch(character, name, date):
                self.character = character
                label = nil
                headline = String(localized: "Hatched!")
                detail = name
                footer = RecordFormat.day(date)
            case let .levelUp(level, character, totalFocus, date):
                self.character = character
                label = String(localized: "Level Up")
                headline = Level.label(level)
                detail = String(localized: "\(DurationText.hoursAndMinutes(totalFocus)) in total")
                footer = RecordFormat.day(date)
            }
        }

        private static func currentLabel(_ period: StatsPeriod) -> String {
            switch period {
            case .day: String(localized: "Today")
            case .week: String(localized: "This Week")
            case .month: String(localized: "This Month")
            }
        }
    }
}

/// 分享鍵：按下才畫圖，打開整頁的預覽。
struct ShareCardButton<Label: View>: View {
    let card: () -> ShareCard
    @ViewBuilder let label: () -> Label
    @State private var shared: SharedImage?
    @State private var error: String?

    var body: some View {
        Button {
            if let image = card().image() { shared = SharedImage(image: image) } else { error = .couldntShare }
        } label: {
            label()
        }
        .accessibilityLabel("Share")
        .appFullScreenCover(item: $shared) { shared in
            SharePreviewView(image: shared.image)
        }
        .errorAlert($error)
    }
}

private struct SharedImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// 分享圖片的整頁預覽，下面只有 Download（存進照片）。
struct SharePreviewView: View {
    let image: UIImage
    @Environment(PhotoExport.self) private var photos
    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var isSaved = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
                .safeAreaInset(edge: .bottom) {
                    Button(action: save) {
                        Group {
                            if isSaved {
                                Label("Saved", systemImage: "checkmark")
                            } else {
                                Text("Download")
                            }
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.extraLarge)
                    .disabled(isSaving || isSaved)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                }
                .background(ShareCardImage.surround)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetCloseButton { dismiss() } }
                }
        }
        .preferredColorScheme(.dark)
        .sensoryFeedback(.success, trigger: isSaved)
        .errorAlert($error)
    }

    private func save() {
        guard let png = image.pngData() else { error = .couldntSave; return }
        // 第一次會先問照片權限，回答前再按一次就會存成兩張。
        isSaving = true
        Task {
            do {
                try await photos.save(png: png)
                isSaved = true
            } catch {
                self.error = .couldntSave
            }
            isSaving = false
        }
    }
}
