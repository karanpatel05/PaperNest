import Foundation
import Observation
import PaperNestCore
import PaperNestImport
import PaperNestStore

/// What a file item's preview shows: the player, Quick Look, or why neither.
///
/// A recording opened from a folder or list plays the others in it after
/// it, in the order they were shown (`PlayQueue`): Previous and Next, on to
/// the next at the end, shuffle and repeat. One player opens each in turn,
/// so the sound and the lock screen's controls carry on between them. When
/// the next will not open (not downloaded, deleted since, not playable), the
/// end of a recording skips it; going there by hand shows why instead.
///
/// A video put in picture in picture (iOS) is handed to the session's
/// `FloatingVideo` and the player steps aside; it keeps playing, list and
/// all, until it is asked back or closed.
@MainActor @Observable final class FilePreviewModel: MediaPlaylist {
    enum Content {
        case loading
        case player(MediaPlayback)
        case quickLook(PreparedFileCopy)
        case failed
    }

    /// Previous goes back to the start of the one playing once it has
    /// played this long, and to the one before it until then.
    static let previousRestartsAfter: Double = 3

    private(set) var content: Content = .loading
    /// The item shown: the one tapped, then wherever the list has got to.
    private(set) var current: LibraryStore.ItemSummary
    /// The list played from, when the item is one of two or more
    /// recordings shown together.
    private(set) var queue: PlayQueue<ItemID>?

    @ObservationIgnored private let summaries: [ItemID: LibraryStore.ItemSummary]
    /// Where the first one starts, for a recording found by what was said.
    @ObservationIgnored private var startAt: Double?
    @ObservationIgnored private var store: LibraryStore?
    /// Kept from one recording to the next.
    @ObservationIgnored private var playback: MediaPlayback?
    /// Counts the items shown, so one overtaken by a later one is dropped.
    @ObservationIgnored private var showings = 0
    @ObservationIgnored private(set) var started = false
    /// Closed for good: nothing plays and nothing more is shown.
    @ObservationIgnored private(set) var closed = false
    /// Where a video goes while it floats.
    @ObservationIgnored private weak var floating: FloatingVideo?
    /// Tests play muted.
    @ObservationIgnored var muted = false

