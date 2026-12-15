import CloudKit
import Foundation
import Testing
@testable import Den

/// 照 CloudKit 公開資料庫的兩條規則做的假資料庫：
/// 1. 紀錄名稱不分類型，一個名稱只能有一筆。
/// 2. 只有建立者能改或刪。
/// 用 app 真正產生的紀錄跑「邀請 → 接受」，紀錄名稱一撞就會失敗（15.0 的 Couldn't Save）。
@MainActor
private struct FakePublicDatabase {
    struct Stored {
        var type: String
        var creator: String
    }

    enum Failure: Error {
        case permission
    }

    private(set) var records: [String: Stored] = [:]

    mutating func save(_ record: CKRecord, as user: String) throws {
        let name = record.recordID.recordName
        if let existing = records[name] {
            guard existing.creator == user, existing.type == record.recordType else { throw Failure.permission }
        }
        records[name] = Stored(type: record.recordType, creator: records[name]?.creator ?? user)
    }

    mutating func delete(_ id: CKRecord.ID, as user: String) throws {
        guard let existing = records[id.recordName] else { return }
        guard existing.creator == user else { throw Failure.permission }
        records[id.recordName] = nil
    }

    /// 跟 `RoomStore.invite` 一樣：先盡量刪舊邀請（失敗不管），再存新邀請。
    mutating func invite(roomID: String, from owner: String, to friends: [String]) throws {
        let plan = RoomStore.invitePlan(roomID: roomID, from: owner, to: friends)
        for id in plan.delete { try? delete(id, as: owner) }
        for record in plan.save { try save(record, as: owner) }
    }

    /// 跟 `RoomStore.join` 一樣：接受邀請用空的加入碼存自己的成員紀錄。
    mutating func accept(roomID: String, as friend: String) throws {
        try save(RoomStore.memberRecord(roomID: roomID, profileID: friend, joinCode: ""), as: friend)
    }

    func creator(of name: String) -> String? { records[name]?.creator }
}

@MainActor
struct RoomInviteFlowTests {
    private let roomID = "ROOM-1"
    private let owner = "owner"
    private let friend = "friend"

    private func config(owner: String? = nil, members: [String], banned: [String] = [], deleted: Bool = false) -> RoomConfig {
        let owner = owner ?? self.owner
        return RoomConfig(roomID: roomID, version: 1, creatorID: owner, ownerID: owner, name: "Library",
                          description: "", joinCode: "abcdef123456", members: members, banned: banned, deleted: deleted)
    }

    /// 房主開房：設定紀錄＋自己的成員紀錄。
    private func openRoom() throws -> FakePublicDatabase {
        var db = FakePublicDatabase()
        try db.save(RoomStore.configRecord(config(members: [owner])), as: owner)
        try db.save(RoomStore.memberRecord(roomID: roomID, profileID: owner, joinCode: "abcdef123456"), as: owner)
        return db
    }

    @Test func invitedFriendCanAccept() throws {
        var db = try openRoom()
        try db.invite(roomID: roomID, from: owner, to: [friend])
        try db.accept(roomID: roomID, as: friend)
        #expect(db.creator(of: RoomConfig.memberRecordName(roomID: roomID, profileID: friend)) == friend)
    }

    @Test func invitingSeveralFriendsAtOnce() throws {
        var db = try openRoom()
        let friends = ["a", "b", "c"]
        try db.invite(roomID: roomID, from: owner, to: friends)
        for person in friends { try db.accept(roomID: roomID, as: person) }
    }

    @Test func oldInviteBlocksAcceptingUntilTheOwnerReinvites() throws {
        var db = try openRoom()
        // 15.0 的邀請跟成員紀錄同名。
        let legacy = CKRecord(recordType: "RoomInvite",
                              recordID: CKRecord.ID(recordName: RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: friend)))
        try db.save(legacy, as: owner)
        #expect(throws: FakePublicDatabase.Failure.self) { try db.accept(roomID: roomID, as: friend) }

