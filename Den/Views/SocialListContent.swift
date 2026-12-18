import SwiftUI

/// Friends 和 Rooms 分頁共用：登入、建立檔案、載入中、無法載入，都過了才顯示清單。
struct SocialListContent<Content: View>: View {
    @Environment(SocialStore.self) private var social
    /// 清單抓到了沒。手上已經有東西可以顯示時，不管抓到沒都直接顯示。
    let firstLoad: FirstLoad
    let isEmpty: Bool
    let load: () async -> Void
    @ViewBuilder let content: () -> Content

    private enum Stage { case spinner, noAccount, unableToLoad, needsProfile, content }

    private var stage: Stage {
        switch social.phase {
        case .unknown, .loading: .spinner
        case .noAccount: .noAccount
        case .failed: .unableToLoad
        case .needsProfile: .needsProfile
        case .ready:
            switch firstLoad {
            case .loading where isEmpty: .spinner
            case .failed where isEmpty: .unableToLoad
            default: .content
            }
        }
    }

    var body: some View {
        Group {
            switch stage {
            case .spinner: spinner
            case .noAccount: placeholder(ContentUnavailableView("Sign In to iCloud", systemImage: "icloud.slash"))
            case .unableToLoad: unableToLoad
            case .needsProfile: ProfileSetupView()
            case .content: content()
            }
        }
        .smoothChanges(of: stage)
    }

    private var spinner: some View { placeholder(ProgressView()) }

    private var unableToLoad: some View {
        placeholder(ContentUnavailableView {
            Label("Unable to Load", systemImage: "wifi.exclamationmark")
        } actions: {
            Button("Try Again") { Task { await load() } }
        })
    }

    /// 底色跟清單一樣，換成清單時才不會閃一下。
    private func placeholder(_ view: some View) -> some View {
        view
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
    }
}
