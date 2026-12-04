import Foundation
import Observation
import PaperTackCore
import PaperTackExport
import PaperTackImport
import PaperTackRender
import PaperTackStore
import PaperTackSync
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The services one library needs, created together.
public struct AppEnvironment: Sendable {
    public let store: LibraryStore
    public let importer: DocumentImporter
    public let renderer: PageRenderer
    public let exporter: Exporter

    public init(libraryURL: URL) throws {
        store = try LibraryStore(directory: libraryURL)
        importer = DocumentImporter(store: store)
        renderer = PageRenderer(store: store)
        exporter = Exporter(renderer: renderer)
    }

    /// `~/Library/Application Support/PaperTack/Library` (inside the app
    /// container when sandboxed). Debug builds accept
    /// `-PaperTackLibraryPath <dir>` so UI checks never touch real data.
    public static func defaultLibraryURL() throws -> URL {
        #if DEBUG
        // Device UI tests cannot use the host's /tmp. Keep their library in
        // this app's sandbox, isolated from the user's Application Support.
        if let value = UserDefaults.standard.string(forKey: "PaperTackDebugTemporaryLibrary"),
           let id = UUID(uuidString: value) {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("PaperTackUITest-" + id.uuidString, isDirectory: true)
        }
        if let override = UserDefaults.standard.string(forKey: "PaperTackLibraryPath"), !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent(Brand.storageDirectoryName, isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
    }
}

/// One per app process: opens the library once and tells every window when
/// the library changed so each can reload what it shows.
@MainActor @Observable
public final class LibrarySession {
    public enum State {
        case loading
        case ready(AppEnvironment)
        case failed(title: String, message: String)
    }

    public private(set) var state: State = .loading
    /// Incremented after every committed change.
    public private(set) var changeToken = 0
    /// A video floating in picture in picture with its player off screen.
    @ObservationIgnored let floatingVideo = FloatingVideo()
    /// The background pass that makes pages findable by their contents: it
    /// reads the text digital PDFs already carry, then recognizes the text on
    /// pages that carry none. Internal so tests can wait for it.
    private(set) var backgroundTextWork: Task<Void, Never>?
    private var backgroundTextWorkNeedsAnotherPass = false
    /// The pass that reads handwriting off pages whose ink has no current
    /// reading (`AutomaticHandwritingRecognizer`). It waits for the writing
    /// to pause: every change restarts the wait, so a page is not read over
    /// and over while someone is still writing on it, and the last stroke is
    /// read once they stop. Internal so tests can wait for it.
    private(set) var handwritingWork: Task<Void, Never>?
    private var handwritingWait: Task<Void, Never>?
    private var handwritingNeedsAnotherPass = false
    static let handwritingQuietPeriod: Duration = .seconds(3)
    /// Moves each time the handwriting pass keeps a reading, which changes
    /// no page: what find watches to read the open document's text again.
    private(set) var handwritingEpoch = 0
    let thumbnails = ThumbnailCache()
    /// Pictures of what file items hold, for tiles (`FilePictureCache`).
    let filePictures = FilePictureCache()
    /// The PDF layers shown or hidden in open documents, on screen only.
    let layerViews = PDFLayerViews()
    /// iCloud sync for this library. Nil until the library is open. In a
    /// build made without an iCloud container it exists and reports exactly
    /// that; it never pretends.
    public private(set) var sync: CloudSyncController?

    private let libraryURL: URL?

    /// `libraryURL` overrides the default location (used by tests).
    public init(libraryURL: URL? = nil) {
        self.libraryURL = libraryURL
    }

    public var environment: AppEnvironment? {
        if case .ready(let env) = state { return env }
        return nil
    }

    /// Opens the library once. Callers at the same time wait for the one
    /// opening (a library window and a web browser window restored together
    /// at launch both ask), rather than each opening its own.
    public func bootstrap() async {
        if let opening { return await opening.value }
        guard case .loading = state else { return }
        let task = Task { await open() }
        opening = task
        await task.value
    }

    @ObservationIgnored private var opening: Task<Void, Never>?

    private func open() async {
        guard case .loading = state else { return }
        do {
            let url = try libraryURL ?? AppEnvironment.defaultLibraryURL()
            let env = try await Task.detached(priority: .userInitiated) { () throws -> AppEnvironment in
                let env = try AppEnvironment(libraryURL: url)
                // Housekeeping after a previous run: pages deleted last
                // session (their undo is gone), expired Recently Deleted
                // items, then originals nothing references any more.
                try await env.store.purgeDeletedPages()
                try await env.store.purgeReplacedPageContent()
                try await env.store.purgeExpiredDeletions()
                try await env.store.sweepOrphanAssets()
                return env
            }.value
            state = .ready(env)
            startBackgroundTextWork()
            let controller = CloudSyncController.forApp(store: env.store)
            controller.onLibraryChanged = { [weak self] _ in self?.remoteDidChange() }
            sync = controller
            await controller.start()
            if controller.availability != .notConfigured {
                // iCloud tells the app about changes from other devices with
                // a silent push; this is the app asking to be told.
                #if os(iOS)
                UIApplication.shared.registerForRemoteNotifications()
                #elseif os(macOS)
                NSApplication.shared.registerForRemoteNotifications()
                #endif
            }
        } catch StoreError.newerSchema {
            state = .failed(title: L10n.libraryErrorTitle, message: L10n.libraryNewer)
        } catch {
            state = .failed(title: L10n.libraryErrorTitle, message: L10n.libraryOpenFailed)
        }
    }

    public func didChange() {
        changeToken &+= 1
        startBackgroundTextWork()
        // The edit is already committed and already in the outbox; this only
        // tells sync there is something to look at.
        sync?.localDidChange()
    }

