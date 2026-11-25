import Foundation
import Testing
@testable import PaperNestCore

/// A PDF's name for an attached file is untrusted: it is made safe to write
/// as a file's own name before anything is written.
@Suite struct PDFAttachmentTests {
    @Test(arguments: [
        ("totals.csv", "totals.csv"),
        ("../../etc/passwd", "passwd"),
        ("C:\\Users\\Ana\\report.docx", "report.docx"),
        ("folder/", "folder"),
        ("Mac:Old:Path:notes.txt", "notes.txt"),
        (".hidden", "hidden"),
        ("...", "Attachment"),
        ("   ", "Attachment"),
        ("tab\there\u{7}.txt", "tabhere.txt"),
        ("Résumé – été.pdf", "Résumé – été.pdf"),
    ])
    func aNameIsMadeSafe(_ raw: String, _ safe: String) {
        #expect(PDFAttachment.safeName(raw) == safe)
    }

    @Test func noNameIsAttachment() {
        #expect(PDFAttachment.safeName(nil) == "Attachment")
    }

    @Test func aLongNameKeepsItsExtension() {
        let long = String(repeating: "a", count: 300) + ".xlsx"
        let safe = PDFAttachment.safeName(long)
        #expect(safe.count == PDFAttachment.maximumNameLength && safe.hasSuffix(".xlsx"))
        let noExtension = PDFAttachment.safeName(String(repeating: "b", count: 300))
        #expect(noExtension.count == PDFAttachment.maximumNameLength)
    }
}
