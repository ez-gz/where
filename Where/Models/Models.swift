import Foundation
import SwiftData

// CloudKit-backed SwiftData rules, followed throughout:
// - every stored property has a default value or is optional
// - every relationship is optional and has an inverse
// - no @Attribute(.unique)
// Each model carries a stable `uid` so other surfaces (a later MCP / agent API,
// ZOS export) can refer to records without depending on SwiftData identifiers.

@Model
final class Place {
    var uid: UUID = UUID()
    var name: String = ""
    /// Extra names the parser should accept, comma separated ("grandma's, nana").
    var aliases: String = ""
    var emoji: String = "📍"
    var sortIndex: Int = 0
    var createdAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \Spot.place)
    var spots: [Spot]? = []

    @Relationship(deleteRule: .nullify, inverse: \Item.place)
    var items: [Item]? = []

    init(name: String, emoji: String = "📍", aliases: String = "", sortIndex: Int = 0) {
        self.name = name
        self.emoji = emoji
        self.aliases = aliases
        self.sortIndex = sortIndex
    }

    var sortedSpots: [Spot] {
        (spots ?? []).sorted { $0.sortIndex == $1.sortIndex ? $0.name < $1.name : $0.sortIndex < $1.sortIndex }
    }

    var itemList: [Item] { items ?? [] }

    var aliasList: [String] {
        aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var itemCount: Int { itemList.reduce(0) { $0 + max($1.quantity, 1) } }
}

@Model
final class Spot {
    var uid: UUID = UUID()
    var name: String = ""
    var aliases: String = ""
    var sortIndex: Int = 0
    var createdAt: Date = Date()

    var place: Place?

    @Relationship(deleteRule: .nullify, inverse: \Item.spot)
    var items: [Item]? = []

    init(name: String, place: Place?, aliases: String = "", sortIndex: Int = 0) {
        self.name = name
        self.place = place
        self.aliases = aliases
        self.sortIndex = sortIndex
    }

    var itemList: [Item] { items ?? [] }

    var aliasList: [String] {
        aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

@Model
final class Item {
    var uid: UUID = UUID()
    var name: String = ""
    var categoryRaw: String = ItemCategory.otherClothing.rawValue
    /// How many you own. 1 for a single piece; more for a bundle of small
    /// things you track together ("black socks, 6 pairs").
    var quantity: Int = 1
    /// How many of `quantity` are missing right now. A single item that's gone
    /// has missingCount 1. A bundle can be partly missing (4 here, 2 missing).
    var missingCount: Int = 0
    var missingSince: Date?
    var notes: String = ""

    @Attribute(.externalStorage) var photoData: Data?
    @Attribute(.externalStorage) var thumbnailData: Data?

    var place: Place?
    var spot: Spot?

    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var movedAt: Date = Date()

    init(name: String, category: ItemCategory, quantity: Int = 1, place: Place? = nil, spot: Spot? = nil) {
        self.name = name
        self.categoryRaw = category.rawValue
        self.quantity = quantity
        self.place = place
        self.spot = spot
    }

    var category: ItemCategory {
        get { ItemCategory(rawValue: categoryRaw) ?? .otherClothing }
        set { categoryRaw = newValue.rawValue; updatedAt = Date() }
    }

    var locationText: String {
        switch (place, spot) {
        case let (p?, s?): "\(p.name) · \(s.name)"
        case let (p?, nil): p.name
        case let (nil, s?): s.name
        default: "Unplaced"
        }
    }

    var hasLocation: Bool { place != nil || spot != nil }

    var isBundle: Bool { quantity > 1 }
    var presentCount: Int { max(quantity - missingCount, 0) }
    var isMissing: Bool { missingCount > 0 }
    var isFullyMissing: Bool { missingCount >= quantity }

    /// "6 pairs" / "4 of 6 here" / "" for a single piece.
    var countText: String {
        guard isBundle else { return "" }
        return isMissing ? "\(presentCount) of \(quantity) here" : "\(quantity)"
    }

    /// One current location; moving replaces it. Anything you move is
    /// evidently not missing any more.
    func move(to place: Place?, spot: Spot?) {
        let changed = self.place?.uid != place?.uid || self.spot?.uid != spot?.uid
        self.place = place ?? spot?.place
        self.spot = spot
        if changed { movedAt = Date() }
        if !isBundle { setMissing(0) }
        updatedAt = Date()
    }

    /// Marks `count` more as missing (nil = all of them).
    func markMissing(_ count: Int? = nil) {
        setMissing(min(quantity, missingCount + (count ?? quantity)))
    }

    /// Marks `count` as found again (nil = all of them).
    func markFound(_ count: Int? = nil) {
        setMissing(max(0, missingCount - (count ?? missingCount)))
    }

    func setMissing(_ value: Int) {
        let clamped = min(max(value, 0), quantity)
        if clamped > 0, missingCount == 0 { missingSince = Date() }
        if clamped == 0 { missingSince = nil }
        missingCount = clamped
        updatedAt = Date()
    }

    /// Changes how many you own, keeping missing ≤ owned.
    func setQuantity(_ value: Int) {
        quantity = max(value, 1)
        if missingCount > quantity { missingCount = quantity }
        updatedAt = Date()
    }

    /// Writes off missing pieces of a bundle for good ("they're gone").
    /// Returns true when nothing is left and the item should be deleted.
    func removeMissing() -> Bool {
        let remaining = quantity - missingCount
        guard remaining > 0 else { return true }
        quantity = remaining
        setMissing(0)
        return false
    }
}

enum WhereSchema {
    static let models: [any PersistentModel.Type] = [Place.self, Spot.self, Item.self]
}
