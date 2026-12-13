import XCTest
import SwiftData
@testable import Where

final class TextKitTests: XCTestCase {
    func testNormalizeHandlesPossessivesAndContractions() {
        XCTAssertEqual(TextKit.normalize("Where's my Burberry jacket?"), "where is my burberry jacket")
        XCTAssertEqual(TextKit.normalize("at my grandparents'"), "at my grandparents")
        XCTAssertEqual(TextKit.normalize("Grandma’s house"), "grandma house")
        XCTAssertEqual(TextKit.normalize("blue T-shirt"), "blue tshirt")
    }

    func testStemIsConsistent() {
        XCTAssertEqual(TextKit.stem("socks"), "sock")
        XCTAssertEqual(TextKit.stem("hoodies"), "hoodie")
        XCTAssertEqual(TextKit.stem("dresses"), "dress")
        XCTAssertEqual(TextKit.stem("dress"), "dress")
        XCTAssertEqual(TextKit.stem("watches"), "watch")
        XCTAssertEqual(TextKit.stem("panties"), "panty")
        XCTAssertEqual(TextKit.stem("grandparents"), "grandparent")
    }

    func testFuzzyToleratesTypos() {
        XCTAssertGreaterThan(TextKit.similarity("burberry", "burbery"), 0.8)
        XCTAssertEqual(TextKit.similarity("coat", "boat"), 0)
    }

    func testPhraseScoreRewardsContainment() {
        let item = TextKit.contentStems("Burberry trench coat")
        XCTAssertGreaterThan(TextKit.phraseScore(query: TextKit.contentStems("burberry"), candidate: item), 0.8)
        XCTAssertGreaterThan(TextKit.phraseScore(query: TextKit.contentStems("trench coat"), candidate: item), 0.8)
        XCTAssertLessThan(TextKit.phraseScore(query: TextKit.contentStems("rain jacket"), candidate: item), 0.5)
    }
}

final class WhereParserTests: XCTestCase {
    let home = UUID(), grandparents = UUID(), office = UUID()
    let closet = UUID(), dresser = UUID(), hallCloset = UUID()
    let burberry = UUID(), trench = UUID(), blackSocks = UUID(), whiteSocks = UUID(), linen = UUID()

    var parser: WhereParser {
        WhereParser(index: ParserIndex(
            items: [
                .init(id: burberry, name: "Burberry jacket", category: .outerwear, placeID: home),
                .init(id: trench, name: "Trench coat", category: .outerwear, placeID: home, spotID: closet),
                .init(id: blackSocks, name: "Black socks", category: .socks, placeID: home, spotID: dresser, quantity: 6),
                .init(id: whiteSocks, name: "White socks", category: .socks, placeID: home, spotID: dresser, quantity: 4, missing: 1),
                .init(id: linen, name: "Blue linen shirt", category: .shirts, placeID: grandparents),
            ],
            places: [
                .init(id: home, name: "Home", aliases: ["house", "apartment"]),
                .init(id: grandparents, name: "Grandparents' house", aliases: ["grandma", "grandpa"]),
                .init(id: office, name: "Office", aliases: ["work"]),
            ],
            spots: [
                .init(id: closet, name: "Closet", placeID: home),
                .init(id: dresser, name: "Dresser", placeID: home),
                .init(id: hallCloset, name: "Hall closet", placeID: grandparents),
            ],
            currentPlaceID: home
        ))
    }

    // MARK: Placement

    func testMovesExistingItemToPlace() {
        guard case let .place(p) = parser.parse("my Burberry jacket is at my grandparents'") else { return XCTFail() }
        XCTAssertEqual(p.item, .existing(burberry, alternatives: []))
        XCTAssertEqual(p.destination.placeID, grandparents)
        XCTAssertNil(p.destination.newPlaceName)
    }

    func testAliasesMatchPlaces() {
        guard case let .place(p) = parser.parse("I left my trench coat at grandma's") else { return XCTFail() }
        XCTAssertEqual(p.item, .existing(trench, alternatives: []))
        XCTAssertEqual(p.destination.placeID, grandparents)
    }

