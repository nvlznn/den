import SwiftData
import SwiftUI

/// Mac 上跑 iPhone 版 app 時，彈出的 Sheet 讀不到上層提供的環境物件（`@Environment(EggStore.self)` 之類），
/// SwiftUI 會直接中止，也就是按 Add Egg 就閃退。iPhone 沒有這個問題。
/// 所以在「彈出的那一層」把物件讀出來，再明確傳給彈出的畫面。
/// App 裡一律用 `appSheet` / `appFullScreenCover` / `appPopover`，不要直接用 `.sheet` / `.fullScreenCover` / `.popover`（CI 會檢查）。
/// 新增環境物件時：在 `DenApp` 注入，也在下面的 `CarriedEnvironment` 加一行（CI 會檢查兩邊一致）。
/// 彈出層要帶過去的環境物件，清單只寫在這一處（`DenApp` 注入的也要在這裡，CI 會比對名稱）。
@MainActor
private struct CarriedEnvironment: DynamicProperty {
    @Environment(FocusController.self) private var controller: FocusController?
    @Environment(CloudSyncMonitor.self) private var cloudSync: CloudSyncMonitor?
    @Environment(EggStore.self) private var eggStore: EggStore?
    @Environment(CommunityFocusStore.self) private var community: CommunityFocusStore?
    @Environment(SocialStore.self) private var social: SocialStore?
    @Environment(RoomStore.self) private var rooms: RoomStore?
    @Environment(NetworkMonitor.self) private var network: NetworkMonitor?
    @Environment(\.modelContext) private var modelContext

    /// 在 `body` 裡呼叫：此刻的值，不要等到彈出的內容 closure 才去讀。
    var snapshot: Carried {
        Carried(controller: controller, cloudSync: cloudSync, eggStore: eggStore, community: community,
                social: social, rooms: rooms, network: network, modelContext: modelContext)
    }
}

@MainActor
private struct Carried {
    let controller: FocusController?
    let cloudSync: CloudSyncMonitor?
    let eggStore: EggStore?
    let community: CommunityFocusStore?
    let social: SocialStore?
    let rooms: RoomStore?
    let network: NetworkMonitor?
    let modelContext: ModelContext

    /// 沒有的物件（例如 Preview 只提供一部分）就略過，不會因此中止。
    @ViewBuilder func apply<Content: View>(to content: Content) -> some View {
        content
            .modifier(Inject(object: controller))
            .modifier(Inject(object: cloudSync))
            .modifier(Inject(object: eggStore))
            .modifier(Inject(object: community))
            .modifier(Inject(object: social))
            .modifier(Inject(object: rooms))
            .modifier(Inject(object: network))
            .modelContext(modelContext)
    }
}

private struct Inject<Object: AnyObject & Observable>: ViewModifier {
    let object: Object?

    @ViewBuilder func body(content: Content) -> some View {
        if let object { content.environment(object) } else { content }
    }
}

private struct AppSheet<Sheet: View>: ViewModifier {
    @Binding var isPresented: Bool
    let fullScreen: Bool
    let sheet: () -> Sheet
    private let carried = CarriedEnvironment()

    func body(content: Content) -> some View {
        let carried = carried.snapshot
        if fullScreen {
            content.fullScreenCover(isPresented: $isPresented) { carried.apply(to: sheet()) }
        } else {
            content.sheet(isPresented: $isPresented) { carried.apply(to: sheet()) }
        }
    }
}

private struct AppItemSheet<Item: Identifiable, Sheet: View>: ViewModifier {
    @Binding var item: Item?
    let fullScreen: Bool
    let sheet: (Item) -> Sheet
    private let carried = CarriedEnvironment()

    func body(content: Content) -> some View {
        let carried = carried.snapshot
        if fullScreen {
            content.fullScreenCover(item: $item) { carried.apply(to: sheet($0)) }
        } else {
            content.sheet(item: $item) { carried.apply(to: sheet($0)) }
        }
    }
}

private struct AppPopover<Popover: View>: ViewModifier {
    @Binding var isPresented: Bool
    let popover: () -> Popover
    private let carried = CarriedEnvironment()

    func body(content: Content) -> some View {
        let carried = carried.snapshot
        return content.popover(isPresented: $isPresented) { carried.apply(to: popover()) }
    }
}

extension View {
    func appSheet<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(AppSheet(isPresented: isPresented, fullScreen: false, sheet: content))
    }

    func appSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        modifier(AppItemSheet(item: item, fullScreen: false, sheet: content))
    }

    func appFullScreenCover<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(AppSheet(isPresented: isPresented, fullScreen: true, sheet: content))
    }

    func appFullScreenCover<Item: Identifiable, Content: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        modifier(AppItemSheet(item: item, fullScreen: true, sheet: content))
    }

    func appPopover<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(AppPopover(isPresented: isPresented, popover: content))
    }
}
