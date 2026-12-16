import SwiftData
import SwiftUI

/// 「Friends」分頁。第一次打開才建立社交檔案；之後是邀請和朋友列表。
struct FriendsView: View {
    @Environment(SocialStore.self) private var social
    @State private var isAdding = false
    @State private var isShowingProfile = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Friends")
                .toolbar {
                    OfflineToolbarItem()
                    if social.phase == .ready {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                isShowingProfile = true
                            } label: {
                                Image(systemName: "person.crop.circle")
                            }
                            .accessibilityLabel("Profile")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                isAdding = true
                            } label: {
                                Image(systemName: "plus")
                            }
                            .accessibilityLabel("Add Friend")
                        }
                    }
                }
                .navigationDestination(for: FriendProfile.self) { FriendDetailView(profile: $0) }
                .appSheet(isPresented: $isAdding) { AddFriendSheet() }
                .appSheet(isPresented: $isShowingProfile) { ProfileSheet() }
                .appSheet(item: linkedID) { item in
                    LinkedPersonSheet(profileID: item.id)
                }
        }
        .task { await social.load() }
    }

    /// 有檔案之後才顯示連結帶進來的人；還沒建立的話，建好再跳。
    private var linkedID: Binding<LinkedID?> {
        Binding {
            guard social.phase == .ready, !isShowingProfile, let id = social.linkedProfileID else { return nil }
            return LinkedID(id: id)
        } set: {
            if $0 == nil { social.linkedProfileID = nil }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch social.phase {
        case .unknown, .loading:
            ProgressView()
        case .noAccount:
            ContentUnavailableView("Sign In to iCloud", systemImage: "icloud.slash")
        case .failed:
            ContentUnavailableView {
                Label("Unable to Load", systemImage: "wifi.exclamationmark")
            } actions: {
                Button("Try Again") { Task { await social.load() } }
            }
        case .needsProfile:
            ProfileSetupView()
        case .ready:
            friendList
        }
    }

    private var friendList: some View {
        List {
            if !social.requests.isEmpty {
                Section("Requests") {
                    ForEach(social.requests) { person in
                        RequestRow(person: person)
                    }
                }
            }
            Section("Friends") {
                if social.friends.isEmpty {
                    Text("No friends yet")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(social.friends) { person in
                        NavigationLink(value: person) {
                            FriendRow(person: person)
                        }
                    }
                }
            }
        }
        .refreshable { await social.refresh() }
    }
}

// MARK: - Rows

/// 角色、名稱、@ID。
struct PersonLabel: View {
    let person: FriendProfile

