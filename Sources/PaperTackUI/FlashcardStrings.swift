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
    static var flashcardsLocalOnly: String { tr("flashcards.localOnly") }
    static var flashcardSave: String { tr("flashcards.save") }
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
