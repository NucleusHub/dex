import NucleusUI
import PhotosUI
import SwiftUI

/// Your own picture of a card: for cards the catalog has no picture of, or to show your copy.
struct PhotoRow: View {
    let cardId: String
    let photo: String?
    @Environment(DexStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @State private var picked: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false

    var body: some View {
        NucleusRow(photo == nil ? "Add your photo" : "Your photo", icon: IconTile("camera.fill", tint: .teal)) {
            Menu {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showCamera = true } label: { Label("Take photo", systemImage: "camera") }
                }
                Button { showLibrary = true } label: { Label("Choose from library", systemImage: "photo.on.rectangle") }
                if photo != nil {
                    Button(role: .destructive) { store.updateItem(cardId) { $0.photo = nil } } label: { Label("Remove photo", systemImage: "trash") }
                }
            } label: {
                Image(systemName: photo == nil ? "plus.circle.fill" : "ellipsis.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(.tint)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(photo == nil ? "Add your photo" : "Your photo")
        }
        .photosPicker(isPresented: $showLibrary, selection: $picked, matching: .images)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in save(data) }.ignoresSafeArea()
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                save(try? await item.loadTransferable(type: Data.self))
                picked = nil
            }
        }
    }

    private func save(_ data: Data?) {
        guard let data, let local = CoverFiles.save(data) else {
            navigator.show(String(localized: "Couldn't use that picture."), icon: "exclamationmark.triangle.fill")
            return
        }
        store.updateItem(cardId) { $0.photo = local }
        Haptics.success()
    }
}

/// The system camera, returning the photo as JPEG.
private struct CameraPicker: UIViewControllerRepresentable {
    let done: (Data?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
