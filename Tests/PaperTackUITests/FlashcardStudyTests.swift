import CoreGraphics
import Foundation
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
}
