import Foundation
import StoreKit
import StoreKitTest
import SwiftData
import Testing
@testable import Den

/// 真正的 StoreKit 對接：確認 StoreKitGateway 有接對。
/// iOS 26.3–26.5 的模擬器用 xcodebuild 跑時 SKTestSession 壞掉（Apple FB22237318），Mac 上也沒有測試憑證。
/// 其他 26.x 沒驗證過，所以一律只在 iOS 27 以上跑。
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

        let store = EggStore()
        await store.load(context: context)
        #expect(store.products.count == 1)
        #expect(store.product?.id == EggStore.productID)
        #expect(store.product?.displayPrice.isEmpty == false)
        #expect(store.product?.isConsumable == true)
        // SKTestSession 連續買消耗型商品時，偶爾把上一筆交易再回傳一次；App 會把這次標成取消，重買最多三次。
        var bought: String?
        for _ in 0..<3 where bought == nil {
            bought = await store.purchase(color: .white, library: library, context: context)
        }
        let id = try #require(bought)
        #expect(library.collection.purchasedIDs == [id])
        #expect(session.allTransactions().count == 1)
        // 交付後 App 要把交易 finish 掉，不能留在未完成清單。
        var unfinished = 0
        for await _ in Transaction.unfinished { unfinished += 1 }
        #expect(unfinished == 0)
    }
}

enum StoreKitIntegration {
    static var isAvailable: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
            && !ProcessInfo.processInfo.isiOSAppOnMac
    }
}
