import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Optional enhancement: on iPhones with Apple Intelligence (iOS 26+), the
/// on-device model splits a messy sentence into intent + item + destination,
/// and the baseline parser then matches those phrases against your data.
/// On every other iPhone this does nothing and the baseline parser stands
/// alone. "If the AI models exist, then we have that. If not, then we don't."
enum IntelligenceSupport {

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    /// A short line for Settings explaining what's on.
    static var statusText: String {
        isAvailable ? "Apple Intelligence is on. It helps with sentences the quick parser can't untangle."
                    : "This iPhone doesn't have Apple Intelligence, so where uses its built-in parser."
    }

    static func interpret(_ text: String, parser: WhereParser) async -> WhereCommand? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await AppleIntelligenceParser.interpret(text, parser: parser)
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)

@available(iOS 26.0, *)
@Generable
enum ModelIntent {
    case place
    case find
    case count
    case list
    case missing
    case found
    case delete
    case unknown
}

@available(iOS 26.0, *)
@Generable
struct ModelCommand {
    @Guide(description: "place: the user says where something is or was put. find: asks where something is. count: asks how many. list: asks what is at a place. missing: says something is lost. found: says a lost thing was found. delete: got rid of something.")
    var intent: ModelIntent

    @Guide(description: "The item or kind of item, as the user said it, without words like my or the. Empty if none.")
    var item: String

    @Guide(description: "Where it is, as the user said it, for example 'the hall closet at my grandparents'. 'here' if the user said here. Empty if none.")
    var destination: String

    @Guide(description: "How many, if the user gave a number. 0 otherwise.")
    var quantity: Int
}

@available(iOS 26.0, *)
enum AppleIntelligenceParser {
    static func interpret(_ text: String, parser: WhereParser) async -> WhereCommand? {
        let places = parser.index.places.map(\.name).joined(separator: ", ")
        let instructions = """
        You read short notes from someone tracking where their clothes and belongings are. \
        Split each note into what they want, the item, and the place. \
        Copy the item and place words from the note; do not invent new ones. \
        Their places include: \(places.isEmpty ? "none yet" : places).
        """
        let session = LanguageModelSession(instructions: instructions)
        do {
            let response = try await session.respond(to: text, generating: ModelCommand.self)
            return map(response.content, parser: parser)
        } catch {
            return nil
        }
    }

    private static func map(_ c: ModelCommand, parser: WhereParser) -> WhereCommand? {
        let itemWords = TextKit.words(c.item)
        let quantity = c.quantity > 0 ? c.quantity : nil
        switch c.intent {
        case .place:
            guard !c.item.isEmpty, !c.destination.isEmpty else { return nil }
            return parser.placement(itemPhrase: c.item, destinationPhrase: c.destination, quantity: quantity).map(WhereCommand.place)
        case .find:
            guard !itemWords.isEmpty else { return nil }
            return parser.find(itemWords)
        case .count:
            let words = itemWords + (c.destination.isEmpty ? [] : ["at"] + TextKit.words(c.destination))
            return parser.parseCount(words)
        case .list:
            let d = parser.resolveDestination(TextKit.words(c.destination)).destination
            guard d.placeID != nil || d.spotID != nil else { return nil }
            return .list(d, phrase: c.destination)
        case .missing, .found, .delete:
            guard let target = parser.resolveItem(itemWords, allowNew: false) else { return nil }
            switch c.intent {
            case .missing: return .missing(target, count: quantity, phrase: c.item)
            case .found: return .found(target, count: quantity, phrase: c.item)
            default: return .delete(target, phrase: c.item)
            }
        case .unknown:
            return nil
        }
    }
}

#endif
