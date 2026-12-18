import SwiftData
import SwiftUI
import Testing
@testable import Den

/// 存不進去時，真的在畫面上按一遍：要跳出「Couldn’t Save」，而且停在原本的地方。
@Suite(.serialized, .enabled(if: !ProcessInfo.processInfo.isiOSAppOnMac))
@MainActor
struct SaveAlertTests {
    private let failed = String.couldntSave

    nonisolated private static var canSwipe: Bool {
        if #available(iOS 27, *) { true } else { false }
    }

    // MARK: 手機空間滿了

    private func fullDisk() throws -> TestApp {
        try TestApp(container: try FullDisk.container { ScreenshotDemo.seed($0) })
    }

    @Test func endingAFocusSession() async throws {
        let app = try fullDisk()
        app.controller.timer.start(.stopwatch, characterID: "mochi", at: .now.addingTimeInterval(-600))
        try await app.show(HomeView()) { window in
            let screen = ScreenDriver(window)
            try await screen.press("End")
            try await screen.waitForAlert(failed)
            #expect(app.controller.timer.isRunning)
            // 關掉提示之後還能再按一次。
            try await screen.press("OK")
            try await screen.press("End")
            try await screen.waitForAlert(failed)
        }
    }

    @Test func savingAndDeletingARecord() async throws {
        let app = try fullDisk()
        try await app.show(RecordSheet()) { window in
            try await ScreenDriver(window).press("Done")
            try await ScreenDriver(window).waitForAlert(failed)
        }
        let record = try #require(try FocusSession.all(in: app.container.mainContext).last)
        try await app.show(RecordSheet(editing: record)) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Delete Record")
            try await screen.waitForAlert(failed)
        }
    }

    @Test(.enabled(if: canSwipe)) func swipingARecordAway() async throws {
        let app = try fullDisk()
        let count = try FocusSession.all(in: app.container.mainContext).count
        try await app.show(NavigationStack { RecordsView() }) { window in
            let screen = ScreenDriver(window)
            try await screen.swipe("Study", "Delete")
            try await screen.waitForAlert(failed)
        }
        #expect(try FocusSession.all(in: app.container.mainContext).count == count)
    }

    @Test func addingATag() async throws {
        let app = try fullDisk()
        try await app.show(TagSheet(selectedTagID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Add Tag")
            try await screen.waitForAlert("Add Tag")
            try await type("Gym", in: screen)
            try await screen.press("Add")
            try await screen.waitForAlert(failed)
        }
    }

    @Test(.enabled(if: canSwipe)) func renamingAndDeletingATag() async throws {
        let app = try fullDisk()
        try await app.show(TagSheet(selectedTagID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await screen.swipe("Study", "Rename")
            try await screen.waitForAlert("Rename")
            try await type("Math", in: screen)
            try await screen.press("Save")
            try await screen.waitForAlert(failed)
            try await screen.press("OK")

            try await screen.swipe("Study", "Delete")
            try await screen.waitForAlert(failed)
            try await screen.press("OK")
            _ = try await screen.wait(for: "the old tag") { screen.isShowing("Study") && !screen.isShowing("Math") ? true : nil }
        }
    }

    private func type(_ text: String, in screen: ScreenDriver) async throws {
        let field = try await screen.wait(for: "text field") { screen.alertField }
        field.text = text
        field.sendActions(for: .editingChanged)
        try await Task.sleep(for: .milliseconds(100))
    }

    @Test(.enabled(if: canSwipe)) func renamingACharacter() async throws {
        let app = try fullDisk()
        let name = try #require(CharacterLibrary.current(in: app.container.mainContext)?.collection.name(for: "mochi"))
        try await app.show(CharacterSheet(characterID: .constant("mochi"))) { window in
            let screen = ScreenDriver(window)
            try await screen.swipe(name, "Rename")
            try await screen.waitForAlert("Rename")
            try await type("Pal", in: screen)
            try await screen.press("Save")
            try await screen.waitForAlert(failed)
        }
    }

    @Test func choosingTheFirstEgg() async throws {
        let app = try TestApp(container: try FullDisk.container {
            $0.insert(CharacterLibrary(collection: CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))))
        })
        let library = try #require(CharacterLibrary.current(in: app.container.mainContext))
        try await app.show(FirstEggView(library: library, selectedCharacterID: .constant(""), syncsChoice: false)) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Let’s go!")
            try await screen.waitForAlert(failed)
        }
        #expect(library.collection.ownedIDs.isEmpty)
    }

    @Test func namingANewFriend() async throws {
        struct Full: Error {}
        var isClosed = false
        let hatched = Celebration(characterID: "raymii", duration: 1800, levelBefore: 0, levelAfter: 1, characterName: "Raymii", totalFocus: Level.secondsPerLevel, didHatch: true)
        try await TestApp().show(CelebrationView(celebration: hatched) { name in
            if name != nil { throw Full() }
            isClosed = true
        }) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Done")
            try await screen.waitForAlert(failed)
            try await screen.press("OK")
            // 存不進去就不能再改（改了也存不了），之後到 Characters 改。
            #expect(!screen.isShowing("Rename"))
            // 一直存不進去也要關得掉。
            try await screen.press("Done")
            #expect(isClosed)
        }
    }

    /// 改名後留在慶祝畫面，名字馬上換掉；按 Done 才存。
    @Test func renamingANewFriendStaysOnTheCelebration() async throws {
        var saved: String?
        let hatched = Celebration(characterID: "raymii", duration: 1800, levelBefore: 0, levelAfter: 1, characterName: "Raymii", totalFocus: Level.secondsPerLevel, didHatch: true)
        try await TestApp().show(CelebrationView(celebration: hatched) { saved = $0 }) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Rename")
            try await screen.waitForAlert("Name Your New Friend")
            try await type("Pal", in: screen)
            try await screen.press("Save")
            _ = try await screen.wait(for: "the new name") { screen.isShowing("Pal") ? true : nil }
            #expect(saved == nil)
            try await screen.press("Done")
            #expect(saved == "Pal")
        }
    }

    // MARK: 沒有網路

    @Test func addingAFriend() async throws {
        let app = try TestApp()
        try await app.fill()
        _ = try await FakePerson.signedUp("ben", on: app.cloud)
        try await app.show(LinkedPersonSheet(profileID: "ben")) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "ben") { screen.isShowing("Add") ? true : nil }
            app.cloud.isOffline = true
            try await screen.press("Add")
            try await screen.waitForAlert(failed)
        }
    }

    @Test func acceptingARequest() async throws {
        let app = try TestApp()
        try await app.fill()
        let ben = try await FakePerson.signedUp("ben", on: app.cloud)
        #expect(await ben.social.sendRequest(to: app.me.id))
        await app.me.reload()
        try await app.show(FriendsView()) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the request") { screen.isShowing("Accept") ? true : nil }
            app.cloud.isOffline = true
            try await screen.press("Accept")
            try await screen.waitForAlert(failed)
        }
    }

    /// 我加入別人的房間。
    private func guestRoom(_ app: TestApp) async throws -> RoomStore.Room {
        let amy = try await FakePerson.signedUp("amy", on: app.cloud)
        try await app.me.social.createProfile(handle: "myself", displayName: "Me", stats: .empty, characterID: "mochi")
        let room = try await amy.rooms.createRoom(name: "Library", description: "")
        try await app.me.rooms.join(room.link)
        return try #require(app.me.rooms.rooms.first)
    }

    @Test func leavingARoom() async throws {
        let app = try TestApp()
        let room = try await guestRoom(app)
        app.cloud.isOffline = true
        try await app.show(RoomInfoSheet(roomID: room.id)) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Leave Room")
            try await screen.waitForAlert("Leave Room?")
            try await screen.press("Leave")
            try await screen.waitForAlert(failed)
            #expect(app.me.rooms.rooms.map(\.id) == [room.id])
        }
    }

    @Test func changingMyRoom() async throws {
        let app = try TestApp()
        try await app.fill()
        let room = try #require(app.me.rooms.rooms.first)
        app.cloud.isOffline = true
        try await app.show(NavigationStack { EditRoomView(room: room) }) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Save")
            try await screen.waitForAlert(failed)
        }
        try await app.show(NewOwnerSheet(room: room)) { window in
            let screen = ScreenDriver(window)
            try await screen.pressRow("amy")
            try await screen.waitForAlert("Make @amy the Owner?")
            try await screen.press("Leave")
            try await screen.waitForAlert(failed)
        }
    }
}
