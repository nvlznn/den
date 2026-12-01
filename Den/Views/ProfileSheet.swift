import SwiftUI
import UIKit

/// 我的社交檔案：分享 ID、改 ID 和名稱、封鎖名單、刪除檔案。
struct ProfileSheet: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDelete = false
    @State private var copies = 0
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let me = social.me {
                    Section {
                        PersonLabel(person: me)
                    }

                    Section {
                        Button {
                            UIPasteboard.general.string = "@\(me.handle)"
                            copies += 1
                        } label: {
                            LabeledContent("User ID") {
                                Text(verbatim: "@\(me.handle)")
                                Image(systemName: "doc.on.doc")
                            }
                            .foregroundStyle(Color.primary)
                        }
                        ShareLink(item: String(localized: "Add me on Den: @\(me.handle)")) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }

                    Section {
                        NavigationLink("Change User ID") { EditHandleView(current: me.handle) }
                        NavigationLink("Change Display Name") { EditNameView(current: me.displayName) }
                        NavigationLink {
                            BlockedList()
                        } label: {
                            LabeledContent("Blocked", value: "\(social.blocked.count)")
                        }
                    }

                    Section {
                        Button("Delete Profile", role: .destructive) {
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sensoryFeedback(.success, trigger: copies)
            .alert("Delete Profile?", isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive) {
                    Task {
                        do throws(SocialStore.SaveError) {
                            try await social.deleteProfile()
                            dismiss()
                        } catch {
                            self.error = error.title
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            }
        }
    }
}

private struct EditHandleView: View {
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
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        }
    }
}

private struct EditNameView: View {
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
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        }
    }
}

/// 封鎖的人，往左滑解除。
private struct BlockedList: View {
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
        .navigationTitle("Blocked")
    }
}
