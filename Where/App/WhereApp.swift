import CloudKit
import SwiftUI
import SwiftData

@main
struct WhereApp: App {
    @UIApplicationDelegateAdaptor(WhereAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    let container: ModelContainer
    private let sharing = PlaceSharing.shared

    init() {
        container = WhereStore.makeContainer()
        WhereStore.shared = container
        sharing.configure(container.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            WhereHomeView()
                .environment(sharing)
                .tint(Theme.accent)
                .task(id: scenePhase) {
                    if scenePhase == .active { await sharing.refreshWhileActive() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
                    sharing.accountDidChange()
                    Task { await sharing.refresh() }
                }
                .alert("Place sharing", isPresented: Binding(
                    get: { sharing.errorMessage != nil },
                    set: { if !$0 { sharing.errorMessage = nil } }
                )) {
                    Button("OK", role: .cancel) { sharing.errorMessage = nil }
                } message: {
                    Text(sharing.errorMessage ?? "")
                }
                .task {
                    WhereStore.seedIfNeeded(container.mainContext)
                    // Teaches Siri the names of your items for "Where's my … in where".
                    WhereShortcuts.updateAppShortcutParameters()
                }
        }
        .modelContainer(container)
    }
}

enum WhereStore {
    /// Shared with App Intents, which run outside the view tree.
    nonisolated(unsafe) static var shared: ModelContainer?

    static func makeContainer() -> ModelContainer {
        let schema = Schema(WhereSchema.models)
        // .automatic uses the iCloud container from the entitlements. Without
        // iCloud signing (e.g. a free Apple account) it falls back below.
        do {
            let cloud = ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)
            return try ModelContainer(for: schema, configurations: cloud)
        } catch {
            print("where: iCloud store unavailable, using local storage. \(error)")
            let local = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
            do {
                return try ModelContainer(for: schema, configurations: local)
            } catch {
                fatalError("where: could not open storage: \(error)")
            }
        }
    }

    static func sharedContainer() -> ModelContainer {
        if let shared { return shared }
        let container = makeContainer()
        shared = container
        return container
    }

    /// First launch: a Home place with a closet and a dresser. It's an ordinary
    /// place you can rename or delete. Waits a moment so a second device can
    /// receive the first device's Home from iCloud instead of making another.
    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        let key = "didSeedHome"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !UserDefaults.standard.bool(forKey: key) else { return }
            UserDefaults.standard.set(true, forKey: key)
            let count = (try? context.fetchCount(FetchDescriptor<Place>())) ?? 0
            guard count == 0 else { return }
            let home = Place(name: "Home", emoji: "🏠", aliases: "house, apartment, my place")
            context.insert(home)
            context.insert(Spot(name: "Closet", place: home, sortIndex: 0))
            context.insert(Spot(name: "Dresser", place: home, sortIndex: 1))
            try? context.save()
            UserDefaults.standard.set(home.uid.uuidString, forKey: "currentPlaceUID")
        }
    }
}
