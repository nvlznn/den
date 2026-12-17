import CloudKit
import Foundation
import Testing
@testable import Den

/// 社交推播：拿 app 真正寫給 iCloud 的紀錄，對 app 真正存的訂閱條件，看誰會收到什麼字。
@MainActor
struct PushNoticeTests {
    private let cloud = FakeSocialCloud()

    private func signUp(_ id: String) async throws -> FakePerson { try await .signedUp(id, on: cloud) }

    /// iCloud 的訂閱把條件鎖起來不給本機算；測試裡解開同一個條件來比對。
    private func matches(_ subscription: CKQuerySubscription, _ record: CKRecord) -> Bool {
        let predicate = subscription.predicate
        predicate.allowEvaluation()
        return predicate.evaluate(with: record)
    }

    /// 照 iCloud 的規則：新建的紀錄看「新建」，修改的看「修改」；條件符合就用指定的欄位填字。
    private func pushes(to person: FakePerson, since start: Int = 0) -> [String] {
        guard let target = person.social.pushTarget else { return [] }
        return cloud.pushes.dropFirst(start).flatMap { push in
            SocialNotice.allCases.compactMap { notice -> String? in
                let subscription = notice.subscription(for: target)
                let when: CKQuerySubscription.Options = push.isNew ? .firesOnRecordCreation : .firesOnRecordUpdate
                guard push.record.recordType == subscription.recordType,
                      subscription.querySubscriptionOptions.contains(when),
                      matches(subscription, push.record),
                      let info = subscription.notificationInfo, let key = info.alertLocalizationKey else { return nil }
                let args = (info.alertLocalizationArgs ?? []).map { push.record[$0] as? String ?? "" }
                return String(format: key, arguments: args)
            }
        }
    }

    @Test func addingAFriendTellsThemAndAcceptingTellsYouBack() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        #expect(await amy.social.sendRequest(to: ben.id))
        #expect(pushes(to: ben) == ["@amy sent you a friend request"])
        #expect(pushes(to: amy).isEmpty)
        #expect(await ben.social.sendRequest(to: amy.id))
        #expect(pushes(to: amy) == ["@ben accepted your friend request"])
    }

    /// 拒絕過再自己加回去：兩邊直接成為朋友，對方收到的是「接受」。
    @Test func addingSomeoneYouDeclinedAcceptsThem() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        #expect(await amy.social.sendRequest(to: ben.id))
        await ben.social.load()
        ben.social.decline(amy.id)
        let start = cloud.pushes.count
        #expect(await ben.social.sendRequest(to: amy.id))
        #expect(pushes(to: amy, since: start) == ["@ben accepted your friend request"])
    }

    @Test func roomInviteJoinAndHandover() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        for (a, b) in [(amy, ben), (ben, amy)] { #expect(await a.social.sendRequest(to: b.id)) }
        let start = cloud.pushes.count

        // 開房時 amy 自己的成員紀錄不通知任何人。
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        #expect(pushes(to: amy, since: start).isEmpty && pushes(to: ben, since: start).isEmpty)

        #expect(await amy.rooms.invite([ben.id], to: room))
        #expect(pushes(to: ben, since: start) == ["@amy invited you to Library"])

        await ben.rooms.load()
        let invite = try #require(ben.rooms.invites.first)
        try await ben.rooms.accept(invite)
        #expect(pushes(to: amy, since: start) == ["@ben joined Library"])

        // 房主自己改設定（加成員進名單）不算轉讓。
        await amy.rooms.reload(room.id)
        let handover = cloud.pushes.count
        let current = try #require(amy.rooms.rooms.first { $0.id == room.id })
        #expect(await amy.rooms.transfer(current, to: ben.id))
        #expect(pushes(to: ben, since: handover) == ["You now own Library"])

        // ben 接手時寫自己的新版本，不會再通知一次。
        let takeover = cloud.pushes.count
        await ben.rooms.reload(room.id)
        #expect(cloud.pushes.count > takeover)
        #expect(pushes(to: ben, since: takeover).isEmpty && pushes(to: amy, since: takeover).isEmpty)
    }

    /// 16.0 以前寫的紀錄沒有 `notifyTo`，不會通知（不然會跳出沒有名字的「@ sent you a friend request」）。
    @Test func recordsFromOlderVersionsNeverNotify() {
        let old = CKRecord(recordType: SocialRecord.Kind.edge.rawValue, recordID: CKRecord.ID(recordName: "amy_ben"))
        old["from"] = "amy"
        old["to"] = "ben"
        #expect(!matches(SocialNotice.friendRequests.subscription(for: PushTarget(profileID: "ben", muted: [])), old))
    }

    /// 封鎖之後，對方用正常的 app 加我、邀我，鎖定畫面也不能跳出他的名字。
    @Test func blockedPeopleNeverNotify() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let found = try #require(try await amy.social.person(id: ben.id))
        #expect(await amy.social.block(found))
        let start = cloud.pushes.count

        #expect(await ben.social.sendRequest(to: amy.id))
        let room = try await ben.rooms.createRoom(name: "Library", description: "")
        #expect(await ben.rooms.invite([amy.id], to: room))
        #expect(cloud.pushes.count > start)
        #expect(pushes(to: amy, since: start).isEmpty)
    }

    /// 被封鎖的人加入我的房間也不通知；沒封鎖的照常。
    @Test func blockedMembersJoiningStaySilent() {
        let joined = CKRecord(recordType: SocialRecord.Kind.roomMember.rawValue)
        joined[SocialRecord.Push.notifyTo] = "amy"
        joined["profileID"] = "ben"
        let subscription = { (muted: Set<String>) in
            SocialNotice.newMembers.subscription(for: PushTarget(profileID: "amy", muted: muted))
        }
        #expect(matches(subscription([]), joined))
        #expect(matches(subscription(["cat"]), joined))
        #expect(!matches(subscription(["ben", "cat"]), joined))
    }

    /// iCloud 會拒絕同一個欄位出現兩次的訂閱條件（真的 iCloud 試出來的）：封鎖兩個人以後，整組通知都存不進去。
    @Test func eachFieldAppearsOnceInASubscription() {
        for notice in SocialNotice.allCases {
            let predicate = notice.subscription(for: PushTarget(profileID: "amy", muted: ["ben", "cat", "dan"])).predicate
            let parts = (predicate as? NSCompoundPredicate)?.subpredicates.compactMap { $0 as? NSPredicate } ?? [predicate]
            let fields = parts.map { part in
                let comparison = ((part as? NSCompoundPredicate)?.subpredicates.first as? NSComparisonPredicate) ?? (part as? NSComparisonPredicate)
                return comparison?.leftExpression.keyPath ?? "?"
            }
            #expect(Set(fields).count == fields.count, "\(notice): \(predicate)")
        }
    }

    @Test func everyNoticeTextIsTranslated() throws {
        let catalog = try #require(Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "zh-Hant"))
        let strings = try #require(NSDictionary(contentsOf: catalog) as? [String: String])
        for notice in SocialNotice.allCases {
            #expect(strings[notice.alert.key] != nil, "\(notice.alert.key)")
        }
    }
}
