import SwiftUI

/// Friends 和 Rooms 分頁共用：登入、建立檔案、載入中、無法載入，都過了才顯示清單。
struct SocialListContent<Content: View>: View {
    @Environment(SocialStore.self) private var social
    /// 清單抓到了沒。手上已經有東西可以顯示時，不管抓到沒都直接顯示。
    let firstLoad: FirstLoad
    let isEmpty: Bool
    let load: () async -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch social.phase {
        case .unknown, .loading:
            ProgressView()
        case .noAccount:
            ContentUnavailableView("Sign In to iCloud", systemImage: "icloud.slash")
        case .failed:
            unableToLoad
        case .needsProfile:
            ProfileSetupView()
        case .ready:
            switch firstLoad {
            case .loading where isEmpty: ProgressView()
            case .failed where isEmpty: unableToLoad
            default: content()
            }
        }
    }

    private var unableToLoad: some View {
        ContentUnavailableView {
            Label("Unable to Load", systemImage: "wifi.exclamationmark")
        } actions: {
            Button("Try Again") { Task { await load() } }
        }
    }
}
