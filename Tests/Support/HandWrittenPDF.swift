import Foundation

/// A PDF written byte by byte, never by PDFKit: pages of one line of
/// 18-point Helvetica, a table of contents with nested entries, and a web
/// link on the first page.
///
/// **Why by hand.** iOS 27.0's PDFKit drops an outline it is asked to write
/// (`dataRepresentation()`, found by QA on 2026-12-03), so a fixture built
/// with `PDFOutline` carries no table of contents on iOS at all, and a test
/// of export on iOS would prove nothing. These bytes carry it on every OS;
/// PDFKit only has to read them.
///
/// `entries` are `(title, pageIndex, children)`, as in
/// `SyntheticDocuments.outlinedPDF`. Titles and words are ASCII.
public enum HandWrittenPDF {
    public static let linkURL = "https://example.com/outline-link"

    public static func outlined(pages: [String], entries: [(String, Int, [(String, Int)])],
                                link: Bool = true) -> Data {
        // 1 catalog, 2 page tree, 3 font, then a page and its content for
        // each page, then the link, then the outline's root and its items.
        let pageObject = { (index: Int) in 4 + 2 * index }
        let linkObject = 4 + 2 * pages.count
        let rootObject = linkObject + 1
        var next = rootObject + 1
        var topObjects: [Int] = []
        var childObjects: [[Int]] = []
        for entry in entries {
            topObjects.append(next); next += 1
            var children: [Int] = []
            for _ in entry.2 { children.append(next); next += 1 }
            childObjects.append(children)
        }

        var objects: [Int: String] = [:]
        objects[1] = "<< /Type /Catalog /Pages 2 0 R"
            + (entries.isEmpty ? "" : " /Outlines \(rootObject) 0 R /PageMode /UseOutlines") + " >>"
        objects[2] = "<< /Type /Pages /Kids [\(pages.indices.map { "\(pageObject($0)) 0 R" }.joined(separator: " "))]"
            + " /Count \(pages.count) >>"
        objects[3] = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
        for (index, words) in pages.enumerated() {
            let stream = "BT /F1 18 Tf 72 652 Td (\(escaped(words))) Tj ET"
            let annots = link && index == 0 ? " /Annots [\(linkObject) 0 R]" : ""
            objects[pageObject(index)] = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792]"
                + " /Resources << /Font << /F1 3 0 R >> >> /Contents \(pageObject(index) + 1) 0 R\(annots) >>"
            objects[pageObject(index) + 1] = "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream"
        }
        objects[linkObject] = "<< /Type /Annot /Subtype /Link /Rect [72 600 300 630] /Border [0 0 0]"
            + " /A << /S /URI /URI (\(escaped(linkURL))) >> >>"
        let destination = { (page: Int) in "[\(pageObject(min(max(page, 0), pages.count - 1))) 0 R /XYZ 0 792 0]" }
        var visible = entries.count
        for (index, entry) in entries.enumerated() {
            var item = "<< /Title (\(escaped(entry.0))) /Parent \(rootObject) 0 R /Dest \(destination(entry.1))"
            if index > 0 { item += " /Prev \(topObjects[index - 1]) 0 R" }
            if index < entries.count - 1 { item += " /Next \(topObjects[index + 1]) 0 R" }
            let children = childObjects[index]
            if let first = children.first, let last = children.last {
                item += " /First \(first) 0 R /Last \(last) 0 R /Count \(children.count)"
                visible += children.count
            }
            objects[topObjects[index]] = item + " >>"
            for (childIndex, child) in entry.2.enumerated() {
                var leaf = "<< /Title (\(escaped(child.0))) /Parent \(topObjects[index]) 0 R /Dest \(destination(child.1))"
                if childIndex > 0 { leaf += " /Prev \(children[childIndex - 1]) 0 R" }
                if childIndex < children.count - 1 { leaf += " /Next \(children[childIndex + 1]) 0 R" }
                objects[children[childIndex]] = leaf + " >>"
            }
        }
        if let first = topObjects.first, let last = topObjects.last {
            objects[rootObject] = "<< /Type /Outlines /First \(first) 0 R /Last \(last) 0 R /Count \(visible) >>"
        } else {
            objects[rootObject] = "<< /Type /Outlines /Count 0 >>"
        }

        var text = "%PDF-1.4\n"
        var offsets: [Int] = []
        for number in 1..<next {
            offsets.append(text.utf8.count)
            text += "\(number) 0 obj\n\(objects[number]!)\nendobj\n"
        }
        let xref = text.utf8.count
        text += "xref\n0 \(next)\n0000000000 65535 f \n"
        for offset in offsets { text += String(format: "%010d 00000 n \n", offset) }
        text += "trailer\n<< /Size \(next) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(text.utf8)
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "(", with: "\\(")
            .replacingOccurrences(of: ")", with: "\\)")
    }
}
