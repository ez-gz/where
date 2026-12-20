import CloudKit
import SwiftData
import SwiftUI

struct SharedPlaceRoute: Hashable {
    let zone: CKRecordZone.ID
}

struct SharedPlaceDestination: View {
    let route: SharedPlaceRoute
    @Environment(PlaceSharing.self) private var sharing

    var body: some View {
        if let guest = sharing.guests.first(where: { $0.id == route.zone }) {
            PlaceDetailView(place: guest.place, isSharedWithMe: true)
                .modelContainer(guest.container)
        } else {
            ContentUnavailableView("Place unavailable", systemImage: "person.2.slash",
                                   description: Text("You no longer have access to this shared place."))
        }
    }
}

struct PlaceInvitation: Identifiable {
    let share: CKShare
    let url: URL
    let cloud: CKContainer
    var id: CKRecord.ID { share.recordID }
}

struct PlaceInvitationView: View {
    let invitation: PlaceInvitation
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var managesAccess = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ShareLink(item: invitation.url, preview: SharePreview(name)) {
                        Label("Share invitation link", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        managesAccess = true
                    } label: {
                        Label("Manage access", systemImage: "person.2")
                    }
                } footer: {
                    Text("Anyone with this link can open and edit this place, its spots and its items.")
                }
            }
            .navigationTitle("Invite to \(name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented: $managesAccess) {
                PlaceAccessController(share: invitation.share, cloud: invitation.cloud, name: name) { dismiss() }
            }
        }
    }
}

private struct PlaceAccessController: UIViewControllerRepresentable {
    let share: CKShare
    let cloud: CKContainer
    let name: String
    let onStop: () -> Void

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(share: share, container: cloud)
        controller.delegate = context.coordinator
        controller.availablePermissions = [.allowPublic, .allowReadWrite]
        return controller
    }

    func updateUIViewController(_ controller: UICloudSharingController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(name: name, onStop: onStop) }

    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        let name: String
        let onStop: () -> Void

        init(name: String, onStop: @escaping () -> Void) {
            self.name = name
            self.onStop = onStop
        }

        func itemTitle(for controller: UICloudSharingController) -> String? { name }

        func cloudSharingControllerDidStopSharing(_ controller: UICloudSharingController) {
            onStop()
        }

        func cloudSharingController(_ controller: UICloudSharingController, failedToSaveShareWithError error: Error) {
            PlaceSharing.shared.errorMessage = error.localizedDescription
        }
    }
}
