import CoreGraphics
import Testing
@testable import PaperNestCore

/// Where each paper's lines and headings go.
@Suite struct PageTemplateLayoutTests {
    private let a4 = CGSize(width: 595.28, height: 841.89)

    /// Lined paper keeps exactly the rules it always had: every 24 points
    /// from 72 down, edge to edge. Existing notebooks, their exports and
    /// their redactions must draw the same.
    @Test func linedPaperIsUnchanged() {
        let layout = PageTemplateLayout.layout(for: .lined, size: a4)
        #expect(layout.segments.count == 33)
        #expect(layout.segments.first == .init(CGPoint(x: 0, y: 72), CGPoint(x: a4.width, y: 72)))
        #expect(layout.segments.last == .init(CGPoint(x: 0, y: 840), CGPoint(x: a4.width, y: 840)))
        #expect(layout.segments.allSatisfy { $0.from.y == $0.to.y })
        #expect(layout.dots.isEmpty && layout.boxes.isEmpty && layout.headings.isEmpty)
    }

    /// Grid paper too: every 18 points across and down, edge to edge.
    @Test func gridPaperIsUnchanged() {
        let layout = PageTemplateLayout.layout(for: .grid, size: a4)
        let rows = layout.segments.filter { $0.from.y == $0.to.y }
        let columns = layout.segments.filter { $0.from.x == $0.to.x }
        #expect(rows.count == 46 && columns.count == 33)
        #expect(rows.first?.from.y == 18 && rows.last?.from.y == 828)
        #expect(columns.first?.from.x == 18 && columns.last?.from.x == 594)
        #expect(rows.allSatisfy { $0.from.x == 0 && $0.to.x == a4.width })
    }

    @Test func blankPaperHasNothing() {
        #expect(PageTemplateLayout.layout(for: .blank, size: a4).isEmpty)
    }

    @Test func dottedPaperIsADotAtEveryGridCrossing() {
        let layout = PageTemplateLayout.layout(for: .dotted, size: a4)
        #expect(layout.dots.count == 33 * 46)
        #expect(layout.segments.isEmpty)
    }

    /// Every paper but blank prints something, and all of it is on the page.
    @Test(arguments: PageTemplate.allCases)
    func everyPaperStaysOnThePage(_ template: PageTemplate) {
        let layout = PageTemplateLayout.layout(for: template, size: a4)
        #expect(layout.isEmpty == (template == .blank))
        // A rule may end on the page's edge, which `contains` leaves out.
        let page = CGRect(origin: .zero, size: a4).insetBy(dx: -0.01, dy: -0.01)
        for segment in layout.segments {
            #expect(page.contains(segment.from) && page.contains(segment.to), "\(template): \(segment)")
        }
        #expect(layout.dots.allSatisfy { page.contains($0) })
        #expect(layout.boxes.allSatisfy { page.contains($0) })
        #expect(layout.headings.allSatisfy { page.contains($0.frame) })
    }

