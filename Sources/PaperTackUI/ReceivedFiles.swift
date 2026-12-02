import Foundation
import PaperTackCore
import PaperTackStore
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Files other apps send to PaperTack: "Open in PaperTack", Copy to
/// PaperTack in the share sheet, AirDrop.
///
/// iOS copies each one into the app's own `Documents/Inbox` and tells the
/// scene. Each copy is imported into the library's Inbox folder
/// (`FolderID.inbox`). That directory is also the queue: a copy left there by
/// an app that was killed mid-import is picked up the next time the library
/// opens or PaperTack comes to the front. A file handed over from anywhere
/// else belongs to whoever sent it and is left where it is.
///
/// **PaperTack's folder in the Files app** (`filesFolder`: the app's
/// Documents folder, shown in Files and in Finder over a cable since
/// 2026-11-26) is a drop box drained the same way, without opening anything:
/// what is put there arrives in the library's Inbox, a dropped folder as a
/// folder inside it.
///
/// **A file is removed only once an item someone can open holds its exact
/// bytes** (`LibraryStore.isAssetHeldByLiveItem`). A Word or text file laid
/// out as pages, a locked PDF waiting for its password, or a file that could
/// not be read, stays where it is and is not tried again until it changes
/// (`LeftInPlace`). The rule holds for the Inbox directory too: with file
/// sharing on it shows in Files, where a person could move their only copy.
///
/// iPhone and iPad only. The Mac has no Inbox directory here: an
/// unsandboxed build's `Documents/Inbox` would be the user's own folder.
enum ReceivedFiles {
    /// Where iOS puts what it hands over. Nil on the Mac.
    static var systemInbox: URL? {
        #if os(iOS)
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Inbox", isDirectory: true)
        #else
        nil
        #endif
    }

    /// PaperTack's folder in the Files app: the app's Documents folder. Nil
    /// on the Mac.
    static var filesFolder: URL? {
        #if os(iOS)
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        #else
        nil
        #endif
    }

    /// Where each left file's size and date are kept, so it is not tried
    /// again until it changes. Tests give their own.
    @MainActor static var leftRecord: UserDefaults = .standard

    /// The regular files directly in `directory`, oldest first. Links and
    /// folders are left alone.
    static func waiting(in directory: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        return entries
            .compactMap { url -> (URL, Date)? in
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                return (url, values.creationDate ?? .distantPast)
            }
            .sorted { $0.1 == $1.1 ? $0.0.lastPathComponent < $1.0.lastPathComponent : $0.1 < $1.1 }
            .map(\.0)
    }

