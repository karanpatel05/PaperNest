import Foundation
import Testing
@testable import PaperTackCore

/// Short recognised pieces joined into readable lines, and a transcript as
/// text to share.
@Suite struct TranscriptTests {
    private func piece(_ start: Double, _ end: Double, _ text: String) -> TranscriptLines.Piece {
        .init(start: start, end: end, text: text)
    }

    /// As the recogniser gave them for a generated sentence pair (macOS 26).
    @Test func piecesBecomeSentences() {
        let lines = TranscriptLines.lines(from: [
            piece(0, 0.72, "The quarterly"), piece(0.72, 1.2, " report is"), piece(1.2, 1.62, " ready."),
            piece(1.62, 1.92, " Please"), piece(1.92, 2.28, " review"), piece(2.28, 3.12, " the budget before"),
            piece(3.12, 3.89, " Friday."),
        ])
        #expect(lines == [
            TranscriptLine(start: 0, end: 1.62, text: "The quarterly report is ready."),
            TranscriptLine(start: 1.62, end: 3.89, text: "Please review the budget before Friday."),
        ])
    }

    @Test func aPauseOrALongRunStartsALine() {
        let paused = TranscriptLines.lines(from: [piece(0, 1, "first part"), piece(3, 4, " second part")])
        #expect(paused.map(\.text) == ["first part", "second part"])
        let run = (0..<30).map { piece(Double($0), Double($0) + 1, " word") }
        let lines = TranscriptLines.lines(from: run)
        #expect(lines.count > 1 && lines.allSatisfy { $0.end - $0.start <= TranscriptLines.longest + 1 })
        #expect(lines.map(\.text).joined(separator: " ").split(separator: " ").count == 30, "a word was lost")
    }

    @Test func emptyPiecesAndOddSpacingAreTidied() {
        let lines = TranscriptLines.lines(from: [piece(2, 3, "  later  piece."), piece(0, 1, "   "), piece(0.5, 1.5, "Early ")])
        #expect(lines.map(\.text) == ["Early later piece."], "\(lines)")
        #expect(TranscriptLines.lines(from: []).isEmpty)
    }

    @Test func asTextEachLineHasItsTime() {
        let short = Transcript(locale: "en_US", lines: [
            TranscriptLine(start: 0, end: 2, text: "Hello."), TranscriptLine(start: 65.9, end: 70, text: "Later."),
        ])
        #expect(short.plainText == "[0:00] Hello.\n[1:05] Later.\n")
        let long = Transcript(locale: "en_US", lines: [TranscriptLine(start: 3725, end: 3730, text: "Past an hour.")])
        #expect(long.plainText == "[1:02:05] Past an hour.\n")
        #expect(Transcript(locale: "en_US", lines: []).plainText.isEmpty)
    }
}
