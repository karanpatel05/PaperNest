import Foundation
import Testing
@testable import PaperTackExport

/// The date patterns of forms' own scripts: which are taken, how a date is
/// written in each, and how a field's text is read back, on a fixed time zone
/// so the day never depends on where the test runs.
@Suite struct PDFDateFormatTests {
    private let utc = TimeZone(identifier: "UTC")!

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test(arguments: [
        ("mm/dd/yyyy", "11/23/2026"), ("m/d/yy", "11/23/26"), ("yyyy-mm-dd", "2026-11-23"),
        ("dd-mmm-yyyy", "23-Nov-2026"), ("mmmm d, yyyy", "November 23, 2026"), ("d.m.yyyy", "23.11.2026"),
    ])
    func aDateIsWrittenAsThePatternSays(_ pattern: String, _ written: String) throws {
        let format = try #require(PDFDateFormat(pattern))
        #expect(format.string(from: day(2026, 11, 23), timeZone: utc) == written)
        #expect(format.date(from: written, timeZone: utc) == day(2026, 11, 23), "read back")
    }

    @Test func shortPartsAreNotPadded() throws {
        let format = try #require(PDFDateFormat("m/d/yy"))
        #expect(format.string(from: day(2026, 1, 5), timeZone: utc) == "1/5/26")
        #expect(try #require(PDFDateFormat("dd/mm/yyyy")).string(from: day(2026, 1, 5), timeZone: utc) == "05/01/2026")
    }

    /// Hours, minutes, weekdays, or a part missing or twice: not a date
    /// pattern this takes.
    @Test(arguments: ["mm/dd/yyyy HH:MM", "mm/dd/yyyy h:MM tt", "ddd mm yyyy", "yyy-mm-dd", "mm/yyyy", "mm/dd", "", "dd/dd/yyyy"])
    func patternsThisDoesNotTakeAreRefused(_ pattern: String) {
        #expect(PDFDateFormat(pattern) == nil, "\(pattern)")
    }

    @Test func textThatIsNotADateInThePatternIsNotRead() throws {
        let format = try #require(PDFDateFormat("mm/dd/yyyy"))
        for text in ["02/30/2026", "13/01/2026", "1/2/2026", "11/23/26", "11/23/2026 ", "next Tuesday", ""] {
            #expect(format.date(from: text, timeZone: utc) == nil, "\(text)")
        }
        #expect(try #require(PDFDateFormat("dd-mmm-yyyy")).date(from: "23-nov-2026", timeZone: utc) == day(2026, 11, 23),
                "month names in any case")
    }

    /// A two-digit year: 2000–2049 below 50, 1950–1999 from 50.
    @Test func twoDigitYearsPivotAtFifty() throws {
        let format = try #require(PDFDateFormat("m/d/yy"))
        #expect(format.date(from: "1/5/49", timeZone: utc) == day(2049, 1, 5))
        #expect(format.date(from: "1/5/50", timeZone: utc) == day(1950, 1, 5))
    }

    /// From the form's own script: the explicit pattern only.
    @Test func thePatternIsReadFromTheFormsScript() {
        #expect(PDFDateFormat(script: #"AFDate_FormatEx("mm/dd/yyyy");"#)?.pattern == "mm/dd/yyyy")
        #expect(PDFDateFormat(script: "AFDate_FormatEx( 'dd-mmm-yyyy' );")?.pattern == "dd-mmm-yyyy")
        #expect(PDFDateFormat(script: "AFDate_Format(2);") == nil, "the numbered table is not checked here")
        #expect(PDFDateFormat(script: #"AFDate_FormatEx("mm/dd/yyyy HH:MM");"#) == nil)
        #expect(PDFDateFormat(script: #"AFNumber_Format(2, 0, 0, 0, "$", true);"#) == nil)
    }

    /// Always a Gregorian year, written with Western digits, whatever the
    /// device's calendar: the year 2026, never 2569 (Buddhist) or 8 (Reiwa).
    @Test func alwaysTheGregorianYear() throws {
        let format = try #require(PDFDateFormat("yyyy-mm-dd"))
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = utc
        let date = buddhist.date(from: DateComponents(year: 2569, month: 11, day: 23, hour: 12))!
        #expect(format.string(from: date, timeZone: utc) == "2026-11-23")
    }
}
