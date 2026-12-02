import CoreGraphics
import Foundation

/// What a measurement measures.
public enum MeasureKind: String, Codable, CaseIterable, Sendable {
    /// Between two points.
    case distance
    /// Along a path of points, left open.
    case perimeter
    /// Inside a closed outline of points.
    case area
}

/// A unit a measurement is read in, on paper or in reality.
public enum MeasureUnit: String, Codable, CaseIterable, Sendable {
    case millimetres, centimetres, metres, kilometres, inches, feet, yards, miles

    /// The units a length on paper is given in.
    public static let paper: [MeasureUnit] = [.millimetres, .centimetres, .inches]
    public static let metric: [MeasureUnit] = [.millimetres, .centimetres, .metres, .kilometres]
    public static let imperial: [MeasureUnit] = [.inches, .feet, .yards, .miles]

    public var isMetric: Bool { Self.metric.contains(self) }

    /// PDF points (1/72 in) in one of this unit.
    public var points: Double {
        switch self {
        case .millimetres: 72 / 25.4
        case .centimetres: 72 / 2.54
        case .metres: 72 / 0.0254
        case .kilometres: 72 / 0.0000254
        case .inches: 72
        case .feet: 72 * 12
        case .yards: 72 * 36
        case .miles: 72 * 63_360
        }
    }

    var length: UnitLength {
        switch self {
        case .millimetres: .millimeters
        case .centimetres: .centimeters
        case .metres: .meters
        case .kilometres: .kilometers
        case .inches: .inches
        case .feet: .feet
        case .yards: .yards
        case .miles: .miles
        }
    }

    var area: UnitArea {
        switch self {
        case .millimetres: .squareMillimeters
        case .centimetres: .squareCentimeters
        case .metres: .squareMeters
        case .kilometres: .squareKilometers
        case .inches: .squareInches
        case .feet: .squareFeet
        case .yards: .squareYards
        case .miles: .squareMiles
        }
    }
}

/// A drawing's scale: `paperLength` of `paperUnit` on the page stands for
/// `realLength` of `realUnit` in reality — "1 in = 10 ft".
public struct MeasureScale: Codable, Hashable, Sendable {
    public var paperLength: Double
    public var paperUnit: MeasureUnit
    public var realLength: Double
    public var realUnit: MeasureUnit

    public init(paperLength: Double, paperUnit: MeasureUnit, realLength: Double, realUnit: MeasureUnit) {
        self.paperLength = paperLength
        self.paperUnit = paperUnit
        self.realLength = realLength
        self.realUnit = realUnit
    }

    /// The paper itself: an inch is an inch, or a centimetre a centimetre.
    public static func actualSize(metric: Bool) -> MeasureScale {
        metric ? MeasureScale(paperLength: 1, paperUnit: .centimetres, realLength: 1, realUnit: .centimetres)
               : MeasureScale(paperLength: 1, paperUnit: .inches, realLength: 1, realUnit: .inches)
    }

    public var isValid: Bool {
        paperLength.isFinite && realLength.isFinite && paperLength > 0 && realLength > 0
    }

    /// Real units in `points` measured on the page.
    public func realLength(ofPoints points: Double) -> Double {
        points / paperUnit.points * (realLength / paperLength)
    }

    /// Real square units in `squarePoints` measured on the page.
    public func realArea(ofSquarePoints squarePoints: Double) -> Double {
        let ratio = realLength / paperLength
        return squarePoints / (paperUnit.points * paperUnit.points) * ratio * ratio
    }
}

/// The arithmetic and the marks of measuring on a page. Points are in source
/// space, where lengths are the paper's own: a crop or a quarter turn moves
/// the page, it does not stretch it.
public enum Measure {
    /// The length of the path through `points`, back to the first when `closed`.
    public static func length(_ points: [CGPoint], closed: Bool) -> Double {
        guard points.count > 1 else { return 0 }
        var total = zip(points, points.dropFirst()).reduce(0.0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        if closed, let first = points.first, let last = points.last { total += hypot(first.x - last.x, first.y - last.y) }
        return total
    }

    /// The area inside the outline through `points` (the shoelace formula),
    /// whichever way round they were tapped.
    public static func area(_ points: [CGPoint]) -> Double {
        guard points.count > 2 else { return 0 }
        var twice = 0.0
        for (a, b) in zip(points, points.dropFirst() + [points[0]]) { twice += a.x * b.y - b.x * a.y }
        return abs(twice) / 2
    }

    /// `value` in `unit` (squared when `isArea`), the way `locale` writes it:
    /// its decimal sign, its unit symbol, at most two decimals.
    public static func label(_ value: Double, unit: MeasureUnit, isArea: Bool, locale: Locale = .current) -> String {
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        formatter.unitStyle = .medium
        formatter.numberFormatter.locale = locale
        formatter.numberFormatter.maximumFractionDigits = 2
        formatter.numberFormatter.minimumFractionDigits = 0
        if isArea {
            let measurement: Measurement<Unit> = Measurement(value: value, unit: unit.area)
            return formatter.string(from: measurement)
        }
        let measurement: Measurement<Unit> = Measurement(value: value, unit: unit.length)
        return formatter.string(from: measurement)
    }

    /// The marks a measurement is saved as: its line or outline, ticks at a
    /// distance's ends, and a text box holding `label` — above a distance's
    /// middle, or at the middle of a path or an outline.
    public static func marks(kind: MeasureKind, points: [CGPoint], label: String, color: RGBAColor,
                             width: Double = 1.5, fontSize: Double = 11) -> (strokes: [InkStroke], label: TextBox) {
        func stroke(_ path: [CGPoint]) -> InkStroke {
            InkStroke(tool: .pen, color: color, width: width, points: path.map { InkPoint(x: $0.x, y: $0.y) })
        }
        var strokes: [InkStroke] = []
        var anchor = points.first ?? .zero
        let textSize = CGSize(width: max(24, Double(label.count) * fontSize * 0.62 + 8), height: fontSize * 1.6)
        var frame: CGRect
        switch kind {
        case .distance:
            let a = points.first ?? .zero, b = points.count > 1 ? points[1] : a
            strokes.append(stroke([a, b]))
            let length = max(hypot(b.x - a.x, b.y - a.y), 0.0001)
            let tick = 5.0
            let nx = -(b.y - a.y) / length * tick, ny = (b.x - a.x) / length * tick
            for end in [a, b] {
                strokes.append(stroke([CGPoint(x: end.x + nx, y: end.y + ny), CGPoint(x: end.x - nx, y: end.y - ny)]))
            }
            anchor = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            frame = CGRect(x: anchor.x - textSize.width / 2, y: anchor.y - textSize.height - 3,
                           width: textSize.width, height: textSize.height)
        case .perimeter:
            strokes.append(stroke(points))
            anchor = centre(of: points)
            frame = CGRect(x: anchor.x - textSize.width / 2, y: anchor.y - textSize.height / 2,
                           width: textSize.width, height: textSize.height)
        case .area:
            strokes.append(stroke(points + (points.first.map { [$0] } ?? [])))
            anchor = centre(of: points)
            frame = CGRect(x: anchor.x - textSize.width / 2, y: anchor.y - textSize.height / 2,
                           width: textSize.width, height: textSize.height)
        }
        return (strokes, TextBox(frame: frame, text: label, fontSize: fontSize, color: color, alignment: .center,
                                 isBold: true))
    }

    /// The middle of `points`' bounding box.
    private static func centre(of points: [CGPoint]) -> CGPoint {
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        return box.isNull ? .zero : CGPoint(x: box.midX, y: box.midY)
    }
}
