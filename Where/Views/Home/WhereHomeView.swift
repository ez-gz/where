import SwiftUI
import SwiftData

struct EditorRoute: Identifiable {
    let id = UUID()
    let mode: ItemEditorSheet.Mode
}

/// The app opens here: your places and your wardrobe, with one field up top.
/// Typing filters your things live; pressing Go reads the sentence
/// ("my jacket is at grandma's", "where's my trench coat?", "how many socks").
@MainActor
struct WhereHomeView: View {
    @Environment(\.modelContext) private var context
    @Environment(PlaceSharing.self) private var sharing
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
    @FocusState private var focused: Bool

    private var missingPieces: Int { items.reduce(0) { $0 + $1.missingCount } }
    private var unplacedCount: Int { items.filter { !$0.hasLocation }.count }
    private var totalPieces: Int { items.reduce(0) { $0 + $1.presentCount } }
    private var categoriesInUse: [ItemCategory] { ItemCategory.allCases.filter { c in items.contains { $0.category == c } } }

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

    private var currentPlace: Place? { places.first { $0.uid.uuidString == currentPlaceUID } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    VStack(alignment: .leading, spacing: 12) {
                        composer
                        if focused, text.isEmpty, command == nil { suggestions }
                        if thinking {
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        if let command {
                            CommandResultCard(command: command, input: lastInput, editor: $editor) {
                                withAnimation(.snappy) { self.command = nil }
                            }
                            .surfaceCard()
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                        if !text.isEmpty, command == nil { liveResults }
                    }
                    attention
                    placesSection
                    wardrobeSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("where")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ItemCategory.self) { CategoryView(category: $0) }
            .navigationDestination(for: ItemListKind.self) { ItemListView(kind: $0) }
            .navigationDestination(for: Place.self) { PlaceDetailView(place: $0) }
            .navigationDestination(for: SharedPlaceRoute.self) { SharedPlaceDestination(route: $0) }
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

    // MARK: Header and composer

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("where")
                    .font(Theme.display(40))
                    .tracking(-1.2)
                    .foregroundStyle(Theme.ink)
                Menu {
                    Picker("You're at", selection: $currentPlaceUID) {
                        Text("Not set").tag("")
                        ForEach(places) { place in
                            Text(place.name).tag(place.uid.uuidString)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(currentPlace.map { "You're at \($0.name)" } ?? "Where are you?")
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryInk)
                }
                .disabled(places.isEmpty)
            }
            Spacer()
            RoundIconButton(systemImage: "gearshape", label: "Settings") { showSettings = true }
            RoundIconButton(systemImage: "plus", label: "Add item", prominent: true) {
                editor = EditorRoute(mode: .create(ItemDraft()))
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.secondaryInk)
            TextField("Find something, or say where it is", text: $text)
                .font(.body)
                .foregroundStyle(Theme.ink)
                .submitLabel(.go)
                .focused($focused)
                .onSubmit(run)
            if !text.isEmpty {
                Button(action: run) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Go")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(minHeight: 56)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(focused ? Theme.accent : Theme.hairline, lineWidth: focused ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
        .animation(.snappy, value: text.isEmpty)
        .animation(.snappy, value: focused)
    }

    private var suggestions: some View {
        let samples = items.isEmpty
            ? ["My Burberry jacket is at my grandparents'", "6 pairs of black socks are in the dresser", "My trench coat is here"]
            : ["Where's my \(items.first?.name.lowercased() ?? "trench coat")?", "How many socks do I have?", "What's missing?", "I lost 2 pairs of black socks"]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(samples, id: \.self) { sample in
                    Button { text = sample } label: { Chip(text: sample) }
                        .buttonStyle(.plain)
                }
            }
        }
        .scrollClipDisabled()
    }

    // MARK: Sections

