import Foundation
import Testing
@testable import PaperTackImport

/// A backup from before flashcards were removed: its decks' CSV files and
/// the pictures they name are known, and nothing else is.
@Suite struct OldFlashcardBackupFilesTests {
    @Test func aDeckAndItsPicturesAreKnownAndNothingElse() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackOldDecks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String, _ text: String) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            return url
        }
        let deck = try file("Biologie - Fiches.csv", "Front,Back,Picture,Picture Side\r\n"
            + "\"Q, with a comma\",\"A \"\"quoted\"\" answer\r\non two lines\",\"Biologie - Fiches - Image 1.png\",back\r\n"
            + "Plain,Card,,\r\n")
        let picture = try file("Biologie - Fiches - Image 1.png", "png")
        let wordsOnly = try file("Art - Flashcards.csv", "Front,Back\r\nLine,A point moving\r\n")
        let theirs = try file("Scores.csv", "Front,Back,Score\nAda,Lovelace,10\n")
        let unnamed = try file("Other.png", "png")
        let document = try file("Biologie.pdf", "%PDF")
        let found = OldFlashcardBackupFiles.among([deck, picture, wordsOnly, theirs, unnamed, document])
        #expect(found == [deck, picture, wordsOnly])
    }

    @Test func rowsAreReadAsTheDeckWroteThem() {
        let rows = OldFlashcardBackupFiles.rows("Front,Back\r\n\"a,b\",\"say \"\"hi\"\"\"\r\nx,\r\n")
        #expect(rows == [["Front", "Back"], ["a,b", "say \"hi\""], ["x", ""]])
    }
}
