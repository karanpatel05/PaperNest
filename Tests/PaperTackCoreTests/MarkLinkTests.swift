import CoreGraphics
import Foundation
import Testing
@testable import PaperTackCore

/// Links put on marks: how they are stored, which addresses are kept, how
/// linked marks are grouped under one badge, and how copies carry them.
@Suite struct MarkLinkTests {
    private let page = PageID(rawValue: "page")

    private func ink(_ points: [(Double, Double)], z: String, link: MarkLink? = nil) -> PageObject {
        PageObject(pageID: page, zKey: z, payload: .ink(InkStroke(tool: .pen, color: .black, width: 2,
            points: points.map { InkPoint(x: $0.0, y: $0.1) })), modifiedAt: Date(timeIntervalSince1970: 0), link: link)
    }

    private func json(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Stored form

    @Test func aLinkIsStoredInAPlainReadableForm() throws {
        let toPage = MarkLink(group: "g1", target: .page(PageID(rawValue: "P-2")))
        #expect(try json(toPage) as NSDictionary == ["group": "g1", "page": "P-2"] as NSDictionary)
        let toWeb = MarkLink(group: "g2", target: .url(URL(string: "https://example.com/a?b=1")!))
        #expect(try json(toWeb) as NSDictionary == ["group": "g2", "url": "https://example.com/a?b=1"] as NSDictionary)
        for link in [toPage, toWeb] {
            #expect(try JSONDecoder().decode(MarkLink.self, from: JSONEncoder().encode(link)) == link)
        }
    }

    @Test func aMarkWithoutALinkEncodesExactlyAsBefore() throws {
        let plain = ink([(1, 2), (3, 4)], z: "a")
        #expect(try json(plain).keys.sorted() == ["id", "modifiedAt", "pageID", "payload", "zKey"])
        let linked = ink([(1, 2), (3, 4)], z: "a", link: MarkLink(group: "g", target: .page(page)))
        let back = try JSONDecoder().decode(PageObject.self, from: JSONEncoder().encode(linked))
        #expect(back == linked)
    }

    /// A link of a kind a later build adds must not cost the mark itself.
    @Test func aLinkThisBuildDoesNotKnowReadsAsNoLink() throws {
        let linked = ink([(1, 2), (3, 4)], z: "a", link: MarkLink(group: "g", target: .page(page)))
        var object = try json(linked)
        object["link"] = ["group": "g", "calendarEvent": "E-1"]
        let data = try JSONSerialization.data(withJSONObject: object)
        let back = try JSONDecoder().decode(PageObject.self, from: data)
        #expect(back.link == nil)
        #expect(back.payload == linked.payload)
        #expect(back.id == linked.id)
    }

    // MARK: Addresses

    @Test(arguments: [
        ("example.com", "https://example.com"),
        ("  www.example.org/notes?id=4  ", "https://www.example.org/notes?id=4"),
        ("http://example.net", "http://example.net"),
        ("HTTPS://Example.com/Path", "HTTPS://Example.com/Path"),
        ("mailto:someone@example.com", "mailto:someone@example.com"),
        ("tel:+15551234567", "tel:+15551234567"),
    ])
    func anAddressSomeoneTypedIsKept(_ typed: String, _ expected: String) {
        #expect(MarkLink.webAddress(from: typed)?.absoluteString == expected)
    }

    @Test(arguments: [
        "", "   ", "two words.com", "javascript:alert(1)", "file:///etc/passwd", "ftp://example.com",
        "papertack://open", "http://", "https://", "mailto:", "tel:",
        "https://" + String(repeating: "a", count: 2_100) + ".com",
    ])
    func anAddressPaperTackWillNotOpenIsRefused(_ typed: String) {
        #expect(MarkLink.webAddress(from: typed) == nil)
    }

    @Test func aStoredAddressIsCheckedAgainWhenFollowed() {
        #expect(MarkLink.isFollowable(URL(string: "https://example.com")!))
        #expect(!MarkLink.isFollowable(URL(string: "javascript:alert(1)")!))
        #expect(!MarkLink.isFollowable(URL(string: "file:///tmp/x")!))
    }

    // MARK: Badges

    @Test func linkedMarksShareOneBadgeOverAllOfThem() {
        let a = MarkLink(group: "A", target: .page(PageID(rawValue: "P-2")))
        let b = MarkLink(group: "B", target: .url(URL(string: "https://example.com")!))
        let objects = [
            ink([(300, 300), (320, 320)], z: "c", link: b),
            ink([(10, 10), (20, 20)], z: "a", link: a),
            ink([(100, 40), (110, 60)], z: "b", link: a),
            ink([(500, 500), (510, 510)], z: "d"),
            PageObject(pageID: page, zKey: "e", payload: .comment("private"), modifiedAt: Date(), link: a),
        ]
        let placements = MarkLink.placements(in: objects)
        #expect(placements.map(\.link) == [a, b], "in paint order of each group's lowest mark")
        // Ink's bounds include half its width on every side.
        #expect(placements[0].bounds == CGRect(x: 9, y: 9, width: 102, height: 52))
        #expect(placements[1].bounds == CGRect(x: 299, y: 299, width: 22, height: 22))
        #expect(MarkLink.placements(in: [ink([(1, 1), (2, 2)], z: "a")]).isEmpty)
    }

    // MARK: Copies

    @Test func aCopyKeepsWhereItsMarksLeadUnderABadgeOfItsOwn() throws {
        let geometry = PageGeometry(sourceSize: CGSize(width: 600, height: 800))
        let toPage = MarkLink(group: "A", target: .page(PageID(rawValue: "P-9")))
        let toWeb = MarkLink(group: "B", target: .url(URL(string: "https://example.com")!))
        let objects = [ink([(10, 10), (20, 20)], z: "a", link: toPage), ink([(30, 30), (40, 40)], z: "b", link: toPage),
                       ink([(50, 50), (60, 60)], z: "c", link: toWeb), ink([(70, 70), (80, 80)], z: "d")]
        let copies = try SelectionEdits.copies(of: objects, from: geometry, onto: geometry, pageID: page,
                                               shiftedBy: CGPoint(x: 20, y: 20))
        #expect(copies.map { $0.link?.target } == [toPage.target, toPage.target, toWeb.target, nil])
        let groups = copies.compactMap { $0.link?.group }
        #expect(groups[0] == groups[1], "marks that shared a badge still share one")
        #expect(groups[0] != groups[2])
        #expect(Set(groups).isDisjoint(with: ["A", "B"]), "apart from the originals' badges")
        // A second copy is apart from the first.
        let again = try SelectionEdits.copies(of: objects, from: geometry, onto: geometry, pageID: page)
        #expect(again[0].link?.group != copies[0].link?.group)
    }

    @Test func resizingAndTurningKeepTheLink() throws {
        let geometry = PageGeometry(sourceSize: CGSize(width: 600, height: 800))
        let link = MarkLink(group: "A", target: .page(PageID(rawValue: "P-9")))
        let stroke = ink([(100, 100), (140, 120)], z: "a", link: link)
        #expect(try SelectionEdits.scaled([stroke], by: 1.5, about: CGPoint(x: 100, y: 100), in: geometry)[0].link == link)
        #expect(try SelectionEdits.rotated([stroke], by: .pi / 2, in: geometry)[0].link == link)
    }
}
