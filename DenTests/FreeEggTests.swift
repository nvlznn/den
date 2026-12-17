import SwiftData
import SwiftUI
import Testing
@testable import Den

/// 「New Egg」畫面下面的免費蛋：還沒到顯示進度，到了才有 Claim，按了真的多一顆蛋。
@Suite(.serialized, .enabled(if: !ProcessInfo.processInfo.isiOSAppOnMac))
@MainActor
struct FreeEggTests {
    /// 已經領過新手那顆蛋的人。
    private func start() throws -> (TestApp, CharacterLibrary) {
        let app = try TestApp()
        var collection = CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id))
        _ = collection.claimFreeEgg(color: .white)
        let library = CharacterLibrary(collection: collection)
        app.container.mainContext.insert(library)
        return (app, library)
    }

    private func befriend(_ handle: String, _ app: TestApp) async throws {
        let person = try await FakePerson.signedUp(handle, on: app.cloud)
        for (a, b) in [(app.me, person), (person, app.me)] { #expect(await a.social.sendRequest(to: b.id)) }
        await app.me.reload()
    }

    private func waitToSee(_ text: String, on screen: ScreenDriver) async throws {
        _ = try await screen.wait(for: "“\(text)”") { screen.isShowing(text) ? true : nil }
    }

    @Test func twoFriendsEarnAnEgg() async throws {
        let (app, library) = try start()
        try await app.me.social.createProfile(handle: "myself", displayName: "Me", stats: .empty, characterID: "mochi")
        try await befriend("amy", app)
        try await app.show(AddEggSheet(library: library, selectedCharacterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await waitToSee("1 / 2", on: screen)
            #expect(!screen.isShowing("Claim"))
        }
        try await befriend("ben", app)
        try await app.show(AddEggSheet(library: library, selectedCharacterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Claim")
            _ = try await screen.wait(for: "the new egg") { library.collection.ownedIDs.count == 2 ? true : nil }
        }
        #expect(library.collection.claimedIDs(.friends).count == 1)
        #expect(library.collection.nextGoal(.friends) == 5)
    }

    @Test func levelOneEarnsAnEgg() async throws {
        let (app, library) = try start()
        try await app.show(AddEggSheet(library: library, selectedCharacterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await waitToSee("0 / 1", on: screen)
            #expect(!screen.isShowing("Claim"))
        }
        let end = Date.now.addingTimeInterval(-60)
        app.container.mainContext.insert(FocusSession(startedAt: end.addingTimeInterval(-Level.secondsPerLevel), endedAt: end))
        try await app.show(AddEggSheet(library: library, selectedCharacterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await screen.press("Claim")
            _ = try await screen.wait(for: "the new egg") { library.collection.ownedIDs.count == 2 ? true : nil }
        }
        #expect(library.collection.claimedIDs(.level).count == 1)
    }

    /// 蛋出現之前就有角色的人（舊格式：免費蛋 0 顆、舊角色 1 隻）：沒有免費蛋可領，過了門檻的 Claim 照樣能按。
    @Test func playersFromBeforeEggsGetNoFreeEggButCanClaim() async throws {
        let app = try TestApp()
        let json = #"{"order":["fangfang","mochi","orb","drop","cloud","doudou"],"revealed":["fangfang"],"freeCount":0,"legacyCount":1,"paidSlots":[]}"#
        let library = CharacterLibrary(collection: try JSONDecoder().decode(CharacterCollection.self, from: Data(json.utf8)))
        app.container.mainContext.insert(library)
        let end = Date.now.addingTimeInterval(-60)
        app.container.mainContext.insert(FocusSession(startedAt: end.addingTimeInterval(-Level.secondsPerLevel), endedAt: end))
        try await app.show(AddEggSheet(library: library, selectedCharacterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await waitToSee("Claim", on: screen)
            #expect(!screen.isShowing("Add · Free"))
            try await screen.press("Claim")
            _ = try await screen.wait(for: "the level egg") { library.collection.claimedIDs(.level).count == 1 ? true : nil }
        }
    }

    /// 達成門檻：Character 和 Add New Egg 有紅點；打開 Add Egg 一次就熄，沒領也一樣。
    @Test func dotStaysUntilAddEggIsOpened() async throws {
        let (app, library) = try start()
        let end = Date.now.addingTimeInterval(-60)
        app.container.mainContext.insert(FocusSession(startedAt: end.addingTimeInterval(-Level.secondsPerLevel), endedAt: end))
        let dot = FreeEggDot.accessibilityValue
        try await app.show(HomeView()) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the dot on Character") { screen.value(of: "Character")?.contains(dot) == true ? true : nil }
        }
        try await app.show(CharacterSheet(characterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            _ = try await screen.wait(for: "the dot on Add New Egg") { screen.value(of: "Add New Egg") == dot ? true : nil }
        }
        try await app.show(AddEggSheet(library: library, selectedCharacterID: .constant(""))) { window in
            try await waitToSee("Claim", on: ScreenDriver(window))
        }
        try await app.show(CharacterSheet(characterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await waitToSee("Add New Egg", on: screen)
            #expect(screen.value(of: "Add New Egg") == "")
        }
        try await app.show(HomeView()) { window in
            let screen = ScreenDriver(window)
            try await waitToSee("Character", on: screen)
            #expect(screen.value(of: "Character")?.contains(dot) == false)
        }
        #expect(library.collection.levelEggIDs.isEmpty)
    }

    /// Add Egg 開著的時候朋友才載入完：載入後達成的門檻也算看過，關掉後不會再亮。
    @Test func friendsLoadedWhileOpenCountAsSeen() async throws {
        let (app, library) = try start()
        try await app.me.social.createProfile(handle: "myself", displayName: "Me", stats: .empty, characterID: "mochi")
        try await app.show(AddEggSheet(library: library, selectedCharacterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await waitToSee("0 / 2", on: screen)
            try await befriend("amy", app)
            try await befriend("ben", app)
            try await waitToSee("Claim", on: screen)
        }
        try await app.show(CharacterSheet(characterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await waitToSee("Add New Egg", on: screen)
            #expect(screen.value(of: "Add New Egg") == "")
        }
    }
}
