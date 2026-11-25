import CoreGraphics
import Foundation
import PaperNestCore
import PaperNestStore
import Security

/// The digital signatures a PDF carries, found and checked.
///
/// Core Graphics only finds them: the signature fields of the form, their
/// `/ByteRange`, kind (`/SubFilter`), signer's name, time, reason and place.
/// The signature itself is taken from the file's own bytes, from the gap the
/// byte range leaves, never from Core Graphics: in a PDF whose author set
/// limits the file is encrypted, and the signature, which the format leaves
/// unencrypted, would come back "decrypted" into nonsense.
enum PDFSignatureReader {
    struct Found: Equatable, Sendable {
        var field: String?
        var byteRange: [Int]
        var subFilter: String?
        var name: String?
        var signedAt: Date?
        var reason: String?
        var location: String?
    }

    /// The signed signature fields of the document's form, in its order.
    static func signatures(in document: CGPDFDocument) -> [Found] {
        guard let catalog = document.catalog else { return [] }
        var form: CGPDFDictionaryRef?
        var fields: CGPDFArrayRef?
        guard CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
              CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return [] }
        var found: [Found] = []
        var seen = Set<Int>()
        func walk(_ list: CGPDFArrayRef, inheritedType: String?, depth: Int) {
            guard depth < 16 else { return }
            for index in 0..<CGPDFArrayGetCount(list) {
                var field: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(list, index, &field), let field,
                      seen.insert(unsafeBitCast(field, to: Int.self)).inserted, found.count < 500 else { continue }
                let type = name(field, "FT") ?? inheritedType
                var kids: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(field, "Kids", &kids), let kids { walk(kids, inheritedType: type, depth: depth + 1) }
                var value: CGPDFDictionaryRef?
                guard type == "Sig", CGPDFDictionaryGetDictionary(field, "V", &value), let value else { continue }
                var range: CGPDFArrayRef?
                var numbers: [Int] = []
                if CGPDFDictionaryGetArray(value, "ByteRange", &range), let range {
                    for slot in 0..<CGPDFArrayGetCount(range) {
                        var number: CGPDFInteger = 0
                        if CGPDFArrayGetInteger(range, slot, &number) { numbers.append(Int(number)) } else { numbers.append(-1) }
                    }
                }
                found.append(Found(field: text(field, "T"), byteRange: numbers, subFilter: name(value, "SubFilter"),
                                   name: text(value, "Name"), signedAt: text(value, "M").flatMap(PDFNotesReader.date),
                                   reason: text(value, "Reason"), location: text(value, "Location")))
            }
        }
        walk(fields, inheritedType: nil, depth: 0)
        return found
    }

    /// What checking `found` against the file's `bytes` shows.
    static func check(_ found: Found, in bytes: [UInt8], anchors: [SecCertificate]? = nil)
        -> (status: PDFSignature.Status, signer: String?, signedAt: Date?, changedAfter: Bool) {
        switch found.subFilter {
        case "adbe.pkcs7.detached", "ETSI.CAdES.detached": break
        case "ETSI.RFC3161": return (.uncheckable(.timestamp), nil, found.signedAt, false)
        default: return (.uncheckable(.unsupportedFormat), nil, found.signedAt, false)
        }
        // [0 b c d]: the file's start to the signature, and from after it
        // for d bytes. The gap must be the signature exactly, as hex.
        let range = found.byteRange
        guard range.count == 4, range[0] == 0, range[1] > 0, range[2] > range[1], range[3] >= 0,
              range[2] + range[3] <= bytes.count, bytes[range[1]] == UInt8(ascii: "<"),
              bytes[range[2] - 1] == UInt8(ascii: ">"), let container = hex(bytes[(range[1] + 1)..<(range[2] - 1)])
        else { return (.invalid, nil, found.signedAt, false) }
        var signed = Data(bytes[0..<range[1]])
        signed.append(contentsOf: bytes[range[2]..<(range[2] + range[3])])
        // More after the signed part than the line breaks that end a file.
        let rest = bytes[(range[2] + range[3])...]
        let changedAfter = rest.contains { ![0x0A, 0x0D, 0x20, 0x09, 0x00].contains($0) }
        let result = CMSSignature.check(container, over: signed, anchors: anchors)
        return (result.status, result.signer, result.signingTime ?? found.signedAt, changedAfter)
    }

    /// Hex digits to bytes; nil when anything else is there.
    static func hex(_ digits: ArraySlice<UInt8>) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(digits.count / 2)
        var high: UInt8?
        for character in digits {
            let value: UInt8
            switch character {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): value = character - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): value = character - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): value = character - UInt8(ascii: "A") + 10
            default: return nil
            }
            if let first = high { out.append(first << 4 | value); high = nil } else { high = value }
        }
        if let first = high { out.append(first << 4) }
        return out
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
        let trimmed = (string as String).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// The digital signatures in a document's original PDFs, each checked.
public enum PDFSignaturesInLibrary {
    public struct Listing: Equatable, Sendable {
        public var signatures: [PDFSignature]
        /// Originals that could not be read on this device: not the same as unsigned.
        public var unreadableSources: Int

        public init(signatures: [PDFSignature] = [], unreadableSources: Int = 0) {
            self.signatures = signatures
            self.unreadableSources = unreadableSources
        }
    }

    /// The signatures in the originals of `pages`, each original once, in
    /// the order its pages first appear.
    public static func list(in pages: [Page], store: LibraryStore) async -> Listing {
        await list(in: pages, store: store, anchors: nil)
    }

    /// `anchors`, certificates in DER, replace the system's trusted roots: for tests.
    static func list(in pages: [Page], store: LibraryStore, anchors: [Data]?) async -> Listing {
        var order: [AssetID] = []
        for page in pages {
            guard case .pdfPage(let asset, _) = page.content, !order.contains(asset) else { continue }
            order.append(asset)
        }
        guard !order.isEmpty else { return Listing() }
        var files: [(asset: AssetID, url: URL?, name: String?, available: Bool)] = []
        for asset in order {
            let record = try? await store.assetRecord(asset)
            files.append((asset, try? await store.originalURL(for: asset), record?.originalFilename,
                          record?.availability == .local))
        }
        let wanted = files
        let named = order.count > 1
        // Off the main actor: trust is evaluated here and can wait on the system.
        return await Task.detached(priority: .userInitiated) {
            var signatures: [PDFSignature] = []
            var unreadable = 0
            let roots = anchors?.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
            for file in wanted {
                guard file.available, let url = file.url, let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                      let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
                      document.isUnlocked else {
                    unreadable += 1
                    continue
                }
                let bytes = [UInt8](data)
                for (index, found) in PDFSignatureReader.signatures(in: document).enumerated() {
                    let checked = PDFSignatureReader.check(found, in: bytes, anchors: roots)
                    signatures.append(PDFSignature(
                        id: "\(file.asset.sha256)/\(index)", asset: file.asset, source: named ? file.name : nil,
                        field: found.field, status: checked.status, signer: checked.signer ?? found.name,
                        signedAt: checked.signedAt, reason: found.reason, location: found.location,
                        changedAfter: checked.changedAfter))
                }
            }
            return Listing(signatures: signatures, unreadableSources: unreadable)
        }.value
    }
}
