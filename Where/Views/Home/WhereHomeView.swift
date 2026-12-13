import SwiftUI
import SwiftData

struct EditorRoute: Identifiable {
    let id = UUID()
    let mode: ItemEditorSheet.Mode
}

/// The app opens here: your places and your wardrobe, with one field tucked up
/// top. Typing filters your things live; pressing Search reads the sentence
/// ("my jacket is at grandma's", "where's my trench coat?", "how many socks").
@MainActor
struct WhereHomeView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Item.name) private var items: [Item]
    @Query(sort: [SortDescriptor(\Place.sortIndex), SortDescriptor(\Place.createdAt)]) private var places: [Place]
    @AppStorage("currentPlaceUID") private var currentPlaceUID = ""
    @AppStorage("useAppleIntelligence") private var useAppleIntelligence = true

    @State private var text = ""
    @State private var command: WhereCommand?
    @State private var lastInput = ""
    @State private var thinking = false
    @State private var editor: EditorRoute?
    @State private var showSettings = false
    @State private var newPlacePrompt = false
    @State private var newPlaceName = ""

    private var currentPlace: Place? { places.first { $0.uid.uuidString == currentPlaceUID } }
    private var missing: [Item] { items.filter(\.isMissing) }
    private var unplaced: [Item] { items.filter { !$0.hasLocation } }
    private var categoriesInUse: [ItemCategory] { ItemCategory.allCases.filter { c in items.contains { $0.category == c } } }
    private var emptyCategories: [ItemCategory] { ItemCategory.clothing.filter { c in !items.contains { $0.category == c } } }

    private var liveMatches: [Item] {
        let stems = TextKit.contentStems(text)
        guard !stems.isEmpty else { return [] }
        return items
            .map { ($0, TextKit.phraseScore(query: stems, candidate: TextKit.contentStems($0.name))) }
            .filter { $0.1 >= 0.5 || $0.0.category.title.localizedCaseInsensitiveContains(text) }
            .sorted { $0.1 > $1.1 }
            .prefix(6)
            .map(\.0)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hereRow
                    if thinking {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if let command {
                        CommandResultCard(command: command, input: lastInput, editor: $editor) {
                            withAnimation(.snappy) { self.command = nil }
                        }
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                    }
                    if !text.isEmpty, command == nil {
                        liveResults
                    }
                    statusRow
                    placesSection
                    wardrobeSection
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .animation(.snappy, value: command)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.pageBackground)
            .navigationTitle("where")
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find, or say where something is")
            .searchSuggestions { suggestions }
            .onSubmit(of: .search, run)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editor = EditorRoute(mode: .create(ItemDraft())) } label: { Image(systemName: "plus") }
                }
            }
            .navigationDestination(for: ItemCategory.self) { CategoryView(category: $0) }
            .navigationDestination(for: ItemListKind.self) { ItemListView(kind: $0) }
            .navigationDestination(for: Place.self) { PlaceDetailView(place: $0) }
            .navigationDestination(for: PlacesRoute.self) { _ in PlacesListView() }
            .sheet(item: $editor) { ItemEditorSheet(mode: $0.mode) }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .alert("New place", isPresented: $newPlacePrompt) {
                TextField("Grandparents' house", text: $newPlaceName)
                Button("Add") { addPlace() }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    // MARK: Pieces

    private var hereRow: some View {
        Menu {
            ForEach(places) { place in
                Button("\(place.emoji) \(place.name)") { currentPlaceUID = place.uid.uuidString }
            }
            if currentPlace != nil {
                Divider()
                Button("Not set") { currentPlaceUID = "" }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "location.fill").font(.caption)
                Text(currentPlace.map { "You're at \($0.name)" } ?? "Where are you right now?")
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .disabled(places.isEmpty)
    }

    @ViewBuilder
    private var suggestions: some View {
        if text.isEmpty {
            let samples = items.isEmpty
                ? ["My Burberry jacket is at my grandparents'", "6 pairs of black socks are in the dresser", "My trench coat is here"]
                : ["Where's my \(items.first?.name.lowercased() ?? "trench coat")?", "How many socks do I have?", "What's missing?", "I lost 2 pairs of black socks"]
            ForEach(samples, id: \.self) { sample in
                Label(sample, systemImage: "text.bubble").searchCompletion(sample)
            }
        }
    }

    @ViewBuilder
    private var liveResults: some View {
        let matches = liveMatches
        VStack(alignment: .leading, spacing: 8) {
            if !matches.isEmpty {
                Card(padding: 12) {
                    VStack(spacing: 10) {
                        ForEach(matches) { item in
                            Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            Text("Press Search to file it or ask, like “my jacket is at grandma's”.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        let total = items.reduce(0) { $0 + $1.presentCount }
        HStack(spacing: 10) {
            stat(value: total, label: total == 1 ? "piece" : "pieces", tint: .accentColor, link: nil)
            stat(value: missing.reduce(0) { $0 + $1.missingCount }, label: "missing", tint: .orange, link: .missing)
            stat(value: unplaced.count, label: "unplaced", tint: .purple, link: .unplaced)
        }
    }

    @ViewBuilder
    private func stat(value: Int, label: String, tint: Color, link: ItemListKind?) -> some View {
        let tile = VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.system(.title, design: .rounded).weight(.heavy))
                .foregroundStyle(value > 0 ? tint : Color.secondary)
                .contentTransition(.numericText())
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))

        if let link, value > 0 {
            NavigationLink(value: link) { tile }.buttonStyle(.plain)
        } else {
            tile
        }
    }

    private var placesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Places").font(.title3.weight(.bold))
                Spacer()
                NavigationLink(value: PlacesRoute.all) { Text("Edit").font(.subheadline.weight(.semibold)) }
            }
            if places.isEmpty { PlacesOnboardingCard() }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(places) { place in
                        NavigationLink(value: place) { PlaceTile(place: place, isHere: place.uid.uuidString == currentPlaceUID) }
                            .buttonStyle(.plain)
                    }
                    Button { newPlaceName = ""; newPlacePrompt = true } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus").font(.title2.weight(.semibold))
                            Text("Add place").font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                        .frame(width: 96, height: 112)
                        .background(Theme.cardBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5])).foregroundStyle(.tertiary))
                    }
                    .buttonStyle(.plain)
                }
            }
            .scrollClipDisabled()
        }
    }

    private var wardrobeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Wardrobe").font(.title3.weight(.bold))
            if items.isEmpty {
                EmptyHint(emoji: "🧥", title: "Nothing here yet",
                          message: "Type something like “my Burberry jacket is at home” in the search field, or tap + to add a piece.")
            }
            categoryGrid(categoriesInUse, dimmed: false)
            if !emptyCategories.isEmpty {
                Text("Add to").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                categoryGrid(emptyCategories, dimmed: true)
            }
        }
    }

    private func categoryGrid(_ categories: [ItemCategory], dimmed: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(categories) { category in
                if dimmed {
                    Button {
                        var draft = ItemDraft()
                        draft.category = category
                        editor = EditorRoute(mode: .create(draft))
                    } label: { CategoryTile(category: category, count: 0, missing: 0, dimmed: true) }
                    .buttonStyle(.plain)
                } else {
                    let inCategory = items.filter { $0.category == category }
                    NavigationLink(value: category) {
                        CategoryTile(category: category,
                                     count: inCategory.reduce(0) { $0 + $1.presentCount },
                                     missing: inCategory.reduce(0) { $0 + $1.missingCount },
                                     dimmed: false)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Actions

    private func addPlace() {
        let name = newPlaceName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        context.insert(Place(name: name, emoji: PlaceEmoji.guess(name), sortIndex: places.count))
        try? context.save()
    }

    private func run() {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !thinking else { return }
        thinking = true
        let engine = CommandEngine(context: context, currentPlaceUID: currentPlaceUID)
        Task {
            let result = await engine.interpret(input, allowIntelligence: useAppleIntelligence)
            lastInput = input
            withAnimation(.snappy) { command = result }
            thinking = false
            if case .unknown = result {} else { text = "" }
        }
    }
}

enum PlacesRoute: Hashable { case all }

struct PlaceTile: View {
    let place: Place
    let isHere: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(place.emoji).font(.system(size: 30))
                Spacer()
                if isHere {
                    Image(systemName: "location.fill").font(.caption).foregroundStyle(Color.accentColor)
                }
            }
            Spacer(minLength: 0)
            Text(place.name).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text("\(place.itemCount) \(place.itemCount == 1 ? "thing" : "things")").font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: 132, height: 112, alignment: .leading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

/// Shown if you delete every place.
struct PlacesOnboardingCard: View {
    @Environment(\.modelContext) private var context
    @AppStorage("currentPlaceUID") private var currentPlaceUID = ""

    private let suggestions: [(String, String, String)] = [
        ("Home", "🏠", "house, apartment, my place"),
        ("Grandparents' house", "👵", "grandma, grandpa, grandparents"),
        ("Office", "🏢", "work"),
        ("Car", "🚗", ""),
        ("Storage", "📦", "storage unit"),
    ]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add a few places").font(.headline)
                FlowLayout(spacing: 8) {
                    ForEach(suggestions, id: \.0) { name, emoji, aliases in
                        Button {
                            let place = Place(name: name, emoji: emoji, aliases: aliases)
                            context.insert(place)
                            if currentPlaceUID.isEmpty { currentPlaceUID = place.uid.uuidString }
                            try? context.save()
                        } label: {
                            Pill(text: name, emoji: emoji)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Wraps chips onto as many lines as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
