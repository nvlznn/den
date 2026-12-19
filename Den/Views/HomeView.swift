import SwiftData
import SwiftUI

/// 「專注」分頁：上面是 LCD，下面是今天的累積與專注設定。
struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(FocusController.self) private var controller
    @Environment(RoomStore.self) private var roomStore
    @Query(sort: [SortDescriptor(\CharacterLibrary.createdAt), SortDescriptor(\CharacterLibrary.id)]) private var libraries: [CharacterLibrary]
    @Query private var sessions: [FocusSession]
    @Query(sort: \FocusTag.order) private var tags: [FocusTag]
    @AppStorage(DayBoundary.key, store: DayBoundary.store) private var dayStartHour = DayBoundary.defaultHour

    @AppStorage("focusMinutes") private var focusMinutes = 25
    @AppStorage("selectedTagID") private var selectedTagID = ""
    @AppStorage("characterID") private var characterID = PetSprites.defaultCharacterID

    @State private var isChoosingCharacter = false
    private let freeEggs = FreeEggBadge()
    @State private var isChoosingTag = false
    @State private var isConfirmingAbort = false
    @State private var error: String?
    @State private var isChoosingDuration = false

    private var timer: FocusTimer { controller.timer }

    /// 計時中顯示開始時的那隻；平常顯示目前選的那隻。
    private var character: PetCharacter {
        PetSprites.character(id: timer.active?.characterID ?? characterID)
    }

    private var displayedCharacter: PetCharacter {
        let id = libraries.first?.collection.displayID(for: character.id) ?? "egg"
        return PetSprites.character(id: id)
    }

    /// 玩家等級，所有角色共用。這是已經存下來的部分，LCD 上的 Lv 看這個：專注中不會升級，按 End 才升。
    /// 選的是蛋時，下一次升級就是孵化。
    private var savedLevel: Level {
        Level(sessions: sessions)
    }

    /// 專注中也把正在進行的這一段算進去，進度條才會每秒跟著變。
    private func level(at date: Date) -> Level {
        Level(totalSeconds: savedLevel.totalSeconds + (timer.active?.elapsed(at: date) ?? 0))
    }

    /// 一定有一個標籤：沒選或選的已經被刪掉時，用第一個。
    private var selectedTag: FocusTag? {
        tags.first { $0.id.uuidString == selectedTagID } ?? tags.first
    }

    private var today: (count: Int, duration: TimeInterval) {
        let boundary = DayBoundary(hour: dayStartHour)
        let todays = sessions.filter { boundary.isSameDay($0.startedAt, .now) }
        return (todays.count, todays.reduce(0) { $0 + $1.duration })
    }

    var body: some View {
        Group {
            // 專注中有房間的話可以往左滑，看每個房間的 LCD。
            if let active = timer.active, !roomStore.rooms.isEmpty {
                TabView {
                    personalPage
                    ForEach(roomStore.rooms) { room in
                        RoomFocusPage(room: room, session: active)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))
            } else {
                personalPage
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let notice = controller.otherDevices.notice(at: .now) {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                primaryButton
            }
            .padding(.bottom, 8)
        }
        .smoothChanges(of: timer.isRunning)
        .smoothChanges(of: timer.active?.isPaused)
        .smoothChanges(of: controller.otherDevices.notice(at: .now))
        .smoothChanges(of: roomStore.rooms.map(\.id))
        .alert("Abort Session?", isPresented: $isConfirmingAbort) {
            Button("Abort", role: .destructive) { controller.abort() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The time so far won’t be saved as a record.")
        }
        .errorAlert($error)
        .appSheet(isPresented: $isChoosingCharacter) {
            CharacterSheet(characterID: $characterID)
        }
        .appSheet(isPresented: $isChoosingTag) {
            TagSheet(selectedTagID: $selectedTagID)
        }
        .appSheet(isPresented: $isChoosingDuration) {
            DurationSheet(minutes: $focusMinutes)
        }
    }

    private var personalPage: some View {
        List {
            Section {
                LCDScreenView(
                    character: displayedCharacter,
                    level: savedLevel.number,
                    pet: PetState(isTiming: timer.isRunning, happySince: controller.happySince),
                    levelUpSince: nil,
                    onPetTap: controller.petTapped
                )
                .aspectRatio(1, contentMode: .fit)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                // 進度條和剩餘時間每秒更新。TimelineView 放在內容裡，
                // 不要包住整個 Section，不然 List 會把進度條和文字整個框進灰色的卡片。
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let level = level(at: context.date)
                    LevelProgressView(level: level, isEgg: displayedCharacter.isEgg, isLevelUpPending: level.number > savedLevel.number)
                        .padding(.top, 12)
                }
            }

            if let active = timer.active {
                Section {
                    RunningTime(session: active, tags: tags) { tag in
                        // 同時記成下次的預設。
                        selectedTagID = tag.id.uuidString
                        SettingsSync.push(.selectedTagID, tag.id.uuidString)
                        controller.changeTag(to: tag)
                    }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section("Today") {
                    LabeledContent("Sessions") {
                        Text(verbatim: "\(today.count)")
                            .rollingNumber(Double(today.count))
                    }
                    LabeledContent("Time") {
                        Text(DurationText.hoursAndMinutes(today.duration))
                            .rollingNumber(today.duration)
                    }
                }

                Section("Focus") {
                    SettingRow(title: "Character", value: libraries.first?.collection.name(for: character.id) ?? displayedCharacter.name,
                               hasDot: libraries.first.map { freeEggs.isShowing(for: $0.collection) } ?? false) {
                        isChoosingCharacter = true
                    }
                    SettingRow(title: "Tag", value: selectedTag?.name ?? "–") {
                        isChoosingTag = true
                    }
                    SettingRow(title: "Duration", value: DurationSheet.rowLabel(focusMinutes)) {
                        isChoosingDuration = true
                    }
                }
            }
        }
        // 專注中沒有卡片，整個畫面用跟上下兩條一樣的底色，不會中間一段灰。
        .scrollContentBackground(timer.isRunning ? .hidden : .automatic)
        .background(Color(.systemBackground))
    }

    @ViewBuilder
    private var primaryButton: some View {
        if timer.isRunning {
            let isPaused = timer.active?.isPaused ?? false
            HStack(spacing: 12) {
                // 暫停 ⏸ / 繼續 ▶。暫停時大數字變灰。
                Button {
                    controller.togglePause()
                } label: {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.title3.weight(.semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
                .background(Color(.systemBackground), in: Circle())
                .accessibilityLabel(isPaused ? String(localized: "Resume") : String(localized: "Pause"))

                // 結束不是破壞性操作，用次要樣式，不用紅色。
                Button {
                    do {
                        try controller.endTapped(context: modelContext)
                    } catch {
                        self.error = .couldntSave
                    }
                } label: {
                    Text("End")
                        .fontWeight(.bold)
                        .padding(.horizontal, 48)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
                .background(Color(.systemBackground), in: Capsule())

                // 放棄這次專注（不留紀錄），按下去先跳出確認。
                Button {
                    isConfirmingAbort = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.title3.weight(.semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
                .background(Color(.systemBackground), in: Circle())
                .accessibilityLabel("Abort")
            }
        } else {
            Button {
                controller.start(focusMinutes: focusMinutes, tag: selectedTag, character: character, displayCharacterID: displayedCharacter.id)
            } label: {
                Text("Start")
                    .fontWeight(.bold)
                    .padding(.horizontal, 48)
            }
            .disabled(libraries.first == nil || libraries.first?.collection.needsFirstEgg == true)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
        }
    }
}

/// LCD 下面的進度條和還要多久升級。
/// 專注中跨過一級時不會馬上升級：進度條停在全滿，提醒按 End 才升。
struct LevelProgressView: View {
    let level: Level
    let isEgg: Bool
    let isLevelUpPending: Bool

    var body: some View {
        // 剩下的時間無條件進位到分鐘，避免最後一分鐘顯示「0 min」。
        let minutesLeft = (level.secondsToNext / 60).rounded(.up) * 60
        let timeLeft = DurationText.hoursAndMinutes(minutesLeft)
        let text = if isLevelUpPending {
            isEgg ? String(localized: "End the session to hatch!") : String(localized: "End the session to level up!")
        } else {
            isEgg ? String(localized: "\(timeLeft) to hatch") : String(localized: "\(timeLeft) to Lv \(level.number + 1)")
        }

        // 進度每秒都在變，不做動畫；只有「可以升級了」切換時才平順地過去：跳到全滿，升級或放棄後退回實際的進度。
        VStack(alignment: .leading, spacing: 8) {
            SegmentedProgressBar(progress: isLevelUpPending ? 1 : level.progressToNext)
                .frame(height: 18)
            Text(text)
        }
        .smoothChanges(of: isLevelUpPending)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isLevelUpPending ? Text(text) : Text("Progress to Lv \(level.number + 1)"))
        .accessibilityValue(isLevelUpPending ? Text(verbatim: "") : Text("Focus \(timeLeft) more to evolve"))
    }
}

/// 外框裡一格一格填滿的進度條，像老式的 loading bar。
private struct SegmentedProgressBar: View {
    static let segments = 20

    let progress: Double

    var body: some View {
        // 每一格代表 10 / 20 小時；進行中的那一格依比例部分填滿，所以每分鐘都看得到變化。
        let position = min(max(progress, 0), 1) * Double(Self.segments)
        HStack(spacing: 2) {
            ForEach(0..<Self.segments, id: \.self) { index in
                let fill = min(max(position - Double(index), 0), 1)
                Rectangle()
                    .fill(Color.clear)
                    .overlay(alignment: .leading) {
                        GeometryReader { geometry in
                            Rectangle()
                                .fill(Color.secondary)
                                .frame(width: geometry.size.width * fill)
                        }
                    }
            }
        }
        .padding(4)
        .overlay {
            Rectangle()
                .strokeBorder(Color.secondary, lineWidth: 2)
        }
    }
}

/// 「名稱　值 ›」的設定列，點了開 sheet。
private struct SettingRow: View {
    let title: LocalizedStringKey
    let value: String
    var hasDot = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                // 用具體的 Color；`.primary` 這類樣式在 List 的按鈕裡會被換成 tint 色。
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer()
                if hasDot { FreeEggDot() }
                Text(value)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
        }
        .smoothChanges(of: value)
        .smoothChanges(of: hasDot)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(hasDot ? "\(value), \(FreeEggDot.accessibilityValue)" : value)
        .accessibilityAddTraits(.isButton)
    }
}

/// 專注中的大數字。正計時顯示經過時間，倒數顯示剩餘時間。
private struct RunningTime: View {
    let session: ActiveSession
    let tags: [FocusTag]
    /// 專注中換標籤，紀錄歸在結束時的標籤。
    let onSelectTag: (FocusTag) -> Void

    private var currentTagID: UUID? { session.tagID }
    private var tagName: String? { tags.first { $0.id == currentTagID }?.name }

    @State private var isPickingTag = false

    @ScaledMetric(relativeTo: .largeTitle) private var fontSize: CGFloat = 76

    var body: some View {
        VStack(spacing: 4) {
            TimelineView(.periodic(from: session.startedAt, by: 1)) { context in
                let seconds = session.displayedSeconds(at: context.date)
                let overtime = session.overtimeSeconds(at: context.date)
                // 倒數到了之後只剩一個大數字：從 +0:00 開始往上數超時的部分。
                // 暫停時數字變灰，讓人知道計時停著。
                Text(overtime > 0 ? "+\(DurationText.clock(overtime))" : DurationText.clock(seconds))
                    .font(.system(size: fontSize, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .foregroundStyle(session.isPaused ? Color.secondary : Color.primary)
                    .accessibilityLabel(accessibilityText(seconds, overtime: overtime))
            }
            // 就地展開的標籤選單，只能選現有的標籤，不能新增。
            // 系統的 Menu 放在會捲動的列表裡，捲動時標籤會慢半拍、甚至消失。
            // 所以標籤用一般的 SwiftUI 文字（和大數字一起捲動），選單用 popover 就地展開。
            Button {
                isPickingTag = true
            } label: {
                Text(tagName ?? "–")
                    .font(.subheadline)
                    // 具體的顏色；`.secondary` 在按鈕裡會被換成 tint 色。
                    .foregroundStyle(Color(.secondaryLabel))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(tags.isEmpty)
            .appPopover(isPresented: $isPickingTag) {
                TagPopoverList(tags: tags, selectedID: currentTagID) { tag in
                    isPickingTag = false
                    onSelectTag(tag)
                }
            }
            .accessibilityLabel(String(localized: "Tag, \(tagName ?? String(localized: "none"))"))
            .accessibilityHint("Change tag")
        }
        .padding(.top, 32)
        .smoothChanges(of: tagName)
        .smoothChanges(of: session.isPaused)
    }

    private func accessibilityText(_ seconds: Int, overtime: Int) -> String {
        if session.isPaused { return String(localized: "Paused, \(DurationText.hoursAndMinutes(TimeInterval(session.plannedEnd == nil ? seconds : max(seconds, overtime))))") }
        let text = DurationText.hoursAndMinutes(TimeInterval(seconds))
        if session.plannedEnd == nil { return String(localized: "Focused for \(text)") }
        if overtime > 0 { return String(localized: "Time is up, \(DurationText.hoursAndMinutes(TimeInterval(overtime))) over") }
        return String(localized: "\(text) left")
    }
}

/// 專注中換標籤的選單內容：只能選現有的標籤，不能新增。
private struct TagPopoverList: View {
    static let rowHeight: CGFloat = 50
    static let verticalInset: CGFloat = 8
    static let width: CGFloat = 260

    let tags: [FocusTag]
    let selectedID: UUID?
    let onSelect: (FocusTag) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(tags) { tag in
                    Button {
                        onSelect(tag)
                    } label: {
                        HStack {
                            Text(tag.name)
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Spacer(minLength: 12)
                            if tag.id == selectedID {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 20)
                        .frame(height: Self.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tag.id == selectedID ? .isSelected : [])

                    if tag.id != tags.last?.id {
                        Divider().padding(.horizontal, 20)
                    }
                }
            }
            .padding(.vertical, Self.verticalInset)
        }
        .frame(
            width: Self.width,
            height: min(CGFloat(tags.count), 6.5) * Self.rowHeight + Self.verticalInset * 2
        )
        .smoothChanges(of: selectedID)
        .smoothChanges(of: tags.map(ShownTag.init))
    }
}

#Preview {
    let database = CloudKitSocialDatabase(containerID: "", secret: NameSecret(containerID: ""))
    let memory = CloudSocialMemory()
    let social = SocialStore(database: database, memory: memory)
    HomeView()
        .environment(FocusController(timer: FocusTimer(), presence: SystemTimerPresence(), otherDevices: OtherDeviceTimers()))
        .environment(social)
        .environment(RoomStore(social: social, database: database, memory: memory))
        .environment(NetworkMonitor())
        .modelContainer(for: [FocusSession.self, FocusTag.self], inMemory: true)
}
