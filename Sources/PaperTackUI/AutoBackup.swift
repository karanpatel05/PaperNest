import Foundation
import Observation
import PaperTackCore
import PaperTackExport
import PaperTackStore

/// How often PaperTack backs the library up by itself.
enum AutoBackupFrequency: String, CaseIterable, Identifiable, Sendable {
    case off, daily, weekly

    var id: String { rawValue }

    /// How old the last backup may get before the next is due.
    var interval: TimeInterval? {
        switch self {
        case .off: nil
        case .daily: 24 * 60 * 60
        case .weekly: 7 * 24 * 60 * 60
        }
    }

    var title: String {
        switch self {
        case .off: L10n.autoBackupOff
        case .daily: L10n.autoBackupDaily
        case .weekly: L10n.autoBackupWeekly
        }
    }
}

/// The rules on their own: when a backup is due, and which old ones go.
enum AutoBackupSchedule {
    /// How many of its own backups PaperTack keeps in the folder.
    static let kept = 5
    /// How long a failed attempt holds off the next automatic one, so a
    /// folder that has gone away is not tried every time the app comes back.
    static let retryAfterFailure: TimeInterval = 60 * 60

    /// Due when automatic backup is on and there is no backup yet, or the
    /// last one is a whole interval old — or dated ahead of now, after a
    /// clock change — unless an attempt failed within the last hour.
    static func isDue(_ frequency: AutoBackupFrequency, lastSuccess: Date?, lastFailure: Date?, now: Date) -> Bool {
        guard let interval = frequency.interval else { return false }
        if let lastFailure, now >= lastFailure, now.timeIntervalSince(lastFailure) < retryAfterFailure { return false }
        guard let lastSuccess else { return true }
        return now < lastSuccess || now.timeIntervalSince(lastSuccess) >= interval
    }

    /// Of the archives this app wrote to the folder, oldest first, the ones to
    /// remove so that only the newest `keeping` stay. Nothing else in the
    /// folder is ever listed: only names PaperTack wrote there itself.
    static func toRemove(written: [String], keeping: Int = kept) -> [String] {
        Array(written.dropLast(keeping))
    }

    /// The date and time in an archive's name: sortable, and free of the
    /// colon that Finder and the Files app show as a slash.
    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: date)
    }
}

/// What a backup holds: every document (not Recently Deleted) as its pages,
/// every other file as its original, every recording made in a document as
/// its audio, named after the document and the recording, each document's
/// flashcards as a CSV file (and their pictures beside it), and the web browser's bookmarks (a file any
/// browser imports) and History (CSV). Shared by Export All and the
/// automatic backup, so both hold the same things.
enum LibraryBackupEntries {
    static func entries(in env: AppEnvironment) async throws -> [LibraryExportEntry] {
        var entries: [LibraryExportEntry] = []
        for summary in try await env.store.items(in: .all) {
            if let payload = summary.file {
                // A backup that quietly dropped the user's files would not be
                // a backup. The original is resolved through the record's own
                // kind, because an assumed kind names a file that was never
                // written and fails the entire backup over one shared original.
                entries.append(.file(name: summary.item.name, originalFilename: payload.originalFilename,
                                     url: try await env.store.originalURL(for: payload.assetID)))
            } else {
                entries.append(.document(LibraryExportItem(name: summary.item.name,
                                                           pages: try await env.store.pages(of: summary.id))))
                // Its recordings too: a backup that dropped them would lose
                // what was said in a lecture for good.
                for recording in try await env.store.recordings(of: summary.id) {
                    let name = "\(summary.item.name) - \(recording.name)"
                    entries.append(.file(name: name, originalFilename: "\(name).m4a",
                                         url: try await env.store.audioURL(of: recording)))
                }
                // And its flashcards, as one CSV file, readable without the app,
                // each card's picture beside it and named in it. A picture
                // still only in iCloud is not on this device to back up.
                let cards = try await env.store.flashcards(of: summary.id)
                if !cards.isEmpty {
                    let name = "\(summary.item.name) - \(L10n.flashcardsTitle)"
                    var pictureFiles: [Flashcard.ID: String] = [:]
                    for (index, card) in cards.enumerated() {
                        guard let picture = card.picture,
                              (try await env.store.flashcardPictureIsOnlyInICloud(picture)) == false else { continue }
                        let url = try await env.store.flashcardPictureURL(picture)
                        let file = "\(name) - \(L10n.flashcardPicture) \(index + 1)"
                        pictureFiles[card.id] = "\(file).\(url.pathExtension)"
                        entries.append(.file(name: file, originalFilename: "\(file).\(url.pathExtension)", url: url))
                    }
                    entries.append(.data(name: name, filename: "\(name).csv",
                                         data: FlashcardCSV.data(for: cards, pictureFiles: pictureFiles)))
                }
            }
        }
        // The web browser's bookmarks and History (owner, 2026-12-02: "Yes,
        // backups"), each only when there is something in it.
        let bookmarks = try await env.store.webBookmarks()
        if !bookmarks.isEmpty {
            let name = L10n.webBookmarksTitle
            entries.append(.data(name: name, filename: "\(name).html",
                                 data: BrowserBackup.bookmarksHTML(bookmarks, title: name)))
        }
        let visits = try await env.store.webVisits()
        if !visits.isEmpty {
            let name = L10n.webHistoryTitle
            entries.append(.data(name: name, filename: "\(name).csv", data: BrowserBackup.historyCSV(visits)))
        }
        return entries
    }
}