    /// Whether `url` sits directly in `directory`. The folders are compared
    /// with their links resolved (`/var` is `/private/var` on iOS); the file
    /// itself is never followed.
    static func isInside(_ url: URL, _ directory: URL) -> Bool {
        url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
            == directory.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// A file put in the Files folder: where it is, and the folder it was
    /// dropped in, if any (files deeper down go with that folder).
    struct Dropped: Equatable {
        let url: URL
        let folder: String?
    }

    /// What waits in the Files folder: its files, and the files anywhere
    /// inside the folders put there, oldest first. The system's Inbox
    /// directory, hidden files, links and packages are left alone.
    static func dropped(in folder: URL) -> [Dropped] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let top = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                    options: [.skipsHiddenFiles]) else { return [] }
        var found: [Dropped] = []
        for entry in top.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let values = try? entry.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
            if values.isRegularFile == true {
                found.append(Dropped(url: entry, folder: nil))
            } else if values.isDirectory == true, values.isPackage != true, entry.lastPathComponent != "Inbox" {
                let name = entry.lastPathComponent
                let inside = fm.enumerator(at: entry, includingPropertiesForKeys: keys,
                                           options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let url = inside?.nextObject() as? URL {
                    guard let values = try? url.resourceValues(forKeys: Set(keys)),
                          values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                    found.append(Dropped(url: url, folder: name))
                }
            }
        }
        return found
    }

    /// The folders put in the Files folder that nothing is left in.
    static func removeEmptyFolders(in folder: URL) {
        let fm = FileManager.default
        guard let top = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                                    options: [.skipsHiddenFiles]) else { return }
        for entry in top where entry.lastPathComponent != "Inbox" {
            guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
                  values.isDirectory == true, values.isPackage != true,
                  dropped(inFolderTree: entry).isEmpty else { continue }
            coordinatedRemove(entry)
        }
    }

    private static func dropped(inFolderTree folder: URL) -> [URL] {
        let inside = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                    options: [.skipsHiddenFiles])
        var files: [URL] = []
        while let url = inside?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { files.append(url) }
        }
        return files
    }

    /// The id these bytes would be kept under, read as the Files app allows
    /// (coordinated with whoever else has the file open), off the main actor.
    static func assetID(of url: URL) async -> AssetID? {
        await Task.detached {
            var result: AssetID?
            var error: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { readable in
                result = try? AssetFileStore.assetID(ofContentsOf: readable)
            }
            return result
        }.value
    }

    /// Removes `url` as the Files app allows.
    static func coordinatedRemove(_ url: URL) {
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &error) { target in
            try? FileManager.default.removeItem(at: target)
        }
    }

    /// Files deliberately left where they are, by their place under `base`
    /// with their size and date: tried again only once they change.
    /// The keys in use keep the app's former name, PaperNest, so what was
    /// recorded before the rebrand to PaperTack still counts.
    struct LeftInPlace {
        let key: String
        let base: URL

        @MainActor private var record: [String: String] {
            get { ReceivedFiles.leftRecord.dictionary(forKey: key) as? [String: String] ?? [:] }
            nonmutating set { ReceivedFiles.leftRecord.set(newValue, forKey: key) }
        }

        private func place(of url: URL) -> String {
            let root = base.resolvingSymlinksInPath().standardizedFileURL.path
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            return path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
        }

        private static func stamp(of url: URL) -> String? {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return "\(values.fileSize ?? -1)|\(values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)"
        }

        @MainActor func isLeft(_ url: URL) -> Bool {
            guard let stamp = Self.stamp(of: url) else { return false }
            return record[place(of: url)] == stamp
        }

        @MainActor func leave(_ url: URL) {
            guard let stamp = Self.stamp(of: url) else { return }
            record[place(of: url)] = stamp
        }

        /// Forgets files that are no longer there.
        @MainActor func prune(keeping present: [URL]) {
            let places = Set(present.map(place(of:)))
            record = record.filter { places.contains($0.key) }
        }
    }

    /// Whether a file in the Files folder has finished arriving: untouched
    /// for ten seconds, or the same size and date as at a look at least two
    /// seconds before. A copy over a cable is still growing until then.
    @MainActor final class Settling {
        private var looks: [String: (stamp: String, since: Date)] = [:]

        func isSettled(_ url: URL, now: Date = Date()) -> Bool {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return false }
            let modified = values.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(modified) >= 10 { return true }
            let stamp = "\(values.fileSize ?? -1)|\(modified.timeIntervalSinceReferenceDate)"
            if let look = looks[url.path], look.stamp == stamp {
                return now.timeIntervalSince(look.since) >= 2
            }
            looks[url.path] = (stamp, now)
            return false
        }
    }

    /// One drain at a time for a library, whichever window asks: two iPad
    /// windows must not import the same file twice.
    @MainActor final class Drain {
        var isRunning = false
        /// Something arrived while a drain was running; it goes round again.
        var again = false
        /// Handed over from outside the Inbox directory before the library
        /// was ready, or while it was busy.
        var handed: [URL] = []
        /// The Files folder's own drain, apart from the Inbox's.
        var isDrainingFolder = false
        var folderAgain = false
        let settling = Settling()
        /// A drain booked for files still arriving.
        var later: Task<Void, Never>?
        /// Watches the Files folder while the app is open.
        var watcher: FolderWatcher?
    }

    /// Calls `changed` (a second after the last of a burst) whenever an
    /// entry is added to or removed from `folder`. Kept for the app's life.
    @MainActor final class FolderWatcher {
        private let source: DispatchSourceFileSystemObject
        private var pending: Task<Void, Never>?

        init?(folder: URL, changed: @escaping @MainActor () -> Void) {
            let descriptor = open(folder.path, O_EVTONLY)
            guard descriptor >= 0 else { return nil }
            source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename],
                                                               queue: .main)
            source.setCancelHandler { close(descriptor) }
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.pending?.cancel()
                    self?.pending = Task {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        changed()
                    }
                }
            }
            source.resume()
        }
    }

    @MainActor private static var drains: [ObjectIdentifier: Drain] = [:]

    @MainActor static func drain(for session: LibrarySession) -> Drain {
        let key = ObjectIdentifier(session)
        if let drain = drains[key] { return drain }
        let drain = Drain()
        drains[key] = drain
        return drain
    }

    #if DEBUG
    /// `-PaperTackDebugReceive <path>` is handed over once per launch, as if
    /// another app had sent it: a UI-test seam standing in for the system's
    /// delivery, DEBUG builds only. A path outside the Inbox directory is
    /// imported and left where it is.
    @MainActor static var debugHanded = false
    #endif
}

