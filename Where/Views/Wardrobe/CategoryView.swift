import SwiftUI
import SwiftData

/// How a category shows its things. Auto uses dense rows once there are more
/// than a handful, and roomier cards when there are only a few.
enum CategoryLayout: String, CaseIterable, Identifiable {
    case auto, list, cards, flip
    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Automatic"
        case .list: "List"
        case .cards: "Cards"
        case .flip: "Flip through"
        }
    }

    var symbol: String {
        switch self {
        case .auto: "wand.and.stars"
        case .list: "list.bullet"
        case .cards: "square.grid.2x2"
        case .flip: "rectangle.stack"
        }
    }

    static let cardLimit = 6
}

/// Which slice of a category is showing.
enum CategoryFilter: Hashable {
    case all, missing, unplaced
    case place(UUID)
}

/// One category: a header, filter chips, then rows, cards or a photo flipper.
struct CategoryView: View {
    let category: ItemCategory
    @Query(sort: \Item.name) private var allItems: [Item]
    @Environment(\.modelContext) private var context
    @AppStorage("categoryLayout") private var layoutRaw = CategoryLayout.auto.rawValue
    @State private var editor: EditorRoute?
    @State private var filter: CategoryFilter = .all
    @State private var page = 0

    private var items: [Item] { allItems.filter { $0.category == category } }
    private var total: Int { items.reduce(0) { $0 + $1.presentCount } }
    private var missing: Int { items.reduce(0) { $0 + $1.missingCount } }
    private var layout: CategoryLayout { CategoryLayout(rawValue: layoutRaw) ?? .auto }

    private var shown: [Item] {
        switch filter {
        case .all: items
        case .missing: items.filter(\.isMissing)
        case .unplaced: items.filter { !$0.hasLocation }
        case let .place(uid): items.filter { $0.place?.uid == uid }
        }
    }

    /// What Automatic resolves to for what's on screen.
    private var effectiveLayout: CategoryLayout {
        guard layout == .auto else { return layout }
        return shown.count > CategoryLayout.cardLimit ? .list : .cards
    }

    var body: some View {
        Group {
            if items.isEmpty {
                emptyState
            } else if layout == .flip {
                flipper
            } else if effectiveLayout == .list {
                listLayout
            } else {
                cardLayout
            }
        }
        .background(Theme.ground.ignoresSafeArea())
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !items.isEmpty {
                    Menu {
                        Picker("Show as", selection: $layoutRaw) {
                            ForEach(CategoryLayout.allCases) { option in
                                Label(option.title, systemImage: option.symbol).tag(option.rawValue)
                            }
                        }
                    } label: {
                        Image(systemName: effectiveLayout.symbol)
                    }
                    .accessibilityLabel("Show as")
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

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                CategoryTile(category: category, size: 76)
                    .rotationEffect(.degrees(-4))
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.title)
                        .font(Theme.display(28))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    HStack(spacing: 6) {
                        Text("\(total) \(total == 1 ? "piece" : "pieces")")
                            .foregroundStyle(Theme.secondaryInk)
                        if missing > 0 {
                            Text("·").foregroundStyle(Theme.secondaryInk)
                            Text("\(missing) missing").foregroundStyle(Theme.missing).fontWeight(.semibold)
                        }
                    }
                    .font(.subheadline)
                }
            }
            filterChips
        }
    }

    private var filterChips: some View {
        let placeGroups = Dictionary(grouping: items.compactMap(\.place)) { $0.uid }
        let placesHere = placeGroups.values.compactMap(\.first).sorted { $0.sortIndex < $1.sortIndex }
        let unplaced = items.filter { !$0.hasLocation }.count
        let missingItems = items.filter(\.isMissing).count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", .all, count: items.count)
                ForEach(placesHere) { place in
                    chip(place.name, .place(place.uid), count: items.filter { $0.place?.uid == place.uid }.count)
                }
                if missingItems > 0 { chip("Missing", .missing, count: missingItems) }
                if unplaced > 0 { chip("No place", .unplaced, count: unplaced) }
            }
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, _ value: CategoryFilter, count: Int) -> some View {
        Button { withAnimation(.snappy) { filter = value } } label: {
            Chip(text: title, selected: filter == value, count: count)
        }
        .buttonStyle(.plain)
    }

    // MARK: Layouts

    /// Dense rows, for categories with lots in them.
    private var listLayout: some View {
        List {
            Section {
                header
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 12, trailing: 20))
                    .listRowSeparator(.hidden)
            }
            Section {
                ForEach(shown) { item in
                    Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.surface)
                        .listRowSeparatorTint(Theme.hairline)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 56 }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) { context.delete(item); try? context.save() }
                            if item.isMissing {
                                Button("Found") { item.markFound(); try? context.save() }.tint(.green)
                            } else {
                                Button("Missing") { item.markMissing(item.isBundle ? 1 : nil); try? context.save() }.tint(Theme.missing)
                            }
                        }
                        .contextMenu { itemMenu(item) }
                }
            } footer: {
                if shown.isEmpty {
                    Text("Nothing matches this filter.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
    }

    /// Roomier cards, for categories with only a few things.
    private var cardLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(shown) { item in
                        Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemCard(item: item) }
                            .buttonStyle(.plain)
                            .contextMenu { itemMenu(item) }
                    }
                }
                if shown.isEmpty {
                    Text("Nothing matches this filter.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: Item) -> some View {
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

    private var emptyState: some View {
        VStack(spacing: 16) {
            CategoryTile(category: category, size: 96).rotationEffect(.degrees(-6))
            Text("No \(category.title.lowercased()) yet")
                .font(Theme.display(22, .bold))
                .foregroundStyle(Theme.ink)
            Button("Add one", action: addItem)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Big photos you swipe through, for "what are all my t-shirts?"
    private var flipper: some View {
        VStack(spacing: 20) {
            TabView(selection: $page) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    VStack(spacing: 16) {
                        ItemThumb(item: item, size: 280, useFullPhoto: true)
                        VStack(spacing: 2) {
                            Text(item.name).font(Theme.display(22, .bold)).foregroundStyle(Theme.ink)
                            Text(item.isBundle ? "\(item.locationText) · \(item.countText)" : item.locationText)
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryInk)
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
    }
}
