import SwiftData
import SwiftUI

struct AddEggSheet: View {
    let library: CharacterLibrary
    @Binding var selectedCharacterID: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(EggStore.self) private var store
    @Environment(SocialStore.self) private var social
    @Query private var purchases: [EggPurchase]
    @Query private var sessions: [FocusSession]
    @State private var color: EggColor = .white
    @State private var error: String?

    private var collection: CharacterCollection { library.collection }
    private var reservedIDs: Set<String> { EggPurchase.reservedIDs(in: purchases, at: .now) }
    private func hasRoom(for color: EggColor) -> Bool {
        collection.order.contains { color.characterIDs.contains($0) && !collection.ownedIDs.contains($0) && !reservedIDs.contains($0) }
    }
    /// 沒建社交檔案就是 0 個朋友。
    private var friendCount: Int { social.friends.count }
    private func value(for milestone: EggMilestone) -> Int {
        switch milestone {
        case .friends: friendCount
        case .level: Level(sessions: sessions).number
        }
    }
    private func hasReached(_ milestone: EggMilestone) -> Bool {
        collection.eggsAvailable(milestone, at: value(for: milestone)) > 0
    }
    /// 新手的第一顆蛋還沒領時，上面的按鈕是免費領，不能買（EggStore 也會擋）。
    private var canBuy: Bool { !store.isBusy && hasRoom(for: color) && store.product != nil }
    private var buyTitle: String {
        if let product = store.product { return String(localized: "Buy · \(product.displayPrice)") }
        return store.isLoading ? String(localized: "Loading…") : String(localized: "Unavailable")
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    EggColorPicker(collection: collection, selection: $color, reservedIDs: reservedIDs)
                        .disabled(store.isBusy)
                    Text("Hatch a new friend!")
                        .font(.footnote).foregroundStyle(.secondary)
                    Group {
                        if collection.canClaimFreeEgg {
                            Button { claim(nil) } label: {
                                Text("Add · Free").fontWeight(.semibold).frame(maxWidth: .infinity)
                            }
                            .disabled(store.isBusy || !hasRoom(for: color))
                        } else {
                            Button { Task { await buy() } } label: {
                                HStack {
                                    if store.isBusy { ProgressView() }
                                    Text(buyTitle).fontWeight(.semibold)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .disabled(!canBuy)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)

                    freeEggs
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 24)
            }

            .navigationTitle("New Egg")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton { dismiss() }.disabled(store.isBusy) }
            }
            .task { await store.load(context: modelContext) }
            .task {
                // 用過社交功能的人才去抓朋友數。
                if social.hasProfileFlag { await social.load() }
            }
            .onChange(of: collection.ownedIDs + reservedIDs.sorted(), initial: true) { _, _ in
                if collection.isFull { dismiss() }
                if !hasRoom(for: color) {
                    color = EggColor.allCases.first { hasRoom(for: $0) } ?? color
                }
            }
            .alert("Store", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
                Button("OK") { store.message = nil }
            } message: { Text(store.message ?? "") }
            .errorAlert($error)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(store.isBusy)
    }

    /// 朋友和等級各一列：還沒到就顯示進度，到了才出現 Claim。
    private var freeEggs: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Free Eggs")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.leading, 16)
            VStack(spacing: 0) {
                milestoneRow(.friends, title: "Friends", icon: "person.2.fill")
                Divider().padding(.leading, 52)
                milestoneRow(.level, title: "Level", icon: "star.fill")
            }
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func milestoneRow(_ milestone: EggMilestone, title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .frame(width: 24)
            Text(title)
            Spacer()
            if hasReached(milestone) {
                // 新手那顆還沒領時先領上面那顆，這裡暫時不能按。
                Button("Claim") { claim(milestone) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(store.isBusy || !hasRoom(for: color) || collection.canClaimFreeEgg)
            } else {
                Text(verbatim: "\(value(for: milestone)) / \(collection.nextGoal(milestone))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    /// `nil` 是新手的第一顆蛋。
    private func claim(_ milestone: EggMilestone?) {
        do {
            let claimed = if let milestone {
                try library.claimEgg(milestone, at: value(for: milestone), color: color, context: modelContext)
            } else {
                try library.claimFirstEgg(color: color, context: modelContext)
            }
            guard let claimed else { return }
            selectedCharacterID = claimed
            SettingsSync.push(.characterID, claimed)
            dismiss()
        } catch {
            self.error = .couldntSave
        }
    }

    private func buy() async {
        if let id = await store.purchase(color: color, library: library, context: modelContext) {
            selectedCharacterID = id
            SettingsSync.push(.characterID, id)
            dismiss()
        }
    }
}
