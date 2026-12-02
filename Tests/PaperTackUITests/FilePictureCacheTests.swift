#if os(macOS)
import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackImport
import PaperTackRender
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackStore
@testable import PaperTackUI

/// Pictures of file items for the library's tiles, from the system's own
/// Quick Look on this Mac: a picture where the system can make one, nothing
/// (and the type symbol) where it cannot, each asked once per file and size,
/// shown to the system as a link with the file's own name rather than a copy,
/// and nothing left behind.
@MainActor @Suite(.serialized) struct FilePictureCacheTests {
    private struct Library {
        let root: URL
        let store: LibraryStore
    }

    private func library() throws -> Library {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FilePictures-\(UUID())")
        return Library(root: root, store: try LibraryStore(directory: root.appendingPathComponent("Library")))
    }

    /// Imports `data` as a file item named `filename`, the way Import does.
    private func file(_ data: Data, _ filename: String, in library: Library) async throws -> FilePayload {
        let outside = library.root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let source = outside.appendingPathComponent(filename)
        try data.write(to: source)
        let made = try await FileItemImporter(store: library.store).importFile(at: source)
        let summary = try #require(try await library.store.items(in: .all).first { $0.id == made.id })
        return try #require(summary.file, "\(filename) did not stay a file")
    }

    /// The real Quick Look, counted.
    private final class Counted: @unchecked Sendable {
        private let lock = NSLock()
        private var _urls: [URL] = []
        var urls: [URL] { lock.withLock { _urls } }
        func make(_ url: URL, _ size: CGSize, _ scale: CGFloat) async throws -> CGImage? {
            lock.withLock { _urls.append(url) }
            return try await FileThumbnail.image(at: url, boundedBy: size, scale: scale)
        }
    }

    @Test func aWebPageFileGetsAPictureAskedForOnceThroughALinkThatIsThenRemoved() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let page = Data("<html><body><h1>Budget notes</h1><p>Rent, food, travel.</p></body></html>".utf8)
        let file = try await file(page, "Budget notes.html", in: library)
        let counted = Counted()
        let cache = FilePictureCache(make: counted.make)