    // MARK: - Opening a document at a page

    /// A page someone asked to see, from a search hit, until the document's
    /// window shows it.
    ///
    /// Navigation, not an edit: it does not go through `didChange()`, which
    /// would start the background text pass and tell sync there is something
    /// to send. A document not yet open takes it when it first loads; one
    /// already open in a tab sees it change and goes to the page.
    struct PageRequest: Equatable, Sendable {
        let id = UUID()
        let itemID: ItemID
        let pageID: PageID
    }

    private(set) var pageRequest: PageRequest?

    func requestPage(_ pageID: PageID, in itemID: ItemID) {
        pageRequest = PageRequest(itemID: itemID, pageID: pageID)
    }

    /// The page asked for in this document, once: whoever takes it shows it.
    func takePageRequest(for itemID: ItemID) -> PageID? {
        guard let request = pageRequest, request.itemID == itemID else { return nil }
        pageRequest = nil
        return request.pageID
    }

    /// The app came to the front: see who is signed in to iCloud and fetch
    /// what other devices did meanwhile.
    public func appBecameActive() async {
        await sync?.appBecameActive()
    }

    /// Something kept for this device only changed (a document turned read
    /// only or back): everything on screen reloads, so the library offers
    /// Rename again or no longer does. Not an edit: nothing for sync and no
    /// text to read.
    func deviceStateDidChange() {
        changeToken &+= 1
    }

    /// Another device's changes were written to the library, or a file
    /// finished downloading: everything on screen reloads, and nothing is
    /// reported back to sync as a local edit.
    private func remoteDidChange() {
        changeToken &+= 1
        startBackgroundTextWork()
    }

    /// Started only once the library is ready, so launch never waits for it,
    /// and at low priority, because nothing on screen depends on it. Neither
    /// pass records an edit or publishes a change, so this cannot feed itself.
    ///
    /// **The order is load-bearing.** Reading the text a digital PDF already
    /// carries is cheap and exact, and it is what tells recognition which
    /// pages need nothing; running recognition first would read a raster of
    /// words we already have, which is slower and worse.
    ///
    /// Changes arriving during a pass are coalesced into one further pass
    /// rather than queueing one each. Most changes — an ink stroke, an undo —
    /// add no pages at all, so the usual cost is two indexed lookups that find
    /// nothing to do.
    func resumeTextRecognition() { startBackgroundTextWork() }

    private func startBackgroundTextWork() {
        scheduleHandwritingWork()
        guard let env = environment else { return }
        guard backgroundTextWork == nil else {
            backgroundTextWorkNeedsAnotherPass = true
            return
        }
        backgroundTextWork = Task(priority: .utility) { [weak self] in
            _ = try? await EmbeddedTextIndexer(store: env.store).indexMissing()
            // The sweep reads in the same languages the reader chose; it
            // used to be built with the recognizer's own hard-coded default.
            if SubscriptionStore.shared.allows(.textRecognition) {
                let recognizer = TextRecognizer(languages: RecognitionLanguagePreference.choice().using)
                _ = try? await AutomaticTextRecognizer(store: env.store, renderer: env.renderer,
                                                       recognizer: recognizer).recognizeMissing()
            }
            guard let self else { return }
            backgroundTextWork = nil
            if backgroundTextWorkNeedsAnotherPass {
                backgroundTextWorkNeedsAnotherPass = false
                startBackgroundTextWork()
            }
        }
    }
}

extension LibrarySession {
    /// Starts the handwriting pass once nothing has changed for
    /// `handwritingQuietPeriod`. Called on every change, which restarts the wait.
    fileprivate func scheduleHandwritingWork() {
        handwritingWait?.cancel()
        handwritingWait = Task { [weak self] in
            try? await Task.sleep(for: Self.handwritingQuietPeriod)
            guard !Task.isCancelled else { return }
            self?.startHandwritingWork()
        }
    }

    /// Reads, in the reader's recognition languages, the handwriting on pages
    /// that need it. Recognition is Pro, as OCR is. A change during a pass
    /// asks for one more, after another quiet period.
    private func startHandwritingWork() {
        guard let env = environment, SubscriptionStore.shared.allows(.textRecognition) else { return }
        guard handwritingWork == nil else {
            handwritingNeedsAnotherPass = true
            return
        }
        handwritingWork = Task(priority: .utility) { [weak self] in
            let recognizer = HandwritingRecognizer(languages: RecognitionLanguagePreference.choice().using)
            let kept = (try? await AutomaticHandwritingRecognizer(store: env.store, recognizer: recognizer).readMissing()) ?? 0
            guard let self else { return }
            if kept > 0 { handwritingEpoch &+= 1 }
            handwritingWork = nil
            if handwritingNeedsAnotherPass {
                handwritingNeedsAnotherPass = false
                scheduleHandwritingWork()
            }
        }
    }
}

/// An error ready to show in an alert.
struct PresentedError: Identifiable {
    let id = UUID()
    var title: String
    var message: String

    static func saveFailed() -> PresentedError {
        PresentedError(title: L10n.genericErrorTitle, message: L10n.saveFailed)
    }
}

extension ImportError {
    var localizedReason: String {
        switch self {
        case .unsupportedType: L10n.importUnsupported
        case .unreadable: L10n.importUnreadable
        case .damaged: L10n.importDamaged
        case .empty: L10n.importEmpty
        case .passwordRequired, .incorrectPassword: L10n.importIncorrectPassword
        case .protectedPDFUnsupported: L10n.importProtectedUnsupported
        case .restrictedPDF: L10n.importRestricted
        case .tooLarge: L10n.importTooLarge
        case .notEnoughSpace: L10n.importNoSpace
        }
    }
}
