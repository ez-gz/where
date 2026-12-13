import Foundation

// MARK: - Snapshot of what the parser can match against

/// A plain-value snapshot of the user's items, places and spots. Built from
/// SwiftData by `CommandEngine`; plain values keep the parser testable.
struct ParserIndex: Sendable {
    struct ItemRef: Sendable, Equatable {
        var id: UUID
        var name: String
        var category: ItemCategory
        var placeID: UUID?
        var spotID: UUID?
        var quantity: Int = 1
        var missing: Int = 0
    }
    struct PlaceRef: Sendable, Equatable {
        var id: UUID
        var name: String
        var aliases: [String] = []
    }
    struct SpotRef: Sendable, Equatable {
        var id: UUID
        var name: String
        var aliases: [String] = []
        var placeID: UUID?
    }

    var items: [ItemRef] = []
    var places: [PlaceRef] = []
    var spots: [SpotRef] = []
    /// The place the user says they're at, so "it's here" works.
    var currentPlaceID: UUID?
}

// MARK: - What a sentence means

enum ItemTarget: Equatable, Sendable {
    /// An item you already have. `alternatives` are other close matches.
    case existing(UUID, alternatives: [UUID])
    /// Something new to add.
    case new(name: String, category: ItemCategory)
    /// "all my socks": every item in a category.
    case category(ItemCategory)
}

struct Destination: Equatable, Sendable {
    var placeID: UUID?
    var spotID: UUID?
    /// Create this place (when no known place matched).
    var newPlaceName: String?
    /// Create this spot inside the place.
    var newSpotName: String?
    /// "here": the current place, which wasn't set.
    var needsCurrentPlace = false

    var isEmpty: Bool { placeID == nil && spotID == nil && newPlaceName == nil && newSpotName == nil && !needsCurrentPlace }
}

struct Placement: Equatable, Sendable {
    var item: ItemTarget
    var quantity: Int?
    var destination: Destination
    var itemPhrase: String
    var destinationPhrase: String
}

enum WhereCommand: Equatable, Sendable {
    case place(Placement)
    case find(query: String, items: [UUID], category: ItemCategory?)
    case count(query: String, category: ItemCategory?, items: [UUID], total: Int, placeID: UUID?)
    case list(Destination, phrase: String)
    /// "I lost 2 pairs of black socks" (count nil = all of it).
    case missing(ItemTarget, count: Int?, phrase: String)
    /// "found my black socks"
    case found(ItemTarget, count: Int?, phrase: String)
    /// "what's missing?"
    case listMissing
    /// "what's unplaced?" (items with no place, e.g. after deleting a place)
    case listUnplaced
    /// "delete / got rid of / threw out my old hoodie"
    case delete(ItemTarget, phrase: String)
    case unknown(String)
    case empty
}

// MARK: - Parser

/// The baseline parser: patterns + fuzzy matching against the user's own
/// items, places and spots. Works on every iPhone, no model needed.
struct WhereParser: Sendable {
    var index: ParserIndex

    /// Minimum score for "this phrase means that existing item".
    static let itemMatchThreshold = 0.72
    /// Minimum score to list an item as a search result.
    static let findThreshold = 0.55

    init(index: ParserIndex) { self.index = index }

    // MARK: Entry point

