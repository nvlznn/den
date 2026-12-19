import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import Den

/// Mac 上按 Add Egg 閃退的原因：彈出的畫面不會繼承環境物件。
/// 這裡把內容放進全新的 UIHostingController（同樣什麼都沒繼承），所以在 iPhone 模擬器和 CI 上也抓得到漏帶的物件。
@Suite(.serialized)
@MainActor
struct CarriedEnvironmentTests {
    private final class Probe {
        var carried: Carried?
        var missing: [String]?
        var container: ModelContainer?
    }

    private struct Presenter: View {
        let probe: Probe
        private let environment = CarriedEnvironment()

        init(probe: Probe) { self.probe = probe }

        var body: some View {
            let _ = probe.carried = environment.snapshot
            Color.clear
        }
    }

    private struct Presented: View {
        let probe: Probe
        @Environment(FocusController.self) private var controller: FocusController?
        @Environment(CloudSyncMonitor.self) private var cloudSync: CloudSyncMonitor?
        @Environment(EggStore.self) private var eggStore: EggStore?
        @Environment(CommunityFocusStore.self) private var community: CommunityFocusStore?
        @Environment(SocialStore.self) private var social: SocialStore?
        @Environment(RoomStore.self) private var rooms: RoomStore?
        @Environment(NetworkMonitor.self) private var network: NetworkMonitor?
        @Environment(NotificationSettings.self) private var notifications: NotificationSettings?
        @Environment(PhotoExport.self) private var photos: PhotoExport?
        @Environment(\.modelContext) private var modelContext

        var body: some View {
            let objects: [(String, AnyObject?)] = [
                ("controller", controller), ("cloudSync", cloudSync), ("eggStore", eggStore), ("community", community),
                ("social", social), ("rooms", rooms), ("network", network), ("notifications", notifications),
                ("photos", photos),
            ]
            let _ = probe.missing = objects.filter { $0.1 == nil }.map(\.0)
            let _ = probe.container = modelContext.container
            Color.clear
        }
    }

    private func render(_ view: some View) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        window.isHidden = true
    }

    @Test func everyObjectReachesContentThatInheritsNothing() throws {
        let container = try ModelContainer(for: Schema([EggPurchase.self]),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let person = FakePerson("me", on: FakeSocialCloud())
        let probe = Probe()
        try render(Presenter(probe: probe)
            .environment(FocusController(timer: FocusTimer(), presence: FakeTimerPresence(), otherDevices: FakeOtherDevices()))
            .environment(CloudSyncMonitor(usesCloud: false, containerID: ""))
            .environment(EggStore(gateway: FakePaymentGateway()))
            .environment(CommunityFocusStore(database: FakeCommunityDatabase()))
            .environment(person.social)
            .environment(person.rooms)
            .environment(NetworkMonitor())
            .environment(NotificationSettings(subscriptions: FakePushSubscriptions(), permission: FakeNotificationPermission()))
            .environment(PhotoExport(library: FakePhotoLibrary()))
            .modelContainer(container))
        let carried = try #require(probe.carried)

        try render(carried.apply(to: Presented(probe: probe)))
        #expect(probe.missing == [])
        #expect(probe.container === container)
    }
}
