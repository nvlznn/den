import SwiftUI

struct SettingsView: View {
    @Environment(CommunityFocusStore.self) private var community
    @Environment(EggStore.self) private var store
    @Environment(FocusController.self) private var controller
    @AppStorage(LiveActivityAppearance.key) private var appearance = LiveActivityAppearance.default
    @AppStorage(DayBoundary.key, store: DayBoundary.store) private var dayStartHour = DayBoundary.defaultHour
    @State private var displayedSeconds: Double?

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    /// 目前 app 使用的語言，用該語言自己的名字顯示（例如「繁體中文」）。
    private var languageName: String {
        let id = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: id).localizedString(forIdentifier: id)?.localizedCapitalized ?? id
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
                        // 固定清單：一天的 24 個小時。
                        ForEach(DayBoundary.hours, id: \.self) { hour in
                            Text(verbatim: "\(hour):00").tag(hour)
                        }
                    }
                    // 每個 app 的語言由系統設定管理，這裡直接帶使用者過去。
                    SystemSettingsRow(title: "Language", value: Text(languageName))
                    NavigationLink("Notifications") { NotificationsView() }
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
            .smoothChanges(of: displayedSeconds)
            .navigationTitle("Settings")
            .onAppear { displayedSeconds = community.totalSeconds }
            .onChange(of: dayStartHour) { _, hour in SettingsSync.push(.dayStartHour, hour) }
            .onChange(of: appearance) { _, _ in controller.appearanceChanged() }
            .alert("Purchases", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
                Button("OK") { store.message = nil }
            } message: { Text(store.message ?? "") }
        }
    }
}
