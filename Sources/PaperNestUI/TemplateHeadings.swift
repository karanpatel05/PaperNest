import CoreGraphics
import Foundation
import PaperNestCore
import PaperNestStore

/// The headings a new page of a paper is written with ("Date", "Attendees",
/// the days of the week), as ordinary text boxes in the reader's language,
/// placed where `PageTemplateLayout` puts them. Small and grey, like printed
/// labels; editable, movable and deletable like anything typed.
///
/// Written once, when someone chooses the paper for a new page: they stay in
/// the language they were written in, and a page whose paper is chosen later
/// gets the rules and no headings.
enum TemplateHeadings {
    /// The localization key for a heading; nil for a day or an hour, which
    /// come from the calendar.
    static func key(for role: PageTemplateLayout.HeadingRole) -> String? {
        switch role {
        case .meetingTitle: "template.meetingTitle"
        case .date: "template.date"
        case .attendees: "template.attendees"
        case .notes, .plannerNotes: "template.notes"
        case .actionItems: "template.actionItems"
        case .weekOf: "template.weekOf"
        case .day, .hour: nil
        case .schedule: "template.schedule"
        case .priorities: "template.priorities"
        case .month: "template.month"
        case .project: "template.project"
        case .task: "template.task"
        case .owner: "template.owner"
        case .due: "template.due"
        case .done: "template.done"
        }
    }

    /// An hour of the day as the calendar's locale writes a time to the hour
    /// ("7 AM", "07 h", "7").
    static func hourName(_ hour: Int, calendar: Calendar) -> String {
        var components = DateComponents()
        components.year = 2026
        components.month = 1
        components.day = 5
        components.hour = hour
        guard let date = calendar.date(from: components) else { return "" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = calendar.locale ?? .current
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("j")
        return formatter.string(from: date)
    }

    /// The name of the day in `position` of the week, starting on the
    /// calendar's first weekday (Sunday in the US, Monday in France), as the
    /// calendar's locale writes it, capitalized as a heading.
    static func dayName(_ position: Int, calendar: Calendar) -> String {
        let symbols = calendar.standaloneWeekdaySymbols
        guard symbols.count == 7 else { return "" }
        let name = symbols[(calendar.firstWeekday - 1 + position) % 7]
        return name.capitalized(with: calendar.locale ?? .current)
    }

    /// The reader's week for headings: day names in the language the other
    /// headings resolved to (`L10n`'s, from the app's own localizations, so a
    /// French reader in the US gets "Dimanche" and a German one, whose
    /// headings fall back to English, gets "Sunday"), starting on the day
    /// the reader's region starts the week.
    static func readersWeek(language: String = ResourceBundle.ui.preferredLocalizations.first ?? "en",
                            firstWeekday: Int = Calendar.autoupdatingCurrent.firstWeekday) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: language)
        // After the locale, which would otherwise bring its own first day.
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    /// `text` says each heading (by default from `L10n`); a nil or empty
    /// answer leaves that heading out.
    static func textBoxes(for template: PageTemplate, size: CGSize = LibraryStore.notebookPageSize,
                          calendar: Calendar = readersWeek(),
                          text: ((PageTemplateLayout.HeadingRole) -> String?)? = nil) -> [TextBox] {
        let say = text ?? { role in key(for: role).map { L10n.tr($0) } }
        let gray = PageTemplateLayout.headingGray
        return PageTemplateLayout.layout(for: template, size: size).headings.compactMap { heading in
            let words: String? = switch heading.role {
            case .day(let position): dayName(position, calendar: calendar)
            case .hour(let hour): hourName(hour, calendar: calendar)
            default: say(heading.role)
            }
            guard let words, !words.isEmpty else { return nil }
            return TextBox(frame: heading.frame, text: words, fontSize: heading.fontSize,
                           color: RGBAColor(red: gray, green: gray, blue: gray), isBold: heading.isBold)
        }
    }
}