/// Backs the library up by itself into a folder the person chose (iCloud
/// Drive, On My iPhone, a Mac folder, another provider in Files): the same
/// ZIP as Export All, on a schedule, keeping the newest five it made.
///
/// It runs while PaperTack is open — when the library opens and whenever the
/// app comes to the front, if one is due — and never blocks anything. Settings
/// live in user defaults, never in the library: they belong to this device.
@MainActor @Observable
final class AutoBackup {
    static let shared = AutoBackup(defaults: .standard)

    enum State: Equatable {
        case idle
        case running
        case failed(String)
    }

    private enum Key {
        static let frequency = "autoBackup.frequency"
        static let folder = "autoBackup.folder"
        static let folderName = "autoBackup.folderName"
        static let lastSuccess = "autoBackup.lastSuccess"
        static let lastFailure = "autoBackup.lastFailure"
        static let written = "autoBackup.written"
        /// DEBUG only: a folder path used as the chosen folder, for tests.
        static let debugFolder = "PaperTackDebugBackupFolder"
    }

    private let defaults: UserDefaults
    private(set) var state: State = .idle
    private(set) var folderName: String?
    private(set) var lastSuccess: Date?
    private(set) var lastFailure: Date?
    /// The archives written to the current folder, oldest first.
    private(set) var written: [String]
    private var task: Task<Void, Never>?

