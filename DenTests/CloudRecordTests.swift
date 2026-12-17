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
        let record = SocialRecord.profile(named: "n", id: owner, changes: ProfileChanges(
            handle: "ino", displayName: "Ino", characterID: "mochi", stats: stats, status: status))
        #expect(record.recordType == "Profile" && record.recordID.recordName == "n")

        let profile = try #require(SocialRecord.profile(from: record, creatorID: owner))
        #expect(profile.id == owner)
        #expect(profile.handle == "ino" && profile.displayName == "Ino")
        #expect(profile.characterID == "mochi")
        #expect(profile.stats == stats)
        #expect(profile.status == status)
        #expect(profile.status.pose == .paused)
    }

    @Test func stoppingClearsTheStatus() throws {
        let record = SocialRecord.profile(named: "n", id: owner, changes: ProfileChanges(handle: "ino", displayName: "Ino", status: FocusStatus()))
        #expect(try #require(SocialRecord.profile(from: record, creatorID: owner)).status.pose == .away)
    }

    @Test func onlyChangedFieldsAreWritten() {
        let record = SocialRecord.profile(named: "n", id: owner, changes: ProfileChanges(displayName: "Ino"))
        #expect(Set(record.allKeys()) == ["displayName", "profileID"])
    }

    @Test func profileNeedsHandleAndNameButDefaultsTheRest() throws {
        let bare = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: "n"))
        bare["profileID"] = owner
        #expect(SocialRecord.profile(from: bare, creatorID: owner) == nil)
        bare["handle"] = "ino"
        #expect(SocialRecord.profile(from: bare, creatorID: owner) == nil)
        bare["displayName"] = "Ino"
        let profile = try #require(SocialRecord.profile(from: bare, creatorID: owner))
        #expect(profile.characterID == "egg")
        #expect(profile.stats.today(at: now) == 0 && profile.stats.level == 0)
        #expect(profile.status.pose == .away)
    }

    // MARK: - 朋友

    @Test func friendEdgeRoundTrip() throws {
        let edge = FriendEdge(from: owner, to: friend)
        let record = SocialRecord.edge(edge, named: "n", notice: FriendNotice(senderHandle: "amy", accepts: false))
        #expect(record.recordType == "FriendEdge" && record.recordID.recordName == "n")
        #expect(SocialRecord.edge(from: record, creatorID: owner) == edge)
    }

    // MARK: - 房間

    private let notice = RoomNotice(senderHandle: "amy", roomName: "Library", notifyTo: "o")

    // 加入碼是隨機的，所以只產生一次，每次讀都是同一份。
    private let joinCode = RoomRules.newJoinCode()

    private var config: RoomConfig {
        RoomConfig(roomID: roomID, version: 2, creatorID: owner, ownerID: friend, name: "Library",
                   description: "Quiet", joinCode: joinCode, members: [owner, friend],
                   banned: ["c"], deleted: false, createdAt: .distantFuture, updatedAt: .distantPast)
    }

    @Test func roomConfigRoundTrip() throws {
        // 本機建的紀錄沒有伺服器時間，讀回來是最晚建立、最早修改。
        let record = SocialRecord.config(config, named: "n")
        #expect(record.recordType == "RoomConfig" && record.recordID.recordName == "n")
        #expect(SocialRecord.config(from: record, creatorID: owner) == config)

        var deleted = config
        deleted.deleted = true
        #expect(SocialRecord.config(from: SocialRecord.config(deleted, named: "n"), creatorID: owner)?.deleted == true)
    }

    @Test func roomConfigTrustsTheVerifiedCreator() throws {
        // 寫的人由 iCloud 驗證，不是紀錄裡寫什麼就是什麼。
        let read = try #require(SocialRecord.config(from: SocialRecord.config(config, named: "n"), creatorID: friend))
        #expect(read.creatorID == friend)
        let broken = CKRecord(recordType: "RoomConfig", recordID: CKRecord.ID(recordName: "x"))
        broken["roomID"] = roomID
        #expect(SocialRecord.config(from: broken, creatorID: owner) == nil)
    }

    @Test func memberRoundTrip() {
        let entry = RoomMemberEntry(roomID: roomID, profileID: friend, joinCode: "", joinedAt: now)
        let record = SocialRecord.entry(entry, named: "n", notice: notice)
        #expect(record.recordType == "RoomMember" && record.recordID.recordName == "n")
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

    @Test func oldProfileMovesWithEverything() throws {
        let old = SocialRecord.profile(named: owner, id: owner, changes: ProfileChanges(
            handle: "ino", displayName: "Ino", characterID: "mochi", stats: stats))
        old["profileID"] = nil
        let moved = SocialRecord.movedProfile(old, named: "n")
        #expect(moved.recordID.recordName == "n")
        #expect(SocialRecord.profile(from: moved, creatorID: owner) == SocialRecord.profile(from: SocialRecord.profile(
            named: "n", id: owner, changes: ProfileChanges(handle: "ino", displayName: "Ino", characterID: "mochi", stats: stats)), creatorID: owner))
    }

    /// 第 1 版的名稱裡要有房間 ID：拿別的紀錄改過來的不算。
    @Test func firstVersionMustBeNamedAfterTheRoom() {
        var first = config
        first.version = 1
        #expect(SocialRecord.config(from: SocialRecord.config(first, named: SocialRecord.firstConfigName(roomID: roomID)), creatorID: owner) != nil)
        #expect(SocialRecord.config(from: SocialRecord.config(first, named: "\(roomID)_v1_\(owner)"), creatorID: owner) != nil)
        #expect(SocialRecord.config(from: SocialRecord.config(first, named: "\(roomID)_v1_\(owner)"), creatorID: friend) == nil)
        #expect(SocialRecord.config(from: SocialRecord.config(first, named: "n"), creatorID: owner) == nil)
    }

    /// 內容寫的人跟真正的建立者對不上，就是偽造的。
    @Test func forgedRecordsAreRejected() {
        let creators: [String?] = [friend, nil]
        for creator in creators {
            let profile = SocialRecord.profile(named: "n", id: owner, changes: ProfileChanges(handle: "ino", displayName: "Ino"))
            #expect(SocialRecord.profile(from: profile, creatorID: creator) == nil)
            #expect(SocialRecord.edge(from: SocialRecord.edge(FriendEdge(from: owner, to: friend), named: "n", notice: FriendNotice(senderHandle: "amy", accepts: false)), creatorID: creator) == nil)
            let entry = RoomMemberEntry(roomID: roomID, profileID: owner, joinCode: "", joinedAt: now)
            #expect(SocialRecord.entry(from: SocialRecord.entry(entry, named: "n", notice: notice), creatorID: creator) == nil)
            let invite = RoomInvite(roomID: roomID, from: owner, to: friend)
            #expect(SocialRecord.invite(from: SocialRecord.invite(invite, named: "n", senderHandle: "amy", roomName: "Library"), creatorID: creator) == nil)
        }
        #expect(SocialRecord.config(from: SocialRecord.config(config, named: "n"), creatorID: nil) == nil)
    }

    @Test func inviteRoundTrip() {
        let sent = RoomInvite(roomID: roomID, from: owner, to: friend)
        let invite = SocialRecord.invite(sent, named: "n", senderHandle: "amy", roomName: "Library")
        #expect(invite.recordType == "RoomInvite" && invite.recordID.recordName == "n")
        #expect(invite["roomID"] as? String == roomID)
        #expect(invite["from"] as? String == owner)
        #expect(invite["to"] as? String == friend)
        #expect(SocialRecord.invite(from: invite, creatorID: owner) == sent)
        // 跟 16.0 的紀錄名稱一樣，那時拒絕過的邀請才不會又跑出來。
        #expect(sent.id == "\(roomID)_invite_\(owner)_\(friend)")
    }

    // MARK: - 紀錄名稱

    private let mine = PrivateNames(secret: "mine")
    private let theirs = PrivateNames(secret: "theirs")

    @Test func namesComeOnlyFromTheSecret() {
        // 每台裝置算出來都一樣；別人不知道密語，算不出來，也看不出是誰、是哪個房間。
        #expect(mine.edge(to: friend) == PrivateNames(secret: "mine").edge(to: friend))
        #expect(mine.edge(to: friend) != theirs.edge(to: friend))
        #expect(mine.entry(roomID: roomID) != theirs.entry(roomID: roomID))
        #expect(mine.contribution("k") != theirs.contribution("k"))
        #expect(!mine.entry(roomID: roomID).contains(roomID) && !mine.edge(to: friend).contains(friend))
    }

    @Test func newOwnerCanInviteTheSamePerson() {
        // 公開資料庫只有建立者能改紀錄；轉讓後新房主的邀請不能跟舊房主的同名。
        #expect(mine.invite(roomID: roomID, to: "c") != theirs.invite(roomID: roomID, to: "c"))
    }

    @Test func recordNamesNeverCollide() {
        // 以前邀請和成員紀錄同名，被邀請的人接受時存不了自己的成員紀錄（Couldn't Save）。
        let names = [
            mine.config(roomID: roomID, version: 1),
            mine.config(roomID: roomID, version: 2),
            mine.entry(roomID: roomID),
            theirs.entry(roomID: roomID),
            mine.invite(roomID: roomID, to: friend),
            theirs.invite(roomID: roomID, to: owner),
            mine.edge(to: friend),
            mine.contribution(roomID),
        ]
        #expect(Set(names).count == names.count)
    }
}
