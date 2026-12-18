import SwiftUI

/// 設定 › Notifications：每種通知各一個開關，全部預設開著。
struct NotificationsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(NotificationSettings.self) private var notifications
    @Environment(\.openURL) private var openURL
    @AppStorage(CountdownNotifier.ignoreFocusKey) private var ignoreFocus = false
    @AppStorage(DenAlarm.modeKey) private var alarmMode = false
    @AppStorage(NotificationSettings.timerEndsKey) private var timerEnds = true
    @AppStorage(NotificationSettings.key(.friendRequests)) private var friendRequests = true
    @AppStorage(NotificationSettings.key(.friendAccepts)) private var friendAccepts = true
    @AppStorage(NotificationSettings.key(.roomInvites)) private var roomInvites = true
    @AppStorage(NotificationSettings.key(.newMembers)) private var newMembers = true
    @AppStorage(NotificationSettings.key(.roomOwnership)) private var roomOwnership = true
    @State private var showsAlarmDenied = false

    /// 打開時才問權限；沒拿到就維持關閉。
    private var alarmModeBinding: Binding<Bool> {
        Binding(get: { alarmMode }, set: { isOn in
            guard isOn else { alarmMode = false; return }
            Task {
                if await DenAlarm.requestAuthorization() {
                    alarmMode = true
                } else {
                    showsAlarmDenied = true
                }
            }
        })
    }

    /// 開關改了：存起來、同步到其他裝置。社交通知再讓 iCloud 的訂閱跟上；倒數的提醒由 `RootView` 重排。
    private func notificationToggle(_ title: LocalizedStringKey, _ value: Binding<Bool>, syncing key: SettingsSync.Key) -> some View {
        Toggle(title, isOn: Binding(get: { value.wrappedValue }, set: { isOn in
            value.wrappedValue = isOn
            SettingsSync.push(key, isOn)
            if key != .timerEnds, let target = social.pushTarget {
                Task { await notifications.sync(target) }
            }
        }))
    }

    var body: some View {
        Form {
            if notifications.isDenied {
                Section {
                    SystemSettingsRow(title: "Notifications Are Off")
                }
            }
            Section {
                notificationToggle("Timer Ends", $timerEnds, syncing: .timerEnds)
                if timerEnds {
                    if DenAlarm.isSupported {
                        Toggle("Alarm Mode", isOn: alarmModeBinding)
                    }
                    // 鬧鐘本來就會穿透勿擾，開著鬧鐘模式時這個沒有作用。
                    Toggle("Ignore Do Not Disturb", isOn: $ignoreFocus)
                        .disabled(alarmMode && DenAlarm.isSupported)
                }
            }
            // 社交通知要有社交檔案才收得到。
            if social.hasProfileFlag {
                Section {
                    notificationToggle("Friend Requests", $friendRequests, syncing: .friendRequests)
                    notificationToggle("Accepted Requests", $friendAccepts, syncing: .friendAccepts)
                    notificationToggle("Room Invites", $roomInvites, syncing: .roomInvites)
                    notificationToggle("New Members", $newMembers, syncing: .newMembers)
                    notificationToggle("Room Ownership", $roomOwnership, syncing: .roomOwnership)
                }
            }
        }
        .smoothChanges(of: [notifications.isDenied, timerEnds, alarmMode, social.hasProfileFlag])
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { await notifications.refresh() }
        // 去系統設定打開通知再回來：那一列要馬上消失，不用重開這頁。
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await notifications.refresh() }
        }
        .alert("Alarms Are Off", isPresented: $showsAlarmDenied) {
            Button("Settings") { openURL.appSettings() }
            Button("Cancel", role: .cancel) {}
        }
    }
}
