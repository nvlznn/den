/// 可以在設定裡分別關掉的社交通知。
enum SocialNotice: String, CaseIterable, Sendable {
    /// 有人加你好友，或接受了你的邀請。
    case friendRequests
    /// 有人邀你進房間。
    case roomInvites
    /// 有人加入你當房主的房間。
    case newMembers
    /// 前房主把房間轉給你。
    case roomOwnership
}
