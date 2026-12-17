import Foundation
import StoreKit
import StoreKitTest
import SwiftData
import Testing
@testable import Den

/// 真正的 StoreKit 對接：確認 StoreKitGateway 有接對。
/// 只在 iOS 27 以上、而且不是 Mac 上跑：
/// - iOS 26.3–26.5 的模擬器用 xcodebuild 跑時 SKTestSession 壞掉（Apple FB22237318），其他 26.x 沒驗證過。
/// - Mac（Designed for iPad）沒有 StoreKit 測試憑證。
/// - 剛建立或剛清空的模擬器，前幾次購買會跳出系統的「登入 Apple 帳號」而超時（Apple 的問題），同一台多跑幾次就正常。Ino 決定保留整個測試。
/// 付款流程本身的行為測試在 EggStoreTests（假付款，每個版本都跑）。
@Suite(.serialized, .timeLimit(.minutes(1)), .enabled(if: StoreKitIntegration.isAvailable))
@MainActor
struct EggStoreStoreKitTests {
    private class BundleMarker {}

    @Test func realStoreKitLoadsTheProductAndDeliversAPurchase() async throws {
        let url = try #require(Bundle(for: BundleMarker.self).url(forResource: "Den", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let schema = Schema([CharacterLibrary.self, EggPurchase.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        var collection = CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))
        #expect(collection.claimFreeEgg(color: .white) != nil)
        let library = CharacterLibrary(collection: collection)
        let context = container.mainContext
        context.insert(library)
        try context.save()

        let store = EggStore(gateway: StoreKitGateway())
        await store.load(context: context)
        #expect(store.products.count == 1)
        #expect(store.product?.id == EggStore.productID)
        #expect(store.product?.displayPrice.isEmpty == false)
        let storeKitProduct = try #require(await Product.products(for: [EggStore.productID]).first)
        #expect(storeKitProduct.type == .consumable)
        // SKTestSession 連續買消耗型商品時，偶爾把上一筆交易再回傳一次；App 會把這次標成取消，重買最多三次。
        var bought: String?
        for _ in 0..<3 where bought == nil {
            bought = await store.purchase(color: .white, library: library, context: context)
        }
        let id = try #require(bought)
        #expect(library.collection.purchasedIDs == [id])
        #expect(session.allTransactions().count == 1)
        // 交付後 App 要把交易 finish 掉，不能留在未完成清單。StoreKit 晚一點才更新清單，最多等 5 秒。
        for _ in 0..<50 where await unfinishedCount() > 0 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(await unfinishedCount() == 0)
    }

    private func unfinishedCount() async -> Int {
        var count = 0
        for await result in Transaction.unfinished {
            if case .verified(let transaction) = result, transaction.productID == EggStore.productID { count += 1 }
        }
        return count
    }
}

enum StoreKitIntegration {
    static var isAvailable: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
            && !ProcessInfo.processInfo.isiOSAppOnMac
    }
}
