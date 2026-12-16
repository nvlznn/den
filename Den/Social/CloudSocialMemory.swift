import Foundation

/// 放在 iCloud key-value，同一個帳號的裝置之間同步。
@MainActor
final class CloudSocialMemory: SocialMemory {
    private enum Key {
        static let hasProfile = "social.hasProfile"
        static let known = "social.known"
        static let dismissed = "social.dismissed"
        static let blocked = "social.blocked"
        static let joinedRooms = "rooms.mine"
        static let dismissedInvites = "rooms.dismissedInvites"
    }

    private let cloud = NSUbiquitousKeyValueStore.default

    var hasProfile: Bool {
        get { cloud.bool(forKey: Key.hasProfile) }
        set {
            guard newValue != hasProfile else { return }
            save(newValue, Key.hasProfile)
        }
    }

    var knownPeople: Set<String> {
        get { ids(Key.known) }
        set { save(newValue, Key.known) }
    }

    var dismissedPeople: Set<String> {
        get { ids(Key.dismissed) }
        set { save(newValue, Key.dismissed) }
    }

    var blockedPeople: [BlockedPerson] {
        get {
            guard let data = cloud.data(forKey: Key.blocked) else { return [] }
            return (try? JSONDecoder().decode([BlockedPerson].self, from: data)) ?? []
        }
        set {
            guard newValue != blockedPeople, let data = try? JSONEncoder().encode(newValue) else { return }
            save(data, Key.blocked)
        }
    }

    var joinedRooms: [String: String] {
        get { cloud.dictionary(forKey: Key.joinedRooms) as? [String: String] ?? [:] }
        set {
            guard newValue != joinedRooms else { return }
            save(newValue, Key.joinedRooms)
        }
    }

    var dismissedInvites: Set<String> {
        get { ids(Key.dismissedInvites) }
        set { save(newValue, Key.dismissedInvites) }
    }

    private func ids(_ key: String) -> Set<String> {
        Set(cloud.array(forKey: key) as? [String] ?? [])
    }

    private func save(_ ids: Set<String>, _ key: String) {
        guard ids != self.ids(key) else { return }
        save(ids.sorted() as Any, key)
    }

    private func save(_ value: Any, _ key: String) {
        cloud.set(value, forKey: key)
        cloud.synchronize()
    }
}
