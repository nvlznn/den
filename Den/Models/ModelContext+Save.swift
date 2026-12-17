import SwiftData

extension ModelContext {
    /// 存檔；存不進去就全部還原，畫面才不會顯示其實沒存到的東西。
    func saveOrRollback() throws {
        let touched = insertedModelsArray + changedModelsArray + deletedModelsArray
        do {
            try save()
        } catch {
            // iOS 26 存檔失敗後只呼叫 `rollback()` 什麼都不會還原，前後都要重讀一次。
            for model in touched { reload(model) }
            rollback()
            for model in touched { reload(model) }
            throw error
        }
    }

    private func reload<Model: PersistentModel>(_: Model) {
        _ = try? fetch(FetchDescriptor<Model>())
    }
}