    var body: some View {
        HStack(spacing: 12) {
            CharacterThumbnail(character: PetSprites.character(id: person.characterID))
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.displayName)
                    .lineLimit(1)
                Text(verbatim: "@\(person.handle)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct FriendRow: View {
    let person: FriendProfile

    var body: some View {
        HStack {
            PersonLabel(person: person)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(DurationText.hoursAndMinutes(person.stats.today(at: .now)))
                    .monospacedDigit()
                Text(verbatim: "Lv \(person.stats.level)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RequestRow: View {
    @Environment(SocialStore.self) private var social
    let person: FriendProfile
    @State private var isWorking = false

    var body: some View {
        HStack {
            PersonLabel(person: person)
            Spacer()
            Button {
                social.decline(person.id)
            } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("Decline")
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)

            Button {
                isWorking = true
                Task {
                    _ = await social.sendRequest(to: person.id)
                    isWorking = false
                }
            } label: {
                Image(systemName: "checkmark")
            }
            .accessibilityLabel("Accept")
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .disabled(isWorking)
        }
    }
}

// MARK: - 建立檔案

/// 第一次打開 Friends 分頁：取 ID 和顯示名稱。
struct ProfileSetupView: View {
    @Environment(SocialStore.self) private var social
    @Query private var sessions: [FocusSession]
    @Query(sort: [SortDescriptor(\CharacterLibrary.createdAt), SortDescriptor(\CharacterLibrary.id)]) private var libraries: [CharacterLibrary]
    @AppStorage("characterID") private var characterID = PetSprites.defaultCharacterID
    @AppStorage(DayBoundary.key, store: DayBoundary.store) private var dayStartHour = DayBoundary.defaultHour

    @State private var handle = ""
    @State private var name = ""
    @State private var availability: SocialStore.HandleAvailability?
    @State private var isSaving = false
    @State private var error: String?

    private var nameToSave: String {
        let cleaned = HandleRules.cleanName(name)
        return cleaned.isEmpty ? HandleRules.normalize(handle) : cleaned
    }

    private var canCreate: Bool {
        availability == .available && HandleRules.problem(displayName: nameToSave) == nil && !isSaving
    }

    var body: some View {
        Form {
            HandleField(handle: $handle, availability: $availability)
            DisplayNameField(name: $name, placeholder: HandleRules.normalize(handle))
            Section {
                Button {
                    create()
                } label: {
                    Text("Create")
                        .frame(maxWidth: .infinity)
                }
                .disabled(!canCreate)
            }
        }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        }
    }

    private func create() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do throws(SocialStore.SaveError) {
                try await social.createProfile(
                    handle: handle,
                    displayName: nameToSave,
                    stats: SocialSnapshot.stats(sessions: sessions, boundary: DayBoundary(hour: dayStartHour)),
                    characterID: SocialSnapshot.characterID(libraries: libraries, selected: characterID)
                )
            } catch {
                self.error = error.title
                if error == .taken { availability = .taken }
            }
        }
    }
}

// MARK: - 共用欄位

/// 輸入 ID，打字停 0.5 秒後查一次能不能用。
struct HandleField: View {
    @Environment(SocialStore.self) private var social
    @Binding var handle: String
    @Binding var availability: SocialStore.HandleAvailability?

    var body: some View {
        Section {
            HStack(spacing: 2) {
                Text(verbatim: "@")
                    .foregroundStyle(.secondary)
                TextField("User ID", text: $handle)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
            }
        } footer: {
            if let availability {
                Text(availability.message)
                    .foregroundStyle(availability == .available ? Color.green : Color.red)
            }
        }
        .task(id: HandleRules.normalize(handle)) {
            availability = nil
            let value = HandleRules.normalize(handle)
            guard !value.isEmpty else { return }
            if let problem = HandleRules.problem(handle: value) {
                availability = .invalid(problem)
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            let result = await social.availability(of: value)
            guard !Task.isCancelled else { return }
            availability = result
        }
    }
}

struct DisplayNameField: View {
    @Binding var name: String
    var placeholder: String

    var body: some View {
        Section {
            TextField(placeholder.isEmpty ? String(localized: "Display Name") : placeholder, text: $name)
        } header: {
            Text("Display Name")
        } footer: {
            if let problem = HandleRules.problem(displayName: HandleRules.cleanName(name)), !name.isEmpty {
                Text(problem.nameMessage)
                    .foregroundStyle(Color.red)
            }
        }
    }
}

extension SocialStore.HandleAvailability {
    var message: String {
        switch self {
        case .available: String(localized: "Available")
        case .taken: String(localized: "Already taken")
        case .invalid(let problem): problem.handleMessage
        }
    }
}

extension HandleRules.Problem {
    var handleMessage: String {
        switch self {
        case .length: String(localized: "3–20 characters")
        case .characters: String(localized: "Use a–z, 0–9 and _")
        case .inappropriate: String(localized: "Not allowed")
        }
    }

    var nameMessage: String {
        switch self {
        case .length: String(localized: "1–20 characters")
        case .characters, .inappropriate: String(localized: "Not allowed")
        }
    }
}

extension SocialStore.SaveError {
    var title: String {
        switch self {
        case .taken: String(localized: "Already taken")
        case .invalid: String(localized: "Not allowed")
        case .failed: String(localized: "Couldn’t Save")
        }
    }
}
