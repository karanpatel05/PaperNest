import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestRender
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// Find & Redact: what is found on a page and where, and that applying
/// redacts exactly the chosen pages so the words are gone from them.
@MainActor @Suite(.serialized) struct FindRedactTests {
    /// One line of words, each a fragment with its own box, 0.1 of the page
    /// wide and spaced along the line.
    private func layout(_ words: [String], y: Double = 0.2) -> PageTextLayout {
        let fragments = words.enumerated().map { index, word in
            PageTextLayout.Fragment(text: word, box: .exact(x: 0.05 + Double(index) * 0.12, y: y, width: 0.1, height: 0.02),
                                    spaceAfter: index < words.count - 1)
        }
        return PageTextLayout(lines: [.init(fragments: fragments, origin: .embedded)])
    }

    private let size = CGSize(width: 600, height: 800)

    @Test func wordsArePaintedWhereTheyAreWithTheFindOptions() {
        let page = layout(["The", "Budget", "and", "budgets", "for", "BUDGET"])
        let all = RedactionFinder.matches(in: page, query: "budget", options: [], patterns: [], sourceSize: size)
        #expect(all.count == 3, "inside a longer word too, any case: \(all.map(\.text))")
        let whole = RedactionFinder.matches(in: page, query: "budget", options: [.wholeWords], patterns: [], sourceSize: size)
        #expect(whole.count == 2)
        let cased = RedactionFinder.matches(in: page, query: "Budget", options: [.matchCase], patterns: [], sourceSize: size)
        #expect(cased.count == 1)
        // The area covers its word and a margin of 1.5 points around it.
        let area = try? #require(cased.first?.areas.first)
        #expect(area.map { abs($0.x - (0.17 - 1.5 / 600)) < 1e-9 } == true, "\(String(describing: area))")
        #expect(area.map { abs($0.height - (0.02 + 3.0 / 800)) < 1e-9 } == true)
        #expect(RedactionFinder.matches(in: page, query: "  ", options: [], patterns: [], sourceSize: size).isEmpty)
    }

