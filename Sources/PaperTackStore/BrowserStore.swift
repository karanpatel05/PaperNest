import Foundation
import PaperTackCore

/// A page kept with the browser's star.
public struct WebBookmark: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let url: URL
    public var title: String
    public let createdAt: Date
    public var modifiedAt: Date
}

/// A page the browser loaded.
public struct WebVisit: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let url: URL
    public var title: String
    public var visitedAt: Date
}

/// The web browser's bookmarks and History (schema v29): library data, so
/// they sync with iCloud like the rest of the library (owner, 2026-12-02:
/// "Sync them through iCloud"). Each bookmark and each visit is a record of
/// its own, with no parent; the page and its title are encrypted
/// (`CloudSchema.encryptedFields`). Ids are random: a record's name is not
/// encrypted, and one made from the address would say which pages they are.
///
/// One bookmark per address and at most `visitLimit` visits, kept on each
/// device as it writes and again after each batch from iCloud
/// (`syncSettleBrowser`), so every device ends with the same ones.
public enum BrowserStore {
    public static let visitLimit = 1000

    static func isWebAddress(_ address: String) -> Bool {
        URL(string: address).map(WebAddress.isWebPage) ?? false
    }
}

extension LibraryStore {
    // MARK: Bookmarks

    /// Newest first.
    public func webBookmarks() throws -> [WebBookmark] {
        try db.query("SELECT id, url, title, created_at, modified_at FROM web_bookmarks ORDER BY created_at DESC, id") { s in
            guard let url = URL(string: s.text(1)) else { return nil }
            return WebBookmark(id: s.text(0), url: url, title: s.text(2), createdAt: s.date(3), modifiedAt: s.date(4))
        }.compactMap { $0 }
    }

    /// Keeps a page, named after its title, or its host when it has none.
    /// Nil, and nothing written, for one already kept or anything but a web
    /// page.
    @discardableResult
    public func addWebBookmark(_ url: URL, title: String?) throws -> WebBookmark? {
        guard WebAddress.isWebPage(url) else { return nil }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = trimmed.isEmpty ? (url.host() ?? url.absoluteString) : trimmed
        return try db.transaction {
            guard try db.query("SELECT 1 FROM web_bookmarks WHERE url = ? LIMIT 1", [.text(url.absoluteString)], map: { $0.int(0) })
                .isEmpty else { return nil }
            // Later than every bookmark already there, so the newest stays
            // first even when the clock does not move between two.
            let last = try db.query("SELECT max(created_at) FROM web_bookmarks") { $0.isNull(0) ? nil : $0.date(0) }.first ?? nil
            let timestamp = now()
            let created = last.map { max(timestamp, $0.addingTimeInterval(0.001)) } ?? timestamp
            let bookmark = WebBookmark(id: UUID().uuidString, url: url, title: name, createdAt: created, modifiedAt: created)
            try db.run("INSERT INTO web_bookmarks (id, url, title, created_at, modified_at) VALUES (?, ?, ?, ?, ?)",
                       [.text(bookmark.id), .text(url.absoluteString), .text(name), .date(created), .date(created)])
            return bookmark
        }
    }

