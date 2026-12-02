import Foundation

/// The recordings of a folder or list, played one after another: in the
/// order they are shown, or shuffled, with repeat off, the whole list, or
/// the one playing.
///
/// Shuffling keeps the one playing where it is and plays the rest after it
/// in a random order; turning it off goes back to the order shown, from the
/// one playing. Next and Previous wrap round from one end to the other while
/// repeat is on; at the end of a recording, repeating one plays it again.
public struct PlayQueue<Element: Hashable & Sendable>: Equatable, Sendable {
    public enum Repeat: String, CaseIterable, Sendable {
        case off, all, one

        /// The setting the repeat button moves to: off, all, one, off.
        public var next: Repeat {
            switch self {
            case .off: .all
            case .all: .one
            case .one: .off
            }
        }
    }

    /// What happens when the one playing reaches its end.
    public enum Advance: Equatable, Sendable {
        /// Repeating one: it plays again from the start.
        case again
        /// The next one plays.
        case next(Element)
        /// The end of the list, with repeat off: it stops there.
        case end
    }

    /// In the order shown, each once.
    public let items: [Element]
    /// Positions in `items`, in the order they play.
    public private(set) var order: [Int]
    /// Where in `order` it is.
    public private(set) var position: Int
    public var repeatMode: Repeat = .off
    public private(set) var isShuffled = false

    /// The list as shown, playing `start`. Nil when `start` is not in it.
    /// An element listed twice is kept at its first place.
    public init?(items: [Element], startingAt start: Element) {
        var seen = Set<Element>()
        let unique = items.filter { seen.insert($0).inserted }
        guard let index = unique.firstIndex(of: start) else { return nil }
        self.items = unique
        order = Array(unique.indices)
        position = index
    }

    public var current: Element { items[order[position]] }
    public var count: Int { items.count }
    /// Its place in the order it plays, from 1: "2 of 5".
    public var number: Int { position + 1 }

    /// What Next would play: nil at the end with repeat off.
    public var upNext: Element? { nextPosition.map { items[order[$0]] } }
    /// What Previous would play: nil at the start with repeat off.
    public var upPrevious: Element? { previousPosition.map { items[order[$0]] } }

    private var wraps: Bool { repeatMode != .off }

    private var nextPosition: Int? {
        if position + 1 < order.count { return position + 1 }
        return wraps ? 0 : nil
    }

    private var previousPosition: Int? {
        if position > 0 { return position - 1 }
        return wraps ? order.count - 1 : nil
    }

    /// Moves on to the next one, which it returns; nil, and no move, at the
    /// end with repeat off.
    @discardableResult
    public mutating func goToNext() -> Element? {
        guard let next = nextPosition else { return nil }
        position = next
        return current
    }

    /// Moves back to the previous one, which it returns; nil, and no move,
    /// at the start with repeat off.
    @discardableResult
    public mutating func goToPrevious() -> Element? {
        guard let previous = previousPosition else { return nil }
        position = previous
        return current
    }

    /// The one playing has reached its end: plays it again, moves on, or
    /// stops, as repeat says.
    public mutating func advanceAtEnd() -> Advance {
        if repeatMode == .one { return .again }
        return goToNext().map(Advance.next) ?? .end
    }

    /// Shuffles the rest after the one playing, or goes back to the order
    /// shown. The one playing does not change.
    public mutating func setShuffled(_ on: Bool, using generator: inout some RandomNumberGenerator) {
        guard on != isShuffled else { return }
        let playing = order[position]
        if on {
            order = [playing] + items.indices.filter { $0 != playing }.shuffled(using: &generator)
            position = 0
        } else {
            order = Array(items.indices)
            position = playing
        }
        isShuffled = on
    }

    public mutating func setShuffled(_ on: Bool) {
        var generator = SystemRandomNumberGenerator()
        setShuffled(on, using: &generator)
    }
}
