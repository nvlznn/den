import Photos

/// 只要「加入照片」的權限（Info.plist 的 NSPhotoLibraryAddUsageDescription），不讀使用者的照片。
@MainActor
struct SystemPhotoLibrary: PhotoLibrary {
    func add(png: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
        }
    }
}
