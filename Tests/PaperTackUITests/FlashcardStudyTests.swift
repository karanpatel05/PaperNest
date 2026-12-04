import CoreGraphics
import Foundation
import SQLite3
import Testing
import PaperTackCore
import PaperTackStore
@testable import PaperTackUI

/// A sitting of study: due cards first, earliest first, then new ones up to
/// the limit; Again sends a card round once more; the counts say so. And a
/// backup holds a deck as CSV.
@MainActor @Suite struct FlashcardStudyTests {
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private let item = ItemID(rawValue: "notebook")

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func card(_ front: String, made offset: TimeInterval, due: Date? = nil, interval: Double = 0) -> Flashcard {
        Flashcard(itemID: item, front: front, back: "", createdAt: now.addingTimeInterval(offset), modifiedAt: now,
                  schedule: due == nil ? .new : FlashcardSchedule(dueAt: due, intervalDays: interval, reviews: 2))
    }

    @Test func dueCardsComeFirstThenNewOnesUpToTheLimit() {
        let cards = [
            card("new 1", made: 0),
            card("due later today", made: 1, due: now.addingTimeInterval(3600), interval: 3),
            card("not due", made: 2, due: now.addingTimeInterval(5 * 86_400), interval: 5),
            card("due yesterday", made: 3, due: now.addingTimeInterval(-86_400), interval: 4),
            card("new 2", made: 4),
            card("new 3", made: 5),
        ]
        let queue = FlashcardStudyQueue(cards: cards, at: now, calendar: utc, newLimit: 1)
        let fronts = queue.remaining.compactMap { id in cards.first { $0.id == id }?.front }
        #expect(fronts == ["due yesterday", "due later today", "new 1"], "\(fronts)")
        #expect(queue.total == 3 && queue.position == 1)
    }

    @Test func againSendsACardRoundOnceMore() {
        let cards = [card("a", made: 0), card("b", made: 1)]
        var queue = FlashcardStudyQueue(cards: cards, at: now, calendar: utc)
        queue.answer(.again)
        #expect(queue.current == cards[1].id && queue.remaining == [cards[1].id, cards[0].id])
        #expect(queue.finished == 0 && queue.position == 1)
        queue.answer(.good)
        queue.answer(.easy)
        #expect(queue.isDone && queue.finished == 2 && queue.current == nil)
        queue.answer(.good)
        #expect(queue.finished == 2, "nothing left to answer")
    }

    @Test func eachAnswerSaysTheGapItWouldGive() {
        let again = FlashcardIntervalText.after(.new, grade: .again, at: now)
        let good = FlashcardIntervalText.after(.new, grade: .good, at: now)
        #expect(again.contains("10"), "\(again)")
        #expect(good.contains("2") && !good.contains("10"), "\(good)")
    }

