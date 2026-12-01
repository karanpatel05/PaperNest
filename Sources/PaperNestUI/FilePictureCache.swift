import CoreGraphics
import Foundation
import PaperNestCore
import PaperNestRender
import PaperNestStore
import SwiftUI
import UniformTypeIdentifiers

/// Pictures of what file items hold, for the library's tiles and Home: the
/// system's Quick Look thumbnail of the contents, or nothing, when the system
/// has none for that kind of file (most kinds), and the tile keeps its type
/// symbol.
///
/// Kept in memory only, by the file's content hash and the size asked for. A
/// stored file never changes, so a kept picture cannot go stale, and nothing
/// here is a second record of anything: it is made again after a relaunch.
/// "No picture" is kept too, after a second try a moment later, but only for
/// five minutes: on a busy Simulator Quick Look has answered nothing for a
/// web page it drew fine at other sizes (iPad 2026-11-30, iPhone 2026-12-01),
/// and a "nothing" kept for good would last until relaunch.
///
/// The stored file is `<sha256>.bin`, which Quick Look will not look inside,
/// so each request shows it a hard link named as the file was (the same
/// bytes, no copy), made beside the system's temporary files and removed
/// once the picture is made. Where a hard link cannot be made (the library
/// on another volume), a file of up to 32 MB is copied instead; a larger one
/// keeps its symbol rather than be copied for a picture. A symbolic link is
/// no use: measured on the Mac, Quick Look makes no picture through one.
///
/// Sound alone is not asked about: measured on the iPhone and iPad
/// Simulators, Quick Look's "thumbnail" of an audio file with no cover is a
/// grey square with a music note, the type's icon again, which says no more
/// than the tile's own symbol.
@MainActor final class FilePictureCache {
    struct Key: Hashable {
        let asset: String
        let pixels: Int
    }

    /// What the system was given: the staged name, and whether it was a hard
    /// link to the stored file (or a copy). Tests read it.
    struct Request: Sendable {
        let url: URL
        let sharesTheStoredFile: Bool
    }

    /// Makes the picture from a staged file; tests give their own.
    typealias Make = @Sendable (URL, CGSize, CGFloat) async throws -> CGImage?
    /// How long before "no picture" is asked again, once.
    nonisolated static let secondTry: Duration = .seconds(1)
    /// How long the system is given for one picture. On the iPad Simulator a
    /// request once never returned at all (2026-12-01); waited on, it would
    /// hold one of three places for good, and three such would stop every
    /// tile's picture. Past this the tile keeps its symbol, nothing is kept,
    /// and the next showing asks again.
    nonisolated static let defaultTimeLimit: Duration = .seconds(20)
    private let timeLimit: Duration
    /// How long "no picture" is believed before the system is asked again.
    nonisolated static let noPictureLasts: Duration = .seconds(300)
    private let now: @Sendable () -> ContinuousClock.Instant

    /// A picture, or nil for "none", and when that was found.
    private var pictures: [Key: (picture: CGImage?, at: ContinuousClock.Instant)] = [:]
    private var order: [Key] = []
    private let limit = 240
    private let gate = AsyncGate(limit: 3)
    /// The largest file copied when it cannot be linked.
    nonisolated static let largestCopy: Int64 = 32 * 1024 * 1024
    private let make: Make
    /// How many times the system was asked; tests read it.
    private(set) var asked = 0
    /// The last request made; tests read it.
    private(set) var lastRequest: Request?

    init(timeLimit: Duration = FilePictureCache.defaultTimeLimit,
         now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
         make: @escaping Make = { url, size, scale in
        try await FileThumbnail.image(at: url, boundedBy: size, scale: scale)
    }) {
        self.timeLimit = timeLimit
        self.now = now
        self.make = make
    }

    /// The kept answer for `key`, if it still holds: a picture always, "none"
    /// for `noPictureLasts`.
    private func kept(_ key: Key) -> CGImage?? {
        guard let entry = pictures[key] else { return nil }
        if entry.picture == nil, entry.at.duration(to: now()) >= Self.noPictureLasts {
            pictures[key] = nil
            order.removeAll { $0 == key }
            return nil
        }
        touch(key)
        return .some(entry.picture)
    }

    nonisolated static func key(_ file: FilePayload, side: CGFloat, scale: CGFloat) -> Key {
        Key(asset: file.assetID.sha256, pixels: ThumbnailCache.bucket(side * scale))
    }

    /// The picture already made: `.some(nil)` when the system had none.
    func cached(_ file: FilePayload, side: CGFloat, scale: CGFloat) -> CGImage?? {
        kept(Self.key(file, side: side, scale: scale))
    }

    /// Whether the system is asked at all: not for sound alone.
    nonisolated static func asksAbout(_ file: FilePayload) -> Bool {
        !(UTType(file.uti)?.conforms(to: .audio) ?? false)
    }

