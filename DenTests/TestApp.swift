import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import Den

/// 用假的 iCloud、付款和通知組出來的整個 app，給要真的打開畫面的測試用。
/// 設定寫在暫時的地方：Mac 上測試跟平常用的 Den 共用同一份資料，不能動到它。
@MainActor
final class TestApp {
    let cloud: FakeSocialCloud
    let me: FakePerson
    let container: ModelContainer
    let controller: FocusController
    let presence = FakeTimerPresence()
    /// 跟真的 app 一樣，資料庫一直都在。畫面的 `.task` 還沒收完時資料庫就不見的話，
    /// 下一個測試一存檔，iOS 26.5 的 SwiftData 會閃退。
    private static var containers: [ModelContainer] = []
    let defaults: UserDefaults
    private let eggStore = EggStore(gateway: FakePaymentGateway())
    private let community: CommunityFocusStore
    private let cloudSync = CloudSyncMonitor(usesCloud: false, containerID: "")
    private let network = NetworkMonitor()
    let subscriptions = FakePushSubscriptions()
    let permission = FakeNotificationPermission()
    private(set) lazy var notifications = NotificationSettings(subscriptions: subscriptions, permission: permission, defaults: defaults)
    let photoLibrary = FakePhotoLibrary()
    private(set) lazy var photos = PhotoExport(library: photoLibrary)

    init(me: FakePerson? = nil, container: ModelContainer? = nil) throws {
        self.me = me ?? FakePerson("myself", on: FakeSocialCloud())
        cloud = self.me.database.cloud
        defaults = try TemporaryDefaults.make()
        controller = FocusController(timer: FocusTimer(defaults: defaults), presence: presence,
                                     otherDevices: FakeOtherDevices(), defaults: defaults)
        community = CommunityFocusStore(database: FakeCommunityDatabase(), defaults: defaults)
        self.container = try container ?? ModelContainer(
            for: Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self, EggPurchase.self]),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        Self.containers.append(self.container)
    }

    /// 已經有角色、紀錄、朋友和房間的人。
    func fill() async throws {
        ScreenshotDemo.seed(container.mainContext)
        try await me.social.createProfile(handle: "myself", displayName: "Me", stats: .empty, characterID: "mochi")
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        for (a, b) in [(me, amy), (amy, me)] { #expect(await a.social.sendRequest(to: b.id)) }
        let room = try await me.rooms.createRoom(name: "Library", description: "Quiet")
        try await amy.rooms.join(room.link)
        await me.reload()
    }

    /// 極端資料：會變長的文字都塞到上限，用最寬、又不能斷行的「W」；數字放到很大。看畫面會不會被擠壞。
    func fillExtreme() async throws {
        let context = container.mainContext
        ScreenshotDemo.seed(context)
        for tag in try context.fetch(FetchDescriptor<FocusTag>()) {
            tag.name = Extreme.text(CharacterCollection.maxNameLength - 1) + "\(tag.order)"
        }
        let library = try #require(CharacterLibrary.current(in: context))
        var collection = library.collection
        for id in collection.ownedIDs { collection.rename(id, to: Extreme.text(CharacterCollection.maxNameLength)) }
        library.collection = collection

        // 很久以前的一大段：等級和總時數變得很大。
        let tag = try context.fetch(FetchDescriptor<FocusTag>()).first
        let longAgo = Date.now.addingTimeInterval(-Extreme.hugeSeconds - 86_400)
        context.insert(FocusSession(startedAt: longAgo, endedAt: longAgo.addingTimeInterval(Extreme.hugeSeconds), tag: tag, characterID: "raymii"))
        // 今天很多段：次數變三位數。
        let now = Date.now
        let shifted = DayBoundary.current.shift(now)
        let dayStart = Calendar.current.startOfDay(for: shifted).addingTimeInterval(now.timeIntervalSince(shifted))
        let first = max(dayStart, now.addingTimeInterval(-800))
        for index in 0..<120 {
            let start = first.addingTimeInterval(Double(index) * 6)
            context.insert(FocusSession(startedAt: start, endedAt: start.addingTimeInterval(5), tag: tag, characterID: "raymii"))
        }
        try context.save()

        let stats = PublicStats(todaySeconds: 86_340, todayEnds: .distantFuture, weekSeconds: 604_000, weekEnds: .distantFuture,
                                level: Int(Extreme.hugeSeconds / Level.secondsPerLevel), monthSeconds: 2_600_000, monthEnds: .distantFuture)
        try await me.social.createProfile(handle: Extreme.handle("m"), displayName: Extreme.text(HandleRules.nameLength.upperBound),
                                          stats: stats, characterID: "mochi")
        let friend = FakePerson("amy", on: cloud)
        try await friend.social.createProfile(handle: Extreme.handle("a"), displayName: Extreme.text(HandleRules.nameLength.upperBound),
                                              stats: stats, characterID: "pingu")
        await friend.social.load()
        for (a, b) in [(me, friend), (friend, me)] { #expect(await a.social.sendRequest(to: b.id)) }
        let room = try await me.rooms.createRoom(name: Extreme.text(HandleRules.nameLength.upperBound),
                                                 description: Extreme.text(RoomRules.descriptionLength.upperBound))
        try await friend.rooms.join(room.link)
        await me.reload()
    }

    func wrap(_ view: some View) -> some View {
        view
            .environment(controller)
            .environment(cloudSync)
            .environment(eggStore)
            .environment(community)
            .environment(me.social)
            .environment(me.rooms)
            .environment(network)
            .environment(notifications)
            .environment(photos)
            .modelContainer(container)
            .defaultAppStorage(defaults)
    }

    /// 在真的視窗裡打開，做完 `body` 收掉。
    func show(_ view: some View, _ body: (UIWindow) async throws -> Void) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: wrap(view))
        window.isHidden = false
        defer { window.isHidden = true }
        try await body(window)
    }
}

extension UIImage {
    /// `scripts/check` 給了資料夾就存成 PNG（`DEN_SCREENSHOTS`），沒給就不存。
    func saveScreenshot(named name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["DEN_SCREENSHOTS"] else { return }
        guard let png = pngData() else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}

extension UIWindow {
    func saveScreenshot(named name: String) throws {
        try UIGraphicsImageRenderer(bounds: bounds).image { _ in
            drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        .saveScreenshot(named: name)
    }

    /// 畫面上某一點的顏色（RGBA，各 0–255）。
    func color(at point: CGPoint) -> [UInt8] {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let drawn = pixel.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            // UIKit 的座標原點在左上角。
            context.translateBy(x: -point.x, y: point.y + 1)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            return drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        return drawn ? pixel : []
    }

    /// 畫面上有幾種顏色（縮小後算）。只有一種就是什麼都沒畫出來。
    var colorCount: Int {
        let size = CGSize(width: 60, height: 120)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        guard let data = image.cgImage?.dataProvider?.data as Data? else { return 0 }
        return Set(stride(from: 0, to: data.count - 3, by: 4).map { data[$0..<$0 + 4] }).count
    }
}

/// 極端值：最寬又不能斷行的字、很大的數字。
enum Extreme {
    static let hugeSeconds: TimeInterval = 100_000 * 3600

    static func text(_ length: Int) -> String { String(repeating: "W", count: length) }

    /// ID 只能小寫英數和底線；結尾不同，兩個人才不會撞名。
    static func handle(_ last: Character) -> String {
        String(repeating: "w", count: HandleRules.handleLength.upperBound - 1) + String(last)
    }
}