    /// A notebook's cards go into the backup as one CSV file, named after it.
    @Test func aNotebooksCardsAreInTheBackupAsCSV() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackFlashcardBackup-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = LibrarySession(libraryURL: directory)
        await session.bootstrap()
        let env = try #require(session.environment)
        let notebook = try await env.store.createItem(kind: .notebook, name: "Biology", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        #expect(try await LibraryBackupEntries.entries(in: env).allSatisfy {
            if case .data = $0 { false } else { true }
        }, "no deck, no file")
        _ = try await env.store.addFlashcard(front: "Mitochondria", back: "Power plant, of the cell", to: notebook.id)
        let decks = try await LibraryBackupEntries.entries(in: env).compactMap { entry -> (String, Data)? in
            if case .data(_, let filename, let data) = entry { return (filename, data) }
            return nil
        }
        #expect(decks.map(\.0) == ["Biology - \(L10n.flashcardsTitle).csv"])
        let deck = try #require(decks.first)
        #expect(String(decoding: deck.1, as: UTF8.self) == "Front,Back\r\nMitochondria,\"Power plant, of the cell\"\r\n")
    }

    /// A card's picture is in the backup beside the deck's CSV, which names
    /// its file and side; a card without one leaves those columns empty.
    @Test func aCardsPictureIsInTheBackupBesideItsDeck() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackFlashcardPictures-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = LibrarySession(libraryURL: directory)
        await session.bootstrap()
        let env = try #require(session.environment)
        let notebook = try await env.store.createItem(kind: .notebook, name: "Biology", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        _ = try await env.store.addFlashcard(front: "Osmosis", back: "Water", to: notebook.id)
        let bytes = Data("PNG-synthetic-heart".utf8)
        let staged = try env.store.assets.store(bytes, kind: .png, originalFilename: nil)
        _ = try await env.store.addFlashcard(front: "Label the heart", back: "", picture: .staged(staged, .back), to: notebook.id)
        let entries = try await LibraryBackupEntries.entries(in: env)
        let name = "Biology - \(L10n.flashcardsTitle)"
        let pictures = entries.compactMap { entry -> (String, URL)? in
            if case .file(_, let filename, let url) = entry, filename.hasPrefix(name) { return (filename, url) }
            return nil
        }
        #expect(pictures.map(\.0) == ["\(name) - \(L10n.flashcardPicture) 2.png"])
        #expect(try pictures.first.map { try Data(contentsOf: $0.1) } == bytes)
        let deck = try #require(entries.compactMap { entry -> Data? in
            if case .data(_, let filename, let data) = entry, filename == "\(name).csv" { return data }
            return nil
        }.first)
        #expect(String(decoding: deck, as: UTF8.self) == """
            Front,Back,Picture,Picture Side\r\nOsmosis,Water,,\r\nLabel the heart,,\(name) - \(L10n.flashcardPicture) 2.png,back\r\n
            """)
    }

    /// The library's deck: every notebook's cards; an answer and an edit
    /// written to each card's own notebook; sync told after each; nothing
    /// to add a card to.
    @Test func theLibrarysDeckStudiesAndEditsEachCardInItsOwnNotebook() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackLibraryDeck-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = LibrarySession(libraryURL: directory)
        await session.bootstrap()
        let env = try #require(session.environment)
        let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))]
        let biology = try await env.store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        let art = try await env.store.createItem(kind: .notebook, name: "Art", pages: page, assets: [])
        let cell = try await env.store.addFlashcard(front: "Cell", back: "Unit of life", to: biology.id)
        let line = try await env.store.addFlashcard(front: "Line", back: "", to: art.id)

        var told = 0
        let deck = FlashcardDeck(libraryStore: env.store, changed: { told += 1 })
        await deck.refresh()
        #expect(Set(deck.cards.map(\.id)) == [cell.id, line.id])
        #expect(deck.decks.map(\.name) == ["Art", "Biology"])
        #expect(deck.cards(of: art.id).map(\.id) == [line.id])
        #expect(deck.itemID == nil)

        #expect(await deck.review(try #require(deck.cards.first { $0.id == line.id }), grade: .good))
        #expect(try await env.store.flashcards(of: art.id).first?.schedule.reviews == 1, "answered in its own notebook")
        #expect(await deck.update(try #require(deck.cards.first { $0.id == cell.id }), front: "Cell", back: "Smallest unit of life"))
        #expect(try await env.store.flashcards(of: biology.id).first?.back == "Smallest unit of life")
        #expect(told == 2, "sync told after each change")
        #expect(await !deck.add(front: "Q", back: "A"), "the library's deck has no notebook to add to")
        #expect(deck.problem != nil && told == 2)
    }

    /// A document's own deck (the title menu's Flashcards…, Make Flashcard)
    /// tells sync after each change saved: a card made, edited, studied and
    /// deleted each move the session on, as the library's sheets do.
    @Test func aDocumentsDeckTellsSyncAfterEachChange() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackDocumentDeck-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = LibrarySession(libraryURL: directory)
        await session.bootstrap()
        let env = try #require(session.environment)
        let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))]
        let biology = try await env.store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        let deck = FlashcardDeck(document: DocumentModel(itemID: biology.id, session: session))
        #expect(deck.itemID == biology.id)

        var token = session.changeToken
        #expect(await deck.add(front: "Cell", back: "Unit of life"))
        #expect(session.changeToken > token, "a card made tells sync")
        let card = try #require(deck.cards.first)
        #expect(try await env.store.flashcards(of: biology.id).map(\.id) == [card.id], "saved before it is shown")

        token = session.changeToken
        #expect(await deck.update(card, front: "Cell", back: "Smallest unit of life"))
        #expect(session.changeToken > token, "a card edited tells sync")

        token = session.changeToken
        #expect(await deck.review(try #require(deck.cards.first), grade: .good))
        #expect(session.changeToken > token, "a card studied tells sync")

        token = session.changeToken
        await deck.delete(try #require(deck.cards.first))
        #expect(session.changeToken > token, "a card deleted tells sync")
        #expect(try await env.store.flashcards(of: biology.id).isEmpty)
    }

    /// Due today (not new) and new, across decks.
    @Test func countsAcrossDecks() {
        var learnt = Flashcard(itemID: item, front: "Q", back: "", createdAt: now, modifiedAt: now)
        learnt.schedule = FlashcardScheduler.next(after: .new, grade: .good, at: now.addingTimeInterval(-3 * 86_400))
        var later = Flashcard(itemID: ItemID(rawValue: "other"), front: "Q2", back: "", createdAt: now, modifiedAt: now)
        later.schedule = FlashcardScheduler.next(after: .new, grade: .easy, at: now)
        let fresh = Flashcard(itemID: ItemID(rawValue: "other"), front: "Q3", back: "", createdAt: now, modifiedAt: now)
        let counts = FlashcardDeck.counts(of: [learnt, later, fresh], at: now, calendar: utc)
        #expect(counts.due == 1 && counts.new == 1, "\(counts)")
    }

    /// A read that fails is not a deck with no cards: `readFailed` says so,
    /// and the cards already shown stay. The flashcards table is dropped
    /// behind the store's back so its next read fails.
    @Test func aFailedReadIsToldApartFromAnEmptyDeck() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackDeckReadFails-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = LibrarySession(libraryURL: directory)
        await session.bootstrap()
        let env = try #require(session.environment)
        let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))]
        let biology = try await env.store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        _ = try await env.store.addFlashcard(front: "Cell", back: "Unit of life", to: biology.id)

        let shown = FlashcardDeck(libraryStore: env.store, changed: {})
        await shown.refresh()
        #expect(shown.cards.count == 1 && !shown.readFailed)

        var database: OpaquePointer?
        try #require(sqlite3_open_v2(directory.appendingPathComponent(LibraryStore.databaseFilename).path,
                                     &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        defer { sqlite3_close(database) }
        try #require(sqlite3_exec(database, "DROP TABLE flashcards", nil, nil, nil) == SQLITE_OK)

        await shown.refresh()
        #expect(shown.readFailed, "a failed read is told")
        #expect(shown.cards.count == 1, "the cards already shown stay")

        let opened = FlashcardDeck(itemID: biology.id, store: env.store, changed: {})
        await opened.refresh()
        #expect(opened.readFailed && opened.cards.isEmpty, "a deck opened now says it could not read, not that it has none")
    }
}
