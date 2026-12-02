import CoreGraphics
import Foundation

/// Where a paper's printed lines go: rules, dots, boxes, and the places its
/// headings are written. In the page's source space (points, top-left
/// origin, y down), for any page size; notebook pages are A4.
///
/// The one source of a paper's geometry: the renderer draws these lines on
/// screen and into every export, and a new page's headings are placed in
/// these frames. Lined and grid paper keep exactly the lines they always had,
/// so existing notebooks, their exports and their redactions draw the same.
///
/// **Headings are not drawn here.** They are words, so they are written onto
/// a new page as ordinary text boxes in the reader's language (see
/// `Heading`), which can be edited, moved or deleted like anything typed.
public struct PageTemplateLayout: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        public var from: CGPoint
        public var to: CGPoint

        public init(_ from: CGPoint, _ to: CGPoint) {
            self.from = from
            self.to = to
        }
    }

    /// What a heading says, so the caller can write it in the reader's language.
    public enum HeadingRole: Hashable, Sendable {
        case meetingTitle, date, attendees, notes, actionItems
        case weekOf
        /// The day in that position of the week (0 is the week's first day,
        /// which depends on the reader's calendar).
        case day(Int)
        case plannerNotes
        /// A daily page's column of times, and its priorities.
        case schedule, priorities
        /// An hour of the day (0–23), written as the reader's clock writes it.
        case hour(Int)
        /// A monthly page's title.
        case month
        /// A project plan's title and its table's columns.
        case project, task, owner, due, done
    }

    public struct Heading: Equatable, Sendable {
        public var role: HeadingRole
        public var frame: CGRect
        public var fontSize: Double
        public var isBold: Bool
    }

    public var segments: [Segment] = []
    public var dots: [CGPoint] = []
    /// Outlined rectangles: checkboxes, a planner's days.
    public var boxes: [CGRect] = []
    public var headings: [Heading] = []
    /// Ruled more strongly than `segments`: a margin line, an engineering
    /// grid's every fifth line.
    public var accentSegments: [Segment] = []
    /// The dash of `segments`, in points; nil is solid.
    public var dash: [CGFloat]?
    /// How round the corners of `boxes` and `fills` are, at most a quarter
    /// of their shorter side; 0 is square, as the first papers draw them.
    public var cornerRadius: CGFloat = 0
    /// Areas tinted very lightly in the rules' colour: a header band, a
    /// calendar's row of weekdays, a table's header.
    public var fills: [CGRect] = []
    /// What `accentSegments` are, which says how they are drawn.
    public var accent: Accent = .strongerRule

    public enum Accent: Sendable {
        /// The rules' colour, deeper and a little heavier.
        case strongerRule
        /// A notebook's margin line, in a soft rose.
        case margin
    }

    public static let margin: CGFloat = 40
    public static let dotRadius: CGFloat = 0.9
    /// Grey, like printed labels: a heading is a guide, not the page's text.
    public static let headingGray = 0.45

    public var isEmpty: Bool { segments.isEmpty && dots.isEmpty && boxes.isEmpty && accentSegments.isEmpty && fills.isEmpty }

    /// The rule spacing of engineering paper: five squares to the inch, a
    /// stronger line every inch.
    public static let engineeringCell: CGFloat = 72.0 / 5

    public static func layout(for template: PageTemplate, size: CGSize) -> PageTemplateLayout {
        var layout = PageTemplateLayout()
        let w = size.width, h = size.height, m = margin
        guard w > 2 * m, h > 2 * m else { return layout }
        func rule(_ y: CGFloat, _ x0: CGFloat = 0, _ x1: CGFloat? = nil) {
            layout.segments.append(Segment(CGPoint(x: x0, y: y), CGPoint(x: x1 ?? w, y: y)))
        }
        func heading(_ role: HeadingRole, _ frame: CGRect, size: Double = 10, bold: Bool = false) {
            layout.headings.append(Heading(role: role, frame: frame, fontSize: size, isBold: bold))
        }
        func checkRow(_ y: CGFloat, box side: CGFloat) {
            layout.boxes.append(CGRect(x: m, y: y - side, width: side, height: side))
            rule(y, m + side + 8, w - m)
        }

        switch template {
        case .blank:
            break
        case .lined:
            for y in stride(from: CGFloat(72), to: h, by: 24) { rule(y) }
        case .grid:
            for y in stride(from: CGFloat(18), to: h, by: 18) { rule(y) }
            for x in stride(from: CGFloat(18), to: w, by: 18) {
                layout.segments.append(Segment(CGPoint(x: x, y: 0), CGPoint(x: x, y: h)))
            }
        case .dotted:
            for y in stride(from: CGFloat(18), to: h, by: 18) {
                for x in stride(from: CGFloat(18), to: w, by: 18) { layout.dots.append(CGPoint(x: x, y: y)) }
            }
        case .cornell:
            // A title band, a cue column of about 30%, and a summary across
            // the last fifth, ruled throughout.
            let cue = (w * 0.3).rounded(), summary = (h * 0.8).rounded()
            rule(96)
            layout.segments.append(Segment(CGPoint(x: cue, y: 96), CGPoint(x: cue, y: summary)))
            for y in stride(from: CGFloat(120), to: summary - 4, by: 24) { rule(y) }
            rule(summary)
            for y in stride(from: summary + 24, to: h - 20, by: 24) { rule(y) }
        case .checklist:
            rule(72, m, w - m)
            for y in stride(from: CGFloat(112), through: h - 40, by: 30) { checkRow(y, box: 12) }
        case .meeting:
            heading(.meetingTitle, CGRect(x: m, y: 34, width: w - 2 * m, height: 18), size: 13, bold: true)
            rule(76, m, w - m)
            let split = m + 170
            heading(.date, CGRect(x: m, y: 88, width: 150, height: 14))
            heading(.attendees, CGRect(x: split, y: 88, width: w - m - split, height: 14))
            rule(118, m, m + 150)
            rule(118, split, w - m)
            let actions = h - 230
            heading(.notes, CGRect(x: m, y: 134, width: w - 2 * m, height: 14))
            for y in stride(from: CGFloat(172), to: actions - 8, by: 24) { rule(y, m, w - m) }
            heading(.actionItems, CGRect(x: m, y: actions, width: w - 2 * m, height: 14))
            for y in stride(from: actions + 36, through: h - 30, by: 28) { checkRow(y, box: 11) }
        case .planner:
            heading(.weekOf, CGRect(x: m, y: 34, width: w - 2 * m, height: 14))
            rule(66, m, w - m)
            // Two columns of four: the seven days in reading order, then notes.
            let top: CGFloat = 84, bottom = h - 36, gap: CGFloat = 10
            let cellWidth = (w - 2 * m - gap) / 2, cellHeight = (bottom - top - 3 * gap) / 4
            for index in 0..<8 {
                let cell = CGRect(x: m + CGFloat(index % 2) * (cellWidth + gap),
                                  y: top + CGFloat(index / 2) * (cellHeight + gap),
                                  width: cellWidth, height: cellHeight)
                layout.boxes.append(cell)
                heading(index < 7 ? .day(index) : .plannerNotes,
                        CGRect(x: cell.minX + 8, y: cell.minY + 6, width: cell.width - 16, height: 14), bold: true)
                for y in stride(from: cell.minY + 42, to: cell.maxY - 8, by: 22) { rule(y, cell.minX + 8, cell.maxX - 8) }
            }
        case .form:
            // A title, then rows of a short label rule and a long answer rule.
            rule(72, m, w - m)
            for y in stride(from: CGFloat(120), through: h - 60, by: 40) {
                rule(y, m, m + 150)
                rule(y, m + 166, w - m)
            }
        case .margin:
            // Lined paper with a margin line down the left.
            for y in stride(from: CGFloat(72), to: h, by: 24) { rule(y) }
            layout.accent = .margin
            layout.accentSegments.append(Segment(CGPoint(x: 72, y: 0), CGPoint(x: 72, y: h)))
        case .dashedGrid:
            layout.dash = [4, 2]
            for y in stride(from: CGFloat(20), to: h, by: 20) { rule(y) }
            for x in stride(from: CGFloat(20), to: w, by: 20) {
                layout.segments.append(Segment(CGPoint(x: x, y: 0), CGPoint(x: x, y: h)))
            }
        case .engineering:
            let cell = engineeringCell
            for index in 1..<Int((h / cell).rounded(.up)) {
                let y = CGFloat(index) * cell
                guard y < h else { break }
                let line = Segment(CGPoint(x: 0, y: y), CGPoint(x: w, y: y))
                if index % 5 == 0 { layout.accentSegments.append(line) } else { layout.segments.append(line) }
            }
            for index in 1..<Int((w / cell).rounded(.up)) {
                let x = CGFloat(index) * cell
                guard x < w else { break }
                let line = Segment(CGPoint(x: x, y: 0), CGPoint(x: x, y: h))
                if index % 5 == 0 { layout.accentSegments.append(line) } else { layout.segments.append(line) }
            }
        case .isometric:
            // Dots on a triangular lattice, every other row half a step along.
            let step: CGFloat = 18, rise = step * sqrt(3) / 2
            var row = 0
            for y in stride(from: CGFloat(18), to: h - 4, by: rise) {
                let start: CGFloat = row % 2 == 0 ? 18 : 18 + step / 2
                for x in stride(from: start, to: w - 4, by: step) { layout.dots.append(CGPoint(x: x, y: y)) }
                row += 1
            }
        case .music:
            // Staves of five lines, 7 points apart, a staff every 64 points.
            for top in stride(from: CGFloat(72), through: h - 40 - 28, by: 64) {
                for line in 0..<5 { rule(top + CGFloat(line) * 7, m, w - m) }
            }
        case .daily:
            layout.cornerRadius = 6
            layout.fills.append(CGRect(x: m, y: 24, width: w - 2 * m, height: 36))
            heading(.date, CGRect(x: m + 10, y: 33, width: w - 2 * m - 20, height: 18), size: 13, bold: true)
            // The day's times on the left; priorities and notes on the right.
            let split = (m + (w - 2 * m) * 0.56).rounded(), right = split + 14
            heading(.schedule, CGRect(x: m, y: 76, width: split - m, height: 14), bold: true)
            let first: CGFloat = 100, hours = 15, slot = ((h - 40 - first) / CGFloat(hours)).rounded(.down)
            for index in 0...hours { rule(first + CGFloat(index) * slot, m, split) }
            for index in 0..<hours {
                heading(.hour(7 + index), CGRect(x: m, y: first + CGFloat(index) * slot + 4, width: 46, height: 12), size: 9)
            }
            heading(.priorities, CGRect(x: right, y: 76, width: w - m - right, height: 14), bold: true)
            for y in [CGFloat(122), 152, 182] {
                layout.boxes.append(CGRect(x: right, y: y - 11, width: 11, height: 11))
                rule(y, right + 19, w - m)
            }
            heading(.notes, CGRect(x: right, y: 212, width: w - m - right, height: 14), bold: true)
            for y in stride(from: CGFloat(250), through: h - 40, by: 24) { rule(y, right, w - m) }
        case .monthly:
            layout.cornerRadius = 6
            heading(.month, CGRect(x: m, y: 32, width: w - 2 * m, height: 18), size: 13, bold: true)
            let column = (w - 2 * m) / 7
            layout.fills.append(CGRect(x: m, y: 66, width: w - 2 * m, height: 24))
            for day in 0..<7 {
                heading(.day(day), CGRect(x: m + CGFloat(day) * column + 6, y: 71, width: column - 12, height: 14),
                        size: 9, bold: true)
            }
            // Six weeks of days, each a box a little apart from the next.
            let top: CGFloat = 96, bottom = h - 130, gap: CGFloat = 3
            let row = (bottom - top) / 6
            for week in 0..<6 {
                for day in 0..<7 {
                    layout.boxes.append(CGRect(x: m + CGFloat(day) * column + gap / 2, y: top + CGFloat(week) * row + gap / 2,
                                               width: column - gap, height: row - gap))
                }
            }
            heading(.notes, CGRect(x: m, y: bottom + 16, width: w - 2 * m, height: 14), bold: true)
            for y in stride(from: bottom + 52, through: h - 40, by: 24) { rule(y, m, w - m) }
        case .projectPlan:
            layout.cornerRadius = 6
            heading(.project, CGRect(x: m, y: 32, width: w - 2 * m, height: 18), size: 13, bold: true)
            rule(64, m, w - m)
            // A table: task, owner, date due, and a box to tick.
            let owner = m + 280, due = m + 380, done = m + 455, top: CGFloat = 84, header: CGFloat = 24
            layout.fills.append(CGRect(x: m, y: top, width: w - 2 * m, height: header))
            heading(.task, CGRect(x: m + 8, y: top + 5, width: owner - m - 16, height: 14), size: 9, bold: true)
            heading(.owner, CGRect(x: owner + 8, y: top + 5, width: due - owner - 16, height: 14), size: 9, bold: true)
            heading(.due, CGRect(x: due + 8, y: top + 5, width: done - due - 16, height: 14), size: 9, bold: true)
            heading(.done, CGRect(x: done + 8, y: top + 5, width: w - m - done - 16, height: 14), size: 9, bold: true)
            let rowHeight: CGFloat = 28
            var last = top + header
            for y in stride(from: top + header + rowHeight, through: h - 40, by: rowHeight) {
                rule(y, m, w - m)
                layout.boxes.append(CGRect(x: done + (w - m - done - 11) / 2, y: y - rowHeight / 2 - 5.5, width: 11, height: 11))
                last = y
            }
            for x in [owner, due, done] { layout.segments.append(Segment(CGPoint(x: x, y: top), CGPoint(x: x, y: last))) }
        case .storyboard:
            layout.cornerRadius = 6
            rule(56, m, w - m)
            // Six frames of 16:9, two by three, each with two lines beneath.
            let gap: CGFloat = 16, frameWidth = (w - 2 * m - gap) / 2, frameHeight = (frameWidth * 9 / 16).rounded()
            for index in 0..<6 {
                let x = m + CGFloat(index % 2) * (frameWidth + gap), y = 76 + CGFloat(index / 2) * (frameHeight + 92)
                layout.boxes.append(CGRect(x: x, y: y, width: frameWidth, height: frameHeight))
                rule(y + frameHeight + 30, x, x + frameWidth)
                rule(y + frameHeight + 54, x, x + frameWidth)
            }
        }
        return layout
    }
}