    var frequency: AutoBackupFrequency {
        didSet { defaults.set(frequency.rawValue, forKey: Key.frequency) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        #if DEBUG
        // UI tests start from nothing: the app's defaults outlive a run.
        if defaults.bool(forKey: "PaperTackDebugResetAutoBackup") {
            for key in [Key.frequency, Key.folder, Key.folderName, Key.lastSuccess, Key.lastFailure, Key.written] {
                defaults.removeObject(forKey: key)
            }
        }
        #endif
        frequency = defaults.string(forKey: Key.frequency).flatMap(AutoBackupFrequency.init(rawValue:)) ?? .off
        folderName = defaults.string(forKey: Key.folderName)
        lastSuccess = defaults.object(forKey: Key.lastSuccess) as? Date
        lastFailure = defaults.object(forKey: Key.lastFailure) as? Date
        written = defaults.stringArray(forKey: Key.written) ?? []
        #if DEBUG
        if let path = defaults.string(forKey: Key.debugFolder), !path.isEmpty {
            folderName = URL(fileURLWithPath: path).lastPathComponent
        }
        #endif
    }

    var hasFolder: Bool { folderName != nil }

    /// Remembers `url`, a folder the person picked, for later launches. A new
    /// folder starts a new list of backups: none written elsewhere is ever
    /// removed from it.
    func chooseFolder(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        defaults.set(try Self.bookmark(for: url), forKey: Key.folder)
        defaults.set(url.lastPathComponent, forKey: Key.folderName)
        folderName = url.lastPathComponent
        written = []
        defaults.set(written, forKey: Key.written)
        if case .failed = state { state = .idle }
    }

    /// Starts a backup if one is due and a folder has been chosen.
    func runIfDue(_ session: LibrarySession, now: Date = Date()) {
        guard hasFolder,
              AutoBackupSchedule.isDue(frequency, lastSuccess: lastSuccess, lastFailure: lastFailure, now: now) else { return }
        start(session)
    }

    /// Back Up Now: a backup whatever the schedule.
    func runNow(_ session: LibrarySession) { start(session) }

    private func start(_ session: LibrarySession) {
        guard state != .running, let env = session.environment else { return }
        state = .running
        task = Task { await perform(env: env) }
    }

    /// One backup: the archive is made, copied into the folder under a name
    /// not already there, and the oldest of PaperTack's own beyond five are
    /// removed. An empty library has nothing to back up and is not a failure.
    func perform(env: AppEnvironment, now: Date = Date()) async {
        guard let folder = resolvedFolder() else {
            fail(L10n.autoBackupFolderMissing, at: now)
            return
        }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            let entries = try await LibraryBackupEntries.entries(in: env)
            guard !entries.isEmpty else {
                state = .idle
                return
            }
            let output = try await env.exporter.exportArchive(entries,
                                                              archiveName: L10n.backupArchiveName(AutoBackupSchedule.stamp(now)))
            defer { output.removeTemporaryFiles() }
            let archive = output.files[0]
            let name = try await Task.detached { try Self.place(archive, in: folder) }.value
            written.append(name)
            let removing = AutoBackupSchedule.toRemove(written: written)
            await Task.detached { Self.remove(removing, from: folder) }.value
            written.removeFirst(removing.count)
            defaults.set(written, forKey: Key.written)
            lastSuccess = now
            lastFailure = nil
            defaults.set(now, forKey: Key.lastSuccess)
            defaults.removeObject(forKey: Key.lastFailure)
            state = .idle
        } catch is CancellationError {
            state = .idle
        } catch {
            fail(FileManager.default.fileExists(atPath: folder.path) ? L10n.autoBackupFailed : L10n.autoBackupFolderMissing,
                 at: now)
        }
    }

    private func fail(_ message: String, at date: Date) {
        lastFailure = date
        defaults.set(date, forKey: Key.lastFailure)
        state = .failed(message)
    }

    private func resolvedFolder() -> URL? {
        #if DEBUG
        if let path = defaults.string(forKey: Key.debugFolder), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        #endif
        guard let data = defaults.data(forKey: Key.folder) else { return nil }
        var stale = false
        guard let url = Self.resolve(data, stale: &stale) else { return nil }
        if stale, let fresh = try? Self.bookmark(for: url) { defaults.set(fresh, forKey: Key.folder) }
        return url
    }

    private nonisolated static func bookmark(for url: URL) throws -> Data {
        #if os(macOS)
        // A sandboxed Mac app keeps a folder across launches through a
        // security-scoped bookmark; outside the sandbox a plain one does.
        if let scoped = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            return scoped
        }
        #endif
        return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private nonisolated static func resolve(_ data: Data, stale: inout Bool) -> URL? {
        #if os(macOS)
        if let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                              bookmarkDataIsStale: &stale) {
            return url
        }
        #endif
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    /// Copies `archive` into `folder` under its own name, or with " 2", " 3"…
    /// if that is taken, through a file coordinator (the folder may belong to
    /// a provider such as iCloud Drive). Returns the name it was written as.
    nonisolated static func place(_ archive: URL, in folder: URL) throws -> String {
        let manager = FileManager.default
        let base = archive.deletingPathExtension().lastPathComponent
        let ext = archive.pathExtension
        var name = archive.lastPathComponent
        var number = 2
        while manager.fileExists(atPath: folder.appendingPathComponent(name).path) {
            name = "\(base) \(number).\(ext)"
            number += 1
        }
        let destination = folder.appendingPathComponent(name)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &coordinationError) { url in
            do { try manager.copyItem(at: archive, to: url) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        return name
    }

    /// Removes the named archives from `folder`, each only if it is there.
    nonisolated static func remove(_ names: [String], from folder: URL) {
        for name in names {
            let url = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &error) { url in
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
