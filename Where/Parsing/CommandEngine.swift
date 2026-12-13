import Foundation
import SwiftData

/// Connects the parser to SwiftData: builds the snapshot the parser matches
/// against, runs the Apple Intelligence cascade, and applies confirmed changes.
@MainActor
final class CommandEngine {
    let context: ModelContext
    private(set) var items: [Item] = []
    private(set) var places: [Place] = []
    private(set) var spots: [Spot] = []
    var currentPlace: Place?

    init(context: ModelContext, currentPlaceUID: String) {
        self.context = context
        reload()
        currentPlace = places.first { $0.uid.uuidString == currentPlaceUID }
    }

    func reload() {
        items = (try? context.fetch(FetchDescriptor<Item>())) ?? []
        places = (try? context.fetch(FetchDescriptor<Place>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)]))) ?? []
        spots = (try? context.fetch(FetchDescriptor<Spot>())) ?? []
    }

    var index: ParserIndex {
        ParserIndex(
            items: items.map {
                .init(id: $0.uid, name: $0.name, category: $0.category, placeID: $0.place?.uid,
                      spotID: $0.spot?.uid, quantity: $0.quantity, missing: $0.missingCount)
            },
            places: places.map { .init(id: $0.uid, name: $0.name, aliases: $0.aliasList) },
            spots: spots.map { .init(id: $0.uid, name: $0.name, aliases: $0.aliasList, placeID: $0.place?.uid) },
            currentPlaceID: currentPlace?.uid
        )
    }

    func item(_ id: UUID) -> Item? { items.first { $0.uid == id } }
    func place(_ id: UUID?) -> Place? { id.flatMap { id in places.first { $0.uid == id } } }
    func spot(_ id: UUID?) -> Spot? { id.flatMap { id in spots.first { $0.uid == id } } }

    // MARK: Understanding

    /// The cascade: the baseline parser always runs (instant, any iPhone).
    /// When Apple Intelligence is on this device and the baseline wasn't sure,
    /// the on-device model gets a turn.
    func interpret(_ text: String, allowIntelligence: Bool) async -> WhereCommand {
        let parser = WhereParser(index: index)
        let baseline = parser.parse(text)
        guard allowIntelligence, IntelligenceSupport.isAvailable, Self.isUnsure(baseline) else { return baseline }
        if let better = await IntelligenceSupport.interpret(text, parser: parser) {
            return better
        }
        return baseline
    }

    static func isUnsure(_ command: WhereCommand) -> Bool {
        switch command {
        case .unknown: true
        case let .find(_, items, category): items.isEmpty && category == nil
        case let .place(p): p.destination.placeID == nil && p.destination.spotID == nil && !p.destination.needsCurrentPlace
        default: false
        }
    }

    // MARK: Applying

    /// Files a placement. Returns the items it touched.
    @discardableResult
    func apply(_ placement: Placement, chosenItem: UUID? = nil) -> [Item] {
        let (place, spot) = materialize(placement.destination)
        var touched: [Item] = []

        switch placement.item {
        case let .existing(id, _):
            guard let existing = self.item(chosenItem ?? id) else { break }
            if let q = placement.quantity, existing.isBundle, q < existing.quantity, existing.place?.uid != place?.uid {
                // "2 pairs of black socks are at grandparents": split the bundle.
                existing.setQuantity(existing.quantity - q)
                let moved = Item(name: existing.name, category: existing.category, quantity: q, place: place, spot: spot)
                moved.photoData = existing.photoData
                moved.thumbnailData = existing.thumbnailData
                context.insert(moved)
                touched = [moved]
            } else {
                if let q = placement.quantity, q > existing.quantity { existing.setQuantity(q) }
                existing.move(to: place, spot: spot)
                touched = [existing]
            }
        case let .new(name, category):
            let created = Item(name: name, category: category, quantity: placement.quantity ?? 1, place: place, spot: spot)
            context.insert(created)
            touched = [created]
        case let .category(category):
            for item in items where item.category == category {
                item.move(to: place, spot: spot)
                touched.append(item)
            }
        }
        save()
        return touched
    }

    func markMissing(_ target: ItemTarget, count: Int?) -> [Item] {
        let targets = resolve(target)
        for item in targets { item.markMissing(item.isBundle ? count : nil) }
        save()
        return targets
    }

    func markFound(_ target: ItemTarget, count: Int?) -> [Item] {
        let targets = resolve(target)
        for item in targets { item.markFound(item.isBundle ? count : nil) }
        save()
        return targets
    }

    func delete(_ target: ItemTarget) {
        for item in resolve(target) { context.delete(item) }
        save()
    }

    func resolve(_ target: ItemTarget) -> [Item] {
        switch target {
        case let .existing(id, _): item(id).map { [$0] } ?? []
        case let .category(category): items.filter { $0.category == category }
        case .new: []
        }
    }

    /// Turns a destination into real records, creating new places/spots as needed.
    func materialize(_ d: Destination) -> (Place?, Spot?) {
        var place = self.place(d.placeID)
        var spot = self.spot(d.spotID)
        if spot != nil, place == nil { place = spot?.place }
        if place == nil, let name = d.newPlaceName {
            let created = Place(name: name, emoji: PlaceEmoji.guess(name), sortIndex: places.count)
            context.insert(created)
            places.append(created)
            place = created
        }
        if place == nil, d.needsCurrentPlace { place = currentPlace }
        if spot == nil, let name = d.newSpotName {
            if let place {
                let created = Spot(name: name, place: place, sortIndex: place.sortedSpots.count)
                context.insert(created)
                spots.append(created)
                spot = created
            } else {
                // A spot with nowhere to live becomes a place of its own.
                let created = Place(name: name, emoji: PlaceEmoji.guess(name), sortIndex: places.count)
                context.insert(created)
                places.append(created)
                place = created
            }
        }
        return (place, spot)
    }

    func save() {
        try? context.save()
        reload()
    }
}

enum PlaceEmoji {
    static func guess(_ name: String) -> String {
        let n = name.lowercased()
        let table: [(String, String)] = [
            ("grand", "👵"), ("mom", "👩"), ("dad", "👨"), ("parent", "🏡"), ("home", "🏠"), ("house", "🏠"),
            ("apartment", "🏢"), ("apt", "🏢"), ("office", "🏢"), ("work", "💼"), ("car", "🚗"), ("storage", "📦"),
            ("gym", "🏋️"), ("lake", "🏞️"), ("beach", "🏖️"), ("cabin", "🛖"), ("dorm", "🎓"), ("school", "🎓"),
            ("suitcase", "🧳"), ("luggage", "🧳"), ("laundry", "🧺"), ("cleaner", "🧼"), ("tailor", "🪡"),
            ("friend", "🫂"), ("garage", "🚪"), ("boat", "⛵️"),
        ]
        return table.first { n.contains($0.0) }?.1 ?? "📍"
    }
}
