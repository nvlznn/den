import Foundation
import SwiftData

/// 標籤的新增、修改、刪除，預設標籤的建立，以及 iCloud 同步後的整理。
@MainActor
enum TagMaintenance {
    /// 帳號第一次使用時放幾個預設標籤。回傳新建的第一個標籤，給畫面當作預設選擇。
    ///
    /// 只能在 iCloud 第一次下載完成之後呼叫（見 `CloudSyncMonitor`）。用過 app 的帳號至少一定有一個標籤，
    /// 所以下載完還是 0 個標籤，才代表這個帳號第一次使用；重新安裝不會再建一組。
    static func seedIfEmpty(context: ModelContext) -> FocusTag? {
        let existing = (try? context.fetchCount(FetchDescriptor<FocusTag>())) ?? 0
        guard existing == 0 else { return nil }

        let tags = FocusTag.defaultNames.enumerated().map { FocusTag(name: $1, order: $0) }
        tags.forEach(context.insert)
        try? context.save()
        return tags.first
    }

    /// 順序最前面的標籤；一個都沒有就建一個「Study」。每筆紀錄都一定要有標籤，所以存檔前用它補底。
    static func fallbackTag(context: ModelContext) -> FocusTag {
        let descriptor = FetchDescriptor<FocusTag>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.name)])
        if let first = (try? context.fetch(descriptor))?.first {
            return first
        }
        let tag = FocusTag(name: FocusTag.defaultNames[0], order: 0)
        context.insert(tag)
        return tag
    }

    /// 指定的標籤；沒指定或已經被刪掉時用 `fallbackTag`。
    static func tagOrFallback(id: UUID?, context: ModelContext) -> FocusTag {
        if let id {
            let descriptor = FetchDescriptor<FocusTag>(predicate: #Predicate { $0.id == id })
            if let tag = (try? context.fetch(descriptor))?.first { return tag }
        }
        return fallbackTag(context: context)
    }

    /// 加在最後面。空白的名稱不處理。新增、改名、排序、刪除存不進去時都維持原樣並丟出錯誤。
    static func add(name: String, context: ModelContext) throws {
        let name = cleaned(name)
        guard !name.isEmpty else { return }
        let last = (try? context.fetch(FetchDescriptor<FocusTag>()))?.map(\.order).max() ?? -1
        context.insert(FocusTag(name: name, order: last + 1))
        // 如果有標籤被刪掉的紀錄原本就叫這個名字，它們歸到新標籤底下。
        reattachOrphans(context: context)
        try context.saveOrRollback()
    }

    /// 改名，底下的紀錄一起改。空白的名稱、沒改的名稱不處理（以前存下來超過上限的名稱也不會被截短）。
    static func rename(_ tag: FocusTag, to name: String, context: ModelContext) throws {
        guard name.trimmingCharacters(in: .whitespacesAndNewlines) != tag.name else { return }
        let name = cleaned(name)
        guard !name.isEmpty else { return }
        tag.name = name
        for session in tag.sessions ?? [] { session.tagName = name }
        reattachOrphans(context: context)
        try context.saveOrRollback()
    }

    /// 照傳進來的順序排。
    static func reorder(_ tags: [FocusTag], context: ModelContext) throws {
        for (index, tag) in tags.enumerated() { tag.order = index }
        try context.saveOrRollback()
    }

    /// 刪掉標籤。底下的紀錄不搬走，改成記住原本的標籤名稱，所以在紀錄和統計裡仍然顯示原名。
    /// 至少要留一個標籤：只剩一個時什麼都不做、回傳 nil。成功時回傳剩下的第一個標籤，
    /// 給「目前選的標籤就是被刪掉的那個」時改選用。
    @discardableResult
    static func delete(_ tag: FocusTag, context: ModelContext) throws -> FocusTag? {
        let descriptor = FetchDescriptor<FocusTag>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.name)])
        guard let next = (try? context.fetch(descriptor))?.first(where: { $0.id != tag.id }) else { return nil }
        for session in tag.sessions ?? [] {
            session.tagName = tag.name
            session.tag = nil
        }
        context.delete(tag)
        try context.saveOrRollback()
        return next
    }

    /// 標籤被刪掉的紀錄（孤兒）只記得原本的名字。有同名的標籤時，這些紀錄就歸到它底下。
    /// iCloud 同步進新標籤之後呼叫。在背景整理，存不進去就等下次同步再整理一次，不打擾使用者。
    static func adoptOrphans(context: ModelContext) {
        if reattachOrphans(context: context) { try? context.saveOrRollback() }
    }

    /// 只改不存，跟呼叫的人的其他修改一起存。回傳有沒有改到東西。
    @discardableResult
    private static func reattachOrphans(context: ModelContext) -> Bool {
        let tagDescriptor = FetchDescriptor<FocusTag>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.name)])
        guard let tags = try? context.fetch(tagDescriptor), !tags.isEmpty else { return false }

        var byName: [String: FocusTag] = [:]
        for tag in tags where byName[normalized(tag.name)] == nil {
            byName[normalized(tag.name)] = tag
        }

        let orphanDescriptor = FetchDescriptor<FocusSession>(predicate: #Predicate { $0.tag == nil })
        guard let orphans = try? context.fetch(orphanDescriptor) else { return false }

        var changed = false
        for session in orphans {
            guard let name = session.tagName, let tag = byName[normalized(name)] else { continue }
            session.tag = tag
            session.tagName = tag.name
            changed = true
        }
        return changed
    }

    /// 輸入框裡的名稱，最多 `FocusTag.maxNameLength` 字。以前存下來的長名稱打開改名時照原樣顯示，改了才套用上限。
    static func draft(_ value: String, renaming original: String?) -> String {
        value == original ? value : String(value.prefix(FocusTag.maxNameLength))
    }

    /// 去頭尾空白，最多 `FocusTag.maxNameLength` 字。
    private static func cleaned(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(FocusTag.maxNameLength))
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 同名的標籤合併成一個（例如重裝後 iCloud 還沒同步完就先建了預設標籤）。
    /// 留下順序最前面的那個，其他的紀錄改掛到它身上後刪除。
    /// 回傳被合併掉的標籤 id → 留下來的標籤 id。
    @discardableResult
    static func mergeDuplicates(context: ModelContext) -> [UUID: UUID] {
        guard let fetched = try? context.fetch(FetchDescriptor<FocusTag>()) else { return [:] }
        // 每台裝置都要留下同一個（最後再比 id），不然兩台各留一個、各刪另一個，
        // 同步後兩個都沒了，跨裝置選的標籤也對不上。
        let tags = fetched.sorted {
            ($0.order, $0.name, $0.id.uuidString) < ($1.order, $1.name, $1.id.uuidString)
        }

        var keepers: [String: FocusTag] = [:]
        var replaced: [UUID: UUID] = [:]
        for tag in tags {
            let key = tag.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let keeper = keepers[key] else {
                keepers[key] = tag
                continue
            }
            for session in tag.sessions ?? [] {
                session.tag = keeper
                session.tagName = keeper.name
            }
            replaced[tag.id] = keeper.id
            context.delete(tag)
        }
        if !replaced.isEmpty {
            try? context.save()
        }
        return replaced
    }
}
