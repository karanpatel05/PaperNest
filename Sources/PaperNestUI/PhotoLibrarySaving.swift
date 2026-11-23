import Foundation
import UniformTypeIdentifiers
#if os(iOS)
import Photos
#endif

/// Where saved pictures go: the device's photo library, asked for add-only
/// access (PaperNest never reads it), or a stand-in in tests.
protocol PhotoLibraryWriting: Sendable {
    /// Whether PaperNest may add photos; asks the first time.
    func requestAddAccess() async -> Bool
    /// Adds each picture as its own photo, in order, all in one change: every
    /// one of them is added, or none.
    func add(_ pictures: [URL]) async throws
}

enum SaveToPhotosResult: Equatable, Sendable {
    case saved(Int)
    /// Photos access is off for PaperNest.
    case denied
    /// None of the files is a picture.
    case nothingToSave
    case failed
}

enum SaveToPhotos {
    /// The files Photos can take: pictures, by their extension.
    static func pictures(in files: [URL]) -> [URL] {
        files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    }

    static func save(_ files: [URL], to library: any PhotoLibraryWriting) async -> SaveToPhotosResult {
        let pictures = pictures(in: files)
        guard !pictures.isEmpty else { return .nothingToSave }
        guard await library.requestAddAccess() else { return .denied }
        do {
            try await library.add(pictures)
            return .saved(pictures.count)
        } catch {
            return .failed
        }
    }
}

#if os(iOS)
/// The device's photo library, add-only.
struct DevicePhotoLibrary: PhotoLibraryWriting {
    func requestAddAccess() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            return status == .authorized || status == .limited
        default:
            return false
        }
    }

    /// Hands Photos the bytes rather than the files' paths: with add-only
    /// access the photo service may not be able to open a file in this app's
    /// temporary folder, and it then calls the picture invalid
    /// (`PHPhotosErrorDomain` 3302, seen in the Simulator on 2026-11-23).
    func add(_ pictures: [URL]) async throws {
        let contents = try pictures.map { try Data(contentsOf: $0) }
        try await PHPhotoLibrary.shared().performChanges {
            for data in contents {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
        }
    }
}
#endif