    @ViewBuilder
    private var liveResults: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !liveMatches.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(liveMatches.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().overlay(Theme.hairline).padding(.leading, 56) }
                        Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }
                            .buttonStyle(.plain)
                            .padding(.vertical, 8)
                    }
                }
                .surfaceCard(padding: 12)
            }
            Text("Press Go to file it or ask, like “my jacket is at grandma's”.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryInk)
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var attention: some View {
        if missingPieces > 0 || unplacedCount > 0 {
            VStack(spacing: 10) {
                if missingPieces > 0 {
                    NavigationLink(value: ItemListKind.missing) {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(missingPieces) missing")
                                    .font(Theme.display(22, .bold))
                                Text(missingNames)
                                    .font(.subheadline)
                                    .opacity(0.88)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.right")
                                .font(.system(size: 17, weight: .bold))
                                .frame(width: 40, height: 40)
                                .background(.white.opacity(0.2), in: Circle())
                        }
                        .foregroundStyle(.white)
                        .padding(18)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                if unplacedCount > 0 {
                    NavigationLink(value: ItemListKind.unplaced) {
                        HStack {
                            Image(systemName: "tray")
                                .foregroundStyle(Theme.secondaryInk)
                            Text("\(unplacedCount) without a place")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(Theme.secondaryInk)
                        }
                        .surfaceCard(padding: 14, radius: 18)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var missingNames: String {
        items.filter(\.isMissing).map(\.name).prefix(3).joined(separator: ", ")
    }

    private var placesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Places") {
                if !places.isEmpty || !sharing.guests.isEmpty {
                    NavigationLink("Edit", value: PlacesRoute.all)
                }
            }
            if places.isEmpty && sharing.guests.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(PlaceSuggestion.all) { suggestion in
                            Button { add(suggestion) } label: { Chip(text: "+ \(suggestion.name)") }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .scrollClipDisabled()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(places) { place in
                            NavigationLink(value: place) { placeCard(place) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button { currentPlaceUID = place.uid.uuidString } label: {
                                        Label("I'm here now", systemImage: "location")
                                    }
                                }
                        }
                        ForEach(sharing.guests) { guest in
                            NavigationLink(value: SharedPlaceRoute(zone: guest.id)) {
                                placeCard(guest.place)
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: "person.2")
                                            .font(.caption)
                                            .foregroundStyle(Theme.secondaryInk)
                                            .padding(10)
                                            .accessibilityLabel("Shared with you")
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                        Button { newPlaceName = ""; newPlacePrompt = true } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                                Text("Add place").font(.subheadline.weight(.medium))
                            }
                            .foregroundStyle(Theme.secondaryInk)
                            .frame(width: 116, height: 112)
                            .overlay(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    private func placeCard(_ place: Place) -> some View {
        let isHere = place.uid.uuidString == currentPlaceUID
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(place.emoji.isEmpty ? PlaceEmoji.guess(place.name) : place.emoji)
                    .font(.system(size: 20))
                    .frame(width: 38, height: 38)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Spacer()
                if isHere {
                    Image(systemName: "location.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("You're here")
                }
            }
            Spacer(minLength: 10)
            Text(place.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Text("\(place.itemCount) \(place.itemCount == 1 ? "thing" : "things")")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryInk)
        }
        .padding(14)
        .frame(width: 140, height: 112, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(isHere ? Theme.accent : Color.clear, lineWidth: 1.5)
        )
    }

    private var wardrobeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Wardrobe") {
                if totalPieces > 0 {
                    Text("\(totalPieces) \(totalPieces == 1 ? "piece" : "pieces")")
                }
            }
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: -10) {
                        CategoryTile(category: .tees, size: 56).rotationEffect(.degrees(-8))
                        CategoryTile(category: .outerwear, size: 56).rotationEffect(.degrees(4))
                        CategoryTile(category: .socks, size: 56).rotationEffect(.degrees(-3))
                    }
                    Text("Nothing here yet")
                        .font(Theme.display(20, .bold))
                        .foregroundStyle(Theme.ink)
                    Text("Type “my Burberry jacket is at home” above, or tap + to add a piece.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(padding: 20)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                    ForEach(categoriesInUse) { category in
                        NavigationLink(value: category) { categoryCell(category) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func categoryCell(_ category: ItemCategory) -> some View {
        let inCategory = items.filter { $0.category == category }
        let missing = inCategory.reduce(0) { $0 + $1.missingCount }
        let count = inCategory.reduce(0) { $0 + $1.presentCount }
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(category.pastel)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(Text(category.emoji).font(.system(size: 40)))
                if missing > 0 {
                    Text("\(missing)")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Theme.missing, in: Capsule())
                        .padding(8)
                        .accessibilityLabel("\(missing) missing")
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(category.shortTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("\(count)")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryInk)
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: Actions

    private func addPlace() {
        let name = newPlaceName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        context.insert(Place(name: name, emoji: PlaceEmoji.guess(name), sortIndex: places.count))
        try? context.save()
    }

    private func add(_ suggestion: PlaceSuggestion) {
        let place = Place(name: suggestion.name, emoji: PlaceEmoji.guess(suggestion.name), aliases: suggestion.aliases, sortIndex: places.count)
        context.insert(place)
        if currentPlaceUID.isEmpty { currentPlaceUID = place.uid.uuidString }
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

/// Offered if you delete every place.
struct PlaceSuggestion: Identifiable {
    let name: String
    let aliases: String
    var id: String { name }

    static let all = [
        PlaceSuggestion(name: "Home", aliases: "house, apartment, my place"),
        PlaceSuggestion(name: "Grandparents' house", aliases: "grandma, grandpa, grandparents"),
        PlaceSuggestion(name: "Office", aliases: "work"),
        PlaceSuggestion(name: "Car", aliases: ""),
        PlaceSuggestion(name: "Storage", aliases: "storage unit"),
    ]
}
