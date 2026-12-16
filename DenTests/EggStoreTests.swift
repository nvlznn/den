import Foundation
import SwiftData
import Testing
@testable import Den

/// 付款流程用假付款測：不碰 StoreKit，所以在任何 iOS 版本結果都一樣。
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
struct EggStoreTests {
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

    private func loadedStore(_ gateway: FakePaymentGateway, context: ModelContext) async -> EggStore {
        let store = EggStore(gateway: gateway)
        await store.load(context: context)
        return store
    }

    @Test func oneConsumableCanBeBoughtFourTimesAndStopsAtCapacity() async throws {
        let gateway = FakePaymentGateway()
        // 白、黑各三隻的小圖鑑：起始兩隻，再買四顆就滿。
        let ids = Array(EggColor.white.characterIDs.prefix(3)) + Array(EggColor.black.characterIDs.prefix(3))
        let (container, library) = try fixture(ids: ids)
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        #expect(store.products.count == 1)
        #expect(store.product?.id == "dev.noky.den.egg")
        #expect(store.product?.displayPrice == "$0.99")
        for color in [EggColor.white, .black, .white, .black] {
            let id = try #require(await store.purchase(color: color, library: library, context: context))
            #expect(color.characterIDs.contains(id))
        }
        #expect(library.collection.isFull)
        #expect(library.collection.ownedIDs.count == 6)
        #expect(library.collection.purchasedIDs.count == 4)
        let fifth = await store.purchase(color: .white, library: library, context: context)
        #expect(fifth == nil)
        #expect(gateway.records.count == 4)
        #expect(gateway.finishedCount == 4)
        let receipts = try context.fetch(FetchDescriptor<EggPurchase>())
        let delivered = receipts.filter(\.isDelivered)
        #expect(delivered.count == 4)
        #expect(Set(delivered.map(\.transactionID)).count == 4)
        #expect(EggPurchase.reservedIDs(in: receipts, at: .now).isEmpty)
    }

