import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
@testable import PaperNestUI

/// Automatic backup: when one is due, what it writes into the folder, and
/// that it only ever removes backups it wrote there itself.
@MainActor @Suite struct AutoBackupTests {
    private let root: URL
    private let defaults: UserDefaults
    private let suite = "AutoBackupTests-\(UUID().uuidString)"

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestAutoBackup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func session(withNotebook: Bool = true) async throws -> LibrarySession {
        let session = LibrarySession(libraryURL: root.appendingPathComponent("Library", isDirectory: true))
        await session.bootstrap()
        let env = try #require(session.environment, "the library did not open")
        if withNotebook {
            _ = try await env.store.createItem(kind: .notebook, name: "Lecture Notes", pages: [
                .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
            ], assets: [])
        }
        return session
    }

    private func folder(_ name: String = "Backups") throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func zips(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".zip") }.sorted()
    }

    private func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    @Test func aBackupIsDueOnlyWhenOnAndAWholeIntervalHasPassed() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hour: TimeInterval = 3600
        #expect(!AutoBackupSchedule.isDue(.off, lastSuccess: nil, lastFailure: nil, now: now), "off is never due")
        #expect(AutoBackupSchedule.isDue(.daily, lastSuccess: nil, lastFailure: nil, now: now), "none yet: due")
        #expect(!AutoBackupSchedule.isDue(.daily, lastSuccess: now - 23 * hour, lastFailure: nil, now: now))
        #expect(AutoBackupSchedule.isDue(.daily, lastSuccess: now - 24 * hour, lastFailure: nil, now: now))
        #expect(!AutoBackupSchedule.isDue(.weekly, lastSuccess: now - 6 * 24 * hour, lastFailure: nil, now: now))
        #expect(AutoBackupSchedule.isDue(.weekly, lastSuccess: now - 7 * 24 * hour, lastFailure: nil, now: now))
        #expect(AutoBackupSchedule.isDue(.daily, lastSuccess: now + hour, lastFailure: nil, now: now),
                "a last backup dated ahead (the clock moved back) does not stop backups for good")
        #expect(!AutoBackupSchedule.isDue(.daily, lastSuccess: nil, lastFailure: now - 0.5 * hour, now: now),
                "a failure holds the next automatic try off for an hour")
        #expect(AutoBackupSchedule.isDue(.daily, lastSuccess: nil, lastFailure: now - 1.5 * hour, now: now))
    }

    @Test func onlyTheOldestOfItsOwnBeyondFiveAreRemoved() {
        #expect(AutoBackupSchedule.toRemove(written: ["a", "b", "c"]).isEmpty)
        #expect(AutoBackupSchedule.toRemove(written: ["a", "b", "c", "d", "e"]).isEmpty)
        #expect(AutoBackupSchedule.toRemove(written: ["a", "b", "c", "d", "e", "f", "g"]) == ["a", "b"])
        let morning = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9, minute: 5))
        #expect(morning.map(AutoBackupSchedule.stamp) == "2026-11-30 09.05", "sortable, and no colon")
    }

    @Test func aNameAlreadyInTheFolderGetsANumber() throws {
        defer { cleanUp() }
        let target = try folder()
        let archive = root.appendingPathComponent("PaperNest Backup 2026-11-30 10.00.zip")
        try Data("zip".utf8).write(to: archive)
        #expect(try AutoBackup.place(archive, in: target) == "PaperNest Backup 2026-11-30 10.00.zip")
        #expect(try AutoBackup.place(archive, in: target) == "PaperNest Backup 2026-11-30 10.00 2.zip")
        #expect(try zips(in: target).count == 2)
    }

    @Test func aBackupWritesTheArchiveIntoTheChosenFolderAndRemembersIt() async throws {
        defer { cleanUp() }
        let session = try await session()
        let env = try #require(session.environment)
        let target = try folder()
        let backup = AutoBackup(defaults: defaults)
        #expect(!backup.hasFolder)
        try backup.chooseFolder(target)
        #expect(backup.folderName == "Backups")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        await backup.perform(env: env, now: now)
        #expect(backup.state == .idle)
        let written = try zips(in: target)
        #expect(written.count == 1)
        #expect(written.first?.contains(AutoBackupSchedule.stamp(now)) == true, "\(written)")
        #expect(backup.lastSuccess == now)
        // Read back from the same defaults: another launch knows it all.
        let later = AutoBackup(defaults: defaults)
        #expect(later.folderName == "Backups")
        #expect(later.lastSuccess == now)
        #expect(later.written == written)
        let attributes = try FileManager.default.attributesOfItem(atPath: target.appendingPathComponent(written[0]).path)
        #expect((attributes[.size] as? Int ?? 0) > 100, "the archive holds the notebook")
    }

    @Test func sixBackupsLeaveTheNewestFiveAndNothingElseIsTouched() async throws {
        defer { cleanUp() }
        let session = try await session()
        let env = try #require(session.environment)
        let target = try folder()
        let mine = target.appendingPathComponent("PaperNest Backup my own copy.zip")
        try Data("keep me".utf8).write(to: mine)
        let backup = AutoBackup(defaults: defaults)
        try backup.chooseFolder(target)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for day in 0..<6 {
            await backup.perform(env: env, now: start + Double(day) * 86_400)
            #expect(backup.state == .idle)
        }
        let left = try zips(in: target)
        #expect(left.count == 6, "five of its own and the person's own copy: \(left)")
        #expect(left.contains(mine.lastPathComponent), "a file PaperNest did not write is never removed")
        #expect(!left.contains { $0.contains(AutoBackupSchedule.stamp(start)) }, "the oldest went")
        #expect(backup.written.count == 5)
    }

    /// A recording made in a notebook goes into the backup as its audio,
    /// named after the notebook and the recording.
    @Test func aNotebooksRecordingsAreInTheBackup() async throws {
        defer { cleanUp() }
        let session = try await session()
        let env = try #require(session.environment)
        let notebook = try #require(try await env.store.items(in: .all).first { $0.item.kind == .notebook })
        let bytes = Data("audio of the lecture".utf8)
        let recording = try await env.store.addRecording(bytes, duration: 3, named: "Recording 1", to: notebook.id)
        let entries = try await LibraryBackupEntries.entries(in: env)
        let files = entries.compactMap { entry -> (String, URL)? in
            if case .file(_, let filename, let url) = entry { return (filename, url) }
            return nil
        }
        #expect(files.map(\.0) == ["Lecture Notes - Recording 1.m4a"])
        #expect(try Data(contentsOf: try #require(files.first).1) == bytes)
        #expect(try await env.store.audioURL(of: recording) == files.first?.1)
    }

    @Test func anEmptyLibraryWritesNothingAndIsNoFailure() async throws {
        defer { cleanUp() }
        let session = try await session(withNotebook: false)
        let env = try #require(session.environment)
        let target = try folder()
        let backup = AutoBackup(defaults: defaults)
        try backup.chooseFolder(target)
        await backup.perform(env: env)
        #expect(backup.state == .idle)
        #expect(try zips(in: target).isEmpty)
        #expect(backup.lastSuccess == nil)
        #expect(backup.lastFailure == nil)
    }

    @Test func aFolderThatHasGoneIsAFailureAndHoldsTheScheduleOff() async throws {
        defer { cleanUp() }
        let session = try await session()
        let env = try #require(session.environment)
        let target = try folder()
        let backup = AutoBackup(defaults: defaults)
        try backup.chooseFolder(target)
        backup.frequency = .daily
        try FileManager.default.removeItem(at: target)
        let now = Date()
        await backup.perform(env: env, now: now)
        #expect(backup.state == .failed(L10n.autoBackupFolderMissing))
        #expect(backup.lastFailure == now)
        #expect(!AutoBackupSchedule.isDue(backup.frequency, lastSuccess: backup.lastSuccess, lastFailure: backup.lastFailure, now: now),
                "not tried again at once")
        // Choosing a folder again clears the failure shown.
        try backup.chooseFolder(try folder("Elsewhere"))
        #expect(backup.state == .idle)
        #expect(backup.written.isEmpty, "a new folder starts a new list")
        #expect(AutoBackup(defaults: defaults).frequency == .daily, "the schedule is kept")
    }
}
