import Foundation
import Testing
@testable import PaperNestCore

/// The link a Wi-Fi transfer's QR code carries: the address shown, with the
/// code where a request never sends it.
@Suite struct TransferLinkTests {
    @Test func theLinkIsTheAddressWithTheCodeAsItsFragment() throws {
        let link = try #require(TransferLink.link(address: "http://192.168.1.20:51234", code: "482913"))
        #expect(link == "http://192.168.1.20:51234/#482913")
        #expect(TransferLink.code(in: link) == "482913")
        // A trailing slash on the address changes nothing.
        #expect(TransferLink.link(address: "http://192.168.1.20:51234/", code: "482913") == link)
    }

    /// What a browser asks the device for has no code in it: the fragment is
    /// kept by the browser, so the path and query are the bare page's.
    @Test func theCodeIsNotInWhatTheRequestSends() throws {
        let link = try #require(TransferLink.link(address: "http://10.0.0.7:8080", code: "007341"))
        let parts = try #require(URLComponents(string: link))
        #expect(parts.path == "/")
        #expect(parts.query == nil)
        #expect(parts.host == "10.0.0.7")
        #expect(parts.port == 8080)
        #expect(parts.fragment == "007341", "a leading zero is part of the code")
    }

    @Test(arguments: ["http://127.0.0.1:9000", "http://10.1.2.3:80", "http://172.16.0.9:5000", "http://192.168.0.2:65535",
                      "http://169.254.10.10:4000", "http://[fe80::1]:4000"])
    func localAddressesGetALink(address: String) {
        #expect(TransferLink.link(address: address, code: "123456") != nil, "\(address)")
    }

    /// A QR code never sends a camera off the local network, to another
    /// scheme, or to an address with anything of its own after the host.
    @Test(arguments: ["http://example.com:80", "http://8.8.8.8:80", "http://172.32.0.1:80", "https://192.168.1.20:443",
                      "ftp://192.168.1.20", "192.168.1.20:5000", "http://192.168.1.20:5000/page",
                      "http://192.168.1.20:5000/?next=1", "http://192.168.1.20:5000/#111111",
                      "http://user:secret@192.168.1.20:5000", "http://192.168.1.20.example.com:80", "", "http://"])
    func anythingElseGetsNone(address: String) {
        #expect(TransferLink.link(address: address, code: "123456") == nil, "\(address)")
    }

    @Test(arguments: ["", "12 456", "12345a", "١٢٣٤٥٦", "123456/../x", "#1"])
    func aCodeThatIsNotDigitsGetsNone(code: String) {
        #expect(TransferLink.link(address: "http://192.168.1.20:5000", code: code) == nil, "\(code)")
    }

    @Test(arguments: ["http://192.168.1.20:5000/", "http://192.168.1.20:5000/#", "http://192.168.1.20:5000/#abc",
                      "http://192.168.1.20:5000/?code=123456", "not a link"])
    func aLinkWithoutACodeCarriesNone(link: String) {
        #expect(TransferLink.code(in: link) == nil, "\(link)")
    }

    /// The codes `TransferAccess` makes are ones a link can carry.
    @Test func everyCodeTheTransferMakesFits() {
        for _ in 0..<50 {
            let code = TransferAccess().code
            #expect(TransferLink.link(address: "http://192.168.1.20:5000", code: code)
                    .flatMap(TransferLink.code(in:)) == code)
        }
    }
}
