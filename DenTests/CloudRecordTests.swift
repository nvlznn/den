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
        let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: owner))
        record["handle"] = "ino"
        record["displayName"] = "Ino"
        SocialStore.write(stats: stats, characterID: "mochi", to: record)
        let status = FocusStatus(focusStart: now, pausedAt: now.addingTimeInterval(60))
        SocialStore.write(status: status, to: record)

        let profile = try #require(SocialStore.profile(from: record))
        #expect(profile.id == owner)
        #expect(profile.handle == "ino" && profile.displayName == "Ino")
        #expect(profile.characterID == "mochi")
        #expect(profile.stats == stats)
        #expect(profile.status == status)
        #expect(profile.status.pose == .paused)
    }

    @Test func stoppingClearsTheStatus() throws {
        let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: owner))
        record["handle"] = "ino"
        record["displayName"] = "Ino"
        SocialStore.write(status: FocusStatus(focusStart: now), to: record)
        SocialStore.write(status: FocusStatus(), to: record)
        #expect(try #require(SocialStore.profile(from: record)).status.pose == .away)
    }

    @Test func profileNeedsHandleAndNameButDefaultsTheRest() throws {
        let bare = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: owner))
        #expect(SocialStore.profile(from: bare) == nil)
        bare["handle"] = "ino"
        #expect(SocialStore.profile(from: bare) == nil)
        bare["displayName"] = "Ino"
        let profile = try #require(SocialStore.profile(from: bare))
        #expect(profile.characterID == "egg")
        #expect(profile.stats.today(at: now) == 0 && profile.stats.level == 0)
        #expect(profile.status.pose == .away)
    }

    // MARK: - 朋友

    @Test func friendEdgeRoundTrip() throws {
        let record = SocialStore.edgeRecord(from: owner, to: friend)
        #expect(record.recordType == "FriendEdge")
        #expect(record.recordID.recordName == SocialID.edgeName(from: owner, to: friend))
        #expect(SocialStore.edge(from: record) == FriendEdge(from: owner, to: friend))
        // 兩個方向是兩筆不同的紀錄。
        #expect(SocialStore.edgeRecord(from: friend, to: owner).recordID != record.recordID)
    }

    // MARK: - 房間

    // 加入碼是隨機的，所以只產生一次，每次讀都是同一份。
    private let joinCode = RoomRules.newJoinCode()

    private var config: RoomConfig {
        RoomConfig(roomID: roomID, version: 2, creatorID: owner, ownerID: friend, name: "Library",
                   description: "Quiet", joinCode: joinCode, members: [owner, friend],
                   banned: ["c"], deleted: false)
    }

    @Test func roomConfigRoundTrip() throws {
        let record = RoomStore.configRecord(config)
        #expect(record.recordType == "RoomConfig")
        #expect(record.recordID.recordName == config.recordName)
        #expect(RoomStore.config(from: record, creatorID: owner) == config)

        var deleted = config
        deleted.deleted = true
        #expect(RoomStore.config(from: RoomStore.configRecord(deleted), creatorID: owner)?.deleted == true)
    }

    @Test func roomConfigTrustsTheVerifiedCreator() throws {
        // 寫的人由 iCloud 驗證，不是紀錄裡寫什麼就是什麼。
        let read = try #require(RoomStore.config(from: RoomStore.configRecord(config), creatorID: friend))
        #expect(read.creatorID == friend)
        let broken = CKRecord(recordType: "RoomConfig", recordID: CKRecord.ID(recordName: "x"))
        broken["roomID"] = roomID
        #expect(RoomStore.config(from: broken, creatorID: owner) == nil)
    }

    @Test func inviteDoesNotTakeTheMembersRecordName() {
        // 以前邀請和成員紀錄同名，被邀請的人接受時存不了自己的成員紀錄（Couldn't Save）。
        let invite = RoomStore.inviteRecord(roomID: roomID, from: owner, to: friend)
        let member = CKRecord.ID(recordName: RoomConfig.memberRecordName(roomID: roomID, profileID: friend))
        #expect(invite.recordID != member)
        #expect(invite.recordID.recordName == RoomConfig.inviteRecordName(roomID: roomID, from: owner, to: friend))
        #expect(invite.recordType == "RoomInvite")
        #expect(invite["roomID"] as? String == roomID)
        #expect(invite["from"] as? String == owner)
        #expect(invite["to"] as? String == friend)
        // 重新邀請時要刪掉的舊名稱，就是以前撞名的那個。
        #expect(RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: friend) == member.recordName)
    }

    @Test func newOwnerCanInviteTheSamePerson() {
        // 公開資料庫只有建立者能改紀錄；轉讓後新房主的邀請不能跟舊房主的同名。
        let fromOld = RoomStore.inviteRecord(roomID: roomID, from: owner, to: "c")
        let fromNew = RoomStore.inviteRecord(roomID: roomID, from: friend, to: "c")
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
