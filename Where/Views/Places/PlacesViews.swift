import SwiftUI
import SwiftData

/// All places: add, rename, reorder, delete. Home is just another place.
struct PlacesListView: View {
    @Environment(\.modelContext) private var context
    @Environment(PlaceSharing.self) private var sharing
    @Query(sort: [SortDescriptor(\Place.sortIndex), SortDescriptor(\Place.createdAt)]) private var places: [Place]
    @State private var editing: PlaceEditorRoute?
    @State private var pendingDelete: Place?

    var body: some View {
        List {
            ForEach(places) { place in
                NavigationLink(value: place) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(place.name)
                        Text(summary(place)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { pendingDelete = place }
                    Button("Edit") { editing = PlaceEditorRoute(place: place) }.tint(.gray)
                }
            }
            .onMove(perform: move)
            if !sharing.guests.isEmpty {
                Section("Shared with you") {
                    ForEach(sharing.guests) { guest in
                        NavigationLink(value: SharedPlaceRoute(zone: guest.id)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(guest.place.name)
                                Text(summary(guest.place)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .paperBackground()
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

    private func summary(_ place: Place) -> String {
        let things = place.itemCount, spots = place.sortedSpots.count
        let thingText = "\(things) \(things == 1 ? "thing" : "things")"
        return spots == 0 ? thingText : "\(thingText) · \(spots) \(spots == 1 ? "spot" : "spots")"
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
    var isSharedWithMe = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(PlaceSharing.self) private var sharing
    @AppStorage("currentPlaceUID") private var currentPlaceUID = ""
    @State private var editor: EditorRoute?
    @State private var editingPlace: PlaceEditorRoute?
    @State private var pendingDelete: Place?
    @State private var spotPrompt = false
    @State private var spotName = ""
    @State private var renamingSpot: Spot?
    @State private var spotToDelete: Spot?
    @State private var confirmInvite = false
    @State private var preparingInvite = false
    @State private var invitation: PlaceInvitation?
    @State private var invitationError: String?

    private var looseItems: [Item] { place.itemList.filter { $0.spot == nil }.sorted { $0.name < $1.name } }

    var body: some View {
        List {
            Section {
                LabeledContent("Things", value: "\(place.itemCount)")
                if isSharedWithMe {
                    Label("Shared with you", systemImage: "person.2")
                } else if place.uid.uuidString == currentPlaceUID {
                    Label("You're here", systemImage: "location.fill")
                        .foregroundStyle(.secondary)
                } else {
                    Button { currentPlaceUID = place.uid.uuidString } label: {
                        Label("I'm here now", systemImage: "location")
                    }
                }
            }

            ForEach(place.sortedSpots) { spot in
                Section {
                    let spotItems = spot.itemList.sorted { $0.name < $1.name }
                    if spotItems.isEmpty {
                        Text("Empty").foregroundStyle(.secondary)
                    }
                    ForEach(spotItems) { item in
                        Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item, showsLocation: false) }.tint(Color.primary)
                    }
                } header: {
                    HStack {
                        Text(spot.name)
                        Spacer()
                        Menu {
                            Button("Add item here") { addItem(spot: spot) }
                            Button("Rename") { spotName = spot.name; renamingSpot = spot }
                            Button("Delete spot", role: .destructive) { spotToDelete = spot }
                        } label: { Image(systemName: "ellipsis") }
                        .textCase(nil)
                    }
                }
            }

            if place.sortedSpots.isEmpty || !looseItems.isEmpty {
            Section(place.sortedSpots.isEmpty ? "Things" : "Elsewhere in \(place.name)") {
                if looseItems.isEmpty {
                    Text("Nothing here yet").foregroundStyle(.secondary)
                }
                ForEach(looseItems) { item in
                    Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item, showsLocation: false) }.tint(Color.primary)
                }
            }
            }
        }
        .paperBackground()
        .navigationTitle(place.name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { addItem(spot: nil) } label: { Label("Add item", systemImage: "plus") }
                    Button { spotName = ""; spotPrompt = true } label: { Label("Add spot", systemImage: "square.stack.3d.down.right") }
                    Button { editingPlace = PlaceEditorRoute(place: place) } label: { Label("Edit place", systemImage: "pencil") }
                    if !isSharedWithMe {
                        Button { confirmInvite = true } label: { Label("Invite by link", systemImage: "person.badge.plus") }
                            .disabled(preparingInvite)
                        Button(role: .destructive) { pendingDelete = place } label: { Label("Delete place", systemImage: "trash") }
                            .disabled(preparingInvite)
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .sheet(item: $editor) { ItemEditorSheet(mode: $0.mode, fixedPlaceID: isSharedWithMe ? place.uid : nil) }
        .sheet(item: $editingPlace) { PlaceEditorSheet(place: $0.place) }
        .sheet(item: $invitation) { PlaceInvitationView(invitation: $0, name: place.name) }
        .placeDeleteConfirmation($pendingDelete) { dismiss() }
        .confirmationDialog("Invite by link?", isPresented: $confirmInvite, titleVisibility: .visible) {
            Button("Get invitation link") { Task { await prepareInvitation() } }
        } message: {
            Text("Anyone with the link can edit this place, including its spots, items and photos. Your other places and unplaced items aren't shared.")
        }
        .alert("Couldn't create invitation", isPresented: Binding(
            get: { invitationError != nil }, set: { if !$0 { invitationError = nil } }
        )) {
            Button("OK", role: .cancel) { invitationError = nil }
        } message: {
            Text(invitationError ?? "")
        }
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

    @MainActor
    private func prepareInvitation() async {
        guard !preparingInvite else { return }
        preparingInvite = true
        defer { preparingInvite = false }
        do {
            let share = try await sharing.makeShare(for: place)
            guard let url = share.url, let cloud = sharing.cloud else { throw SharingError.linkUnavailable }
            invitation = PlaceInvitation(share: share, url: url, cloud: cloud)
        } catch {
            invitationError = error.localizedDescription
        }
    }
}

struct PlaceEditorRoute: Identifiable {
    let id = UUID()
    let place: Place?
}

/// Add or edit a place: its name and other names the parser should accept.
struct PlaceEditorSheet: View {
    let place: Place?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var places: [Place]
    @State private var name = ""
    @State private var aliases = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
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
            .paperBackground()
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
                    aliases = place.aliases
                }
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
        if place == nil { target.emoji = PlaceEmoji.guess(trimmed) }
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
    @Environment(PlaceSharing.self) private var sharing
    @AppStorage("currentPlaceUID") private var currentPlaceUID = ""

    func body(content: Content) -> some View {
        content.confirmationDialog("Delete \(place?.name ?? "place")?",
                                   isPresented: Binding(get: { place != nil }, set: { if !$0 { place = nil } }),
                                   titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let place {
                    let id = place.uid
                    if place.uid.uuidString == currentPlaceUID { currentPlaceUID = "" }
                    // Items lose their place and spot and show up as Unplaced.
                    for item in place.itemList {
                        item.place = nil
                        item.spot = nil
                    }
                    context.delete(place)
                    if (try? context.save()) != nil { sharing.placeDeleted(id) }
                    onDeleted()
                }
                place = nil
            }
        } message: {
            let count = place?.itemList.count ?? 0
            Text(count == 0 ? "Any invitation link to this place will stop working after iCloud syncs." :
                    "\(count) \(count == 1 ? "item" : "items") will become unplaced. Any invitation link will stop working after iCloud syncs.")
        }
    }
}
