import SwiftUI
import SwiftData

struct EditorRoute: Identifiable {
    let id = UUID()
    let mode: ItemEditorSheet.Mode
}

/// The app opens here: your places and your wardrobe, with one field up top.
/// Typing filters your things live; pressing Search reads the sentence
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

    var body: some View {
        NavigationStack {
            List {
                if thinking {
                    Section {
                        HStack { Spacer(); ProgressView(); Spacer() }
                    }
                }
                if let command {
                    Section {
                        CommandResultCard(command: command, input: lastInput, editor: $editor) {
                            withAnimation(.snappy) { self.command = nil }
                        }
                    }
                }
                if !text.isEmpty, command == nil {
                    liveResults
                }
                attentionSection
                placesSection
                wardrobeSection
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("where")
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find something, or say where it is")
            .searchSuggestions { suggestions }
            .onSubmit(of: .search, run)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editor = EditorRoute(mode: .create(ItemDraft())) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add item")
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

    // MARK: Sections

    @ViewBuilder
    private var suggestions: some View {
        if text.isEmpty {
            let samples = items.isEmpty
                ? ["My Burberry jacket is at my grandparents'", "6 pairs of black socks are in the dresser", "My trench coat is here"]
                : ["Where's my \(items.first?.name.lowercased() ?? "trench coat")?", "How many socks do I have?", "What's missing?", "I lost 2 pairs of black socks"]
            ForEach(samples, id: \.self) { sample in
                Text(sample).searchCompletion(sample)
            }
        }
    }

    @ViewBuilder
    private var liveResults: some View {
        Section {
            ForEach(liveMatches) { item in
                Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }
                    .tint(Color.primary)
            }
        } header: {
            if !liveMatches.isEmpty { Text("Matches") }
        } footer: {
            Text("Press Search to file it or ask, like “my jacket is at grandma's”.")
        }
    }

    @ViewBuilder
    private var attentionSection: some View {
        if missingPieces > 0 || unplacedCount > 0 {
            Section {
                if missingPieces > 0 {
                    NavigationLink(value: ItemListKind.missing) {
                        LabeledContent("Missing") {
                            Text("\(missingPieces)").monospacedDigit().foregroundStyle(Theme.missing)
                        }
                    }
                }
                if unplacedCount > 0 {
                    NavigationLink(value: ItemListKind.unplaced) {
                        LabeledContent("Unplaced") {
                            Text("\(unplacedCount)").monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    private var placesSection: some View {
        Section {
            if places.isEmpty {
                ForEach(PlaceSuggestion.all) { suggestion in
                    Button { add(suggestion) } label: { Label("Add \(suggestion.name)", systemImage: "plus") }
                }
            } else {
                Picker("You're at", selection: $currentPlaceUID) {
                    Text("Not set").tag("")
                    ForEach(places) { place in
                        Text(place.name).tag(place.uid.uuidString)
                    }
                }
                .pickerStyle(.menu)
                ForEach(places) { place in
                    NavigationLink(value: place) {
                        LabeledContent {
                            Text("\(place.itemCount)").monospacedDigit()
                        } label: {
                            Text(place.name)
                        }
                    }
                    .contextMenu {
                        Button { currentPlaceUID = place.uid.uuidString } label: {
                            Label("I'm here now", systemImage: "location")
                        }
                    }
                }
                Button { newPlaceName = ""; newPlacePrompt = true } label: {
                    Label("Add place", systemImage: "plus")
                }
            }
        } header: {
            HStack {
                Text("Places")
                Spacer()
                if !places.isEmpty {
                    NavigationLink("Edit", value: PlacesRoute.all)
                        .font(.subheadline)
                        .textCase(nil)
                }
            }
        }
        .headerProminence(.increased)
    }

    private var wardrobeSection: some View {
        Section {
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nothing here yet")
                    Text("Type “my Burberry jacket is at home” in the search field, or tap + to add a piece.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            ForEach(categoriesInUse) { category in
                let inCategory = items.filter { $0.category == category }
                let missing = inCategory.reduce(0) { $0 + $1.missingCount }
                NavigationLink(value: category) {
                    HStack {
                        Text(category.title)
                        Spacer()
                        if missing > 0 {
                            Text("\(missing) missing").font(.subheadline).foregroundStyle(Theme.missing)
                        }
                        Text("\(inCategory.reduce(0) { $0 + $1.presentCount })")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Wardrobe")
        } footer: {
            if totalPieces > 0 {
                Text("\(totalPieces) \(totalPieces == 1 ? "piece" : "pieces") in all")
            }
        }
        .headerProminence(.increased)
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
