import Foundation

/// The measure tool's words. Their keys are the block marked "Measure" in
/// the en/fr/es `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var measure: String { tr("measure.title") }
    static var measureDistance: String { tr("measure.distance") }
    static var measurePerimeter: String { tr("measure.perimeter") }
    static var measureArea: String { tr("measure.area") }
    static var measureScale: String { tr("measure.scale") }
    static var measureFinish: String { tr("measure.finish") }
    static var measureUndoPoint: String { tr("measure.undoPoint") }
    static var measureDone: String { tr("measure.done") }
    static var measureOnPaper: String { tr("measure.onPaper") }
    static var measureInReality: String { tr("measure.inReality") }
    static var measureMetric: String { tr("measure.metric") }
    static var measureImperial: String { tr("measure.imperial") }
    static var measureActualSize: String { tr("measure.actualSize") }
    static var measureHint: String { tr("measure.hint") }
    static func measureScaleSummary(_ paper: String, _ real: String) -> String { tr("measure.scale.summary", paper, real) }
}
