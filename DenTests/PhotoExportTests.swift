import Foundation
import Testing
@testable import Den

@MainActor
struct PhotoExportTests {
    @Test func savingHandsTheImageToPhotos() async throws {
        let library = FakePhotoLibrary()
        try await PhotoExport(library: library).save(png: Data([1, 2, 3]))
        #expect(library.saved == [Data([1, 2, 3])])
    }

    @Test func aRefusalReachesTheScreen() async {
        let library = FakePhotoLibrary()
        library.refuses = true
        await #expect(throws: CocoaError.self) { try await PhotoExport(library: library).save(png: Data([1])) }
    }
}
