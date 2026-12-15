import Foundation
import Testing
@testable import Den

/// 朋友與房間的規則（`SocialModelsTests`、`RoomModelsTests` 以外的部分）。
struct SocialRulesTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // MARK: - ID 與名稱

    @Test func handlesAreNormalized() {
        #expect(HandleRules.normalize("  @@Ino_01 \n") == "ino_01")
        #expect(HandleRules.problem(handle: HandleRules.normalize("@Ino_01")) == nil)
    }

    @Test func reservedHandlesAreRefused() {
        for handle in ["admin", "den", "support", "official"] {
            #expect(HandleRules.problem(handle: handle) == .inappropriate, "\(handle)")
        }
    }

    @Test func disguisedWordsAreStillCaught() {
        #expect(HandleRules.isInappropriate("sh1t"))
        #expect(HandleRules.isInappropriate("S.H.I.T"))
        #expect(HandleRules.isInappropriate("$hit"))
        #expect(HandleRules.isInappropriate("你去死吧"))
        #expect(!HandleRules.isInappropriate("Study buddy"))
        #expect(!HandleRules.isInappropriate("讀書會"))
    }

    @Test func displayNamesAllowChineseAndEmojiButNoNewlines() {
        #expect(HandleRules.problem(displayName: "小明 📚") == nil)
        #expect(HandleRules.problem(displayName: "a\nb") == .characters)
        #expect(HandleRules.cleanName("  Ino  ") == "Ino")
    }

    // MARK: - 房間

    @Test func roomTextRules() {
        #expect(RoomRules.problem(name: "Library") == nil)
        #expect(RoomRules.problem(name: "") == .length)
        #expect(RoomRules.problem(description: "") == nil)
        #expect(RoomRules.problem(description: String(repeating: "a", count: 80)) == nil)
        #expect(RoomRules.problem(description: String(repeating: "a", count: 81)) == .length)
        #expect(RoomRules.problem(description: "f u c k") == .inappropriate)
    }

    @Test func joinCodesAreShortRandomAndLinkable() throws {
        let codes = (0..<50).map { _ in RoomRules.newJoinCode() }
        #expect(Set(codes).count == codes.count)
        for code in codes {
            #expect(code.count == 12)
            #expect(code.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        }
        let link = RoomLink(roomID: UUID().uuidString, joinCode: codes[0])
        #expect(RoomLink(link: link.url) == link)
    }

    @Test func badRoomLinksAreRejected() {
        let room = UUID().uuidString
        #expect(RoomLink(link: "denapp://room/\(room)/abc") == nil)            // 碼太短
        #expect(RoomLink(link: "denapp://room/not-a-uuid/abcdef123456") == nil)
        #expect(RoomLink(link: "denapp://friend/\(room)/abcdef123456") == nil)
        #expect(RoomLink(link: "https://room/\(room)/abcdef123456") == nil)
        #expect(RoomLink(link: "denapp://room/\(room)/abc-def-12345") == nil)  // 有符號
        // 前後空白、大小寫都可以。
        let ok = RoomLink(link: "  DENAPP://room/\(room.lowercased())/ABCDEF123456 ")
        #expect(ok?.roomID == room.uppercased())
        #expect(ok?.joinCode == "abcdef123456")
    }

    @Test func badFriendLinksAreRejected() {
        let id = String(repeating: "c", count: 64)
        #expect(SocialID.profileID(fromLink: SocialID.friendLink(profileID: id)) == id)
        #expect(SocialID.profileID(fromLink: "denapp://friend/\(id.uppercased())") == id)
        #expect(SocialID.profileID(fromLink: "denapp://friend/\(id.dropLast())") == nil)
        #expect(SocialID.profileID(fromLink: "denapp://friend/" + String(repeating: "z", count: 64)) == nil)
        #expect(SocialID.profileID(fromLink: "denapp://room/\(id)") == nil)
        #expect(SocialID.profileID(fromLink: "not a link") == nil)
    }

    @Test func profileIDIsStableAndPrivate() {
        let id = SocialID.profileID(forUserRecordName: "_abc")
        #expect(id == SocialID.profileID(forUserRecordName: "_abc"))
        #expect(id != SocialID.profileID(forUserRecordName: "_abd"))
        #expect(id.count == 64 && !id.contains("abc"))
    }

    // MARK: - 朋友關係

    @Test func blockedPeopleDisappearEverywhere() {
        let edges = [
            FriendEdge(from: "me", to: "a"), FriendEdge(from: "a", to: "me"),
            FriendEdge(from: "b", to: "me"), FriendEdge(from: "me", to: "c"),
        ]
        let graph = FriendGraph.resolve(myID: "me", edges: edges, dismissed: [], blocked: ["a", "b", "c"])
        #expect(graph == FriendGraph())
    }

    @Test func edgesToMyselfAreIgnored() {
        let graph = FriendGraph.resolve(myID: "me", edges: [FriendEdge(from: "me", to: "me")], dismissed: [], blocked: [])
        #expect(graph == FriendGraph())
    }

    // MARK: - 讀書狀態與排行

    @Test func elapsedFreezesWhilePaused() {
        let start = now.addingTimeInterval(-600)
        #expect(FocusStatus().elapsed(at: now) == 0)
        #expect(FocusStatus(focusStart: start).elapsed(at: now) == 600)
        #expect(FocusStatus(focusStart: start, pausedAt: now.addingTimeInterval(-300)).elapsed(at: now) == 300)
        // 對方時鐘比較快，開始時間在未來也不會變負的。
        #expect(FocusStatus(focusStart: now.addingTimeInterval(60)).elapsed(at: now) == 0)
    }

    private func person(_ id: String, name: String, today: TimeInterval, studyingFor: TimeInterval? = nil) -> FriendProfile {
        FriendProfile(
            id: id, handle: id, displayName: name, characterID: "mochi",
            stats: PublicStats(todaySeconds: today, todayEnds: now.addingTimeInterval(3600), weekSeconds: today,
                               weekEnds: now.addingTimeInterval(3600), level: 0),
            status: FocusStatus(focusStart: studyingFor.map { now.addingTimeInterval(-$0) })
        )
    }

    @Test func rankingCountsTheSessionInProgress() {
        let saved = person("a", name: "Amy", today: 3000)
        let live = person("b", name: "Ben", today: 2000, studyingFor: 1200)
        #expect(RoomRanking.liveSeconds(of: live, period: .today, at: now) == 3200)
        #expect(RoomRanking.ranked([saved, live], period: .today, at: now).map(\.id) == ["b", "a"])
    }

    @Test func rankingTiesGoByName() {
        let zoe = person("z", name: "Zoe", today: 100)
        let amy = person("a", name: "amy", today: 100)
        #expect(RoomRanking.ranked([zoe, amy], period: .week, at: now).map(\.id) == ["a", "z"])
    }

    @Test func monthTotalsExpire() {
        let stats = PublicStats(todaySeconds: 1, todayEnds: now, weekSeconds: 2, weekEnds: now,
                                level: 0, monthSeconds: 30, monthEnds: now.addingTimeInterval(1))
        #expect(RoomPeriod.month.seconds(of: stats, at: now) == 30)
        #expect(RoomPeriod.today.seconds(of: stats, at: now) == 0)
        #expect(RoomPeriod.month.seconds(of: stats, at: now.addingTimeInterval(1)) == 0)
    }

    @Test func monthStatsOnlyCountThisMonth() {
        let calendar = Calendar.current
        let mid = calendar.date(from: DateComponents(year: 2026, month: 5, day: 15, hour: 12))!
        let lastMonth = calendar.date(from: DateComponents(year: 2026, month: 4, day: 20, hour: 12))!
        let items = [
            PublicStats.Item(startedAt: mid.addingTimeInterval(-86_400 * 3), duration: 600, isManual: false),
            PublicStats.Item(startedAt: lastMonth, duration: 900, isManual: false),
            PublicStats.Item(startedAt: mid, duration: 300, isManual: true),
        ]
        let stats = PublicStats.make(items: items, boundary: DayBoundary(hour: 0), now: mid)
        #expect(stats.month(at: mid) == 600)
        #expect(stats.level == 0)
    }

    // MARK: - 房間 LCD 的位置

    @Test func everySeatFitsOnScreenWithoutOverlapping() {
        for zone in [RoomLayout.Zone.study, .rest] {
            var frames: [(x: ClosedRange<Int>, y: ClosedRange<Int>)] = []
            for index in 0..<RoomRules.maxMembers {
                let origin = RoomLayout.origin(index: index, zone: zone)
                // 看書時的角色最高 21 格。
                let x = origin.x...(origin.x + PetSprites.size - 1)
                let y = origin.y...(origin.y + 20)
                #expect(x.lowerBound >= 0 && x.upperBound < RoomLayout.columns, "\(zone) \(index)")
                #expect(y.lowerBound >= 0 && y.upperBound < RoomLayout.rows, "\(zone) \(index)")
                if zone == .study {
                    #expect(y.upperBound < RoomLayout.dividerRow, "\(index)")
                } else {
                    #expect(y.lowerBound > RoomLayout.dividerRow, "\(index)")
                }
                for other in frames {
                    #expect(!(other.x.overlaps(x) && other.y.overlaps(y)), "\(zone) \(index)")
                }
                frames.append((x, y))
            }
        }
    }

    @Test func movingBetweenZonesIsStraightUpOrDown() {
        for index in 0..<RoomRules.maxMembers {
            #expect(RoomLayout.origin(index: index, zone: .study).x == RoomLayout.origin(index: index, zone: .rest).x)
        }
        #expect(RoomLayout.zone(for: .studying) == .study)
        #expect(RoomLayout.zone(for: .paused) == .study)
        #expect(RoomLayout.zone(for: .away) == .rest)
    }
}
