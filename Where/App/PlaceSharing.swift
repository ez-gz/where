import CloudKit
import Foundation
import Observation
import SwiftData

enum SharingError: LocalizedError {
    case invalidPlace
    case linkUnavailable
    case busy
    case placeTooLarge
    case accountChanged

    var errorDescription: String? {
        switch self {
        case .invalidPlace: "The shared place contains inventory that where can't open."
        case .linkUnavailable: "The invitation link isn't available. Try again in a moment."
        case .busy: "Sharing is syncing right now. Try again in a moment."
        case .placeTooLarge: "This place is too large to sync. Try removing some item photos."
        case .accountChanged: "Sign in to iCloud to use place sharing."
        }
    }
}

@MainActor
@Observable
final class PlaceSharing {
    static let shared = PlaceSharing()
    static let containerID = "iCloud.com.ezgz.where"
    private static let zonePrefix = "WherePlace-v1-"
    private static let snapshotRecordName = "inventory"
    private static let deletionKey = "pendingSharedPlaceDeletions"

    struct Guest: Identifiable {
        let id: CKRecordZone.ID
        let container: ModelContainer
        let place: Place
    }

    private struct SyncState: Codable {
        let tag: String?
        let snapshot: SharedPlaceSnapshot
    }

    private(set) var guests: [Guest] = []
    var errorMessage: String?
    @ObservationIgnored private(set) var cloud: CKContainer?
    @ObservationIgnored private var ownerContext: ModelContext?
    @ObservationIgnored private var account: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var invitationsInProgress = Set<CKRecord.ID>()
    @ObservationIgnored private var ownedShareInProgress = false

    func configure(_ context: ModelContext) {
        ownerContext = context
        if context.container.configurations.contains(where: { $0.cloudKitContainerIdentifier == Self.containerID }) {
            cloud = CKContainer(identifier: Self.containerID)
        }
    }

    func accountDidChange() {
        generation += 1
        account = nil
        guests = []
    }

