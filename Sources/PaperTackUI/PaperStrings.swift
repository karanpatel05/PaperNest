import Foundation
import PaperTackCore

/// The papers of 2026-12-01 and the pickers' groups. Their keys are the block
/// marked "More papers" in the en/fr/es `Localizable.strings`;
/// `LocalizationTests` reads this file too.
extension L10n {
    static var notebookMargin: String { tr("notebook.margin") }
    static var notebookDashedGrid: String { tr("notebook.dashedGrid") }
    static var notebookEngineering: String { tr("notebook.engineering") }
    static var notebookIsometric: String { tr("notebook.isometric") }
    static var notebookMusic: String { tr("notebook.music") }
    static var notebookDaily: String { tr("notebook.daily") }
    static var notebookMonthly: String { tr("notebook.monthly") }
    static var notebookProjectPlan: String { tr("notebook.projectPlan") }
    static var notebookStoryboard: String { tr("notebook.storyboard") }
    static var paperGroupPlanning: String { tr("notebook.group.planning") }
    static var paperGroupCreative: String { tr("notebook.group.creative") }
    static var templateSchedule: String { tr("template.schedule") }
    static var templatePriorities: String { tr("template.priorities") }
    static var templateMonth: String { tr("template.month") }
    static var templateProject: String { tr("template.project") }
    static var templateTask: String { tr("template.task") }
    static var templateOwner: String { tr("template.owner") }
    static var templateDue: String { tr("template.due") }
    static var templateDone: String { tr("template.done") }
}

extension PageTemplate.Group {
    /// The heading of the group's section in the paper pickers.
    var title: String {
        switch self {
        case .paper: L10n.notebookPaper
        case .planning: L10n.paperGroupPlanning
        case .creative: L10n.paperGroupCreative
        }
    }
}
