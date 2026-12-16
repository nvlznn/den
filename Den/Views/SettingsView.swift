import SwiftUI

struct SettingsView: View {
    @Environment(CommunityFocusStore.self) private var community
    @Environment(EggStore.self) private var store
    @Environment(FocusController.self) private var controller
    @AppStorage(LiveActivityAppearance.key) private var appearance = LiveActivityAppearance.default
    @AppStorage(DayBoundary.key, store: DayBoundary.store) private var dayStartHour = DayBoundary.defaultHour
    @AppStorage(CountdownNotifier.ignoreFocusKey) private var ignoreFocus = false
    @AppStorage(DenAlarm.modeKey) private var alarmMode = false
    @State private var showsAlarmDenied = false
    @Environment(\.openURL) private var openURL
    @State private var displayedSeconds: Double?

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    /// 目前 app 使用的語言，用該語言自己的名字顯示（例如「繁體中文」）。
    private var languageName: String {
        let id = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: id).localizedString(forIdentifier: id)?.localizedCapitalized ?? id
    }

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

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    /// 標題靠左、值靠右、最右邊一個 ›。用具體的顏色：`.secondary` 這類樣式在 Form 的按鈕裡會被換成 tint 色（藍色）。
    private func row(_ title: LocalizedStringKey, value: Text) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Color.primary)
            Spacer()
            value
                .foregroundStyle(Color(.secondaryLabel))
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.tertiaryLabel))
        }
        .contentShape(Rectangle())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Live Activity", selection: $appearance) {
                        Text("Classic").tag(LiveActivityAppearance.classic)
                        Text("Liquid Glass").tag(LiveActivityAppearance.glass)
                    }
                    Picker("Day Ends", selection: $dayStartHour) {
                        ForEach(DayBoundary.hours, id: \.self) { hour in
                            Text(verbatim: "\(hour):00").tag(hour)
                        }
                    }
                    // 每個 app 的語言由系統設定管理，這裡直接帶使用者過去。
                    Button {
                        openSystemSettings()
                    } label: {
                        row("Language", value: Text(languageName))
                    }
                    if DenAlarm.isSupported {
                        Toggle("Alarm Mode", isOn: alarmModeBinding)
                    }
                    // 鬧鐘本來就會穿透勿擾，開著鬧鐘模式時這個沒有作用。
                    Toggle("Ignore Do Not Disturb", isOn: $ignoreFocus)
                        .disabled(alarmMode && DenAlarm.isSupported)
                }
                Section {
                    LabeledContent("All Users’ Focus Time") {
                        if let seconds = displayedSeconds {
                            Text("\(Int(seconds / 3600).formatted()) hr")
                                .monospacedDigit()
                        } else {
                            Text("—")
                        }
                    }
                    LabeledContent("Version", value: appVersion)
                }
                #if DEBUG
                Section {
                    NavigationLink { PreviewMenu() } label: { Text(verbatim: "Preview") }
                }
                #endif
            }
            .navigationTitle("Settings")
            .onAppear { displayedSeconds = community.totalSeconds }
            .onChange(of: dayStartHour) { _, hour in SettingsSync.push(.dayStartHour, hour) }
            .onChange(of: appearance) { _, _ in
                if let session = controller.timer.active { LiveActivityController.update(for: session) }
            }
            .alert("Alarms Are Off", isPresented: $showsAlarmDenied) {
                Button("Settings") { openSystemSettings() }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Purchases", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
                Button("OK") { store.message = nil }
            } message: { Text(store.message ?? "") }
        }
    }
}
