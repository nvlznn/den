import Foundation
import Observation
import SwiftData

/// 上傳這個帳號還沒算進去的時數，再讀全體總時數。紀錄內容、標籤、角色和日期都不會公開。
@MainActor
@Observable
final class CommunityFocusStore {
    private static let totalKey = "communityTotalSeconds"

    /// 上次抓到的總時數；抓不到時保留。
    private(set) var totalSeconds: Double?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private let database: any CommunityDatabase
    @ObservationIgnored private let defaults: UserDefaults

    init(database: any CommunityDatabase, defaults: UserDefaults = .standard) {
        self.database = database
        self.defaults = defaults
        totalSeconds = defaults.object(forKey: Self.totalKey) as? Double
    }

    func refresh(context: ModelContext) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let pending = try context.fetch(FetchDescriptor<FocusContribution>(predicate: #Predicate { !$0.uploaded }))
            if !pending.isEmpty, let accountID = try await database.accountID() {
                for item in pending {
                    try Task.checkCancellation()
                    try await database.add(seconds: item.seconds, key: item.key, accountID: accountID)
                    item.uploaded = true
                    try context.save()
                }
            }
            let total = try await database.totalSeconds()
            try Task.checkCancellation()
            totalSeconds = total
            defaults.set(total, forKey: Self.totalKey)
        } catch {
            // 沒傳成的還留著，下次再傳；畫面保留上次的總時數。
        }
    }
}
