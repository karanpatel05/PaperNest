import CoreGraphics
import Foundation
import Testing
@testable import PaperNestCore

/// Blanks found on a page drawn flat: where a pen would write, and nothing a
/// document draws for its own sake. Each page here is drawn in source points
/// with a top-left origin, as pages are.
@Suite struct FormFieldDetectorTests {
    private let size = CGSize(width: 612, height: 792)
    private var whole: CGRect { CGRect(origin: .zero, size: size) }

    /// A page drawn at 2 pixels a point by `draw`, which works in source
    /// points from the top left.
    private func page(_ draw: (CGContext) -> Void) -> FormFieldDetector.Raster {
        let s: CGFloat = 2
        let width = Int(size.width * s), height = Int(size.height * s)
        var bytes = [UInt8](repeating: 255, count: width * height)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: s, y: -s)
            context.setStrokeColor(gray: 0, alpha: 1)
            context.setFillColor(gray: 0, alpha: 1)
            draw(context)
        }
        return FormFieldDetector.Raster(width: width, height: height, pixelsPerPoint: s, luminance: bytes)
    }

    private func line(_ context: CGContext, from x0: CGFloat, to x1: CGFloat, at y: CGFloat, width: CGFloat = 1) {
        context.setLineWidth(width)
        context.move(to: CGPoint(x: x0, y: y))
        context.addLine(to: CGPoint(x: x1, y: y))
        context.strokePath()
    }

    /// Ink where a word is, as text would leave it.
    private func ink(_ context: CGContext, _ frame: CGRect) {
        context.fill(frame.insetBy(dx: 0, dy: frame.height * 0.2))
    }

    @Test func aBlankAfterALabelIsATextField() throws {
        let label = FormFieldDetector.Word(text: "Name:", frame: CGRect(x: 72, y: 100, width: 40, height: 14))
        let raster = page { context in
            ink(context, label.frame)
            line(context, from: 118, to: 360, at: 113)
        }
        let fields = FormFieldDetector.detect(in: raster, words: [label], visible: whole)
        let field = try #require(fields.first)
        #expect(fields.count == 1 && field.kind == .text)
        #expect(field.label == "Name")
        #expect(abs(field.frame.minX - 118) < 2 && abs(field.frame.maxX - 360) < 2, "\(field.frame)")
        #expect(abs(field.frame.maxY - 112.5) < 1.5, "the field sits on the line: \(field.frame)")
        #expect(field.frame.height >= FormFieldDetector.roomToWrite && field.frame.height <= FormFieldDetector.tallestField)
    }

    /// One blank near the top, one near the bottom: a flipped page would swap
    /// them, and their labels with them.
    @Test func upIsUp() throws {
        let top = FormFieldDetector.Word(text: "First", frame: CGRect(x: 72, y: 60, width: 40, height: 14))
        let bottom = FormFieldDetector.Word(text: "Last", frame: CGRect(x: 72, y: 700, width: 40, height: 14))
        let raster = page { context in
            ink(context, top.frame); ink(context, bottom.frame)
            line(context, from: 120, to: 300, at: 73)
            line(context, from: 120, to: 300, at: 713)
        }
        let fields = FormFieldDetector.detect(in: raster, words: [top, bottom], visible: whole)
        #expect(fields.map(\.label) == ["First", "Last"])
        #expect(fields.first.map { $0.frame.maxY < 80 } == true && fields.last.map { $0.frame.maxY > 700 } == true)
        #expect(fields.map(\.id) == [0, 1])
    }

    @Test func underlinedWordsAreNotABlank() {
        let heading = FormFieldDetector.Word(text: "Instructions", frame: CGRect(x: 72, y: 100, width: 200, height: 14))
        let raster = page { context in
            ink(context, heading.frame)
            line(context, from: 72, to: 272, at: 115)
        }
        #expect(FormFieldDetector.detect(in: raster, words: [heading], visible: whole).isEmpty)
    }

    /// Words sitting on a line, as an answer already written in, even when
    /// the pixels above are clear.
    @Test func aLineWithWordsOnItIsNotABlank() {
        let answer = FormFieldDetector.Word(text: "Ana Lopez", frame: CGRect(x: 130, y: 98, width: 80, height: 14))
        let raster = page { context in line(context, from: 120, to: 360, at: 113) }
        #expect(FormFieldDetector.detect(in: raster, words: [answer], visible: whole).isEmpty)
    }

    @Test func aDividerAcrossThePageIsNotABlank() {
        let raster = page { context in line(context, from: 40, to: 572, at: 300) }
        #expect(FormFieldDetector.detect(in: raster, words: [], visible: whole).isEmpty)
    }

    /// Lines stacked for a long answer are writing lines, labelled or not.
    @Test func stackedLinesAreWritingLines() {
        let heading = FormFieldDetector.Word(text: "Comments", frame: CGRect(x: 40, y: 260, width: 70, height: 14))
        let raster = page { context in
            ink(context, heading.frame)
            for y in [300, 326, 352] as [CGFloat] { line(context, from: 40, to: 572, at: y) }
        }
        let fields = FormFieldDetector.detect(in: raster, words: [heading], visible: whole)
        #expect(fields.count == 3 && fields.allSatisfy { $0.kind == .text })
        #expect(fields.first?.label == "Comments", "the heading names the first line")
    }

    @Test func aThickBarIsNotABlank() {
        let raster = page { context in line(context, from: 72, to: 400, at: 300, width: 6) }
        #expect(FormFieldDetector.detect(in: raster, words: [], visible: whole).isEmpty)
    }

    @Test func aLineWithNoRoomAboveIsNotABlank() {
        let raster = page { context in
            ink(context, CGRect(x: 120, y: 284, width: 240, height: 14))   // a line of text 4 points above
            line(context, from: 120, to: 360, at: 300)
        }
        #expect(FormFieldDetector.detect(in: raster, words: [], visible: whole).isEmpty)
    }

    @Test func anEmptySquareIsACheckboxAndAFilledOneIsNot() throws {
        let yes = FormFieldDetector.Word(text: "Yes", frame: CGRect(x: 90, y: 200, width: 24, height: 12))
        let raster = page { context in
            context.setLineWidth(1)
            context.stroke(CGRect(x: 72, y: 200, width: 12, height: 12))
            ink(context, yes.frame)
            context.fill(CGRect(x: 72, y: 260, width: 12, height: 12))   // a bullet
        }
        let fields = FormFieldDetector.detect(in: raster, words: [yes], visible: whole)
        let box = try #require(fields.first)
        #expect(fields.count == 1 && box.kind == .checkbox)
        #expect(box.label == "Yes")
        #expect(abs(box.frame.midX - 78) < 2 && abs(box.frame.midY - 206) < 2, "\(box.frame)")
    }

    /// "Date:______" as one word of text: its underscores are drawn as the
    /// line and never count as words sitting on it.
    @Test func underscoresWrittenAsTextAreTheBlankNotWordsOnIt() throws {
        let words = FormFieldDetector.Word.splittingUnderscores("Date:__________", frame: CGRect(x: 72, y: 100, width: 150, height: 14))
        #expect(words.map(\.text) == ["Date:", "__________"] && words.map(\.isUnderscores) == [false, true])
        #expect(words.map(\.isBesideBlank) == [true, false])
        #expect(abs(words[1].frame.minX - 122) < 0.5, "\(words[1].frame)")
        // Real glyphs are not all one width: the line starts 6 points before
        // the underscores' share of the frame, under "Date:"'s share.
        let raster = page { context in
            ink(context, CGRect(x: 72, y: 100, width: 42, height: 14))
            line(context, from: words[1].frame.minX - 6, to: words[1].frame.maxX, at: 112)
        }
        let field = try #require(FormFieldDetector.detect(in: raster, words: words, visible: whole).first)
        #expect(field.label == "Date")
    }

    @Test func aBlankOutsideTheCropIsLeftOut() {
        let raster = page { context in
            line(context, from: 120, to: 300, at: 100)
            line(context, from: 120, to: 300, at: 600)
        }
        let fields = FormFieldDetector.detect(in: raster, words: [], visible: CGRect(x: 0, y: 300, width: 612, height: 492))
        #expect(fields.count == 1 && (fields.first?.frame.minY ?? 0) > 500)
    }

    @Test func aBlankPageHasNone() {
        #expect(FormFieldDetector.detect(in: page { _ in }, words: [], visible: whole).isEmpty)
    }

    /// Words for a line sit on it, a line tall and sized to the room; a tick
    /// sits in its box. Either one fills its field, and nothing else does.
    @Test func wordsGoOnTheLineAndATickInTheBox() {
        let line = DetectedFormField(id: 0, kind: .text, frame: CGRect(x: 140, y: 123, width: 280, height: 22))
        let typed = line.placement
        #expect(typed.fontSize == 14)
        #expect(typed.frame.height >= typed.fontSize * 1.25, "a text box draws no line taller than itself")
        #expect(abs(typed.frame.maxY - (line.frame.maxY + 1)) < 0.01 && typed.frame.minX > line.frame.minX)
        let cramped = DetectedFormField(id: 1, kind: .text, frame: CGRect(x: 0, y: 0, width: 100, height: 10)).placement
        #expect(cramped.fontSize < 8 && cramped.frame.height >= cramped.fontSize * 1.25)
        #expect(line.isFilled(by: typed.frame))
        #expect(!line.isFilled(by: CGRect(x: 140, y: 60, width: 280, height: 18)), "words on another line")
        #expect(!line.isFilled(by: CGRect(x: 400, y: 125, width: 30, height: 18)), "a sliver at the end")

        let box = DetectedFormField(id: 2, kind: .checkbox, frame: CGRect(x: 72, y: 263, width: 10.5, height: 10.5))
        let tick = box.placement
        #expect(abs(tick.frame.midX - box.frame.midX) < 0.01 && abs(tick.frame.midY - box.frame.midY) < 0.01)
        #expect(tick.frame.height >= tick.fontSize * 1.25 && tick.frame.width >= box.frame.width)
        #expect(box.isFilled(by: tick.frame))
        #expect(!box.isFilled(by: CGRect(x: 90, y: 263, width: 30, height: 12)), "its label beside it")
    }
}
