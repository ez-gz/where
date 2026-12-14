import SwiftUI
import UIKit
import PhotosUI

/// Downscales photos before they're stored, so iCloud sync stays quick.
enum PhotoKit {
    static func prepare(_ image: UIImage) -> (photo: Data?, thumbnail: Data?) {
        (resized(image, maxSide: 1400)?.jpegData(compressionQuality: 0.8),
         resized(image, maxSide: 320)?.jpegData(compressionQuality: 0.75))
    }

    static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage? {
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// Camera capture. Falls back gracefully on the simulator (no camera).
struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

/// Photo field for the item editor: take a photo or pick one.
struct PhotoField: View {
    @Binding var photo: Data?
    @Binding var thumbnail: Data?
    let category: ItemCategory

    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                if let data = thumbnail ?? photo, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    CategoryTile(category: category, size: 84)
                    Image(systemName: "camera.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 26, height: 26)
                        .background(Theme.surface, in: Circle())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(6)
                }
            }
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                if CameraPicker.isAvailable {
                    Button { showCamera = true } label: { Label("Take photo", systemImage: "camera") }
                }
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Choose photo", systemImage: "photo.on.rectangle")
                }
                if photo != nil {
                    Button(role: .destructive) {
                        photo = nil
                        thumbnail = nil
                    } label: { Label("Remove", systemImage: "trash") }
                }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
        }
        .padding(.vertical, 4)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in store(image) }.ignoresSafeArea()
        }
        .onChange(of: pickerItem) { _, newValue in
            guard let newValue else { return }
            Task {
                if let data = try? await newValue.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    store(image)
                }
                pickerItem = nil
            }
        }
    }

    private func store(_ image: UIImage) {
        let prepared = PhotoKit.prepare(image)
        photo = prepared.photo
        thumbnail = prepared.thumbnail
    }
}
