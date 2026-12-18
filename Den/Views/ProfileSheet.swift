import SwiftUI

/// 我的社交檔案：分享 ID、改 ID 和名稱、封鎖名單、刪除檔案。
struct ProfileSheet: View {
    @Environment(SocialStore.self) private var social
    @Environment(NotificationSettings.self) private var notifications
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDelete = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let me = social.me {
                    Section {
                        PersonLabel(person: me)
                    }

                    Section {
                        LabeledContent("User ID") {
                            Text(verbatim: "@\(me.handle)")
                        }
                        NavigationLink {
                            QRCodeView(me: me)
                        } label: {
                            Label("QR Code", systemImage: "qrcode")
                        }
                    }

                    Section {
                        NavigationLink("Change User ID") { EditHandleView(current: me.handle) }
                        NavigationLink("Change Display Name") { EditNameView(current: me.displayName) }
                        NavigationLink {
                            BlockedList()
                        } label: {
                            LabeledContent("Blocked") {
                                Text(verbatim: "\(social.blocked.count)")
                                    .rollingNumber(Double(social.blocked.count))
                            }
                        }
                    }

                    Section {
                        Button("Delete Profile", role: .destructive) {
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .smoothChanges(of: social.me)
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Delete Profile?", isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive) {
                    Task {
                        // 先取消通知，不然刪掉檔案後就沒人能取消了。
                        if let target = social.pushTarget, (try? await notifications.clear(target)) == nil {
                            error = .couldntSave
                            return
                        }
                        do throws(SocialStore.SaveError) {
                            try await social.deleteProfile()
                            dismiss()
                        } catch {
                            self.error = error.title
                            // 檔案還在：把剛取消的通知訂回來。
                            if let target = social.pushTarget { await notifications.sync(target) }
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .errorAlert($error)
        }
    }
}

struct EditHandleView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let current: String
    @State private var handle = ""
    @State private var availability: SocialStore.HandleAvailability?
    @State private var isSaving = false
    @State private var error: String?

    var body: some View {
        Form {
            HandleField(handle: $handle, availability: $availability)
        }
        .navigationTitle("User ID")
        .toolbar {
            Button("Save") {
                isSaving = true
                Task {
                    defer { isSaving = false }
                    do throws(SocialStore.SaveError) {
                        try await social.updateHandle(handle)
                        dismiss()
                    } catch {
                        self.error = error.title
                    }
                }
            }
            .disabled(availability != .available || HandleRules.normalize(handle) == current || isSaving)
        }
        .onAppear { handle = current }
        .errorAlert($error)
    }
}

struct EditNameView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let current: String
    @State private var name = ""
    @State private var isSaving = false
    @State private var error: String?

    var body: some View {
        Form {
            DisplayNameField(name: $name, placeholder: current)
        }
        .navigationTitle("Display Name")
        .toolbar {
            Button("Save") {
                isSaving = true
                Task {
                    defer { isSaving = false }
                    do throws(SocialStore.SaveError) {
                        try await social.updateDisplayName(name)
                        dismiss()
                    } catch {
                        self.error = error.title
                    }
                }
            }
            .disabled(HandleRules.problem(displayName: HandleRules.cleanName(name)) != nil || HandleRules.cleanName(name) == current || isSaving)
        }
        .onAppear { name = current }
        .errorAlert($error)
    }
}

/// 封鎖的人，往左滑解除。
struct BlockedList: View {
    @Environment(SocialStore.self) private var social

    var body: some View {
        List {
            if social.blocked.isEmpty {
                Text("No one blocked")
                    .foregroundStyle(.secondary)
            }
            ForEach(social.blocked) { person in
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.displayName)
                    Text(verbatim: "@\(person.handle)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button("Unblock") {
                        Task { await social.unblock(person.id) }
                    }
                    .tint(.blue)
                }
            }
        }
        .smoothChanges(of: social.blocked)
        .navigationTitle("Blocked")
    }
}