extension LibraryModel {
    /// Imports what other apps have sent: `urls` handed over just now, and
    /// whatever is waiting in the Inbox directory. One file that becomes a
    /// document opens; several, or a file kept as it is, show the Inbox.
    func receiveFiles(_ urls: [URL] = [], inbox directory: URL? = ReceivedFiles.systemInbox) async {
        let drain = ReceivedFiles.drain(for: session)
        let handed = urls.filter(\.isFileURL).filter { url in directory.map { !ReceivedFiles.isInside(url, $0) } ?? true }
        drain.handed.append(contentsOf: handed)
        // Not open yet: the library opening runs this again.
        guard environment != nil else { return }
        guard !drain.isRunning else { drain.again = true; return }
        drain.isRunning = true
        defer { drain.isRunning = false }
        repeat {
            drain.again = false
            let left = directory.map { ReceivedFiles.LeftInPlace(key: "PaperNestInboxLeft", base: $0) }
            let waiting = (directory.map(ReceivedFiles.waiting(in:)) ?? []).filter { !(left?.isLeft($0) ?? false) }
            let outside = drain.handed
            drain.handed = []
            let batch = waiting + outside
            guard !batch.isEmpty, let env = environment else { break }
            // Someone else's import first; the copies wait where they are.
            while isImporting { try? await Task.sleep(for: .milliseconds(250)) }
            let inbox: Folder
            do {
                inbox = try await env.store.receivingFolder(named: L10n.receivedInbox)
            } catch {
                drain.handed.insert(contentsOf: outside, at: 0)
                presentedError = .saveFailed()
                break
            }
            guard let imported = await importedItems(from: batch, folder: inbox.id) else {
                // Another import began in between: keep everything, go round.
                drain.handed.insert(contentsOf: outside, at: 0)
                drain.again = true
                continue
            }
            // A copy goes once the library holds its exact bytes. One laid
            // out as pages, waiting for a password, or reported, stays and is
            // not tried again until it changes.
            if let directory {
                let left = ReceivedFiles.LeftInPlace(key: "PaperNestInboxLeft", base: directory)
                for url in waiting {
                    if let id = await ReceivedFiles.assetID(of: url), (try? await env.store.isAssetHeldByLiveItem(id)) == true {
                        ReceivedFiles.coordinatedRemove(url)
                    } else {
                        left.leave(url)
                    }
                }
                left.prune(keeping: ReceivedFiles.waiting(in: directory))
            }
            if batch.count == 1, imported.count == 1 {
                await openImported(imported[0])
            } else if !imported.isEmpty {
                sidebarSelection = .folder(inbox.id)
            }
        } while drain.again
    }
}

extension LibraryModel {
    /// Adds what was put in PaperTack's folder in the Files app to the
    /// library's Inbox (a dropped folder as a folder inside it), quietly:
    /// nothing opens, so a background drop never takes someone out of what
    /// they are doing. A file goes from the folder once an item holds its
    /// exact bytes; one already held is not imported again (a drain cut short
    /// after importing it). Files still arriving are looked at again shortly.
    func receiveFilesFolder(_ folder: URL? = ReceivedFiles.filesFolder) async {
        guard let folder, let env = environment else { return }
        let drain = ReceivedFiles.drain(for: session)
        guard !drain.isDrainingFolder else { drain.folderAgain = true; return }
        drain.isDrainingFolder = true
        defer { drain.isDrainingFolder = false }
        let left = ReceivedFiles.LeftInPlace(key: "PaperNestFilesFolderLeft", base: folder)
        repeat {
            drain.folderAgain = false
            let present = ReceivedFiles.dropped(in: folder)
            left.prune(keeping: present.map(\.url))
            var arriving = false
            var ready: [ReceivedFiles.Dropped] = []
            for item in present where !left.isLeft(item.url) {
                if drain.settling.isSettled(item.url) { ready.append(item) } else { arriving = true }
            }
            for item in ready {
                guard let id = await ReceivedFiles.assetID(of: item.url) else { left.leave(item.url); continue }
                if (try? await env.store.isAssetHeldByLiveItem(id)) == true {
                    ReceivedFiles.coordinatedRemove(item.url)
                    continue
                }
                var destination: FolderID
                do {
                    destination = try await env.store.receivingFolder(named: L10n.receivedInbox).id
                    if let name = item.folder {
                        destination = try await env.store.childFolder(named: name, in: destination).id
                    }
                } catch {
                    presentedError = .saveFailed()
                    return
                }
                while isImporting { try? await Task.sleep(for: .milliseconds(250)) }
                _ = await importedItems(from: [item.url], folder: destination)
                if (try? await env.store.isAssetHeldByLiveItem(id)) == true {
                    ReceivedFiles.coordinatedRemove(item.url)
                } else {
                    left.leave(item.url)
                }
            }
            ReceivedFiles.removeEmptyFolders(in: folder)
            if arriving, drain.later == nil {
                drain.later = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(2500))
                    drain.later = nil
                    await self?.receiveFilesFolder(folder)
                }
            }
        } while drain.folderAgain
    }

    /// Watches PaperTack's folder in the Files app while the app is open,
    /// once per library however many windows there are.
    func watchFilesFolder(_ folder: URL? = ReceivedFiles.filesFolder) {
        guard let folder else { return }
        let drain = ReceivedFiles.drain(for: session)
        guard drain.watcher == nil else { return }
        drain.watcher = ReceivedFiles.FolderWatcher(folder: folder) { [weak self] in
            Task { await self?.receiveFilesFolder(folder) }
        }
    }
}

