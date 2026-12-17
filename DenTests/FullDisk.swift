import Foundation
import SwiftData
@testable import Den

/// 讀得到、但存不進去的資料庫：跟手機空間滿了的時候一樣。
@MainActor
enum FullDisk {
    static func container(filledBy fill: (ModelContext) throws -> Void) throws -> ModelContainer {
        let schema = Schema([FocusSession.self, FocusTag.self, CharacterLibrary.self, FocusContribution.self, EggPurchase.self])
        let url = URL.temporaryDirectory.appending(path: "FullDisk-\(UUID().uuidString).store")
        let writable = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
        try fill(writable.mainContext)
        try writable.mainContext.save()
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, allowsSave: false, cloudKitDatabase: .none))
    }
}
