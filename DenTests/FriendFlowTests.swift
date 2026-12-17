import Foundation
import Testing
@testable import Den

/// 兩個帳號在同一個假 iCloud 上走完整的朋友流程。
@MainActor
struct FriendFlowTests {
    private let cloud = FakeSocialCloud()

    private func befriend(_ a: FakePerson, _ b: FakePerson) async {
        #expect(await a.social.sendRequest(to: b.id))
        #expect(await b.social.sendRequest(to: a.id))
        await a.social.refresh()
    }

    // MARK: 檔案

    @Test func creatingAProfileThenReopening() async throws {
        let ino = FakePerson("ino", on: cloud)
        await ino.social.load()
        #expect(ino.social.phase == .needsProfile)
        #expect(!ino.social.hasProfileFlag)

        try await ino.social.createProfile(handle: "@Ino_01", displayName: " Ino ", stats: .empty, characterID: "mochi")
        #expect(ino.social.phase == .ready)
        #expect(ino.social.hasProfileFlag)

        let reopened = ino.relaunched()
        await reopened.social.load()
        #expect(reopened.social.phase == .ready)
        #expect(reopened.social.me?.handle == "ino_01")
        #expect(reopened.social.me?.displayName == "Ino")
    }

    @Test func signedOutAndOfflineAreToldApart() async {
        let ino = FakePerson("ino", on: cloud)
        ino.database.isSignedIn = false
        await ino.social.load()
        #expect(ino.social.phase == .noAccount)
        ino.database.isSignedIn = true
        cloud.isOffline = true
        await ino.social.load()
        #expect(ino.social.phase == .failed)
        cloud.isOffline = false
        await ino.social.load()
        #expect(ino.social.phase == .needsProfile)
    }

