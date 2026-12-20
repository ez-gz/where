import Foundation
import SwiftData

@MainActor
struct InventoryRequest {
    let context: ModelContext

    enum Failure: Error {
        case invalid(String), notFound(String), unavailable, localOnly
    }

    private struct Request: Decodable {
        enum Operation: String, Decodable {
            case listItems = "list_items", searchItems = "search_items", getItem = "get_item"
            case createItem = "create_item", moveItem = "move_item"
            case listPlaces = "list_places", listSpots = "list_spots"
        }

        let version: Int
        let operation: Operation
        let allowLocalOnly: Bool?
        let arguments: Arguments
    }

    private struct Arguments: Decodable {
        let itemId: UUID?
        let placeId: UUID?
        let spotId: UUID?
        let name: String?
        let query: String?
        let category: String?
        let quantity: Int?
        let notes: String?
        let limit: Int?
        let offset: Int?
    }

    private struct Response: Encodable {
        let version = 1
        let store: String
        var item: ItemResult?
        var items: [ItemResult]?
        var places: [Location]?
        var spots: [Location]?
        var nextOffset: Int?
        var error: Problem?
    }

    private struct Problem: Encodable {
        let code: String
        let message: String
    }

    private struct Location: Encodable {
        let id: UUID
        let name: String
        var placeId: UUID?
    }

    private struct ItemResult: Encodable {
        let id: UUID
        let name: String
        let category: String
        let quantity: Int
        let missingCount: Int
        let notes: String
        let place: Location?
        let spot: Location?

        init(_ item: Item) {
            id = item.uid
            name = item.name
            category = item.category.rawValue
            quantity = item.quantity
            missingCount = item.missingCount
            notes = item.notes
            place = item.place.map { Location(id: $0.uid, name: $0.name) }
            spot = item.spot.map { Location(id: $0.uid, name: $0.name, placeId: $0.place?.uid) }
        }
    }

    static func respond(
        to input: String,
        storeMode: WhereMacStore.Mode,
        service: () throws -> InventoryRequest
    ) -> String {
        var response = Response(store: storeMode.rawValue)
        do {
            let request = try JSONDecoder().decode(Request.self, from: Data(input.utf8))
            guard request.version == 1 else { throw Failure.invalid("Unsupported request version.") }
            guard storeMode != .localOnly || request.allowLocalOnly == true else { throw Failure.localOnly }
            try service().execute(request, response: &response)
        } catch Failure.invalid(let message) {
            response.error = Problem(code: "invalid_request", message: message)
        } catch Failure.notFound(let message) {
            response.error = Problem(code: "not_found", message: message)
        } catch Failure.unavailable {
            response.error = Problem(code: "store_unavailable", message: "The Where store could not open.")
        } catch Failure.localOnly {
            response.error = Problem(code: "local_only", message: "Where is using an unsynced local-only store. Check signing and iCloud, then quit and reopen WhereMac.")
        } catch is DecodingError {
            response.error = Problem(code: "invalid_request", message: "Malformed request, unsupported operation, or invalid argument type.")
        } catch {
            response.error = Problem(code: "store_error", message: "Where could not read or save the inventory.")
        }
        guard let data = try? JSONEncoder().encode(response) else {
            return #"{"version":1,"error":{"code":"encoding_error","message":"Could not encode the result."}}"#
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func execute(_ request: Request, response: inout Response) throws {
        let args = request.arguments
        switch request.operation {
        case .listItems, .searchItems:
            let query = request.operation == .searchItems ? try requiredText(args.query, field: "query") : nil
            let (limit, offset) = try pagination(args)
            if let placeId = args.placeId { _ = try place(placeId) }
            let items = try context.fetch(FetchDescriptor<Item>(sortBy: [SortDescriptor(\.name), SortDescriptor(\.uid)]))
                .lazy.filter { item in
                    if let placeId = args.placeId, item.place?.uid != placeId { return false }
                    guard let query else { return true }
                    return item.name.localizedStandardContains(query) || item.notes.localizedStandardContains(query)
                }
            let page = Array(items.dropFirst(offset).prefix(limit + 1))
            response.items = page.prefix(limit).map(ItemResult.init)
            if page.count > limit { response.nextOffset = offset + limit }
        case .getItem:
            response.item = ItemResult(try item(args.itemId))
        case .createItem:
            let name = try requiredText(args.name, field: "name")
            let category: ItemCategory
            if let raw = args.category {
                guard let parsed = ItemCategory(rawValue: raw) else {
                    throw Failure.invalid("Unknown category. Use a valid Where category or omit it.")
                }
                category = parsed
            } else {
                category = .otherClothing
            }
            let quantity = args.quantity ?? 1
            guard quantity >= 1 else { throw Failure.invalid("quantity must be at least 1.") }
            let (place, spot) = try destination(args)
            let created = Item(name: name, category: category, quantity: quantity, place: place, spot: spot)
            created.notes = args.notes ?? ""
            context.insert(created)
            try context.save()
            response.item = ItemResult(created)
        case .moveItem:
            let target = try item(args.itemId)
            guard args.placeId != nil || args.spotId != nil else {
                throw Failure.invalid("Provide a placeId or spotId.")
            }
            let (place, spot) = try destination(args)
            target.move(to: place, spot: spot)
            try context.save()
            response.item = ItemResult(target)
        case .listPlaces:
            let places = try context.fetch(FetchDescriptor<Place>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.name), SortDescriptor(\.uid)]))
            response.places = places.map { Location(id: $0.uid, name: $0.name) }
        case .listSpots:
            if let placeId = args.placeId { _ = try place(placeId) }
            let spots = try context.fetch(FetchDescriptor<Spot>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.name), SortDescriptor(\.uid)]))
            response.spots = spots.filter { args.placeId == nil || $0.place?.uid == args.placeId }
                .map { Location(id: $0.uid, name: $0.name, placeId: $0.place?.uid) }
        }
    }

    private func pagination(_ args: Arguments) throws -> (Int, Int) {
        let limit = args.limit ?? 50
        let offset = args.offset ?? 0
        guard (1...100).contains(limit), offset >= 0, offset <= Int.max - 100 else {
            throw Failure.invalid("limit must be 1 to 100 and offset must be a nonnegative row offset.")
        }
        return (limit, offset)
    }

    private func requiredText(_ value: String?, field: String) throws -> String {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw Failure.invalid("\(field) must not be empty.")
        }
        return text
    }

    private func item(_ id: UUID?) throws -> Item {
        guard let id else { throw Failure.invalid("itemId is required.") }
        let descriptor = FetchDescriptor<Item>(predicate: #Predicate { $0.uid == id })
        guard let item = try context.fetch(descriptor).first else { throw Failure.notFound("Item not found.") }
        return item
    }

    private func place(_ id: UUID) throws -> Place {
        let descriptor = FetchDescriptor<Place>(predicate: #Predicate { $0.uid == id })
        guard let place = try context.fetch(descriptor).first else { throw Failure.notFound("Place not found.") }
        return place
    }

    private func destination(_ args: Arguments) throws -> (Place?, Spot?) {
        let selectedPlace = try args.placeId.map(place)
        guard let id = args.spotId else { return (selectedPlace, nil) }
        let descriptor = FetchDescriptor<Spot>(predicate: #Predicate { $0.uid == id })
        guard let spot = try context.fetch(descriptor).first else { throw Failure.notFound("Spot not found.") }
        guard let parent = spot.place, selectedPlace == nil || selectedPlace?.uid == parent.uid else {
            throw Failure.invalid("The spot must belong to the destination place.")
        }
        return (parent, spot)
    }
}
