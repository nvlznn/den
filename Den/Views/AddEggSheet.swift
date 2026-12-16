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
    @State private var color: EggColor = .white
    @State private var saveError = false

    private var collection: CharacterCollection { library.collection }
    private var reservedIDs: Set<String> { EggPurchase.reservedIDs(in: purchases, at: .now) }
    private func hasRoom(for color: EggColor) -> Bool {
        collection.order.contains { color.characterIDs.contains($0) && !collection.ownedIDs.contains($0) && !reservedIDs.contains($0) }
    }
    /// 沒建社交檔案就是 0 個朋友。
    private var friendCount: Int { social.friends.count }
    private var friendEggs: Int { collection.friendEggsAvailable(friendCount: friendCount) }
    private var isFree: Bool { collection.canClaimFreeEgg || friendEggs > 0 }
    /// 離下一顆免費蛋還差幾個朋友：扣掉已經換過的，最多 5。
    private var friendProgress: Int {
        let per = CharacterCollection.friendsPerEgg
        return min(per, max(0, friendCount - collection.friendEggIDs.count * per))
    }
    private var canClaimFree: Bool { !store.isBusy && hasRoom(for: color) && isFree }
    /// 第一顆免費蛋還沒領時不能買（EggStore 也會擋）。
    private var canBuy: Bool {
        !store.isBusy && hasRoom(for: color) && store.product != nil && !collection.canClaimFreeEgg
    }
    private var freeTitle: String {
        if collection.canClaimFreeEgg { return String(localized: "Add · Free") }
        return String(localized: "Free · \(friendProgress)/\(CharacterCollection.friendsPerEgg) friends")
    }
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
                    VStack(spacing: 12) {
                        // 免費：每 5 個朋友一顆，按鈕上顯示進度；集滿才能按。
                        Button { Task { await claimFree() } } label: {
                            Text(freeTitle)
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!canClaimFree)

                        Button { Task { await buy() } } label: {
                            HStack {
                                if store.isBusy { ProgressView() }
                                Text(buyTitle).fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canBuy)
                    }
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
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
            .alert("Couldn’t Save", isPresented: $saveError) {
                Button("OK", role: .cancel) {}
            } message: { Text("Please try again.") }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(store.isBusy)
    }

    private func claimFree() async {
        if isFree {
            let previous = collection
            var updated = previous
            let claimed = collection.canClaimFreeEgg
                ? updated.claimFreeEgg(color: color)
                : updated.claimFriendEgg(color: color, friendCount: friendCount)
            guard let id = claimed else { return }
            library.collection = updated
            do {
                try modelContext.save()
                selectedCharacterID = id
                SettingsSync.push(.characterID, id)
                dismiss()
            } catch {
                library.collection = previous
                saveError = true
            }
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