    @Test func aMeetingPageHasItsHeadingsInOrderAndApart() {
        let headings = PageTemplateLayout.layout(for: .meeting, size: a4).headings
        #expect(headings.map(\.role) == [.meetingTitle, .date, .attendees, .notes, .actionItems])
        #expect(headings[0].isBold && headings[0].fontSize > headings[1].fontSize, "the title is the largest")
        for (i, a) in headings.enumerated() {
            for b in headings[(i + 1)...] { #expect(!a.frame.intersects(b.frame), "\(a.role) overlaps \(b.role)") }
        }
    }

    @Test func aPlannerHasAWeekOfDaysAndNotes() {
        let layout = PageTemplateLayout.layout(for: .planner, size: a4)
        #expect(layout.headings.map(\.role) == [.weekOf] + (0..<7).map { .day($0) } + [.plannerNotes])
        #expect(layout.boxes.count == 8)
        for (i, a) in layout.boxes.enumerated() {
            for b in layout.boxes[(i + 1)...] { #expect(!a.intersects(b)) }
        }
        // Each day's heading is inside its own box.
        for (index, heading) in layout.headings.dropFirst().enumerated() {
            #expect(layout.boxes[index].contains(heading.frame))
        }
    }

    /// Papers without words have no headings: nothing to translate.
    @Test(arguments: [PageTemplate.blank, .lined, .grid, .dotted, .cornell, .checklist, .form,
                      .margin, .dashedGrid, .engineering, .isometric, .music, .storyboard])
    func papersWithoutWordsHaveNoHeadings(_ template: PageTemplate) {
        #expect(PageTemplateLayout.layout(for: template, size: a4).headings.isEmpty)
    }

    @Test func aChecklistRowIsABoxAndARule() {
        let layout = PageTemplateLayout.layout(for: .checklist, size: a4)
        #expect(!layout.boxes.isEmpty)
        #expect(layout.segments.count == layout.boxes.count + 1, "a title rule, and one rule per box")
    }

    @Test func aTinyPageGetsNothingRatherThanLinesOffIt() {
        #expect(PageTemplateLayout.layout(for: .meeting, size: CGSize(width: 50, height: 50)).isEmpty)
    }

    // MARK: - The papers of 2026-12-01

    /// The first nine papers draw as they always did: no fills, accents,
    /// dashes or rounded corners.
    @Test(arguments: [PageTemplate.blank, .lined, .grid, .dotted, .cornell, .checklist, .meeting, .planner, .form])
    func theFirstPapersHaveNoneOfTheNewTouches(_ template: PageTemplate) {
        let layout = PageTemplateLayout.layout(for: template, size: a4)
        #expect(layout.fills.isEmpty && layout.accentSegments.isEmpty && layout.dash == nil && layout.cornerRadius == 0)
    }

    @Test func everyPaperIsInOneGroupAndThePickersShowThemAll() {
        #expect(Set(PageTemplate.pickerOrder) == Set(PageTemplate.allCases))
        #expect(PageTemplate.pickerOrder.count == PageTemplate.allCases.count, "none twice")
        #expect(PageTemplate.papers(in: .paper).first == .blank)
        #expect(PageTemplate.papers(in: .creative) == [.music, .storyboard])
    }

    /// Lined paper's rules, and a margin line 72 points in, drawn as a margin.
    @Test func linedWithMarginIsLinedPaperAndAMarginLine() {
        let layout = PageTemplateLayout.layout(for: .margin, size: a4)
        #expect(layout.segments == PageTemplateLayout.layout(for: .lined, size: a4).segments)
        #expect(layout.accentSegments == [.init(CGPoint(x: 72, y: 0), CGPoint(x: 72, y: a4.height))])
        #expect(layout.accent == .margin)
    }

    /// Magic UI's dashed grid: a 20-point square, dashed 4 on, 2 off.
    @Test func aDashedGridIsDashed() {
        let layout = PageTemplateLayout.layout(for: .dashedGrid, size: a4)
        #expect(layout.dash == [4, 2])
        let rows = layout.segments.filter { $0.from.y == $0.to.y }.map(\.from.y)
        #expect(rows.first == 20 && zip(rows, rows.dropFirst()).allSatisfy { abs($1 - $0 - 20) < 0.001 })
    }

    /// Five squares to the inch, every fifth line an accent.
    @Test func engineeringPaperHasAStrongerLineEveryInch() {
        let layout = PageTemplateLayout.layout(for: .engineering, size: a4)
        let cell = PageTemplateLayout.engineeringCell
        #expect(abs(cell - 14.4) < 0.0001)
        for line in layout.accentSegments {
            let position = line.from.y == line.to.y ? line.from.y : line.from.x
            #expect(abs(position.truncatingRemainder(dividingBy: 72)) < 0.001 || abs(position.truncatingRemainder(dividingBy: 72) - 72) < 0.001,
                    "\(position) is not on an inch")
        }
        #expect(layout.accentSegments.count == 11 + 8, "eleven inch rows and eight inch columns on A4")
        #expect(layout.segments.count == (58 - 11) + (41 - 8))
    }

    /// Dots on a triangular lattice: every other row half a step along.
    @Test func isometricDotsAlternateByHalfAStep() {
        let dots = PageTemplateLayout.layout(for: .isometric, size: a4).dots
        let rows = Dictionary(grouping: dots, by: { ($0.y * 1000).rounded() })
        let tops = rows.keys.sorted()
        #expect(tops.count > 40)
        let first = rows[tops[0]]!.map(\.x).min()!, second = rows[tops[1]]!.map(\.x).min()!
        #expect(abs(second - first - 9) < 0.001)
        #expect(abs((tops[1] - tops[0]) / 1000 - 18 * sqrt(3) / 2) < 0.01)
    }

    @Test func musicPaperIsStavesOfFiveLines() {
        let rules = PageTemplateLayout.layout(for: .music, size: a4).segments.map(\.from.y)
        #expect(rules.count == 55, "eleven staves on A4")
        for staff in stride(from: 0, to: rules.count, by: 5) {
            let lines = Array(rules[staff..<staff + 5])
            #expect(zip(lines, lines.dropFirst()).allSatisfy { $1 - $0 == 7 })
        }
    }

    /// The date in a tinted band; the hours from 7 to 21 down the left; three
    /// priorities to tick and notes on the right.
    @Test func aDailyPlannerHasItsDateHoursPrioritiesAndNotes() {
        let layout = PageTemplateLayout.layout(for: .daily, size: a4)
        #expect(layout.headings.map(\.role) == [.date, .schedule] + (7...21).map { .hour($0) } + [.priorities, .notes])
        #expect(layout.boxes.count == 3 && layout.fills.count == 1 && layout.cornerRadius > 0)
    }

    /// The month, the seven days over six weeks of boxes, and notes.
    @Test func aMonthlyCalendarHasSixWeeksOfDays() {
        let layout = PageTemplateLayout.layout(for: .monthly, size: a4)
        #expect(layout.headings.map(\.role) == [.month] + (0..<7).map { .day($0) } + [.notes])
        #expect(layout.boxes.count == 42)
        let dayHeadings = layout.headings.filter { if case .day = $0.role { true } else { false } }
        for (heading, box) in zip(dayHeadings, layout.boxes.prefix(7)) {
            #expect(heading.frame.minX >= box.minX && heading.frame.maxX <= box.maxX, "a day's name over its column")
        }
    }

    @Test func aProjectPlanIsATableWithABoxToTickOnEveryRow() {
        let layout = PageTemplateLayout.layout(for: .projectPlan, size: a4)
        #expect(layout.headings.map(\.role) == [.project, .task, .owner, .due, .done])
        let rows = layout.segments.filter { $0.from.y == $0.to.y && $0.from.y > 100 }
        #expect(layout.boxes.count == rows.count && rows.count >= 20)
        #expect(layout.fills.count == 1, "the table's header is tinted")
    }

    @Test func aStoryboardIsSixWidescreenFrames() {
        let layout = PageTemplateLayout.layout(for: .storyboard, size: a4)
        #expect(layout.boxes.count == 6)
        #expect(layout.boxes.allSatisfy { abs($0.width / $0.height - 16.0 / 9) < 0.02 })
    }
}
