#if DEBUG
import Foundation

/// 開發用的 8 人假房間。每一步有兩個人換狀態（走進或走出讀書區）。
extension RoomStore.Room {
    static func preview(step: Int) -> RoomStore.Room {
        let people: [(String, String, String, TimeInterval)] = [
            ("ino", "Ino", "raymii", 5.2), ("amy_lin", "Amy", "pingu", 3.8), ("kevin", "Kevin", "chikko", 2.5),
            ("study_bot", "Study Bot", "poopy", 6.1), ("mei", "小美", "fluff", 1.2), ("jason_wu", "Jason", "nova", 4.4),
            ("yuki", "Yuki", "mushii", 0.7), ("longname_reader", "Reader", "egg.black", 2.9),
        ]
        var poses: [FocusStatus.Pose] = [.studying, .studying, .paused, .away, .studying, .away, .studying, .away]
        for t in 0..<step {
            for i in [t % 8, (t + 3) % 8] {
                poses[i] = poses[i] == .away ? .studying : (poses[i] == .studying ? .paused : .away)
            }
        }
        let start = Date.now.addingTimeInterval(-1800)
        let members = people.enumerated().map { index, person in
            let hours = person.3
            let status: FocusStatus = switch poses[index] {
            case .studying: FocusStatus(focusStart: start)
            case .paused: FocusStatus(focusStart: start, pausedAt: .now)
            case .away: FocusStatus()
            }
            return FriendProfile(
                id: "preview\(index)", handle: person.0, displayName: person.1, characterID: person.2,
                stats: PublicStats(todaySeconds: hours * 3600, todayEnds: .distantFuture, weekSeconds: hours * 5 * 3600,
                                   weekEnds: .distantFuture, level: Int(hours * 3), monthSeconds: hours * 18 * 3600, monthEnds: .distantFuture),
                status: status
            )
        }
        let config = RoomConfig(roomID: "PREVIEW", version: 1, creatorID: "preview0", ownerID: "preview0", name: "Finals Week",
                                description: "Library crew 📚", joinCode: "preview1", members: members.map(\.id), banned: [], deleted: false,
                                createdAt: .now, updatedAt: .now)
        return RoomStore.Room(config: config, members: members)
    }
}
#endif
