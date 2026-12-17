import CloudKit
import Foundation

/// 每個 iCloud 帳號一個只有自己知道的密語，放在私人資料庫：同一個帳號的裝置讀到同一個，別人讀不到。
/// 公開資料庫的紀錄名稱用它來算（`PrivateNames`），別人就沒辦法先佔走。
@MainActor
final class NameSecret {
    private static let recordID = CKRecord.ID(recordName: "nameSecret")
    private let containerID: String
    // 第一次連線才建立：單元測試載入 app 時不會碰到 CloudKit。
    private lazy var database = CKContainer(identifier: containerID).privateCloudDatabase
    private var cached: PrivateNames?
    /// 換帳號就加一：換之前開始讀的密語是上一個帳號的，要重讀。
    private var account = 0
    private var accountObserver: (any NSObjectProtocol)?

    init(containerID: String) {
        self.containerID = containerID
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cached = nil
                self?.account += 1
            }
        }
    }

    func names() async throws -> PrivateNames {
        if let cached { return cached }
        var names: PrivateNames
        var started: Int
        repeat {
            started = account
            let secret = if let stored = try await read() { stored } else { try await create() }
            names = PrivateNames(secret: secret)
        } while started != account
        cached = names
        return names
    }

    private func read() async throws -> String? {
        do {
            return try await database.record(for: Self.recordID)["value"] as? String
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    private func create() async throws -> String {
        let record = CKRecord(recordType: "NameSecret", recordID: Self.recordID)
        let value = UUID().uuidString + UUID().uuidString
        record["value"] = value
        let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
        do {
            _ = try result.saveResults[Self.recordID]?.get()
            return value
        } catch let error as CKError where error.code == .serverRecordChanged {
            // 另一台裝置剛好同時建好了：用它的。
            guard let existing = try await read() else { throw error }
            return existing
        }
    }
}
