import Foundation

/// Initials beside signatures in the Sign panel. The keys are the block
/// marked "Initials" in the en/fr/es `Localizable.strings`.
extension L10n {
    /// The switch's own name, for VoiceOver; it shows only its two segments.
    static var initialsKind: String { tr("initials.kind") }
    static var initialsKindSignature: String { tr("initials.kind.signature") }
    static var initialsKindInitials: String { tr("initials.kind.initials") }
    static var initialsSaved: String { tr("initials.saved") }
    static var initialsNoSaved: String { tr("initials.noSaved") }
    static var initialsHelp: String { tr("initials.help") }
    static var initialsNew: String { tr("initials.new") }
    static var initialsDraw: String { tr("initials.draw") }
    static var initialsDrawHint: String { tr("initials.drawHint") }
    static var initialsNameRequired: String { tr("initials.nameRequired") }
    static var initialsSave: String { tr("initials.save") }
    static var initialsSaveThenPlace: String { tr("initials.saveThenPlace") }
    static var initialsPlace: String { tr("initials.place") }
    static var initialsDrag: String { tr("initials.drag") }
    static func initialsDeleteNamed(_ name: String) -> String { tr("initials.deleteNamed", name) }
}
