import SwiftUI
import SwiftData

/// What the editor starts from: a blank item, one prefilled from a sentence,
/// or an existing item.
struct ItemDraft {
    var name = ""
    var category: ItemCategory = .otherClothing
    var quantity = 1
    var missing = 0
    var notes = ""
    var photo: Data?
    var thumbnail: Data?
    var placeID: UUID?
    var spotID: UUID?
    /// A place or spot named in the sentence that doesn't exist yet.
    var newPlaceName: String?
    var newSpotName: String?

    init() {}

    init(item: Item) {
        name = item.name
        category = item.category
        quantity = item.quantity
        missing = item.missingCount
        notes = item.notes
        photo = item.photoData
        thumbnail = item.thumbnailData
        placeID = item.place?.uid
        spotID = item.spot?.uid
    }

    /// From "my blue linen shirt is in the closet at home".
    init(name: String, category: ItemCategory, quantity: Int?, destination: Destination) {
        self.name = name
        self.category = category
        self.quantity = quantity ?? 1
        placeID = destination.placeID
        spotID = destination.spotID
        newPlaceName = destination.newPlaceName
        newSpotName = destination.newSpotName
    }
}

/// The one sheet for adding and editing an item. Tapping any item opens it.
@MainActor
struct ItemEditorSheet: View {
    enum Mode {
        case create(ItemDraft)
        case edit(Item)
    }

