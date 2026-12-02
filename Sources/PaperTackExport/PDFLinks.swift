import CoreGraphics
import Foundation
import PDFKit
import PaperTackCore

/// Links on marks written into an exported PDF as standard link annotations,
/// so a click in Preview or Acrobat goes where a tap does in PaperTack: a
/// GoTo to a page of the same file, a URI for a web address.
///
/// A link to a page the export does not include — one of another document,
/// or a page left out of a partial export — has nowhere to go in the file and
/// is left out rather than written to lead nowhere.
enum PDFLinks {
    enum Target: Hashable, Sendable {
        /// A page of the exported file, counted from zero.
        case page(Int)
        case url(URL)
    }

    /// One link to write: the clickable area in paper space (y down, as the
    /// page is laid on the sheet) and where it leads.
    struct Spec: Hashable, Sendable {
        var rect: CGRect
        var target: Target
    }

    /// The links `objects` carry on `page`, for the file whose pages are
    /// `exported` in order. Each linked group is one area: the union of its
    /// marks as drawn, held to what the crop leaves visible.
    static func specs(for objects: [PageObject], on page: Page, layout: PaperLayout,
                      exported: [PageID: Int]) -> [Spec] {
        let geometry = page.geometry
        let toPaper = geometry.sourceToPage.concatenating(layout.pageToPaper(pageSize: geometry.pageSize))
        return MarkLink.placements(in: objects).compactMap { placement in
            let target: Target
            switch placement.link.target {
            case .page(let id):
                guard let index = exported[id] else { return nil }
                target = .page(index)
            case .url(let url):
                guard MarkLink.isFollowable(url) else { return nil }
                target = .url(url)
            }
            let visible = placement.bounds.intersection(geometry.cropRect)
            guard !visible.isNull, visible.width > 0, visible.height > 0 else { return nil }
            return Spec(rect: visible.applying(toPaper), target: target)
        }
    }

    /// Adds `specs` to `page` of `document`. `paperToPDF` takes paper space
    /// to the page's PDF space. Call under `PDFKitAnnotationLock`.
    static func add(_ specs: [Spec], to page: PDFPage, in document: PDFDocument, paperToPDF: CGAffineTransform) {
        for spec in specs {
            let annotation = PDFAnnotation(bounds: spec.rect.applying(paperToPDF), forType: .link, withProperties: nil)
            // Nothing drawn around it: the marks themselves are what a reader sees.
            let border = PDFBorder()
            border.lineWidth = 0
            annotation.border = border
            switch spec.target {
            case .page(let index):
                guard let destination = document.page(at: index) else { continue }
                // The top-left corner of the page as it is read, whichever
                // way the file turns it.
                let toPDF = PageGeometry.pdfToSource(box: destination.bounds(for: .cropBox),
                                                     rotationDegrees: destination.rotation).inverted()
                annotation.action = PDFActionGoTo(destination: PDFDestination(page: destination,
                                                                              at: CGPoint.zero.applying(toPDF)))
            case .url(let url):
                annotation.action = PDFActionURL(url: url)
            }
            page.addAnnotation(annotation)
        }
    }
}
