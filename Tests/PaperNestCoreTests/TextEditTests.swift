import CoreGraphics
import Foundation
import Testing
@testable import PaperNestCore

/// Editing a PDF's own words by covering them and typing over: the patches a
/// text box carries, how they are stored, which words they take out of the
/// page's text, and how their colour and the replacement's style are chosen.
@Suite struct TextEditTests {
    private let white = RGBAColor(red: 1, green: 1, blue: 1)
    private let cream = RGBAColor(red: 0.98, green: 0.95, blue: 0.86)

    // MARK: Stored form

    @Test func aBoxWithoutPatchesEncodesExactlyAsBefore() throws {
        let box = TextBox(frame: CGRect(x: 10, y: 20, width: 100, height: 30), text: "Plain")
        let json = String(decoding: try JSONEncoder().encode(box), as: UTF8.self)
        #expect(!json.contains("covers"), "a box saved before patches existed must not change")
        #expect(try JSONDecoder().decode(TextBox.self, from: Data(json.utf8)) == box)
    }

    @Test func patchesRoundTrip() throws {
        let box = TextBox(frame: CGRect(x: 10, y: 20, width: 100, height: 30), text: "Edited",
                          covers: [TextCover(rect: CGRect(x: 10, y: 22, width: 80, height: 12), color: cream)])
        let back = try JSONDecoder().decode(TextBox.self, from: JSONEncoder().encode(box))
        #expect(back == box)
        #expect(back.covers?.first?.color == cream)
    }

    /// A patch a later build stores in a form this one cannot read leaves the
    /// box readable as plain text, rather than failing the whole page.
    @Test func unreadablePatchesReadAsNone() throws {
        let json = #"{"frame":[[10,20],[100,30]],"text":"Edited","fontSize":14,"color":{"red":0,"green":0,"blue":0,"alpha":1},"alignment":"leading","covers":"not a list"}"#
        let box = try JSONDecoder().decode(TextBox.self, from: Data(json.utf8))
        #expect(box.text == "Edited")
        #expect(box.covers == nil)
    }

    // MARK: Which words a patch takes out

    @Test func aWordMostlyUnderAPatchIsCovered() {
        let word = CGRect(x: 100, y: 100, width: 40, height: 12)
        #expect(TextEdit.isCovered(word, by: [CGRect(x: 98, y: 98, width: 50, height: 16)]))
        #expect(TextEdit.isCovered(word, by: [CGRect(x: 100, y: 100, width: 30, height: 12)]), "three quarters under")
        #expect(!TextEdit.isCovered(word, by: [CGRect(x: 100, y: 100, width: 10, height: 12)]), "a quarter under")
        #expect(!TextEdit.isCovered(word, by: []))
        #expect(!TextEdit.isCovered(.zero, by: [CGRect(x: 0, y: 0, width: 10, height: 10)]), "an empty box is not a word")
    }

    @Test func coveredWordsLeaveTheLayoutButTypedTextStays() {
        let layout = PageTextLayout(lines: [
            .init(fragments: [.init(text: "Total", box: .exact(x: 0.1, y: 0.1, width: 0.1, height: 0.02), spaceAfter: true),
                              .init(text: "$40", box: .exact(x: 0.25, y: 0.1, width: 0.05, height: 0.02))],
                  origin: .embedded),
            .init(fragments: [.init(text: "$45", box: .exact(x: 0.25, y: 0.1, width: 0.06, height: 0.02))], origin: .typed),
        ])
        let covers = [NormalizedRect.exact(x: 0.24, y: 0.095, width: 0.08, height: 0.03)]
        let left = layout.uncovered(by: covers)
        #expect(left.lines.map { $0.fragments.map(\.text) } == [["Total"], ["$45"]])
        #expect(left.text.contains("Total") && left.text.contains("$45") && !left.text.contains("$40"))
        #expect(layout.uncovered(by: []) == layout)
    }

    // MARK: Choosing the patch and the replacement

    @Test func aPatchReachesJustPastItsLine() {
        let line = CGRect(x: 100, y: 200, width: 120, height: 14)
        let patch = TextEdit.coverRect(forLine: line)
        #expect(patch.contains(line))
        #expect(patch.width - line.width < 6 && patch.height - line.height < 6, "not swallowing the neighbours")
    }

    @Test func theBackgroundIsTheCommonestColourAroundTheLine() {
        // Mostly cream paper, with some dark pixels where a neighbouring
        // letter's tail reaches into the ring.
        let ring = Array(repeating: cream, count: 90) + Array(repeating: RGBAColor(red: 0.1, green: 0.1, blue: 0.1), count: 10)
        let picked = TextEdit.backgroundColor(fromRing: ring)
        #expect(picked.map { abs($0.red - cream.red) < 0.02 && abs($0.blue - cream.blue) < 0.02 } == true)
        #expect(picked?.alpha == 1)
        #expect(TextEdit.backgroundColor(fromRing: []) == nil)
        // Small noise in a scan does not split one colour into many.
        let noisy = (0..<100).map { i in RGBAColor(red: 0.97 + Double(i % 3) * 0.005, green: 0.95, blue: 0.86) }
        #expect(TextEdit.backgroundColor(fromRing: noisy) != nil)
    }

    @Test(arguments: [
        ("Helvetica", TextBox.FontFamily.sans, false, false),
        ("ABCDEF+Calibri-Bold", .sans, true, false),
        ("TimesNewRomanPS-ItalicMT", .serif, false, true),
        ("Georgia-BoldItalic", .serif, true, true),
        ("GaramondPremrPro", .serif, false, false),
        ("Courier-Oblique", .monospaced, false, true),
        ("Menlo-Regular", .monospaced, false, false),
        ("SFMono-Semibold", .monospaced, true, false),
    ])
    func aFontNameMapsToTheNearestStyle(name: String, family: TextBox.FontFamily, bold: Bool, italic: Bool) {
        let style = TextEdit.style(fromFontName: name)
        #expect(style.family == family, "\(name)")
        #expect(style.isBold == bold, "\(name) bold")
        #expect(style.isItalic == italic, "\(name) italic")
    }

    @Test func aSizeIsReadFromTheLineWhenTheFileDoesNotSay() {
        #expect(abs(TextEdit.fontSize(forLineHeight: 14.4) - 12) < 0.01)
        #expect(TextEdit.fontSize(forLineHeight: 0) >= 1)
        #expect(TextEdit.fontSize(forLineHeight: .nan) >= 1)
    }

    /// The replacement's box is the selected lines' place, with room for the
    /// lines at the chosen size and a little more to type into.
    @Test func theReplacementBoxCoversTheLinesAndFitsTheText() {
        let lines = [CGRect(x: 100, y: 200, width: 120, height: 14), CGRect(x: 100, y: 216, width: 90, height: 14)]
        let frame = TextEdit.frame(forLines: lines, fontSize: 12, lineCount: 2)
        #expect(frame.minX <= 100 && frame.minY <= 200)
        #expect(frame.maxX >= 220 && frame.maxY >= 230)
        #expect(frame.height >= 2 * 12 * 1.2)
    }
}
