import Foundation

/// A PDF's own notes made editable in a document imported before notes were
/// taken in at import. The keys are the block marked "PDF notes" in the
/// en/fr/es `Localizable.strings`.
extension L10n {
    /// In Comments, while the file still draws notes that cannot be edited.
    static var pdfNotesMakeEditable: String { tr("pdfnotes.makeEditable") }
    static var pdfNotesMakeEditableFooter: String { tr("pdfnotes.makeEditable.footer") }
    /// Undo's name for it.
    static var pdfNotesUndoAction: String { tr("pdfnotes.undo") }
    static var pdfNotesFailed: String { tr("pdfnotes.failed") }
}