    /// A picture of the file's contents fitting a `side`-point square, or nil
    /// when the system has none, the file is not on this device, or it could
    /// not be shown to the system.
    func picture(for file: FilePayload, in store: LibraryStore, side: CGFloat, scale: CGFloat) async -> CGImage? {
        guard Self.asksAbout(file) else { return nil }
        let key = Self.key(file, side: side, scale: scale)
        if let hit = kept(key) { return hit }
        // Not kept: a file only in iCloud may be downloaded later.
        guard let record = try? await store.assetRecord(file.assetID), record.availability == .local else { return nil }
        let source = store.assets.url(for: file.assetID, kind: record.kind)
        let name = FileKind.stagedName(for: file)
        await gate.enter()
        defer { Task { await gate.leave() } }
        // Asked meanwhile by another tile showing the same file.
        if let hit = kept(key) { return hit }
        guard !Task.isCancelled,
              let staged = await Task.detached(priority: .utility, operation: {
                  Self.stage(source, as: name, mayCopy: file.byteCount <= Self.largestCopy)
              }).value
        else { return nil }
        defer { try? FileManager.default.removeItem(at: staged.directory) }
        asked += 1
        lastRequest = Request(url: staged.url, sharesTheStoredFile: staged.isHardLink)
        let pixels = CGFloat(key.pixels)
        do {
            let box = CGSize(width: pixels / scale, height: pixels / scale)
            var picture = try await Self.within(timeLimit) { [make] in try await make(staged.url, box, scale) }
            if picture == nil {
                try await Task.sleep(for: Self.secondTry)
                picture = try await Self.within(timeLimit) { [make] in try await make(staged.url, box, scale) }
            }
            keep(picture, for: key)
            return picture
        } catch {
            // Cancelled, or the file went away: not an answer to keep.
            return nil
        }
    }

    struct TimedOut: Error {}

    /// `work`'s answer, or `TimedOut` once `limit` has passed, whether or not
    /// the work stops when told to (a task group would wait for it). Work
    /// that never ends is left running; whoever waited is not.
    nonisolated static func within<T: Sendable>(_ limit: Duration,
                                                _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let answer = AnswerOnce(continuation)
            let worker = Task {
                do { answer.resume(with: .success(try await work())) } catch { answer.resume(with: .failure(error)) }
            }
            Task {
                try? await Task.sleep(for: limit)
                worker.cancel()
                answer.resume(with: .failure(TimedOut()))
            }
        }
    }

    /// Resumes a continuation once, from whichever side answers first.
    private final class AnswerOnce<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, any Error>?
        init(_ continuation: CheckedContinuation<T, any Error>) { self.continuation = continuation }
        func resume(with result: Result<T, any Error>) {
            let waiting = lock.withLock { () -> CheckedContinuation<T, any Error>? in
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(with: result)
        }
    }

    /// The stored file under its own name, in a folder of its own: a hard
    /// link, or a copy when that cannot be made and `mayCopy`. `link` lets a
    /// test stand in for a volume that refuses one.
    nonisolated static func stage(_ source: URL, as name: String, mayCopy: Bool,
                                  link: (URL, URL) throws -> Void = { try FileManager.default.linkItem(at: $0, to: $1) })
        -> (url: URL, directory: URL, isHardLink: Bool)? {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory
            .appendingPathComponent("PaperNestFilePicture-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent(name)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        if (try? link(source, url)) != nil { return (url, directory, true) }
        if mayCopy, (try? manager.copyItem(at: source, to: url)) != nil { return (url, directory, false) }
        try? manager.removeItem(at: directory)
        return nil
    }

    private func keep(_ picture: CGImage?, for key: Key) {
        pictures[key] = (picture, now())
        touch(key)
        while order.count > limit {
            pictures[order.removeFirst()] = nil
        }
    }

    private func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}

/// A file item's picture on a tile: what it holds, when the system can show
/// that, or the symbol for its type. The symbol is the ordinary case, not a
/// failure. Hidden from VoiceOver either way: the tile is read by its name.
struct FileTilePicture: View {
    let file: FilePayload
    /// The square the picture fits in, in points.
    let side: CGFloat
    /// The symbol's size when there is no picture.
    var symbolSize: CGFloat = 44
    var symbolColor: Color = Theme.secondaryText

    @Environment(LibrarySession.self) private var session
    @Environment(\.displayScale) private var scale
    @State private var picture: CGImage?

    private var shown: CGImage? {
        picture ?? session.filePictures.cached(file, side: side, scale: scale).flatMap { $0 }
    }

    var body: some View {
        Group {
            if let shown {
                Image(decorative: shown, scale: scale)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
            } else {
                Image(systemName: FileKind.symbol(for: file.uti))
                    .font(.system(size: symbolSize))
                    .foregroundStyle(symbolColor)
            }
        }
        .accessibilityHidden(true)
        .task(id: file.assetID) {
            guard let store = session.environment?.store else { return }
            picture = await session.filePictures.picture(for: file, in: store, side: side, scale: scale)
        }
    }
}
