import SwiftUI
import UIKit
import PhotosUI
import AVFoundation

private struct PhotoEntry: Identifiable {
    var id: UUID
    var image: UIImage
}

/// The editor holds staged bytes until the entire register commits. A replacement
/// always gets a fresh key. Cancelling leaves the saved evidence untouched.
enum CaptureStaging {
    static func replace(_ id: UUID, with bytes: Data, keys: inout [UUID], pending: inout [UUID: Data]) {
        guard let i = keys.firstIndex(of: id) else { return }
        let replacement = UUID()
        pending[replacement] = bytes
        keys[i] = replacement
        pending.removeValue(forKey: id)
    }

    static func image(_ key: UUID, pending: [UUID: Data], path: URL) -> UIImage? {
        if let bytes = pending[key] { return UIImage(data: bytes) }
        return UIImage(contentsOfFile: path.path)
    }
}

struct CaptureComparison: View {
    @EnvironmentObject private var ledger: PunchLedger
    let before: UUID?
    let after: UUID?
    let pending: [UUID: Data]

    var body: some View {
        HStack(spacing: 8) {
            side("Before", key: before)
            side("After", key: after)
        }
    }

    private func side(_ label: String, key: UUID?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.caption.bold()).foregroundStyle(.secondary)
            ZStack {
                Color.paper
                if let key, let image = CaptureStaging.image(key, pending: pending, path: ledger.file(key)) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel(Text(label + " photo"))
                } else {
                    Text(key == nil ? "No photo" : "Missing photo").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 118)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }
}

struct CapturePhotoStrip: View {
    @EnvironmentObject private var ledger: PunchLedger
    @Binding var keys: [UUID]
    @Binding var pending: [UUID: Data]
    @Binding var working: Bool
    @State private var selection: [PhotosPickerItem] = []
    @State private var camera = false
    @State private var editing: PhotoEntry?
    @State private var trouble: String?
    private let limit = 4

    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
        && Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if working {
                ProgressView("Preparing photos…").frame(minHeight: 46)
            } else if keys.count < limit {
                HStack(spacing: 8) {
                    if cameraAvailable {
                        Button(action: openCamera) {
                            Label("Camera", systemImage: "camera.fill")
                                .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 46)
                                .background(Color.signal, in: RoundedRectangle(cornerRadius: 12))
                        }.foregroundStyle(Color.steel)
                    }
                    PhotosPicker(selection: $selection, maxSelectionCount: limit - keys.count,
                                 selectionBehavior: .ordered, matching: .images) {
                        Label("Photos", systemImage: "photo.on.rectangle")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 46)
                            .background(cameraAvailable ? Color.paper : Color.signal, in: RoundedRectangle(cornerRadius: 12))
                    }.foregroundStyle(Color.steel)
                }.buttonStyle(.plain)
            }

            if !keys.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 8)], spacing: 8) {
                    ForEach(keys, id: \.self) { key in
                        tile(key)
                    }
                }.disabled(working)
                HStack {
                    Text("Tap to mark up or remove")
                    Spacer()
                    Text("\(keys.count) / \(limit)").monospacedDigit()
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .onChange(of: selection) { _, chosen in importPhotos(chosen) }
        .fullScreenCover(isPresented: $camera) {
            SiteCamera { photo in
                camera = false
                if let photo {
                    do { add(try PhotoCodec.encode(photo)) }
                    catch { trouble = error.localizedDescription }
                }
            }.ignoresSafeArea()
        }
        .sheet(item: $editing) { current in
            CaptureMarkup(image: current.image, replace: { bytes in
                var updatedKeys = keys
                var staged = pending
                CaptureStaging.replace(current.id, with: bytes, keys: &updatedKeys, pending: &staged)
                pending = staged
                keys = updatedKeys
            }, remove: { discard(current.id) })
        }
        .problem($trouble)
    }

    @ViewBuilder
    private func tile(_ key: UUID) -> some View {
        if let picture = CaptureStaging.image(key, pending: pending, path: ledger.file(key)) {
            Button {
                editing = PhotoEntry(id: key, image: picture)
            } label: {
                Color.paper
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        Image(uiImage: picture).resizable().scaledToFill()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "pencil.circle.fill").font(.title3)
                            .foregroundStyle(.white, Color.steel).padding(4)
                    }
            }.accessibilityLabel("View or mark up photo").buttonStyle(.plain)
        } else {
            Button("Remove missing photo", role: .destructive) { discard(key) }
                .font(.caption)
        }
    }

    private func openCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: camera = true
        case .notDetermined:
            working = true
            Task { @MainActor in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                working = false
                if granted { camera = true }
                else { trouble = "Camera access is off. Choose Photos or allow camera access in Settings." }
            }
        default:
            trouble = "Camera access is off. Choose Photos or allow camera access in Settings."
        }
    }

    private func importPhotos(_ chosen: [PhotosPickerItem]) {
        guard !chosen.isEmpty, !working else { return }
        working = true
        Task { @MainActor in
            defer { selection = []; working = false }
            var failed = 0
            for entry in chosen {
                do {
                    guard let bytes = try await entry.loadTransferable(type: Data.self) else {
                        throw PhotoFailure.unavailable
                    }
                    let jpeg = try await Task.detached(priority: .userInitiated) {
                        try PhotoCodec.shrink(bytes)
                    }.value
                    add(jpeg)
                } catch { failed += 1 }
            }
            if failed > 0 {
                trouble = "Imported \(chosen.count - failed) of \(chosen.count) photos. Check the missing photos and try again."
            }
        }
    }

    private func add(_ data: Data) {
        guard keys.count < limit else { return }
        let key = UUID()
        pending[key] = data
        keys.append(key)
    }

    private func discard(_ key: UUID) {
        keys.removeAll { $0 == key }
        pending.removeValue(forKey: key)
    }
}

private struct SiteCamera: UIViewControllerRepresentable {
    let completion: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let completion: (UIImage?) -> Void
        init(_ completion: @escaping (UIImage?) -> Void) { self.completion = completion }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            completion(info[.originalImage] as? UIImage)
        }
    }
}
