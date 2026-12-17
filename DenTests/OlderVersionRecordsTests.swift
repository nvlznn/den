import Foundation
import Testing
@testable import Den

/// 16.0 存的紀錄用的是舊名稱。更新之後還要算數，刪的時候也要一起刪掉。
@MainActor
struct OlderVersionRecordsTests {
    private let cloud = FakeSocialCloud()

    private func signUp(_ id: String) async throws -> FakePerson { try await .signedUp(id, on: cloud) }

    private func befriendOnTheOldVersion(_ amy: FakePerson, _ ben: FakePerson) throws {
        for (from, to) in [(amy, ben), (ben, amy)] {
            try cloud.save(.edge(FriendEdge(from: from.id, to: to.id)), named: "\(from.id)_\(to.id)", as: from.id)
        }
    }

    private func joinOnTheOldVersion(_ room: RoomStore.Room, _ person: FakePerson) throws {
        let entry = RoomMemberEntry(roomID: room.id, profileID: person.id, joinCode: room.config.joinCode, joinedAt: .now)
        try cloud.save(.entry(entry), named: "\(room.id)_\(person.id)", as: person.id)
    }

    /// 16.0 的檔案用 ID 當名稱：更新後第一次開 app 就搬到新名稱，ID、名稱、朋友都還在。
    @Test func oldProfileMovesToItsNewName() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        try befriendOnTheOldVersion(amy, ben)
        let current = try #require(cloud.records[amy.database.names.profile])
        try cloud.delete(amy.database.names.profile, as: amy.id)
        try cloud.save(current.value, named: amy.id, as: amy.id)
        // 還沒開 17.0 的人，別人看不到。
        await ben.social.refresh()
        #expect(ben.social.friends.isEmpty)
        let reopened = amy.relaunched()
        await reopened.social.load()
        #expect(reopened.social.me?.handle == "amy")
        #expect(cloud.creator(of: amy.id) == nil && cloud.creator(of: amy.database.names.profile) == "amy")
        await ben.social.refresh()
        #expect(ben.social.friends.map(\.id) == ["amy"])
    }

    @Test func oldFriendsStayFriends() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        try befriendOnTheOldVersion(amy, ben)
        await amy.social.refresh()
        #expect(amy.social.friends.map(\.id) == ["ben"])
    }

    @Test func removingAFriendDeletesTheOldRecord() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        try befriendOnTheOldVersion(amy, ben)
        await amy.social.refresh()
        #expect(await amy.social.remove("ben"))
        #expect(cloud.creator(of: "amy_ben") == nil)
        await ben.social.refresh()
        #expect(ben.social.friends.isEmpty)
    }

    @Test func deletingTheProfileDeletesOldRecords() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        try befriendOnTheOldVersion(amy, ben)
        try await amy.social.deleteProfile()
        #expect(!cloud.records.values.contains { $0.creator == "amy" })
    }

    @Test func oldMembersStayAndCanLeave() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        try joinOnTheOldVersion(room, ben)
        await ben.rooms.load()
        let joined = try #require(ben.rooms.rooms.first { $0.id == room.id })
        #expect(joined.members.map(\.id) == ["amy", "ben"])
        #expect(await ben.rooms.leave(joined))
        #expect(cloud.creator(of: "\(room.id)_ben") == nil)
        await ben.rooms.load()
        #expect(ben.rooms.rooms.isEmpty)
    }

    @Test func anInviteSentOnBothVersionsShowsOnce() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        for (a, b) in [(amy, ben), (ben, amy)] { #expect(await a.social.sendRequest(to: b.id)) }
        await amy.social.refresh()
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        let old = RoomInvite(roomID: room.id, from: amy.id, to: ben.id)
        try cloud.save(.invite(old), named: old.id, as: amy.id)
        #expect(await amy.rooms.invite([ben.id], to: room))
        await ben.rooms.load()
        #expect(ben.rooms.invites.map(\.roomID) == [room.id])
    }

    /// 舊版存的設定和新版存的是兩筆：用最後改的那筆。
    @Test func editingAnOldRoomKeepsTheEdit() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let created = try await amy.rooms.createRoom(name: "Library", description: "")
        // 換成舊版存的樣子：設定和成員紀錄都是舊名稱。
        let config = created.config
        for person in [amy, ben] { try joinOnTheOldVersion(created, person) }
        let newName = SocialRecord.firstConfigName(roomID: created.id)
        try cloud.save(.config(config), named: SocialRecord.oldFirstConfigName(roomID: created.id, creatorID: amy.id), as: amy.id)
        try cloud.delete(newName, as: amy.id)
        try cloud.delete(amy.database.names.entry(roomID: created.id), as: amy.id)
        // ben 知道房間 ID，先佔走新的第 1 版名稱。
        try cloud.save(.report, named: newName, as: ben.id)
        let reopened = amy.relaunched()
        await reopened.reload()
        let room = try #require(reopened.rooms.rooms.first { $0.id == created.id })
        #expect(await reopened.rooms.updateInfo(room, name: "Quiet Room", description: ""))
        ben.memory.joinedRooms.insert(created.id)
        await ben.rooms.load()
        #expect(ben.rooms.rooms.first?.name == "Quiet Room")
    }
}
