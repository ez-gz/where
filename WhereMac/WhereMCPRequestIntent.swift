import AppIntents
import Foundation
import SwiftData

struct WhereMCPRequestIntent: AppIntent {
    static let title: LocalizedStringResource = "Where MCP Request"
    static let description = IntentDescription("Processes a versioned inventory request and returns JSON.")

    @Parameter(title: "Request JSON")
    var requestJSON: String

    static var parameterSummary: some ParameterSummary {
        Summary("Process where MCP request \(\.$requestJSON)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let store = WhereMacStore.shared
        let response = InventoryRequest.respond(to: requestJSON, storeMode: store.mode) {
            guard let container = store.container else { throw InventoryRequest.Failure.unavailable }
            return InventoryRequest(context: ModelContext(container))
        }
        return .result(value: response)
    }
}
