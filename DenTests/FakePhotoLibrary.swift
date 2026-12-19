import Foundation
@testable import Den

/// 照片：記下存進來的圖；`refuses` 時像使用者不給權限一樣失敗；`holds` 時像權限詢問還沒回答，等 `answer()`。
@MainActor
final class FakePhotoLibrary: PhotoLibrary {
    private(set) var saved: [Data] = []
    var refuses = false
    var holds = false
    private var question: CheckedContinuation<Void, Never>?

    func add(png: Data) async throws {
        if holds { await withCheckedContinuation { question = $0 } }
        if refuses { throw CocoaError(.userCancelled) }
        saved.append(png)
    }

    func answer() {
        question?.resume()
        question = nil
    }
}
