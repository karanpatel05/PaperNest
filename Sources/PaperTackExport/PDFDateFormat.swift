import Foundation

/// A date pattern from a form's own formatting script, as Acrobat writes it:
/// `AFDate_FormatEx("mm/dd/yyyy")`. Day, month and year only — `d`, `dd`,
/// `m`, `mm`, `mmm`, `mmmm`, `yy`, `yyyy` — between literal characters. A
/// pattern with any other letter (hours, minutes, a weekday) is not taken:
/// such a field stays a plain text field.
///
/// Always the Gregorian calendar, whatever the device uses: the form's own
/// script would write a Gregorian year, and a Buddhist or Japanese calendar
/// would write another. Month names are English, as Acrobat's date scripts
/// write them (not checked against Acrobat here).
public struct PDFDateFormat: Hashable, Sendable {
    public let pattern: String
    private let parts: [Part]

    private enum Part: Hashable, Sendable {
        case literal(String)
        case day(width: Int)
        case month(width: Int)
        case year(width: Int)
    }

    public init?(_ pattern: String) {
        var parts: [Part] = []
        var characters = Array(pattern)[...]
        while let first = characters.first {
            let run = characters.prefix { $0 == first }.count
            if first.isLetter {
                switch (first, run) {
                case ("d", 1...2): parts.append(.day(width: run))
                case ("m", 1...4): parts.append(.month(width: run))
                case ("y", 2), ("y", 4): parts.append(.year(width: run))
                default: return nil
                }
                characters = characters.dropFirst(run)
            } else {
                if case .literal(let text)? = parts.last {
                    parts[parts.count - 1] = .literal(text + String(first))
                } else {
                    parts.append(.literal(String(first)))
                }
                characters = characters.dropFirst()
            }
        }
        // A date needs a day, a month and a year, once each.
        let days = parts.filter { if case .day = $0 { true } else { false } }.count
        let months = parts.filter { if case .month = $0 { true } else { false } }.count
        let years = parts.filter { if case .year = $0 { true } else { false } }.count
        guard days == 1, months == 1, years == 1 else { return nil }
        self.pattern = pattern
        self.parts = parts
    }

    /// The pattern of a form field's formatting script: the explicit
    /// `AFDate_FormatEx("…")`, and only a pattern this reads. The numbered
    /// `AFDate_Format(n)` is not taken: its table is not checked here.
    public init?(script: String) {
        guard let range = script.range(of: #"AFDate_FormatEx\s*\(\s*(["'])(.*?)\1\s*\)"#, options: .regularExpression)
        else { return nil }
        let call = String(script[range])
        guard let open = call.firstIndex(where: { $0 == "\"" || $0 == "'" }), let close = call.lastIndex(of: call[open]),
              open < close else { return nil }
        self.init(String(call[call.index(after: open)..<close]))
    }

    private static let monthNames = ["January", "February", "March", "April", "May", "June", "July",
                                     "August", "September", "October", "November", "December"]

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        return calendar
    }

    /// The date as the form writes it, on its day in `timeZone`.
    public func string(from date: Date, timeZone: TimeZone = .current) -> String {
        let c = Self.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        let day = c.day ?? 1, month = c.month ?? 1, year = c.year ?? 2000
        return parts.map { part in
            switch part {
            case .literal(let text): text
            case .day(let width): width == 2 ? String(format: "%02d", day) : String(day)
            case .month(let width):
                switch width {
                case 1: String(month)
                case 2: String(format: "%02d", month)
                case 3: String(Self.monthNames[month - 1].prefix(3))
                default: Self.monthNames[month - 1]
                }
            case .year(let width): width == 2 ? String(format: "%02d", year % 100) : String(format: "%04d", year)
            }
        }.joined()
    }

    /// The date a field's text names in this pattern, at noon on that day in
    /// `timeZone`; nil for text that does not fit it or is no real date
    /// (30 February). A two-digit year is 2000–2049 below 50, 1950–1999
    /// from 50.
    public func date(from text: String, timeZone: TimeZone = .current) -> Date? {
        var rest = Substring(text)
        var day: Int?, month: Int?, year: Int?
        func digits(_ maximum: Int, exactly: Bool) -> Int? {
            let run = rest.prefix { $0.isASCII && $0.isNumber }.prefix(maximum)
            guard !run.isEmpty, !exactly || run.count == maximum else { return nil }
            rest = rest.dropFirst(run.count)
            return Int(run)
        }
        for part in parts {
            switch part {
            case .literal(let literal):
                guard rest.hasPrefix(literal) else { return nil }
                rest = rest.dropFirst(literal.count)
            case .day(let width):
                guard let value = digits(2, exactly: width == 2) else { return nil }
                day = value
            case .month(let width) where width <= 2:
                guard let value = digits(2, exactly: width == 2) else { return nil }
                month = value
            case .month(let width):
                let names = Self.monthNames.map { width == 3 ? String($0.prefix(3)) : $0 }
                guard let index = names.firstIndex(where: { rest.lowercased().hasPrefix($0.lowercased()) }) else { return nil }
                rest = rest.dropFirst(names[index].count)
                month = index + 1
            case .year(let width):
                guard let value = digits(width, exactly: true) else { return nil }
                year = width == 2 ? (value < 50 ? 2000 + value : 1900 + value) : value
            }
        }
        guard rest.isEmpty, let day, let month, let year else { return nil }
        let calendar = Self.calendar(timeZone)
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return date
    }
}
