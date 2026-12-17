import CloudKit
import UIKit

/// 社交通知：iCloud 在別人寫入「`notifyTo` 是我」的紀錄時直接推播，文字用紀錄裡的欄位填。
@MainActor
final class CloudKitPushSubscriptions: PushSubscriptions {
    private let containerID: String
    // 第一次用到才建立：單元測試載入 app 時不會碰到 CloudKit。
    private lazy var database = CKContainer(identifier: containerID).publicCloudDatabase

    init(containerID: String) {
        self.containerID = containerID
    }

    func replace(with notices: Set<SocialNotice>, for target: PushTarget) async throws {
        // 推播要先向 Apple 登記這台裝置；只有用社交功能的人才需要。
        if !notices.isEmpty { UIApplication.shared.registerForRemoteNotifications() }
        let saving = notices.map { $0.subscription(for: target) }
        let deleting = SocialNotice.allCases.filter { !notices.contains($0) }.map(\.subscriptionID)
        let result = try await database.modifySubscriptions(saving: saving, deleting: deleting)
        for (_, saved) in result.saveResults { _ = try saved.get() }
        for (_, deleted) in result.deleteResults {
            // 本來就沒有的訂閱，刪不到也算完成。
            if case .failure(let error as CKError) = deleted, error.code == .unknownItem { continue }
            try deleted.get()
        }
    }
}

extension SocialNotice {
    var subscriptionID: String { "notice.\(rawValue)" }

    var recordKind: SocialRecord.Kind {
        switch self {
        case .friendRequests: .edge
        case .roomInvites: .roomInvite
        case .newMembers: .roomMember
        case .roomOwnership: .roomConfig
        }
    }

    /// 轉讓房主是前房主改自己那一筆，所以要連修改也算。
    var firesOn: CKQuerySubscription.Options {
        self == .roomOwnership ? [.firesOnRecordCreation, .firesOnRecordUpdate] : [.firesOnRecordCreation]
    }

    /// 誰造成這筆紀錄：被封鎖的人就不通知。轉讓房主的紀錄沒有前房主的欄位。
    var senderField: String? {
        switch self {
        case .friendRequests, .roomInvites: "from"
        case .newMembers: "profileID"
        case .roomOwnership: nil
        }
    }

    /// 通知文字（Localizable 的鍵）和依序填進去的欄位。
    var alert: (key: String, fields: [String]) {
        switch self {
        case .friendRequests: ("@%@ added you", [SocialRecord.Push.senderHandle])
        case .roomInvites: ("@%1$@ invited you to %2$@", [SocialRecord.Push.senderHandle, SocialRecord.Push.roomName])
        case .newMembers: ("@%1$@ joined %2$@", [SocialRecord.Push.senderHandle, SocialRecord.Push.roomName])
        case .roomOwnership: ("You now own %@", ["name"])
        }
    }

    func subscription(for target: PushTarget) -> CKQuerySubscription {
        let subscription = CKQuerySubscription(
            recordType: recordKind.rawValue,
            predicate: predicate(for: target),
            subscriptionID: subscriptionID,
            options: firesOn
        )
        let info = CKSubscription.NotificationInfo()
        info.alertLocalizationKey = alert.key
        info.alertLocalizationArgs = alert.fields
        info.soundName = "default"
        subscription.notificationInfo = info
        return subscription
    }

    func predicate(for target: PushTarget) -> NSPredicate {
        let toMe = NSPredicate(format: "%K == %@", SocialRecord.Push.notifyTo, target.profileID)
        guard let senderField, !target.muted.isEmpty else { return toMe }
        // 用一串 `!=`：iCloud 的訂閱條件明確支援這種寫法，`NOT IN` 沒有保證。
        let notMuted = target.muted.sorted().map { NSPredicate(format: "%K != %@", senderField, $0) }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [toMe] + notMuted)
    }
}
