import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import Den

/// 在真正的視窗裡把「角色列表 → Add Egg」兩層 Sheet 彈出來，環境物件跟 `DenApp` 一樣只在最上層提供。
/// 缺環境物件時 SwiftUI 會直接中止（Mac 上按 Add Egg 閃退過），測試程序死掉就是失敗。
/// 注意：這個閃退只在 Mac（Designed for iPad）上重現，iPhone 模擬器上就算改回 `.sheet` 也會過，那邊只是冒煙測試。
/// 真正的把關是 Mac 目的地：`xcodebuild test -destination 'platform=macOS,arch=arm64,variant=Designed for iPad'`（發版前在本機跑），
/// 以及 CI 的 grep 檢查（不准直接用 `.sheet(` 等）。
@Suite(.serialized)
@MainActor
struct AddEggSheetPresentationTests {
    /// 只彈一層：Add Egg 直接當第一層 Sheet。
    fileprivate struct SingleHarness: View {
        let library: CharacterLibrary
        @State private var shown = true
        @State private var characterID = "mochi"

        var body: some View {
            Color.clear.appSheet(isPresented: $shown) {
                AddEggSheet(library: library, selectedCharacterID: $characterID)
            }
        }
    }

    /// 彈兩層：角色列表（第一層）裡再彈 Add Egg，跟 app 裡一樣。
    fileprivate struct NestedHarness: View {
        let library: CharacterLibrary
        @State private var outer = true
        @State private var inner = true
        @State private var characterID = "mochi"

        var body: some View {
            Color.clear
                .appSheet(isPresented: $outer) {
                    NavigationStack {
                        List { Text("Characters") }
                            .appSheet(isPresented: $inner) {
                                AddEggSheet(library: library, selectedCharacterID: $characterID)
                            }
                    }
                }
        }
    }

    /// 從 `appPopover` 彈出、而且內容讀環境物件的畫面。
    fileprivate struct PopoverContent: View {
        @Environment(EggStore.self) private var store
        @Environment(SocialStore.self) private var social

        var body: some View {
            // 兩個物件都讀：少任何一個，Mac 上就會中止。
            Text("\(String(describing: type(of: store))) \(String(describing: type(of: social)))")
                .padding()
                .presentationCompactAdaptation(.popover)
        }
    }

    fileprivate struct PopoverHarness: View {
        @State private var shown = true

        var body: some View {
            Color.clear.appPopover(isPresented: $shown) { PopoverContent() }
        }
    }

    private func window() throws -> UIWindow {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try #require(scenes.first, "test host has no window scene")
        if let existing = scene.windows.first { return existing }
        let created = UIWindow(windowScene: scene)
        created.makeKeyAndVisible()
        return created
    }

    private func present<Content: View>(depth: Int, inspect: (UIViewController) -> Void = { _ in }, _ content: (CharacterLibrary) -> Content) async throws {
        guard depth > 0 else {
            Issue.record("depth must be at least 1")
            return
        }
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self, EggPurchase.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        var collection = CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))
        let free = collection.claimFreeEgg(color: .white)
        #expect(free != nil)
        let library = CharacterLibrary(collection: collection)
        container.mainContext.insert(library)
        try container.mainContext.save()

        let social = SocialStore()
        let root = content(library)
            .environment(EggStore())
            .environment(social)
            .environment(RoomStore(social: social))
            .environment(CommunityFocusStore())
            .environment(NetworkMonitor())
            .modelContainer(container)

        let host = UIHostingController(rootView: root)
        let window = try window()
        let previous = window.rootViewController
        window.rootViewController = host
        window.makeKeyAndVisible()

        // 只算 sheet；StoreKit 失敗時冒出的警示框不算。
        func presentedDepth() -> Int {
            var count = 0
            var top: UIViewController? = host
            while let next = top?.presentedViewController {
                if !(next is UIAlertController) { count += 1 }
                top = next
            }
            return count
        }
        // 先收掉所有 sheet 再換回原本的根畫面，避免影響下一個測試。
        // 不拋錯：測試失敗或被取消時也要收乾淨。轉場中的 dismiss 會被 UIKit 略過，所以每輪都再試一次。
        func tearDown() async {
            for _ in 0..<20 where host.presentedViewController != nil {
                host.dismiss(animated: false)
                try? await Task.sleep(for: .milliseconds(100))
            }
            if host.presentedViewController != nil { Issue.record("Sheets were still presented after teardown") }
            window.rootViewController = previous
        }

        do {
            // 等 Sheet 一層層彈出來（最多 10 秒）。
            for _ in 0..<100 where presentedDepth() < depth {
                try await Task.sleep(for: .milliseconds(100))
            }
            let appeared = presentedDepth()
            guard appeared >= depth else {
                Issue.record("Waited 10 s: only \(appeared) of \(depth) sheet levels appeared")
                await tearDown()
                return
            }
            // 內容的 body 比 sheet 出現晚一點才第一次求值；缺環境物件的閃退就在這時發生。
            try await Task.sleep(for: .seconds(2))
            #expect(presentedDepth() == depth, "Expected exactly \(depth) sheet level(s)")
            if let top = host.presentedViewController { inspect(top) }
        } catch {
            await tearDown()
            throw error
        }
        await tearDown()
    }
}

extension AddEggSheetPresentationTests {
    @Test func addEggSheetOpensAsASingleSheet() async throws {
        try await present(depth: 1) { SingleHarness(library: $0) }
    }

    @Test func addEggSheetOpensInsideTheCharacterSheet() async throws {
        try await present(depth: 2) { NestedHarness(library: $0) }
    }

    @Test func popoverContentCanReadEnvironmentObjects() async throws {
        try await present(depth: 1, inspect: { top in
            // 手機寬度下也要維持 popover，不能被改成 sheet（HomeView 的標籤選單靠這個）。
            #expect(top.modalPresentationStyle == .popover)
        }) { _ in PopoverHarness() }
    }
}
