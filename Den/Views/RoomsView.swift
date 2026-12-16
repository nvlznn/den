import SwiftData
import SwiftUI

/// 「Rooms」分頁：房間邀請、我的房間。右上角開房或掃房間的 QR code。
struct RoomsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(RoomStore.self) private var roomStore
    @State private var path: [String] = []
    @State private var isCreating = false
    @State private var isScanning = false
    @State private var scanned: RoomLink?

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Rooms")
                .toolbar {
                    OfflineToolbarItem()
                    if social.phase == .ready {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Button("Create Room", systemImage: "plus") { isCreating = true }
                                Button("Scan QR Code", systemImage: "qrcode.viewfinder") { isScanning = true }
                            } label: {
                                Image(systemName: "plus")
                            }
                            .accessibilityLabel("Add Room")
                        }
                    }
                }
                .navigationDestination(for: String.self) { RoomView(roomID: $0) }
                .appSheet(isPresented: $isCreating) {
                    CreateRoomSheet { roomID in path.append(roomID) }
                }
                .appFullScreenCover(isPresented: $isScanning) {
                    QRScannerSheet { text in
                        guard let link = RoomLink(link: text) else { return false }
                        isScanning = false
                        scanned = link
                        return true
                    }
                }
                .appSheet(item: joinLink) { link in
                    JoinRoomSheet(link: link) { roomID in path.append(roomID) }
                }
        }
        .task {
            await social.load()
            await roomStore.load()
        }
    }

    /// 掃到的，或從連結打開的房間。要有社交檔案才顯示。
    private var joinLink: Binding<RoomLink?> {
        Binding {
            guard social.phase == .ready else { return nil }
            return scanned ?? roomStore.linkedRoom
        } set: {
            if $0 == nil {
                scanned = nil
                roomStore.linkedRoom = nil
            }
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
            roomList
        }
    }

    private var roomList: some View {
        List {
            if !roomStore.invites.isEmpty {
                Section("Invites") {
                    ForEach(roomStore.invites) { invite in
                        InviteRow(invite: invite) { roomID in path.append(roomID) }
                    }
                }
            }
            Section {
                if roomStore.rooms.isEmpty {
                    if roomStore.isLoaded {
                        Text("No rooms yet")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(roomStore.rooms) { room in
                        NavigationLink(value: room.id) {
                            RoomRow(room: room)
                        }
                    }
                }
            }
        }
        .refreshable { await roomStore.load() }
    }
}

private struct RoomRow: View {
    let room: RoomStore.Room

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(room.name)
            HStack(spacing: 12) {
                Label {
                    Text(verbatim: "\(room.members.count)/\(RoomRules.maxMembers)")
                } icon: {
                    Image(systemName: "person.2")
                }
                if room.studyingCount > 0 {
                    Label {
                        Text(verbatim: "\(room.studyingCount)")
                    } icon: {
                        Image(systemName: "book")
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct InviteRow: View {
    @Environment(RoomStore.self) private var roomStore
    let invite: RoomStore.Invite
    let onJoined: (String) -> Void
    @State private var isWorking = false
    @State private var error: String?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(invite.roomName)
                if let from = invite.from {
                    Text(verbatim: "@\(from.handle)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                roomStore.decline(invite)
            } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("Decline")
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)

            Button {
                isWorking = true
                Task {
                    defer { isWorking = false }
                    do throws(RoomStore.JoinError) {
                        try await roomStore.accept(invite)
                        onJoined(invite.roomID)
                    } catch {
                        self.error = error.title
                    }
                }
            } label: {
                Image(systemName: "checkmark")
            }
            .accessibilityLabel("Accept")
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .disabled(isWorking)
        }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        }
    }
}

// MARK: - 開房、加入

private struct RoomFields: View {
    @Binding var name: String
    @Binding var description: String

    var body: some View {
        Section {
            TextField("Room Name", text: $name)
        } footer: {
            if !name.isEmpty, let problem = RoomRules.problem(name: HandleRules.cleanName(name)) {
                Text(problem.nameMessage).foregroundStyle(Color.red)
            }
        }
        Section {
            TextField("Description", text: $description, axis: .vertical)
                .lineLimit(2...4)
        } footer: {
            let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
            if let problem = RoomRules.problem(description: trimmed) {
                Text(problem == .length ? String(localized: "Up to 80 characters") : problem.nameMessage)
                    .foregroundStyle(Color.red)
            } else {
                Text(verbatim: "\(trimmed.count)/\(RoomRules.descriptionLength.upperBound)")
                    .monospacedDigit()
            }
        }
    }

    static func isValid(name: String, description: String) -> Bool {
        RoomRules.problem(name: HandleRules.cleanName(name)) == nil
            && RoomRules.problem(description: description.trimmingCharacters(in: .whitespacesAndNewlines)) == nil
    }
}

private struct CreateRoomSheet: View {
    @Environment(RoomStore.self) private var roomStore
    @Environment(\.dismiss) private var dismiss
    let onCreated: (String) -> Void
    @State private var name = ""
    @State private var description = ""
    @State private var isSaving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                RoomFields(name: $name, description: $description)
            }
            .navigationTitle("Create Room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        isSaving = true
                        Task {
                            defer { isSaving = false }
                            do throws(RoomStore.JoinError) {
                                let room = try await roomStore.createRoom(name: name, description: description)
                                dismiss()
                                onCreated(room.id)
                            } catch {
                                self.error = error.title
                            }
                        }
                    }
                    .disabled(!RoomFields.isValid(name: name, description: description) || isSaving)
                }
            }
            .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            }
        }
    }
}

