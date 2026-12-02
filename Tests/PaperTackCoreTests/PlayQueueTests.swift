import Foundation
import Testing
@testable import PaperTackCore

/// A folder's recordings played as a list: the order shown, Next and
/// Previous at either end, repeat, and shuffle keeping the one playing.
@Suite struct PlayQueueTests {
    /// The same "random" order every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let shown = ["a", "b", "c", "d", "e"]

    @Test func itStartsAtTheOneTappedInTheOrderShown() throws {
        let queue = try #require(PlayQueue(items: shown, startingAt: "c"))
        #expect(queue.current == "c" && queue.number == 3 && queue.count == 5)
        #expect(queue.upNext == "d" && queue.upPrevious == "b")
        #expect(!queue.isShuffled && queue.repeatMode == .off)
    }

    @Test func oneNotInTheListIsNoQueue() {
        #expect(PlayQueue(items: shown, startingAt: "z") == nil)
        #expect(PlayQueue(items: [String](), startingAt: "a") == nil)
    }

    @Test func oneListedTwiceIsKeptAtItsFirstPlace() throws {
        let queue = try #require(PlayQueue(items: ["a", "b", "a", "c"], startingAt: "a"))
        #expect(queue.items == ["a", "b", "c"] && queue.number == 1)
    }

    @Test func nextAndPreviousStopAtTheEndsWithRepeatOff() throws {
        var queue = try #require(PlayQueue(items: shown, startingAt: "d"))
        #expect(queue.goToNext() == "e")
        #expect(queue.upNext == nil)
        #expect(queue.goToNext() == nil, "Next went past the end")
        #expect(queue.current == "e" && queue.number == 5, "a refused Next moved it")

        var first = try #require(PlayQueue(items: shown, startingAt: "a"))
        #expect(first.upPrevious == nil)
        #expect(first.goToPrevious() == nil)
        #expect(first.current == "a")
    }

    @Test func repeatWrapsNextAndPreviousRound() throws {
        var queue = try #require(PlayQueue(items: shown, startingAt: "e"))
        queue.repeatMode = .all
        #expect(queue.upNext == "a")
        #expect(queue.goToNext() == "a" && queue.number == 1)
        #expect(queue.goToPrevious() == "e" && queue.number == 5)
        // Repeating one wraps a press of Next or Previous too.
        queue.repeatMode = .one
        #expect(queue.goToNext() == "a")
    }

    @Test func theEndOfARecordingMovesOnAsRepeatSays() throws {
        var queue = try #require(PlayQueue(items: ["a", "b"], startingAt: "a"))
        #expect(queue.advanceAtEnd() == .next("b"))
        #expect(queue.advanceAtEnd() == .end, "with repeat off it carried on past the last")
        #expect(queue.current == "b")

        queue.repeatMode = .all
        #expect(queue.advanceAtEnd() == .next("a"))

        queue.repeatMode = .one
        #expect(queue.advanceAtEnd() == .again)
        #expect(queue.current == "a", "repeating one moved on")
    }

    @Test func theRepeatButtonGoesOffAllOneOff() {
        #expect(PlayQueue<String>.Repeat.off.next == .all)
        #expect(PlayQueue<String>.Repeat.all.next == .one)
        #expect(PlayQueue<String>.Repeat.one.next == .off)
    }

    @Test func shuffleKeepsTheOnePlayingAndPlaysTheRestAfterIt() throws {
        var queue = try #require(PlayQueue(items: shown, startingAt: "c"))
        var generator = Seeded(state: 7)
        queue.setShuffled(true, using: &generator)
        #expect(queue.isShuffled)
        #expect(queue.current == "c" && queue.number == 1, "shuffling changed the one playing")
        #expect(Set(queue.order) == Set(shown.indices) && queue.order.count == shown.count)
        #expect(queue.order != Array(shown.indices), "nothing moved")

        // Every one plays once before the list ends.
        var heard = [queue.current]
        while let next = queue.goToNext() { heard.append(next) }
        #expect(Set(heard) == Set(shown) && heard.count == shown.count)
    }

    @Test func turningShuffleOffGoesBackToTheOrderShownFromTheOnePlaying() throws {
        var queue = try #require(PlayQueue(items: shown, startingAt: "b"))
        var generator = Seeded(state: 42)
        queue.setShuffled(true, using: &generator)
        queue.goToNext()
        queue.goToNext()
        let playing = queue.current
        queue.setShuffled(false, using: &generator)
        #expect(!queue.isShuffled && queue.order == Array(shown.indices))
        #expect(queue.current == playing && queue.number == shown.firstIndex(of: playing)! + 1)
    }

    @Test func shufflingTwiceDoesNotReshuffle() throws {
        var queue = try #require(PlayQueue(items: shown, startingAt: "a"))
        var generator = Seeded(state: 3)
        queue.setShuffled(true, using: &generator)
        let order = queue.order
        queue.setShuffled(true, using: &generator)
        #expect(queue.order == order)
    }
}
