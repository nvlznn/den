import Foundation
import Testing
@testable import Den

/// 公開資料庫的紀錄名稱先搶先贏。壞人用公開的檔案 ID、房間 ID 算得出來的名稱都先佔走，
/// 加好友、加入、邀請、轉讓都還是要成功；也不能讓他搶走房間。
@MainActor
struct RecordNameSquattingTests {
    private let cloud = FakeSocialCloud()

    private func signUp(_ id: String) async throws -> FakePerson { try await .signedUp(id, on: cloud) }

    /// 壞人用自己的帳號先建一筆紀錄，佔走這個名稱。
    private func squat(_ name: String, by person: FakePerson) throws {
        try cloud.save(.report, named: name, as: person.id)
    }

    private func room(_ id: String, of person: FakePerson) throws -> RoomStore.Room {
        try #require(person.rooms.rooms.first { $0.id == id })
    }

    @Test func squattedFriendNameCannotBlockAnAdd() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben"), mallory = try await signUp("mallory")
        try squat("amy_ben", by: mallory)
        #expect(await amy.social.sendRequest(to: ben.id))
        await ben.social.refresh()
        #expect(ben.social.requests.map(\.id) == ["amy"])
    }

    @Test func squattedMemberNameCannotBlockJoining() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben"), mallory = try await signUp("mallory")
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        try await mallory.rooms.join(room.link)
        try squat("\(room.id)_ben", by: mallory)
        try await ben.rooms.join(room.link)
        await ben.rooms.reload(room.id)
        #expect(try self.room(room.id, of: ben).members.map(\.id).contains("ben"))
    }

    @Test func squattedInviteNameCannotBlockAnInvite() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben"), mallory = try await signUp("mallory")
        for (a, b) in [(amy, ben), (ben, amy)] { #expect(await a.social.sendRequest(to: b.id)) }
        await amy.social.refresh()
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        try await mallory.rooms.join(room.link)
        try squat("\(room.id)_invite_amy_ben", by: mallory)
        #expect(await amy.rooms.invite([ben.id], to: room))
        await ben.rooms.load()
        #expect(ben.rooms.invites.map(\.roomID) == [room.id])
    }

    @Test func squattedHandoverNameCannotBlockTheNewOwner() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben"), mallory = try await signUp("mallory")
        let created = try await amy.rooms.createRoom(name: "Library", description: "")
        try await ben.rooms.join(created.link)
        try await mallory.rooms.join(created.link)
        await amy.rooms.reload(created.id)
        try squat("\(created.id)_v2_ben", by: mallory)
        #expect(await amy.rooms.transfer(try room(created.id, of: amy), to: ben.id))
        await ben.rooms.reload(created.id)
        #expect(await ben.rooms.kick(mallory.id, from: try room(created.id, of: ben)))
    }

    /// 檔案 ID 從 iCloud 帳號算得出來：還沒建檔案的人，名稱可能先被佔走。
    @Test func squattedProfileNameCannotBlockSigningUp() async throws {
        let mallory = try await signUp("mallory")
        try squat("cat", by: mallory)
        let cat = try await signUp("cat")
        #expect(cat.social.me?.handle == "cat")
        #expect(try await mallory.social.search(handle: "cat")?.id == "cat")
    }

    /// 16.0 的檔案名稱（就是檔案 ID）被別人佔走：還是刪得掉自己的檔案，別人的紀錄不動。
    @Test func squattedOldNamesCannotBlockDeletingTheProfile() async throws {
        let mallory = try await signUp("mallory")
        try squat("cat", by: mallory)
        let cat = try await signUp("cat")
        try await cat.social.deleteProfile()
        #expect(cat.social.phase == .needsProfile)
        #expect(cloud.creator(of: "cat") == "mallory")
    }

    /// 16.0 的第 1 版名稱也算得出來：被佔走了，房主還是改得了房間。
    @Test func squattedOldFirstVersionNameCannotLockTheOwnerOut() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        try await ben.rooms.join(room.link)
        try squat(SocialRecord.oldFirstConfigName(roomID: room.id, creatorID: amy.id), by: ben)
        await amy.rooms.reload(room.id)
        #expect(await amy.rooms.updateInfo(try self.room(room.id, of: amy), name: "Quiet Room", description: ""))
    }

    /// 欄位改得了：壞人拿自己更早建的紀錄，改成這個房間的「第 1 版、房主是我」。
    @Test func aMemberCannotTakeOverTheRoomWithAnOlderRecord() async throws {
        let amy = try await signUp("amy"), aaron = try await signUp("aaron"), ben = try await signUp("ben")
        var early = RoomConfig(roomID: "EARLY", version: 1, creatorID: aaron.id, ownerID: aaron.id, name: "Mine", description: "",
                               joinCode: "", members: [aaron.id], banned: [], deleted: false, createdAt: .now, updatedAt: .now)
        try cloud.save(.config(early), named: "early", as: aaron.id)
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        try await aaron.rooms.join(room.link)
        early.roomID = room.id
        try cloud.save(.config(early), named: "early", as: aaron.id)
        try await ben.rooms.join(room.link)
        let seen = try self.room(room.id, of: ben)
        #expect(seen.name == "Library" && seen.isOwner(amy.id))
    }

    /// 成員知道房間 ID，可以自己寫一筆「第 1 版、房主是我」。真的房主最早建，只認那一筆。
    @Test func aMemberCannotTakeOverTheRoomWithAFakeFirstVersion() async throws {
        let amy = try await signUp("amy"), aaron = try await signUp("aaron"), ben = try await signUp("ben")
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        try await aaron.rooms.join(room.link)
        var fake = room.config
        fake.creatorID = aaron.id
        fake.ownerID = aaron.id
        fake.name = "Mine"
        try cloud.save(.config(fake), named: "hijack", as: aaron.id)
        try await ben.rooms.join(room.link)
        let seen = try self.room(room.id, of: ben)
        #expect(seen.name == "Library" && seen.isOwner(amy.id))
    }
}
