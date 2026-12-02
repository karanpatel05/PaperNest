import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
import Security
@testable import PaperTackImport

/// Digital signatures checked in a document's originals: an intact file is
/// said to be unchanged, a confirmed signer only when a trusted root vouches
/// for them, and every way of breaking a signature caught — never valid
/// unless every step holds.
@Suite struct PDFSignaturesTests {
    private func library() throws -> (URL, LibraryStore) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDFSignatures-\(UUID().uuidString)")
        return (url, try LibraryStore(directory: url))
    }

    private func pages(_ store: LibraryStore, _ data: Data, name: String = "Contract.pdf") async throws -> [Page] {
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: name)
        let item = try await store.createItem(kind: .document, name: "Contract", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        return try await store.pages(of: item.id)
    }

    private func check(_ signed: SyntheticSignatures.Signed, trusting: Bool = false) async throws -> PDFSignaturesInLibrary.Listing {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await pages(store, signed.data)
        return await PDFSignaturesInLibrary.list(in: pages, store: store, anchors: trusting ? signed.authority.map { [$0] } : nil)
    }

    @Test func anIntactSignatureFromAnUnknownSignerIsUnchangedButUnconfirmed() async throws {
        let listing = try await check(try SyntheticSignatures.signedPDF())
        let signature = try #require(listing.signatures.first)
        #expect(listing.signatures.count == 1 && listing.unreadableSources == 0)
        #expect(signature.status == .unconfirmed)
        #expect(signature.signer == "Ana Lopez" && signature.field == "Signature1")
        #expect(signature.reason == "Approved" && signature.location == "Lyon")
        #expect(signature.signedAt == Date(timeIntervalSince1970: 1_795_000_000), "the time the signature itself carries")
        #expect(!signature.changedAfter)
    }

    @Test func aSignerATrustedRootVouchesForIsValid() async throws {
        let signed = try SyntheticSignatures.signedPDF(issued: true)
        #expect(try await check(signed, trusting: true).signatures.first?.status == .valid)
        #expect(try await check(signed, trusting: false).signatures.first?.status == .unconfirmed,
                "the same signature without that root: unconfirmed")
    }

    @Test(arguments: [(SyntheticSignatures.KeyKind.p256, SyntheticSignatures.Digest.sha384),
                      (.rsa2048, .sha256), (.rsa2048, .sha384)])
    func otherKeysAndDigestsAreChecked(_ key: SyntheticSignatures.KeyKind, _ digest: SyntheticSignatures.Digest) async throws {
        let listing = try await check(try SyntheticSignatures.signedPDF(key: key, digest: digest, issued: true), trusting: true)
        #expect(listing.signatures.first?.status == .valid)
    }

    @Test(arguments: [SyntheticSignatures.Tamper.changeAByte, .gapNotExact, .notFromStart, .wrongDigest, .badSignature])
    func aBrokenSignatureIsNotValid(_ tamper: SyntheticSignatures.Tamper) async throws {
        let listing = try await check(try SyntheticSignatures.signedPDF(issued: true, tamper: tamper), trusting: true)
        #expect(listing.signatures.first?.status == .invalid, "\(tamper)")
    }

    @Test func aSignatureWithoutItsCertificateCannotBeChecked() async throws {
        let listing = try await check(try SyntheticSignatures.signedPDF(tamper: .leaveOutCertificate))
        #expect(listing.signatures.first?.status == .uncheckable(.missingCertificate))
    }

    @Test func aRevisionSavedAfterSigningIsSaidSoAndTheSignatureStillHolds() async throws {
        let listing = try await check(try SyntheticSignatures.signedPDF(issued: true, tamper: .appendRevision), trusting: true)
        let signature = try #require(listing.signatures.first)
        #expect(signature.status == .valid && signature.changedAfter)
    }

    @Test func twoSignaturesInTwoRevisions() async throws {
        let listing = try await check(try SyntheticSignatures.signedPDF(issued: true, tamper: .secondSignature), trusting: true)
        #expect(listing.signatures.map(\.field) == ["Signature1", "Signature2"])
        #expect(listing.signatures.map(\.status) == [.valid, .valid])
        #expect(listing.signatures.map(\.changedAfter) == [true, false], "the first was signed before the second was added")
    }

    @Test(arguments: [("adbe.pkcs7.sha1", PDFSignature.Reason.unsupportedFormat),
                      ("adbe.x509.rsa_sha1", .unsupportedFormat), ("ETSI.RFC3161", .timestamp)])
    func kindsNotCheckedHereSaySo(_ subFilter: String, _ reason: PDFSignature.Reason) async throws {
        let listing = try await check(try SyntheticSignatures.signedPDF(subFilter: subFilter))
        #expect(listing.signatures.first?.status == .uncheckable(reason))
    }

    @Test func anUnsignedPDFHasNone() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await pages(store, SyntheticDocuments.textPDF(pages: ["Plain"]))
        #expect(await PDFSignaturesInLibrary.list(in: pages, store: store) == PDFSignaturesInLibrary.Listing())
    }

    /// Imported the way a person imports it: the original is kept byte for
    /// byte, so its signature still holds.
    @Test func aSignedPDFImportedNormallyStillVerifies() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await DocumentImporter(store: store).importItem(.data(try SyntheticSignatures.signedPDF().data, name: "Contract.pdf"))
        let listing = await PDFSignaturesInLibrary.list(in: try await store.pages(of: item.id), store: store)
        #expect(listing.signatures.map(\.status) == [.unconfirmed])
    }

    @Test func anOriginalNotOnThisDeviceIsCountedNotUnsigned() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await pages(store, try SyntheticSignatures.signedPDF().data)
        guard case .pdfPage(let asset, _) = pages[0].content else { Issue.record("not a PDF page"); return }
        try FileManager.default.removeItem(at: try await store.originalURL(for: asset))
        let listing = await PDFSignaturesInLibrary.list(in: pages, store: store)
        #expect(listing.signatures.isEmpty && listing.unreadableSources == 1)
    }

    /// The signature's container cut short anywhere: never intact, never a crash.
    @Test func aSignatureCutShortIsNeverIntact() throws {
        let signed = try SyntheticSignatures.signedPDF(issued: true)
        var bytes = [UInt8](signed.data)
        let document = try #require(CGPDFDocument(CGDataProvider(data: signed.data as CFData)!))
        let found = try #require(PDFSignatureReader.signatures(in: document).first)
        let range = found.byteRange
        let gap = (range[1] + 1)..<(range[2] - 1)
        let container = try #require(PDFSignatureReader.hex(bytes[gap]))
        let length = try DER(container).root().range.upperBound
        let roots = signed.authority.flatMap { SecCertificateCreateWithData(nil, $0 as CFData) }.map { [$0] }
        #expect(PDFSignatureReader.check(found, in: bytes, anchors: roots).status == .valid)
        for cut in stride(from: 0, to: length, by: max(1, length / 120)) {
            let hex = Array(container.prefix(cut).map { String(format: "%02X", $0) }.joined().utf8)
            let zeros = [UInt8](repeating: UInt8(ascii: "0"), count: gap.count - hex.count)
            bytes.replaceSubrange(gap, with: hex + zeros)
            let status = PDFSignatureReader.check(found, in: bytes, anchors: roots).status
            #expect(status != .valid && status != .unconfirmed, "cut at \(cut): \(status)")
        }
    }
}
