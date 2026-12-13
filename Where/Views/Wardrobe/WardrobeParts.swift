import SwiftUI
import SwiftData

struct CategoryTile: View {
    let category: ItemCategory
    let count: Int
    let missing: Int
    let dimmed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(category.emoji)
                    .font(.system(size: 30))
                    .frame(width: 50, height: 50)
                    .background(category.tint.opacity(dimmed ? 0.07 : 0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Spacer()
                if dimmed {
                    Image(systemName: "plus").font(.headline).foregroundStyle(.tertiary)
                } else {
                    Text("\(count)")
                        .font(.system(.title2, design: .rounded).weight(.heavy))
                        .monospacedDigit()
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if missing > 0 {
                    Text("\(missing) missing").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                } else {
                    Text(" ").font(.caption)
                }
            }
        }
        .padding(14)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .opacity(dimmed ? 0.6 : 1)
    }
}

/// Missing and unplaced lists.
enum ItemListKind: String, Hashable {
    case missing, unplaced
}

struct ItemListView: View {
    let kind: ItemListKind
    @Query(sort: \Item.name) private var items: [Item]
    @Environment(\.modelContext) private var context
    @State private var editor: EditorRoute?

    private var shown: [Item] {
        switch kind {
        case .missing: items.filter(\.isMissing)
        case .unplaced: items.filter { !$0.hasLocation }
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(shown) { item in
                    Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            if kind == .missing {
                                Button("Found") { item.markFound(); try? context.save() }.tint(.green)
                                if item.isBundle {
                                    Button("Write off") {
                                        if item.removeMissing() { context.delete(item) }
                                        try? context.save()
                                    }
                                    .tint(.red)
                                }
                            }
                        }
                }
            } footer: {
                Text(kind == .missing
                     ? "Swipe to mark something found. For a bundle, Write off drops the missing ones from the count for good."
                     : "These have no place, usually because their place was deleted. Tap one to give it a place.")
            }
        }
        .overlay {
            if shown.isEmpty {
                EmptyHint(emoji: kind == .missing ? "🎉" : "✅",
                          title: kind == .missing ? "Nothing's missing" : "Everything has a place", message: "")
            }
        }
        .navigationTitle(kind == .missing ? "Missing" : "Unplaced")
        .sheet(item: $editor) { ItemEditorSheet(mode: $0.mode) }
    }
}
