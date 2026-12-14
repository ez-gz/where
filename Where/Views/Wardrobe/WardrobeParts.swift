import SwiftUI
import SwiftData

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
            if !shown.isEmpty {
                Section {
                    ForEach(shown) { item in
                        Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }
                            .tint(Color.primary)
                            .swipeActions(edge: .trailing) {
                                if kind == .missing {
                                    Button("Found") { item.markFound(); try? context.save() }.tint(.green)
                                    if item.isBundle {
                                        Button("Write off", role: .destructive) {
                                            if item.removeMissing() { context.delete(item) }
                                            try? context.save()
                                        }
                                    }
                                }
                            }
                    }
                } footer: {
                    Text(kind == .missing
                         ? "Swipe left to mark something found. For a bundle, Write off drops the missing pieces from the count for good."
                         : "These have no place, usually because their place was deleted. Tap one to give it a place.")
                }
            }
        }
        .overlay {
            if shown.isEmpty {
                ContentUnavailableView(kind == .missing ? "Nothing missing" : "Everything has a place",
                                       systemImage: kind == .missing ? "checkmark.circle" : "tray")
            }
        }
        .paperBackground()
        .navigationTitle(kind == .missing ? "Missing" : "Unplaced")
        .sheet(item: $editor) { ItemEditorSheet(mode: $0.mode) }
    }
}
