import Foundation
import Observation

/// 裝置上的「照片」。
@MainActor
protocol PhotoLibrary {
    func add(png: Data) async throws
}

/// 分享預覽的 Download：把圖片存進照片。放在環境裡，彈出的畫面（慶祝畫面）在 Mac 上也拿得到。
@MainActor
@Observable
final class PhotoExport {
    private let library: PhotoLibrary

    init(library: PhotoLibrary) {
        self.library = library
    }

    func save(png: Data) async throws {
        try await library.add(png: png)
    }
}