#if os(macOS)
/// Files sent to PaperTack on the Mac: Finder's Open With, a file dropped on
/// the Dock icon, `open -a`. The app delegate receives them
/// (`application(_:open:)`) and leaves them here; one library window takes
/// them, and with none open one is opened to.
///
/// Measured 2026-12-01 with `open -a` on the dev app: left to SwiftUI, each
/// file opened a new library window (one window, a file sent, two windows);
/// `handlesExternalEvents(preferring:allowing:)` on the window's views did
/// not stop it for files. The library's window group now asks for no window
/// for outside events (`handlesExternalEvents(matching: [])`), and then only
/// the delegate hears a file: without it nothing was imported, so nothing is
/// imported twice.
@MainActor public enum MacFileHandOver {
    /// The library window group's id, for opening one when none is open.
    public static let libraryWindowID = "library"
    static let arrived = Notification.Name("PaperTackFilesHandedOver")
    private(set) static var waiting: [URL] = []
    /// Library windows open now.
    static var windows = 0
    /// Opens a library window; set by the first window to appear.
    static var openWindow: (() -> Void)?

    /// Called by the app delegate with what the system handed over.
    public static func receive(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        waiting.append(contentsOf: files)
        NSApplication.shared.activate()
        if windows == 0, let openWindow {
            // The new window takes them when it appears.
            openWindow()
        } else {
            NotificationCenter.default.post(name: arrived, object: nil)
        }
    }

    /// Everything waiting, once: the window that takes it imports it.
    static func take() -> [URL] {
        defer { waiting = [] }
        return waiting
    }
}

/// Takes what was handed over: the key window at once, any other window a
/// moment later if nothing took it, and a window that opens afterwards when
/// it appears.
private struct MacHandOver: ViewModifier {
    let model: LibraryModel
    @Environment(\.controlActiveState) private var active
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .onAppear {
                MacFileHandOver.windows += 1
                let open = openWindow
                MacFileHandOver.openWindow = { open(id: MacFileHandOver.libraryWindowID) }
            }
            .onDisappear { MacFileHandOver.windows -= 1 }
            .onReceive(NotificationCenter.default.publisher(for: MacFileHandOver.arrived)) { _ in
                let isKey = active == .key
                Task {
                    if !isKey { try? await Task.sleep(for: .milliseconds(300)) }
                    let urls = MacFileHandOver.take()
                    if !urls.isEmpty { await model.receiveFiles(urls) }
                }
            }
            .task(id: model.environment != nil) {
                let urls = MacFileHandOver.take()
                if !urls.isEmpty { await model.receiveFiles(urls) }
            }
    }
}
#endif

extension View {
    /// Receives files sent from other apps in this window: when one is
    /// handed over, once the library has opened, and whenever PaperTack
    /// comes to the front (for any left waiting).
    func receivesFiles(_ model: LibraryModel) -> some View {
        modifier(ReceivesFiles(model: model))
    }
}

private struct ReceivesFiles: ViewModifier {
    let model: LibraryModel
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in Task { await model.receiveFiles([url]) } }
            #if os(macOS)
            .modifier(MacHandOver(model: model))
            #endif
            .task(id: model.environment != nil) {
                var urls: [URL] = []
                #if DEBUG
                if !ReceivedFiles.debugHanded,
                   let path = UserDefaults.standard.string(forKey: "PaperTackDebugReceive"), !path.isEmpty {
                    ReceivedFiles.debugHanded = true
                    urls.append(URL(fileURLWithPath: path))
                }
                #endif
                await model.receiveFiles(urls)
                model.watchFilesFolder()
                await model.receiveFilesFolder()
            }
            .onChange(of: phase) { _, now in
                if now == .active {
                    Task {
                        await model.receiveFiles()
                        await model.receiveFilesFolder()
                    }
                }
            }
    }
}
