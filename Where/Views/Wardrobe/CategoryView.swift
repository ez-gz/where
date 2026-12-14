import SwiftUI
import SwiftData

/// One category: a list, or flip through photos one at a time.
struct CategoryView: View {
    let category: ItemCategory
    @Query(sort: \Item.name) private var allItems: [Item]
    @Environment(\.modelContext) private var context
    @State private var editor: EditorRoute?
    @State private var flipThrough = false
    @State private var page = 0

    private var items: [Item] { allItems.filter { $0.category == category } }
    private var total: Int { items.reduce(0) { $0 + $1.presentCount } }

    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("No \(category.title.lowercased()) yet", systemImage: "tray")
                } actions: {
                    Button("Add one") { addItem() }
                }
            } else if flipThrough {
                flipper
            } else {
                list
            }
        }
        .navigationTitle(category.title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !items.isEmpty {
                    Button { withAnimation(.snappy) { flipThrough.toggle() } } label: {
                        Image(systemName: flipThrough ? "list.bullet" : "rectangle.stack")
                    }
                    .accessibilityLabel(flipThrough ? "Show as list" : "Flip through")
                }
                Button(action: addItem) { Image(systemName: "plus") }
                    .accessibilityLabel("Add item")
            }
        }
        .sheet(item: $editor) { ItemEditorSheet(mode: $0.mode) }
    }

    private func addItem() {
        var draft = ItemDraft()
        draft.category = category
        editor = EditorRoute(mode: .create(draft))
    }

    private var list: some View {
        List {
            Section {
                ForEach(items) { item in
                    Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }
                        .tint(Color.primary)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) { context.delete(item); try? context.save() }
                            if item.isMissing {
                                Button("Found") { item.markFound(); try? context.save() }.tint(Color.accentColor)
                            } else {
                                Button("Missing") { item.markMissing(item.isBundle ? 1 : nil); try? context.save() }.tint(Theme.missing)
                            }
                        }
                        .contextMenu {
                            Button { item.markMissing(item.isBundle ? 1 : nil); try? context.save() } label: {
                                Label(item.isBundle ? "One missing" : "Mark missing", systemImage: "questionmark.circle")
                            }
                            if item.isMissing {
                                Button { item.markFound(); try? context.save() } label: { Label("Found", systemImage: "checkmark.circle") }
                            }
                            if item.isBundle {
                                Button { item.setQuantity(item.quantity + 1); try? context.save() } label: { Label("Add one", systemImage: "plus") }
                                Button { item.setQuantity(item.quantity - 1); try? context.save() } label: { Label("Remove one", systemImage: "minus") }
                                    .disabled(item.quantity <= 1)
                            }
                            Button(role: .destructive) { context.delete(item); try? context.save() } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            } footer: {
                Text("\(total) \(total == 1 ? "piece" : "pieces")")
            }
        }
    }

    /// Big photos you swipe through, for "what are all my t-shirts?"
    private var flipper: some View {
        VStack(spacing: 20) {
            TabView(selection: $page) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    VStack(spacing: 16) {
                        ItemThumb(item: item, size: 280, useFullPhoto: true)
                        VStack(spacing: 2) {
                            Text(item.name).font(.title3.weight(.semibold))
                            Text(item.isBundle ? "\(item.locationText) · \(item.countText)" : item.locationText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 24)
                    .contentShape(Rectangle())
                    .onTapGesture { editor = EditorRoute(mode: .edit(item)) }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            // Drag along the strip to move quickly through the category.
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            ItemThumb(item: item, size: 40)
                                .opacity(index == page ? 1 : 0.4)
                                .id(index)
                                .onTapGesture { withAnimation(.snappy) { page = index } }
                        }
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 48)
                }
                .onChange(of: page) { _, newValue in withAnimation(.snappy) { proxy.scrollTo(newValue, anchor: .center) } }
            }
            .sensoryFeedback(.selection, trigger: page)
            .padding(.bottom, 12)
        }
        .background(Theme.pageBackground)
    }
}
