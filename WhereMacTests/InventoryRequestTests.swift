import SwiftData
import XCTest
@testable import WhereMac

final class InventoryRequestTests: XCTestCase {
    @MainActor
    func testCreateReadSearchMoveAndListLocations() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let home = Place(name: "Home")
        let studio = Place(name: "Studio")
        let closet = Spot(name: "Closet", place: home)
        [home, studio].forEach(context.insert)
        context.insert(closet)
        try context.save()

        let places = try request("list_places", container)["places"] as? [[String: Any]]
        XCTAssertEqual(places?.compactMap { $0["name"] as? String }, ["Home", "Studio"])
        let spots = try request("list_spots", container, ["placeId": home.uid.uuidString])["spots"] as? [[String: Any]]
        XCTAssertEqual(spots?.first?["id"] as? String, closet.uid.uuidString)
        let created = try XCTUnwrap(request("create_item", container, [
            "name": "  Blue Shirt  ", "category": "shirts", "notes": "Linen", "spotId": closet.uid.uuidString,
        ])["item"] as? [String: Any])
        let id = try XCTUnwrap(created["id"] as? String)
        XCTAssertEqual(created["name"] as? String, "Blue Shirt")
        XCTAssertEqual((created["place"] as? [String: Any])?["id"] as? String, home.uid.uuidString)
        XCTAssertEqual(try request("get_item", container, ["itemId": id])["version"] as? Int, 1)
        let results = try request("search_items", container, ["query": "LINEN"])["items"] as? [[String: Any]]
        XCTAssertEqual(results?.first?["id"] as? String, id)

        let moved = try XCTUnwrap(request("move_item", container, [
            "itemId": id, "placeId": studio.uid.uuidString,
        ])["item"] as? [String: Any])
        XCTAssertEqual((moved["place"] as? [String: Any])?["id"] as? String, studio.uid.uuidString)
        XCTAssertNil(moved["spot"])
        let stored = try request("get_item", container, ["itemId": id])["item"] as? [String: Any]
        XCTAssertEqual((stored?["place"] as? [String: Any])?["id"] as? String, studio.uid.uuidString)

        _ = try request("create_item", container, ["name": "Socks"])
        let page = try request("list_items", container, ["limit": 1])
        XCTAssertEqual(page["nextOffset"] as? Int, 1)
        let last = try request("list_items", container, ["limit": 1, "offset": 1])
        XCTAssertNil(last["nextOffset"])
        XCTAssertEqual((last["items"] as? [[String: Any]])?.first?["name"] as? String, "Socks")
    }

    @MainActor
    func testInvalidRequestsDoNotMutateInventory() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let home = Place(name: "Home")
        let studio = Place(name: "Studio")
        let closet = Spot(name: "Closet", place: home)
        context.insert(home)
        context.insert(studio)
        context.insert(closet)
        try context.save()

        let invalid = try request("create_item", container, [
            "name": "Shirt", "placeId": studio.uid.uuidString, "spotId": closet.uid.uuidString,
        ])
        XCTAssertEqual(code(invalid), "invalid_request")
        XCTAssertEqual(code(try request("create_item", container, ["name": "Shirt", "quantity": 0])), "invalid_request")
        XCTAssertEqual(code(try request("create_item", container, ["name": " "])), "invalid_request")
        XCTAssertEqual(code(try request("list_items", container, ["limit": 101])), "invalid_request")
        XCTAssertEqual(code(try request("get_item", container, ["itemId": UUID().uuidString])), "not_found")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Item>()), 0)
    }

    @MainActor
    func testLocalOnlyRequiresExplicitOptIn() throws {
        let container = try makeContainer()
        let input = #"{"version":1,"operation":"list_items","arguments":{}}"#
        let blocked = InventoryRequest.respond(to: input, storeMode: .localOnly) {
            XCTFail("Should not open the operation's context")
            throw InventoryRequest.Failure.unavailable
        }
        XCTAssertEqual(code(try parse(blocked)), "local_only")

        let allowed = InventoryRequest.respond(
            to: #"{"version":1,"operation":"list_items","arguments":{},"allowLocalOnly":true}"#,
            storeMode: .localOnly
        ) {
            InventoryRequest(context: ModelContext(container))
        }
        let response = try parse(allowed)
        XCTAssertEqual(response["store"] as? String, "local_only")
        XCTAssertEqual((response["items"] as? [[String: Any]])?.count, 0)
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(WhereSchema.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: config)
    }

    @MainActor
    private func request(
        _ operation: String, _ container: ModelContainer, _ args: [String: Any] = [:]
    ) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "operation": operation, "arguments": args])
        return try parse(InventoryRequest.respond(to: String(decoding: data, as: UTF8.self), storeMode: .cloudKit) {
            InventoryRequest(context: ModelContext(container))
        })
    }

    private func parse(_ response: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
    }

    private func code(_ response: [String: Any]) -> String? {
        (response["error"] as? [String: Any])?["code"] as? String
    }
}
