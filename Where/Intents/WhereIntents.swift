import AppIntents
import SwiftData
import SwiftUI

// Siri, Shortcuts and Spotlight. Everything runs on device against the same
// SwiftData store; no Apple Intelligence needed.

// MARK: - Entities

struct ItemEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Item"
    static let defaultQuery = ItemEntityQuery()

    var id: UUID
    var name: String
    var location: String
    var emoji: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(emoji) \(location)")
    }

    init(_ item: Item) {
        id = item.uid
        name = item.name
        location = item.locationText
        emoji = item.category.emoji
    }
}

struct ItemEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ItemEntity] {
        allItems().filter { identifiers.contains($0.uid) }.map(ItemEntity.init)
    }

    /// Fuzzy, so "trench" finds "Burberry trench coat".
    @MainActor
    func entities(matching string: String) async throws -> [ItemEntity] {
        let stems = TextKit.contentStems(string)
        return allItems()
            .map { ($0, TextKit.phraseScore(query: stems, candidate: TextKit.contentStems($0.name))) }
            .filter { $0.1 >= WhereParser.findThreshold }
            .sorted { $0.1 > $1.1 }
            .map { ItemEntity($0.0) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ItemEntity] {
        allItems().sorted { $0.movedAt > $1.movedAt }.prefix(50).map(ItemEntity.init)
    }

    @MainActor
    private func allItems() -> [Item] {
        (try? WhereStore.sharedContainer().mainContext.fetch(FetchDescriptor<Item>())) ?? []
    }
}

struct PlaceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
    static let defaultQuery = PlaceEntityQuery()

    var id: UUID
    var name: String
    var emoji: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(emoji) \(name)")
    }

    init(_ place: Place) {
        id = place.uid
        name = place.name
        emoji = place.emoji
    }
}

struct PlaceEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [PlaceEntity] {
        allPlaces().filter { identifiers.contains($0.uid) }.map(PlaceEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [PlaceEntity] {
        let places = allPlaces()
        let index = ParserIndex(places: places.map { .init(id: $0.uid, name: $0.name, aliases: $0.aliasList) })
        let destination = WhereParser(index: index).resolveDestination(TextKit.words(string)).destination
        return places.filter { $0.uid == destination.placeID }.map(PlaceEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [PlaceEntity] {
        allPlaces().map(PlaceEntity.init)
    }

    @MainActor
    private func allPlaces() -> [Place] {
        let descriptor = FetchDescriptor<Place>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)])
        return (try? WhereStore.sharedContainer().mainContext.fetch(descriptor)) ?? []
    }
}

// MARK: - Find

struct FindItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Find an item"
    static let description = IntentDescription("Tells you where one of your things is.")

    @Parameter(title: "Item")
    var item: ItemEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Where is \(\.$item)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let context = WhereStore.sharedContainer().mainContext
        let id = item.id
        guard let found = try context.fetch(FetchDescriptor<Item>(predicate: #Predicate<Item> { $0.uid == id })).first else {
            return .result(dialog: "I couldn't find that item any more.", view: EmptyView().eraseToAny())
        }
        return .result(dialog: IntentDialog(stringLiteral: Self.sentence(for: found)), view: ItemSnippet(item: found).eraseToAny())
    }

    static func sentence(for item: Item) -> String {
        if item.isFullyMissing { return "\(item.name) is marked missing. It was last at \(item.locationText)." }
        switch (item.place, item.spot) {
        case let (place?, spot?): return "\(item.name) is at \(place.name), in the \(spot.name.lowercased())."
        case let (place?, nil): return "\(item.name) is at \(place.name)."
        default: return "\(item.name) doesn't have a place yet."
        }
    }
}

// MARK: - Move

struct MoveItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Move an item"
    static let description = IntentDescription("Records that one of your things is now somewhere else.")

    @Parameter(title: "Item")
    var item: ItemEntity

    @Parameter(title: "Place")
    var place: PlaceEntity

    @Parameter(title: "Spot", description: "Optional, like hall closet. Made if it doesn't exist yet.")
    var spot: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Move \(\.$item) to \(\.$place)") {
            \.$spot
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let context = WhereStore.sharedContainer().mainContext
        let engine = CommandEngine(context: context, currentPlaceUID: "")
        guard let target = engine.item(item.id), let destinationPlace = engine.place(place.id) else {
            return .result(dialog: "I couldn't find that any more.", view: EmptyView().eraseToAny())
        }
        var destination = Destination(placeID: destinationPlace.uid)
        if let spot, !spot.trimmingCharacters(in: .whitespaces).isEmpty {
            let index = ParserIndex(spots: destinationPlace.sortedSpots.map { .init(id: $0.uid, name: $0.name, aliases: $0.aliasList, placeID: destinationPlace.uid) })
            let resolved = WhereParser(index: index).resolveDestination(TextKit.words(spot)).destination
            if let spotID = resolved.spotID {
                destination.spotID = spotID
            } else {
                destination.newSpotName = TextKit.sentenceCase(TextKit.words(spot))
            }
        }
        let (newPlace, newSpot) = engine.materialize(destination)
        target.move(to: newPlace, spot: newSpot)
        engine.save()
        WhereShortcuts.updateAppShortcutParameters()
        return .result(dialog: IntentDialog(stringLiteral: "Got it. \(FindItemIntent.sentence(for: target))"), view: ItemSnippet(item: target).eraseToAny())
    }
}

// MARK: - Shortcuts

struct WhereShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: FindItemIntent(),
            phrases: [
                "Where's my \(\.$item) in \(.applicationName)",
                "Where is my \(\.$item) in \(.applicationName)",
                "Find my \(\.$item) in \(.applicationName)",
                "Find something in \(.applicationName)",
            ],
            shortTitle: "Find item",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: MoveItemIntent(),
            phrases: [
                "Move my \(\.$item) in \(.applicationName)",
                "I moved my \(\.$item) in \(.applicationName)",
                "Move something in \(.applicationName)",
            ],
            shortTitle: "Move item",
            systemImageName: "arrow.right.circle"
        )
    }
}

// MARK: - Snippet

struct ItemSnippet: View {
    let item: Item

    var body: some View {
        HStack(spacing: 14) {
            ItemThumb(item: item, size: 72, useFullPhoto: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.headline)
                if let place = item.place {
                    Text("\(place.emoji) \(place.name)").font(.title3.weight(.bold))
                }
                if let spot = item.spot {
                    Text(spot.name).font(.subheadline).foregroundStyle(.secondary)
                }
                if item.isMissing {
                    Text(item.isBundle ? "\(item.missingCount) missing" : "Missing").font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
    }
}

extension View {
    func eraseToAny() -> AnyView { AnyView(self) }
}
