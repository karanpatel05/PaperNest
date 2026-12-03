import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackRender
@testable import PaperTackUI

/// Make Flashcard from a lasso selection: what counts as words, the front in
/// reading order with handwriting among the typed boxes, and what a reader
/// without Pro gets. Reading real handwriting is `FlashcardsUITests`'.
@MainActor @Suite struct SelectionFlashcardTests {
    private let page = PageID.make()
    private let stamp = Date(timeIntervalSince1970: 1_700_000_000)

    private func box(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat = 200, height: CGFloat = 30, z: String = "K1") -> PageObject {
        PageObject(pageID: page, zKey: z, payload: .text(TextBox(frame: CGRect(x: x, y: y, width: width, height: height), text: text)),
                   modifiedAt: stamp)
    }

    private func ink(_ tool: InkStroke.Tool, z: String = "K9") -> PageObject {
        PageObject(pageID: page, zKey: z,
                   payload: .ink(InkStroke(tool: tool, color: .black, width: 3,
                                           points: [InkPoint(x: 100, y: 100), InkPoint(x: 140, y: 120)])),
                   modifiedAt: stamp)
    }

    private func line(_ text: String, y: CGFloat, x: CGFloat = 60) -> HandwritingRecognizer.Line {
        HandwritingRecognizer.Line(text: text, confidence: 0.9, bounds: CGRect(x: x, y: y, width: 150, height: 28))
    }

    @Test func onlyWordsAndPenInkCanMakeACard() {
        #expect(SelectionFlashcard.canMake(from: [box("Osmosis", x: 0, y: 0)]))
        #expect(SelectionFlashcard.canMake(from: [ink(.pen)]))
        #expect(!SelectionFlashcard.canMake(from: [ink(.highlighter)]), "a highlighter mark is not words")
        #expect(!SelectionFlashcard.canMake(from: [box("  \n ", x: 0, y: 0)]), "an empty box is not words")
        #expect(!SelectionFlashcard.canMake(from: []))
        #expect(SelectionFlashcard.canMake(from: [ink(.highlighter), box("Kept", x: 0, y: 0)]))
    }

    /// Top to bottom, side by side left to right, whatever order the boxes
    /// were selected or stacked in; trimmed; empty boxes left out.
    @Test func typedWordsComeInReadingOrder() {
        let objects = [
            box("below", x: 50, y: 300, z: "K1"),
            box("  right  ", x: 320, y: 96, z: "K2"),
            box("", x: 50, y: 200, z: "K3"),
            box("left\n", x: 50, y: 104, z: "K4"),
            ink(.highlighter),
        ]
        #expect(SelectionFlashcard.front(of: objects) == "left right\nbelow")
    }

    /// A box's lines stay its own; a box lower down but overlapping the row
    /// above by less than half of itself starts a row of its own.
    @Test func aRowIsWhatSitsLevelWithItsFirstPiece() {
        let objects = [
            box("Term\nand its line", x: 40, y: 100, height: 60),
            box("beside", x: 300, y: 120),
            box("under", x: 40, y: 150, height: 30),
        ]
        #expect(SelectionFlashcard.front(of: objects) == "Term\nand its line beside\nunder")
    }

    @Test func handwritingTakesItsPlaceAmongTheBoxes() {
        let objects = [box("Footnote", x: 40, y: 500), box("Question", x: 40, y: 100), ink(.pen)]
        let front = SelectionFlashcard.front(of: objects, handwriting: [line(" answer ", y: 250), line("", y: 300)])
        #expect(front == "Question\nanswer\nFootnote")
        #expect(SelectionFlashcard.front(of: [ink(.pen)], handwriting: [line("one", y: 10), line("two", y: 10, x: 400)]) == "one two")
    }

    @Test func whatTheEditorIsGiven() async {
        let typed = box("What is ATP?", x: 40, y: 100)
        let pen = ink(.pen)
        let read: @MainActor () async -> FlashcardFrontReading = { FlashcardFrontReading(front: "read", note: "checked") }

        // Typed words alone: the front, nothing to read, no note.
        let plain = SelectionFlashcard.request(for: [typed], canRead: true, read: read)
        #expect(plain?.front == "What is ATP?" && plain?.note == nil && plain?.reading == nil && plain?.card == nil)

        // With handwriting that may be read: the typed words now, the reading to come.
        let both = SelectionFlashcard.request(for: [typed, pen], canRead: true, read: read)
        #expect(both?.front == "What is ATP?" && both?.note == nil)
        let reading = await both?.reading?()
        #expect(reading == FlashcardFrontReading(front: "read", note: "checked"))

        // Without Pro: the typed words, nothing read, and a note saying why.
        let free = SelectionFlashcard.request(for: [typed, pen], canRead: false, read: read)
        #expect(free?.front == "What is ATP?" && free?.reading == nil)
        #expect(free?.note == L10n.flashcardsHandwritingPro)

        // Handwriting alone without Pro: nothing for the card, the paywall instead.
        #expect(SelectionFlashcard.request(for: [pen], canRead: false, read: read) == nil)
        let inkOnly = SelectionFlashcard.request(for: [pen], canRead: true, read: read)
        #expect(inkOnly?.front == "" && inkOnly?.reading != nil)
    }

    /// The notice keeps clear of the selection bar: at the top as before
    /// when the bar is elsewhere; above the bar when it is at the top and
    /// there is room; below it when there is not (the iPhone screenshot's
    /// case: the bar 30 points under the page's top).
    @Test func theNoticeKeepsClearOfTheSelectionBar() {
        let visible = CGRect(x: 0, y: 0, width: 400, height: 700)
        #expect(SelectionNotice.centerY(visible: visible, toolbar: nil) == 34)
        #expect(SelectionNotice.centerY(visible: visible, toolbar: CGRect(x: 50, y: 300, width: 300, height: 52)) == 34)
        let roomAbove = CGRect(x: 50, y: 50, width: 300, height: 52)
        #expect(SelectionNotice.centerY(visible: visible, toolbar: roomAbove) == 26)
        let atTheTop = CGRect(x: 50, y: 30, width: 300, height: 52)
        #expect(SelectionNotice.centerY(visible: visible, toolbar: atTheTop) == 106)
        for toolbar in [roomAbove, atTheTop] {
            let y = SelectionNotice.centerY(visible: visible, toolbar: toolbar)
            let notice = CGRect(x: 0, y: y - SelectionNotice.height / 2, width: 400, height: SelectionNotice.height)
            #expect(!notice.intersects(toolbar), "\(toolbar)")
            #expect(notice.minY >= visible.minY)
        }
    }
}
