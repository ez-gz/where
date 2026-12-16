import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useAppleIntelligence") private var useAppleIntelligence = true
    @Query private var items: [Item]
    @Query private var places: [Place]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if IntelligenceSupport.isAvailable {
                        Toggle("Use Apple Intelligence", isOn: $useAppleIntelligence)
                    }
                } footer: {
                    Text(IntelligenceSupport.statusText)
                }

                Section("Sync") {
                    LabeledContent("Storage", value: "On device; iCloud when available")
                    LabeledContent("Things", value: "\(items.count)")
                    LabeledContent("Places", value: "\(places.count)")
                }

                Section("Things to say") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach([
                            "my Burberry jacket is at my grandparents'",
                            "6 pairs of black socks are in the dresser",
                            "my trench coat is here",
                            "where's my trench coat?",
                            "how many socks do I have?",
                            "what's at grandma's?",
                            "I lost 2 pairs of black socks",
                            "found my black socks",
                            "what's missing?",
                            "got rid of my old hoodie",
                        ], id: \.self) { Text("“\($0)”").font(.subheadline) }
                    }
                    .padding(.vertical, 4)
                }

                Section("Siri and Shortcuts") {
                    Text("Say “Where's my trench coat in where” or “Move my trench coat in where”. Both also show up in the Shortcuts app and Spotlight.")
                        .font(.subheadline)
                }
            }
            .paperBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
