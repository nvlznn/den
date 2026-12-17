import Foundation
import Testing
@testable import Den

struct RoomModelsTests {
    private let room = "6F1C2A4E-1B2C-4D3E-8F90-A1B2C3D4E5F6"

    private func config(_ version: Int, creator: String, owner: String, code: String = "abc12345", members: [String] = [], banned: [String] = [],
                        createdAt: TimeInterval = 0, updatedAt: TimeInterval = 0) -> RoomConfig {
        RoomConfig(roomID: room, version: version, creatorID: creator, ownerID: owner, name: "Room", description: "",
                   joinCode: code, members: members, banned: banned, deleted: false,
                   createdAt: Date(timeIntervalSinceReferenceDate: createdAt), updatedAt: Date(timeIntervalSinceReferenceDate: updatedAt))
    }

    private func entry(_ id: String, code: String, at seconds: TimeInterval) -> RoomMemberEntry {
        RoomMemberEntry(roomID: room, profileID: id, joinCode: code, joinedAt: Date(timeIntervalSinceReferenceDate: seconds))
    }

    @Test func roomLinkRoundTrip() {
        let link = RoomLink(roomID: room, joinCode: "abc12345")
        #expect(RoomLink(link: link.url) == link)
        #expect(RoomLink(link: "denapp://room/not-a-uuid/abc12345") == nil)
        #expect(RoomLink(link: "denapp://room/\(room)/x") == nil)
        #expect(RoomLink(link: "denapp://friend/\(room)") == nil)
    }

    @Test func configChainFollowsHandoffs() {
        let v1 = config(1, creator: "a", owner: "b") // a 交給 b
        let v2 = config(2, creator: "b", owner: "b")
        let forged = config(2, creator: "mallory", owner: "mallory")
        #expect(RoomConfig.current(of: [v1, forged, v2]) == v2)
        // b 還沒寫新版本：沿用 a 那筆，房主已經是 b。
        #expect(RoomConfig.current(of: [v1, forged])?.ownerID == "b")
        #expect(RoomConfig.current(of: [config(1, creator: "a", owner: "a"), forged])?.creatorID == "a")
        #expect(RoomConfig.current(of: []) == nil)
    }

    @Test func theFirstVersionWrittenFirstIsTheRoom() {
        // 誰都能寫一筆第一版；最早建立的才是真的房主建的。
        let real = config(1, creator: "a", owner: "a", createdAt: 1)
        let fake = config(1, creator: "mallory", owner: "mallory", createdAt: 2)
        #expect(RoomConfig.current(of: [fake, real]) == real)
    }

    @Test func theLatestEditWins() {
        // 舊版 app 和新版各存過一筆：同一個人的同一版，用最後改的。
        let old = config(1, creator: "a", owner: "a", createdAt: 1, updatedAt: 1)
        var edited = config(1, creator: "a", owner: "a", createdAt: 3, updatedAt: 4)
        edited.name = "Edited"
        #expect(RoomConfig.current(of: [edited, old]) == edited)
        #expect(RoomConfig.current(of: [old, edited]) == edited)
    }

    @Test func ownerSyncOnlyAddsMembers() {
        let current = config(1, creator: "a", owner: "a", members: ["a", "b"], banned: ["x"])
        // 這次查詢漏掉 b、多看到 c 和被踢的 x：b 留著，c 加進來，x 不加。
        #expect(current.addingMembers(["a", "c", "x"]).members == ["a", "b", "c"])
    }

    @Test func membersNeedListOrCurrentCode() {
        let current = config(1, creator: "a", owner: "a", code: "newcode1", members: ["b"], banned: ["d"])
        let entries = [
            entry("c", code: "newcode1", at: 3), // 用新碼
            entry("b", code: "oldcode1", at: 2), // 舊碼但在名單上
            entry("a", code: "oldcode1", at: 1), // 房主
            entry("d", code: "newcode1", at: 4), // 被踢
            entry("e", code: "oldcode1", at: 5), // 舊碼、不在名單：QR 重設後失效
        ]
        #expect(RoomMembership.members(config: current, entries: entries).map(\.profileID) == ["a", "b", "c"])
    }

    @Test func membersCapAtEight() {
        let current = config(1, creator: "o", owner: "o", code: "code1234")
        let entries = (0..<10).map { entry("p\($0)", code: "code1234", at: TimeInterval($0)) } + [entry("o", code: "x", at: 99)]
        let members = RoomMembership.members(config: current, entries: entries)
        #expect(members.count == 8)
        #expect(members.first?.profileID == "o")
    }

    @Test func rankingUsesChosenPeriod() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        func person(_ id: String, today: TimeInterval, month: TimeInterval) -> FriendProfile {
            FriendProfile(id: id, handle: id, displayName: id, characterID: "egg",
                          stats: PublicStats(todaySeconds: today, todayEnds: .distantFuture, weekSeconds: 0, weekEnds: .distantFuture,
                                             level: 0, monthSeconds: month, monthEnds: .distantFuture))
        }
        let people = [person("a", today: 10, month: 100), person("b", today: 50, month: 60), person("c", today: 10, month: 200)]
        #expect(RoomRanking.ranked(people, period: .today, at: now).map(\.id) == ["b", "a", "c"])
        #expect(RoomRanking.ranked(people, period: .month, at: now).map(\.id) == ["c", "a", "b"])

        // a 正在讀 50 秒，今天就追上 b（50）並且名字排前面。
        var studying = people
        studying[0].status = FocusStatus(focusStart: now.addingTimeInterval(-40))
        #expect(RoomRanking.liveSeconds(of: studying[0], period: .today, at: now) == 50)
        #expect(RoomRanking.ranked(studying, period: .today, at: now).map(\.id) == ["a", "b", "c"])
        // 暫停中就停在暫停那一刻。
        studying[0].status = FocusStatus(focusStart: now.addingTimeInterval(-40), pausedAt: now.addingTimeInterval(-30))
        #expect(RoomRanking.liveSeconds(of: studying[0], period: .today, at: now) == 20)
    }

    @Test func layoutKeepsZonesApart() {
        let lastStudy = RoomLayout.origin(index: 7, zone: .study)
        let firstRest = RoomLayout.origin(index: 0, zone: .rest)
        #expect(lastStudy.y + 21 < RoomLayout.dividerRow)
        #expect(firstRest.y - 4 > RoomLayout.dividerRow)
        #expect(RoomLayout.origin(index: 7, zone: .rest).y + 16 <= RoomLayout.rows)
        #expect(RoomLayout.origin(index: 3, zone: .study).x + 16 <= RoomLayout.columns)
        #expect(RoomLayout.origin(index: 5, zone: .study).x == RoomLayout.origin(index: 5, zone: .rest).x)
    }

    @Test func focusStatusPose() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        #expect(FocusStatus().pose == .away)
        #expect(FocusStatus(focusStart: start).pose == .studying)
        #expect(FocusStatus(focusStart: start, pausedAt: start.addingTimeInterval(60)).elapsed(at: start.addingTimeInterval(500)) == 60)
    }
}
