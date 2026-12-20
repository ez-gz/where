import SwiftData
import XCTest
@testable import Where

final class SharedPlaceSnapshotTests: XCTestCase {
    @MainActor
    func testSnapshotCopiesOnlyTheSelectedPlacesGraph() throws {
        let source = try makeContainer()
        let context = source.mainContext
        let home = Place(name: "Home")
        let office = Place(name: "Office")
        context.insert(home)
        context.insert(office)
        let closet = Spot(name: "Closet", place: home)
        context.insert(closet)
        let coat = Item(name: "Coat", category: .outerwear, place: home, spot: closet)
        coat.photoData = Data([1, 2, 3])
        context.insert(coat)
        context.insert(Item(name: "Monitor", category: .otherClothing, place: office))
        context.insert(Item(name: "Cable", category: .otherClothing))
        try context.save()

        let snapshot = SharedPlaceSnapshot(home)
        XCTAssertEqual(snapshot.spots.map(\.id), [closet.uid])
        XCTAssertEqual(snapshot.items.map(\.id), [coat.uid])
        let encoded = try PropertyListEncoder().encode(snapshot)
        let decoded = try PropertyListDecoder().decode(SharedPlaceSnapshot.self, from: encoded)
        try decoded.validate(placeID: home.uid)
        let destination = try makeContainer()
        let imported = try decoded.apply(to: destination.mainContext, existing: nil)
        XCTAssertEqual(SharedPlaceSnapshot(imported), snapshot)
        XCTAssertEqual(imported.itemList.first?.spot?.uid, closet.uid)
    }

    @MainActor
    func testMergeCombinesIndependentEditsKeepsServerConflictAndUnlinksDeletedSpot() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let place = Place(name: "Home")
        context.insert(place)
        let spot = Spot(name: "Closet", place: place)
        context.insert(spot)
        let coat = Item(name: "Coat", category: .outerwear, place: place, spot: spot)
        context.insert(coat)
        try context.save()
        let baseline = SharedPlaceSnapshot(place)

        var local = baseline
        local.name = "My place"
        local.items[0].notes = "For winter"
        local.spots[0].name = "Hall closet"
        var remote = baseline
        remote.name = "Our place"
        remote.items[0].quantity = 2
        remote.spots = []
        remote.items[0].spotID = nil
        let merged = baseline.merging(local: local, remote: remote)
        XCTAssertEqual(merged.name, "Our place")
        XCTAssertEqual(merged.items.first?.notes, "For winter")
        XCTAssertEqual(merged.items.first?.quantity, 2)
        XCTAssertNil(merged.items.first?.spotID)
        XCTAssertTrue(merged.spots.isEmpty)
        try merged.validate(placeID: place.uid)
        try merged.apply(to: context, existing: place)
        XCTAssertEqual(SharedPlaceSnapshot(place), merged)
    }

    @MainActor
    func testItemEditorPreservesFieldsSyncedWhileEditing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let place = Place(name: "Home")
        context.insert(place)
        let spot = Spot(name: "Closet", place: place)
        context.insert(spot)
        let item = Item(name: "Coat", category: .outerwear, place: place, spot: spot)
        context.insert(item)
        try context.save()
        let initial = ItemDraft(item: item)
        var draft = initial
        draft.notes = "For winter"

        item.name = "Raincoat"
        item.move(to: place, spot: nil)
        item.setQuantity(2)
        item.setMissing(1)
        let engine = CommandEngine(context: context, currentPlaceUID: "")
        draft.apply(to: item, changesSince: initial, using: engine)

        XCTAssertEqual(item.name, "Raincoat")
        XCTAssertEqual(item.notes, "For winter")
        XCTAssertEqual(item.quantity, 2)
        XCTAssertEqual(item.missingCount, 1)
        XCTAssertNil(item.spot)
    }

    @MainActor
    func testRejectsUnsafeQuantityBeforeApplyingSnapshot() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let place = Place(name: "Home")
        context.insert(place)
        let item = Item(name: "Coat", category: .outerwear, quantity: 2, place: place)
        context.insert(item)
        try context.save()
        var snapshot = SharedPlaceSnapshot(place)

        snapshot.items[0].quantity = Int(Int32.max)
        XCTAssertNoThrow(try snapshot.validate(placeID: place.uid))
        snapshot.items[0].quantity += 1
        XCTAssertThrowsError(try snapshot.validate(placeID: place.uid))
        XCTAssertThrowsError(try snapshot.apply(to: context, existing: place))
        XCTAssertEqual(item.quantity, 2)
    }

    @MainActor
    func testRejectsCrossPlaceRecordIDsBeforeMutatingPersonalData() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let home = Place(name: "Home")
        let office = Place(name: "Office")
        context.insert(home)
        context.insert(office)
        let personal = Item(name: "Personal", category: .otherClothing, place: office)
        context.insert(personal)
        try context.save()
        var snapshot = SharedPlaceSnapshot(home)
        snapshot.items = SharedPlaceSnapshot(office).items
        XCTAssertThrowsError(try snapshot.validate(placeID: office.uid))
        XCTAssertThrowsError(try snapshot.apply(to: context, existing: home))
        XCTAssertTrue(home.itemList.isEmpty)
        XCTAssertEqual(personal.place?.uid, office.uid)
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(WhereSchema.models)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: configuration)
    }
}
