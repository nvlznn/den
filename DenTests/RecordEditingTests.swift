import Foundation
import SwiftData
import Testing
@testable import Den

@MainActor
struct RecordEditingTests {
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let study = FocusTag(name: "Study", order: 0)
    private let work = FocusTag(name: "Work", order: 1)

    init() throws {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        [study, work].forEach(container.mainContext.insert)
        try container.mainContext.save()
    }

    private func record(seconds: TimeInterval, tag: FocusTag?) -> FocusSession {
        let session = FocusSession(startedAt: start, endedAt: start.addingTimeInterval(seconds), tag: tag)
        context.insert(session)
        return session
    }

    @Test func addedRecordIsManual() throws {
        try RecordEditing.add(startedAt: start, minutes: 25, tagID: work.id, context: context)
        let saved = try #require(try FocusSession.all(in: context).first)
        #expect(saved.isManual)
        #expect(saved.duration == 1500)
        #expect(saved.tag?.id == work.id)
    }

    @Test func unknownTagFallsBackToTheFirst() throws {
        try RecordEditing.add(startedAt: start, minutes: 25, tagID: UUID(), context: context)
        #expect(try FocusSession.all(in: context).first?.tag?.id == study.id)
    }

    @Test func untouchedMinutesKeepTheExactSeconds() throws {
        let session = record(seconds: 1517, tag: study)
        let later = start.addingTimeInterval(60)
        try RecordEditing.update(session, startedAt: later, minutes: RecordEditing.minutes(of: session), tagID: work.id, context: context)
        #expect(session.duration == 1517)
        #expect(session.startedAt == later)
        #expect(session.tagName == "Work")

        try RecordEditing.update(session, startedAt: later, minutes: 30, tagID: work.id, context: context)
        #expect(session.duration == 1800)
    }

    @Test func recordsLongerThanTheWheelKeepTheirLength() throws {
        let session = record(seconds: 50_000, tag: study)
        #expect(RecordEditing.minutes(of: session) == 720)
        try RecordEditing.update(session, startedAt: start, minutes: 720, tagID: study.id, context: context)
        #expect(session.duration == 50_000)
    }

    @Test func deletedTagNameStaysUntilANewTagIsPicked() throws {
        let session = record(seconds: 600, tag: nil)
        session.tagName = "Gym"
        try RecordEditing.update(session, startedAt: start, minutes: 10, tagID: nil, context: context)
        #expect(session.tag == nil && session.tagName == "Gym")

        try RecordEditing.update(session, startedAt: start, minutes: 10, tagID: work.id, context: context)
        #expect(session.tag?.id == work.id && session.tagName == "Work")
    }

    @Test func deleteRemovesTheRecord() throws {
        try RecordEditing.delete(record(seconds: 600, tag: study), context: context)
        #expect(try FocusSession.all(in: context).isEmpty)
    }
}
