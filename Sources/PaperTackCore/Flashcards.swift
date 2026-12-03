import Foundation

/// A study card made for a notebook or document: a question on the front, its
/// answer on the back, and where it stands in spaced repetition.
public struct Flashcard: Identifiable, Hashable, Codable, Sendable {
    public struct ID: Hashable, Codable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static func make() -> ID { ID(rawValue: UUID().uuidString) }
    }

    public var id: ID
    public var itemID: ItemID
    public var front: String
    public var back: String
    public var createdAt: Date
    /// When its words (or its picture) last changed. Studying it does not
    /// move this.
    public var modifiedAt: Date
    public var schedule: FlashcardSchedule
    /// A picture on one of its sides (schema v30): the lasso's selection, as
    /// GoodNotes' study sets keep it. At most one, so a card's record names
    /// one original as every other record does.
    public var picture: FlashcardPicture?

    public init(id: ID = .make(), itemID: ItemID, front: String, back: String, createdAt: Date, modifiedAt: Date,
                schedule: FlashcardSchedule = .new, picture: FlashcardPicture? = nil) {
        self.id = id
        self.itemID = itemID
        self.front = front
        self.back = back
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.schedule = schedule
        self.picture = picture
    }
}

/// A card's picture: an image original (content-addressed, as every asset)
/// and the side it shows on, under that side's words.
public struct FlashcardPicture: Hashable, Codable, Sendable {
    public enum Side: String, Codable, CaseIterable, Sendable {
        case front, back
    }

    public var assetID: AssetID
    public var side: Side

    public init(assetID: AssetID, side: Side) {
        self.assetID = assetID
        self.side = side
    }
}

/// How well a card was remembered, the four answers of spaced repetition.
public enum FlashcardGrade: Int, CaseIterable, Codable, Sendable {
    /// Not remembered: it comes back in a few minutes.
    case again
    /// Remembered with difficulty.
    case hard
    /// Remembered.
    case good
    /// Remembered at once.
    case easy
}

/// Where a card stands: when it is next due, the gap it was last given, and
/// how easily it has been remembered so far (its ease, as in SM-2).
public struct FlashcardSchedule: Hashable, Codable, Sendable {
    /// Nil until it is first studied.
    public var dueAt: Date?
    /// The gap given at the last answer, in days; 0 while new or relearning.
    public var intervalDays: Double
    public var ease: Double
    public var reviews: Int
    /// How often a card already learnt was forgotten.
    public var lapses: Int
    public var lastReviewedAt: Date?

    public init(dueAt: Date? = nil, intervalDays: Double = 0, ease: Double = FlashcardScheduler.startingEase,
                reviews: Int = 0, lapses: Int = 0, lastReviewedAt: Date? = nil) {
        self.dueAt = dueAt
        self.intervalDays = intervalDays
        self.ease = ease
        self.reviews = reviews
        self.lapses = lapses
        self.lastReviewedAt = lastReviewedAt
    }

    public static let new = FlashcardSchedule()

    public var isNew: Bool { reviews == 0 }
}

/// Spaced repetition, as Anki's SM-2 variant does it, kept small.
///
/// - A new card, or one being relearnt after Again: Again brings it back in
///   ten minutes; Hard gives 1 day, Good 2, Easy 4.
/// - A card already learnt: Again sends it back to relearning (a lapse, its
///   ease down 0.2); Hard multiplies its gap by 1.2 (ease down 0.15); Good by
///   its ease; Easy by its ease and 1.3 more (ease up 0.15). Each answer gives
///   at least a day more than the one below it, in whole days.
/// - Ease stays between 1.3 and 3.5; no gap is longer than ten years.
///
/// A card is due on the day its time falls, in the reader's calendar, not to
/// the minute: one given a day at 11 pm is there the next morning.
public enum FlashcardScheduler {
    public static let startingEase = 2.5
    public static let minimumEase = 1.3
    public static let maximumEase = 3.5
    public static let maximumIntervalDays = 3650.0
    /// How soon Again brings a card back.
    public static let relearnDelay: TimeInterval = 10 * 60

    /// Where the card stands after `grade`, answered at `now`. Its days are
    /// `calendar`'s, so a day is a day across a change of clocks.
    public static func next(after schedule: FlashcardSchedule, grade: FlashcardGrade, at now: Date,
                            calendar: Calendar = .autoupdatingCurrent) -> FlashcardSchedule {
        var next = schedule
        next.reviews += 1
        next.lastReviewedAt = now
        let learning = schedule.intervalDays < 1
        if grade == .again {
            if !learning { next.lapses += 1 }
            next.ease = clampedEase(schedule.ease - (learning ? 0 : 0.2))
            next.intervalDays = 0
            next.dueAt = now.addingTimeInterval(relearnDelay)
            return next
        }
        let days: Double
        if learning {
            days = switch grade {
            case .hard: 1
            case .good: 2
            case .easy: 4
            case .again: 0
            }
        } else {
            let gap = schedule.intervalDays
            let hard = max((gap * 1.2).rounded(), gap + 1)
            let good = max((gap * schedule.ease).rounded(), hard + 1)
            let easy = max((gap * schedule.ease * 1.3).rounded(), good + 1)
            switch grade {
            case .hard:
                days = hard
                next.ease = clampedEase(schedule.ease - 0.15)
            case .good:
                days = good
            case .easy:
                days = easy
                next.ease = clampedEase(schedule.ease + 0.15)
            case .again:
                days = 0
            }
        }
        next.intervalDays = min(days, maximumIntervalDays)
        next.dueAt = calendar.date(byAdding: .day, value: Int(next.intervalDays), to: now)
            ?? now.addingTimeInterval(next.intervalDays * 86_400)
        return next
    }

    /// Whether `schedule` is due on the day of `now` in `calendar`: new cards
    /// are, and so is any card whose time falls before the day ends.
    public static func isDue(_ schedule: FlashcardSchedule, at now: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        guard let due = schedule.dueAt else { return true }
        if due <= now { return true }
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return false }
        // Again's few minutes are counted to the minute: they are for now.
        return schedule.intervalDays >= 1 && due < tomorrow
    }

    private static func clampedEase(_ ease: Double) -> Double { min(max(ease, minimumEase), maximumEase) }
}

/// A deck as a CSV file, one card a row (Front, Back), with a header row:
/// what a backup holds of a document's cards, readable by any spreadsheet or
/// card app. When a card has a picture, two more columns name its file
/// beside the CSV (`pictureFiles`, by card) and the side it is on.
public enum FlashcardCSV {
    public static func data(for cards: [Flashcard], pictureFiles: [Flashcard.ID: String] = [:]) -> Data {
        let pictures = cards.contains { $0.picture != nil && pictureFiles[$0.id] != nil }
        var lines = [pictures ? "Front,Back,Picture,Picture Side" : "Front,Back"]
        for card in cards {
            var line = "\(field(card.front)),\(field(card.back))"
            if pictures {
                if let picture = card.picture, let file = pictureFiles[card.id] {
                    line += ",\(field(file)),\(picture.side.rawValue)"
                } else {
                    line += ",,"
                }
            }
            lines.append(line)
        }
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    /// Quoted when it holds a comma, a quote or a line break, its quotes doubled.
    static func field(_ text: String) -> String {
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
