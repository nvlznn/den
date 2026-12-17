import Foundation
import Testing
@testable import Den

/// 幾個帳號在同一個假 iCloud 上開房、邀請、加入、離開、轉讓。
@MainActor
struct RoomFlowTests {
    private let cloud = FakeSocialCloud()

    private func signUp(_ id: String) async throws -> FakePerson { try await .signedUp(id, on: cloud) }

    /// `owner` 開的房間，`guests` 都用 QR code 加入了。
    private func openRoom(_ owner: FakePerson, _ guests: FakePerson...) async throws -> String {
        let room = try await owner.rooms.createRoom(name: "Library", description: "Quiet")
        for guest in guests { try await guest.rooms.join(room.link) }
        await owner.rooms.reload(room.id)
        return room.id
    }

    private func room(_ id: String, of person: FakePerson) throws -> RoomStore.Room {
        try #require(person.rooms.rooms.first { $0.id == id })
    }

    /// 15.0 以前的邀請：跟對方的成員紀錄同名。
    private func sendLegacyInvite(roomID: String, from owner: FakePerson, to guest: String) throws {
        let name = RoomConfig.legacyInviteRecordName(roomID: roomID, profileID: guest)
        try cloud.save(.invite(RoomInvite(id: name, roomID: roomID, from: owner.id, to: guest)), named: name, as: owner.id)
    }

    // MARK: 開房、加入

    @Test func createdRoomIsThereAfterReopening() async throws {
        let amy = try await signUp("amy")
        // 剛開的房間查詢還查不到，靠記住的名稱讀。
        cloud.queriesLag = true
        let id = try await openRoom(amy)
        let reopened = amy.relaunched()
        await reopened.reload()
        let found = try room(id, of: reopened)
        #expect(found.name == "Library" && found.config.description == "Quiet" && found.isOwner("amy"))
        #expect(found.members.map(\.id) == ["amy"])
    }

    @Test func badRoomNamesAreRefused() async throws {
        let amy = try await signUp("amy")
        await #expect(throws: RoomStore.JoinError.notAllowed) { try await amy.rooms.createRoom(name: "  ", description: "") }
        #expect(amy.rooms.rooms.isEmpty)
    }

