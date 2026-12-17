import UserNotifications

@MainActor
struct SystemNotificationPermission: NotificationPermission {
    func request() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await status() {
        case .notAsked: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .allowed: return true
        case .denied: return false
        }
    }

    func status() async -> NotificationStatus {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .authorized, .provisional, .ephemeral: .allowed
        case .denied: .denied
        @unknown default: .denied
        }
    }
}
