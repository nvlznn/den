import SwiftData
import SwiftUI

/// 選擇專注標籤。點一下選取並關閉；可以新增、重新命名、刪除。
///
/// 至少要留一個標籤：只剩一個時不能刪。刪掉標籤時，它的紀錄保留原本的標籤名稱。
struct TagSheet: View {
    /// 目前選的標籤 `FocusTag.id`；空字串或找不到時，視為選第一個標籤。
    @Binding var selectedTagID: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \FocusTag.order) private var tags: [FocusTag]

    @State private var isAdding = false
    @State private var renaming: FocusTag?
    @State private var nameDraft = ""
    @State private var error: String?

    /// 實際生效的選擇。
    private var effectiveSelectedID: UUID? {
        tags.first { $0.id.uuidString == selectedTagID }?.id ?? tags.first?.id
    }

    var body: some View {
        NavigationStack {
            List {
                if !tags.isEmpty {
                    Section {
                        ForEach(tags) { tag in
                            row(for: tag)
                        }
                        .onMove(perform: move)
                    }
                }

                Section {
                    Button {
                        nameDraft = ""
                        isAdding = true
                    } label: {
                        Label("Add Tag", systemImage: "plus.circle.fill")
                    }
                }
            }
            .smoothChanges(of: tags.map(ShownTag.init))
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                }
            }
            .alert("Add Tag", isPresented: $isAdding) {
                TextField("Name", text: $nameDraft)
                Button("Cancel", role: .cancel) {}
                Button("Add", action: add)
            }
            .alert("Rename", isPresented: isRenaming, presenting: renaming) { tag in
                TextField("Name", text: $nameDraft)
                Button("Cancel", role: .cancel) {}
                Button("Save") { rename(tag) }
            }
            .onChange(of: nameDraft) { _, value in
                let capped = TagMaintenance.draft(value, renaming: renaming?.name)
                if capped != value { nameDraft = capped }
            }
            .errorAlert($error)
        }
    }

    private func row(for tag: FocusTag) -> some View {
        Button {
            selectedTagID = tag.id.uuidString
            SettingsSync.push(.selectedTagID, tag.id.uuidString)
            dismiss()
        } label: {
            HStack {
                Label {
                    // 用具體的 Color；`.primary` 在 List 的按鈕裡會被換成 tint 色。
                    Text(tag.name)
                        .foregroundStyle(Color.primary)
                } icon: {
                    Image(systemName: "tag.fill")
                        .foregroundStyle(.tint)
                }
                Spacer()
                if tag.id == effectiveSelectedID {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
            }
        }
        .accessibilityAddTraits(tag.id == effectiveSelectedID ? .isSelected : [])
        .swipeActions {
            // 至少要留一個標籤，只剩一個時不出現刪除。
            if tags.count > 1 {
                Button(role: .destructive) {
                    delete(tag)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            Button {
                nameDraft = tag.name
                renaming = tag
            } label: {
                Label("Rename", systemImage: "pencil")
            }
        }
    }

    private var isRenaming: Binding<Bool> {
        Binding {
            renaming != nil
        } set: { isPresented in
            if !isPresented { renaming = nil }
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var reordered = tags
        reordered.move(fromOffsets: source, toOffset: destination)
        saving { try TagMaintenance.reorder(reordered, context: modelContext) }
    }

    private func add() {
        saving { try TagMaintenance.add(name: nameDraft, context: modelContext) }
    }

    private func rename(_ tag: FocusTag) {
        saving { try TagMaintenance.rename(tag, to: nameDraft, context: modelContext) }
    }

    private func delete(_ tag: FocusTag) {
        let wasSelected = effectiveSelectedID == tag.id
        let tagID = tag.id.uuidString
        saving {
            guard let target = try TagMaintenance.delete(tag, context: modelContext) else { return }
            if wasSelected || selectedTagID == tagID {
                selectedTagID = target.id.uuidString
                SettingsSync.push(.selectedTagID, target.id.uuidString)
            }
        }
    }

    private func saving(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            self.error = .couldntSave
        }
    }
}
