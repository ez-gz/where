import SwiftUI
import SwiftData

/// All places: add, rename, reorder, delete. Home is just another place.
struct PlacesListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Place.sortIndex), SortDescriptor(\Place.createdAt)]) private var places: [Place]
    @State private var editing: PlaceEditorRoute?
    @State private var pendingDelete: Place?

    var body: some View {
        List {
            ForEach(places) { place in
                NavigationLink(value: place) {
                    HStack(spacing: 12) {
                        Text(place.emoji).font(.title2)
                        VStack(alignment: .leading) {
                            Text(place.name).font(.body.weight(.semibold))
                            Text("\(place.itemCount) things · \(place.sortedSpots.count) spots").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { pendingDelete = place }
                    Button("Edit") { editing = PlaceEditorRoute(place: place) }.tint(.gray)
                }
            }
            .onMove(perform: move)
        }
        .navigationTitle("Places")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = PlaceEditorRoute(place: nil) } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { PlaceEditorSheet(place: $0.place) }
        .placeDeleteConfirmation($pendingDelete)
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = places
        ordered.move(fromOffsets: source, toOffset: destination)
        for (i, place) in ordered.enumerated() { place.sortIndex = i }
        try? context.save()
    }
}

/// One place: what's in each spot.
struct PlaceDetailView: View {
    let place: Place
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("currentPlaceUID") private var currentPlaceUID = ""
    @State private var editor: EditorRoute?
    @State private var editingPlace: PlaceEditorRoute?
    @State private var pendingDelete: Place?
    @State private var spotPrompt = false
    @State private var spotName = ""
    @State private var renamingSpot: Spot?
    @State private var spotToDelete: Spot?

