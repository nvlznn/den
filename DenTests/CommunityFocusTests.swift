import Foundation
import SwiftData
import Testing
@testable import Den

@MainActor
final class FakeCommunityDatabase: CommunityDatabase {
    struct Offline: Error {}

    private(set) var contributions: [String: Double] = [:]
    var othersSeconds = 0.0
    private(set) var accountLookups = 0
    var signedIn = true
    var isOffline = false
    /// 傳成功這麼多筆之後就斷線。
    var uploadsBeforeOffline = Int.max

    func accountID() async throws -> String? {
        if isOffline { throw Offline() }
        accountLookups += 1
        return signedIn ? "_me" : nil
    }

    func add(seconds: Double, key: String, accountID: String) async throws {
        if isOffline || uploadsBeforeOffline == 0 { throw Offline() }
        uploadsBeforeOffline -= 1
        if contributions[key] == nil { contributions[key] = seconds }
    }

    func totalSeconds() async throws -> Double {
        if isOffline || uploadsBeforeOffline == 0 { throw Offline() }
        return contributions.values.reduce(othersSeconds, +)
    }
}

@MainActor
struct CommunityFocusTests {
    private let database = FakeCommunityDatabase()
    private let defaults: UserDefaults
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }

    init() throws {
        defaults = try TemporaryDefaults.make()
        container = try ModelContainer(for: Schema([FocusContribution.self]),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func store() -> CommunityFocusStore { CommunityFocusStore(database: database, defaults: defaults) }

    private func addPending(_ seconds: Double...) throws {
        for value in seconds { context.insert(FocusContribution(key: UUID().uuidString, seconds: value)) }
        try context.save()
    }

    private func pendingCount() throws -> Int {
        try context.fetchCount(FetchDescriptor<FocusContribution>(predicate: #Predicate { !$0.uploaded }))
    }

    @Test func uploadsOnceAndReadsTheTotal() async throws {
        database.othersSeconds = 100
        try addPending(60, 40)
        let store = store()
        #expect(store.totalSeconds == nil)
        await store.refresh(context: context)
        #expect(store.totalSeconds == 200)
        #expect(try pendingCount() == 0)
        #expect(database.accountLookups == 1)
        await store.refresh(context: context)
        #expect(database.contributions.count == 2 && store.totalSeconds == 200)
        // 沒有要傳的就不用查帳號。
        #expect(database.accountLookups == 1)
    }

    @Test func interruptedUploadsContinueNextTime() async throws {
        try addPending(60, 40, 20)
        database.uploadsBeforeOffline = 1
        let store = store()
        await store.refresh(context: context)
        #expect(try pendingCount() == 2)
        #expect(store.totalSeconds == nil)
        database.uploadsBeforeOffline = .max
        await store.refresh(context: context)
        #expect(try pendingCount() == 0)
        #expect(store.totalSeconds == 120)
    }

    @Test func signedOutPeopleStillSeeTheTotal() async throws {
        database.signedIn = false
        database.othersSeconds = 100
        try addPending(60)
        let store = store()
        await store.refresh(context: context)
        #expect(store.totalSeconds == 100)
        #expect(try pendingCount() == 1)
    }

    @Test func lastTotalIsKeptOffline() async throws {
        database.othersSeconds = 100
        await store().refresh(context: context)
        database.isOffline = true
        let reopened = store()
        #expect(reopened.totalSeconds == 100)
        await reopened.refresh(context: context)
        #expect(reopened.totalSeconds == 100)
    }

    @Test func publicIDsAreStableAndSeparatePerAccount() {
        let id = CloudKitCommunityDatabase.recordName(accountID: "_amy", key: "k")
        #expect(id == CloudKitCommunityDatabase.recordName(accountID: "_amy", key: "k"))
        #expect(id != CloudKitCommunityDatabase.recordName(accountID: "_ben", key: "k"))
        #expect(id.count == 64 && !id.contains("amy"))
    }
}
