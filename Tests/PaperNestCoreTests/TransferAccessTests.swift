import Foundation
import Testing
@testable import PaperNestCore

/// Who may use a Wi-Fi transfer, what is read from a request, and how a
/// downloaded file is named.
@Suite struct TransferAccessTests {
    /// The same "random" numbers every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func wrong(than code: String) -> String { code == "000000" ? "111111" : "000000" }

    @Test func theRightCodeGivesATokenThatIsValid() {
        var access = TransferAccess(random: Seeded(state: 1))
        #expect(access.code.count == 6 && access.code.allSatisfy(\.isNumber))
        let spaced = String(access.code.prefix(3)) + " " + String(access.code.suffix(3))
        guard case .granted(let token) = access.enter(spaced, from: "192.168.1.5") else {
            Issue.record("the code was refused")
            return
        }
        #expect(token.count == 64 && access.isValid(token))
        #expect(!access.isValid(nil) && !access.isValid("") && !access.isValid(String(repeating: "0", count: 64)))
    }

    /// Five wrong codes lock that address out; another address can still
    /// get in, and the locked one can try again later.
    @Test func wrongCodesLockOutOneAddressNotEveryone() {
        var access = TransferAccess(random: Seeded(state: 2))
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        let bad = wrong(than: access.code)
        for left in stride(from: 4, through: 1, by: -1) {
            #expect(access.enter(bad, from: "10.0.0.9", now: now) == .wrong(left: left))
        }
        #expect(access.enter(bad, from: "10.0.0.9", now: now) == .locked(until: now.addingTimeInterval(30)))
        // Even the right code is refused while locked.
        #expect(access.enter(access.code, from: "10.0.0.9", now: now.addingTimeInterval(5)) == .locked(until: now.addingTimeInterval(30)))
        // Someone else is not locked out.
        if case .granted = access.enter(access.code, from: "10.0.0.7", now: now) {} else { Issue.record("another address was locked out") }
        // Later, the first address may try again.
        if case .granted = access.enter(access.code, from: "10.0.0.9", now: now.addingTimeInterval(31)) {} else {
            Issue.record("the lock did not end")
        }
    }

    /// Twenty wrong codes in all, from many addresses, change the code.
    @Test func manyWrongCodesChangeTheCode() {
        var access = TransferAccess(random: Seeded(state: 3))
        let first = access.code
        let bad = wrong(than: first)
        for address in 0..<20 { _ = access.enter(bad, from: "10.0.1.\(address)") }
        #expect(access.code != first, "the code survived twenty wrong guesses")
        #expect(access.wrongCodes == 0)
    }

    @Test func equalityIsExact() {
        #expect(TransferAccess.equal("123456", "123456"))
        #expect(!TransferAccess.equal("123456", "123457"))
        #expect(!TransferAccess.equal("12345", "123456"))
    }

    @Test func onlyTheLocalNetworkIsAnswered() {
        for host in ["127.0.0.1", "10.4.5.6", "172.16.0.1", "172.31.255.255", "192.168.1.20", "169.254.3.4",
                     "::1", "[::1]", "fe80::1%en0", "fd12:3456::1", "::ffff:192.168.0.2"] {
            #expect(LocalNetwork.isLocal(host), "\(host) refused")
        }
        for host in ["8.8.8.8", "172.32.0.1", "172.15.0.1", "192.169.0.1", "2001:4860::8888", "example.com", "", "1.2.3",
                     "192.168.1.20.example.com", "10.0.0.1.example"] {
            #expect(!LocalNetwork.isLocal(host), "\(host) answered")
        }
    }

    private func read(_ text: String) -> HTTPRequestHead.Reading { HTTPRequestHead.read(Data(text.utf8)) }

    @Test func aRequestIsRead() throws {
        let text = "POST /upload?name=Harbour%20report.pdf HTTP/1.1\r\nHost: 192.168.1.20:8080\r\nContent-Length: 5\r\n"
            + "Cookie: a=1; papernest=abc\r\n\r\nhello"
        guard case .complete(let head, let bodyStart) = read(text) else { Issue.record("not read"); return }
        #expect(head.method == "POST" && head.path == "/upload")
        #expect(head.query["name"] == "Harbour report.pdf")
        #expect(head.contentLength == 5 && head.hostName == "192.168.1.20")
        #expect(head.cookie("papernest") == "abc" && head.cookie("missing") == nil)
        #expect(Array(Data(text.utf8)[bodyStart...]) == Array("hello".utf8))
        guard case .complete(let v6, _) = read("GET / HTTP/1.1\r\nHost: [::1]:9000\r\n\r\n") else { Issue.record("v6"); return }
        #expect(v6.hostName == "::1")
    }

    @Test func whatIsNotPlainlyARequestIsRefused() {
        #expect(read("GET / HTTP/1.1\r\nHost: x") == .incomplete)
        #expect(read("GET / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n") == .refused(status: 501))
        #expect(read("POST /u HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\n") == .refused(status: 400))
        #expect(read("POST /u HTTP/1.1\r\nContent-Length: -1\r\n\r\n") == .refused(status: 400))
        #expect(read("POST /u HTTP/1.1\r\nContent-Length: lots\r\n\r\n") == .refused(status: 400))
        #expect(read("GET http://evil/ HTTP/1.1\r\n\r\n") == .refused(status: 400))
        #expect(read("get / HTTP/1.1\r\n\r\n") == .refused(status: 400))
        #expect(read("GET / HTTP/2\r\n\r\n") == .refused(status: 400))
        #expect(read("GET / HTTP/1.1\r\nNo colon here\r\n\r\n") == .refused(status: 400))
        let huge = "GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: 17_000)
        #expect(read(huge) == .refused(status: 431))
        #expect(read(huge + "\r\n\r\n") == .refused(status: 431))
    }

    @Test func aDownloadIsAlwaysAnAttachmentWithASafeName() {
        #expect(TransferNames.attachment("Report.pdf") == "attachment; filename=\"Report.pdf\"; filename*=UTF-8''Report.pdf")
        let tricky = TransferNames.attachment("a\"b\r\nX-Evil: 1.pdf")
        #expect(!tricky.contains("\r") && !tricky.contains("\n"))
        #expect(tricky.hasPrefix("attachment; filename=\"a_b__X-Evil: 1.pdf\""), "\(tricky)")
        #expect(TransferNames.attachment("Résumé.pdf").hasSuffix("filename*=UTF-8''R%C3%A9sum%C3%A9.pdf"))
        let head = String(decoding: HTTPResponseHead.data(status: 200, headers: [("X", "a\r\nInjected: yes")], contentLength: 0), as: UTF8.self)
        #expect(!head.contains("\r\nInjected"), "\(head)")
    }
}