        try db.invite(roomID: roomID, from: owner, to: [friend])
        try db.accept(roomID: roomID, as: friend)
    }

    @Test func ownerLoadingTheRoomClearsOldInvites() throws {
        var db = try openRoom()
        let legacy = CKRecord(recordType: "RoomInvite",
                              recordID: CKRecord.ID(recordName: RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: friend)))
        try db.save(legacy, as: owner)
        let room = config(members: [owner, friend])
        let ownerEntry = RoomMemberEntry(roomID: roomID, profileID: owner, joinCode: room.joinCode, joinedAt: .now)
        for id in RoomStore.staleInviteIDs(config: room, valid: [ownerEntry]) { try? db.delete(id, as: owner) }
        try db.accept(roomID: roomID, as: friend)
    }

    @Test func formerOwnerClearsTheirOldInviteAfterATransfer() throws {
        var db = try openRoom()
        let legacy = CKRecord(recordType: "RoomInvite",
                              recordID: CKRecord.ID(recordName: RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: friend)))
        try db.save(legacy, as: owner)
        let newOwner = "newOwner"
        let before = config(members: [owner, newOwner, friend])
        let joined = [owner, newOwner].map { RoomMemberEntry(roomID: roomID, profileID: $0, joinCode: "", joinedAt: .now) }
        // 轉讓後前任房主不在名單上、也離開了；新房主刪不掉前任建的舊邀請。
        let after = config(owner: newOwner, members: [newOwner, friend])
        let newOwnerEntry = RoomMemberEntry(roomID: roomID, profileID: newOwner, joinCode: "", joinedAt: .now)
        for id in RoomStore.staleInviteIDs(config: after, valid: [newOwnerEntry]) { try? db.delete(id, as: newOwner) }
        #expect(throws: FakePublicDatabase.Failure.self) { try db.accept(roomID: roomID, as: friend) }
        // 所以 `transfer` 在前任離開前，用轉讓前的名單先清。
        for id in RoomStore.staleInviteIDs(config: before, valid: joined) { try? db.delete(id, as: owner) }
        try db.accept(roomID: roomID, as: friend)
    }

    @Test func friendWhoWasInTheRoomBeforeCanBeInvitedAgain() throws {
        var db = try openRoom()
        // 對方以前加入過，成員紀錄還在（例如被移出後還沒開 app）。15.0 這時房主按 Send 就失敗。
        try db.accept(roomID: roomID, as: friend)
        try db.invite(roomID: roomID, from: owner, to: [friend])
        try db.accept(roomID: roomID, as: friend)
        // 舊名稱上是對方自己的紀錄，房主刪不掉，也就不會誤刪。
        #expect(db.creator(of: RoomConfig.memberRecordName(roomID: roomID, profileID: friend)) == friend)
    }

    @Test func newOwnerCanInviteSomeoneTheOldOwnerInvited() throws {
        var db = try openRoom()
        let newOwner = "newOwner"
        try db.invite(roomID: roomID, from: owner, to: [friend])
        try db.invite(roomID: roomID, from: newOwner, to: [friend])
        try db.accept(roomID: roomID, as: friend)
    }

    @Test func staleInvitesSkipTheOwnerJoinedAndBannedPeople() {
        let room = config(members: [owner, "joined", "pending", "banned"], banned: ["banned"])
        let valid = [owner, "joined"].map { RoomMemberEntry(roomID: roomID, profileID: $0, joinCode: "", joinedAt: .now) }
        let names = RoomStore.staleInviteIDs(config: room, valid: valid).map(\.recordName)
        #expect(names == [RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: "pending")])
    }

    // MARK: 能不能加入

    @Test func invitedFriendJoinsWithoutACode() {
        #expect(RoomStore.accessProblem(config: config(members: [owner, friend]), myID: friend, joinCode: "") == nil)
    }

    @Test func strangerNeedsTheRightCode() {
        let room = config(members: [owner])
        #expect(RoomStore.accessProblem(config: room, myID: friend, joinCode: "") == .notAllowed)
        #expect(RoomStore.accessProblem(config: room, myID: friend, joinCode: "wrong") == .notAllowed)
        #expect(RoomStore.accessProblem(config: room, myID: friend, joinCode: "abcdef123456") == nil)
    }

    @Test func bannedOrMissingRoomsAreRefused() {
        #expect(RoomStore.accessProblem(config: config(members: [owner, friend], banned: [friend]), myID: friend, joinCode: "abcdef123456") == .notAllowed)
        #expect(RoomStore.accessProblem(config: config(members: [owner, friend], deleted: true), myID: friend, joinCode: "") == .notFound)
        #expect(RoomStore.accessProblem(config: nil, myID: friend, joinCode: "") == .notFound)
    }

    @Test func acceptedFriendCountsAsAMember() {
        // 接受邀請時存的加入碼是空的，靠名單算成員。
        let room = config(members: [owner, friend])
        let entries = [
            RoomMemberEntry(roomID: roomID, profileID: owner, joinCode: room.joinCode, joinedAt: Date(timeIntervalSince1970: 1)),
            RoomMemberEntry(roomID: roomID, profileID: friend, joinCode: "", joinedAt: Date(timeIntervalSince1970: 2)),
        ]
        #expect(RoomMembership.members(config: room, entries: entries).map(\.profileID) == [owner, friend])
    }

    @Test func memberRecordHasTheFieldsTheRoomReads() {
        let record = RoomStore.memberRecord(roomID: roomID, profileID: friend, joinCode: "", joinedAt: Date(timeIntervalSince1970: 5))
        #expect(record.recordType == "RoomMember")
        #expect(record.recordID.recordName == RoomConfig.memberRecordName(roomID: roomID, profileID: friend))
        #expect(record["roomID"] as? String == roomID)
        #expect(record["profileID"] as? String == friend)
        #expect(record["joinCode"] as? String == "")
        #expect(record["joinedAt"] as? Date == Date(timeIntervalSince1970: 5))
    }
}