    /// A new name; an empty one, or the same, changes nothing. True when it
    /// changed.
    @discardableResult
    public func renameWebBookmark(_ id: String, to title: String) throws -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        return try db.run("UPDATE web_bookmarks SET title = ?, modified_at = ? WHERE id = ? AND title IS NOT ?",
                          [.text(name), .date(now()), .text(id), .text(name)]) > 0
    }

    public func removeWebBookmark(_ id: String) throws {
        try db.run("DELETE FROM web_bookmarks WHERE id = ?", [.text(id)])
    }

    /// The star letting a page go.
    public func removeWebBookmarks(at url: URL) throws {
        try db.run("DELETE FROM web_bookmarks WHERE url = ?", [.text(url.absoluteString)])
    }

    // MARK: History

    /// Newest first.
    public func webVisits() throws -> [WebVisit] {
        try db.query("SELECT id, url, title, visited_at FROM web_visits ORDER BY visited_at DESC, id DESC LIMIT ?",
                     [.int(Int64(BrowserStore.visitLimit))]) { s in
            guard let url = URL(string: s.text(1)) else { return nil }
            return WebVisit(id: s.text(0), url: url, title: s.text(2), visitedAt: s.date(3))
        }.compactMap { $0 }
    }

    /// A page has loaded: web pages only. The page at the top again moves
    /// its visit to now, with the title if it has one, rather than listing it
    /// twice. At most `BrowserStore.visitLimit` are kept.
    public func recordWebVisit(_ url: URL, title: String?) throws {
        guard WebAddress.isWebPage(url) else { return }
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try db.transaction {
            let newest = try db.query("SELECT id, url, title, visited_at FROM web_visits ORDER BY visited_at DESC, id DESC LIMIT 1") {
                (id: $0.text(0), url: $0.text(1), title: $0.text(2), at: $0.date(3))
            }.first
            let timestamp = newest.map { max(now(), $0.at.addingTimeInterval(0.001)) } ?? now()
            if let newest, newest.url == url.absoluteString {
                try db.run("UPDATE web_visits SET visited_at = ?, title = ? WHERE id = ?",
                           [.date(timestamp), .text(title.isEmpty ? newest.title : title), .text(newest.id)])
            } else {
                try db.run("INSERT INTO web_visits (id, url, title, visited_at) VALUES (?, ?, ?, ?)",
                           [.text(UUID().uuidString), .text(url.absoluteString), .text(title), .date(timestamp)])
                try trimWebVisits()
            }
        }
    }

    /// A title that came after the page was recorded: its newest visit takes
    /// it. Nothing for an empty title or one already there.
    public func retitleWebVisit(_ url: URL, title: String?) throws {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return }
        try db.run("""
            UPDATE web_visits SET title = ?1 WHERE title IS NOT ?1 AND id =
                (SELECT id FROM web_visits WHERE url = ?2 ORDER BY visited_at DESC, id DESC LIMIT 1)
            """, [.text(title), .text(url.absoluteString)])
    }

    public func removeWebVisit(_ id: String) throws {
        try db.run("DELETE FROM web_visits WHERE id = ?", [.text(id)])
    }

    /// Clear History: every visit, on every device the library syncs to.
    public func clearWebVisits() throws {
        try db.run("DELETE FROM web_visits")
    }

    // MARK: From before they synced

    /// Visits from the file History was kept in before it synced, with
    /// their times: web pages only, then the newest `BrowserStore.visitLimit`.
    public func importWebVisits(_ visits: [(url: URL, title: String, visitedAt: Date)]) throws {
        try db.transaction {
            for visit in visits where WebAddress.isWebPage(visit.url) {
                try db.run("INSERT INTO web_visits (id, url, title, visited_at) VALUES (?, ?, ?, ?)",
                           [.text(UUID().uuidString), .text(visit.url.absoluteString), .text(visit.title), .date(visit.visitedAt)])
            }
            try trimWebVisits()
        }
    }

    /// Bookmarks from a file, with their times: the one they were kept in
    /// before they synced, or one exported from another browser. Web pages
    /// only, one per address (the first listed), none for an address already
    /// kept. How many were added.
    @discardableResult
    public func importWebBookmarks(_ bookmarks: [(url: URL, title: String, createdAt: Date)]) throws -> Int {
        try db.transaction {
            var added = 0
            for bookmark in bookmarks where WebAddress.isWebPage(bookmark.url) {
                let address = bookmark.url.absoluteString
                guard try db.query("SELECT 1 FROM web_bookmarks WHERE url = ? LIMIT 1", [.text(address)], map: { $0.int(0) })
                    .isEmpty else { continue }
                let trimmed = bookmark.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = trimmed.isEmpty ? (bookmark.url.host() ?? address) : trimmed
                try db.run("INSERT INTO web_bookmarks (id, url, title, created_at, modified_at) VALUES (?, ?, ?, ?, ?)",
                           [.text(UUID().uuidString), .text(address), .text(name), .date(bookmark.createdAt),
                            .date(bookmark.createdAt)])
                added += 1
            }
            return added
        }
    }

    // MARK: Keeping them tidy

    /// The newest `BrowserStore.visitLimit` visits stay. Ties go by id, so
    /// every device keeps the same ones.
    private func trimWebVisits() throws {
        try db.run("""
            DELETE FROM web_visits WHERE id IN
                (SELECT id FROM web_visits ORDER BY visited_at DESC, id DESC LIMIT -1 OFFSET ?)
            """, [.int(Int64(BrowserStore.visitLimit))])
    }

    /// After a batch from iCloud, with the triggers back on: bookmarks of one
    /// address made on two devices become one (the smaller id, with the
    /// later name), and History is trimmed again. Every device decides the
    /// same, and its deletes and the kept bookmark's name go to the others.
    /// True when anything changed.
    func syncSettleBrowser() throws -> Bool {
        var changed = false
        let doubled = try db.query("SELECT url FROM web_bookmarks GROUP BY url HAVING count(*) > 1") { $0.text(0) }
        for address in doubled {
            let rows = try db.query("SELECT id, title, modified_at FROM web_bookmarks WHERE url = ? ORDER BY id",
                                    [.text(address)]) { (id: $0.text(0), title: $0.text(1), modified: $0.double(2)) }
            guard let kept = rows.first, let latest = rows.max(by: { ($0.modified, $1.id) < ($1.modified, $0.id) }) else { continue }
            if latest.title != kept.title {
                try db.run("UPDATE web_bookmarks SET title = ?, modified_at = ? WHERE id = ?",
                           [.text(latest.title), .double(latest.modified), .text(kept.id)])
            }
            for row in rows.dropFirst() { try db.run("DELETE FROM web_bookmarks WHERE id = ?", [.text(row.id)]) }
            changed = true
        }
        let before = try db.query("SELECT count(*) FROM web_visits") { $0.int(0) }.first ?? 0
        if before > BrowserStore.visitLimit {
            try trimWebVisits()
            changed = true
        }
        return changed
    }
}

