/// 社交通知由 iCloud 在別人寫入資料時直接推播；app 只要訂閱自己要的那幾種。
@MainActor
protocol PushSubscriptions {
    /// 讓雲端的訂閱剛好是 `notices`：沒有的建、多的刪（空的就是全部取消）。連不上就丟錯。
    func replace(with notices: Set<SocialNotice>, for target: PushTarget) async throws
}

/// 通知要送給誰，以及不收誰的（被我封鎖的人）。
struct PushTarget: Hashable, Sendable {
    let profileID: String
    let muted: Set<String>
}

enum NotificationStatus: Sendable {
    case notAsked, allowed, denied
}

@MainActor
protocol NotificationPermission {
    /// 不詢問，只看目前的狀態。
    func status() async -> NotificationStatus
    /// 還沒問過就跳出系統詢問；回傳現在能不能顯示通知。
    func request() async -> Bool
}

/// 加好友時給對方的推播：是新的邀請，還是接受了對方的邀請。
struct FriendNotice: Equatable, Sendable {
    let senderHandle: String
    let accepts: Bool
}

/// 推播只能顯示紀錄裡現成的欄位，所以加入房間時順便寫上這些。
struct RoomNotice: Equatable, Sendable {
    let senderHandle: String
    let roomName: String
    /// 要通知誰；`nil` 是不通知任何人（例如房主自己開房間）。
    let notifyTo: String?
}
