import Foundation
import Testing
@testable import PaperTackCore

/// What the web page sheet opens for what was typed, which links it follows,
/// and what a saved page is called.
@Suite struct WebAddressTests {
    private func opened(_ typed: String) -> String? { WebAddress.url(from: typed)?.absoluteString }

    @Test func anAddressWithoutASchemeOpensOverHTTPS() {
        #expect(opened("example.com") == "https://example.com")
        #expect(opened("  www.example.com/news?id=4  ") == "https://www.example.com/news?id=4")
        #expect(opened("localhost:8080/page") == "https://localhost:8080/page")
        #expect(opened("10.0.0.2") == "https://10.0.0.2")
    }

    @Test func aWebAddressIsKeptAsTyped() {
        #expect(opened("https://example.com/a") == "https://example.com/a")
        #expect(opened("http://localhost:52011/article") == "http://localhost:52011/article")
        #expect(opened("HTTPS://Example.com") != nil)
    }

    /// Words, other schemes and half-addresses are refused, so nothing
    /// typed is sent anywhere as a search.
    @Test func whatIsNotAWebAddressIsRefused() {
        for typed in ["", "   ", "best pizza near me", "pizza", "mailto:a@b.com", "javascript:alert(1)",
                      "file:///etc/hosts", "ftp://example.com", "data:text/html,hi", "tel:123", "example.",
                      "https://", "http://pizza"] {
            #expect(opened(typed) == nil, "\(typed) was taken for an address")
        }
    }

    @Test func onlyWebPagesAreFollowed() throws {
        #expect(WebAddress.isWebPage(try #require(URL(string: "https://example.com"))))
        #expect(WebAddress.isWebPage(try #require(URL(string: "HTTP://example.com"))))
        for link in ["javascript:void(0)", "file:///tmp/x", "data:text/plain,hi", "mailto:a@b.com", "myapp://open",
                     "about:blank"] {
            #expect(!WebAddress.isWebPage(try #require(URL(string: link))), "\(link) would be followed")
        }
    }

    @Test func aSavedPageIsNamedByItsTitleThenItsHost() throws {
        let url = try #require(URL(string: "https://www.example.com/story"))
        #expect(WebAddress.documentName(title: "  Harbour Report \n 2026 ", url: url) == "Harbour Report 2026")
        #expect(WebAddress.documentName(title: "", url: url) == "example.com")
        #expect(WebAddress.documentName(title: nil, url: URL(string: "https://news.example.org")) == "news.example.org")
        #expect(WebAddress.documentName(title: "   ", url: nil) == nil)
        let long = String(repeating: "A", count: 300)
        #expect(WebAddress.documentName(title: long, url: url)?.count == 120)
    }

    @Test func downloadsMayComeFromPagesAndWhatThePageMakes() throws {
        for link in ["https://example.com/a.zip", "http://localhost:5/x", "blob:https://example.com/1234",
                     "data:text/plain,hello"] {
            #expect(WebAddress.mayDownload(try #require(URL(string: link))), "\(link) refused")
        }
        for link in ["file:///etc/hosts", "javascript:void(0)", "mailto:a@b.com", "myapp://x"] {
            #expect(!WebAddress.mayDownload(try #require(URL(string: link))), "\(link) allowed")
        }
        // Still never followed as pages.
        #expect(!WebAddress.isWebPage(try #require(URL(string: "blob:https://example.com/1234"))))
        #expect(!WebAddress.isWebPage(try #require(URL(string: "data:text/plain,hello"))))
    }

    @Test func anAttachmentIsSavedNotShown() {
        #expect(WebAddress.isAttachment("attachment"))
        #expect(WebAddress.isAttachment("Attachment; filename*=UTF-8''r%C3%A9sum%C3%A9.pdf"))
        #expect(WebAddress.isAttachment("  ATTACHMENT ;filename=\"a.txt\""))
        #expect(!WebAddress.isAttachment("inline"))
        #expect(!WebAddress.isAttachment("inline; filename=attachment.txt"))
        #expect(!WebAddress.isAttachment(nil))
        #expect(!WebAddress.isAttachment(""))
    }

    /// A server's suggested name cannot climb out of the folder, hide
    /// itself, carry control characters or run on for ever.
    @Test func aDownloadedFileGetsASafeName() {
        #expect(WebAddress.downloadFilename("report.zip") == "report.zip")
        #expect(WebAddress.downloadFilename("../../etc/passwd") == "passwd")
        #expect(WebAddress.downloadFilename("C:\\Users\\me\\notes.txt") == "notes.txt")
        #expect(WebAddress.downloadFilename(".hidden") == "hidden")
        #expect(WebAddress.downloadFilename("..") == nil)
        #expect(WebAddress.downloadFilename("  ") == nil)
        #expect(WebAddress.downloadFilename("") == nil)
        #expect(WebAddress.downloadFilename("bad\u{0}na\u{7}me\n.pdf") == "badname.pdf")
        let long = String(repeating: "x", count: 300) + ".pdf"
        let kept = WebAddress.downloadFilename(long)
        #expect(kept?.count == 120 && kept?.hasSuffix(".pdf") == true)
    }
}
