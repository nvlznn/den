import Foundation
import Testing
@testable import Den

/// 16.0 的使用者只按更新、什麼都不點：打開 app 就把舊資料接上。
@MainActor
struct UpdatingFrom16Tests {
    private let cloud = FakeSocialCloud()

    /// 把 17.0 存的紀錄換成 16.0 的名稱：檔案用檔案 ID，好友 `from_to`，成員 `房間ID_成員`，第 1 版 `房間ID_v1_建立者`。
    private func moveToOldName(_ name: String, _ oldName: String, of person: FakePerson) throws {
        let stored = try #require(cloud.records[name])
        try cloud.delete(name, as: person.id)
        try cloud.save(stored.value, named: oldName, as: person.id)
    }

    @Test func justUpdatingBringsEverythingOver() async throws {
        let me = try await FakePerson.signedUp("myself", on: cloud)
        let amy = try await FakePerson.signedUp("amy", on: cloud)
        for (a, b) in [(me, amy), (amy, me)] { #expect(await a.social.sendRequest(to: b.id)) }
        let myRoom = try await me.rooms.createRoom(name: "Library", description: "")
        try await amy.rooms.join(myRoom.link)
        let amysRoom = try await amy.rooms.createRoom(name: "Cafe", description: "")

        // 我的資料全部換回 16.0 的樣子；amy 已經更新了。
        try moveToOldName(me.database.names.profile, me.id, of: me)
        try moveToOldName(me.database.names.edge(to: amy.id), "\(me.id)_\(amy.id)", of: me)
        try moveToOldName(amy.database.names.edge(to: me.id), "\(amy.id)_\(me.id)", of: amy)
        try moveToOldName(SocialRecord.firstConfigName(roomID: myRoom.id),
                          SocialRecord.oldFirstConfigName(roomID: myRoom.id, creatorID: me.id), of: me)
        try moveToOldName(me.database.names.entry(roomID: myRoom.id), "\(myRoom.id)_\(me.id)", of: me)
        try moveToOldName(amy.database.names.entry(roomID: myRoom.id), "\(myRoom.id)_\(amy.id)", of: amy)
        let invite = RoomInvite(roomID: amysRoom.id, from: amy.id, to: me.id)
        try cloud.save(.invite(invite), named: invite.id, as: amy.id)

        let updated = me.relaunched()
        let app = try TestApp(me: updated)
        // 手機裡的角色和紀錄（SwiftData）16.0 和 17.0 的格式一樣，原樣留著。
        ScreenshotDemo.seed(app.container.mainContext)
        app.permission.state = .allowed
        // 測試的視窗不會自己變成前景，這裡照真的 app 打開時一樣設成 active。
        try await app.show(RootView().environment(\.scenePhase, .active)) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the push subscription") {
                app.subscriptions.current[me.id] == Set(SocialNotice.allCases) ? true : nil
            }
            _ = try await screen.wait(for: "the profile to move") {
                cloud.creator(of: me.database.names.profile) == me.id && cloud.records[me.id] == nil ? true : nil
            }
            // 好友、房間、邀請是分開讀的，各自等到出現。
            _ = try await screen.wait(for: "amy as a friend") { updated.social.friends.map(\.id) == [amy.id] ? true : nil }
            _ = try await screen.wait(for: "my room") { updated.rooms.rooms.contains { $0.id == myRoom.id } ? true : nil }
            _ = try await screen.wait(for: "amy's invite") { updated.rooms.invites.map(\.roomID) == [amysRoom.id] ? true : nil }
        }

        #expect(updated.social.me?.handle == "myself")
        let room = try #require(updated.rooms.rooms.first { $0.id == myRoom.id })
        #expect(room.members.map(\.id).sorted() == [amy.id, me.id])
        await amy.social.refresh()
        #expect(amy.social.friends.map(\.id) == [me.id])
    }
}
