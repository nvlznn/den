import Foundation
import Testing
@testable import Den

struct SocialModelsTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        calendar.firstWeekday = 1 // 週日開始
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: ID 與名稱

    @Test func handleRules() {
        #expect(HandleRules.normalize("  @Ino_Study ") == "ino_study")
        #expect(HandleRules.problem(handle: "ino_study") == nil)
        #expect(HandleRules.problem(handle: "ab") == .length)
        #expect(HandleRules.problem(handle: String(repeating: "a", count: 21)) == .length)
        #expect(HandleRules.problem(handle: "ino.study") == .characters)
        #expect(HandleRules.problem(handle: "小明明") == .characters)
        #expect(HandleRules.problem(handle: "admin") == .inappropriate)
        #expect(HandleRules.problem(handle: "sh1t_head") == .inappropriate)
    }

    @Test func displayNameRules() {
        #expect(HandleRules.problem(displayName: HandleRules.cleanName("  小明 📚 ")) == nil)
        #expect(HandleRules.problem(displayName: HandleRules.cleanName("   ")) == .length)
        #expect(HandleRules.problem(displayName: String(repeating: "讀", count: 21)) == .length)
        #expect(HandleRules.problem(displayName: "f.u.c.k") == .inappropriate)
        #expect(HandleRules.problem(displayName: "你去死") == .inappropriate)
    }

    // MARK: 朋友關係

    @Test func requestsAndFriends() {
        let edges = [
            FriendEdge(from: "me", to: "a"), FriendEdge(from: "a", to: "me"), // 朋友
            FriendEdge(from: "me", to: "b"), // 我送出
            FriendEdge(from: "c", to: "me"), // 收到
            FriendEdge(from: "d", to: "me"), // 我拒絕過
            FriendEdge(from: "e", to: "me"), FriendEdge(from: "me", to: "e"), // 朋友但被我封鎖
            FriendEdge(from: "me", to: "me"),
        ]
        let graph = FriendGraph.resolve(myID: "me", edges: edges, dismissed: ["d"], blocked: ["e"])
        #expect(graph.friends == ["a"])
        #expect(graph.outgoing == ["b"])
        #expect(graph.incoming == ["c"])
    }

    @Test func removedFriendIsNotARequestAgain() {
        // 我刪掉了自己那條邊，對方的還在。
        let graph = FriendGraph.resolve(myID: "me", edges: [FriendEdge(from: "a", to: "me")], dismissed: ["a"], blocked: [])
        #expect(graph == FriendGraph())
    }

    @Test func forgedEdgeIsRejected() {
        let real = SocialID.profileID(forUserRecordName: "_alice")
        #expect(FriendEdge(from: real, to: "me").isAuthentic(creatorUserRecordName: "_alice"))
        #expect(!FriendEdge(from: real, to: "me").isAuthentic(creatorUserRecordName: "_mallory"))
        #expect(real.count == 64)
    }

    @Test func friendLinkRoundTrip() {
        let id = SocialID.profileID(forUserRecordName: "_alice")
        #expect(SocialID.profileID(fromLink: SocialID.friendLink(profileID: id)) == id)
        #expect(SocialID.profileID(fromLink: "DENAPP://friend/\(id.uppercased())") == id)
        #expect(SocialID.profileID(fromLink: "https://example.com/friend/\(id)") == nil)
        #expect(SocialID.profileID(fromLink: "denapp://friend/1234") == nil)
        #expect(SocialID.profileID(fromLink: "denapp://room/\(id)") == nil)
    }

    // MARK: 公開的時數

    @Test func publicStatsSkipManualAndFollowDayBoundary() {
        let boundary = DayBoundary(hour: 4)
        let items = [
            PublicStats.Item(startedAt: date(10, 7, 2), duration: 3600, isManual: false), // 凌晨 2 點，算 10/6
            PublicStats.Item(startedAt: date(10, 7, 10), duration: 1800, isManual: false), // 10/7
            PublicStats.Item(startedAt: date(10, 7, 11), duration: 7200, isManual: true), // 手動，不算
            PublicStats.Item(startedAt: date(10, 3, 10), duration: 600, isManual: false), // 上一週（10/4 週日開始）
        ]
        let stats = PublicStats.make(items: items, boundary: boundary, now: date(10, 7, 15), calendar: calendar)
        #expect(stats.todaySeconds == 1800)
        #expect(stats.todayEnds == date(10, 8, 4))
        #expect(stats.weekSeconds == 5400)
        #expect(stats.weekEnds == date(10, 11, 4))
        #expect(stats.level == 0)

        #expect(stats.today(at: date(10, 8, 3)) == 1800)
        #expect(stats.today(at: date(10, 8, 4)) == 0)
        #expect(stats.week(at: date(10, 11, 4)) == 0)
    }

    @Test func levelCountsAllMeasuredTime() {
        let items = (0..<6).map { PublicStats.Item(startedAt: date(9, 1 + $0, 10), duration: 3600, isManual: false) }
        let stats = PublicStats.make(items: items, boundary: DayBoundary(hour: 4), now: date(10, 7, 15), calendar: calendar)
        #expect(stats.level == 1)
    }

    @Test func friendsSortByName() {
        let stats = PublicStats(todaySeconds: 0, todayEnds: .distantPast, weekSeconds: 0, weekEnds: .distantPast, level: 0)
        let people = [
            FriendProfile(id: "1", handle: "zed", displayName: "Bob", characterID: "egg", stats: stats),
            FriendProfile(id: "2", handle: "amy", displayName: "alice", characterID: "egg", stats: stats),
            FriendProfile(id: "3", handle: "abe", displayName: "Bob", characterID: "egg", stats: stats),
        ]
        #expect(people.sorted(by: FriendProfile.byName).map(\.id) == ["2", "3", "1"])
    }
}
