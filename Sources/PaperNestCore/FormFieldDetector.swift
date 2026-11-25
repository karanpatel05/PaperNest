import CoreGraphics
import Foundation

/// A place on a page meant to be filled in, found by `FormFieldDetector`: a
/// blank line to write on, or a small empty box to tick.
public struct DetectedFormField: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        /// A line or a run of underscores: words go above it.
        case text
        /// A small empty square: a tick goes in it.
        case checkbox
    }

    /// Its place in reading order on the page, from 0.
    public var id: Int
    public var kind: Kind
    /// Upright, uncropped source points: the band above a line where words
    /// go, or the square itself.
    public var frame: CGRect
    /// The words beside it that say what it is for ("Name", "Yes"), when the
    /// page has words to read.
    public var label: String?

    public init(id: Int, kind: Kind, frame: CGRect, label: String? = nil) {
        self.id = id
        self.kind = kind
        self.frame = frame
        self.label = label
    }
}

extension DetectedFormField {
    /// The tick a box takes.
    public static let tick = "✓"

    /// Where words for it go, in source points, and their size: on a line,
    /// a box sitting on it with its words sized to the room above; in a box,
    /// a tick centred on it about its height. A text box draws no line that
    /// does not fit its height, so the frame is always a line tall.
    public var placement: (frame: CGRect, fontSize: Double) {
        switch kind {
        case .text:
            let fontSize = min(14, max(7, frame.height / 1.35))
            let height = (fontSize * 1.3).rounded(.up)
            return (CGRect(x: frame.minX + 2, y: frame.maxY - height + 1, width: max(20, frame.width - 4), height: height),
                    fontSize)
        case .checkbox:
            let fontSize = max(7, frame.height * 0.95)
            let height = (fontSize * 1.3).rounded(.up)
            let width = max(frame.width, fontSize) + 4
            return (CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height), fontSize)
        }
    }

    /// Whether words at `box` (a text box's frame) fill it.
    public func isFilled(by box: CGRect) -> Bool {
        let overlap = box.intersection(frame)
        guard !overlap.isNull, overlap.height > 0 else { return false }
        switch kind {
        case .checkbox:
            return frame.contains(CGPoint(x: box.midX, y: box.midY)) || overlap.width * overlap.height > frame.width * frame.height * 0.5
        case .text:
            return overlap.width > frame.width * 0.2
        }
    }
}

/// Finds the blanks of a form drawn flat on a page — the lines and boxes a
/// printed form leaves for a pen — from the page's pixels and its words, as
/// Acrobat's Fill & Sign does for a PDF that has no form of its own.
///
/// Everything is in upright, uncropped source space, top-left origin, the
/// space text boxes live in: pixel rows run top first, so a pixel's row over
/// `pixelsPerPoint` is its source y with no flip.
///
/// It looks for what a form looks like, not what a document looks like, and
/// leaves out:
/// - a line with words sitting on it (underlined text, a filled answer);
/// - a line with no room above it to write;
/// - a thick bar, which is decoration;
/// - a line across most of the page with no label beside it and no other
///   line near it, which is a divider, not a blank;
/// - a filled square, which is a bullet or a block.
public enum FormFieldDetector {
    /// A page's pixels as brightness, 0 black to 255 white, rows top first.
    public struct Raster: Sendable {
        public let width: Int
        public let height: Int
        public let pixelsPerPoint: CGFloat
        public let luminance: [UInt8]

        public init(width: Int, height: Int, pixelsPerPoint: CGFloat, luminance: [UInt8]) {
            precondition(luminance.count == width * height)
            self.width = width
            self.height = height
            self.pixelsPerPoint = pixelsPerPoint
            self.luminance = luminance
        }

        /// Ink rather than paper.
        @inline(__always) func isDark(_ x: Int, _ y: Int) -> Bool { luminance[y * width + x] < 170 }
    }

    /// A word on the page, in source points.
    public struct Word: Hashable, Sendable {
        public var text: String
        public var frame: CGRect
        /// The underscores of a "Name:_____" written as text: drawn as a line
        /// (which is how the line is found) and never words in the way of it.
        public var isUnderscores: Bool
        /// The "Name:" of such a word. Its frame is only its share of the
        /// word's by characters, so it may reach over the line's start: it
        /// labels the blank and is never in the way of it.
        public var isBesideBlank: Bool

        public init(text: String, frame: CGRect, isUnderscores: Bool = false, isBesideBlank: Bool = false) {
            self.text = text
            self.frame = frame
            self.isUnderscores = isUnderscores
            self.isBesideBlank = isBesideBlank
        }