/// 掃到 QR code 或點連結：顯示房名和人數，按 Join 加入。
private struct JoinRoomSheet: View {
    @Environment(RoomStore.self) private var roomStore
    @Environment(\.dismiss) private var dismiss
    let link: RoomLink
    let onJoined: (String) -> Void
    @State private var summary: (name: String, memberCount: Int)?
    @State private var isLoaded = false
    @State private var isJoining = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let summary {
                    Section {
                        LabeledContent(summary.name) {
                            Text(verbatim: "\(summary.memberCount)/\(RoomRules.maxMembers)")
                                .monospacedDigit()
                        }
                    }
                    Section {
                        Button {
                            join()
                        } label: {
                            Text("Join")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(isJoining)
                    }
                } else if isLoaded {
                    Text("Room Not Found")
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Join Room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                summary = await roomStore.preview(link)
                isLoaded = true
            }
            .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            }
        }
        .presentationDetents([.medium])
    }

    private func join() {
        isJoining = true
        Task {
            defer { isJoining = false }
            do throws(RoomStore.JoinError) {
                try await roomStore.join(link)
                dismiss()
                onJoined(link.roomID)
            } catch {
                self.error = error.title
            }
        }
    }
}

// MARK: - 房間頁

extension RoomStore.Room {
    /// 成員；自己的狀態直接用這台的計時，不用等上傳再抓回來。
    func liveMembers(myID: String?, local: ActiveSession?) -> [FriendProfile] {
        members.map { person in
            guard person.id == myID else { return person }
            var me = person
            me.status = FocusStatus(focusStart: local?.effectiveStart, pausedAt: local?.pausedAt)
            return me
        }
    }

    /// LCD 上的人。
    func screenMembers(myID: String?, local: ActiveSession?) -> [RoomScreenMember] {
        liveMembers(myID: myID, local: local).map {
            RoomScreenMember(id: $0.id, handle: $0.handle, characterID: $0.characterID, pose: $0.status.pose)
        }
    }
}

/// 大 LCD 和排行榜。在畫面上時每 10 秒更新一次。
struct RoomView: View {
    @Environment(SocialStore.self) private var social
    @Environment(RoomStore.self) private var roomStore
    @Environment(FocusController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    let roomID: String
    @State private var period = RoomPeriod.today
    @State private var isShowingInfo = false

    private var room: RoomStore.Room? { roomStore.rooms.first { $0.id == roomID } }

    var body: some View {
        Group {
            if let room {
                List {
                    Section {
                        RoomScreenView(members: room.screenMembers(myID: social.me?.id, local: controller.timer.active))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    Section {
                        Picker("Period", selection: $period) {
                            ForEach(RoomPeriod.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())

                        let people = room.liveMembers(myID: social.me?.id, local: controller.timer.active)
                        ForEach(Array(RoomRanking.ranked(people, period: period, at: .now).enumerated()), id: \.element.id) { rank, person in
                            RankRow(rank: rank + 1, person: person, period: period)
                        }
                    }
                }
                .navigationTitle(room.name)
                .toolbar {
                    OfflineToolbarItem()
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isShowingInfo = true
                        } label: {
                            Image(systemName: "info.circle")
                        }
                        .accessibilityLabel("Room Info")
                    }
                }
                .appSheet(isPresented: $isShowingInfo) {
                    RoomInfoSheet(roomID: roomID)
                }
            } else {
                ContentUnavailableView("Room Not Found", systemImage: "door.left.hand.closed")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await roomStore.reload(roomID) }
        .task {
            while !Task.isCancelled {
                await roomStore.reload(roomID)
                try? await Task.sleep(for: .seconds(10))
            }
        }
        // 離開或房間被刪掉時回到列表。
        .onChange(of: room == nil) { _, isGone in
            if isGone { dismiss() }
        }
    }
}

private struct RankRow: View {
    let rank: Int
    let person: FriendProfile
    let period: RoomPeriod

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(rank)")
                .font(.headline)
                .monospacedDigit()
                .frame(width: 24)
            PersonLabel(person: person)
            Spacer()
            switch person.status.pose {
            case .studying:
                Image(systemName: "book.fill").foregroundStyle(.tint).accessibilityLabel("Studying")
            case .paused:
                Image(systemName: "pause.fill").foregroundStyle(.secondary).accessibilityLabel("Paused")
            case .away:
                EmptyView()
            }
            // 正在讀的人時間會一直往上加。
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(DurationText.hoursAndMinutes(RoomRanking.liveSeconds(of: person, period: period, at: context.date)))
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 專注中首頁往左滑看到的房間：上面房名，中間整塊房間 LCD，下面計時和標籤並排。
struct RoomFocusPage: View {
    @Environment(SocialStore.self) private var social
    @Environment(RoomStore.self) private var roomStore
    @Query(sort: \FocusTag.order) private var tags: [FocusTag]
    let room: RoomStore.Room
    let session: ActiveSession

    private var tagName: String? { tags.first { $0.id == session.tagID }?.name }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Text(room.name)
                    .font(.headline)
                    .lineLimit(1)
                OfflineIcon()
            }
            RoomScreenView(members: room.screenMembers(myID: social.me?.id, local: session))
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let overtime = session.overtimeSeconds(at: context.date)
                    Text(verbatim: overtime > 0 ? "+\(DurationText.clock(overtime))" : DurationText.clock(session.displayedSeconds(at: context.date)))
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                }
                if let tagName {
                    Text(tagName)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .task {
            while !Task.isCancelled {
                await roomStore.reload(room.id)
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}