    let mode: Mode
    var fixedPlaceID: UUID? = nil
    var onSaved: ((Item) -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Place.sortIndex), SortDescriptor(\Place.createdAt)]) private var places: [Place]
    @AppStorage("currentPlaceUID") private var currentPlaceUID = ""

    @State private var draft = ItemDraft()
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var newPlacePrompt = false
    @State private var newSpotPrompt = false
    @State private var newName = ""

    private var editingItem: Item? {
        if case let .edit(item) = mode { return item }
        return nil
    }

    private var selectedPlace: Place? { places.first { $0.uid == draft.placeID } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotoField(photo: $draft.photo, thumbnail: $draft.thumbnail, category: draft.category)
                } footer: {
                    Text("A photo is optional. Skip it if you like.")
                }

                Section {
                    TextField("Name, like Burberry trench coat", text: $draft.name)
                        .textInputAutocapitalization(.sentences)
                    Picker("Category", selection: $draft.category) {
                        ForEach(ItemCategory.allCases) { category in
                            Text("\(category.emoji)  \(category.title)").tag(category)
                        }
                    }
                }

                Section {
                    if fixedPlaceID != nil {
                        LabeledContent("Place", value: placeLabel)
                    } else {
                        placePicker
                    }
                    if draft.placeID != nil || draft.newPlaceName != nil {
                        spotPicker
                    }
                } header: {
                    Text("Where it is")
                } footer: {
                    if draft.placeID == nil && draft.newPlaceName == nil {
                        Text("No place yet. You can still save it and give it one later.")
                    }
                }

                Section {
                    Stepper(value: $draft.quantity, in: 1...999) {
                        HStack {
                            Text(draft.quantity == 1 ? "One piece" : "Bundle of \(draft.quantity)")
                            Spacer()
                            Text("\(draft.quantity)").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    if draft.quantity > 1 {
                        Stepper(value: $draft.missing, in: 0...draft.quantity) {
                            HStack {
                                Text("Missing")
                                Spacer()
                                Text("\(draft.missing)").monospacedDigit()
                                    .foregroundStyle(draft.missing > 0 ? Theme.missing : Theme.secondaryInk)
                            }
                        }
                    } else {
                        Toggle("Missing", isOn: Binding(get: { draft.missing > 0 }, set: { draft.missing = $0 ? 1 : 0 }))
                            .tint(Theme.missing)
                    }
                } footer: {
                    Text("Use a bundle for small things you keep together, like 6 pairs of black socks.")
                }

                Section("Notes") {
                    TextField("Anything worth remembering", text: $draft.notes, axis: .vertical)
                        .lineLimit(1...4)
                }

                if editingItem != nil {
                    Section {
                        Button("Delete item", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .paperBackground()
            .navigationTitle(editingItem == nil ? "New item" : "Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Delete \(draft.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let item = editingItem { context.delete(item); try? context.save() }
                    dismiss()
                }
            } message: {
                Text("This removes it from where for good.")
            }
            .alert("New place", isPresented: $newPlacePrompt) {
                TextField("Grandparents' house", text: $newName)
                Button("Add") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { draft.newPlaceName = name; draft.placeID = nil; draft.spotID = nil; draft.newSpotName = nil }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("New spot", isPresented: $newSpotPrompt) {
                TextField("Hall closet", text: $newName)
                Button("Add") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { draft.newSpotName = name; draft.spotID = nil }
                }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear(perform: load)
            .onChange(of: draft.name) { _, name in
                // New items pick up their category from the name until you choose one.
                guard editingItem == nil, draft.category == .otherClothing else { return }
                if let guess = WhereParser(index: ParserIndex()).inferCategory(TextKit.contentStems(name)) {
                    draft.category = guess
                }
            }
        }
    }

    private var placePicker: some View {
        Menu {
            Button { draft.placeID = nil; draft.spotID = nil; draft.newPlaceName = nil; draft.newSpotName = nil } label: {
                Text("Unplaced")
            }
            ForEach(places) { place in
                Button {
                    draft.placeID = place.uid
                    draft.newPlaceName = nil
                    if selectedPlace?.sortedSpots.contains(where: { $0.uid == draft.spotID }) != true { draft.spotID = nil }
                } label: {
                    Text(place.name)
                }
            }
            Divider()
            Button { newName = ""; newPlacePrompt = true } label: { Label("New place…", systemImage: "plus") }
        } label: {
            HStack {
                Text("Place").foregroundStyle(.primary)
                Spacer()
                Text(placeLabel).foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var spotPicker: some View {
        Menu {
            Button { draft.spotID = nil; draft.newSpotName = nil } label: { Text("Anywhere there") }
            ForEach(selectedPlace?.sortedSpots ?? []) { spot in
                Button { draft.spotID = spot.uid; draft.newSpotName = nil } label: { Text(spot.name) }
            }
            Divider()
            Button { newName = ""; newSpotPrompt = true } label: { Label("New spot…", systemImage: "plus") }
        } label: {
            HStack {
                Text("Spot").foregroundStyle(.primary)
                Spacer()
                Text(spotLabel).foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var placeLabel: String {
        if let name = draft.newPlaceName { return "\(name) (new)" }
        if let place = selectedPlace { return place.name }
        return "Unplaced"
    }

    private var spotLabel: String {
        if let name = draft.newSpotName { return "\(name) (new)" }
        if let spot = selectedPlace?.sortedSpots.first(where: { $0.uid == draft.spotID }) { return spot.name }
        return "Anywhere there"
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch mode {
        case let .create(prefill):
            draft = prefill
            if draft.placeID == nil, draft.newPlaceName == nil, let current = places.first(where: { $0.uid.uuidString == currentPlaceUID }) {
                draft.placeID = current.uid
            }
        case let .edit(item):
            draft = ItemDraft(item: item)
        }
        if let fixedPlaceID { draft.placeID = fixedPlaceID }
    }

    private func save() {
        let engine = CommandEngine(context: context, currentPlaceUID: currentPlaceUID)
        let (place, spot) = engine.materialize(Destination(placeID: draft.placeID, spotID: draft.spotID,
                                                           newPlaceName: draft.newPlaceName, newSpotName: draft.newSpotName))
        let item: Item
        if let existing = editingItem {
            item = existing
        } else {
            item = Item(name: "", category: draft.category)
            context.insert(item)
        }
        item.name = draft.name.trimmingCharacters(in: .whitespaces)
        item.category = draft.category
        item.setQuantity(draft.quantity)
        item.notes = draft.notes
        item.photoData = draft.photo
        item.thumbnailData = draft.thumbnail
        item.move(to: place, spot: spot)
        item.setMissing(draft.missing)
        try? context.save()
        onSaved?(item)
        dismiss()
    }
}