        /// A word split where a run of three or more underscores starts or
        /// ends, each piece given its share of the frame by its characters.
        public static func splittingUnderscores(_ text: String, frame: CGRect) -> [Word] {
            let characters = Array(text)
            guard characters.count > 0, text.contains("___") else { return [Word(text: text, frame: frame)] }
            var pieces: [(text: String, underscores: Bool, start: Int, count: Int)] = []
            var index = 0
            while index < characters.count {
                let underscore = characters[index] == "_"
                var end = index
                while end < characters.count, (characters[end] == "_") == underscore { end += 1 }
                let piece = String(characters[index..<end])
                pieces.append((piece, underscore && piece.count >= 3, index, end - index))
                index = end
            }
            let share = frame.width / CGFloat(characters.count)
            let blank = pieces.contains(where: \.underscores)
            return pieces.map { piece in
                Word(text: piece.text,
                     frame: CGRect(x: frame.minX + CGFloat(piece.start) * share, y: frame.minY,
                                   width: CGFloat(piece.count) * share, height: frame.height),
                     isUnderscores: piece.underscores, isBesideBlank: blank && !piece.underscores)
            }
        }
    }

    // Sizes in points.
    static let shortestLine: CGFloat = 36
    static let thickestLine: CGFloat = 3
    static let roomToWrite: CGFloat = 10
    static let tallestField: CGFloat = 22
    static let smallestBox: CGFloat = 6
    static let largestBox: CGFloat = 20

