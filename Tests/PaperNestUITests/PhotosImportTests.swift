import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// What Import → Photos… does with what the picker hands over: pictures
/// become documents as before, videos are kept as the files they are, and
/// what could not be handed over is said. The picker itself is the system's;
/// these start from what it gives.
@MainActor @Suite(.serialized) struct PhotosImportTests {
    private func library() async throws -> (URL, LibraryModel, LibraryStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PhotosImport-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let store = try #require(session.environment?.store)
        return (root, LibraryModel(session: session), store)
    }

    /// A video as `PickedMovie` leaves it: a file of its own in a folder of
    /// its own, named as Photos named it.
    private func pickedVideo(named name: String = "IMG_0042.MOV") async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestPicked-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try await SyntheticDocuments.videoClip(frames: 20, framesPerSecond: 10).write(to: file)
        return file
    }

    @Test func aVideoIsKeptAsTheFileItIs() async throws {
        let (root, model, store) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let video = try await pickedVideo()
        defer { try? FileManager.default.removeItem(at: video.deletingLastPathComponent()) }
        await model.importPhotos([], videos: [video])
        let items = try await store.items(in: .all)
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.item.kind == .file && item.item.name == "IMG_0042")
        #expect(item.file?.uti == "com.apple.quicktime-movie")
        #expect(FileKind.isPlayableMedia(item.file?.uti ?? ""), "it would not open in the player")
        #expect(model.presentedError == nil)
    }

    @Test func picturesAndVideosLandTogether() async throws {
        let (root, model, store) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let video = try await pickedVideo()
        defer { try? FileManager.default.removeItem(at: video.deletingLastPathComponent()) }
        let picture = SyntheticDocuments.image(width: 600, height: 800, type: .png)
        await model.importPhotos([(picture, "Photo 1")], videos: [video])
        let kinds = try await store.items(in: .all).map(\.item.kind)
        #expect(kinds.sorted { $0.rawValue < $1.rawValue } == [.document, .file])
    }

    /// One video the picker could not hand over, one that is gone by the
    /// time it is read: both are said, and the picture still lands.
    @Test func whatCouldNotBeBroughtInIsSaid() async throws {
        let (root, model, store) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let picture = SyntheticDocuments.image(width: 600, height: 800, type: .png)
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("Gone-\(UUID()).mov")
        await model.importPhotos([(picture, "Photo 1")], videos: [gone], unreadable: ["Video 2"])
        #expect(try await store.items(in: .all).map(\.item.kind) == [.document])
        #expect(model.presentedError != nil, "nothing said two did not come in")

        let (root2, alone, _) = try await library()
        defer { try? FileManager.default.removeItem(at: root2) }
        await alone.importPhotos([], unreadable: ["Video 1"])
        #expect(alone.presentedError?.title.contains("Video 1") == true, "\(alone.presentedError?.title ?? "nothing said")")
    }

    @Test func thePickedCopiesAreRemoved() async throws {
        let video = try await pickedVideo()
        let picked = PickedFromPhotos(videos: [video])
        picked.removeTemporaryFiles()
        #expect(!FileManager.default.fileExists(atPath: video.deletingLastPathComponent().path))
    }
}
