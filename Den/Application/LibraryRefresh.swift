import Foundation
import SwiftData

/// 打開 app 或 iCloud 帶來新資料之後，把角色資料補齊並存檔。
@MainActor
enum LibraryRefresh {
    /// 回傳接下來該選的角色。
    /// - Parameter syncedSelection: 別台裝置選的角色；可能比角色資料先同步過來。
    static func run(selectedCharacterID: String, syncedSelection: String?, legacyEggs: Set<EggSlot>,
                    purchases: [EggPurchase], sessions: [FocusSession], context: ModelContext) throws -> String {
        let library = try CharacterLibrary.prepare(in: context)
        var collection = library.collection
        collection.paidEggs.formUnion(legacyEggs)
        library.collection = collection
        try library.reconcile(purchases: purchases, context: context)
        for session in sessions { FocusContribution.capture(session, context: context) }
        try context.saveOrRollback()
        return selection(current: selectedCharacterID, synced: syncedSelection, ownedIDs: library.collection.ownedIDs)
    }

    /// 資料到了就換成雲端選的那隻；還沒到就先暫時用第一隻（呼叫的人不要上傳，才不會蓋掉別台的選擇）。
    private static func selection(current: String, synced: String?, ownedIDs: [String]) -> String {
        if let synced, ownedIDs.contains(synced) { return synced }
        if ownedIDs.contains(current) { return current }
        return ownedIDs.first ?? current
    }
}
