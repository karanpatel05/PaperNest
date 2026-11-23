import Foundation

/// Notes placed at a spot on the page. The keys are the block marked "Placed
/// notes" in the en/fr/es `Localizable.strings`.
extension L10n {
    /// Place on Page: a new note, or a comment of the whole page put on it.
    static var placedNotePlace: String { tr("notes.placed.add") }
    static var placedNoteMove: String { tr("notes.placed.move") }
    /// Takes a note off the page; it stays a comment of the whole page.
    static var placedNoteRemove: String { tr("notes.placed.remove") }
    static var placedNoteHint: String { tr("notes.placed.hint") }
    /// The page while it waits for the note's spot, to VoiceOver.
    static var placedNoteTarget: String { tr("notes.placed.target") }
    static var placedNoteTargetHint: String { tr("notes.placed.target.hint") }
    /// A note on the page, to VoiceOver: its words.
    static func placedNoteLabel(_ text: String) -> String { tr("notes.placed.label", text) }
    /// Beside a comment in the list that is shown on the page.
    static var placedNoteOnPage: String { tr("notes.placed.onpage") }
    static var placedNoteChanged: String { tr("notes.placed.changed") }
    /// Under Place or Move while the words have unsaved changes.
    static var placedNoteSaveFirst: String { tr("notes.placed.savefirst") }
}
