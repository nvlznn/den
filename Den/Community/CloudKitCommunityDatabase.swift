import CloudKit
import Foundation

@MainActor
final class CloudKitCommunityDatabase: CommunityDatabase {
    private let containerID: String
    // 第一次連線才建立：單元測試載入 app 時不會碰到 CloudKit。
    private lazy var container = CKContainer(identifier: containerID)
    private let secret: NameSecret

    init(containerID: String, secret: NameSecret) {
        self.containerID = containerID
        self.secret = secret
    }

    func isSignedIn() async throws -> Bool {
        try await container.accountStatus() == .available
    }

    func add(seconds: Double, key: String) async throws {
        let name = try await secret.names().contribution(key)
        let record = CKRecord(recordType: "FocusContribution", recordID: CKRecord.ID(recordName: name))
        record["seconds"] = seconds
        do {
            _ = try await container.publicCloudDatabase.save(record)
        } catch let error as CKError where error.code == .serverRecordChanged {
            // 同一段已經在上面了，不再加一次。
        }
    }

    func totalSeconds() async throws -> Double {
        let database = container.publicCloudDatabase
        let query = CKQuery(recordType: "FocusContribution", predicate: NSPredicate(value: true))
        var sum = 0.0
        var page = try await database.records(matching: query, desiredKeys: ["seconds"])
        while true {
            for (_, result) in page.matchResults {
                let seconds = (try result.get()["seconds"] as? NSNumber)?.doubleValue ?? 0
                if seconds.isFinite && seconds > 0 { sum += seconds }
            }
            guard let cursor = page.queryCursor else { return sum }
            try Task.checkCancellation()
            page = try await database.records(continuingMatchFrom: cursor, desiredKeys: ["seconds"])
        }
    }
}