    func testSpotAndPlaceTogether() {
        guard case let .place(p) = parser.parse("the trench coat is in the hall closet at my grandparents") else { return XCTFail() }
        XCTAssertEqual(p.destination.placeID, grandparents)
        XCTAssertEqual(p.destination.spotID, hallCloset)
    }

    func testSameSpotNamePrefersCurrentPlace() {
        guard case let .place(p) = parser.parse("burberry jacket is in the closet") else { return XCTFail() }
        XCTAssertEqual(p.destination.spotID, closet)
        XCTAssertEqual(p.destination.placeID, home)
    }

    func testNewItemGetsCategoryFromHeadNoun() {
        guard case let .place(p) = parser.parse("my blue linen collared shirt jacket is at the office") else { return XCTFail() }
        guard case let .new(name, category) = p.item else { return XCTFail("expected new item, got \(p.item)") }
        XCTAssertEqual(category, .outerwear)
        XCTAssertEqual(name, "Blue linen collared shirt jacket")
        XCTAssertEqual(p.destination.placeID, office)
    }

    func testNewPlaceWhenUnknown() {
        guard case let .place(p) = parser.parse("my rain boots are at the lake house") else { return XCTFail() }
        guard case let .new(_, category) = p.item else { return XCTFail() }
        XCTAssertEqual(category, .boots)
        XCTAssertEqual(p.destination.newPlaceName, "Lake House")
    }

    func testNewSpotInsideKnownPlace() {
        guard case let .place(p) = parser.parse("trench coat is in the coat rack at home") else { return XCTFail() }
        XCTAssertEqual(p.destination.placeID, home)
        XCTAssertEqual(p.destination.newSpotName, "Coat rack")
    }

    func testHereUsesCurrentPlace() {
        guard case let .place(p) = parser.parse("my Burberry jacket is here") else { return XCTFail() }
        XCTAssertEqual(p.item, .existing(burberry, alternatives: []))
        XCTAssertEqual(p.destination.placeID, home)
        XCTAssertFalse(p.destination.needsCurrentPlace)
    }

    func testBundleQuantity() {
        guard case let .place(p) = parser.parse("6 pairs of gray socks are in the dresser") else { return XCTFail() }
        XCTAssertEqual(p.quantity, 6)
        guard case let .new(name, category) = p.item else { return XCTFail() }
        XCTAssertEqual(name, "Gray socks")
        XCTAssertEqual(category, .socks)
        XCTAssertEqual(p.destination.spotID, dresser)
    }

    func testAllInCategory() {
        guard case let .place(p) = parser.parse("all my socks are at grandparents") else { return XCTFail() }
        XCTAssertEqual(p.item, .category(.socks))
    }

    // MARK: Find

    func testWhereIs() {
        guard case let .find(_, items, _) = parser.parse("where's my trench coat?") else { return XCTFail() }
        XCTAssertEqual(items.first, trench)
    }

    func testWhereIsWithTypo() {
        guard case let .find(_, items, _) = parser.parse("where is my burbery") else { return XCTFail() }
        XCTAssertEqual(items, [burberry])
    }

    func testWhereAreCategory() {
        guard case let .find(_, items, category) = parser.parse("where are my socks") else { return XCTFail() }
        XCTAssertEqual(category, .socks)
        XCTAssertEqual(Set(items), [blackSocks, whiteSocks])
    }

    func testBareNameIsASearch() {
        guard case let .find(_, items, _) = parser.parse("linen shirt") else { return XCTFail() }
        XCTAssertEqual(items, [linen])
    }

    // MARK: Count

    func testHowManySocksCountsPresentPieces() {
        guard case let .count(_, category, _, total, _) = parser.parse("how many socks do I have?") else { return XCTFail() }
        XCTAssertEqual(category, .socks)
        XCTAssertEqual(total, 9) // 6 black + 3 of 4 white
    }

    func testHowManyAtPlace() {
        guard case let .count(_, _, _, total, placeID) = parser.parse("how many things do I have at grandparents") else { return XCTFail() }
        XCTAssertEqual(placeID, grandparents)
        XCTAssertEqual(total, 1)
    }

    // MARK: List

    func testWhatsAt() {
        guard case let .list(d, _) = parser.parse("what's at grandma's?") else { return XCTFail() }
        XCTAssertEqual(d.placeID, grandparents)
    }

