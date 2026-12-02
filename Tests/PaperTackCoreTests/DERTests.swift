import Foundation
import Testing
@testable import PaperTackCore

/// The DER reader keeps to what is there: elements read where they lie,
/// anything malformed or not DER refused, and nothing it is handed — cut
/// short or with a byte changed — makes it crash.
@Suite struct DERTests {
    /// SEQUENCE { OID 1.2.840.113549.1.7.2, [0] { INTEGER 1, OCTET STRING "hi" } }
    private let sample: [UInt8] = [
        0x30, 0x18,
        0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02,
        0xA0, 0x0B,
        0x02, 0x01, 0x01,
        0x04, 0x02, 0x68, 0x69,
        0x17, 0x02, 0x30, 0x30,
    ]

    @Test func elementsAreReadWhereTheyLie() throws {
        let der = DER(sample)
        let root = try der.root()
        #expect(root.tag == DER.sequence && root.range == 0..<26)
        let parts = try der.children(of: root)
        #expect(parts.count == 2)
        #expect(try der.objectIdentifier(parts[0]) == "1.2.840.113549.1.7.2")
        let inner = try der.children(of: parts[1])
        #expect(inner.map(\.tag) == [DER.integer, DER.octetString, DER.utcTime])
        #expect(Array(der.content(inner[1])) == Array("hi".utf8))
    }

    @Test func zerosAfterTheElementAreNotRead() throws {
        let der = DER(sample + [UInt8](repeating: 0, count: 64))
        #expect(try der.root().range == 0..<26, "a PDF pads its signature with zeros")
    }

    @Test func longLengthsAreRead() throws {
        let content = [UInt8](repeating: 0x41, count: 300)
        let der = DER([0x04, 0x82, 0x01, 0x2C] + content)
        let node = try der.root()
        #expect(node.content == 4..<304)
    }

    @Test func whatIsNotDERIsRefused() {
        // Indefinite length (BER), a length past the end, a long form longer
        // than four bytes, a high tag number, nothing at all.
        for bytes: [UInt8] in [[0x30, 0x80, 0x00, 0x00], [0x04, 0x05, 0x01], [0x04, 0x85, 1, 0, 0, 0, 0],
                               [0x1F, 0x01, 0x00], [0x30], []] {
            #expect(throws: DER.Failure.self) { try DER(bytes).root() }
        }
        #expect(throws: DER.Failure.self) { try DER([0x02, 0x01, 0x05]).children(of: try DER([0x02, 0x01, 0x05]).root()) }
        #expect(throws: DER.Failure.self) { try DER([0x06, 0x01, 0x80]).objectIdentifier(try DER([0x06, 0x01, 0x80]).root()) }
    }

    /// Every way of cutting the sample short, and every byte changed: a
    /// throw or an answer, never a crash.
    @Test func noInputMakesItCrash() {
        func walk(_ der: DER, _ node: DER.Node, depth: Int) {
            guard depth < 8, node.isConstructed, let children = try? der.children(of: node) else { return }
            for child in children {
                _ = try? der.objectIdentifier(child)
                _ = try? der.time(child)
                walk(der, child, depth: depth + 1)
            }
        }
        for length in 0..<sample.count {
            let der = DER(Array(sample.prefix(length)))
            if let root = try? der.root() { walk(der, root, depth: 0) }
        }
        for index in sample.indices {
            for value: UInt8 in [0x00, 0x7F, 0x80, 0x81, 0x84, 0xFF] {
                var changed = sample
                changed[index] = value
                let der = DER(changed)
                if let root = try? der.root() { walk(der, root, depth: 0) }
            }
        }
    }
}