    @Test func handlesAreUnique() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        #expect(await ben.social.availability(of: "amy") == .taken)
        #expect(await amy.social.availability(of: "amy") == .available)
        #expect(await ben.social.availability(of: "free_one") == .available)
        await #expect(throws: SocialStore.SaveError.taken) { try await ben.social.updateHandle("amy") }
        #expect(ben.social.me?.handle == "ben")
    }

    @Test func changingTheHandleReleasesTheOldOne() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        try await amy.social.updateHandle("amy_2")
        try await amy.social.updateDisplayName("Amy L")
        #expect(try await ben.social.search(handle: "amy") == nil)
        #expect(try await ben.social.search(handle: "@AMY_2")?.displayName == "Amy L")
        try await ben.social.updateHandle("amy")
        #expect(ben.social.me?.handle == "amy")
    }

    @Test func deletingAProfileRemovesEverythingOfMine() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        await befriend(amy, ben)
        // 查詢還沒跟上時也要刪乾淨。
        cloud.queriesLag = true
        try await amy.social.deleteProfile()
        #expect(amy.social.phase == .needsProfile)
        #expect(amy.social.friends.isEmpty && !amy.social.hasProfileFlag)
        #expect(!cloud.records.values.contains { $0.creator == "amy" })
        await ben.social.refresh()
        #expect(ben.social.friends.isEmpty)
    }

    @Test func failedSavesChangeNothing() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        cloud.isOffline = true
        await #expect(throws: SocialStore.SaveError.failed) { try await amy.social.updateHandle("amy_2") }
        await #expect(throws: SocialStore.SaveError.failed) { try await amy.social.updateDisplayName("Amy L") }
        await #expect(throws: SocialStore.SaveError.failed) { try await amy.social.deleteProfile() }
        #expect(amy.social.me?.handle == "amy" && amy.social.me?.displayName == "amy")
        #expect(amy.social.phase == .ready)
    }

    @Test func publishingOnlyWritesChanges() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let stats = PublicStats(todaySeconds: 60, todayEnds: .distantFuture, weekSeconds: 60, weekEnds: .distantFuture, level: 2)
        let session = ActiveSession(startedAt: Date(timeIntervalSince1970: 1000), mode: .countdown(planned: 1500))
        await amy.social.publish(session, stats: stats, characterID: "pingu")
        let writes = cloud.writes
        await amy.social.publish(session, stats: stats, characterID: "pingu")
        #expect(cloud.writes == writes)

        let ben = try await FakePerson.signedUp("ben", on: cloud)
        let seen = try #require(try await ben.social.person(id: "amy"))
        #expect(seen.status.pose == .studying && seen.stats == stats && seen.characterID == "pingu")
        // 按 End：狀態和時數要在同一次寫進去。
        let before = cloud.writes
        var after = stats
        after.todaySeconds = 1560
        await amy.social.publish(nil, stats: after, characterID: "pingu")
        #expect(cloud.writes == before + 1)
        let ended = try #require(try await ben.social.person(id: "amy"))
        #expect(ended.status.pose == .away && ended.stats == after)
    }

    @Test func aNewProfileIsNotUploadedTwice() async throws {
        let amy = FakePerson("amy", on: cloud)
        try await amy.social.createProfile(handle: "amy", displayName: "Amy", stats: .empty, characterID: "mochi")
        let writes = cloud.writes
        await amy.social.publish(nil, stats: .empty, characterID: "mochi")
        #expect(cloud.writes == writes)
    }

    /// 檔案還在、另一台裝置正在讀書時重新建立：舊的「讀書中」不能留著，不然會一直顯示到下次變化。
    @Test func creatingAProfileClearsAnOldTimer() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        await amy.social.publish(ActiveSession(startedAt: .now, mode: .stopwatch), stats: .empty, characterID: "mochi")
        let otherDevice = FakePerson("amy", on: cloud)
        try await otherDevice.social.createProfile(handle: "amy", displayName: "Amy", stats: .empty, characterID: "mochi")
        #expect(try await amy.database.profiles(ids: ["amy"]).first?.status == FocusStatus())
    }

    @Test func failedPublishIsRetried() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        cloud.isOffline = true
        await amy.social.publish(nil, stats: .empty, characterID: "pingu")
        cloud.isOffline = false
        await amy.social.publish(nil, stats: .empty, characterID: "pingu")
        #expect(try await amy.database.profiles(ids: ["amy"]).first?.characterID == "pingu")
    }

    // MARK: 朋友

    @Test func requestAcceptAndRemove() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        #expect(await amy.social.sendRequest(to: "ben"))
        #expect(amy.social.outgoing == ["ben"] && amy.social.friends.isEmpty)

        await ben.social.refresh()
        #expect(ben.social.requests.map(\.id) == ["amy"] && ben.social.pendingCount == 1)
        #expect(await ben.social.sendRequest(to: "amy"))
        #expect(ben.social.friends.map(\.id) == ["amy"] && ben.social.requests.isEmpty)
        await amy.social.refresh()
        #expect(amy.social.friends.map(\.id) == ["ben"] && amy.social.outgoing.isEmpty)

        // 對方的邊刪不掉，但不能又變成邀請。
        #expect(await ben.social.remove("amy"))
        await ben.social.refresh()
        #expect(ben.social.friends.isEmpty && ben.social.requests.isEmpty)
    }

    @Test func acceptingShowsRightAwayAndReachesTheSenderOnceQueriesCatchUp() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        #expect(await amy.social.sendRequest(to: "ben"))
        await ben.social.refresh()
        cloud.queriesLag = true
        #expect(await ben.social.sendRequest(to: "amy"))
        #expect(ben.social.friends.map(\.id) == ["amy"])
        // 別人的紀錄只能查詢：amy 要等查詢跟上才看到 ben 接受了。
        let reopened = amy.relaunched()
        await reopened.social.load()
        #expect(reopened.social.friends.isEmpty && reopened.social.outgoing == ["ben"])
        cloud.queriesLag = false
        await reopened.social.refresh()
        #expect(reopened.social.friends.map(\.id) == ["ben"])
    }

    @Test func declinedRequestsStayAway() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        #expect(await amy.social.sendRequest(to: "ben"))
        await ben.social.refresh()
        ben.social.decline("amy")
        await ben.social.refresh()
        #expect(ben.social.requests.isEmpty)
        // 之後改變心意，自己加回去就是朋友。
        #expect(await ben.social.sendRequest(to: "amy"))
        #expect(ben.social.friends.map(\.id) == ["amy"])
    }

    @Test func blockingHidesSomeoneUntilUnblocked() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        await befriend(amy, ben)
        let person = try #require(amy.social.friends.first)
        #expect(await amy.social.block(person))
        await amy.social.refresh()
        #expect(amy.social.friends.isEmpty && amy.social.requests.isEmpty)
        #expect(try await amy.social.search(handle: "ben") == nil)
        #expect(try await amy.social.person(id: "ben") == nil)
        await amy.social.unblock("ben")
        #expect(amy.social.blocked.isEmpty)
        #expect(amy.social.requests.map(\.id) == ["ben"])
    }

    @Test func blockingKeepsPeopleBlockedOnAnotherDevice() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        await befriend(amy, ben)
        // 這台打開之後，另一台才封鎖的人同步進來。
        amy.memory.blockedPeople = [BlockedPerson(id: "cat", handle: "cat", displayName: "Cat")]
        #expect(await amy.social.block(try #require(amy.social.friends.first)))
        #expect(amy.memory.blockedPeople.map(\.id) == ["cat", "ben"])
    }

    @Test func nobodyCanForgeAFriendship() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let mallory = try await FakePerson.signedUp("mallory", on: cloud)
        // 偽造「amy 加了 mallory」，再送出自己的邀請：amy 看到的只能是邀請。
        try await mallory.database.saveEdge(FriendEdge(from: "amy", to: "mallory"), notice: FriendNotice(senderHandle: "amy", accepts: false))
        #expect(await mallory.social.sendRequest(to: "amy"))
        await amy.social.refresh()
        #expect(amy.social.friends.isEmpty)
        #expect(amy.social.requests.map(\.id) == ["mallory"])
    }

    @Test func offlineActionsReportFailure() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        await befriend(amy, ben)
        let person = try #require(amy.social.friends.first)
        cloud.isOffline = true
        #expect(await !amy.social.sendRequest(to: "ben"))
        #expect(await !amy.social.remove("ben"))
        #expect(await !amy.social.block(person))
        #expect(await !amy.social.report("ben", reason: .spam))
        await #expect(throws: FakeSocialCloud.Failure.self) { try await amy.social.search(handle: "ben") }
        await #expect(throws: FakeSocialCloud.Failure.self) { try await amy.social.person(id: "ben") }
        // 抓不到就保留上次的清單。
        await amy.social.refresh()
        #expect(amy.social.friends.map(\.id) == ["ben"])
    }

    @Test func reportingReachesTheDeveloper() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        #expect(await amy.social.report("ben", reason: .spam))
        #expect(cloud.creator(of: "report_ben") == "amy")
    }

    // MARK: 載入中

    @Test func firstLoadIsNotMistakenForAnEmptyList() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud).relaunched()
        #expect(amy.social.firstLoad == .loading)
        await amy.social.load()
        #expect(amy.social.firstLoad == .loaded)

        let offline = amy.relaunched()
        cloud.isOffline = true
        await offline.social.load()
        #expect(offline.social.phase == .failed)
        // 抓到過之後斷線，保留清單。
        await amy.social.load()
        #expect(amy.social.phase == .ready && amy.social.firstLoad == .loaded)
    }

    @Test func leavingTheTabDoesNotCancelLoading() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud).relaunched()
        cloud.isHeld = true
        let tab = Task { await amy.social.load() }
        try await cloud.waitUntilHeld(1)
        #expect(amy.social.phase == .loading)
        // 切走分頁時 SwiftUI 會取消 .task；載入要繼續跑完。
        tab.cancel()
        cloud.isHeld = false
        await tab.value
        #expect(amy.social.phase == .ready && amy.social.firstLoad == .loaded)
    }

    /// 房間分頁要等朋友分頁正在跑的那次載入，不能以為已經好了就直接往下走。
    @Test func aSecondLoadWaitsForTheFirst() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud).relaunched()
        cloud.isHeld = true
        let first = Task { await amy.social.load() }
        try await cloud.waitUntilHeld(1)
        let second = Task {
            await amy.social.load()
            return amy.social.phase
        }
        await Task.yield()
        cloud.isHeld = false
        #expect(await second.value == .ready)
        await first.value
    }

    @Test func acceptingDuringARefreshStillShowsTheFriend() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        let ben = try await FakePerson.signedUp("ben", on: cloud)
        #expect(await amy.social.sendRequest(to: "ben"))
        await ben.social.refresh()
        // 邀請都讀完了，卡在最後抓檔案的時候按接受：手上的結果已經是舊的。
        cloud.holdOne(after: 2)
        let refreshing = Task { await ben.social.refresh() }
        try await cloud.waitUntilHeld(1)
        let accepting = Task { await ben.social.sendRequest(to: "amy") }
        while cloud.creator(of: ben.database.names.edge(to: "amy")) == nil { await Task.yield() }
        cloud.releaseOne()
        #expect(await accepting.value)
        await refreshing.value
        #expect(ben.social.friends.map(\.id) == ["amy"] && ben.social.requests.isEmpty)
    }

    @Test func peopleWaitingForARefreshShareTheNextOne() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        var before = cloud.requests
        await amy.social.refresh()
        let onePass = cloud.requests - before
        before = cloud.requests
        cloud.holdOne(after: 0)
        let first = Task { await amy.social.refresh() }
        try await cloud.waitUntilHeld(1)
        let others = (0..<3).map { _ in Task { await amy.social.refresh() } }
        await Task.yield()
        cloud.releaseOne()
        await first.value
        for other in others { await other.value }
        #expect(cloud.requests - before == onePass * 2)
    }

    @Test func requestSentDuringARefreshIsNotForgotten() async throws {
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        _ = try await FakePerson.signedUp("ben", on: cloud)
        cloud.queriesLag = true
        cloud.holdOne(after: 2)
        let refreshing = Task { await amy.social.refresh() }
        try await cloud.waitUntilHeld(1)
        let sending = Task { await amy.social.sendRequest(to: "ben") }
        while !amy.social.outgoing.contains("ben") { await Task.yield() }
        cloud.releaseOne()
        #expect(await sending.value)
        await refreshing.value
        #expect(amy.social.outgoing == ["ben"])
    }
}
