import SwiftUI
import SwiftData

/// One category: a photo grid, or flip through them one at a time.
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
                EmptyHint(emoji: category.emoji, title: "No \(category.title.lowercased()) yet", message: "Tap + to add one.")
            } else if flipThrough {
                flipper
            } else {
                grid
            }
        }
        .background(Theme.pageBackground)
        .navigationTitle("\(category.emoji) \(category.title)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !items.isEmpty {
                    Button { withAnimation(.snappy) { flipThrough.toggle() } } label: {
                        Image(systemName: flipThrough ? "square.grid.2x2" : "rectangle.stack")
                    }
                }
                Button {
                    var draft = ItemDraft()
                    draft.category = category
                    editor = EditorRoute(mode: .create(draft))
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editor) { ItemEditorSheet(mode: $0.mode) }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(total) \(total == 1 ? "piece" : "pieces")")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 16) {
                    ForEach(items) { item in
                        Button { editor = EditorRoute(mode: .edit(item)) } label: { GridCell(item: item) }
                            .buttonStyle(.plain)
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
                }
            }
            .padding(20)
        }
    }

    /// Big cards you swipe through, for "what are all my t-shirts?"
    private var flipper: some View {
        VStack(spacing: 16) {
            TabView(selection: $page) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    VStack(spacing: 18) {
                        ItemThumb(item: item, size: 300, useFullPhoto: true)
                            .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
                        VStack(spacing: 4) {
                            Text(item.name).font(.title2.weight(.bold))
                            Text(item.locationText).font(.headline).foregroundStyle(.secondary)
                            if item.isBundle { Text(item.countText).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                    .padding(.horizontal, 24)
                    .contentShape(Rectangle())
                    .onTapGesture { editor = EditorRoute(mode: .edit(item)) }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            // Scrubber: drag along the strip to fly through the category.
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            ItemThumb(item: item, size: index == page ? 46 : 36)
                                .opacity(index == page ? 1 : 0.55)
                                .id(index)
                                .onTapGesture { withAnimation(.snappy) { page = index } }
                        }
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 52)
                }
                .onChange(of: page) { _, newValue in withAnimation(.snappy) { proxy.scrollTo(newValue, anchor: .center) } }
            }
            .sensoryFeedback(.selection, trigger: page)
            .padding(.bottom, 12)
        }
    }
}

private struct GridCell: View {
    let item: Item

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ItemThumb(item: item, size: 104)
                .overlay(alignment: .bottomTrailing) {
                    if item.isBundle {
                        Text(item.isMissing ? "\(item.presentCount)/\(item.quantity)" : "×\(item.quantity)")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(6)
                    }
                }
            Text(item.name).font(.footnote.weight(.semibold)).lineLimit(1)
            Text(item.place?.name ?? "Unplaced").font(.caption).foregroundStyle(item.place == nil ? .purple : .secondary).lineLimit(1)
        }
    }
}