    func refreshWhileActive() async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
        }
    }

    func placeDeleted(_ id: UUID) {
        var ids = pendingDeletions
        ids.insert(id.uuidString)
        UserDefaults.standard.set(Array(ids), forKey: Self.deletionKey)
        Task { await refresh() }
    }

    func makeShare(for place: Place) async throws -> CKShare {
        guard let cloud else { throw SharingError.accountChanged }
        guard !ownedShareInProgress else { throw SharingError.busy }
        ownedShareInProgress = true
        defer { ownedShareInProgress = false }
        let epoch = generation
        let user = try await identifyAccount(in: cloud, epoch: epoch)
        let database = cloud.privateCloudDatabase
        let zoneID = Self.zoneID(for: place.uid)
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
        let zone: CKRecordZone?
        do { zone = try await database.recordZone(for: zoneID) }
        catch where Self.isMissing(error) { zone = nil }
        try checkAccount(epoch)
        if zone?.share != nil, let share = try await database.record(for: shareID) as? CKShare {
            try checkAccount(epoch)
            if share.publicPermission != .readWrite {
                share.publicPermission = .readWrite
                return try await database.save(share) as? CKShare ?? share
            }
            guard share.url != nil else { throw SharingError.linkUnavailable }
            return share
        }
        if zone == nil { _ = try await database.save(CKRecordZone(zoneID: zoneID)) }
        try checkAccount(epoch)
        guard !place.isDeleted else { throw SharingError.invalidPlace }
        let snapshot = SharedPlaceSnapshot(place)
        try snapshot.validate(placeID: place.uid)
        let recordID = Self.snapshotID(in: zoneID)
        let record = try await fetchRecord(recordID, in: database, keys: []) ??
            CKRecord(recordType: "WhereSharedPlace", recordID: recordID)
        let share = CKShare(recordZoneID: zoneID)
        share[CKShare.SystemFieldKey.title] = snapshot.name as CKRecordValue
        share.publicPermission = .readWrite
        let file = try Self.makeAsset(snapshot)
        defer { try? FileManager.default.removeItem(at: file) }
        record["snapshot"] = CKAsset(fileURL: file)
        try checkAccount(epoch)
        guard !place.isDeleted else { throw SharingError.invalidPlace }
        let result = try await database.modifyRecords(saving: [record, share], deleting: [])
        guard let saved = try result.saveResults[share.recordID]?.get() as? CKShare, saved.url != nil,
              let savedRecord = try result.saveResults[recordID]?.get() else { throw SharingError.linkUnavailable }
        try checkAccount(epoch)
        let directory = try directory(for: zoneID, user: user, guest: false)
        try writeState(SyncState(tag: savedRecord.recordChangeTag, snapshot: snapshot), in: directory)
        return saved
    }

    func accept(_ metadata: CKShare.Metadata) async {
        let id = metadata.share.recordID
        guard metadata.containerIdentifier == Self.containerID, id.recordName == CKRecordNameZoneWideShare,
              Self.placeID(in: id.zoneID) != nil, invitationsInProgress.insert(id).inserted else { return }
        defer { invitationsInProgress.remove(id) }
        do {
            guard let cloud else { throw SharingError.accountChanged }
            if metadata.participantStatus == .pending {
                let result = try await cloud.accept([metadata])
                guard try result[metadata]?.get() != nil else { throw SharingError.linkUnavailable }
            }
            await refresh()
        } catch {
            errorMessage = "Couldn't accept the place invitation. \(error.localizedDescription)"
        }
    }

    func refresh() async {
        guard !syncing, !ownedShareInProgress, let ownerContext, let cloud else { return }
        syncing = true
        defer { syncing = false }
        let epoch = generation
        do {
            let user = try await identifyAccount(in: cloud, epoch: epoch)
            async let owned = cloud.privateCloudDatabase.allRecordZones()
            async let incoming = cloud.sharedCloudDatabase.allRecordZones()
            if let zones = try? await owned {
                try checkAccount(epoch)
                await refreshOwned(zones, database: cloud.privateCloudDatabase, context: ownerContext, user: user, epoch: epoch)
            }
            if let zones = try? await incoming {
                try checkAccount(epoch)
                await refreshGuests(zones, database: cloud.sharedCloudDatabase, user: user, epoch: epoch)
            }
        } catch {
            if (error as? CKError)?.code == .notAuthenticated { accountDidChange() }
        }
    }

    private func refreshOwned(_ zones: [CKRecordZone], database: CKDatabase, context: ModelContext, user: String, epoch: Int) async {
        let placeZones = zones.filter { Self.placeID(in: $0.zoneID) != nil }
        let deletions = pendingDeletions
        var processed = Set<String>()
        let places: [Place]
        do { places = try context.fetch(FetchDescriptor<Place>()) }
        catch { return }
        for zone in placeZones {
            guard let id = Self.placeID(in: zone.zoneID), !ownedShareInProgress else { continue }
            do {
                try checkAccount(epoch)
                let directory = try directory(for: zone.zoneID, user: user, guest: false)
                if deletions.contains(id.uuidString) {
                    _ = try await database.deleteRecordZone(withID: zone.zoneID)
                    try checkAccount(epoch)
                    try? FileManager.default.removeItem(at: directory)
                    processed.insert(id.uuidString)
                } else if zone.share == nil {
                    try? FileManager.default.removeItem(at: directory)
                } else if let place = places.first(where: { $0.uid == id && !$0.isDeleted }) {
                    try await reconcile(zone: zone.zoneID, database: database, directory: directory,
                                        context: context, place: place, isGuest: false, epoch: epoch)
                }
            } catch { reportSyncError(error) }
        }
        guard generation == epoch, !Task.isCancelled else { return }
        let existing = Set(placeZones.compactMap { Self.placeID(in: $0.zoneID)?.uuidString })
        let completed = deletions.subtracting(existing).union(processed)
        if !completed.isEmpty {
            UserDefaults.standard.set(Array(pendingDeletions.subtracting(completed)), forKey: Self.deletionKey)
        }
    }

    private func refreshGuests(_ zones: [CKRecordZone], database: CKDatabase, user: String, epoch: Int) async {
        let received = zones.map(\.zoneID).filter { Self.placeID(in: $0) != nil }
        try? pruneGuestCache(keeping: received + guests.map(\.id), user: user)
        guests.removeAll { !received.contains($0.id) }
        for id in received {
            do {
                try checkAccount(epoch)
                let directory = try directory(for: id, user: user, guest: true)
                let container: ModelContainer
                if let guest = guests.first(where: { $0.id == id }) {
                    container = guest.container
                } else {
                    let schema = Schema(WhereSchema.models)
                    let config = ModelConfiguration(schema: schema, url: directory.appendingPathComponent("Inventory.store"),
                                                    cloudKitDatabase: .none)
                    container = try ModelContainer(for: schema, configurations: config)
                }
                let context = container.mainContext
                let place = try context.fetch(FetchDescriptor<Place>()).first
                try await reconcile(zone: id, database: database, directory: directory,
                                    context: context, place: place, isGuest: true, epoch: epoch)
                if !guests.contains(where: { $0.id == id }), let place = try context.fetch(FetchDescriptor<Place>()).first {
                    guests.append(Guest(id: id, container: container, place: place))
                }
            } catch {
                if Self.isMissing(error) || (error as? CKError)?.code == .permissionFailure {
                    guests.removeAll { $0.id == id }
                } else {
                    reportSyncError(error)
                }
            }
        }
    }

    private func reconcile(zone: CKRecordZone.ID, database: CKDatabase, directory: URL,
                           context: ModelContext, place: Place?, isGuest: Bool, epoch: Int) async throws {
        guard let id = Self.placeID(in: zone) else { throw SharingError.invalidPlace }
        let state = try readState(in: directory)
        let recordID = Self.snapshotID(in: zone)
        guard var record = try await fetchRecord(recordID, in: database, keys: []) else { throw CKError(.unknownItem) }
        try checkAccount(epoch)
        let remote: SharedPlaceSnapshot
        if let state, record.recordChangeTag == state.tag {
            remote = state.snapshot
        } else {
            record = try await database.record(for: recordID)
            guard let url = (record["snapshot"] as? CKAsset)?.fileURL else { throw SharingError.invalidPlace }
            remote = try PropertyListDecoder().decode(SharedPlaceSnapshot.self, from: Data(contentsOf: url))
            try remote.validate(placeID: id)
        }
        try checkAccount(epoch)
        guard isGuest || !ownedShareInProgress else { return }
        if let place, place.isDeleted { return }
        let local = place.map(SharedPlaceSnapshot.init)
        let merged: SharedPlaceSnapshot
        if let state, let local {
            merged = state.snapshot.merging(local: local, remote: remote)
        } else if let local, !isGuest {
            // A second owner device may still be importing its private iCloud
            // store. Don't treat missing shared data there as a deletion.
            var initial = remote
            initial.spots += local.spots.filter { spot in !remote.spots.contains { $0.id == spot.id } }
            initial.items += local.items.filter { item in !remote.items.contains { $0.id == item.id } }
            initial.spots.sort { $0.id.uuidString < $1.id.uuidString }
            initial.items.sort { $0.id.uuidString < $1.id.uuidString }
            merged = initial
        } else {
            merged = remote
        }
        if local != merged { _ = try merged.apply(to: context, existing: place) }
        // Persist the server version before sending. If the process exits after
        // the server saves, the next comparison recovers the common version.
        if state?.tag != record.recordChangeTag || state == nil {
            try writeState(SyncState(tag: record.recordChangeTag, snapshot: remote), in: directory)
        }
        if merged != remote {
            try merged.validate(placeID: id)
            let file = try Self.makeAsset(merged)
            defer { try? FileManager.default.removeItem(at: file) }
            record["snapshot"] = CKAsset(fileURL: file)
            let result = try await database.modifyRecords(saving: [record], deleting: [])
            guard let saved = try result.saveResults[recordID]?.get() else { throw SharingError.linkUnavailable }
            try checkAccount(epoch)
            try writeState(SyncState(tag: saved.recordChangeTag, snapshot: merged), in: directory)
        }
    }

    private func identifyAccount(in cloud: CKContainer, epoch: Int) async throws -> String {
        let user = try await cloud.userRecordID().recordName
        try checkAccount(epoch)
        if account != user {
            guests = []
            account = user
        }
        return user
    }

    private func checkAccount(_ epoch: Int) throws {
        try Task.checkCancellation()
        guard epoch == generation else { throw SharingError.accountChanged }
    }

    private var pendingDeletions: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.deletionKey) ?? [])
    }

    private func directory(for zone: CKRecordZone.ID, user: String, guest: Bool) throws -> URL {
        var directory = cacheDirectory(user: user, guest: guest)
            .appendingPathComponent(zoneCacheName(zone), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var backup = URLResourceValues()
        backup.isExcludedFromBackup = true
        try directory.setResourceValues(backup)
        return directory
    }

    private func pruneGuestCache(keeping zones: [CKRecordZone.ID], user: String) throws {
        let directory = cacheDirectory(user: user, guest: true)
        let keep = Set(zones.map(zoneCacheName))
        let children = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for child in children where !keep.contains(child.lastPathComponent) {
            try FileManager.default.removeItem(at: child)
        }
    }

    private func cacheDirectory(user: String, guest: Bool) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("SharedPlaces", isDirectory: true)
            .appendingPathComponent(cacheName(user), isDirectory: true)
            .appendingPathComponent(guest ? "received" : "owned", isDirectory: true)
    }

    private func zoneCacheName(_ zone: CKRecordZone.ID) -> String {
        cacheName(zone.ownerName + "/" + zone.zoneName)
    }

    private func cacheName(_ value: String) -> String {
        Data(value.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
    }

    private func readState(in directory: URL) throws -> SyncState? {
        let file = directory.appendingPathComponent("ServerState.plist")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try PropertyListDecoder().decode(SyncState.self, from: Data(contentsOf: file))
    }

    private func writeState(_ state: SyncState, in directory: URL) throws {
        try PropertyListEncoder().encode(state).write(to: directory.appendingPathComponent("ServerState.plist"), options: .atomic)
    }

    private func fetchRecord(_ id: CKRecord.ID, in database: CKDatabase, keys: [String]) async throws -> CKRecord? {
        do { return try await database.records(for: [id], desiredKeys: keys)[id]?.get() }
        catch where Self.isMissing(error) { return nil }
    }

    private func reportSyncError(_ error: Error) {
        if let error = error as? SharingError, case .placeTooLarge = error, errorMessage == nil {
            errorMessage = error.localizedDescription
        }
    }

    private static func zoneID(for id: UUID) -> CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zonePrefix + id.uuidString, ownerName: CKCurrentUserDefaultName)
    }

    private static func placeID(in zone: CKRecordZone.ID) -> UUID? {
        guard zone.zoneName.hasPrefix(zonePrefix) else { return nil }
        return UUID(uuidString: String(zone.zoneName.dropFirst(zonePrefix.count)))
    }

    private static func snapshotID(in zone: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: snapshotRecordName, zoneID: zone)
    }

    private static func isMissing(_ error: Error) -> Bool {
        guard let code = (error as? CKError)?.code else { return false }
        return code == .unknownItem || code == .zoneNotFound || code == .userDeletedZone
    }

    private static func makeAsset(_ snapshot: SharedPlaceSnapshot) throws -> URL {
        let data = try PropertyListEncoder().encode(snapshot)
        guard data.count < 45_000_000 else { throw SharingError.placeTooLarge }
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file, options: .atomic)
        return file
    }
}