    /// The fields on a page, in reading order, inside `visible` (the part of
    /// the sheet the reader sees).
    public static func detect(in raster: Raster, words: [Word], visible: CGRect) -> [DetectedFormField] {
        let s = raster.pixelsPerPoint
        guard s > 0, raster.width > 0, raster.height > 0 else { return [] }
        let runs = horizontalRuns(in: raster, shortest: max(2, Int((smallestBox * s).rounded(.down))))
        let rules = merge(runs, maxThickness: Int((thickestLine * s).rounded(.up)))
        let labels = words.filter { !$0.isUnderscores && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        let blocking = labels.filter { !$0.isBesideBlank }
        let pageWidth = CGFloat(raster.width) / s

        var lines: [CGRect] = []
        for rule in rules where CGFloat(rule.length) / s >= shortestLine {
            guard let band = writingBand(above: rule, in: raster) else { continue }
            // Words sitting where the answer would go: underlined text, or a
            // line already filled in.
            if blocking.contains(where: { $0.frame.intersection(band).height > band.height * 0.3
                && $0.frame.intersection(band).width > 2 }) { continue }
            lines.append(band)
        }
        var fields: [(kind: DetectedFormField.Kind, frame: CGRect, label: String?)] = []
        for band in lines {
            let label = labelLeft(of: band, words: labels)
            // Writing lines for a long answer start and end together, a
            // few lines apart; a divider over a table does not.
            let stacked = lines.contains { other in
                other != band && abs(other.maxY - band.maxY) < 40
                    && abs(other.minX - band.minX) < 6 && abs(other.maxX - band.maxX) < 6
            }
            if band.width > pageWidth * 0.7, label == nil, !stacked { continue }
            fields.append((.text, band, label ?? labelAbove(band, words: labels)))
        }
        for box in boxes(runs: runs, in: raster) {
            // Inside a word it is a letter's bowl, unless the word is a box.
            let inner = box.insetBy(dx: 1, dy: 1)
            if labels.contains(where: { $0.frame.intersects(inner) && !isBoxCharacter($0.text) }) { continue }
            let outside = labels.filter { !isBoxCharacter($0.text) }
            fields.append((.checkbox, box, labelRight(of: box, words: outside) ?? labelLeft(of: box, words: outside)))
        }
        let kept = fields.filter { visible.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            .sorted { abs($0.frame.minY - $1.frame.minY) > 4 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
        return kept.enumerated().map { DetectedFormField(id: $0.offset, kind: $0.element.kind, frame: $0.element.frame,
                                                          label: $0.element.label) }
    }

    /// A word that is a box drawn as text: "☐", as word processors write one.
    static func isBoxCharacter(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed.unicodeScalars.allSatisfy { ["\u{2610}", "\u{25A1}", "\u{25A2}", "\u{274F}", "\u{2751}"].contains($0) }
    }

    // MARK: Lines

    /// A run of dark pixels along one row, allowing one-pixel breaks.
    struct Run: Hashable { var y: Int; var x0: Int; var x1: Int; var length: Int { x1 - x0 } }

    static func horizontalRuns(in raster: Raster, shortest: Int) -> [Run] {
        var runs: [Run] = []
        for y in 0..<raster.height {
            var x = 0
            while x < raster.width {
                guard raster.isDark(x, y) else { x += 1; continue }
                let start = x
                var end = x
                var gap = 0
                while end < raster.width {
                    if raster.isDark(end, y) { gap = 0 } else {
                        gap += 1
                        if gap > 2 { break }
                    }
                    end += 1
                }
                let stop = end - gap
                if stop - start >= shortest { runs.append(Run(y: y, x0: start, x1: stop)) }
                x = max(end, start + 1)
            }
        }
        return runs
    }

    /// A drawn line: runs on neighbouring rows over the same stretch.
    struct Rule: Hashable { var top: Int; var bottom: Int; var x0: Int; var x1: Int; var length: Int { x1 - x0 } }

    static func merge(_ runs: [Run], maxThickness: Int) -> [Rule] {
        var open: [Rule] = []
        var done: [Rule] = []
        for run in runs.sorted(by: { ($0.y, $0.x0) < ($1.y, $1.x0) }) {
            if let index = open.firstIndex(where: { rule in
                rule.bottom == run.y - 1 && overlap(rule.x0, rule.x1, run.x0, run.x1) > 0.8 * Double(max(rule.length, run.length))
            }) {
                open[index].bottom = run.y
                open[index].x0 = min(open[index].x0, run.x0)
                open[index].x1 = max(open[index].x1, run.x1)
            } else {
                open.append(Rule(top: run.y, bottom: run.y, x0: run.x0, x1: run.x1))
            }
            // Rules that can no longer grow are finished.
            let finished = open.filter { $0.bottom < run.y - 1 }
            done += finished
            open.removeAll { $0.bottom < run.y - 1 }
        }
        return (done + open).filter { $0.bottom - $0.top + 1 <= maxThickness }
    }

    private static func overlap(_ a0: Int, _ a1: Int, _ b0: Int, _ b1: Int) -> Double {
        Double(max(0, min(a1, b1) - max(a0, b0)))
    }

    /// The empty band above a line where words would be written, up to
    /// `tallestField`; nil when there is less than `roomToWrite` before ink.
    static func writingBand(above rule: Rule, in raster: Raster) -> CGRect? {
        let s = raster.pixelsPerPoint
        // The middle of the line: its ends may meet a box's sides.
        let inset = max(1, rule.length / 20)
        let x0 = rule.x0 + inset, x1 = rule.x1 - inset
        guard x1 > x0 else { return nil }
        let limit = Int((tallestField * s).rounded())
        var clear = 0
        var y = rule.top - 1
        while y >= 0, clear < limit {
            var dark = 0
            for x in x0..<x1 where raster.isDark(x, y) { dark += 1 }
            if Double(dark) > Double(x1 - x0) * 0.03 { break }
            clear += 1
            y -= 1
        }
        guard CGFloat(clear) / s >= roomToWrite else { return nil }
        let bottom = CGFloat(rule.top) / s
        let height = CGFloat(clear) / s
        return CGRect(x: CGFloat(rule.x0) / s, y: bottom - height, width: CGFloat(rule.length) / s, height: height)
    }

    // MARK: Boxes

    /// Small empty squares: a short top edge with a matching bottom edge
    /// below it, dark sides between, and little ink inside.
    static func boxes(runs: [Run], in raster: Raster) -> [CGRect] {
        let s = raster.pixelsPerPoint
        let smallest = Int((smallestBox * s).rounded(.down)), largest = Int((largestBox * s).rounded(.up))
        let edges = runs.filter { $0.length >= smallest && $0.length <= largest }
        let byRow = Dictionary(grouping: edges, by: \.y)
        var found: [CGRect] = []
        var used = Set<Run>()
        for top in edges.sorted(by: { ($0.y, $0.x0) < ($1.y, $1.x0) }) where !used.contains(top) {
            let side = top.length
            let tolerance = max(2, side / 4)
            var match: Run?
            for y in (top.y + side - tolerance)...(top.y + side + tolerance) {
                if let candidate = byRow[y]?.first(where: { abs($0.x0 - top.x0) <= 2 && abs($0.x1 - top.x1) <= 2 }) {
                    match = candidate
                    break
                }
            }
            guard let bottom = match, bottom.y < raster.height else { continue }
            let height = bottom.y - top.y
            // Square, near enough: a box drawn for a tick is.
            guard height >= smallest, abs(height - side) <= max(2, side / 4) else { continue }
            func column(_ x: Int) -> Bool {
                let lit = (top.y...bottom.y).filter { y in (max(0, x - 1)...min(raster.width - 1, x + 1)).contains { raster.isDark($0, y) } }
                return Double(lit.count) >= Double(height + 1) * 0.85
            }
            guard column(top.x0), column(max(top.x0, top.x1 - 1)) else { continue }
            // Paper just outside the sides: a letter's bowl bulges past the
            // flat of its top, a box's sides do not.
            let middle = (top.y + height / 4)...(bottom.y - height / 4)
            func clearOutside(_ x: Int) -> Bool {
                guard x >= 0, x < raster.width else { return true }
                return Double(middle.filter { raster.isDark(x, $0) }.count) <= Double(middle.count) * 0.3
            }
            guard clearOutside(top.x0 - 3), clearOutside(top.x1 + 2) else { continue }
            let margin = max(2, side / 5)
            let inside = (top.y + margin)..<(bottom.y - margin + 1)
            let across = (top.x0 + margin)..<(top.x1 - margin + 1)
            guard !inside.isEmpty, !across.isEmpty else { continue }
            var dark = 0
            for y in inside { for x in across where raster.isDark(x, y) { dark += 1 } }
            guard Double(dark) <= Double(inside.count * across.count) * 0.2 else { continue }
            used.insert(top)
            used.insert(bottom)
            let square = CGRect(x: CGFloat(top.x0) / s, y: CGFloat(top.y) / s,
                                width: CGFloat(top.length) / s, height: CGFloat(height + 1) / s)
            // An edge more than a pixel thick offers each of its rows as a
            // top edge: the same square, found again.
            guard !found.contains(where: { $0.intersects(square) }) else { continue }
            found.append(square)
        }
        return found
    }

    // MARK: Labels

    /// The words just before a field on its line: "Name:" before a blank.
    static func labelLeft(of field: CGRect, words: [Word]) -> String? {
        let line = words.filter { word in
            word.frame.midX < field.minX && field.minX - word.frame.maxX < 160
                && word.frame.midY > field.minY - 4 && word.frame.midY < field.maxY + 6
        }.sorted { $0.frame.maxX > $1.frame.maxX }
        guard let nearest = line.first, field.minX - nearest.frame.maxX < 40 else { return nil }
        var chain = [nearest]
        for word in line.dropFirst() {
            guard let last = chain.last, last.frame.minX - word.frame.maxX < 12, chain.count < 5 else { break }
            chain.append(word)
        }
        return cleaned(chain.reversed().map(\.text).joined(separator: " "))
    }

    /// The words just after a box on its line: "☐ Yes".
    static func labelRight(of field: CGRect, words: [Word]) -> String? {
        let line = words.filter { word in
            word.frame.minX >= field.maxX - 1 && word.frame.minX - field.maxX < 40
                && word.frame.midY > field.minY - 4 && word.frame.midY < field.maxY + 4
        }.sorted { $0.frame.minX < $1.frame.minX }
        guard let nearest = line.first else { return nil }
        var chain = [nearest]
        for word in line.dropFirst() {
            guard let last = chain.last, word.frame.minX - last.frame.maxX < 12, chain.count < 5 else { break }
            chain.append(word)
        }
        return cleaned(chain.map(\.text).joined(separator: " "))
    }

    /// A heading just above a blank that has nothing before it.
    static func labelAbove(_ field: CGRect, words: [Word]) -> String? {
        let above = words.filter { word in
            word.frame.maxY <= field.minY + 2 && field.minY - word.frame.maxY < 16
                && word.frame.maxX > field.minX && word.frame.minX < field.maxX
        }.sorted { ($0.frame.minY, $0.frame.minX) > ($1.frame.minY, $1.frame.minX) }
        guard let lowest = above.first else { return nil }
        let line = above.filter { abs($0.frame.midY - lowest.frame.midY) < 3 }.sorted { $0.frame.minX < $1.frame.minX }
        return cleaned(line.prefix(5).map(\.text).joined(separator: " "))
    }

    private static func cleaned(_ text: String) -> String? {
        var label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = label.last, last == ":" || last == "_" || last == "." || last == "*" { label.removeLast() }
        label = label.trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? nil : label
    }
}