    func parse(_ raw: String) -> WhereCommand {
        var words = TextKit.words(raw)
        while let first = words.first, TextKit.fillerOpeners.contains(first) { words.removeFirst() }
        if words.isEmpty { return .empty }
        let isQuestion = raw.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")

        // what's missing / what am I missing / what have I lost
        if isMissingListQuestion(words) { return .listMissing }
        if ["unplaced", "unplace", "unsorted"].contains(where: { words.contains($0) }) && words.count <= 5 { return .listUnplaced }

        // how many …
        if words.starts(with: ["how", "many"]) || words.starts(with: ["how", "much"]) {
            return parseCount(Array(words.dropFirst(2)))
        }
        if words.first == "count" { return parseCount(Array(words.dropFirst())) }

        // what's at / in …
        if let rest = stripListOpener(words) {
            if rest.allSatisfy({ $0 == "here" || TextKit.stopwords.contains($0) }) {
                return .list(Destination(placeID: index.currentPlaceID, needsCurrentPlace: index.currentPlaceID == nil), phrase: "here")
            }
            let dest = resolveDestination(rest)
            if dest.destination.placeID != nil || dest.destination.spotID != nil {
                return .list(dest.destination, phrase: rest.joined(separator: " "))
            }
            return .unknown(raw)
        }

        // where is …
        if let rest = stripFindOpener(words) {
            return find(rest)
        }

        // lost / found / delete
        if let command = parseStatusChange(words) { return command }

        // … is at …
        if let placement = parsePlacement(words) {
            return .place(placement)
        }

        // A bare item name, or a question we couldn't place: treat as a search.
        let content = TextKit.contentStems(words: words)
        if !content.isEmpty {
            let result = find(words)
            if case let .find(_, items, category) = result, !items.isEmpty || category != nil { return result }
            if isQuestion { return result }
        }
        return .unknown(raw)
    }

    // MARK: Find

    /// Search by item name, falling back to a whole category ("socks").
    func find(_ queryWords: [String]) -> WhereCommand {
        let query = queryWords.joined(separator: " ")
        let stems = TextKit.contentStems(words: queryWords)
        guard !stems.isEmpty else { return .unknown(query) }

        let scored = scoreItems(stems)
        let category = categoryOnly(stems)

        if let category {
            // "where are my socks": every item in the category, best matches first.
            let inCategory = index.items.filter { $0.category == category }.map(\.id)
            let named = scored.filter { $0.score >= 0.85 }.map(\.id)
            let ids = named + inCategory.filter { !named.contains($0) }
            return .find(query: query, items: ids, category: category)
        }

        let strong = scored.filter { $0.score >= 0.85 }
        let hits = (strong.isEmpty ? scored.filter { $0.score >= Self.findThreshold } : strong).map(\.id)
        return .find(query: query, items: hits, category: nil)
    }

    // MARK: Count

    func parseCount(_ words: [String]) -> WhereCommand {
        var words = words
        // how many socks do I have at grandparents
        var placeWords: [String] = []
        if let p = words.firstIndex(where: { ["at", "in", "on"].contains($0) }), p + 1 < words.count {
            placeWords = Array(words[(p + 1)...])
            words = Array(words[..<p])
        }
        let tails: [[String]] = [["do", "i", "have"], ["have", "i", "got"], ["do", "i", "own"], ["are", "there"], ["i", "have"], ["i", "own"], ["are"], ["is"], ["do", "i"]]
        for tail in tails {
            if let r = words.lastRange(of: tail) { words.removeSubrange(r) }
        }
        let query = words.joined(separator: " ")
        let stems = TextKit.contentStems(words: words)

        var placeID: UUID?
        if !placeWords.isEmpty {
            let dest = resolveDestination(placeWords).destination
            placeID = dest.placeID
        }

        func inScope(_ item: ParserIndex.ItemRef) -> Bool {
            placeID == nil || item.placeID == placeID
        }

        let generic: Set<String> = ["thing", "item", "stuff", "clothe", "clothing", "piece"]
        let category = categoryOnly(stems)
        var items: [ParserIndex.ItemRef]
        if stems.isEmpty || stems.allSatisfy({ generic.contains($0) }) {
            items = index.items
        } else if let category {
            items = index.items.filter { $0.category == category }
        } else {
            let ids = Set(scoreItems(stems).filter { $0.score >= Self.itemMatchThreshold }.map(\.id))
            items = index.items.filter { ids.contains($0.id) }
        }
        items = items.filter(inScope)
        let total = items.reduce(0) { $0 + max($1.quantity - $1.missing, 0) }
        return .count(query: query, category: category, items: items.map(\.id), total: total, placeID: placeID)
    }

    // MARK: Lost, found, delete

