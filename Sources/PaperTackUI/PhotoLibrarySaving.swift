import Foundation
import UniformTypeIdentifiers
#if os(iOS)
import AVFoundation
import Photos
#endif

/// Where saved pictures go: the device's photo library, asked for add-only
/// access (PaperTack never reads it), or a stand-in in tests.
protocol PhotoLibraryWriting: Sendable {
    /// Whether PaperTack may add photos; asks the first time.
    func requestAddAccess() async -> Bool
    /// Adds each picture or video as its own item, in order, all in one
    /// change: every one of them is added, or none.
    func add(_ media: [URL]) async throws
}

enum SaveToPhotosResult: Equatable, Sendable {
    case saved(Int)
    /// Photos access is off for PaperTack.
    case denied
    /// None of the files is a picture or a video.
    case nothingToSave
    case failed
}

enum SaveToPhotos {
    /// The files Photos can take, by their extension: pictures and videos.
    /// Sound alone is not something Photos keeps.
    static func media(in files: [URL]) -> [URL] {
        files.filter { isPicture($0) || isVideo($0) }
    }

    static func isPicture(_ file: URL) -> Bool {
        UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true
    }

    static func isVideo(_ file: URL) -> Bool {
        UTType(filenameExtension: file.pathExtension)?.conforms(to: .movie) == true
    }

    static func save(_ files: [URL], to library: any PhotoLibraryWriting) async -> SaveToPhotosResult {
        let media = media(in: files)
        guard !media.isEmpty else { return .nothingToSave }
        guard await library.requestAddAccess() else { return .denied }
        do {
            try await library.add(media)
            return .saved(media.count)
        } catch {
            return .failed
        }
    }

    #if os(iOS)
    /// Whether Photos can take this video, by AVFoundation's own answer: a
    /// WebM, say, plays elsewhere but is not something Photos keeps.
    static func photosCanTake(video file: URL) async -> Bool {
        (try? await AVURLAsset(url: file).load(.isCompatibleWithSavedPhotosAlbum)) ?? false
    }
    #endif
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

    /// Hands Photos a picture's bytes rather than its path: with add-only
    /// access the photo service may not be able to open a file in this app's
    /// temporary folder, and it then calls the picture invalid
    /// (`PHPhotosErrorDomain` 3302, seen in the Simulator on 2026-11-23).
    /// A video goes as its file, because it can be far too big to hold in
    /// memory.
    func add(_ media: [URL]) async throws {
        let resources: [Resource] = try media.map { file in
            SaveToPhotos.isVideo(file) ? .video(file) : .picture(try Data(contentsOf: file))
        }
        try await PHPhotoLibrary.shared().performChanges {
            for resource in resources {
                let request = PHAssetCreationRequest.forAsset()
                switch resource {
                case .picture(let data): request.addResource(with: .photo, data: data, options: nil)
                case .video(let file): request.addResource(with: .video, fileURL: file, options: nil)
                }
            }
        }
    }

    private enum Resource: Sendable {
        case picture(Data)
        case video(URL)
    }
}
#endif
