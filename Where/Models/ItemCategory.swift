import SwiftUI

/// What kind of thing an item is. Stored on `Item` as its raw string so the
/// list can grow (or be replaced by user-defined categories) without a
/// SwiftData migration. `isClothing == false` cases are the door to the
/// generic "where's the screwdriver set" version of the app.
enum ItemCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case tees
    case shirts
    case knitwear
    case outerwear
    case suits
    case pants
    case shorts
    case dresses
    case activewear
    case sleepwear
    case underwear
    case bras
    case socks
    case swimwear
    case shoes
    case boots
    case hats
    case coldWeather
    case bags
    case jewelry
    case accessories
    case otherClothing
    case thing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tees: "T-shirts"
        case .shirts: "Shirts"
        case .knitwear: "Sweaters & hoodies"
        case .outerwear: "Jackets & coats"
        case .suits: "Suits & blazers"
        case .pants: "Pants & jeans"
        case .shorts: "Shorts"
        case .dresses: "Dresses & skirts"
        case .activewear: "Activewear"
        case .sleepwear: "Sleepwear"
        case .underwear: "Underwear"
        case .bras: "Bras"
        case .socks: "Socks"
        case .swimwear: "Swimwear"
        case .shoes: "Shoes"
        case .boots: "Boots"
        case .hats: "Hats"
        case .coldWeather: "Scarves & gloves"
        case .bags: "Bags"
        case .jewelry: "Watches & jewelry"
        case .accessories: "Belts, ties & glasses"
        case .otherClothing: "Other clothes"
        case .thing: "Things"
        }
    }

    /// Singular noun used when naming an item from a bare category ("3 socks").
    var singular: String {
        switch self {
        case .tees: "T-shirt"
        case .shirts: "Shirt"
        case .knitwear: "Sweater"
        case .outerwear: "Jacket"
        case .suits: "Suit"
        case .pants: "Pants"
        case .shorts: "Shorts"
        case .dresses: "Dress"
        case .activewear: "Activewear"
        case .sleepwear: "Pajamas"
        case .underwear: "Underwear"
        case .bras: "Bra"
        case .socks: "Socks"
        case .swimwear: "Swimsuit"
        case .shoes: "Shoes"
        case .boots: "Boots"
        case .hats: "Hat"
        case .coldWeather: "Scarf"
        case .bags: "Bag"
        case .jewelry: "Watch"
        case .accessories: "Accessory"
        case .otherClothing: "Clothing"
        case .thing: "Thing"
        }
    }

    /// The category's icon. Emoji give a far richer clothing set than SF Symbols.
    var emoji: String {
        switch self {
        case .tees: "👕"
        case .shirts: "👔"
        case .knitwear: "🧶"
        case .outerwear: "🧥"
        case .suits: "🤵"
        case .pants: "👖"
        case .shorts: "🩳"
        case .dresses: "👗"
        case .activewear: "🏃"
        case .sleepwear: "😴"
        case .underwear: "🩲"
        case .bras: "👙"
        case .socks: "🧦"
        case .swimwear: "🩱"
        case .shoes: "👟"
        case .boots: "🥾"
        case .hats: "🧢"
        case .coldWeather: "🧣"
        case .bags: "👜"
        case .jewelry: "⌚️"
        case .accessories: "🕶️"
        case .otherClothing: "🏷️"
        case .thing: "📦"
        }
    }

    var tint: Color {
        switch self {
        case .tees, .shirts: .blue
        case .knitwear, .outerwear, .suits: .brown
        case .pants, .shorts: .indigo
        case .dresses: .pink
        case .activewear: .green
        case .sleepwear: .purple
        case .underwear, .bras, .socks: .teal
        case .swimwear: .cyan
        case .shoes, .boots: .orange
        case .hats, .coldWeather: .red
        case .bags, .jewelry, .accessories: .yellow
        case .otherClothing: .gray
        case .thing: .mint
        }
    }

    /// Short name for the home grid, where space is tight.
    var shortTitle: String {
        switch self {
        case .tees: "Tees"
        case .knitwear: "Knitwear"
        case .outerwear: "Outerwear"
        case .suits: "Tailoring"
        case .pants: "Pants"
        case .dresses: "Dresses"
        case .coldWeather: "Scarves"
        case .jewelry: "Jewelry"
        case .accessories: "Accessories"
        case .otherClothing: "Other"
        default: title
        }
    }

    /// The pastel behind the category's icon, with a deeper dark-mode partner.
    var pastel: Color {
        switch self {
        case .tees, .shirts: Color(light: 0xFFD9C9, dark: 0x4A2C22)
        case .knitwear, .suits: Color(light: 0xF3E3C3, dark: 0x41372A)
        case .outerwear, .activewear: Color(light: 0xD9F0DF, dark: 0x233B2C)
        case .pants, .shorts, .sleepwear: Color(light: 0xE7DDFB, dark: 0x342C48)
        case .socks, .underwear, .bras, .swimwear: Color(light: 0xD7E6FF, dark: 0x22314A)
        case .shoes, .boots: Color(light: 0xFFE9A8, dark: 0x45391C)
        case .dresses, .hats, .coldWeather: Color(light: 0xFFD6E2, dark: 0x4A2433)
        case .bags, .jewelry, .accessories, .otherClothing, .thing: Color(light: 0xE9E5DE, dark: 0x34312C)
        }
    }

    var isClothing: Bool { self != .thing }

    /// Head nouns that identify the category. Matched against the *last*
    /// matching word of a phrase, since English puts the head noun last
    /// ("blue linen collared shirt" → shirt, "shirt jacket" → jacket).
    /// Words are stored stemmed (see `TextKit.stem`).
    var keywords: [String] {
        switch self {
        case .tees: ["tee", "tshirt", "t-shirt", "t shirt", "tank", "tank top", "graphic tee", "longsleeve", "long sleeve"]
        case .shirts: ["shirt", "button down", "button up", "buttondown", "oxford", "flannel", "polo", "blouse", "henley", "overshirt"]
        case .knitwear: ["sweater", "hoodie", "jumper", "cardigan", "crewneck", "crew neck", "sweatshirt", "pullover", "quarter zip", "fleece", "knit", "turtleneck"]
        case .outerwear: ["jacket", "coat", "trench", "parka", "puffer", "bomber", "windbreaker", "overcoat", "peacoat", "anorak", "raincoat", "shacket", "vest", "gilet", "shell", "down jacket"]
        case .suits: ["suit", "blazer", "sport coat", "sportcoat", "tuxedo", "tux"]
        case .pants: ["pant", "jean", "trouser", "chino", "slack", "jogger", "sweatpant", "legging", "cargo", "denim", "corduroy"]
        case .shorts: ["short", "trunk"]
        case .dresses: ["dress", "skirt", "gown", "jumpsuit", "romper"]
        case .activewear: ["activewear", "gym", "jersey", "running", "sports top", "rash guard", "rashguard"]
        case .sleepwear: ["pajama", "pyjama", "pj", "robe", "nightgown", "sleepwear", "loungewear"]
        case .underwear: ["underwear", "boxer", "brief", "boxer brief", "panty", "panties", "undershirt", "thong"]
        case .bras: ["bra", "bralette", "sports bra", "lingerie"]
        case .socks: ["sock"]
        case .swimwear: ["swimsuit", "bikini", "swim", "swimwear", "boardshort", "speedo", "swim trunk"]
        case .shoes: ["shoe", "sneaker", "trainer", "loafer", "oxfords", "derby", "heel", "sandal", "slide", "flip flop", "flipflop", "slipper", "mule", "clog", "flat", "jordan", "air force", "yeezy"]
        case .boots: ["boot", "chelsea", "rain boot", "hiking boot"]
        case .hats: ["hat", "cap", "beanie", "beret", "bucket hat", "visor", "fedora", "baseball cap"]
        case .coldWeather: ["scarf", "glove", "mitten", "earmuff", "balaclava", "neck gaiter"]
        case .bags: ["bag", "backpack", "tote", "purse", "handbag", "duffel", "duffle", "wallet", "briefcase", "suitcase", "fanny pack", "clutch"]
        case .jewelry: ["watch", "ring", "necklace", "bracelet", "earring", "chain", "pendant", "cufflink"]
        case .accessories: ["belt", "tie", "bowtie", "bow tie", "sunglass", "glass", "suspender", "pocket square", "umbrella"]
        case .otherClothing: []
        case .thing: []
        }
    }

    static var clothing: [ItemCategory] { allCases.filter(\.isClothing) }
}