    @Test func cancellationDoesNotGrantOrReserveAnEgg() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .cancel
        let result = await store.purchase(color: .white, library: library, context: context)
        #expect(result == nil)
        #expect(library.collection.ownedIDs.count == 2)
        let receipts = try context.fetch(FetchDescriptor<EggPurchase>())
        #expect(EggPurchase.reservedIDs(in: receipts, at: .now).isEmpty)
        #expect(receipts.allSatisfy { !$0.isDelivered })
    }

    @Test func failedPurchaseDoesNotGrantOrReserveAnEgg() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .fail
        let result = await store.purchase(color: .white, library: library, context: context)
        #expect(result == nil)
        #expect(store.message != nil)
        #expect(library.collection.ownedIDs.count == 2)
        let receipts = try context.fetch(FetchDescriptor<EggPurchase>())
        #expect(EggPurchase.reservedIDs(in: receipts, at: .now).isEmpty)
        #expect(receipts.allSatisfy { !$0.isDelivered })
    }

    @Test func staleTransactionIsNotTreatedAsANewPayment() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        let first = try #require(await store.purchase(color: .white, library: library, context: context))
        // 付款系統把上一筆交易再回傳一次：沒有新的付款，這顆蛋不能一直被預留。
        gateway.behavior = .returnPrevious
        let second = await store.purchase(color: .white, library: library, context: context)
        #expect(second == nil)
        #expect(library.collection.purchasedIDs == [first])
        let receipts = try context.fetch(FetchDescriptor<EggPurchase>())
        #expect(receipts.count == 2)
        #expect(receipts.filter(\.isDelivered).count == 1)
        #expect(EggPurchase.reservedIDs(in: receipts, at: .now).isEmpty)
    }

    @Test func unfinishedPaymentRecoversAndDuplicateDeliveryGrantsOnce() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let id = try #require(library.collection.characterID(for: library.collection.nextPaidEgg(of: .black)!))
        let intent = EggPurchase(color: .black, characterID: id)
        context.insert(intent)
        try context.save()
        let transaction = gateway.buy(token: intent.id)
        let store = await loadedStore(gateway, context: context)
        #expect(intent.isDelivered)
        #expect(library.collection.purchasedIDs == [id])
        #expect(gateway.finishedCount == 1)
        #expect(store.deliver(transaction, context: context))
        #expect(store.deliver(transaction, context: context))
        #expect(library.collection.ownedIDs.count == 3)
        #expect(try context.fetchCount(FetchDescriptor<EggPurchase>()) == 1)
        // A fresh context reads the same saved receipt and character grant.
        let reopened = ModelContext(container)
        let restored = try #require(CharacterLibrary.current(in: reopened))
        #expect(restored.collection.purchasedIDs == [id])
        #expect(try reopened.fetch(FetchDescriptor<EggPurchase>()).first?.transactionID == String(transaction.id))
    }

    @Test func approvedPendingPurchaseRetainsTheChosenColor() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .pending
        let result = await store.purchase(color: .black, library: library, context: context)
        #expect(result == nil)
        #expect(library.collection.ownedIDs.count == 2)
        let intent = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        #expect(intent.state == "pending")
        #expect(intent.reservesCharacter(at: .now))
        gateway.approvePending()
        await store.retryUnfinished(context: context)
        #expect(intent.isDelivered)
        #expect(EggColor.black.characterIDs.contains(intent.characterID))
        #expect(library.collection.purchasedIDs == [intent.characterID])
    }

    @Test func approvalPushedWhileOpenIsDelivered() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .pending
        _ = await store.purchase(color: .white, library: library, context: context)
        let intent = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        gateway.emit(gateway.approvePending())
        for _ in 0..<40 where !intent.isDelivered {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(intent.isDelivered)
        #expect(library.collection.purchasedIDs == [intent.characterID])
        #expect(gateway.finishedCount == 1)
    }

    @Test func missingCloudIntentWaitsAndRetriesWithoutLosingPayment() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let token = UUID()
        let transaction = gateway.buy(token: token)
        let store = await loadedStore(gateway, context: context)
        #expect(!store.deliver(transaction, context: context))
        #expect(library.collection.purchasedIDs.isEmpty)
        #expect(gateway.finishedCount == 0)
        let id = try #require(library.collection.characterID(for: library.collection.nextPaidEgg(of: .white)!))
        let intent = EggPurchase(color: .white, characterID: id)
        intent.id = token
        context.insert(intent)
        try context.save()
        await store.retryUnfinished(context: context)
        #expect(intent.isDelivered)
        #expect(library.collection.purchasedIDs == [id])
        #expect(gateway.finishedCount == 1)
    }

    @Test func refundRemovesOnlyThatGrantAndKeepsExistingProgress() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        let id = try #require(await store.purchase(color: .white, library: library, context: context))
        var collection = library.collection
        _ = collection.hatch(id)
        library.collection = collection
        try context.save()
        let receipt = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        gateway.refund(try #require(gateway.records.first).id)
        await store.retryUnfinished(context: context)
        #expect(receipt.revoked)
        #expect(library.collection.purchasedIDs.isEmpty)
        #expect(library.collection.ownedIDs.count == 2)
        #expect(library.collection.revealed.contains(id))
    }

    @Test func unavailableStoreShowsMessageAndStartsNoPurchase() async throws {
        let gateway = FakePaymentGateway()
        gateway.loadFails = true
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        #expect(store.product == nil)
        #expect(store.message != nil)
        let result = await store.purchase(color: .white, library: library, context: context)
        #expect(result == nil)
        #expect(try context.fetchCount(FetchDescriptor<EggPurchase>()) == 0)
        #expect(gateway.records.isEmpty)
    }

    @Test func unverifiedPurchaseIsNotDeliveredAndReleasesTheEgg() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .unverified
        let result = await store.purchase(color: .white, library: library, context: context)
        #expect(result == nil)
        #expect(store.message == String(localized: "Purchase verification failed."))
        let intent = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        #expect(intent.state == "cancelled")
        #expect(!intent.reservesCharacter(at: .now))
        #expect(library.collection.ownedIDs.count == 2)
    }

    @Test func unknownOutcomeShowsAMessageAndKeepsTheEggReserved() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .unknown
        let result = await store.purchase(color: .white, library: library, context: context)
        #expect(result == nil)
        #expect(store.message == String(localized: "Purchase failed."))
        let intent = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        #expect(intent.state == "requested")
        #expect(intent.reservesCharacter(at: .now))
        // 不知道有沒有扣款：款項之後到了，依 token 補交付。
        gateway.buy(token: intent.id)
        await store.retryUnfinished(context: context)
        #expect(intent.isDelivered)
        #expect(library.collection.purchasedIDs == [intent.characterID])
    }

    @Test func legacyPurchasesAreRestoredOnLoadUnlessRefunded() async throws {
        let gateway = FakePaymentGateway()
        let (container, _) = try fixture()
        let context = container.mainContext
        // 舊版商品只經由「目前權益」這條路回來，確認 load() 有讀它。
        gateway.hidesLegacyFromHistory = true
        let kept = EggSlot(color: .white, number: 1)
        let refunded = EggSlot(color: .black, number: 1)
        gateway.buy(token: nil, productID: kept.productID)
        let refundedTransaction = gateway.buy(token: nil, productID: refunded.productID)
        gateway.refund(refundedTransaction.id)
        let store = await loadedStore(gateway, context: context)
        #expect(store.legacyEggs == [kept])
    }

    @Test func refundPushedWhileOpenRevokesTheGrant() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        _ = try #require(await store.purchase(color: .white, library: library, context: context))
        let receipt = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        let id = try #require(gateway.records.first).id
        gateway.refund(id)
        gateway.emit(try #require(gateway.current(id)))
        for _ in 0..<40 where !receipt.revoked {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(receipt.revoked)
        #expect(library.collection.purchasedIDs.isEmpty)
        // 監聽器只持有弱引用：store 要活到等待結束。
        withExtendedLifetime(store) {}
    }

    @Test func updateReceivedBeforeLoadIsDeliveredByLoad() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let id = try #require(library.collection.characterID(for: library.collection.nextPaidEgg(of: .black)!))
        let intent = EggPurchase(color: .black, characterID: id)
        context.insert(intent)
        try context.save()
        let store = EggStore(gateway: gateway)
        gateway.emit(gateway.buy(token: intent.id))
        try await Task.sleep(for: .milliseconds(200))
        // 還沒 load：更新被擱著，沒有交付、也沒有 finish。
        #expect(!intent.isDelivered)
        #expect(gateway.finishedCount == 0)
        await store.load(context: context)
        #expect(intent.isDelivered)
        #expect(gateway.finishedCount == 1)
    }

    /// 付款設定檔把蛋定義成消耗型：設成非消耗型的話，第一次買完就不能再買。每個 iOS 版本都檢查。
    @Test func storeKitConfigurationDeclaresTheEggAsConsumable() throws {
        final class BundleMarker {}
        let url = try #require(Bundle(for: BundleMarker.self).url(forResource: "Den", withExtension: "storekit"))
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let products = try #require(json["products"] as? [[String: Any]])
        let egg = try #require(products.first { $0["productID"] as? String == EggStore.productID })
        #expect(egg["type"] as? String == "Consumable")
    }

    /// 驗證失敗那筆款項若之後以驗證過的身分到達，而角色已被第二次購買佔走：補交付改配同色的另一隻，不重複。
    @Test func lateTransactionForAReleasedEggGetsAnotherCharacterOfTheSameColor() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .unverified
        _ = await store.purchase(color: .white, library: library, context: context)
        let first = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        let firstCharacter = first.characterID
        gateway.behavior = .succeed
        let second = try #require(await store.purchase(color: .white, library: library, context: context))
        #expect(second == firstCharacter)
        gateway.buy(token: first.id)
        await store.retryUnfinished(context: context)
        #expect(first.isDelivered)
        #expect(first.characterID != second)
        #expect(EggColor.white.characterIDs.contains(first.characterID))
        #expect(library.collection.purchasedIDs == [second, first.characterID])
        #expect(Set(try context.fetch(FetchDescriptor<EggPurchase>()).filter(\.isDelivered).map(\.characterID)).count == 2)
    }

    /// 購買丟錯（但之後才扣款）也一樣：取消的那筆晚到時，角色被佔走就改配另一隻。
    @Test func lateTransactionAfterAThrownPurchaseDoesNotDuplicateACharacter() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .fail
        _ = await store.purchase(color: .black, library: library, context: context)
        let first = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        gateway.behavior = .succeed
        let second = try #require(await store.purchase(color: .black, library: library, context: context))
        gateway.buy(token: first.id)
        await store.retryUnfinished(context: context)
        #expect(first.isDelivered)
        #expect(first.characterID != second)
        #expect(library.collection.purchasedIDs.count == 2)
    }

    @Test func missingProductCancelsThePurchaseWithAMessage() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .productMissing
        let result = await store.purchase(color: .white, library: library, context: context)
        #expect(result == nil)
        #expect(store.message == String(localized: "Purchase failed."))
        let receipts = try context.fetch(FetchDescriptor<EggPurchase>())
        #expect(receipts.count == 1)
        #expect(EggPurchase.reservedIDs(in: receipts, at: .now).isEmpty)
        #expect(gateway.records.isEmpty)
    }

    /// 跨裝置：另一台已經交付，圖鑑先同步過來、這張收據還停在 requested。同一筆款項在這台交付時，要保留原本那隻，不能再配第二隻。
    @Test func grantSyncedAheadOfItsReceiptIsNotTreatedAsTaken() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let id = try #require(library.collection.characterID(for: library.collection.nextPaidEgg(of: .white)!))
        let intent = EggPurchase(color: .white, characterID: id)
        context.insert(intent)
        var collection = library.collection
        collection.purchasedIDs.insert(id)
        library.collection = collection
        try context.save()
        gateway.buy(token: intent.id)
        _ = await loadedStore(gateway, context: context)
        #expect(intent.isDelivered)
        #expect(intent.characterID == id)
        #expect(library.collection.purchasedIDs == [id])
        #expect(gateway.finishedCount == 1)
    }

    /// 同色用完了：晚到的款項改配別的顏色，不能付了錢卻沒東西。
    @Test func lateTransactionFallsBackToAnotherColorWhenItsColorIsFull() async throws {
        let gateway = FakePaymentGateway()
        let ids = Array(EggColor.white.characterIDs.prefix(3)) + Array(EggColor.black.characterIDs.prefix(3))
        let (container, library) = try fixture(ids: ids)
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .unverified
        _ = await store.purchase(color: .white, library: library, context: context)
        let first = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        gateway.behavior = .succeed
        _ = try #require(await store.purchase(color: .white, library: library, context: context))
        _ = try #require(await store.purchase(color: .white, library: library, context: context))
        gateway.buy(token: first.id)
        await store.retryUnfinished(context: context)
        #expect(first.isDelivered)
        #expect(EggColor.black.characterIDs.contains(first.characterID))
        #expect(library.collection.purchasedIDs.count == 3)
        #expect(gateway.finishedCount == 3)
    }

    /// 圖鑑完全滿了：不結案、不吞掉款項，讓它留在 Apple 那邊，並顯示訊息。
    @Test func lateTransactionWithNoFreeCharacterIsNotFinished() async throws {
        let gateway = FakePaymentGateway()
        let ids = Array(EggColor.white.characterIDs.prefix(2)) + Array(EggColor.black.characterIDs.prefix(2))
        let (container, library) = try fixture(ids: ids)
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .unverified
        _ = await store.purchase(color: .white, library: library, context: context)
        let first = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        gateway.behavior = .succeed
        _ = try #require(await store.purchase(color: .white, library: library, context: context))
        _ = try #require(await store.purchase(color: .black, library: library, context: context))
        #expect(library.collection.isFull)
        gateway.buy(token: first.id)
        await store.retryUnfinished(context: context)
        #expect(!first.isDelivered)
        #expect(store.message == String(localized: "Collection full. Purchase saved by Apple."))
        // 每次回到前景都會重試：不重複跳提示，也一直不結案。
        store.message = nil
        await store.retryUnfinished(context: context)
        #expect(store.message == nil)
        #expect(!first.isDelivered)
        #expect(gateway.finishedCount == 2)
        #expect(library.collection.purchasedIDs.count == 2)
    }

    /// 已交付又被退款的收據，之後角色被別筆購買拿走時，不能被悄悄改寫成另一隻。
    @Test func refundedReceiptKeepsItsCharacterWhenReprocessed() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        let refundedCharacter = try #require(await store.purchase(color: .white, library: library, context: context))
        let refunded = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        gateway.refund(try #require(gateway.records.first).id)
        await store.retryUnfinished(context: context)
        #expect(refunded.revoked)
        // 那隻空出來了，第二筆購買拿到同一隻。
        let second = try #require(await store.purchase(color: .white, library: library, context: context))
        #expect(second == refundedCharacter)
        await store.retryUnfinished(context: context)
        #expect(refunded.characterID == refundedCharacter)
        #expect(refunded.revoked)
        #expect(library.collection.purchasedIDs == [second])
    }

    /// 圖鑑裡有別台買的角色、但那張收據還沒同步過來：換角色時不能挑到它，不然兩筆款項只得到一隻。
    @Test func replacementNeverPicksAGrantWhoseReceiptHasNotSynced() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .unverified
        _ = await store.purchase(color: .white, library: library, context: context)
        let late = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        gateway.behavior = .succeed
        let second = try #require(await store.purchase(color: .white, library: library, context: context))
        var collection = library.collection
        let synced = try #require(collection.order.first {
            EggColor.white.characterIDs.contains($0) && !collection.ownedIDs.contains($0)
        })
        collection.purchasedIDs.insert(synced)
        library.collection = collection
        try context.save()
        gateway.buy(token: late.id)
        await store.retryUnfinished(context: context)
        #expect(late.isDelivered)
        #expect(late.characterID != synced && late.characterID != second)
        #expect(library.collection.purchasedIDs.count == 3)
    }

    /// 圖鑑滿了，而從沒交付過的款項已被退款：不需要角色，直接結案，不提示。
    @Test func refundOfAnUndeliveredPaymentIsFinishedEvenWhenFull() async throws {
        let gateway = FakePaymentGateway()
        let ids = Array(EggColor.white.characterIDs.prefix(2)) + Array(EggColor.black.characterIDs.prefix(2))
        let (container, library) = try fixture(ids: ids)
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .unverified
        _ = await store.purchase(color: .white, library: library, context: context)
        let late = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        gateway.behavior = .succeed
        _ = try #require(await store.purchase(color: .white, library: library, context: context))
        _ = try #require(await store.purchase(color: .black, library: library, context: context))
        store.message = nil
        gateway.refund(gateway.buy(token: late.id).id)
        await store.retryUnfinished(context: context)
        #expect(late.revoked)
        #expect(store.message == nil)
        #expect(gateway.finishedCount == 3)
        #expect(library.collection.isFull)
    }

    /// 家長拒絕時 Apple 不會通知：過期後放掉角色；之後才核准的款項仍然會交付。
    @Test func expiredPendingPurchaseReleasesTheEggButIsStillDelivered() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let store = await loadedStore(gateway, context: context)
        gateway.behavior = .pending
        _ = await store.purchase(color: .white, library: library, context: context)
        let intent = try #require(context.fetch(FetchDescriptor<EggPurchase>()).first)
        let expiry = intent.createdAt.addingTimeInterval(EggPurchase.reservationLifetime)
        #expect(intent.reservesCharacter(at: expiry.addingTimeInterval(-1)))
        #expect(!intent.reservesCharacter(at: expiry))
        intent.createdAt = .now.addingTimeInterval(-EggPurchase.reservationLifetime)
        gateway.behavior = .succeed
        let second = try #require(await store.purchase(color: .white, library: library, context: context))
        #expect(second == intent.characterID)
        gateway.buy(token: intent.id)
        await store.retryUnfinished(context: context)
        #expect(intent.isDelivered)
        #expect(library.collection.purchasedIDs == [second, intent.characterID])
        #expect(library.collection.purchasedIDs.count == 2)
    }

    /// 預留過期後，別台買走同一隻、收據還沒同步到：晚到的款項要換一隻。
    @Test func expiredPurchaseDoesNotClaimAGrantWhoseReceiptHasNotSynced() async throws {
        let gateway = FakePaymentGateway()
        let (container, library) = try fixture()
        let context = container.mainContext
        let id = try #require(library.collection.characterID(for: library.collection.nextPaidEgg(of: .white)!))
        let late = EggPurchase(color: .white, characterID: id)
        late.createdAt = .now.addingTimeInterval(-EggPurchase.reservationLifetime)
        context.insert(late)
        var collection = library.collection
        collection.purchasedIDs.insert(id)
        library.collection = collection
        try context.save()
        gateway.buy(token: late.id)
        _ = await loadedStore(gateway, context: context)
        #expect(late.isDelivered)
        #expect(late.characterID != id)
        #expect(library.collection.purchasedIDs == [id, late.characterID])
    }
}
