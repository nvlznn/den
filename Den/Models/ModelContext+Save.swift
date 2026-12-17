import SwiftData

extension ModelContext {
    /// 存檔；存不進去就全部還原，畫面才不會顯示其實沒存到的東西。
    func saveOrRollback() throws {
        var touched: [ObjectIdentifier: any PersistentModel.Type] = [:]
        for model in insertedModelsArray + changedModelsArray + deletedModelsArray {
            touched[ObjectIdentifier(type(of: model))] = type(of: model)
        }
        do {
            try save()
        } catch {
            // iOS 26 存檔失敗後只呼叫 `rollback()` 什麼都不會還原，前後都要重讀一次。
            for type in touched.values { reload(type) }
            rollback()
            for type in touched.values { reload(type) }
            throw error
        }
    }

    private func reload<Model: PersistentModel>(_: Model.Type) {
        _ = try? fetch(FetchDescriptor<Model>())
    }
}