    func parseStatusChange(_ words: [String]) -> WhereCommand? {
        var words = words
        if words.first == "i" { words.removeFirst() }
        if words.first == "just" { words.removeFirst() }

        enum Kind { case missing, found, delete }
        var kind: Kind?
        var rest: [String] = []

        let missingOpeners: [[String]] = [["lost"], ["cant", "find"], ["can", "not", "find"], ["cannot", "find"], ["misplaced"], ["mark", "missing"]]
        let foundOpeners: [[String]] = [["found"], ["recovered"], ["got", "back"], ["mark", "found"]]
        let deleteOpeners: [[String]] = [["deleted"], ["delete"], ["remove"], ["removed"], ["got", "rid", "of"], ["get", "rid", "of"],
                                         ["threw", "out"], ["threw", "away"], ["tossed"], ["donated"], ["gave", "away"], ["sold"], ["trashed"], ["binned"]]

        for opener in missingOpeners where words.starts(with: opener) { kind = .missing; rest = Array(words.dropFirst(opener.count)) }
        if kind == nil { for opener in foundOpeners where words.starts(with: opener) { kind = .found; rest = Array(words.dropFirst(opener.count)) } }
        if kind == nil { for opener in deleteOpeners where words.starts(with: opener) { kind = .delete; rest = Array(words.dropFirst(opener.count)) } }

        // "… is missing" / "… are gone" / "… is lost"
        if kind == nil, let last = words.last, ["missing", "gone", "lost"].contains(last) {
            kind = .missing
            rest = Array(words.dropLast())
            while let l = rest.last, TextKit.copulas.contains(l) { rest.removeLast() }
        }
        // "threw my hoodie out" / "gave my jacket away"
        if kind == nil, let first = words.first, ["threw", "gave", "tossed"].contains(first), let last = words.last, ["out", "away"].contains(last) {
            kind = .delete
            rest = Array(words.dropFirst().dropLast())
        }
        guard let kind, !rest.isEmpty else { return nil }
        // "found my jacket at grandparents" is a placement, not just "found".
        if kind == .found, rest.contains(where: { TextKit.prepositions.contains($0) }),
           let placement = parsePlacement(rest) {
            return .place(placement)
        }

        let (quantity, itemWords) = splitQuantity(rest)
        let phrase = itemWords.joined(separator: " ")
        guard let target = resolveItem(itemWords, allowNew: false) else {
            return .unknown(words.joined(separator: " "))
        }
        switch kind {
        case .missing: return .missing(target, count: quantity, phrase: phrase)
        case .found: return .found(target, count: quantity, phrase: phrase)
        case .delete: return .delete(target, phrase: phrase)
        }
    }

    // MARK: Placement

