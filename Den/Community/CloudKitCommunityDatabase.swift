import CloudKit
import CryptoKit
import Foundation

@MainActor
final class CloudKitCommunityDatabase: CommunityDatabase {
    private let containerID: String
    // 第一次連線才建立：單元測試載入 app 時不會碰到 CloudKit。
    private lazy var container = CKContainer(identifier: containerID)

    init(containerID: String) {
        self.containerID = containerID
    }

    func accountID() async throws -> String? {
        guard try await container.accountStatus() == .available else { return nil }
        return try await container.userRecordID().recordName
    }

    func add(seconds: Double, key: String, accountID: String) async throws {
        let record = CKRecord(recordType: "FocusContribution", recordID: CKRecord.ID(recordName: Self.recordName(accountID: accountID, key: key)))
        record["seconds"] = seconds
        do {
            _ = try await container.publicCloudDatabase.save(record)
        } catch let error as CKError where error.code == .serverRecordChanged {
            // 同一段已經在上面了，不再加一次。
        }
    }

    /// 加上 iCloud 帳號再雜湊：不同人不會撞名，也看不出是誰。
    static func recordName(accountID: String, key: String) -> String {
        SHA256.hash(data: Data((accountID + ":" + key).utf8)).map { String(format: "%02x", $0) }.joined()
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
