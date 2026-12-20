import Foundation
import SwiftData

struct SharedPlaceSnapshot: Codable, Equatable {
    let id: UUID
    var name: String
    var emoji: String
    var aliases: String
    var sortIndex: Int
    var createdAt: Date
    var spots: [SpotData]
    var items: [ItemData]

    struct SpotData: Codable, Equatable, Identifiable {
        let id: UUID
        var name: String
        var aliases: String
        var sortIndex: Int
        var createdAt: Date
    }

    struct ItemData: Codable, Equatable, Identifiable {
        let id: UUID
        var name: String
        var category: String
        var quantity: Int
        var missingCount: Int
        var missingSince: Date?
        var notes: String
        var photo: Data?
        var thumbnail: Data?
        var spotID: UUID?
        var createdAt: Date
        var updatedAt: Date
        var movedAt: Date
    }

    init(_ place: Place) {
        id = place.uid
        name = place.name
        emoji = place.emoji
        aliases = place.aliases
        sortIndex = place.sortIndex
        createdAt = place.createdAt
        spots = (place.spots ?? []).map {
            SpotData(id: $0.uid, name: $0.name, aliases: $0.aliases, sortIndex: $0.sortIndex, createdAt: $0.createdAt)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        let spotIDs = Set(spots.map(\.id))
        items = place.itemList.map {
            ItemData(id: $0.uid, name: $0.name, category: $0.categoryRaw, quantity: $0.quantity,
                     missingCount: $0.missingCount, missingSince: $0.missingSince, notes: $0.notes,
                     photo: $0.photoData, thumbnail: $0.thumbnailData, spotID: $0.spot?.uid.flatMapIfContained(in: spotIDs),
                     createdAt: $0.createdAt, updatedAt: $0.updatedAt, movedAt: $0.movedAt)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    func validate(placeID: UUID) throws {
        let spotIDs = Set(spots.map(\.id))
        guard id == placeID, spotIDs.count == spots.count, Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ item in
                  (1...Int(Int32.max)).contains(item.quantity) && (0...item.quantity).contains(item.missingCount)
                      && (item.spotID.map(spotIDs.contains) ?? true)
              }) else { throw SharingError.invalidPlace }
    }

    // Reconcile changes against the last common copy. On same-field conflicts the
    // server wins; a removal wins over a concurrent edit to the removed record.
    func merging(local: Self, remote: Self) -> Self {
        var result = remote
        result.name = resolve(name, local.name, remote.name)
        result.emoji = resolve(emoji, local.emoji, remote.emoji)
        result.aliases = resolve(aliases, local.aliases, remote.aliases)
        result.sortIndex = resolve(sortIndex, local.sortIndex, remote.sortIndex)
        result.spots = mergeRecords(spots, local.spots, remote.spots) { base, local, remote in
            var spot = remote
            spot.name = resolve(base.name, local.name, remote.name)
            spot.aliases = resolve(base.aliases, local.aliases, remote.aliases)
            spot.sortIndex = resolve(base.sortIndex, local.sortIndex, remote.sortIndex)
            return spot
        }
        result.items = mergeRecords(items, local.items, remote.items) { base, local, remote in
            var item = remote
            item.name = resolve(base.name, local.name, remote.name)
            item.category = resolve(base.category, local.category, remote.category)
            item.quantity = resolve(base.quantity, local.quantity, remote.quantity)
            item.missingCount = min(item.quantity, resolve(base.missingCount, local.missingCount, remote.missingCount))
            item.missingSince = item.missingCount == 0 ? nil : resolve(base.missingSince, local.missingSince, remote.missingSince)
            item.notes = resolve(base.notes, local.notes, remote.notes)
            if base.photo == remote.photo && base.thumbnail == remote.thumbnail {
                item.photo = local.photo
                item.thumbnail = local.thumbnail
            }
            item.spotID = resolve(base.spotID, local.spotID, remote.spotID)
            item.updatedAt = max(local.updatedAt, remote.updatedAt)
            item.movedAt = max(local.movedAt, remote.movedAt)
            return item
        }
        let spotIDs = Set(result.spots.map(\.id))
        for i in result.items.indices {
            result.items[i].spotID = result.items[i].spotID?.flatMapIfContained(in: spotIDs)
        }
        return result
    }

    @discardableResult
    func apply(to context: ModelContext, existing: Place?) throws -> Place {
        try validate(placeID: existing?.uid ?? id)
        let oldSpotIDs = Set((existing?.spots ?? []).map(\.uid))
        let oldItemIDs = Set((existing?.itemList ?? []).map(\.uid))
        let newSpotIDs = Set(spots.map(\.id)).subtracting(oldSpotIDs)
        let newItemIDs = Set(items.map(\.id)).subtracting(oldItemIDs)
        let places = try context.fetch(FetchDescriptor<Place>())
        let allSpots = newSpotIDs.isEmpty ? [] : try context.fetch(FetchDescriptor<Spot>())
        let allItems = newItemIDs.isEmpty ? [] : try context.fetch(FetchDescriptor<Item>())
        guard !places.contains(where: { $0.uid == id && $0 !== existing }),
              !allSpots.contains(where: { newSpotIDs.contains($0.uid) }),
              !allItems.contains(where: { newItemIDs.contains($0.uid) }) else { throw SharingError.invalidPlace }

        let place = existing ?? Place(name: name)
        if existing == nil { place.uid = id; context.insert(place) }
        let oldSpots = place.spots ?? []
        let oldItems = place.itemList
        place.name = name
        place.emoji = emoji
        place.aliases = aliases
        place.sortIndex = sortIndex
        place.createdAt = createdAt

        var spotByID: [UUID: Spot] = [:]
        for data in spots {
            let spot: Spot
            if let current = oldSpots.first(where: { $0.uid == data.id }) {
                spot = current
            } else {
                spot = Spot(name: data.name, place: place)
                spot.uid = data.id
                context.insert(spot)
            }
            spot.name = data.name
            spot.aliases = data.aliases
            spot.sortIndex = data.sortIndex
            spot.createdAt = data.createdAt
            spotByID[data.id] = spot
        }
        for data in items {
            let item: Item
            if let current = oldItems.first(where: { $0.uid == data.id }) {
                item = current
            } else {
                item = Item(name: data.name, category: .otherClothing, place: place)
                item.uid = data.id
                context.insert(item)
            }
            item.name = data.name
            item.categoryRaw = data.category
            item.quantity = data.quantity
            item.missingCount = data.missingCount
            item.missingSince = data.missingSince
            item.notes = data.notes
            item.photoData = data.photo
            item.thumbnailData = data.thumbnail
            item.spot = data.spotID.flatMap { spotByID[$0] }
            item.createdAt = data.createdAt
            item.updatedAt = data.updatedAt
            item.movedAt = data.movedAt
        }
        let itemIDs = Set(items.map(\.id))
        for item in oldItems where !itemIDs.contains(item.uid) { context.delete(item) }
        for spot in oldSpots where spotByID[spot.uid] == nil { context.delete(spot) }
        try context.save()
        return place
    }
}

private func resolve<T: Equatable>(_ base: T, _ local: T, _ remote: T) -> T {
    remote == base ? local : remote
}

private func mergeRecords<T: Identifiable & Equatable>(
    _ base: [T], _ local: [T], _ remote: [T], merge: (T, T, T) -> T
) -> [T] where T.ID == UUID {
    let baseByID = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return Set(localByID.keys).union(remoteByID.keys).sorted { $0.uuidString < $1.uuidString }.compactMap { id in
        let local = localByID[id], remote = remoteByID[id]
        guard let base = baseByID[id] else { return remote ?? local }
        guard let local, let remote else { return nil }
        return merge(base, local, remote)
    }
}

private extension UUID {
    func flatMapIfContained(in ids: Set<UUID>) -> UUID? { ids.contains(self) ? self : nil }
}
