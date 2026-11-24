import CoreGraphics
import Foundation
import PaperNestCore

/// The sticky notes a PDF page carries — the notes Preview, Acrobat and other
/// apps leave beside a passage — read with Core Graphics as the file is
/// imported, so they can become PaperNest's own notes (`PDFNote`).
///
/// Only notes (`/Subtype /Text`) are read. Everything else another app drew —
/// highlights, boxes, ink, typed text (`FreeText`), stamps — is a mark on the
/// page and stays one, drawn as the file draws it.
///
/// - A reply (`/IRT`, "in reply to") joins the note it answers, after a blank
///   line and its author's name when it has one, so a conversation reads as
///   one note. A reply to something that is not a note is a note of its own.
/// - A review status ("Accepted", "Rejected": a note with `/State`) is not a
///   comment and is left out, as is a note its author hid.
/// - A note with no words is left out.
enum PDFNotesReader {
    /// The notes on `page`, each pinned where its icon sat — the centre of its
    /// box — in the page's upright, uncropped source space.
    static func notes(on page: CGPDFPage) -> [PDFNote] {
        guard let dictionary = page.dictionary else { return [] }
        var list: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &list), let list else { return [] }
        let box = page.getBoxRect(.cropBox)
        let toSource = PageGeometry.pdfToSource(box: box, rotationDegrees: Int(page.rotationAngle))
        let size = PageGeometry.uprightPDFSize(box: box, rotationDegrees: Int(page.rotationAngle))

        struct Found {
            var dictionary: CGPDFDictionaryRef
            var text: String
            var spot: CommentSpot
            var parent: CGPDFDictionaryRef?
            var author: String?
        }
        var found: [Found] = []
        for index in 0..<CGPDFArrayGetCount(list) {
            var annotation: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(list, index, &annotation), let annotation,
                  name(annotation, "Subtype") == "Text" else { continue }
            var flags: CGPDFInteger = 0
            if CGPDFDictionaryGetInteger(annotation, "F", &flags), flags & 2 != 0 { continue }
            var state: CGPDFStringRef?
            if CGPDFDictionaryGetString(annotation, "State", &state) || name(annotation, "State") != nil { continue }
            guard let words = text(annotation, "Contents")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !words.isEmpty, let rect = rect(annotation) else { continue }
            let centre = CGPoint(x: rect.midX, y: rect.midY).applying(toSource)
            guard let spot = CommentSpot(centre).keptOn(size) else { continue }
            var parent: CGPDFDictionaryRef?
            _ = CGPDFDictionaryGetDictionary(annotation, "IRT", &parent)
            found.append(Found(dictionary: annotation, text: words, spot: spot, parent: parent,
                               author: text(annotation, "T")?.trimmingCharacters(in: .whitespacesAndNewlines)))
        }

        // Replies join the note they answer, in the order the file lists them.
        var notes: [(dictionary: CGPDFDictionaryRef, note: PDFNote)] = []
        for item in found where item.parent == nil || !found.contains(where: { $0.dictionary == item.parent }) {
            notes.append((item.dictionary, PDFNote(text: item.text, spot: item.spot)))
        }
        for item in found {
            guard let parent = item.parent, found.contains(where: { $0.dictionary == parent }),
                  let index = rootIndex(of: parent, notes: notes) else { continue }
            let author = item.author.map { $0.isEmpty ? "" : "\($0): " } ?? ""
            notes[index].note.text += "\n\n" + author + item.text
        }
        return notes.map(\.note)
    }

    /// The note a reply belongs under: its parent, or its parent's parent
    /// for a reply to a reply.
    private static func rootIndex(of parent: CGPDFDictionaryRef,
                                  notes: [(dictionary: CGPDFDictionaryRef, note: PDFNote)]) -> Int? {
        var current: CGPDFDictionaryRef? = parent
        var steps = 0
        while let candidate = current, steps < 32 {
            if let index = notes.firstIndex(where: { $0.dictionary == candidate }) { return index }
            var next: CGPDFDictionaryRef?
            current = CGPDFDictionaryGetDictionary(candidate, "IRT", &next) ? next : nil
            steps += 1
        }
        return nil
    }

    private static func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, key, &value), let value else { return nil }
        return String(cString: value)
    }

    private static func text(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dictionary, key, &value), let value,
              let string = CGPDFStringCopyTextString(value) else { return nil }
        return string as String
    }

    private static func rect(_ dictionary: CGPDFDictionaryRef) -> CGRect? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Rect", &array), let array, CGPDFArrayGetCount(array) == 4 else { return nil }
        var numbers: [CGFloat] = []
        for index in 0..<4 {
            var number: CGPDFReal = 0
            guard CGPDFArrayGetNumber(array, index, &number), number.isFinite else { return nil }
            numbers.append(number)
        }
        return CGRect(x: min(numbers[0], numbers[2]), y: min(numbers[1], numbers[3]),
                      width: abs(numbers[2] - numbers[0]), height: abs(numbers[3] - numbers[1]))
    }
}