/// The browser's bookmarks and History as files a backup holds, readable
/// without PaperTack: the bookmarks in the bookmark file format every
/// browser imports (Netscape's), History as CSV.
public enum BrowserBackup {
    /// Newest first, each with the time it was made.
    public static func bookmarksHTML(_ bookmarks: [WebBookmark], title: String) -> Data {
        var lines = [
            "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
            "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
            "<TITLE>\(escaped(title))</TITLE>",
            "<H1>\(escaped(title))</H1>",
            "<DL><p>",
        ]
        for bookmark in bookmarks {
            let added = Int(bookmark.createdAt.timeIntervalSince1970)
            lines.append("    <DT><A HREF=\"\(escaped(bookmark.url.absoluteString))\" ADD_DATE=\"\(added)\">\(escaped(bookmark.title))</A>")
        }
        lines.append("</DL><p>")
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    /// Newest first: when (ISO 8601, with its offset), the page's title and
    /// its address.
    public static func historyCSV(_ visits: [WebVisit], timeZone: TimeZone = .current) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        var lines = ["Date,Title,Address"]
        for visit in visits {
            lines.append([formatter.string(from: visit.visitedAt), visit.title, visit.url.absoluteString].map(field).joined(separator: ","))
        }
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    /// The bookmarks in a bookmarks file another browser exported (Safari's
    /// File > Export, Chrome's and Firefox's bookmark managers), or a backup's:
    /// every link, in the file's order, with its name and, when given, the
    /// time it was made. Folders are not kept: every link comes out. Empty
    /// when the file holds no link. Addresses are as written; which are web
    /// pages is the library's to decide.
    public static func bookmarks(fromHTML data: Data) -> [(url: URL, title: String, createdAt: Date?)] {
        let html = String(decoding: data, as: UTF8.self)
        guard let link = try? NSRegularExpression(pattern: "<a\\s([^>]*)>(.*?)</a\\s*>",
                                                  options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let href = try? NSRegularExpression(pattern: "\\bhref\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')", options: .caseInsensitive),
              let added = try? NSRegularExpression(pattern: "\\badd_date\\s*=\\s*[\"']?(\\d+)", options: .caseInsensitive),
              let tag = try? NSRegularExpression(pattern: "<[^>]+>") else { return [] }
        let text = html as NSString
        var found: [(url: URL, title: String, createdAt: Date?)] = []
        for match in link.matches(in: html, range: NSRange(location: 0, length: text.length)) {
            let attributes = text.substring(with: match.range(at: 1))
            let inner = text.substring(with: match.range(at: 2))
            let attributeText = attributes as NSString
            guard let target = href.firstMatch(in: attributes, range: NSRange(location: 0, length: attributeText.length)) else { continue }
            let quoted = target.range(at: 1).location != NSNotFound ? target.range(at: 1) : target.range(at: 2)
            let address = unescaped(attributeText.substring(with: quoted)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: address) else { continue }
            let bare = tag.stringByReplacingMatches(in: inner, range: NSRange(location: 0, length: (inner as NSString).length), withTemplate: "")
            let title = unescaped(bare).trimmingCharacters(in: .whitespacesAndNewlines)
            var date: Date?
            if let stamp = added.firstMatch(in: attributes, range: NSRange(location: 0, length: attributeText.length)),
               let value = Double(attributeText.substring(with: stamp.range(at: 1))), value > 0 {
                // Seconds, as browsers write it; milliseconds or microseconds
                // from the odd exporter.
                let seconds = value > 1e14 ? value / 1e6 : value > 1e11 ? value / 1e3 : value
                date = Date(timeIntervalSince1970: seconds)
            }
            found.append((url: url, title: title, createdAt: date))
        }
        return found
    }

    /// The entities a bookmarks file uses: named ones and numbered ones.
    static func unescaped(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[amp...]
            if let semicolon = after.firstIndex(of: ";"), after.distance(from: amp, to: semicolon) <= 10 {
                let name = String(after[after.index(after: amp)..<semicolon])
                let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]
                var replacement: String?
                if let value = named[name.lowercased()] {
                    replacement = value
                } else if name.hasPrefix("#x") || name.hasPrefix("#X"), let code = UInt32(name.dropFirst(2), radix: 16),
                          let scalar = Unicode.Scalar(code) {
                    replacement = String(Character(scalar))
                } else if name.hasPrefix("#"), let code = UInt32(name.dropFirst()), let scalar = Unicode.Scalar(code) {
                    replacement = String(Character(scalar))
                }
                if let replacement {
                    out += replacement
                    rest = after[after.index(after: semicolon)...]
                    continue
                }
            }
            out += "&"
            rest = after.dropFirst()
        }
        return out + rest
    }

    /// Quoted when it holds a comma, a quote or a line break, its quotes doubled.
    static func field(_ text: String) -> String {
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