    /// "my burberry jacket is at my grandparents" → move/add.
    func parsePlacement(_ words: [String]) -> Placement? {
        var words = words
        // Leading "i (just) put/left/moved …"
        if words.first == "i" { words.removeFirst() }
        if words.first == "just" { words.removeFirst() }
        if let first = words.first, TextKit.placeVerbs.contains(first) {
            words.removeFirst()
            if words.first == "away" { words.removeFirst() }
        }
        guard !words.isEmpty else { return nil }

        // "… is here" / "… here"
        if let last = words.last, last == "here" {
            var left = Array(words.dropLast())
            while let l = left.last, ["right", "over", "now"].contains(l) || TextKit.copulas.contains(l) || TextKit.prepositions.contains(l) {
                left.removeLast()
            }
            if !TextKit.contentStems(words: left).isEmpty {
                let destination = Destination(placeID: index.currentPlaceID, needsCurrentPlace: index.currentPlaceID == nil)
                return makePlacement(left, destination: destination, destinationPhrase: "here")
            }
        }

        // Try every preposition as the split between item and destination.
        struct Candidate { var split: Int; var resolution: DestinationResolution; var bonus: Double }
        var candidates: [Candidate] = []
        for (i, w) in words.enumerated() where TextKit.prepositions.contains(w) && i > 0 && i < words.count - 1 {
            let left = Array(words[..<i])
            let right = Array(words[(i + 1)...])
            guard !TextKit.contentStems(words: left).isEmpty,
                  !TextKit.contentStems(words: right).isEmpty || right.contains("here") else { continue }
            let resolution = resolveDestination(right)
            // "is in" is the strongest signal of where the split goes.
            let bonus = TextKit.copulas.contains(words[i - 1]) ? 0.3 : 0
            candidates.append(Candidate(split: i, resolution: resolution, bonus: bonus))
        }
        // "my jacket is grandparents" (no preposition)
        if candidates.isEmpty, let i = words.firstIndex(where: { $0 == "is" || $0 == "are" }), i > 0, i < words.count - 1 {
            let resolution = resolveDestination(Array(words[(i + 1)...]))
            if resolution.score > 0 {
                candidates.append(Candidate(split: i, resolution: resolution, bonus: 0))
            }
        }

        // "is in" / "are at" marks the split most reliably; otherwise the first
        // split whose destination names a place or spot you have. Item names
        // rarely contain prepositions, destinations often do ("closet at home").
        let withCopula = candidates.filter { $0.bonus > 0 }
        let pool = withCopula.isEmpty ? candidates : withCopula
        guard let best = pool.first(where: { $0.resolution.explained > 0 }) ?? pool.first else { return nil }

        var left = Array(words[..<best.split])
        while let l = left.last, TextKit.copulas.contains(l) { left.removeLast() }
        let right = Array(words[(best.split + 1)...])
        return makePlacement(left, destination: best.resolution.destination, destinationPhrase: right.joined(separator: " "))
    }

    /// Builds a placement from already-split phrases. Also used by the
    /// Apple Intelligence path, which only does the splitting.
    func placement(itemPhrase: String, destinationPhrase: String, quantity: Int? = nil) -> Placement? {
        let itemWords = TextKit.words(itemPhrase)
        let destWords = TextKit.words(destinationPhrase)
        let destination: Destination
        if destWords.allSatisfy({ $0 == "here" || TextKit.stopwords.contains($0) }) {
            destination = Destination(placeID: index.currentPlaceID, needsCurrentPlace: index.currentPlaceID == nil)
        } else {
            destination = resolveDestination(destWords).destination
        }
        guard var p = makePlacement(itemWords, destination: destination, destinationPhrase: destinationPhrase) else { return nil }
        if let quantity, quantity > 0 { p.quantity = quantity }
        return p
    }

    private func makePlacement(_ itemWords: [String], destination: Destination, destinationPhrase: String) -> Placement? {
        let (quantity, words) = splitQuantity(itemWords)
        guard let target = resolveItem(words, allowNew: true) else { return nil }
        let phrase = words.filter { !["my", "the", "a", "an", "our", "all", "of"].contains($0) }.joined(separator: " ")
        return Placement(item: target, quantity: quantity, destination: destination, itemPhrase: phrase, destinationPhrase: destinationPhrase)
    }

    /// "6 pairs of black socks" → (6, ["black", "socks"])
    func splitQuantity(_ words: [String]) -> (Int?, [String]) {
        var words = words
        while let f = words.first, ["my", "the", "our"].contains(f) { words.removeFirst() }
        var quantity: Int?
        if let f = words.first, let n = TextKit.number(f), words.count > 1 {
            quantity = n
            words.removeFirst()
            while let f = words.first, ["pair", "pairs", "of", "x", "more", "extra"].contains(f) { words.removeFirst() }
            while let f = words.first, ["my", "the", "our"].contains(f) { words.removeFirst() }
        }
        return (quantity, words)
    }

