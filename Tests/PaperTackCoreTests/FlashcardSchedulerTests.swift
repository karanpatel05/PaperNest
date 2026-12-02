import Foundation
import Testing
@testable import PaperTackCore

/// Spaced repetition: each answer from a new card and from one already
/// learnt, ease kept between its limits, gaps capped, a card due on its day
/// (across a change of clocks too), and a deck as CSV.
@Suite struct FlashcardSchedulerTests {
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func days(_ schedule: FlashcardSchedule) -> Double {
        ((schedule.dueAt ?? now).timeIntervalSince(now) / 86_400 * 100).rounded() / 100
    }

    @Test func aNewCardGetsTenMinutesOrOneTwoOrFourDays() {
        let again = FlashcardScheduler.next(after: .new, grade: .again, at: now, calendar: utc)
        #expect(again.dueAt == now.addingTimeInterval(600) && again.intervalDays == 0)
        #expect(again.ease == 2.5 && again.lapses == 0 && again.reviews == 1, "a new card forgotten is not a lapse")
        #expect(days(FlashcardScheduler.next(after: .new, grade: .hard, at: now, calendar: utc)) == 1)
        #expect(days(FlashcardScheduler.next(after: .new, grade: .good, at: now, calendar: utc)) == 2)
        let easy = FlashcardScheduler.next(after: .new, grade: .easy, at: now, calendar: utc)
        #expect(days(easy) == 4 && easy.intervalDays == 4 && easy.lastReviewedAt == now)
    }

    @Test func aCardAlreadyLearntGrowsByItsEase() {
        let learnt = FlashcardSchedule(dueAt: now, intervalDays: 10, ease: 2.5, reviews: 4)
        let hard = FlashcardScheduler.next(after: learnt, grade: .hard, at: now, calendar: utc)
        #expect(hard.intervalDays == 12 && abs(hard.ease - 2.35) < 0.0001)
        let good = FlashcardScheduler.next(after: learnt, grade: .good, at: now, calendar: utc)
        #expect(good.intervalDays == 25 && good.ease == 2.5)
        let easy = FlashcardScheduler.next(after: learnt, grade: .easy, at: now, calendar: utc)
        #expect(easy.intervalDays == 33 && abs(easy.ease - 2.65) < 0.0001)
        #expect(days(easy) == 33)
        let again = FlashcardScheduler.next(after: learnt, grade: .again, at: now, calendar: utc)
        #expect(again.intervalDays == 0 && again.lapses == 1 && abs(again.ease - 2.3) < 0.0001)
        #expect(again.dueAt == now.addingTimeInterval(600) && again.reviews == 5)
    }

    /// Each answer gives at least a day more than the one below it.
    @Test func eachAnswerGivesMoreThanTheOneBelow() {
        let short = FlashcardSchedule(dueAt: now, intervalDays: 1, ease: 1.3, reviews: 2)
        let gaps = [FlashcardGrade.hard, .good, .easy].map { FlashcardScheduler.next(after: short, grade: $0, at: now, calendar: utc).intervalDays }
        #expect(gaps == [2, 3, 4])
    }

    @Test func easeStaysBetweenItsLimitsAndGapsAreCapped() {
        let low = FlashcardSchedule(dueAt: now, intervalDays: 5, ease: 1.3, reviews: 3)
        #expect(FlashcardScheduler.next(after: low, grade: .hard, at: now, calendar: utc).ease == 1.3)
        #expect(FlashcardScheduler.next(after: low, grade: .again, at: now, calendar: utc).ease == 1.3)
        let high = FlashcardSchedule(dueAt: now, intervalDays: 5, ease: 3.5, reviews: 3)
        #expect(FlashcardScheduler.next(after: high, grade: .easy, at: now, calendar: utc).ease == 3.5)
        let long = FlashcardSchedule(dueAt: now, intervalDays: 3000, ease: 2.5, reviews: 9)
        #expect(FlashcardScheduler.next(after: long, grade: .good, at: now, calendar: utc).intervalDays == 3650)
    }

    /// Due on its day, not to the minute: a card given a day at 11 pm is
    /// there the next morning; one due tomorrow at 1 am is not due tonight.
    /// Again's ten minutes are counted to the minute.
    @Test func aCardIsDueOnItsDay() {
        let calendar = utc
        let lateEvening = calendar.date(from: DateComponents(year: 2027, month: 2, day: 10, hour: 23))!
        let card = FlashcardScheduler.next(after: .new, grade: .hard, at: lateEvening, calendar: calendar)
        let nextMorning = calendar.date(from: DateComponents(year: 2027, month: 2, day: 11, hour: 8))!
        #expect(FlashcardScheduler.isDue(card, at: nextMorning, calendar: calendar))
        #expect(!FlashcardScheduler.isDue(card, at: lateEvening.addingTimeInterval(1800), calendar: calendar))
        let oneAM = calendar.date(from: DateComponents(year: 2027, month: 2, day: 11, hour: 1))!
        let dueAtOne = FlashcardSchedule(dueAt: oneAM, intervalDays: 3, ease: 2.5, reviews: 2)
        #expect(!FlashcardScheduler.isDue(dueAtOne, at: calendar.date(byAdding: .hour, value: -2, to: oneAM)!, calendar: calendar))
        #expect(FlashcardScheduler.isDue(.new, at: lateEvening, calendar: calendar), "a new card is always there")
        let forgotten = FlashcardScheduler.next(after: card, grade: .again, at: nextMorning, calendar: calendar)
        #expect(!FlashcardScheduler.isDue(forgotten, at: nextMorning.addingTimeInterval(300), calendar: calendar))
        #expect(FlashcardScheduler.isDue(forgotten, at: nextMorning.addingTimeInterval(600), calendar: calendar))
    }

    /// A day across the spring change of clocks is still the next day.
    @Test func aDayIsADayAcrossAChangeOfClocks() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let evening = newYork.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 23))!
        let card = FlashcardScheduler.next(after: .new, grade: .hard, at: evening, calendar: newYork)
        let due = newYork.dateComponents([.day, .hour], from: card.dueAt!)
        #expect(due.day == 14 && due.hour == 23, "\(due)")
        let sunday = newYork.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 9))!
        #expect(FlashcardScheduler.isDue(card, at: sunday, calendar: newYork))
    }

    @Test func aDeckAsCSVQuotesWhatNeedsIt() {
        let item = ItemID(rawValue: "notebook")
        let cards = [
            Flashcard(itemID: item, front: "Capital of France", back: "Paris", createdAt: now, modifiedAt: now),
            Flashcard(itemID: item, front: "Say \"hello\", in Spanish", back: "Hola\nor Buenos días", createdAt: now, modifiedAt: now),
        ]
        let text = String(decoding: FlashcardCSV.data(for: cards), as: UTF8.self)
        #expect(text == "Front,Back\r\nCapital of France,Paris\r\n\"Say \"\"hello\"\", in Spanish\",\"Hola\nor Buenos días\"\r\n")
    }
}
