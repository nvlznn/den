import SwiftData
import SwiftUI

@main
struct DenApp: App {
    /// 跟之後的 iPad、Mac、Apple Watch 版共用同一個容器，紀錄才會跨裝置。
    static let cloudContainerID = "iCloud.dev.noky.den"

    /// 單元測試把 app 當載體跑：不開畫面、不連 iCloud（CI 上的 app 沒簽名，碰到 CloudKit 會直接當掉）。
    static let isHostingTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil
            || env["XCTestSessionIdentifier"] != nil
    }()

    @State private var controller = FocusController(timer: FocusTimer(), presence: SystemTimerPresence(), otherDevices: OtherDeviceTimers())
    @State private var eggStore = EggStore(gateway: StoreKitGateway())
    @State private var community: CommunityFocusStore
    @State private var social: SocialStore
    @State private var rooms: RoomStore
    @State private var network = NetworkMonitor()
    @State private var notifications = NotificationSettings(
        subscriptions: CloudKitPushSubscriptions(containerID: cloudContainerID), permission: SystemNotificationPermission())
    @State private var photos = PhotoExport(library: SystemPhotoLibrary())
    @State private var cloudSync: CloudSyncMonitor
    @State private var update = UpdateRequirement(
        current: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init), source: WebMinimumVersion(session: .shared))

    private let modelContainer: ModelContainer

    init() {
        #if DEBUG
        if ScreenshotDemo.isOn { ScreenshotDemo.prepareDefaults() }
        #endif
        if !Self.isHostingTests {
            // 要在其他設定被寫入之前判斷這台裝置是不是從舊版更新上來的。
            SharedLevelNotice.prepare()
            CountdownNotifier.shared.becomeDelegate()
            SettingsSync.start()
        }
        let secret = NameSecret(containerID: Self.cloudContainerID)
        _community = State(initialValue: CommunityFocusStore(database: CloudKitCommunityDatabase(containerID: Self.cloudContainerID, secret: secret)))
        let database = CloudKitSocialDatabase(containerID: Self.cloudContainerID, secret: secret)
        let memory = CloudSocialMemory()
        let social = SocialStore(database: database, memory: memory)
        _social = State(initialValue: social)
        let rooms = RoomStore(social: social, database: database, memory: memory)
        _rooms = State(initialValue: rooms)
        if !Self.isHostingTests { Self.resetLiveActivityToGlassOnce() }
        let (container, usesCloud) = Self.makeModelContainer()
        modelContainer = container
        #if DEBUG
        if ScreenshotDemo.isOn {
            ScreenshotDemo.seed(container.mainContext)
            ScreenshotDemo.startSocial(social, rooms: rooms)
        }
        #endif
        _cloudSync = State(initialValue: CloudSyncMonitor(usesCloud: usesCloud, containerID: Self.cloudContainerID))
    }

    var body: some Scene {
        WindowGroup {
            if Self.isHostingTests {
                Color.clear
            } else {
                RootView()
                    .environment(controller)
                    .environment(cloudSync)
                    .environment(eggStore)
                    .environment(community)
                    .environment(social)
                    .environment(rooms)
                    .environment(network)
                    .environment(notifications)
                    .environment(photos)
                    .updateGate(update)
            }
        }
        .modelContainer(modelContainer)
    }

    /// Live Activity 預設是 Liquid Glass。以前選過 Classic 的人也換成 Glass 一次，之後想改回去還是可以。
    private static func resetLiveActivityToGlassOnce() {
        let defaults = UserDefaults.standard
        let doneKey = "liveActivityGlassReset"
        guard !defaults.bool(forKey: doneKey) else { return }
        defaults.set(LiveActivityAppearance.glass, forKey: LiveActivityAppearance.key)
        defaults.set(true, forKey: doneKey)
    }

    /// 紀錄存在 iCloud 的私人資料庫：刪掉 app 再裝回來、換一台裝置，紀錄都還在。
    /// 沒登入 iCloud 時照樣存在本機，登入後自動上傳。
    /// 回傳的 `usesCloud` 表示這次是不是真的接上了 iCloud。
    private static func makeModelContainer() -> (ModelContainer, usesCloud: Bool) {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self, EggPurchase.self])
        #if DEBUG
        if ScreenshotDemo.isOn, let demo = try? ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)) {
            return (demo, false)
        }
        #endif
        if isHostingTests, let memory = try? ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)) {
            return (memory, false)
        }
        let cloud = ModelConfiguration(schema: schema, cloudKitDatabase: .private(cloudContainerID))
        if let container = try? ModelContainer(for: schema, configurations: cloud) {
            return (container, true)
        }
        // iCloud 設定有問題時（例如簽署沒有 iCloud 權限），至少讓 app 能用本機資料打開。
        let local = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        do {
            return (try ModelContainer(for: schema, configurations: local), false)
        } catch {
            fatalError("無法建立資料庫：\(error)")
        }
    }
}