    @Test func emailAddressesAndPhoneNumbersAreFoundAndOverlapsAreOne() {
        let page = layout(["Write", "jane@example.com", "or", "call", "(415)", "555-0100", "today"])
        let emails = RedactionFinder.matches(in: page, query: "", options: [], patterns: [.emailAddresses], sourceSize: size)
        #expect(emails.map(\.text) == ["jane@example.com"])
        let phones = RedactionFinder.matches(in: page, query: "", options: [], patterns: [.phoneNumbers], sourceSize: size)
        #expect(phones.count == 1, "\(phones.map(\.text))")
        #expect(phones.first?.areas.count == 1, "one line, one area")
        // "jane" lies inside the address: one match, not two areas over it.
        let both = RedactionFinder.matches(in: page, query: "jane", options: [], patterns: [.emailAddresses], sourceSize: size)
        #expect(both.count == 1)
        #expect(RedactionFinder.matches(in: layout(["Nothing", "here"]), query: "", options: [],
                                        patterns: [.emailAddresses, .phoneNumbers], sourceSize: size).isEmpty)
    }

    @Test func rangesAreMergedAndAreasStayOnThePage() {
        #expect(RedactionFinder.merge([5..<9, 0..<3, 2..<4, 9..<12, 20..<21]) == [0..<4, 5..<12, 20..<21])
        let corner = RedactionFinder.padded(.exact(x: 0, y: 0.99, width: 0.2, height: 0.01), sourceSize: size)
        #expect(corner.x == 0 && corner.y + corner.height <= 1.0 + 1e-12)
    }

    /// A three-page statement: the budget on pages 1 and 3, nothing on 2.
    private func opened() async throws -> (URL, DocumentModel, LibraryStore, PageRenderer) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestFindRedact-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let store = try #require(session.environment?.store)
        let renderer = try #require(session.environment?.renderer)
        let data = SyntheticDocuments.textPDF(pages: ["BUDGET 2026 SECRET", "Nothing to hide", "Final BUDGET figures"])
        let item = try await DocumentImporter(store: store).importItem(.data(data, name: "Statement"))
        let model = DocumentModel(itemID: item.id, session: session)
        await model.load()
        return (root, model, store, renderer)
    }

    @Test func applyingRedactsTheChosenPagesAndTheWordsAreGone() async throws {
        let (root, document, store, renderer) = try await opened()
        defer { try? FileManager.default.removeItem(at: root) }
        let find = FindRedactModel(document: document)
        find.query = "budget"
        await find.search()
        #expect(find.phase == .results)
        #expect(find.results.map(\.number) == [1, 3])
        #expect(find.matchCount == 2)
        // All three pages are one PDF, and page 2 is not being redacted: its
        // original, words and all, stays in the library. Said before applying.
        #expect(find.keepsOriginalInLibrary)
        let before = try await store.pages(of: document.itemID)

        let undo = UndoManager()
        undo.registerUndo(withTarget: NSObject()) { _ in }
        await find.apply(undoManager: undo)
        #expect(find.phase == .finished(redacted: 2, shared: 2), "and the engine says so for both pages")
        #expect(!undo.canUndo, "no Undo after a redaction")

        let after = try await store.pages(of: document.itemID)
        #expect(after.map(\.id) == before.map(\.id), "the pages keep their places")
        for (index, page) in after.enumerated() {
            let text = try await renderer.textLayout(for: page).text.lowercased()
            if index == 1 {
                #expect(page.content == before[1].content, "a page without a match is untouched")
                #expect(text.contains("nothing"))
            } else {
                #expect(!text.contains("budget"), "page \(index + 1) still has the word: \(text)")
                if case .image = page.content {} else { Issue.record("page \(index + 1) is not the redacted picture") }
            }
        }
    }

    @Test func aPageLeftOutIsNotRedacted() async throws {
        let (root, document, store, _) = try await opened()
        defer { try? FileManager.default.removeItem(at: root) }
        let find = FindRedactModel(document: document)
        find.query = "budget"
        await find.search()
        let before = try await store.pages(of: document.itemID)
        find.results[1].isChosen = false
        await find.apply(undoManager: nil)
        #expect(find.phase == .finished(redacted: 1, shared: 1))
        let after = try await store.pages(of: document.itemID)
        #expect(after[2].content == before[2].content, "page 3 was left out and is as it was")
        #expect(after[0].content != before[0].content)
    }

    /// Pages that are each their own original (pictures) share nothing: no
    /// warning before, none after.
    @Test func pagesOfTheirOwnLeaveNoOriginalBehind() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestFindRedact-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let store = try #require(session.environment?.store)
        // One PDF per page: each page its own original.
        var staged: [AssetFileStore.StagedAsset] = []
        for text in ["BUDGET one", "BUDGET two"] {
            staged.append(try store.assets.store(SyntheticDocuments.textPDF(pages: [text]), kind: .pdf, originalFilename: nil))
        }
        let item = try await store.createItem(kind: .document, name: "Two", pages: staged.map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage($0.id, index: 0))
        }, assets: staged)
        let document = DocumentModel(itemID: item.id, session: session)
        await document.load()
        let find = FindRedactModel(document: document)
        find.query = "budget"
        await find.search()
        #expect(find.results.count == 2)
        #expect(!find.keepsOriginalInLibrary)
        await find.apply(undoManager: nil)
        #expect(find.phase == .finished(redacted: 2, shared: 0))
    }

    @Test func aDocumentWithNoTextSaysSo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestFindRedact-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let store = try #require(session.environment?.store)
        let item = try await store.createItem(kind: .notebook, name: "Blank", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let document = DocumentModel(itemID: item.id, session: session)
        await document.load()
        let find = FindRedactModel(document: document)
        find.query = "anything"
        await find.search()
        #expect(find.noText)
        #expect(find.results.isEmpty)
    }
}
