import Foundation
import PaperTackCore

/// Flashcards. Their keys are the block marked "Flashcards" in the en/fr/es
/// `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var flashcardsMenu: String { tr("flashcards.menu") }
    static var flashcardsTitle: String { tr("flashcards.title") }
    static var flashcardsEmptyTitle: String { tr("flashcards.empty.title") }
    static var flashcardsEmptyMessage: String { tr("flashcards.empty.message") }
    static var flashcardNew: String { tr("flashcards.new") }
    static var flashcardEdit: String { tr("flashcards.edit") }
    static var flashcardFront: String { tr("flashcards.front") }
    static var flashcardBack: String { tr("flashcards.back") }
    static var flashcardFrontPrompt: String { tr("flashcards.frontPrompt") }
    static var flashcardBackPrompt: String { tr("flashcards.backPrompt") }
    static var flashcardsStudy: String { tr("flashcards.study") }
    static func flashcardsSummary(_ due: Int, _ new: Int) -> String { tr("flashcards.summary", due, new) }
    static func flashcardsCount(_ count: Int) -> String { tr("flashcards.cards", count) }
    static var flashcardsNothingDue: String { tr("flashcards.nothingDue") }
    static func flashcardsProgress(_ index: Int, _ total: Int) -> String { tr("flashcards.progress", index, total) }
    static var flashcardShowAnswer: String { tr("flashcards.showAnswer") }
    static var flashcardAgain: String { tr("flashcards.again") }
    static var flashcardHard: String { tr("flashcards.hard") }
    static var flashcardGood: String { tr("flashcards.good") }
    static var flashcardEasy: String { tr("flashcards.easy") }
    static var flashcardsFinishedTitle: String { tr("flashcards.finished.title") }
    static func flashcardsFinishedMessage(_ count: Int) -> String { tr("flashcards.finished.message", count) }
    static func flashcardsNextDue(_ when: String) -> String { tr("flashcards.nextDue", when) }
    static var flashcardDelete: String { tr("flashcards.delete") }
    static var flashcardFailed: String { tr("flashcards.failed") }
    static var flashcardsFooter: String { tr("flashcards.footer") }
    static var flashcardSave: String { tr("flashcards.save") }
    // Make Flashcard from a lasso selection (`SelectionFlashcard`).
    static var flashcardsMakeFromSelection: String { tr("flashcards.makeFromSelection") }
    static var flashcardsAdded: String { tr("flashcards.added") }
    static var flashcardsHandwritingRead: String { tr("flashcards.handwritingRead") }
    static var flashcardsHandwritingUnread: String { tr("flashcards.handwritingUnread") }
    static var flashcardsHandwritingPro: String { tr("flashcards.handwritingPro") }
    // A picture on a card (`FlashcardPictures`).
    static var flashcardPicture: String { tr("flashcards.picture") }
    static var flashcardPictureOnFront: String { tr("flashcards.picture.front") }
    static var flashcardPictureOnBack: String { tr("flashcards.picture.back") }
    static var flashcardRemovePicture: String { tr("flashcards.picture.remove") }
    static var flashcardPictureInICloud: String { tr("flashcards.picture.iCloud") }
    static var flashcardsHandwritingProPicture: String { tr("flashcards.handwritingProPicture") }
    // The library's Flashcards (`LibraryFlashcards`).
    static var flashcardsStudyAll: String { tr("flashcards.studyAll") }
    static var flashcardsDecks: String { tr("flashcards.decks") }
    static func flashcardsDeckDetail(_ due: Int, _ new: Int, _ cards: Int) -> String { tr("flashcards.deckDetail", due, new, cards) }
    static var flashcardsLibraryEmpty: String { tr("flashcards.library.empty") }
    /// A read of the cards failed: not the same as having none.
    static var flashcardsReadFailed: String { tr("flashcards.readFailed") }
}

extension FlashcardGrade {
    var title: String {
        switch self {
        case .again: L10n.flashcardAgain
        case .hard: L10n.flashcardHard
        case .good: L10n.flashcardGood
        case .easy: L10n.flashcardEasy
        }
    }
}
