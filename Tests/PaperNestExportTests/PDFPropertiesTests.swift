import CoreGraphics
import Foundation
import Testing
@testable import PaperNestRender

/// What a PDF says about itself, as Document Properties shows it.
@Suite struct PDFPropertiesTests {
    /// A two-page Letter PDF written by Core Graphics with `info`.
    private func pdf(_ info: [CFString: Any] = [:]) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    @Test func theDescriptionDatesVersionAndPagesAreRead() throws {
        let data = try pdf([kCGPDFContextTitle: "Quarterly Review", kCGPDFContextAuthor: "Finance Team",
                            kCGPDFContextSubject: "Budget", kCGPDFContextKeywords: ["budget", "review"] as CFArray,
                            kCGPDFContextCreator: "Pages"])
        let properties = try #require(PDFProperties.read(data))
        #expect(properties.title == "Quarterly Review")
        #expect(properties.author == "Finance Team")
        #expect(properties.subject == "Budget")
        #expect(properties.keywords == ["budget", "review"])
        #expect(properties.creator == "Pages")
        let producer = try #require(properties.producer, "Core Graphics names itself as the producer")
        #expect(!producer.contains("\n") && !producer.contains("  "), "on one line: \(producer)")
        #expect(properties.created != nil)
        #expect(properties.version.hasPrefix("1."), "\(properties.version)")
        #expect(properties.pageCount == 2)
        #expect(properties.firstPageSize == CGSize(width: 612, height: 792))
        #expect(!properties.isEncrypted)
        #expect(properties.allowsCopying && properties.allowsPrinting)
    }

    @Test func aValueNotGivenOrBlankIsNone() throws {
        let bare = try #require(PDFProperties.read(try pdf()))
        #expect(bare.title == nil)
        #expect(bare.author == nil)
        #expect(bare.keywords.isEmpty)
        let blank = try #require(PDFProperties.read(try pdf([kCGPDFContextTitle: "   ", kCGPDFContextAuthor: ""])))
        #expect(blank.title == nil)
        #expect(blank.author == nil)
    }

    /// Limits set with an owner password: it opens, and says what is not allowed.
    @Test func aRestrictedPDFSaysWhatIsNotAllowed() throws {
        let data = try pdf([kCGPDFContextTitle: "Contract", kCGPDFContextOwnerPassword: "owner-secret",
                            kCGPDFContextAllowsPrinting: false, kCGPDFContextAllowsCopying: false])
        let properties = try #require(PDFProperties.read(data))
        #expect(properties.isEncrypted)
        #expect(!properties.allowsPrinting)
        #expect(!properties.allowsCopying)
        #expect(properties.title == "Contract", "it opens without the owner's password")
    }

    /// A password to open it: only what can be known without it.
    @Test func aPDFThatNeedsAPasswordGivesItsVersionAndThatItIsEncrypted() throws {
        let data = try pdf([kCGPDFContextTitle: "Secret", kCGPDFContextUserPassword: "open-me",
                            kCGPDFContextOwnerPassword: "owner-secret"])
        let properties = try #require(PDFProperties.read(data))
        #expect(properties.isEncrypted)
        #expect(properties.title == nil, "nothing is read past the password")
        #expect(properties.version.hasPrefix("1."))
    }

    @Test func bytesThatAreNotAPDFGiveNothing() {
        #expect(PDFProperties.read(Data("not a pdf".utf8)) == nil)
    }
}
