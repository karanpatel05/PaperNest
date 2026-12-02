import Foundation

/// One line of a recording's transcript: what was said, and when.
public struct TranscriptLine: Codable, Hashable, Sendable {
    /// Seconds from the start of the recording.
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// What was said in an audio or video file item, recognised on the device in
/// one language, and corrected by hand where the person did (`edited`).
public struct Transcript: Codable, Hashable, Sendable {
    /// The language it was recognised in, as a locale identifier (`en_US`).
    public var locale: String
    public var lines: [TranscriptLine]
    /// A line has been changed by hand since it was recognised.
    public var edited: Bool
    public var createdAt: Date
    public var modifiedAt: Date

    public init(locale: String, lines: [TranscriptLine], edited: Bool = false,
                createdAt: Date = Date(), modifiedAt: Date = Date()) {
        self.locale = locale
        self.lines = lines
        self.edited = edited
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    /// The transcript as text to share: a line each, its time first,
    /// "[1:05] What was said". Hours appear only when the recording has them.
    public var plainText: String {
        let hours = (lines.last?.end ?? 0) >= 3600
        return lines.map { "[\(Self.timestamp($0.start, showingHours: hours))] \($0.text)" }
            .joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
    }

    /// 1:05, or 1:02:05 past an hour; digits as written, whatever the language.
    public static func timestamp(_ seconds: Double, showingHours: Bool) -> String {
        let whole = Int(max(seconds, 0).rounded(.down))
        let (h, m, s) = (whole / 3600, whole / 60 % 60, whole % 60)
        return showingHours ? String(format: "%d:%02d:%02d", h, m, s)
                            : String(format: "%d:%02d", whole / 60, s)
    }
}

/// The short pieces a recogniser gives ("The quarterly", " report is",
/// " ready.") joined into lines a person reads: a line ends at the end of a
/// sentence, at a pause, or once it has run long.
public enum TranscriptLines {
    public struct Piece: Hashable, Sendable {
        public var start: Double
        public var end: Double
        public var text: String

        public init(start: Double, end: Double, text: String) {
            self.start = start
            self.end = end
            self.text = text
        }
    }

    /// Silence this long starts a new line.
    public static let pause: Double = 1.2
    /// A line this long ends at the next piece, sentence or not.
    public static let longest: Double = 20

    public static func lines(from pieces: [Piece]) -> [TranscriptLine] {
        var lines: [TranscriptLine] = []
        var current: (start: Double, end: Double, text: String)?

        func close() {
            if let line = current {
                let text = tidy(line.text)
                if !text.isEmpty { lines.append(TranscriptLine(start: line.start, end: line.end, text: text)) }
            }
            current = nil
        }

        for piece in pieces.sorted(by: { $0.start < $1.start }) where !tidy(piece.text).isEmpty {
            if let line = current, piece.start - line.end >= pause || line.end - line.start >= longest {
                close()
            }
            if let line = current {
                current = (line.start, max(line.end, piece.end), line.text + piece.text)
            } else {
                current = (piece.start, piece.end, piece.text)
            }
            if let last = tidy(current?.text ?? "").last, ".?!…。？！".contains(last) { close() }
        }
        close()
        return lines
    }

    /// Spaces trimmed at the ends and run together inside.
    static func tidy(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
