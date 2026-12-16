import SwiftUI

/// 房間資訊：簡介、QR code、成員。房主還能邀請、踢人、編輯、重設 QR code、刪除或轉讓。
struct RoomInfoSheet: View {
    @Environment(SocialStore.self) private var social
    @Environment(RoomStore.self) private var roomStore
    @Environment(\.dismiss) private var dismiss
    let roomID: String

    @State private var isConfirmingLeave = false
    @State private var isChoosingOwnerAction = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingReset = false
    @State private var isTransferring = false
    @State private var error: String?

    private var room: RoomStore.Room? { roomStore.rooms.first { $0.id == roomID } }
    private var isOwner: Bool { room?.isOwner(social.me?.id) ?? false }

    var body: some View {
        NavigationStack {
            Form {
                if let room {
                    if !room.config.description.isEmpty {
                        Section {
                            Text(room.config.description)
                        }
                    }

                    Section {
                        NavigationLink {
                            RoomQRView(room: room)
                        } label: {
                            Label("QR Code", systemImage: "qrcode")
                        }
                        if isOwner {
                            NavigationLink {
                                InviteFriendsView(room: room)
                            } label: {
                                Label("Invite Friends", systemImage: "person.badge.plus")
                            }
                        }
                    }

                    Section("Members") {
                        ForEach(room.members) { person in
                            HStack {
                                PersonLabel(person: person)
                                Spacer()
                                if room.isOwner(person.id) {
                                    Text("Owner")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions {
                                if isOwner, person.id != social.me?.id {
                                    Button("Remove", role: .destructive) {
                                        Task { if !(await roomStore.kick(person.id, from: room)) { error = String(localized: "Couldn’t Save") } }
                                    }
                                }
                            }
                        }
                    }

                    if isOwner {
                        Section {
                            NavigationLink("Edit Room") { EditRoomView(room: room) }
                            Button("Reset QR Code") { isConfirmingReset = true }
                        }
                    }

                    Section {
                        Button("Leave Room", role: .destructive) {
                            if isOwner {
                                isChoosingOwnerAction = true
                            } else {
                                isConfirmingLeave = true
                            }
                        }
                    }
                }
            }
            .navigationTitle(room?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: room == nil) { _, isGone in
                if isGone { dismiss() }
            }
            .alert("Leave Room?", isPresented: $isConfirmingLeave) {
                Button("Leave", role: .destructive) {
                    guard let room else { return }
                    Task { await roomStore.leave(room) }
                }
                Button("Cancel", role: .cancel) {}
            }
            // 房主離開：刪掉房間，或交給一個成員。
            .confirmationDialog("Leave Room?", isPresented: $isChoosingOwnerAction, titleVisibility: .visible) {
                Button("Delete Room", role: .destructive) { isConfirmingDelete = true }
                if (room?.members.count ?? 0) > 1 {
                    Button("Choose New Owner") { isTransferring = true }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete Room?", isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive) {
                    guard let room else { return }
                    Task { if !(await roomStore.deleteRoom(room)) { error = String(localized: "Couldn’t Save") } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Reset QR Code?", isPresented: $isConfirmingReset) {
                Button("Reset", role: .destructive) {
                    guard let room else { return }
                    Task { if !(await roomStore.resetQRCode(room)) { error = String(localized: "Couldn’t Save") } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .appSheet(isPresented: $isTransferring) {
                if let room { NewOwnerSheet(room: room) }
            }
            .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            }
        }
    }
}

private struct RoomQRView: View {
    let room: RoomStore.Room

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            if let image = QRCodeView.image(for: room.link.url) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 240)
                    .padding(20)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityLabel("QR Code")
            }
            Text(room.name)
                .font(.headline)
            Spacer()
        }
        .padding()
        .navigationTitle("QR Code")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 從朋友裡挑人邀請（還沒在房間裡的），人數不能超過上限。
private struct InviteFriendsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(RoomStore.self) private var roomStore
    @Environment(\.dismiss) private var dismiss
    let room: RoomStore.Room
    @State private var selected: Set<String> = []
    @State private var isSending = false
    @State private var error: String?

    private var candidates: [FriendProfile] {
        let inRoom = Set(room.members.map(\.id))
        return social.friends.filter { !inRoom.contains($0.id) }
    }

    private var seatsLeft: Int { RoomRules.maxMembers - room.members.count }

    var body: some View {
        List {
            if candidates.isEmpty {
                Text("No friends to invite")
                    .foregroundStyle(.secondary)
            }
            ForEach(candidates) { person in
                Button {
                    if selected.contains(person.id) {
                        selected.remove(person.id)
                    } else if selected.count < seatsLeft {
                        selected.insert(person.id)
                    }
                } label: {
                    HStack {
                        PersonLabel(person: person)
                        Spacer()
                        Image(systemName: selected.contains(person.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected.contains(person.id) ? Color.accentColor : Color(.tertiaryLabel))
                    }
                }
                .foregroundStyle(Color.primary)
            }
        }
        .navigationTitle("Invite Friends")
        .toolbar {
            Button("Send") {
                isSending = true
                Task {
                    defer { isSending = false }
                    if await roomStore.invite(Array(selected), to: room) {
                        dismiss()
                    } else {
                        error = String(localized: "Couldn’t Save")
                    }
                }
            }
            .disabled(selected.isEmpty || isSending)
        }
        .task { await social.refresh() }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        }
    }
}

private struct EditRoomView: View {
    @Environment(RoomStore.self) private var roomStore
    @Environment(\.dismiss) private var dismiss
    let room: RoomStore.Room
    @State private var name = ""
    @State private var description = ""
    @State private var isSaving = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Room Name", text: $name)
            }
            Section {
                TextField("Description", text: $description, axis: .vertical)
                    .lineLimit(2...4)
            } footer: {
                Text(verbatim: "\(description.trimmingCharacters(in: .whitespacesAndNewlines).count)/\(RoomRules.descriptionLength.upperBound)")
                    .monospacedDigit()
            }
        }
        .navigationTitle("Edit Room")
        .toolbar {
            Button("Save") {
                isSaving = true
                Task {
                    defer { isSaving = false }
                    if await roomStore.updateInfo(room, name: name, description: description) {
                        dismiss()
                    } else {
                        error = String(localized: "Not allowed")
                    }
                }
            }
            .disabled(isSaving || RoomRules.problem(name: HandleRules.cleanName(name)) != nil)
        }
        .onAppear {
            name = room.name
            description = room.config.description
        }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        }
    }
}

/// 房主離開前選新房主。
private struct NewOwnerSheet: View {
    @Environment(SocialStore.self) private var social
    @Environment(RoomStore.self) private var roomStore
    @Environment(\.dismiss) private var dismiss
    let room: RoomStore.Room
    @State private var chosen: FriendProfile?

    var body: some View {
        NavigationStack {
            List(room.members.filter { $0.id != social.me?.id }) { person in
                Button {
                    chosen = person
                } label: {
                    PersonLabel(person: person)
                }
                .foregroundStyle(Color.primary)
            }
            .navigationTitle("Choose New Owner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("Make @\(chosen?.handle ?? "") the Owner?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } })) {
                Button("Leave", role: .destructive) {
                    guard let chosen else { return }
                    Task {
                        if await roomStore.transfer(room, to: chosen.id) { dismiss() }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
