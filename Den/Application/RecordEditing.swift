import Foundation
import SwiftData

/// 手動新增、修改、刪除一筆紀錄。
@MainActor
enum RecordEditing {
    static let minuteRange = 1...720

    /// 編輯畫面上顯示的分鐘數：四捨五入，並限制在可以選的範圍內。
    static func minutes(of session: FocusSession) -> Int {
        let rounded = Int((session.duration / 60).rounded())
        return min(max(rounded, minuteRange.lowerBound), minuteRange.upperBound)
    }

    /// 手動補的紀錄。會出現在紀錄裡，但不算進等級。
    static func add(startedAt: Date, minutes: Int, tagID: UUID?, context: ModelContext) {
        context.insert(FocusSession(
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(TimeInterval(minutes * 60)),
            tag: TagMaintenance.tagOrFallback(id: tagID, context: context),
            isManual: true
        ))
        try? context.save()
    }

    /// 分鐘數沒動就保留原本精確到秒的長度；標籤已被刪掉又沒選新的，就維持原本的標籤名稱。
    static func update(_ session: FocusSession, startedAt: Date, minutes: Int, tagID: UUID?, context: ModelContext) {
        let duration = minutes == Self.minutes(of: session) ? session.duration : TimeInterval(minutes * 60)
        let keepsDeletedTag = session.tag == nil && tagID == nil
        if !keepsDeletedTag {
            let tag = TagMaintenance.tagOrFallback(id: tagID, context: context)
            session.tag = tag
            session.tagName = tag.name
        }
        session.startedAt = startedAt
        session.endedAt = startedAt.addingTimeInterval(duration)
        try? context.save()
    }

    static func delete(_ session: FocusSession, context: ModelContext) {
        context.delete(session)
        try? context.save()
    }
}