    @Test func joiningByQRCode() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy)
        let link = try room(id, of: amy).link
        let summary = try #require(try await ben.rooms.preview(link))
        #expect(summary.name == "Library" && summary.memberCount == 1)
        try await ben.rooms.join(link)
        #expect(try room(id, of: ben).members.map(\.id) == ["amy", "ben"])
        await amy.rooms.reload(id)
        // 房主把新成員寫進名單，之後重設 QR code 才不會被踢掉。
        #expect(try room(id, of: amy).config.members == ["amy", "ben"])
    }

    @Test func roomJoinedOnAnotherDeviceIsFound() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy, ben)
        // 沒有共用任何記住的東西，只靠查詢。
        let otherDevice = FakePerson("ben", on: cloud)
        await otherDevice.reload()
        #expect(otherDevice.rooms.rooms.map(\.id) == [id])
    }

    @Test func joiningIsRefusedWhenItShouldBe() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy)
        let link = try room(id, of: amy).link
        await #expect(throws: RoomStore.JoinError.notAllowed) { try await ben.rooms.join(RoomLink(roomID: id, joinCode: "wrong")) }
        await #expect(throws: RoomStore.JoinError.notFound) { try await ben.rooms.join(RoomLink(roomID: UUID().uuidString, joinCode: "x")) }
        #expect(try await ben.rooms.preview(RoomLink(roomID: UUID().uuidString, joinCode: "x")) == nil)

        cloud.isOffline = true
        await #expect(throws: RoomStore.JoinError.failed) { try await ben.rooms.join(link) }
        // 連不上不能說成「找不到房間」。
        await #expect(throws: FakeSocialCloud.Failure.self) { try await ben.rooms.preview(link) }
        await #expect(throws: RoomStore.JoinError.failed) { try await ben.rooms.createRoom(name: "Mine", description: "") }
        cloud.isOffline = false

        #expect(await amy.rooms.deleteRoom(try room(id, of: amy)))
        await #expect(throws: RoomStore.JoinError.notFound) { try await ben.rooms.join(link) }
        #expect(ben.rooms.rooms.isEmpty)
    }

    @Test func roomsHoldEightPeople() async throws {
        let amy = try await signUp("amy")
        let id = try await openRoom(amy)
        let link = try room(id, of: amy).link
        for number in 1..<RoomRules.maxMembers { try await signUp("guest\(number)").rooms.join(link) }
        let late = try await signUp("late")
        await #expect(throws: RoomStore.JoinError.full) { try await late.rooms.join(link) }
    }

    @Test func tenRoomsAreTheLimit() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        for _ in 0..<RoomRules.maxRooms { _ = try await openRoom(amy) }
        await #expect(throws: RoomStore.JoinError.tooManyRooms) { try await amy.rooms.createRoom(name: "One More", description: "") }
        let link = try room(try await openRoom(ben), of: ben).link
        await #expect(throws: RoomStore.JoinError.tooManyRooms) { try await amy.rooms.join(link) }
    }

    // MARK: 邀請

    @Test func invitedFriendCanAccept() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy)
        #expect(await amy.rooms.invite(["ben"], to: try room(id, of: amy)))
        await ben.rooms.load()
        let invite = try #require(ben.rooms.invites.first)
        #expect(invite.roomName == "Library" && invite.from?.id == "amy" && invite.memberCount == 1)
        #expect(ben.rooms.pendingCount == 1)
        try await ben.rooms.accept(invite)
        #expect(try room(id, of: ben).members.map(\.id) == ["amy", "ben"])
        await ben.rooms.load()
        #expect(ben.rooms.invites.isEmpty)
    }

    @Test func invitingSeveralFriendsAtOnce() async throws {
        let amy = try await signUp("amy")
        let id = try await openRoom(amy)
        let friends = ["ben", "cat", "dan"]
        #expect(await amy.rooms.invite(friends, to: try room(id, of: amy)))
        for name in friends {
            let friend = try await signUp(name)
            await friend.rooms.load()
            try await friend.rooms.accept(try #require(friend.rooms.invites.first))
        }
        await amy.rooms.reload(id)
        #expect(Set(try room(id, of: amy).members.map(\.id)) == ["amy", "ben", "cat", "dan"])
    }

    @Test func declinedInviteStaysAway() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy)
        #expect(await amy.rooms.invite(["ben"], to: try room(id, of: amy)))
        await ben.rooms.load()
        ben.rooms.decline(try #require(ben.rooms.invites.first))
        await ben.rooms.load()
        #expect(ben.rooms.invites.isEmpty && ben.rooms.rooms.isEmpty)
    }

    @Test func invitesFromBlockedPeopleAreHidden() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy)
        #expect(await ben.social.block(try #require(amy.social.me)))
        #expect(await amy.rooms.invite(["ben"], to: try room(id, of: amy)))
        await ben.rooms.load()
        #expect(ben.rooms.invites.isEmpty)
    }

    @Test func onlyTheOwnersInvitesCount() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben"), cat = try await signUp("cat")
        let id = try await openRoom(amy, ben)
        // ben 不是房主，自己建了一筆邀請。
        try await ben.database.saveInvites([RoomInvite(roomID: id, from: "ben", to: "cat")], senderHandle: "ben", roomName: "Library")
        await cat.rooms.load()
        #expect(cat.rooms.invites.isEmpty)
        #expect(await !ben.rooms.invite(["cat"], to: try room(id, of: ben)))
    }

    @Test func oldInviteBlocksAcceptingUntilTheOwnerReinvites() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy)
        // 這次開 app 已經清過這個房間的舊邀請，不會再自動清；ben 的要靠重新邀請。
        #expect(await amy.rooms.invite(["cat"], to: try room(id, of: amy)))
        try sendLegacyInvite(roomID: id, from: amy, to: "ben")
        let link = try room(id, of: amy).link
        await #expect(throws: RoomStore.JoinError.failed) { try await ben.rooms.join(link) }
        #expect(await amy.rooms.invite(["ben"], to: try room(id, of: amy)))
        try await ben.rooms.join(link)
        #expect(try room(id, of: ben).members.count == 2)
    }

    @Test func ownerLoadingTheRoomClearsOldInvites() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy)
        // 名單上有 ben，但他的位置被舊邀請佔著。
        var config = try room(id, of: amy).config
        config.members.append("ben")
        try await amy.database.saveConfig(config)
        try sendLegacyInvite(roomID: id, from: amy, to: "ben")
        await amy.relaunched().reload()
        try await ben.rooms.join(RoomLink(roomID: id, joinCode: ""))
        #expect(try room(id, of: ben).members.count == 2)
    }

    @Test func friendWhoWasInTheRoomBeforeCanBeInvitedAgain() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy, ben)
        #expect(await amy.rooms.kick("ben", from: try room(id, of: amy)))
        #expect(try room(id, of: amy).members.map(\.id) == ["amy"])
        await amy.rooms.reload(id)
        #expect(try room(id, of: amy).members.map(\.id) == ["amy"])
        await ben.rooms.load()
        #expect(ben.rooms.rooms.isEmpty)
        await #expect(throws: RoomStore.JoinError.notAllowed) { try await ben.rooms.join(try self.room(id, of: amy).link) }

        #expect(await amy.rooms.invite(["ben"], to: try room(id, of: amy)))
        await ben.rooms.load()
        try await ben.rooms.accept(try #require(ben.rooms.invites.first))
        #expect(try room(id, of: ben).members.map(\.id) == ["amy", "ben"])
    }

    // MARK: 離開、轉讓、刪除

    @Test func leavingIsSeenByEveryone() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy, ben)
        #expect(await ben.rooms.leave(try room(id, of: ben)))
        #expect(ben.rooms.rooms.isEmpty)
        await ben.rooms.load()
        #expect(ben.rooms.rooms.isEmpty)
        await amy.rooms.reload(id)
        #expect(try room(id, of: amy).members.map(\.id) == ["amy"])
    }

    @Test func leavingDuringAReloadStaysLeft() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy, ben)
        // 房間都讀完了，卡在最後抓成員檔案的時候離開：手上的結果已經是舊的。
        cloud.holdOne(after: 4)
        let reloading = Task { await ben.rooms.reload(id) }
        try await cloud.waitUntilHeld(1)
        #expect(await ben.rooms.leave(try room(id, of: ben)))
        cloud.releaseOne()
        await reloading.value
        #expect(ben.rooms.rooms.isEmpty && ben.memory.joinedRooms.isEmpty)
    }

    @Test func transferredRoomIsRunByTheNewOwner() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben"), cat = try await signUp("cat")
        let id = try await openRoom(amy, ben)
        // amy 以前用舊版邀請過 cat，離開前要清掉，不然 cat 永遠加不進來。
        var config = try room(id, of: amy).config
        config.members.append("cat")
        try await amy.database.saveConfig(config)
        try sendLegacyInvite(roomID: id, from: amy, to: "cat")
        var stale = try room(id, of: amy)
        stale.config = config
        #expect(await amy.rooms.transfer(stale, to: "ben"))
        #expect(amy.rooms.rooms.isEmpty)

        await ben.rooms.reload(id)
        let taken = try room(id, of: ben)
        #expect(taken.isOwner("ben") && taken.config.creatorID == "ben" && taken.config.version == 2)
        #expect(taken.members.map(\.id) == ["ben"])
        #expect(await ben.rooms.updateInfo(taken, name: "Ben’s", description: ""))
        #expect(await ben.rooms.invite(["cat"], to: try room(id, of: ben)))
        await cat.rooms.load()
        try await cat.rooms.accept(try #require(cat.rooms.invites.first))
        #expect(try room(id, of: cat).name == "Ben’s")
        // 前任房主改不了了。
        #expect(await !amy.rooms.updateInfo(taken, name: "Mine", description: ""))
    }

    @Test func deletedRoomDisappearsForMembers() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy, ben)
        #expect(await amy.rooms.deleteRoom(try room(id, of: amy)))
        #expect(amy.rooms.rooms.isEmpty)
        await ben.rooms.reload(id)
        #expect(ben.rooms.rooms.isEmpty)
        #expect(cloud.creator(of: RoomConfig.memberRecordName(roomID: id, profileID: "ben")) == nil)
    }

    @Test func resettingTheQRCodeKeepsMembersAndExpiresTheOldCode() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben"), cat = try await signUp("cat")
        let id = try await openRoom(amy, ben)
        let old = try room(id, of: amy).link
        #expect(await amy.rooms.resetQRCode(try room(id, of: amy)))
        #expect(try room(id, of: amy).link != old)
        await ben.rooms.reload(id)
        #expect(try room(id, of: ben).members.count == 2)
        await #expect(throws: RoomStore.JoinError.notAllowed) { try await cat.rooms.join(old) }
    }

    @Test func offlineOwnerActionsReportFailure() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben")
        let id = try await openRoom(amy, ben)
        let before = try room(id, of: amy)
        cloud.isOffline = true
        #expect(await !amy.rooms.kick("ben", from: before))
        #expect(await !amy.rooms.resetQRCode(before))
        #expect(await !amy.rooms.updateInfo(before, name: "New", description: ""))
        #expect(await !amy.rooms.invite(["cat"], to: before))
        #expect(await !amy.rooms.transfer(before, to: "ben"))
        #expect(await !amy.rooms.deleteRoom(before))
        #expect(try room(id, of: amy) == before)
        // 沒離開成就還在房間裡：以前會先消失，下次載入又跑回來。
        #expect(await !ben.rooms.leave(try room(id, of: ben)))
        #expect(ben.rooms.rooms.map(\.id) == [id] && ben.memory.joinedRooms[id] != nil)
    }

    /// 房主換好了才斷線：再按一次要能離開，不能永遠卡在「存不進去」。
    @Test func transferInterruptedBeforeLeavingCanBeFinished() async throws {
        let amy = try await signUp("amy"), ben = try await signUp("ben"), cat = try await signUp("cat")
        let id = try await openRoom(amy, ben)
        // ben 是接手的房主，再轉讓給 cat。
        #expect(await amy.rooms.transfer(try room(id, of: amy), to: "ben"))
        await ben.rooms.reload(id)
        #expect(await ben.rooms.invite(["cat"], to: try room(id, of: ben)))
        await cat.rooms.load()
        try await cat.rooms.accept(try #require(cat.rooms.invites.first))
        await ben.rooms.reload(id)

        let before = try room(id, of: ben)
        cloud.holdOne(after: 1)
        let transferring = Task { await ben.rooms.transfer(before, to: "cat") }
        try await cloud.waitUntilHeld(1)
        cloud.isOffline = true
        cloud.releaseOne()
        #expect(await !transferring.value)
        #expect(try !room(id, of: ben).isOwner("ben"))

        cloud.isOffline = false
        #expect(await ben.rooms.transfer(before, to: "cat"))
        #expect(ben.rooms.rooms.isEmpty)
        await cat.rooms.reload(id)
        #expect(try room(id, of: cat).isOwner("cat"))
        #expect(try room(id, of: cat).members.map(\.id) == ["cat"])
    }

    // MARK: 載入中

    @Test func firstLoadIsNotMistakenForNoRooms() async throws {
        let amy = try await signUp("amy")
        #expect(amy.rooms.firstLoad == .loading)
        await amy.rooms.load()
        #expect(amy.rooms.firstLoad == .loaded && amy.rooms.rooms.isEmpty)

        let reopened = amy.relaunched()
        await reopened.social.load()
        cloud.isOffline = true
        await reopened.rooms.load()
        #expect(reopened.rooms.firstLoad == .failed)
        cloud.isOffline = false
        await reopened.rooms.load()
        #expect(reopened.rooms.firstLoad == .loaded)
    }

    @Test func roomsStayOnScreenWhenAReloadFails() async throws {
        let amy = try await signUp("amy")
        let id = try await openRoom(amy)
        await amy.rooms.load()
        cloud.isOffline = true
        await amy.rooms.load()
        #expect(amy.rooms.rooms.map(\.id) == [id] && amy.rooms.firstLoad == .loaded)
    }

    @Test func roomCreatedDuringALoadIsKept() async throws {
        let amy = try await signUp("amy")
        _ = try await openRoom(amy)
        cloud.isHeld = true
        let loading = Task { await amy.rooms.load() }
        try await cloud.waitUntilHeld(1)
        let creating = Task { try await amy.rooms.createRoom(name: "Second", description: "") }
        try await cloud.waitUntilHeld(2)
        cloud.isHeld = false
        _ = try await creating.value
        await loading.value
        #expect(amy.rooms.rooms.map(\.name) == ["Library", "Second"])
    }
}

/// 加入規則和名單。
struct RoomAccessTests {
    private func config(members: [String], banned: [String] = []) -> RoomConfig {
        RoomConfig(roomID: "ROOM-1", version: 1, creatorID: "owner", ownerID: "owner", name: "Library", description: "",
                   joinCode: "abcdef123456", members: members, banned: banned, deleted: false)
    }

    @Test func strangersNeedTheRightCode() {
        let room = config(members: ["owner", "friend"])
        #expect(room.admits("friend", joinCode: ""))
        #expect(!room.admits("stranger", joinCode: ""))
        #expect(!room.admits("stranger", joinCode: "wrong"))
        #expect(room.admits("stranger", joinCode: "abcdef123456"))
    }

    @Test func bannedPeopleCannotUseTheCode() {
        #expect(!config(members: ["owner", "friend"], banned: ["friend"]).admits("friend", joinCode: "abcdef123456"))
    }

    @Test func pendingSkipsTheOwnerJoinedAndBannedPeople() {
        let room = config(members: ["owner", "joined", "pending", "banned"], banned: ["banned"])
        #expect(room.pendingMembers(joined: ["owner", "joined"]) == ["pending"])
    }
}