    /// Matches an item phrase to an existing item, a whole category, or a new item.
    func resolveItem(_ words: [String], allowNew: Bool) -> ItemTarget? {
        let isAll = words.first == "all" || words.first == "every"
        var cleaned = words
        while let f = cleaned.first, ["all", "every", "of", "my", "the", "a", "an", "our", "both"].contains(f) { cleaned.removeFirst() }
        let stems = TextKit.contentStems(words: cleaned)
        guard !stems.isEmpty else { return nil }

        let scored = scoreItems(stems)
        let category = categoryOnly(stems)

        if isAll, let category { return .category(category) }

        if let best = scored.first, best.score >= Self.itemMatchThreshold {
            let close = scored.dropFirst().filter { $0.score >= Self.itemMatchThreshold && best.score - $0.score < 0.08 }.map(\.id)
            return .existing(best.id, alternatives: close)
        }
        // "my socks are in the dresser" with several sock items: move them all.
        if let category, index.items.filter({ $0.category == category }).count > 1, cleaned.last.map({ $0.hasSuffix("s") }) == true {
            return .category(category)
        }
        guard allowNew else { return nil }
        let inferred = inferCategory(stems)
        return .new(name: TextKit.sentenceCase(cleaned), category: inferred ?? .otherClothing)
    }

    struct ScoredItem { var id: UUID; var score: Double }

    func scoreItems(_ stems: [String]) -> [ScoredItem] {
        // "blue jacket" shouldn't match "blue shirt": a different head noun costs.
        let queryCategory = inferCategory(stems)
        return index.items.map { item in
            let nameStems = TextKit.contentStems(item.name)
            var score = TextKit.phraseScore(query: stems, candidate: nameStems)
            if let queryCategory, queryCategory != item.category { score *= 0.6 }
            return ScoredItem(id: item.id, score: score)
        }
        .filter { $0.score > 0 }
        .sorted { $0.score > $1.score }
    }

    // MARK: Categories

    private static let keywordTable: [(stems: [String], category: ItemCategory)] = {
        var table: [(stems: [String], category: ItemCategory)] = []
        for category in ItemCategory.allCases {
            for keyword in category.keywords {
                table.append((TextKit.stems(TextKit.words(keyword)), category))
            }
        }
        // Longer phrases first so "sports bra" beats "bra" and "rain boot" beats "boot".
        return table.sorted { $0.stems.count > $1.stems.count }
    }()

    /// The category of a phrase, from its head noun (the last keyword in it).
    func inferCategory(_ stems: [String]) -> ItemCategory? {
        for end in stride(from: stems.count, to: 0, by: -1) {
            for entry in Self.keywordTable where entry.stems.count <= end {
                let slice = Array(stems[(end - entry.stems.count)..<end])
                if slice == entry.stems { return entry.category }
            }
        }
        return nil
    }

    /// The category when the phrase is *only* a category ("socks", "my t-shirts",
    /// "jackets"), not a particular item ("burberry jacket").
    func categoryOnly(_ stems: [String]) -> ItemCategory? {
        for category in ItemCategory.allCases {
            let titleStems = TextKit.contentStems(category.title)
            if stems == titleStems { return category }
        }
        guard stems.count <= 2 else { return nil }
        for entry in Self.keywordTable where entry.stems == stems {
            return entry.category
        }
        let generic: Set<String> = ["clothe", "clothing", "thing", "stuff"]
        if stems.count == 1, generic.contains(stems[0]) { return nil }
        return nil
    }

    // MARK: Destinations

    struct DestinationResolution {
        var destination: Destination
        /// Fraction of the phrase's content words explained by known places/spots.
        var score: Double
        var explained: Int
    }

