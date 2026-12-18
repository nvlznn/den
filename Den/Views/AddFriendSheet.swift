import SwiftUI

/// 輸入 ID 找人，送出邀請。
struct AddFriendSheet: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var result: FriendProfile?
    @State private var problem: LocalizedStringKey?
    @State private var isSearching = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 2) {
                        Text(verbatim: "@")
                            .foregroundStyle(.secondary)
                        TextField("User ID", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .submitLabel(.search)
                            .onSubmit(search)
                        if isSearching { ProgressView() }
                    }
                }

                if let result {
                    Section {
                        HStack {
                            PersonLabel(person: result)
                            Spacer()
                            FriendActionButton(person: result)
                        }
                    }
                } else if let problem {
                    Section {
                        Text(problem)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .smoothChanges(of: result)
            .smoothChanges(of: problem == nil)
            .smoothChanges(of: isSearching)
            .navigationTitle("Add Friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                OfflineToolbarItem()
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: query) { _, _ in
                result = nil
                problem = nil
                isSearching = false
            }
        }
    }

    private func search() {
        let handle = query
        guard !HandleRules.normalize(handle).isEmpty else { return }
        isSearching = true
        Task {
            // 等待的時候又改了字，這個結果就不是現在要找的。
            defer { if query == handle { isSearching = false } }
            do {
                let found = try await social.search(handle: handle)
                guard query == handle else { return }
                result = found
                if found == nil { problem = "No user found" }
            } catch {
                if query == handle { problem = "Unable to Load" }
            }
        }
    }
}

/// 搜尋或掃描到的人旁邊的按鈕：已是朋友、已送出、接受、或加好友。
struct FriendActionButton: View {
    @Environment(SocialStore.self) private var social
    let person: FriendProfile
    @State private var isSending = false
    @State private var error: String?

    private var isFriend: Bool { social.friends.contains { $0.id == person.id } }
    private var isRequested: Bool { social.outgoing.contains(person.id) }

    var body: some View {
        Group {
            if isFriend {
                Text("Friends")
                    .foregroundStyle(.secondary)
            } else if isRequested {
                Text("Requested")
                    .foregroundStyle(.secondary)
            } else {
                let isRequest = social.requests.contains { $0.id == person.id }
                Button(isRequest ? "Accept" : "Add") {
                    isSending = true
                    Task {
                        if await !social.sendRequest(to: person.id) { error = .couldntSave }
                        isSending = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSending)
                .errorAlert($error)
            }
        }
        .smoothChanges(of: [isFriend, isRequested])
    }
}