    private var looseItems: [Item] { place.itemList.filter { $0.spot == nil }.sorted { $0.name < $1.name } }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Text(place.emoji).font(.system(size: 44))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(place.itemCount) \(place.itemCount == 1 ? "thing" : "things")").font(.headline)
                        if place.uid.uuidString == currentPlaceUID {
                            Label("You're here", systemImage: "location.fill").font(.subheadline).foregroundStyle(Color.accentColor)
                        } else {
                            Button("I'm here now") { currentPlaceUID = place.uid.uuidString }.font(.subheadline)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            ForEach(place.sortedSpots) { spot in
                Section {
                    let spotItems = spot.itemList.sorted { $0.name < $1.name }
                    if spotItems.isEmpty {
                        Text("Empty").foregroundStyle(.tertiary)
                    }
                    ForEach(spotItems) { item in
                        Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }.buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text(spot.name)
                        Spacer()
                        Menu {
                            Button("Add item here") { addItem(spot: spot) }
                            Button("Rename") { spotName = spot.name; renamingSpot = spot }
                            Button("Delete spot", role: .destructive) { spotToDelete = spot }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            }

            Section(place.sortedSpots.isEmpty ? "Things" : "Elsewhere in \(place.name)") {
                if looseItems.isEmpty {
                    Text("Nothing").foregroundStyle(.tertiary)
                }
                ForEach(looseItems) { item in
                    Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }.buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(place.name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { addItem(spot: nil) } label: { Label("Add item", systemImage: "plus") }
                    Button { spotName = ""; spotPrompt = true } label: { Label("Add spot", systemImage: "square.stack.3d.down.right") }
                    Button { editingPlace = PlaceEditorRoute(place: place) } label: { Label("Edit place", systemImage: "pencil") }
                    Button(role: .destructive) { pendingDelete = place } label: { Label("Delete place", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .sheet(item: $editor) { ItemEditorSheet(mode: $0.mode) }
        .sheet(item: $editingPlace) { PlaceEditorSheet(place: $0.place) }
        .placeDeleteConfirmation($pendingDelete) { dismiss() }
        .alert("New spot", isPresented: $spotPrompt) {
            TextField("Hall closet", text: $spotName)
            Button("Add") {
                let name = spotName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                context.insert(Spot(name: name, place: place, sortIndex: place.sortedSpots.count))
                try? context.save()
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename spot", isPresented: Binding(get: { renamingSpot != nil }, set: { if !$0 { renamingSpot = nil } })) {
            TextField("Name", text: $spotName)
            Button("Save") {
                let name = spotName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { renamingSpot?.name = name; try? context.save() }
                renamingSpot = nil
            }
            Button("Cancel", role: .cancel) { renamingSpot = nil }
        }
        .confirmationDialog("Delete \(spotToDelete?.name ?? "spot")?",
                            isPresented: Binding(get: { spotToDelete != nil }, set: { if !$0 { spotToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let spot = spotToDelete {
                    // Its things stay in this place, just without a spot.
                    for item in spot.itemList { item.spot = nil }
                    context.delete(spot)
                    try? context.save()
                }
                spotToDelete = nil
            }
        } message: {
            Text("Anything in it stays in \(place.name).")
        }
    }

    private func addItem(spot: Spot?) {
        var draft = ItemDraft()
        draft.placeID = place.uid
        draft.spotID = spot?.uid
        editor = EditorRoute(mode: .create(draft))
    }
}

struct PlaceEditorRoute: Identifiable {
    let id = UUID()
    let place: Place?
}

/// Add or edit a place: name, emoji, other names the parser should accept.
struct PlaceEditorSheet: View {
    let place: Place?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var places: [Place]
    @State private var name = ""
    @State private var emoji = "📍"
    @State private var aliases = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        TextField("📍", text: $emoji)
                            .font(.system(size: 34))
                            .frame(width: 52)
                            .multilineTextAlignment(.center)
                            .onChange(of: emoji) { _, value in
                                if value.count > 1, let last = value.last { emoji = String(last) }
                            }
                        TextField("Name", text: $name).font(.title3.weight(.semibold))
                    }
                }
                Section {
                    TextField("grandma, grandpa", text: $aliases)
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Also called")
                } footer: {
                    Text("Other names you use for this place, separated by commas, so “my jacket is at grandma's” lands here.")
                }
            }
            .navigationTitle(place == nil ? "New place" : "Edit place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let place {
                    name = place.name
                    emoji = place.emoji
                    aliases = place.aliases
                }
            }
            .onChange(of: name) { _, value in
                if place == nil, emoji == "📍" || emoji.isEmpty { emoji = PlaceEmoji.guess(value) }
            }
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let target = place ?? {
            let created = Place(name: trimmed, sortIndex: places.count)
            context.insert(created)
            return created
        }()
        target.name = trimmed
        target.emoji = emoji.isEmpty ? "📍" : emoji
        target.aliases = aliases
        try? context.save()
        dismiss()
    }
}

extension View {
    /// Confirms deleting a place and says how many things become unplaced.
    func placeDeleteConfirmation(_ place: Binding<Place?>, onDeleted: @escaping () -> Void = {}) -> some View {
        modifier(PlaceDeleteConfirmation(place: place, onDeleted: onDeleted))
    }
}

private struct PlaceDeleteConfirmation: ViewModifier {
    @Binding var place: Place?
    var onDeleted: () -> Void
    @Environment(\.modelContext) private var context
    @AppStorage("currentPlaceUID") private var currentPlaceUID = ""

    func body(content: Content) -> some View {
        content.confirmationDialog("Delete \(place?.name ?? "place")?",
                                   isPresented: Binding(get: { place != nil }, set: { if !$0 { place = nil } }),
                                   titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let place {
                    if place.uid.uuidString == currentPlaceUID { currentPlaceUID = "" }
                    // Items lose their place and spot and show up as Unplaced.
                    for item in place.itemList {
                        item.place = nil
                        item.spot = nil
                    }
                    context.delete(place)
                    try? context.save()
                    onDeleted()
                }
                place = nil
            }
        } message: {
            let count = place?.itemList.count ?? 0
            Text(count == 0 ? "It has nothing in it." : "\(count) \(count == 1 ? "item" : "items") will become unplaced. They won't be deleted.")
        }
    }
}
