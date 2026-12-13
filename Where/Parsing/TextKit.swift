import Foundation

/// Small, deterministic text helpers for the baseline parser. Pure Foundation
/// (no NaturalLanguage) so it behaves the same on every iPhone and is easy to
/// unit test.
enum TextKit {

    // MARK: Normalizing

    private static let contractions: [(String, String)] = [
        ("where's", "where is"), ("where're", "where are"), ("where'd", "where did"),
        ("what's", "what is"), ("what're", "what are"), ("how's", "how is"),
        ("it's", "it is"), ("they're", "they are"), ("that's", "that is"),
        ("i've", "i have"), ("i'd", "i did"), ("i'm", "i am"),
        ("we've", "we have"), ("there's", "there is"), ("here's", "here is"),
    ]

    /// Lowercases, unifies quotes, expands contractions, strips possessives and
    /// punctuation, and joins a few compound words. Returns space-separated words.
    static func normalize(_ raw: String) -> String {
        var s = raw.lowercased()
        s = s.replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "`", with: "'")
        s = s.replacingOccurrences(of: "->", with: " at ")
            .replacingOccurrences(of: "→", with: " at ")
            .replacingOccurrences(of: "@", with: " at ")
            .replacingOccurrences(of: "&", with: " and ")

        for (from, to) in contractions {
            s = s.replacingOccurrences(of: from, with: to)
        }
        // Possessives: grandma's → grandma, grandparents' → grandparents
        s = s.replacingOccurrences(of: "'s\\b", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "'", with: "")

        // Compounds people write several ways.
        let compounds: [(String, String)] = [
            ("t-shirt", "tshirt"), ("t shirt", "tshirt"), ("tee-shirt", "tshirt"), ("tee shirt", "tshirt"),
            ("button-down", "buttondown"), ("button down", "buttondown"), ("button-up", "buttondown"), ("button up", "buttondown"),
            ("flip-flop", "flipflop"), ("flip flop", "flipflop"),
            ("rash guard", "rashguard"), ("sport coat", "sportcoat"),
        ]
        for (from, to) in compounds {
            s = s.replacingOccurrences(of: from, with: to)
        }

        // Everything that isn't a letter or digit becomes a space.
        s = String(s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
        return s.split(separator: " ").joined(separator: " ")
    }

    /// Normalized words, in order, not stemmed.
    static func words(_ raw: String) -> [String] {
        normalize(raw).split(separator: " ").map(String.init)
    }

    // MARK: Stemming

    private static let ieWords: Set<String> = ["hoodie", "beanie", "bootie", "onesie", "tie", "bowtie", "goalie", "brownie", "cookie"]

    /// A tiny plural stemmer. Applied to both sides of every comparison, so it
    /// only needs to be consistent, not linguistically perfect.
    static func stem(_ word: String) -> String {
        let w = word
        guard w.count > 3, w.allSatisfy(\.isLetter) else { return w }
        if w.hasSuffix("ies") {
            let dropS = String(w.dropLast())
            if ieWords.contains(dropS) { return dropS }
            return String(w.dropLast(3)) + "y"
        }
        if w.hasSuffix("sses") { return String(w.dropLast(2)) }
        for suffix in ["shes", "ches", "xes", "zes"] where w.hasSuffix(suffix) {
            return String(w.dropLast(2))
        }
        if w.hasSuffix("ss") || w.hasSuffix("us") || w.hasSuffix("is") { return w }
        if w.hasSuffix("s") { return String(w.dropLast()) }
        return w
    }

    static func stems(_ words: [String]) -> [String] { words.map(stem) }

    /// Stemmed content words of a phrase, with filler removed.
    static func contentStems(_ raw: String) -> [String] {
        contentStems(words: words(raw))
    }

    static func contentStems(words: [String]) -> [String] {
        words.filter { !stopwords.contains($0) }.map(stem)
    }

    // MARK: Word lists

    static let stopwords: Set<String> = [
        "my", "the", "a", "an", "our", "your", "his", "her", "their", "this", "that", "these", "those",
        "some", "all", "every", "both", "of", "is", "are", "was", "were", "be", "been", "being",
        "at", "in", "on", "to", "into", "inside", "onto", "by", "under", "behind", "with", "from",
        "now", "currently", "still", "just", "over", "there", "it", "them", "one", "ones", "pair", "pairs",
        "and", "please", "i", "me", "mine", "do", "does", "did", "have", "has", "had", "got",
    ]

    static let prepositions: Set<String> = [
        "at", "in", "on", "to", "into", "inside", "onto", "under", "behind", "with", "by", "beside", "near",
    ]

    static let copulas: Set<String> = ["is", "are", "was", "were", "be", "been", "now", "currently", "still", "all", "has", "have"]

    static let placeVerbs: Set<String> = [
        "put", "left", "leave", "moved", "move", "took", "take", "brought", "bring", "dropped", "drop",
        "stashed", "stash", "hung", "hang", "packed", "pack", "stored", "store", "placed", "place",
        "keep", "kept", "set", "mark", "log", "file",
    ]