    /// "the hall closet at my grandparents" → spot + place, creating what's missing.
    func resolveDestination(_ words: [String]) -> DestinationResolution {
        var words = words
        let saysHere = words.contains("here")
        words.removeAll { $0 == "here" }
        let contentPositions = words.indices.filter { !TextKit.stopwords.contains(words[$0]) }
        let content = contentPositions.map { words[$0] }
        let stems = content.map(TextKit.stem)
        /// True when content word j is modified by the word before it ("lake house").
        func isModified(_ j: Int) -> Bool {
            let position = contentPositions[j]
            return position > 0 && !TextKit.stopwords.contains(words[position - 1])
        }
        guard !stems.isEmpty else {
            let d = Destination(placeID: index.currentPlaceID, needsCurrentPlace: index.currentPlaceID == nil)
            return DestinationResolution(destination: d, score: saysHere ? 1 : 0, explained: 0)
        }

        struct Match { var id: UUID; var used: Set<Int>; var coverage: Double }

        func match(names: [String]) -> (coverage: Double, used: Set<Int>)? {
            var best: (coverage: Double, used: Set<Int>)?
            for name in names {
                let nameStems = TextKit.contentStems(name)
                guard !nameStems.isEmpty else { continue }
                let specific = nameStems.filter { !TextKit.genericPlaceWords.contains($0) }
                let key = specific.isEmpty ? nameStems : specific
                let keyAlign = TextKit.align(candidate: key, query: stems)
                let coverage = keyAlign.sum / Double(key.count)
                guard coverage >= 0.75 else { continue }
                // A name made only of generic words ("Home", alias "house") must
                // stand alone: "at my house" is Home, "at the lake house" isn't.
                if specific.isEmpty, keyAlign.usedQuery.contains(where: isModified) { continue }
                let fullAlign = TextKit.align(candidate: nameStems, query: stems)
                let used = fullAlign.usedQuery.union(keyAlign.usedQuery)
                if best == nil || coverage > best!.coverage || (coverage == best!.coverage && used.count > best!.used.count) {
                    best = (coverage, used)
                }
            }
            return best
        }

        let placeMatches: [Match] = index.places.compactMap { p in
            match(names: [p.name] + p.aliases).map { Match(id: p.id, used: $0.used, coverage: $0.coverage) }
        }
        let spotMatches: [Match] = index.spots.compactMap { s in
            match(names: [s.name] + s.aliases).map { Match(id: s.id, used: $0.used, coverage: $0.coverage) }
        }
        func spotPlace(_ id: UUID) -> UUID? { index.spots.first { $0.id == id }?.placeID }

        struct Combo { var place: UUID?; var spot: UUID?; var used: Set<Int>; var coverage: Double; var mentionsPlace: Bool }
        var combos: [Combo] = []
        for p in placeMatches {
            combos.append(Combo(place: p.id, spot: nil, used: p.used, coverage: p.coverage, mentionsPlace: true))
        }
        for s in spotMatches {
            let owner = spotPlace(s.id)
            combos.append(Combo(place: owner, spot: s.id, used: s.used, coverage: s.coverage, mentionsPlace: false))
            for p in placeMatches where p.id == owner && p.used.isDisjoint(with: s.used) {
                combos.append(Combo(place: owner, spot: s.id, used: s.used.union(p.used), coverage: (s.coverage + p.coverage) / 2, mentionsPlace: true))
            }
        }

        if let best = combos.max(by: { a, b in
            if a.used.count != b.used.count { return a.used.count < b.used.count }
            if a.mentionsPlace != b.mentionsPlace { return !a.mentionsPlace }
            // Same spot name in several places: prefer the one you're at.
            let aHere = a.place == index.currentPlaceID, bHere = b.place == index.currentPlaceID
            if aHere != bHere { return !aHere }
            if (a.spot != nil) != (b.spot != nil) { return a.spot == nil }
            return a.coverage < b.coverage
        }) {
            var destination = Destination(placeID: best.place, spotID: best.spot)
            // Unexplained words next to a matched place name a new spot there:
            // "the hall closet at home" with only Home known → new spot "Hall closet".
            let leftover = content.enumerated().filter { !best.used.contains($0.offset) }.map(\.element)
            let leftoverSpecific = leftover.filter { !TextKit.genericPlaceWords.contains(TextKit.stem($0)) }
            if best.spot == nil, best.place != nil, !leftoverSpecific.isEmpty {
                destination.newSpotName = TextKit.sentenceCase(leftover)
            }
            let explained = best.used.count
            return DestinationResolution(destination: destination, score: Double(explained) / Double(stems.count), explained: explained)
        }

        // Nothing known. Spot words ("in the closet") go into the place you're at.
        if stems.contains(where: { TextKit.spotWords.contains($0) }) {
            if let preposition = words.firstIndex(where: { ["at", "in", "of", "on"].contains($0) }) {
                // "closet at the lake house": new spot inside a new place.
                let spotPart = words[..<preposition].filter { !TextKit.stopwords.contains($0) }
                let placePart = words[(preposition + 1)...].filter { !TextKit.stopwords.contains($0) }
                if !spotPart.isEmpty, !placePart.isEmpty {
                    let d = Destination(newPlaceName: TextKit.titleCase(Array(placePart)), newSpotName: TextKit.sentenceCase(Array(spotPart)))
                    return DestinationResolution(destination: d, score: 0, explained: 0)
                }
            }
            if let current = index.currentPlaceID {
                let d = Destination(placeID: current, newSpotName: TextKit.sentenceCase(content))
                return DestinationResolution(destination: d, score: 0.1, explained: 0)
            }
        }
        let d = Destination(newPlaceName: TextKit.titleCase(content))
        return DestinationResolution(destination: d, score: 0, explained: 0)
    }

