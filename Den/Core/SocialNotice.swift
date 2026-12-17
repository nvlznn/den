/// 可以在設定裡分別關掉的社交通知。
enum SocialNotice: String, CaseIterable, Sendable {
    /// 有人送你好友邀請。
    case friendRequests
    /// 有人接受了你的好友邀請。
    case friendAccepts
    /// 有人邀你進房間。
    case roomInvites
    /// 有人加入你當房主的房間。
    case newMembers
    /// 前房主把房間轉給你。
    case roomOwnership
}
