import SwiftData
import SwiftUI

struct CharacterSheet: View {
    @Binding var characterID: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var sessions: [FocusSession]
    @Query(sort: [SortDescriptor(\CharacterLibrary.createdAt), SortDescriptor(\CharacterLibrary.id)]) private var libraries: [CharacterLibrary]
    @State private var isAddingEgg = false
    @State private var renamingID: String?
    @State private var newName = ""
    @State private var error: String?
    private let badge = FreeEggBadge()

    private var library: CharacterLibrary? { libraries.first }

    private var totals: [String: TimeInterval] {
        CharacterRanking.totals(in: sessions, characterOf: \.characterID,
                                isManual: \.isManual, duration: \.duration)
    }

    var body: some View {
        NavigationStack {
            List {
                if let library {
                    let collection = library.collection
                    let totals = totals
                    Section {
                        ForEach(collection.rankedIDs(totals: totals), id: \.self) { id in
                            row(id: id, collection: collection, seconds: totals[id, default: 0])
                        }
                    }
                    if !collection.isFull {
                        Section {
                            let hasNewEggs = badge.isShowing(for: collection)
                            Button { isAddingEgg = true } label: {
                                HStack {
                                    Label("Add New Egg", systemImage: "plus.circle.fill")
                                    Spacer()
                                    if hasNewEggs { FreeEggDot() }
                                }
                            }
                            .accessibilityValue(hasNewEggs ? FreeEggDot.accessibilityValue : "")
                        }
                    }
                    // 和 Statistics 一樣包含手動補的紀錄，所以會比上面每隻加起來多。
                    Section {
                        let total = sessions.reduce(0) { $0 + max(0, $1.duration) }
                        LabeledContent("Total Focus Time") {
                            Text(DurationText.hoursAndMinutes(total))
                                .rollingNumber(total)
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .smoothChanges(of: library?.collection)
            .smoothChanges(of: totals)
            .navigationTitle("Characters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton { dismiss() } }
            }
            .alert("Rename", isPresented: Binding(get: { renamingID != nil }, set: { if !$0 { renamingID = nil } })) {
                TextField(PetSprites.character(id: renamingID).name, text: $newName)
                    .onChange(of: newName) { _, value in
                        if value.count > CharacterCollection.maxNameLength {
                            newName = String(value.prefix(CharacterCollection.maxNameLength))
                        }
                    }
                Button("Cancel", role: .cancel) {}
                Button("Save") { saveName() }
            }
            .errorAlert($error)
            .appSheet(isPresented: $isAddingEgg) {
                if let library {
                    AddEggSheet(library: library, selectedCharacterID: $characterID)
                }
            }
        }
    }

    private func row(id: String, collection: CharacterCollection, seconds: TimeInterval) -> some View {
        let character = PetSprites.character(id: collection.displayID(for: id))
        let isSelected = id == characterID
        return Button {
            characterID = id
            SettingsSync.push(.characterID, id)
            dismiss()
        } label: {
            HStack(spacing: 14) {
                PetBadge(pixels: character.idle).frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(collection.name(for: id)).foregroundStyle(Color.primary)
                    // 等級是玩家共用的，這裡只顯示這隻陪了多久。
                    Text(DurationText.hoursAndMinutes(seconds))
                        .font(.subheadline).foregroundStyle(Color.secondary)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        // 還是蛋的時候不能取名字，孵化後才知道是誰。
        .swipeActions(edge: .trailing) {
            if collection.revealed.contains(id) {
                Button {
                    newName = collection.name(for: id)
                    renamingID = id
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                .tint(.orange)
            }
        }
    }

    private func saveName() {
        guard let renamingID, let library else { return }
        do {
            try library.rename(renamingID, to: newName, context: modelContext)
        } catch {
            self.error = .couldntSave
        }
    }
}
