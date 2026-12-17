import Foundation
import SwiftData
import Testing
@testable import Den

@MainActor
struct TagMaintenanceTests {
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    init() throws {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func tags() throws -> [FocusTag] {
        try context.fetch(FetchDescriptor<FocusTag>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.name)]))
    }

    private func session(tag: FocusTag?) -> FocusSession {
        let session = FocusSession(startedAt: start, endedAt: start.addingTimeInterval(600), tag: tag)
        context.insert(session)
        return session
    }

    @Test func seedsDefaultsOnlyOnce() throws {
        let first = try #require(TagMaintenance.seedIfEmpty(context: context))
        #expect(try tags().map(\.name) == FocusTag.defaultNames)
        #expect(first.name == FocusTag.defaultNames[0])
        #expect(TagMaintenance.seedIfEmpty(context: context) == nil)
        #expect(try tags().count == FocusTag.defaultNames.count)
    }

    @Test func fallbackUsesFirstTagOrCreatesOne() throws {
        let created = TagMaintenance.fallbackTag(context: context)
        #expect(created.name == FocusTag.defaultNames[0])

        let earlier = FocusTag(name: "Read", order: -1)
        context.insert(earlier)
        try context.save()
        #expect(TagMaintenance.fallbackTag(context: context).id == earlier.id)
    }

    @Test func deletingKeepsTheNameOnRecords() throws {
        let study = FocusTag(name: "Study", order: 0)
        let work = FocusTag(name: "Work", order: 1)
        context.insert(study)
        context.insert(work)
        let record = session(tag: work)
        try context.save()

        let next = try TagMaintenance.delete(work, context: context)
        #expect(next?.id == study.id)
        #expect(record.tag == nil)
        #expect(record.tagName == "Work")
        #expect(try tags().map(\.name) == ["Study"])
    }

    @Test func lastTagCannotBeDeleted() throws {
        let only = FocusTag(name: "Study", order: 0)
        context.insert(only)
        try context.save()
        #expect(try TagMaintenance.delete(only, context: context) == nil)
        #expect(try tags().count == 1)
    }

    @Test func orphansJoinTagWithTheSameName() throws {
        let orphan = session(tag: nil)
        orphan.tagName = "  study "
        let unrelated = session(tag: nil)
        unrelated.tagName = "Gym"
        let study = FocusTag(name: "Study", order: 0)
        context.insert(study)
        try context.save()

        TagMaintenance.adoptOrphans(context: context)
        #expect(orphan.tag?.id == study.id)
        #expect(orphan.tagName == "Study")
        #expect(unrelated.tag == nil)
    }

    @Test func duplicatesMergeIntoTheFirstOne() throws {
        let keeper = FocusTag(name: "Study", order: 0)
        let duplicate = FocusTag(name: "study ", order: 3)
        let other = FocusTag(name: "Work", order: 1)
        [keeper, duplicate, other].forEach(context.insert)
        let moved = session(tag: duplicate)
        try context.save()

        let replaced = TagMaintenance.mergeDuplicates(context: context)
        #expect(replaced == [duplicate.id: keeper.id])
        #expect(moved.tag?.id == keeper.id)
        #expect(try tags().map(\.name) == ["Study", "Work"])
        #expect(TagMaintenance.mergeDuplicates(context: context).isEmpty)
    }

    @Test func sameOrderDuplicatesPickTheSameKeeperEverywhere() throws {
        // 兩台裝置各自合併時要留下同一個，所以最後比 id。
        let a = FocusTag(name: "Study", order: 0)
        let b = FocusTag(name: "Study", order: 0)
        context.insert(a)
        context.insert(b)
        try context.save()
        let expectedKeeper = [a, b].min { $0.id.uuidString < $1.id.uuidString }!
        let replaced = TagMaintenance.mergeDuplicates(context: context)
        #expect(replaced.values.first == expectedKeeper.id)
    }

    @Test func addingTrimsGoesLastAndAdoptsOldRecords() throws {
        context.insert(FocusTag(name: "Study", order: 4))
        let orphan = session(tag: nil)
        orphan.tagName = "Gym"
        try context.save()

        try TagMaintenance.add(name: "  Gym ", context: context)
        try TagMaintenance.add(name: "   ", context: context)
        #expect(try tags().map(\.name) == ["Study", "Gym"])
        #expect(try tags().last?.order == 5)
        #expect(orphan.tag?.name == "Gym")
    }

    @Test func renamingUpdatesItsRecords() throws {
        let tag = FocusTag(name: "Study", order: 0)
        context.insert(tag)
        let record = session(tag: tag)
        try context.save()

        try TagMaintenance.rename(tag, to: " Math ", context: context)
        #expect(tag.name == "Math")
        #expect(record.tagName == "Math")
        try TagMaintenance.rename(tag, to: " ", context: context)
        #expect(tag.name == "Math")
    }

    @Test func reorderingFollowsTheGivenOrder() throws {
        let a = FocusTag(name: "A", order: 0)
        let b = FocusTag(name: "B", order: 1)
        [a, b].forEach(context.insert)
        try TagMaintenance.reorder([b, a], context: context)
        #expect(try tags().map(\.name) == ["B", "A"])
    }
}
