import CloudKit
import Foundation
import Testing
@testable import Den

/// 寫進 CloudKit 的欄位和讀回來的欄位要一致：欄位名稱打錯（例如以前的 pauseAt）會讓資料默默不見。
/// CKRecord 可以在本機建立，不需要網路或 iCloud 帳號。
@MainActor
struct CloudRecordTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let roomID = UUID().uuidString
    private let owner = String(repeating: "a", count: 64)
    private let friend = String(repeating: "b", count: 64)

    private var stats: PublicStats {
        PublicStats(todaySeconds: 1800, todayEnds: now.addingTimeInterval(3600), weekSeconds: 7200,
                    weekEnds: now.addingTimeInterval(86_400), level: 3, monthSeconds: 36_000,
                    monthEnds: now.addingTimeInterval(864_000))
    }

    // MARK: - 個人檔案

    @Test func profileRoundTrip() throws {
        let status = FocusStatus(focusStart: now, pausedAt: now.addingTimeInterval(60))
        let record = SocialRecord.profile(id: owner, changes: ProfileChanges(
            handle: "ino", displayName: "Ino", characterID: "mochi", stats: stats, status: status))
        #expect(record.recordType == "Profile")

        let profile = try #require(SocialRecord.profile(from: record))
        #expect(profile.id == owner)
        #expect(profile.handle == "ino" && profile.displayName == "Ino")
        #expect(profile.characterID == "mochi")
        #expect(profile.stats == stats)
        #expect(profile.status == status)
        #expect(profile.status.pose == .paused)
    }

    @Test func stoppingClearsTheStatus() throws {
        let record = SocialRecord.profile(id: owner, changes: ProfileChanges(handle: "ino", displayName: "Ino", status: FocusStatus()))
        #expect(try #require(SocialRecord.profile(from: record)).status.pose == .away)
    }

    @Test func onlyChangedFieldsAreWritten() {
        let record = SocialRecord.profile(id: owner, changes: ProfileChanges(displayName: "Ino"))
        #expect(record.allKeys() == ["displayName"])
    }

    @Test func profileNeedsHandleAndNameButDefaultsTheRest() throws {
        let bare = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: owner))
        #expect(SocialRecord.profile(from: bare) == nil)
        bare["handle"] = "ino"
        #expect(SocialRecord.profile(from: bare) == nil)
        bare["displayName"] = "Ino"
        let profile = try #require(SocialRecord.profile(from: bare))
        #expect(profile.characterID == "egg")
        #expect(profile.stats.today(at: now) == 0 && profile.stats.level == 0)
        #expect(profile.status.pose == .away)
    }

    // MARK: - 朋友

    @Test func friendEdgeRoundTrip() throws {
        let edge = FriendEdge(from: owner, to: friend)
        let record = SocialRecord.edge(edge, notice: FriendNotice(senderHandle: "amy", accepts: false))
        #expect(record.recordType == "FriendEdge")
        #expect(record.recordID.recordName == SocialID.edgeName(from: owner, to: friend))
        #expect(SocialRecord.edge(from: record, creatorID: owner) == edge)
        // 兩個方向是兩筆不同的紀錄。
        #expect(SocialRecord.edge(FriendEdge(from: friend, to: owner), notice: FriendNotice(senderHandle: "amy", accepts: false)).recordID != record.recordID)
    }

    // MARK: - 房間

    private let notice = RoomNotice(senderHandle: "amy", roomName: "Library", notifyTo: "o")

    // 加入碼是隨機的，所以只產生一次，每次讀都是同一份。
    private let joinCode = RoomRules.newJoinCode()

    private var config: RoomConfig {
        RoomConfig(roomID: roomID, version: 2, creatorID: owner, ownerID: friend, name: "Library",
                   description: "Quiet", joinCode: joinCode, members: [owner, friend],
                   banned: ["c"], deleted: false)
    }

    @Test func roomConfigRoundTrip() throws {
        let record = SocialRecord.config(config)
        #expect(record.recordType == "RoomConfig")
        #expect(record.recordID.recordName == config.recordName)
        #expect(SocialRecord.config(from: record, creatorID: owner) == config)

        var deleted = config
        deleted.deleted = true
        #expect(SocialRecord.config(from: SocialRecord.config(deleted), creatorID: owner)?.deleted == true)
    }

    @Test func roomConfigTrustsTheVerifiedCreator() throws {
        // 寫的人由 iCloud 驗證，不是紀錄裡寫什麼就是什麼。
        let read = try #require(SocialRecord.config(from: SocialRecord.config(config), creatorID: friend))
        #expect(read.creatorID == friend)
        let broken = CKRecord(recordType: "RoomConfig", recordID: CKRecord.ID(recordName: "x"))
        broken["roomID"] = roomID
        #expect(SocialRecord.config(from: broken, creatorID: owner) == nil)
    }

    @Test func memberRoundTrip() {
        let entry = RoomMemberEntry(roomID: roomID, profileID: friend, joinCode: "", joinedAt: now)
        let record = SocialRecord.entry(entry, notice: notice)
        #expect(record.recordType == "RoomMember")
        #expect(record.recordID.recordName == RoomConfig.memberRecordName(roomID: roomID, profileID: friend))
        #expect(SocialRecord.entry(from: record, creatorID: friend) == entry)
    }

    @Test func handleAndReportFields() {
        let handle = SocialRecord.handle("ino", profileID: owner)
        #expect(handle.recordType == "Handle" && handle.recordID.recordName == "h_ino")
        #expect(handle["profileID"] as? String == owner)
        let report = SocialRecord.report(friend, by: owner, reason: .spam)
        #expect(report.recordType == "Report")
        #expect(report["reporter"] as? String == owner)
        #expect(report["target"] as? String == friend)
        #expect(report["reason"] as? String == "spam")
    }

    /// 內容寫的人跟真正的建立者對不上，就是偽造的。
    @Test func forgedRecordsAreRejected() {
        let creators: [String?] = [friend, nil]
        for creator in creators {
            #expect(SocialRecord.edge(from: SocialRecord.edge(FriendEdge(from: owner, to: friend), notice: FriendNotice(senderHandle: "amy", accepts: false)), creatorID: creator) == nil)
            let entry = RoomMemberEntry(roomID: roomID, profileID: owner, joinCode: "", joinedAt: now)
            #expect(SocialRecord.entry(from: SocialRecord.entry(entry, notice: notice), creatorID: creator) == nil)
            let invite = RoomInvite(roomID: roomID, from: owner, to: friend)
            #expect(SocialRecord.invite(from: SocialRecord.invite(invite, senderHandle: "amy", roomName: "Library"), creatorID: creator) == nil)
        }
        #expect(SocialRecord.config(from: SocialRecord.config(config), creatorID: nil) == nil)
    }

    @Test func inviteDoesNotTakeTheMembersRecordName() {
        // 以前邀請和成員紀錄同名，被邀請的人接受時存不了自己的成員紀錄（Couldn't Save）。
        let sent = RoomInvite(roomID: roomID, from: owner, to: friend)
        let invite = SocialRecord.invite(sent, senderHandle: "amy", roomName: "Library")
        let member = CKRecord.ID(recordName: RoomConfig.memberRecordName(roomID: roomID, profileID: friend))
        #expect(invite.recordID != member)
        #expect(invite.recordID.recordName == RoomConfig.inviteRecordName(roomID: roomID, from: owner, to: friend))
        #expect(invite.recordType == "RoomInvite")
        #expect(invite["roomID"] as? String == roomID)
        #expect(invite["from"] as? String == owner)
        #expect(invite["to"] as? String == friend)
        #expect(SocialRecord.invite(from: invite, creatorID: owner) == sent)
        // 重新邀請時要刪掉的舊名稱，就是以前撞名的那個。
        #expect(RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: friend) == member.recordName)
    }

    @Test func newOwnerCanInviteTheSamePerson() {
        // 公開資料庫只有建立者能改紀錄；轉讓後新房主的邀請不能跟舊房主的同名。
        let fromOld = SocialRecord.invite(RoomInvite(roomID: roomID, from: owner, to: "c"), senderHandle: "amy", roomName: "Library")
        let fromNew = SocialRecord.invite(RoomInvite(roomID: roomID, from: friend, to: "c"), senderHandle: "amy", roomName: "Library")
        #expect(fromOld.recordID != fromNew.recordID)
    }

    @Test func recordNamesNeverCollideAcrossTypes() {
        let names = [
            RoomConfig.recordName(roomID: roomID, version: 1, creatorID: owner),
            RoomConfig.memberRecordName(roomID: roomID, profileID: owner),
            RoomConfig.memberRecordName(roomID: roomID, profileID: friend),
            RoomConfig.inviteRecordName(roomID: roomID, from: friend, to: owner),
            RoomConfig.inviteRecordName(roomID: roomID, from: owner, to: friend),
            SocialID.edgeName(from: owner, to: friend),
        ]
        #expect(Set(names).count == names.count)
    }
}