        let picture = await cache.picture(for: file, in: library.store, side: 158, scale: 2)
        #expect(picture != nil, "Quick Look made no picture of a web page")
        let request = try #require(cache.lastRequest)
        #expect(request.url.lastPathComponent == "Budget notes.html", "shown to the system under the wrong name")
        #expect(request.sharesTheStoredFile, "not a hard link: the file may have been copied")
        let record = try #require(try await library.store.assetRecord(file.assetID))
        let stored = library.store.assets.url(for: file.assetID, kind: record.kind)
        #expect(stored.pathExtension == "bin", "the stored file is not the `.bin` the link exists for")
        #expect(!FileManager.default.fileExists(atPath: request.url.deletingLastPathComponent().path),
                "the staged link was left behind")
        #expect(FileManager.default.fileExists(atPath: stored.path), "removing the link removed the stored file")

        // Asked again, by the same tile or another showing the same file.
        let again = await cache.picture(for: file, in: library.store, side: 150, scale: 2)
        #expect(again != nil && cache.asked == 1, "the system was asked again for a picture already made")
        #expect(cache.cached(file, side: 158, scale: 2) != nil)
        // Another size is another picture.
        _ = await cache.picture(for: file, in: library.store, side: 24, scale: 2)
        #expect(cache.asked == 2)
    }

    @Test func aFileTheSystemCannotShowKeepsItsSymbolAndIsNotAskedAgain() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let file = try await file(Data((0..<4096).map { UInt8($0 % 251) }), "Readings.dat", in: library)
        let counted = Counted()
        let cache = FilePictureCache(make: counted.make)
        #expect(await cache.picture(for: file, in: library.store, side: 158, scale: 2) == nil,
                "a picture of bytes the system cannot read: the generic icon came back as a preview")
        #expect(counted.urls.count == 2, "\"no picture\" was kept without a second try")
        #expect(await cache.picture(for: file, in: library.store, side: 158, scale: 2) == nil)
        #expect(cache.asked == 1 && counted.urls.count == 2, "\"no picture\" was not kept")
        #expect(cache.cached(file, side: 158, scale: 2).map { $0 == nil } == true)
    }

    /// "No picture" is believed for five minutes, then asked again; a
    /// picture is kept for good.
    @Test func noPictureIsAskedAgainAfterFiveMinutes() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let none = try await file(Data((0..<4096).map { UInt8($0 % 251) }), "Readings.dat", in: library)
        let page = try await file(Data("<html><body><h1>Kept</h1></body></html>".utf8), "Kept.html", in: library)
        final class Clock: @unchecked Sendable {
            private let lock = NSLock()
            private var instant = ContinuousClock.now
            var now: ContinuousClock.Instant { lock.withLock { instant } }
            func advance(_ seconds: Double) { lock.withLock { instant = instant.advanced(by: .seconds(seconds)) } }
        }
        let clock = Clock()
        let counted = Counted()
        let cache = FilePictureCache(now: { clock.now }, make: counted.make)
        #expect(await cache.picture(for: none, in: library.store, side: 158, scale: 2) == nil)
        #expect(await cache.picture(for: page, in: library.store, side: 158, scale: 2) != nil)
        #expect(cache.asked == 2)
        clock.advance(299)
        _ = await cache.picture(for: none, in: library.store, side: 158, scale: 2)
        #expect(cache.asked == 2, "\"no picture\" asked again within five minutes")
        clock.advance(2)
        #expect(cache.cached(none, side: 158, scale: 2) == nil, "\"no picture\" still believed after five minutes")
        _ = await cache.picture(for: none, in: library.store, side: 158, scale: 2)
        #expect(cache.asked == 3)
        _ = await cache.picture(for: page, in: library.store, side: 158, scale: 2)
        #expect(cache.asked == 3, "a picture was made again")
    }

    /// A first "nothing" that a second try turns into a picture is a picture.
    @Test func aSecondTryGetsThePictureAFirstMissed() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let file = try await file(Data("<html><body><h1>Late</h1></body></html>".utf8), "Late.html", in: library)
        final class Flaky: @unchecked Sendable {
            private let lock = NSLock()
            private var calls = 0
            func make(_ url: URL, _ size: CGSize, _ scale: CGFloat) async throws -> CGImage? {
                let first = lock.withLock { calls += 1; return calls == 1 }
                return first ? nil : try await FileThumbnail.image(at: url, boundedBy: size, scale: scale)
            }
        }
        let cache = FilePictureCache(make: Flaky().make)
        #expect(await cache.picture(for: file, in: library.store, side: 158, scale: 2) != nil)
        #expect(cache.cached(file, side: 158, scale: 2).map { $0 != nil } == true)
    }

    /// A request that never comes back, not even when told to stop, is given
    /// up on at the time limit: the tile keeps its symbol, nothing is kept,
    /// and the next showing asks again.
    @Test func aRequestThatNeverAnswersIsGivenUpOnAndAskedAgainLater() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let file = try await file(Data("<html><body>Stuck</body></html>".utf8), "Stuck.html", in: library)
        final class Stuck: @unchecked Sendable {
            private let lock = NSLock()
            private var _calls = 0
            var calls: Int { lock.withLock { _calls } }
            /// Deaf to being told to stop; answers only after a minute.
            func make(_ url: URL, _ size: CGSize, _ scale: CGFloat) async throws -> CGImage? {
                lock.withLock { _calls += 1 }
                await withUnsafeContinuation { (done: UnsafeContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 60) { done.resume() }
                }
                return nil
            }
        }
        let stuck = Stuck()
        let cache = FilePictureCache(timeLimit: .milliseconds(300), make: stuck.make)
        let started = ContinuousClock.now
        #expect(await cache.picture(for: file, in: library.store, side: 158, scale: 2) == nil)
        #expect(started.duration(to: .now) < .seconds(10), "waited on a request that never answered")
        #expect(cache.cached(file, side: 158, scale: 2) == nil, "a timeout was kept as \"no picture\"")
        _ = await cache.picture(for: file, in: library.store, side: 158, scale: 2)
        #expect(stuck.calls == 2, "not asked again after giving up")
    }

    @Test func aVideoFileGetsAFrame() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let file = try await file(try await SyntheticDocuments.videoClip(frames: 20, framesPerSecond: 10), "Harbour.mov", in: library)
        let cache = FilePictureCache()
        let picture = await cache.picture(for: file, in: library.store, side: 158, scale: 2)
        #expect(picture != nil, "Quick Look made no picture of a video")
        if let picture { #expect(max(picture.width, picture.height) <= 512, "larger than the size asked: \(picture.width)×\(picture.height)") }
    }

    /// Sound alone keeps its symbol and the system is not asked: on iOS its
    /// answer is a generic music-note square (FilePicturesUITests).
    @Test func soundAloneIsNotAskedAbout() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let file = try await file(try await SyntheticDocuments.taggedAudio(seconds: 2, title: "Talk"), "Talk.m4a", in: library)
        #expect(file.uti == "com.apple.m4a-audio")
        let counted = Counted()
        let cache = FilePictureCache(make: counted.make)
        #expect(await cache.picture(for: file, in: library.store, side: 158, scale: 2) == nil)
        #expect(cache.asked == 0)
    }

    /// Only in iCloud: no picture, the system is not asked, and nothing is
    /// kept, so the picture comes once the file is downloaded.
    @Test func aFileNotOnThisDeviceIsNotAskedAbout() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let file = try await file(Data("<html><body>Away</body></html>".utf8), "Away.html", in: library)
        try await library.store.markRemoteOnlyForTesting(file.assetID)
        #expect(try await library.store.assetRecord(file.assetID)?.availability == .remoteOnly)
        let counted = Counted()
        let cache = FilePictureCache(make: counted.make)
        #expect(await cache.picture(for: file, in: library.store, side: 158, scale: 2) == nil)
        #expect(cache.asked == 0 && counted.urls.isEmpty)
        #expect(cache.cached(file, side: 158, scale: 2) == nil, "\"not here\" was kept as \"no picture\"")
    }

    /// Why a symbolic link is not used where a hard link cannot be made:
    /// measured here, the system makes no picture through one.
    @Test func theSystemMakesNoPictureThroughASymbolicLink() async throws {
        let library = try library()
        defer { try? FileManager.default.removeItem(at: library.root) }
        let file = try await file(Data("<html><body><h1>Linked</h1></body></html>".utf8), "Linked.html", in: library)
        let record = try #require(try await library.store.assetRecord(file.assetID))
        let stored = library.store.assets.url(for: file.assetID, kind: record.kind)
        let directory = library.root.appendingPathComponent("Linked", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let link = directory.appendingPathComponent("Linked.html")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: stored)
        let picture = try await FileThumbnail.image(at: link, boundedBy: CGSize(width: 158, height: 158), scale: 2)
        #expect(picture == nil, "Quick Look now follows a symbolic link; FilePictureCache could use one")
        // The same bytes under a hard link do give one.
        let hard = directory.appendingPathComponent("Hard.html")
        try FileManager.default.linkItem(at: stored, to: hard)
        #expect(try await FileThumbnail.image(at: hard, boundedBy: CGSize(width: 158, height: 158), scale: 2) != nil)
    }

    /// The fallback when a hard link cannot be made: a small file is copied
    /// under its own name; a large one is not staged at all.
    @Test func withoutAHardLinkOnlyASmallFileIsCopied() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FilePictureStage-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("abc.bin")
        try Data("<html><body>Copied</body></html>".utf8).write(to: source)
        // A volume that refuses a hard link.
        let refuse: (URL, URL) throws -> Void = { _, _ in throw CocoaError(.fileWriteVolumeReadOnly) }
        #expect(FilePictureCache.stage(source, as: "Copied.html", mayCopy: false, link: refuse) == nil)
        let copied = try #require(FilePictureCache.stage(source, as: "Copied.html", mayCopy: true, link: refuse))
        defer { try? FileManager.default.removeItem(at: copied.directory) }
        #expect(!copied.isHardLink && copied.url.lastPathComponent == "Copied.html")
        #expect(try Data(contentsOf: copied.url) == Data(contentsOf: source))
        // And by default, a hard link: the same file, not a second one.
        let linked = try #require(FilePictureCache.stage(source, as: "Linked.html", mayCopy: false))
        defer { try? FileManager.default.removeItem(at: linked.directory) }
        #expect(linked.isHardLink)
        let number = { (url: URL) in (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber)?.uint64Value }
        #expect(number(linked.url) == number(source), "not the same file")
    }
}

extension LibraryStore {
    /// Test-only: as a file left only in iCloud.
    func markRemoteOnlyForTesting(_ id: AssetID) throws {
        try db.run("UPDATE assets SET availability = 'remoteOnly' WHERE id = ?", [.text(id.sha256)])
    }
}
#endif
