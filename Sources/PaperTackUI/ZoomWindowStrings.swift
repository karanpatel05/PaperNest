import Foundation

/// The zoom window's words. Their keys are the block marked "Zoom window" in
/// the en/fr/es `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var zoomWindow: String { tr("zoomwindow.title") }
    static var zoomWindowBack: String { tr("zoomwindow.back") }
    static var zoomWindowNext: String { tr("zoomwindow.next") }
    static var zoomWindowNewLine: String { tr("zoomwindow.newline") }
    static var zoomWindowClose: String { tr("zoomwindow.close") }
    static var zoomWindowArea: String { tr("zoomwindow.area") }
    static var zoomWindowMoveArea: String { tr("zoomwindow.move") }
    static var zoomWindowStrip: String { tr("zoomwindow.strip") }
}
