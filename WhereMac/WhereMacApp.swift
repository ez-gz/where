import SwiftData
import SwiftUI

@main
@MainActor
struct WhereMacApp: App {
    private let store = WhereMacStore.shared

    var body: some Scene {
        Window("where for Mac", id: "status") {
            VStack(alignment: .leading, spacing: 14) {
                Text("where for Mac").font(.largeTitle.bold())
                switch store.mode {
                case .cloudKit:
                    Label("Private iCloud store configured", systemImage: "icloud")
                    Text("Sync is asynchronous. Compare the inventory with where on your iPhone.")
                        .foregroundStyle(.secondary)
                case .localOnly:
                    Label("LOCAL ONLY — changes do not sync", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).bold()
                    Text("This separate inventory is not connected to iCloud. Quit and reopen after fixing signing or iCloud setup.")
                case .unavailable:
                    Label("Store unavailable", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).bold()
                }

                if let container = store.container {
                    InventoryCounts().modelContainer(container)
                }

                Divider()
                Text("Shortcuts setup").font(.headline)
                Text("In Shortcuts, create “Where MCP”. Read the Shortcut Input file with Get Text from Input, pass its text to Where MCP Request, then use Stop and Output with the action result.")
            }
            .padding(24)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
        }
        .windowResizability(.contentSize)
    }
}

private struct InventoryCounts: View {
    @Query private var items: [Item]
    @Query private var places: [Place]

    var body: some View {
        LabeledContent("Inventory", value: "\(items.count) items · \(places.count) places")
    }
}
