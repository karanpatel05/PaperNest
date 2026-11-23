import Foundation
import PaperNestCore
import PaperNestStore
import SwiftUI

/// Files other apps send to PaperNest: "Open in PaperNest", Copy to
/// PaperNest in the share sheet, AirDrop.
///
/// iOS copies each one into the app's own `Documents/Inbox` and tells the
/// scene. Each copy is imported into the library's Inbox folder
/// (`FolderID.inbox`) and removed once the import has committed. That
/// directory is also the queue: a copy left there by an app that was killed
/// mid-import is picked up the next time the library opens or PaperNest
/// comes to the front. Only the copies in that directory are ever removed; a
/// file handed over from anywhere else belongs to whoever sent it.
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

    /// One drain at a time for a library, whichever window asks: two iPad
    /// windows must not import the same file twice.
    @MainActor final class Drain {
        var isRunning = false
        /// Something arrived while a drain was running; it goes round again.
        var again = false
        /// Handed over from outside the Inbox directory before the library
        /// was ready, or while it was busy.
        var handed: [URL] = []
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
    /// `-PaperNestDebugReceive <path>` is handed over once per launch, as if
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
            let waiting = directory.map(ReceivedFiles.waiting(in:)) ?? []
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
            // Every copy was imported, set aside for its password, or
            // reported; the sending app still has its own.
            for url in waiting { try? FileManager.default.removeItem(at: url) }
            if batch.count == 1, imported.count == 1 {
                await openImported(imported[0])
            } else if !imported.isEmpty {
                sidebarSelection = .folder(inbox.id)
            }
        } while drain.again
    }
}

extension View {
    /// Receives files sent from other apps in this window: when one is
    /// handed over, once the library has opened, and whenever PaperNest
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
            .task(id: model.environment != nil) {
                var urls: [URL] = []
                #if DEBUG
                if !ReceivedFiles.debugHanded,
                   let path = UserDefaults.standard.string(forKey: "PaperNestDebugReceive"), !path.isEmpty {
                    ReceivedFiles.debugHanded = true
                    urls.append(URL(fileURLWithPath: path))
                }
                #endif
                await model.receiveFiles(urls)
            }
            .onChange(of: phase) { _, now in
                if now == .active { Task { await model.receiveFiles() } }
            }
    }
}
