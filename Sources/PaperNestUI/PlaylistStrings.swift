import Foundation

/// A folder or list of recordings, played one after another. The keys are
/// the block marked "Playlists" in the en/fr/es `Localizable.strings`.
extension L10n {
    static var queuePrevious: String { tr("queue.previous") }
    static var queueNext: String { tr("queue.next") }
    /// What the "2 of 5" is, for VoiceOver.
    static var queuePlace: String { tr("queue.place") }
    static func queuePosition(_ number: Int, _ count: Int) -> String { tr("queue.position", number, count) }
    static var queueShuffle: String { tr("queue.shuffle") }
    static var queueRepeat: String { tr("queue.repeat") }
    static var queueOn: String { tr("queue.on") }
    static var queueOff: String { tr("queue.off") }
    static var queueRepeatAll: String { tr("queue.repeat.all") }
    static var queueRepeatOne: String { tr("queue.repeat.one") }
    /// The hint on Next and Previous: the one they would play.
    static func queuePlays(_ name: String) -> String { tr("queue.plays", name) }
}
