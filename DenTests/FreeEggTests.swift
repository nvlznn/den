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

    /// 新手那顆還沒領、但已經過門檻：要看到 Claim（先領上面那顆才能按），不能出現「1 / 1」。
    @Test func reachedGoalsShowClaimBeforeTheFirstEgg() async throws {
        let app = try TestApp()
        let library = CharacterLibrary(collection: CharacterCollection(shuffledIDs: PetSprites.characters.map(\.id)))
        app.container.mainContext.insert(library)
        let end = Date.now.addingTimeInterval(-60)
        app.container.mainContext.insert(FocusSession(startedAt: end.addingTimeInterval(-Level.secondsPerLevel), endedAt: end))
        try await app.show(AddEggSheet(library: library, selectedCharacterID: .constant(""))) { window in
            let screen = ScreenDriver(window)
            try await waitToSee("Claim", on: screen)
            #expect(screen.isShowing("Add · Free"))
            #expect(!screen.isShowing("1 / 1"))
        }
    }
}
