import CoreGraphics
import Foundation
import PaperTackCore
import PaperTackRender
import SwiftUI

/// Make Flashcard, from the lasso's More menu: a new card with the
/// selection's words on its front, checked and its back typed in the usual
/// card editor before anything is saved. The page is left as it was.
///
/// Typed words (text boxes) are there at once. Handwriting is read on this
/// device, as Convert to Text reads it, and so only with Pro; its lines take
/// their places among the boxes. Anything drawn (ink, a placed picture) also
/// comes as a picture of the selection on the front (schema v30), as
/// GoodNotes' study sets keep it, to move or remove before saving. So a free
/// reader's handwriting is on the card as its picture, with a note; only a
/// selection with nothing to show at all gets the paywall.
enum SelectionFlashcard {
    /// A run of words and where it sits on the page, in source points.
    struct Piece: Equatable {
        let text: String
        let bounds: CGRect
    }

    /// Whether the selection has anything to put on a card: a text box with
    /// words, or pen ink. Highlighter marks, images and empty boxes are not
    /// words.
    nonisolated static func canMake(from objects: [PageObject]) -> Bool {
        !typedPieces(in: objects).isEmpty || !DocumentModel.handwriting(in: objects).isEmpty
    }

    /// Whether the selection is drawn onto the card as a picture: it has ink
    /// (of any tool) or a placed picture. Words alone need none.
    nonisolated static func wantsPicture(_ objects: [PageObject]) -> Bool {
        objects.contains { object in
            switch object.payload {
            case .ink, .image: true
            case .text, .comment: false
            }
        }
    }

    /// The selection's text boxes that have words, trimmed.
    nonisolated static func typedPieces(in objects: [PageObject]) -> [Piece] {
        objects.compactMap { object in
            guard case .text(let box) = object.payload else { return nil }
            let text = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Piece(text: text, bounds: box.frame)
        }
    }

    /// The front for `objects`: their text boxes, and `handwriting`'s lines
    /// among them, in reading order.
    nonisolated static func front(of objects: [PageObject], handwriting: [HandwritingRecognizer.Line] = []) -> String {
        readingOrder(typedPieces(in: objects) + handwriting.map { Piece(text: $0.text, bounds: $0.bounds) })
    }

    /// Top to bottom, a line each; pieces side by side (each one's middle
    /// level with the first of its row) left to right, a space between.
    /// Selection order and stacking order play no part.
    nonisolated static func readingOrder(_ pieces: [Piece]) -> String {
        let kept = pieces.compactMap { piece -> Piece? in
            let text = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Piece(text: text, bounds: piece.bounds)
        }
        .sorted { ($0.bounds.minY, $0.bounds.minX) < ($1.bounds.minY, $1.bounds.minX) }
        var rows: [[Piece]] = []
        for piece in kept {
            if let first = rows.last?.first, piece.bounds.midY < first.bounds.maxY {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows
            .map { $0.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.text).joined(separator: " ") }
            .joined(separator: "\n")
    }

    /// The editor's request for `objects`, or nil when there is nothing to
    /// put on the card without Pro (the selection is only handwriting,
    /// `canRead` is false and there is no picture of it): the paywall shows
    /// instead. `read` reads the handwriting; it is only kept when there is
    /// handwriting and it may be read. `picture` is the selection drawn.
    @MainActor
    static func request(for objects: [PageObject], canRead: Bool, picture: FlashcardEditorPicture? = nil,
                        read: @escaping @MainActor () async -> FlashcardFrontReading) -> FlashcardEditorRequest? {
        let typed = front(of: objects)
        let hasInk = !DocumentModel.handwriting(in: objects).isEmpty
        if hasInk, !canRead, typed.isEmpty, picture == nil { return nil }
        let proNote = picture == nil ? L10n.flashcardsHandwritingPro : L10n.flashcardsHandwritingProPicture
        return FlashcardEditorRequest(card: nil, front: typed,
                                      note: hasInk && !canRead ? proNote : nil,
                                      reading: hasInk && canRead ? read : nil,
                                      picture: picture)
    }

    /// Reads the handwriting among `objects` and gives the front with its
    /// lines in place, and a note: check the words, or none could be read.
    @MainActor
    static func read(_ objects: [PageObject], model: DocumentModel) async -> FlashcardFrontReading {
        do {
            let reading = try await model.readHandwriting(objects)
            return FlashcardFrontReading(
                front: front(of: objects, handwriting: reading.lines),
                note: reading.lines.isEmpty ? L10n.flashcardsHandwritingUnread : L10n.flashcardsHandwritingRead)
        } catch {
            return FlashcardFrontReading(front: front(of: objects), note: L10n.flashcardsHandwritingUnread)
        }
    }
}

/// The card editor for a selection's new card, with the document's deck and
/// its own alert, since it is shown from the page and not from the
/// Flashcards sheet (whose alert would not be there).
struct SelectionFlashcardSheet: View {
    let request: FlashcardEditorRequest
    let added: () -> Void
    @State private var deck: FlashcardDeck

    init(model: DocumentModel, request: FlashcardEditorRequest, added: @escaping () -> Void) {
        self.request = request
        self.added = added
        let session = model.session
        _deck = State(initialValue: FlashcardDeck(itemID: model.itemID, store: session.environment?.store,
                                                  changed: { session.didChange() }))
    }

    var body: some View {
        FlashcardEditor(deck: deck, request: request, onSave: added)
            .alert(deck.problem ?? "", isPresented: Binding(get: { deck.problem != nil },
                                                           set: { if !$0 { deck.problem = nil } })) {
                Button(L10n.ok, role: .cancel) {}
            }
    }
}
