import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Keeping a signature between sessions. Row 23's storage half.
@Suite struct SignatureStoreTests {
    private func signature(_ name: String) -> SavedSignature {
        SavedSignature(name: name, capturing: [
            InkStroke(tool: .pen, color: RGBAColor(red: 0, green: 0, blue: 0, alpha: 1), width: 2,
                      points: [InkPoint(x: 0, y: 0), InkPoint(x: 200, y: 0), InkPoint(x: 200, y: 50)])
        ])!
    }

    @Test func aSignatureSurvivesBeingSavedAndListed() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let mine = signature("Mine")

        try await store.saveSignature(mine)
        let listed = try await store.signatures()

        #expect(listed.count == 1)
        #expect(listed.first?.id == mine.id)
        #expect(listed.first?.name == "Mine")
        #expect(listed.first?.strokes == mine.strokes, "the ink did not survive the round trip")
    }

    @Test func savingTheSameSignatureAgainReplacesIt() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        var mine = signature("Mine")
        try await store.saveSignature(mine)

        mine.name = "Renamed"
        try await store.saveSignature(mine)

        let listed = try await store.signatures()
        #expect(listed.count == 1, "a second copy was kept")
        #expect(listed.first?.name == "Renamed")
    }

    @Test func deletingRemovesOnlyThatSignature() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let first = signature("First")
        let second = signature("Second")
        try await store.saveSignature(first)
        try await store.saveSignature(second)

        try await store.deleteSignature(first.id)

        let listed = try await store.signatures()
        #expect(listed.map(\.name) == ["Second"])
    }

    @Test func signaturesOutliveReopeningTheLibrary() async throws {
        let dir = TempDirectory()
        let mine = signature("Mine")
        do {
            let store = try LibraryStore(directory: dir.url)
            try await store.saveSignature(mine)
        }

        let reopened = try LibraryStore(directory: dir.url)
        #expect(try await reopened.signatures().first?.id == mine.id)
        #expect(try await reopened.schemaVersion() == Schema.latestVersion)
    }

    // MARK: - Initials

    private func initials(_ name: String) -> SavedSignature {
        SavedSignature(name: name, kind: .initials, capturing: [
            InkStroke(tool: .pen, color: RGBAColor(red: 0, green: 0, blue: 0, alpha: 1), width: 2,
                      points: [InkPoint(x: 0, y: 0), InkPoint(x: 30, y: 40)])
        ])!
    }

    @Test func initialsAreKeptAsInitialsBesideSignatures() async throws {
        let dir = TempDirectory()
        let mine = signature("Mine"), short = initials("AR")
        do {
            let store = try LibraryStore(directory: dir.url)
            try await store.saveSignature(mine)
            try await store.saveSignature(short)
        }
        let reopened = try LibraryStore(directory: dir.url)
        let listed = try await reopened.signatures()
        #expect(listed.map(\.kind) == [.signature, .initials])
        #expect(listed.last == short, "the initials did not survive reopening")
    }

    /// A library from before initials (v19): its signatures stay signatures.
    @Test func signaturesFromBeforeInitialsStaySignatures() async throws {
        let dir = TempDirectory()
        try FileManager.default.createDirectory(at: dir.url, withIntermediateDirectories: true)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 19 { try raw.execute(migration.sql) }
        try raw.setUserVersion(19)
        let strokes = String(decoding: try JSONEncoder().encode(signature("Old").strokes), as: UTF8.self)
        try raw.run("INSERT INTO signatures (id, name, strokes_json, created_at) VALUES ('old', 'Old', ?, 1)", [.text(strokes)])
        raw.close()
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        let listed = try await store.signatures()
        #expect(listed.map(\.id) == ["old"] && listed.first?.kind == .signature)
        #expect(try await store.integrityCheck().isEmpty)
    }

    /// Placed like any signature: ink on the page.
    @Test func initialsArePlacedAsInk() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await store.createItem(kind: .notebook, name: "Lease", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let page = try #require(try await store.pages(of: item.id).first)
        let (_, placed) = try await store.placeSignature(initials("AR"), on: page, target: SignatureKind.initials.defaultPlacement)
        #expect(placed.count == 1 && placed.allSatisfy { if case .ink = $0.payload { true } else { false } })
    }

    /// From another device: initials arrive as initials, and a record from a
    /// build before initials (no `kind`) is a signature.
    @Test func syncedRecordsCarryTheKind() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let strokes = String(decoding: try JSONEncoder().encode(initials("AR").strokes), as: UTF8.self)
        func record(_ id: String, kind: String?) -> SyncIncoming {
            var fields: SyncFields = ["name": .string(id), "strokes": .string(strokes), "createdAt": .double(Double(id.count))]
            if let kind { fields["kind"] = .string(kind) }
            return SyncIncoming(record: SyncRecord(key: SyncRecordKey(.signature, id), fields: fields), systemFields: nil)
        }
        _ = try await store.syncApply(modifications: [record("a", kind: "initials"), record("bb", kind: nil),
                                                      record("ccc", kind: "stamp")], deletions: [])
        let byID = Dictionary(uniqueKeysWithValues: try await store.signatures().map { ($0.id, $0.kind) })
        #expect(byID["a"] == .initials)
        #expect(byID["bb"] == .signature, "a record from before initials")
        #expect(byID["ccc"] == .signature, "a kind this build does not know is placed as a signature")
    }
}
