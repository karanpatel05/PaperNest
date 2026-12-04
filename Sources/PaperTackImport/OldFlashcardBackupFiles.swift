import Foundation

/// The files a backup made before flashcards were removed (owner,
/// 2026-12-04) carries for them: each deck's CSV, and the pictures its
/// Picture column names, which sit beside it. Restoring such a backup leaves
/// them out, rather than making a document of a list of cards that nothing
/// reads any more.
///
/// A deck CSV is known by its first line, which was always English whatever
/// the app's language: `Front,Back`, or `Front,Back,Picture,Picture Side`
/// when a card had a picture. Any other CSV, someone's own, is restored as
/// it always was.
public enum OldFlashcardBackupFiles {
    static let headers: Set<String> = ["Front,Back", "Front,Back,Picture,Picture Side"]
    /// A deck was a few hundred lines; a CSV past this is not one.
    static let largestDeck = 8 * 1024 * 1024

    /// Those of `urls` that are a deck's CSV or one of its pictures.
    public static func among(_ urls: [URL]) -> Set<URL> {
        var found = Set<URL>()
        var pictures = Set<String>()
        for url in urls where url.pathExtension.lowercased() == "csv" {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= largestDeck,
                  let data = try? Data(contentsOf: url) else { continue }
            let rows = rows(String(decoding: data, as: UTF8.self))
            guard let header = rows.first, headers.contains(header.joined(separator: ",")) else { continue }
            found.insert(url)
            for row in rows.dropFirst() where row.count >= 3 && !row[2].isEmpty {
                pictures.insert(url.deletingLastPathComponent().appendingPathComponent(row[2]).standardizedFileURL.path)
            }
        }
        for url in urls where pictures.contains(url.standardizedFileURL.path) { found.insert(url) }
        return found
    }

    /// The rows of a CSV as the deck wrote it: a field is quoted when it
    /// holds a comma, a quote or a line break, its quotes doubled.
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false, afterQuote = false
        for character in text {
            if quoted {
                if character == "\"" { quoted = false; afterQuote = true } else { field.append(character) }
                continue
            }
            switch character {
            case "\"":
                if afterQuote { field.append("\"") }
                quoted = true
                afterQuote = false
            case ",":
                row.append(field); field = ""; afterQuote = false
            case "\r\n", "\n", "\r":
                row.append(field); rows.append(row); row = []; field = ""; afterQuote = false
            default:
                field.append(character); afterQuote = false
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}