    /// Words that name a kind of place rather than a particular one. They count
    /// when matching but never identify a place on their own.
    static let genericPlaceWords: Set<String> = [
        "house", "home", "room", "place", "apartment", "apt", "flat", "spot", "area", "side",
    ]

    /// Words that sound like a spot inside a place. Used to file "in the closet"
    /// as a new spot in the place you're at, rather than as a new place.
    static let spotWords: Set<String> = [
        "closet", "drawer", "dresser", "shelf", "shelve", "wardrobe", "cabinet", "bin", "box", "rack", "hamper",
        "laundry", "basket", "trunk", "garage", "attic", "basement", "bedroom", "bathroom", "kitchen", "hallway",
        "hall", "entryway", "mudroom", "desk", "suitcase", "chest", "armoire", "cubby", "locker", "hook", "bed",
        "couch", "sofa", "chair", "nightstand", "door", "floor", "pantry", "storage", "office", "den", "loft",
        "car", "trunk", "bag", "backpack", "rail", "hanger", "tub", "crate",
    ].reduce(into: Set<String>()) { $0.insert(stem($1)) }

    static let fillerOpeners: Set<String> = ["hey", "ok", "okay", "so", "um", "uh", "yo", "hi", "hmm", "please", "quick", "oh", "alright"]

    private static let numberWords: [String: Int] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
        "thirty": 30, "forty": 40, "fifty": 50, "dozen": 12, "couple": 2, "few": 3,
    ]

    /// A count written as digits or a word. "a"/"an" are only treated as 1
    /// when the caller asks for it.
    static func number(_ word: String, allowArticle: Bool = false) -> Int? {
        if let n = Int(word), n > 0, n < 10_000 { return n }
        if !allowArticle, word == "a" || word == "an" { return nil }
        return numberWords[word]
    }

    // MARK: Fuzzy matching

    /// Similarity of two (stemmed) words from 0 to 1. Exact = 1, small typos and
    /// prefixes score high, everything else 0.
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let shorter = min(a.count, b.count)
        guard shorter >= 4 else { return 0 }
        if a.hasPrefix(b) || b.hasPrefix(a) {
            return 0.8
        }
        let distance = levenshtein(a, b)
        let ratio = 1 - Double(distance) / Double(max(a.count, b.count))
        return ratio >= 0.8 ? ratio : 0
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// Greedy one-to-one alignment of candidate words onto query words.
    /// Returns the summed similarity and which query positions were used.
    static func align(candidate: [String], query: [String]) -> (sum: Double, matchedCandidate: Int, usedQuery: Set<Int>) {
        var used = Set<Int>()
        var sum = 0.0
        var matched = 0
        for c in candidate {
            var best = 0.0
            var bestIndex = -1
            for (i, q) in query.enumerated() where !used.contains(i) {
                let s = similarity(c, q)
                if s > best { best = s; bestIndex = i }
            }
            if bestIndex >= 0 {
                used.insert(bestIndex)
                sum += best
                matched += 1
            }
        }
        return (sum, matched, used)
    }

    /// How well a query phrase names a candidate (an item name), 0 to 1.
    /// Rewards the query being contained in the name ("burberry" → "Burberry
    /// trench coat") more than the name being contained in the query.
    static func phraseScore(query: [String], candidate: [String]) -> Double {
        guard !query.isEmpty, !candidate.isEmpty else { return 0 }
        let result = align(candidate: candidate, query: query)
        let dice = 2 * result.sum / Double(query.count + candidate.count)
        if result.matchedCandidate == candidate.count && result.usedQuery.count == query.count {
            return dice // same words, maybe with typos
        }
        // Every query word found in the candidate: "jacket" → "denim jacket".
        let queryCovered = queryCoverage(query: query, candidate: candidate)
        if queryCovered >= 0.85 {
            return max(dice, 0.7 + 0.3 * dice)
        }
        // Every candidate word found in the query: "linen shirt" ← "blue linen collared shirt".
        if result.matchedCandidate == candidate.count && result.sum / Double(candidate.count) > 0.85 {
            return max(dice, 0.5 + 0.4 * dice)
        }
        return dice
    }

    private static func queryCoverage(query: [String], candidate: [String]) -> Double {
        let r = align(candidate: query, query: candidate)
        return r.sum / Double(query.count)
    }

    // MARK: Display

    /// "blue linen collared shirt" → "Blue linen collared shirt"
    static func sentenceCase(_ words: [String]) -> String {
        let joined = words.joined(separator: " ")
        guard let first = joined.first else { return joined }
        return first.uppercased() + joined.dropFirst()
    }

    /// "grandparents house" → "Grandparents House"
    static func titleCase(_ words: [String]) -> String {
        words.map { w in w.prefix(1).uppercased() + w.dropFirst() }.joined(separator: " ")
    }
}