    // MARK: Openers

    private func stripFindOpener(_ words: [String]) -> [String]? {
        let openers: [[String]] = [
            ["where", "did", "i", "put"], ["where", "did", "i", "leave"], ["where", "have", "i", "put"],
            ["where", "is", "my"], ["where", "are", "my"], ["where", "is", "the"], ["where", "are", "the"],
            ["where", "is"], ["where", "are"], ["where", "was"], ["where", "were"], ["where"],
            ["do", "you", "know", "where"], ["have", "you", "seen"], ["find", "my"], ["find"], ["locate"], ["search", "for"], ["search"], ["show", "me", "my"],
        ]
        for opener in openers where words.starts(with: opener) {
            var rest = Array(words.dropFirst(opener.count))
            // "do you know where my jacket is"
            while let l = rest.last, TextKit.copulas.contains(l) || ["at", "now"].contains(l) { rest.removeLast() }
            while let f = rest.first, ["is", "are", "my", "the"].contains(f) { rest.removeFirst() }
            return rest.isEmpty ? nil : rest
        }
        return nil
    }

    private func stripListOpener(_ words: [String]) -> [String]? {
        let openers: [[String]] = [
            ["what", "is", "at"], ["what", "is", "in"], ["what", "is", "on"], ["what", "is", "here"],
            ["what", "do", "i", "have", "at"], ["what", "do", "i", "have", "in"], ["what", "do", "i", "have", "here"],
            ["what", "did", "i", "leave", "at"], ["what", "did", "i", "leave", "in"],
            ["show", "me", "what", "is", "at"], ["show", "me", "what", "is", "in"], ["show", "me", "everything", "at"], ["show", "me", "everything", "in"],
            ["everything", "at"], ["everything", "in"], ["list"],
        ]
        for opener in openers where words.starts(with: opener) {
            let rest = Array(words.dropFirst(opener.last == "here" ? opener.count - 1 : opener.count))
            return rest
        }
        return nil
    }

    private func isMissingListQuestion(_ words: [String]) -> Bool {
        let patterns: [[String]] = [["what", "is", "missing"], ["what", "am", "i", "missing"], ["what", "have", "i", "lost"],
                                    ["what", "did", "i", "lose"], ["missing"], ["missing", "items"], ["show", "missing"], ["show", "me", "what", "is", "missing"], ["lost", "items"]]
        return patterns.contains(where: { words == $0 })
    }
}

private extension Array where Element: Equatable {
    func lastRange(of other: [Element]) -> Range<Int>? {
        guard !other.isEmpty, other.count <= count else { return nil }
        for start in stride(from: count - other.count, through: 0, by: -1) where Array(self[start..<(start + other.count)]) == other {
            return start..<(start + other.count)
        }
        return nil
    }
}
