import SwiftUI

/// 朋友頁：角色、Lv、今天、本週。選單裡移除、封鎖、檢舉。
struct FriendDetailView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let profile: FriendProfile

    @State private var isConfirmingRemove = false
    @State private var isConfirmingBlock = false
    @State private var notice: String?

    /// 列表更新後用最新的資料。
    private var person: FriendProfile {
        social.friends.first { $0.id == profile.id } ?? profile
    }

    var body: some View {
        let person = person

        List {
            Section {
                VStack(spacing: 12) {
                    CharacterThumbnail(character: PetSprites.character(id: person.characterID))
                        .frame(width: 120, height: 120)
                    VStack(spacing: 2) {
                        Text(person.displayName)
                            .font(.title2.weight(.semibold))
                        Text(verbatim: "@\(person.handle)")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)

            Section {
                LabeledContent("Level") { Text(verbatim: "Lv \(person.stats.level)") }
                LabeledContent("Today", value: DurationText.hoursAndMinutes(person.stats.today(at: .now)))
                LabeledContent("This Week", value: DurationText.hoursAndMinutes(person.stats.week(at: .now)))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await social.refresh() }
        .toolbar {
            Menu {
                Button("Remove Friend", systemImage: "person.badge.minus", role: .destructive) {
                    isConfirmingRemove = true
                }
                Button("Block", systemImage: "hand.raised", role: .destructive) {
                    isConfirmingBlock = true
                }
                Menu("Report", systemImage: "exclamationmark.bubble") {
                    ForEach(ReportReason.allCases) { reason in
                        Button(reason.title) { report(reason) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
        }
        .alert("Remove Friend?", isPresented: $isConfirmingRemove) {
            Button("Remove", role: .destructive) {
                Task { if await social.remove(person.id) { dismiss() } else { notice = String(localized: "Couldn’t Save") } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Block @\(person.handle)?", isPresented: $isConfirmingBlock) {
            Button("Block", role: .destructive) {
                Task { if await social.block(person) { dismiss() } else { notice = String(localized: "Couldn’t Save") } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        }
    }

    private func report(_ reason: ReportReason) {
        Task {
            notice = await social.report(profile.id, reason: reason)
                ? String(localized: "Reported")
                : String(localized: "Couldn’t Save")
        }
    }
}
