import Foundation
import Security
import SwiftData

@MainActor
final class WhereMacStore {
    static let shared = WhereMacStore()
    static let cloudContainer = "iCloud.com.ezgz.where"

    enum Mode: String {
        case cloudKit = "cloudkit_configured"
        case localOnly = "local_only"
        case unavailable
    }

    let container: ModelContainer?
    let mode: Mode

    private init() {
        let schema = Schema(WhereSchema.models)
        let cloud = ModelConfiguration(schema: schema, cloudKitDatabase: .private(Self.cloudContainer))
        if Self.hasCloudKitEntitlement(),
           let cloudStore = try? ModelContainer(for: schema, configurations: cloud) {
            container = cloudStore
            mode = .cloudKit
        } else {
            let local = ModelConfiguration("WhereMacLocalOnly", schema: schema, cloudKitDatabase: .none)
            container = try? ModelContainer(for: schema, configurations: local)
            mode = container == nil ? .unavailable : .localOnly
        }
    }

    private static func hasCloudKitEntitlement() -> Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let services = SecTaskCopyValueForEntitlement(
                task, "com.apple.developer.icloud-services" as CFString, nil
              ) as? [String] else { return false }
        return services.contains("CloudKit")
    }
}