    init(request: FilePreviewRequest) {
        current = request.summary
        startAt = request.startAt
        let playable = request.list.filter(Self.isPlayable)
        if Self.isPlayable(request.summary),
           let queue = PlayQueue(items: playable.map(\.id), startingAt: request.summary.id), queue.count > 1 {
            self.queue = queue
            summaries = Dictionary(playable.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        } else {
            summaries = [:]
        }
    }

    private static func isPlayable(_ summary: LibraryStore.ItemSummary) -> Bool {
        summary.file.map { FileKind.isPlayableMedia($0.uti) } ?? false
    }

    /// The player, while the item shown is in it.
    var player: MediaPlayback? {
        if case .player(let playback) = content { playback } else { nil }
    }

    var isFailed: Bool {
        if case .failed = content { true } else { false }
    }

    /// The copy Quick Look shows, which Info can share without copying again.
    var preparedCopy: PreparedFileCopy? {
        if case .quickLook(let copy) = content { copy } else { nil }
    }

    /// Opens the item tapped, once.
    func start(in store: LibraryStore?, floating: FloatingVideo? = nil) async {
        guard !started else { return }
        started = true
        self.store = store
        self.floating = floating
        await show(current, playing: false, skipping: 0)
    }

    /// The video floats with its player off screen.
    var isFloating: Bool { floating?.holds(self) ?? false }

    /// Done, a swipe down or the window closing: nothing keeps playing.
    func close() {
        closed = true
        showings += 1
        playback?.stop()
    }

    // MARK: The list

    var canPlayNext: Bool { queue?.upNext != nil }

    /// The name of one in the list.
    func name(of id: ItemID) -> String? { summaries[id]?.item.name }

    func playNext() async {
        guard var queue, let next = queue.goToNext(), let summary = summaries[next] else { return }
        self.queue = queue
        await show(summary, playing: playback?.isPlaying ?? false, skipping: 0)
    }

    func playPrevious() async {
        if let player, player.elapsed > Self.previousRestartsAfter || queue?.upPrevious == nil {
            await player.seek(to: 0)
            return
        }
        guard var queue, let previous = queue.goToPrevious(), let summary = summaries[previous] else { return }
        self.queue = queue
        await show(summary, playing: playback?.isPlaying ?? false, skipping: 0)
    }

    func toggleShuffle() {
        guard let shuffled = queue?.isShuffled else { return }
        queue?.setShuffled(!shuffled)
        playback?.nowPlaying.update()
    }

    func cycleRepeat() {
        guard let mode = queue?.repeatMode else { return }
        queue?.repeatMode = mode.next
        playback?.nowPlaying.update()
    }

    /// The one playing reached its end: again, the next, or stop there.
    func finished() async {
        guard var queue, let playback else { return }
        switch queue.advanceAtEnd() {
        case .again:
            await playback.play()
        case .next(let next):
            self.queue = queue
            guard let summary = summaries[next] else { return }
            await show(summary, playing: true, skipping: queue.count - 1)
        case .end:
            break
        }
    }

    // MARK: Showing one

    /// Shows `summary`: in the player when it plays, else in Quick Look, or
    /// why not. Up to `skipping` of the next ones are tried in its place
    /// when it will not open.
    private func show(_ summary: LibraryStore.ItemSummary, playing: Bool, skipping: Int) async {
        showings += 1
        let showing = showings
        current = summary
        guard let payload = summary.file, let store else {
            content = .failed
            return
        }
        if Self.isPlayable(summary) {
            let player = playback ?? makePlayback()
            playback = player
            if case .player = content {} else { content = .loading }
            let opening = await player.open(payload, item: summary.id, in: store)
            guard showing == showings, !closed, !Task.isCancelled else { return }
            switch opening {
            case .ready:
                if let start = startAt {
                    startAt = nil
                    await player.seek(to: start)
                }
                content = .player(player)
                if playing { await player.play() }
                // Floating, the list reached sound alone: the player comes back.
                if isFloating, !player.hasVideo {
                    floating?.bringBack(self)
                    #if os(iOS)
                    player.pictureInPicture?.stop()
                    #endif
                }
                return
            case .missing:
                if await skip(skipping) { return }
                letGoOfPlayer()
                content = .failed
                return
            case .notPlayable(let copy):
                if await skip(skipping) { return }
                letGoOfPlayer()
                if let copy {
                    // What AVFoundation will not play is still shown, the
                    // way any other file is.
                    content = .quickLook(copy)
                    return
                }
            }
        }
        do {
            let copy = try await FileKind.prepareTemporaryCopy(of: payload, in: store)
            guard showing == showings, !closed else { return }
            content = .quickLook(copy)
        } catch is CancellationError {
            // The owner can close the preview while a large file is copying.
        } catch {
            if showing == showings { content = .failed }
        }
    }

    /// Tries the next one in place of one that will not open, while the
    /// end of a recording is moving the list on.
    private func skip(_ remaining: Int) async -> Bool {
        guard remaining > 0, var queue, let next = queue.goToNext(), let summary = summaries[next] else { return false }
        self.queue = queue
        await show(summary, playing: true, skipping: remaining - 1)
        return true
    }

    private func makePlayback() -> MediaPlayback {
        let player = MediaPlayback()
        player.player.isMuted = muted
        if queue != nil { player.list = self }
        player.onFinished = { [weak self] in
            guard let self else { return }
            Task { await self.finished() }
        }
        #if os(iOS)
        player.onVideoShown = { [weak self] in
            guard let self else { return }
            self.adoptPictureInPicture()
            self.floating?.shown(self)
        }
        #endif
        return player
    }

    #if os(iOS)
    /// Wires picture in picture once the video view has made it.
    func adoptPictureInPicture() {
        guard let pip = playback?.pictureInPicture, pip.onStart == nil else { return }
        pip.onStart = { [weak self] in
            guard let self else { return }
            self.floating?.float(self)
        }
        pip.onRestore = { [weak self] answer in
            guard let self, let floating = self.floating else { return answer(false) }
            floating.restore(self, answer: answer)
        }
        pip.onStop = { [weak self] restored in
            guard let self else { return }
            self.floating?.stopped(self, restored: restored)
        }
    }
    #endif

    /// One that will not play: the player goes, and the next one gets a new.
    /// Floating, its player comes back first to say so.
    private func letGoOfPlayer() {
        if isFloating { floating?.bringBack(self) }
        playback?.stop()
        playback = nil
    }
}