    // MARK: Missing / found / delete

    func testLostPartOfBundle() {
        guard case let .missing(target, count, _) = parser.parse("I lost 2 pairs of black socks") else { return XCTFail() }
        XCTAssertEqual(target, .existing(blackSocks, alternatives: []))
        XCTAssertEqual(count, 2)
    }

    func testItemIsMissing() {
        guard case let .missing(target, count, _) = parser.parse("my trench coat is missing") else { return XCTFail() }
        XCTAssertEqual(target, .existing(trench, alternatives: []))
        XCTAssertNil(count)
    }

    func testFound() {
        guard case let .found(target, _, _) = parser.parse("found my white socks") else { return XCTFail() }
        XCTAssertEqual(target, .existing(whiteSocks, alternatives: []))
    }

    func testFoundSomewhereIsAMove() {
        guard case let .place(p) = parser.parse("found my trench coat at the office") else { return XCTFail() }
        XCTAssertEqual(p.destination.placeID, office)
    }

    func testDelete() {
        guard case let .delete(target, _) = parser.parse("got rid of my blue linen shirt") else { return XCTFail() }
        XCTAssertEqual(target, .existing(linen, alternatives: []))
    }

    func testLists() {
        XCTAssertEqual(parser.parse("what's missing?"), .listMissing)
        XCTAssertEqual(parser.parse("what's unplaced"), .listUnplaced)
    }

    func testNonsense() {
        if case .place = parser.parse("purple monkey dishwasher") { XCTFail("should not file nonsense") }
    }
}

@MainActor
final class ItemModelTests: XCTestCase {
    func makeContext() throws -> ModelContext {
        let schema = Schema(WhereSchema.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        return ModelContext(container)
    }

    func testBundleMissingAndFound() throws {
        let context = try makeContext()
        let socks = Item(name: "Black socks", category: .socks, quantity: 6)
        context.insert(socks)
        socks.markMissing(2)
        XCTAssertEqual(socks.presentCount, 4)
        XCTAssertTrue(socks.isMissing)
        XCTAssertFalse(socks.isFullyMissing)
        socks.markFound(1)
        XCTAssertEqual(socks.missingCount, 1)
        XCTAssertFalse(socks.removeMissing())
        XCTAssertEqual(socks.quantity, 5)
        XCTAssertEqual(socks.missingCount, 0)
    }

    func testSingleItemMissingClearsOnMove() throws {
        let context = try makeContext()
        let home = Place(name: "Home")
        let coat = Item(name: "Trench coat", category: .outerwear)
        context.insert(home); context.insert(coat)
        coat.markMissing()
        XCTAssertTrue(coat.isFullyMissing)
        coat.move(to: home, spot: nil)
        XCTAssertFalse(coat.isMissing)
        XCTAssertEqual(coat.locationText, "Home")
    }

    func testDeletingPlaceLeavesItemsUnplaced() throws {
        let context = try makeContext()
        let place = Place(name: "Grandparents' house")
        let coat = Item(name: "Trench coat", category: .outerwear)
        context.insert(place); context.insert(coat)
        coat.move(to: place, spot: nil)
        try context.save()
        context.delete(place)
        try context.save()
        XCTAssertNil(coat.place)
        XCTAssertEqual(coat.locationText, "Unplaced")
    }

    func testEngineSplitsBundleOnPartialMove() throws {
        let context = try makeContext()
        let home = Place(name: "Home"), gp = Place(name: "Grandparents' house")
        let socks = Item(name: "Black socks", category: .socks, quantity: 6, place: home)
        context.insert(home); context.insert(gp); context.insert(socks)
        try context.save()
        let engine = CommandEngine(context: context, currentPlaceUID: home.uid.uuidString)
        guard case let .place(p) = WhereParser(index: engine.index).parse("2 pairs of black socks are at my grandparents") else { return XCTFail() }
        let moved = engine.apply(p)
        XCTAssertEqual(socks.quantity, 4)
        XCTAssertEqual(moved.first?.quantity, 2)
        XCTAssertEqual(moved.first?.place?.uid, gp.uid)
    }
}
