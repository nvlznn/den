import Foundation
import StoreKit
import StoreKitTest
import SwiftData
import Testing
@testable import Den

// 購買卡住時（例如找不到畫面掛確認視窗）一分鐘就失敗，不要讓 CI 一直等。
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
struct EggStoreTests {
    private class BundleMarker {}

    private func session() throws -> SKTestSession {
        let url = try #require(Bundle(for: BundleMarker.self).url(forResource: "Den", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        return session
    }

    /// 一開始擁有兩隻：白蛋是免費的第一顆，黑蛋用 5 個朋友換（只有第一顆免費）。
    private func fixture(ids: [String] = PetSprites.characters.map(\.id)) throws -> (ModelContainer, CharacterLibrary) {
        let schema = Schema([CharacterLibrary.self, EggPurchase.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        var collection = CharacterCollection(shuffledIDs: ids)
        let free = collection.claimFreeEgg(color: .white)
        let earned = collection.claimFriendEgg(color: .black, friendCount: CharacterCollection.friendsPerEgg)
        #expect(free != nil && earned != nil)
        let library = CharacterLibrary(collection: collection)
        container.mainContext.insert(library)
        try container.mainContext.save()
        return (container, library)
    }

    @Test func oneConsumableCanBeBoughtFourTimesAndStopsAtCapacity() async throws {
        let session = try session()
        defer { session.clearTransactions() }
        // 白、黑各三隻的小圖鑑：起始兩隻，再買四顆就滿。
        let ids = Array(EggColor.white.characterIDs.prefix(3)) + Array(EggColor.black.characterIDs.prefix(3))
        let (container, library) = try fixture(ids: ids)
        let context = container.mainContext
        let store = EggStore()
        await store.load(context: context)
        #expect(store.products.count == 1)
        #expect(store.product?.id == "dev.noky.den.egg")
        #expect(store.product?.type == .consumable)
        for color in [EggColor.white, .black, .white, .black] {
            // SKTestSession 連續買消耗型商品時，偶爾把上一筆交易再回傳一次（沒有新付款）。
            // App 會把這次的紀錄標成取消、不預留；這裡重買一次，最多三次。
            var bought: String?
            for _ in 0..<3 where bought == nil {
                bought = await store.purchase(color: color, library: library, context: context)
            }
            let id = try #require(bought)
            #expect(color.characterIDs.contains(id))
        }
        #expect(library.collection.isFull)
        #expect(library.collection.ownedIDs.count == 6)
        #expect(library.collection.purchasedIDs.count == 4)
        let fifth = await store.purchase(color: .white, library: library, context: context)
        #expect(fifth == nil)
        #expect(session.allTransactions().count == 4)
        let receipts = try context.fetch(FetchDescriptor<EggPurchase>())
        let delivered = receipts.filter(\.isDelivered)
        #expect(delivered.count == 4)
        #expect(Set(delivered.map(\.transactionID)).count == 4)
        // 重買留下的取消紀錄不會卡住任何角色。
        #expect(EggPurchase.reservedIDs(in: receipts).isEmpty)
    }

    @Test func cancellationDoesNotGrantOrReserveAnEgg() async throws {
        let session = try session()
        defer { session.clearTransactions() }
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = EggStore()
        await store.load(context: context)
        try await session.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)
        let result = await store.purchase(color: .white, library: library, context: context)
        #expect(result == nil)
        #expect(library.collection.ownedIDs.count == 2)
        let receipts = try context.fetch(FetchDescriptor<EggPurchase>())
        #expect(EggPurchase.reservedIDs(in: receipts).isEmpty)
        #expect(receipts.allSatisfy { !$0.isDelivered })
    }

    @Test func unfinishedPaymentRecoversAndDuplicateDeliveryGrantsOnce() async throws {
        let session = try session()
        defer { session.clearTransactions() }
        let (container, library) = try fixture()
        let context = container.mainContext
        let id = try #require(library.collection.characterID(for: library.collection.nextPaidEgg(of: .black)!))
        let intent = EggPurchase(color: .black, characterID: id)
        context.insert(intent)
        try context.save()
        let transaction = try await session.buyProduct(identifier: EggStore.productID, options: [.appAccountToken(intent.id)])
        let store = EggStore()
        await store.load(context: context)
        // 剛建的交易要一下子才會出現在「未完成」清單裡（測試一起跑、機器忙的時候更慢）。
        for _ in 0..<40 where !intent.isDelivered {
            await store.retryUnfinished(context: context)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(intent.isDelivered)
        #expect(library.collection.purchasedIDs == [id])
        #expect(store.deliver(transaction, context: context))
        #expect(store.deliver(transaction, context: context))
        #expect(library.collection.ownedIDs.count == 3)
        #expect(try context.fetchCount(FetchDescriptor<EggPurchase>()) == 1)
        // A fresh context reads the same saved receipt and character grant.
        let reopened = ModelContext(container)
        let restored = try #require(CharacterLibrary.current(in: reopened))
        #expect(restored.collection.purchasedIDs == [id])
        #expect(try reopened.fetch(FetchDescriptor<EggPurchase>()).first?.transactionID == String(transaction.id))
        await transaction.finish()
    }

    @Test func approvedPendingPurchaseRetainsTheChosenColor() async throws {
        let session = try session()
        defer { session.clearTransactions() }
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = EggStore()
        await store.load(context: context)
        session.askToBuyEnabled = true
        let result = await store.purchase(color: .black, library: library, context: context)
        #expect(result == nil)
        #expect(library.collection.ownedIDs.count == 2)
        let intent = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        #expect(intent.state == "pending")
        #expect(intent.reservesCharacter)
        let pending = try #require(session.allTransactions().first)
        try session.approveAskToBuyTransaction(identifier: pending.identifier)
        for _ in 0..<40 where !intent.isDelivered {
            await store.retryUnfinished(context: context)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(intent.isDelivered)
        #expect(EggColor.black.characterIDs.contains(intent.characterID))
        #expect(library.collection.purchasedIDs == [intent.characterID])
    }

    @Test func missingCloudIntentWaitsAndRetriesWithoutLosingPayment() async throws {
        let session = try session()
        defer { session.clearTransactions() }
        let (container, library) = try fixture()
        let context = container.mainContext
        let token = UUID()
        let transaction = try await session.buyProduct(identifier: EggStore.productID, options: [.appAccountToken(token)])
        let store = EggStore()
        await store.load(context: context)
        #expect(!store.deliver(transaction, context: context))
        #expect(library.collection.purchasedIDs.isEmpty)
        let id = try #require(library.collection.characterID(for: library.collection.nextPaidEgg(of: .white)!))
        let intent = EggPurchase(color: .white, characterID: id)
        intent.id = token
        context.insert(intent)
        try context.save()
        await store.retryUnfinished(context: context)
        #expect(intent.isDelivered)
        #expect(library.collection.purchasedIDs == [id])
    }

    @Test func refundRemovesOnlyThatGrantAndKeepsExistingProgress() async throws {
        let session = try session()
        defer { session.clearTransactions() }
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = EggStore()
        await store.load(context: context)
        let id = try #require(await store.purchase(color: .white, library: library, context: context))
        var collection = library.collection
        _ = collection.hatch(id)
        library.collection = collection
        try context.save()
        let receipt = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        let purchase = try #require(session.allTransactions().first)
        try session.refundTransaction(identifier: purchase.identifier)
        for _ in 0..<40 where !receipt.revoked {
            await store.retryUnfinished(context: context)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(receipt.revoked)
        #expect(library.collection.purchasedIDs.isEmpty)
        #expect(library.collection.ownedIDs.count == 2)
        #expect(library.collection.revealed.contains(id))
    }

}
