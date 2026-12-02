import CoreGraphics
import Foundation
import Testing
@testable import PaperTackCore

/// Measuring on a page: lengths and areas in points, a scale turning them
/// into real units, labels in the reader's language, and the marks a
/// measurement is saved as.
@Suite struct MeasureTests {
    @Test func lengthsPerimetersAndAreas() {
        let line = [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 40)]
        #expect(Measure.length(line, closed: false) == 50)
        let square = [CGPoint(x: 0, y: 0), CGPoint(x: 72, y: 0), CGPoint(x: 72, y: 72), CGPoint(x: 0, y: 72)]
        #expect(Measure.length(square, closed: true) == 288)
        #expect(Measure.length(square, closed: false) == 216)
        #expect(Measure.area(square) == 72 * 72)
        #expect(Measure.area(square.reversed()) == 72 * 72, "the order the corners were tapped in does not matter")
        #expect(Measure.area(Array(square.prefix(2))) == 0)
    }

    @Test func actualSizeMeasuresThePaper() {
        let inches = MeasureScale.actualSize(metric: false)
        #expect(abs(inches.realLength(ofPoints: 72) - 1) < 1e-9, "72 points is an inch")
        let centimetres = MeasureScale.actualSize(metric: true)
        #expect(abs(centimetres.realLength(ofPoints: 72) - 2.54) < 1e-9)
        #expect(abs(inches.realArea(ofSquarePoints: 72 * 72) - 1) < 1e-9)
    }

    @Test func aDrawingsScaleTurnsPaperIntoTheRealThing() {
        // 1 in on paper = 10 ft in the building.
        let plan = MeasureScale(paperLength: 1, paperUnit: .inches, realLength: 10, realUnit: .feet)
        #expect(plan.isValid)
        #expect(abs(plan.realLength(ofPoints: 72 * 2.5) - 25) < 1e-9)
        // A 1 in × 1.5 in room on paper is 10 ft × 15 ft.
        #expect(abs(plan.realArea(ofSquarePoints: 72 * (72 * 1.5)) - 150) < 1e-9)
        // 1 cm = 2 m.
        let site = MeasureScale(paperLength: 1, paperUnit: .centimetres, realLength: 2, realUnit: .metres)
        #expect(abs(site.realLength(ofPoints: 72 / 2.54 * 3) - 6) < 1e-9)
        #expect(!MeasureScale(paperLength: 0, paperUnit: .inches, realLength: 10, realUnit: .feet).isValid)
        #expect(!MeasureScale(paperLength: 1, paperUnit: .inches, realLength: .nan, realUnit: .feet).isValid)
    }

    @Test func labelsFollowTheReadersLanguage() {
        let english = Measure.label(12.5, unit: .feet, isArea: false, locale: Locale(identifier: "en_US"))
        #expect(english.contains("12.5") && english.contains("ft"), "\(english)")
        let french = Measure.label(12.5, unit: .metres, isArea: false, locale: Locale(identifier: "fr_FR"))
        #expect(french.contains("12,5") && french.contains("m"), "\(french)")
        let area = Measure.label(150, unit: .feet, isArea: true, locale: Locale(identifier: "en_US"))
        #expect(area.contains("150") && (area.contains("ft²") || area.contains("ft2") || area.contains("sq")), "\(area)")
        let rounded = Measure.label(3.14159, unit: .metres, isArea: false, locale: Locale(identifier: "en_US"))
        #expect(rounded.contains("3.14") && !rounded.contains("3.141"), "\(rounded)")
    }

    @Test func aDistanceIsALineWithTicksAndItsLabelBesideIt() {
        let marks = Measure.marks(kind: .distance, points: [CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 300)],
                                  label: "25 ft", color: .black)
        #expect(marks.strokes.count == 3, "the line and a tick at each end")
        #expect(marks.strokes[0].points.map(\.x) == [100, 300])
        // Ticks stand across the line at its ends.
        #expect(marks.strokes[1].points.allSatisfy { $0.x == 100 } && marks.strokes[2].points.allSatisfy { $0.x == 300 })
        #expect(marks.label.text == "25 ft")
        #expect(abs(marks.label.frame.midX - 200) < 1, "the label is at the middle")
        #expect(marks.label.frame.maxY <= 300, "the label sits above the line")
    }

    @Test func anAreaIsAClosedOutlineWithItsLabelInside() {
        let corners = [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 250), CGPoint(x: 100, y: 250)]
        let marks = Measure.marks(kind: .area, points: corners, label: "150 ft²", color: .black)
        #expect(marks.strokes.count == 1)
        #expect(marks.strokes[0].points.first == marks.strokes[0].points.last, "the outline closes")
        #expect(marks.strokes[0].points.count == 5)
        #expect(abs(marks.label.frame.midX - 200) < 1 && abs(marks.label.frame.midY - 175) < 1)
        let path = Measure.marks(kind: .perimeter, points: Array(corners.prefix(3)), label: "350 ft", color: .black)
        #expect(path.strokes.count == 1 && path.strokes[0].points.count == 3, "a perimeter path stays open")
    }
}
