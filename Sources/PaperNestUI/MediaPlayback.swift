import AVFoundation
import Foundation
import Observation
import PaperNestCore
import PaperNestImport
import PaperNestStore
import UniformTypeIdentifiers

/// One audio or video file item, playing.
///
/// The stored file is played where it lies: it is named `<sha256>.bin`, and
/// AVFoundation reads it when told its MIME type, so a large video starts
/// without being copied first. A type with no MIME type (an `.m4b`
/// audiobook, Core Audio) plays from the temporary copy the preview already
/// knows how to make, which carries an extension. What AVFoundation will not
/// play at all is handed back, copy and all, for Quick Look to show.
///
/// Where a file was left is remembered for a file of a minute or more, and it
/// opens there again (`LibraryStore.playbackPosition`, schema v21); a short
/// clip, or one left in its first or last seconds, starts at the beginning.
///
/// Playing a list, the same player opens each recording in turn, so the
/// sound and the lock screen's controls are not given up between them.
///
/// On iOS the picture is one layer the player owns (`playerLayer`), which
/// the video view shows and picture in picture floats.
@MainActor @Observable final class MediaPlayback {
    enum Opening {
        /// It plays.
        case ready
        /// The file is not on this device, or not there at all.
        case missing
        /// AVFoundation will not play it; the copy is for Quick Look.
        case notPlayable(PreparedFileCopy?)
    }

    /// Where the sound comes from: the stored file, or a copy of it.
    enum Source: Equatable { case stored, copy }

    /// The speeds the speed button steps through, starting at normal.
    static let rates: [Float] = [1, 1.25, 1.5, 2, 0.75]
    /// Files shorter than this start at the beginning every time: nobody
    /// needs to be put back in the middle of a short clip.
    static let remembersFrom: Double = 60
    /// Left within this of the start or the end, a file starts over.
    static let edge: Double = 5
    /// While playing, where it is is written down this often.
    static let rememberEvery: Double = 10

    private(set) var source: Source?
    private(set) var duration: Double = 0
    private(set) var elapsed: Double = 0
    private(set) var isPlaying = false
    private(set) var rate: Float = 1
    private(set) var hasVideo = false
    private(set) var title: String?
    private(set) var artist: String?
    private(set) var artwork: Data?
    /// Part of the file could not be read while it played.
    private(set) var failed = false
    /// A video fills its frame (cropping) instead of fitting inside it.
    var fillsFrame = false
    /// Where it was picked up again, until the person moves it themselves.
    private(set) var resumedFrom: Double?

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var copy: PreparedFileCopy?
    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var itemID: ItemID?
    /// What the library was last told, so the same place is not written twice.
    @ObservationIgnored private var lastKept: Double?
    /// The writes asked for, one after another, in order.
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// The lock screen's and Control Center's view of this file.
    @ObservationIgnored let nowPlaying = NowPlaying()
    /// The list it plays from, if any: the lock screen's next and previous.
    @ObservationIgnored weak var list: (any MediaPlaylist)?
    /// Called when the file plays to its end, after its place is forgotten.
    @ObservationIgnored var onFinished: (@MainActor () -> Void)?
    /// Counts the files opened, so an opening overtaken by a later one
    /// leaves the player to it.
    @ObservationIgnored private var openings = 0
    /// The item's name, for when the file carries no title of its own.
    @ObservationIgnored private var itemName: String?
    #if os(iOS)
    /// The picture: shown by the video view, floated by picture in picture.
    @ObservationIgnored let playerLayer = AVPlayerLayer()
    /// Picture in picture, made once the layer has been on screen with a
    /// video, on a device that has it.
    private(set) var pictureInPicture: PictureInPicture?
    /// The video view has put the layer in a window.
    @ObservationIgnored var onVideoShown: (() -> Void)?
    /// The last file's copy, kept while picture in picture still shows its
    /// item, until the next file replaces it.
    @ObservationIgnored private var retiredCopy: PreparedFileCopy?
    @ObservationIgnored private var holdsAudio = false
    @ObservationIgnored private var heldMode: AVAudioSession.Mode?
    /// Audio-session calls can block; they are made off the main thread, in
    /// order, as Read Aloud makes its own.
    private static let audio = DispatchQueue(label: "PaperNest.media-audio-session")
    #endif

    var isAtEnd: Bool { duration > 0 && elapsed >= duration - 0.05 }

    /// The video floats in picture in picture.
    var isPictureInPictureActive: Bool {
        #if os(iOS)
        pictureInPicture?.isActive ?? false
        #else
        false
        #endif
    }

    #if os(iOS)
    /// The video view has put the layer in a window: picture in picture can
    /// be made from it now, and a player shown again has its video back.
    func videoIsOnScreen() {
        playerLayer.player = player
        if pictureInPicture == nil, hasVideo {
            pictureInPicture = PictureInPicture(layer: playerLayer)
        }
        onVideoShown?()
    }
    #endif

    /// Finds the file and gets it ready to play, streaming the stored file
    /// when its type allows it, at the place it was left if there is one.
    /// A file already open is put away first, its place kept. Overtaken by
    /// a later `open`, it touches nothing and says `.missing`.
    func open(_ payload: FilePayload, item: ItemID, in store: LibraryStore) async -> Opening {
        putAway()
        openings += 1
        let opening = openings
        self.store = store
        itemID = item
        let name = try? await store.item(item)?.name
        guard opening == openings else { return .missing }
        itemName = name
        guard let record = try? await store.assetRecord(payload.assetID), record.availability == .local else {
            return .missing
        }
        let stored = store.assets.url(for: payload.assetID, kind: record.kind)
        guard FileManager.default.fileExists(atPath: stored.path) else { return .missing }
        if let mime = UTType(payload.uti)?.preferredMIMEType,
           await adopt(AVURLAsset(url: stored, options: [AVURLAssetOverrideMIMETypeKey: mime]), source: .stored,
                       opening: opening) {
            await resume(opening)
            return .ready
        }
        guard !Task.isCancelled, opening == openings,
              let copy = try? await FileKind.prepareTemporaryCopy(of: payload, in: store) else {
            return .missing
        }
        if await adopt(AVURLAsset(url: copy.url), source: .copy, opening: opening) {
            self.copy = copy
            await resume(opening)
            return .ready
        }
        return opening == openings ? .notPlayable(copy) : .missing
    }

    /// Picks the file up where it was left, when that is worth doing.
    private func resume(_ opening: Int) async {
        guard duration >= Self.remembersFrom, let store, let itemID,
              let left = try? await store.playbackPosition(of: itemID), opening == openings else { return }
        lastKept = left
        guard left > Self.edge, left < duration - Self.edge else { return }
        await seek(to: left)
        guard opening == openings else { return }
        resumedFrom = left
    }

    /// Puts the file away for the next one: its place kept, nothing of it
    /// left in the player. The sound and the system's controls stay.
    private func putAway() {
        keepPosition()
        unwatch()
        player.pause()
        if isPictureInPictureActive {
            // Emptying the player would close the floating window; the old
            // item stays, paused, until the next one replaces it.
            #if os(iOS)
            if let copy { retiredCopy = copy }
            #endif
        } else {
            player.replaceCurrentItem(with: nil)
        }
        copy = nil
        source = nil
        duration = 0
        elapsed = 0
        isPlaying = false
        hasVideo = false
        title = nil
        artist = nil
        artwork = nil
        failed = false
        resumedFrom = nil
        lastKept = nil
    }

    private func unwatch() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObservation = nil
    }

    /// Back to the beginning, and the place it was left forgotten.
    func startOver() async {
        await seek(to: 0)
        keepPosition()
    }

    /// Where it is now, as the library should keep it: nothing for a short
    /// file, or near either end.
    var positionToKeep: Double? {
        guard duration >= Self.remembersFrom, elapsed > Self.edge, elapsed < duration - Self.edge else { return nil }
        return elapsed
    }

    /// Tells the library where it is, unless it already knows. A short file
    /// is never written at all.
    private func keepPosition() {
        guard duration >= Self.remembersFrom, let store, let itemID else { return }
        let position = positionToKeep
        guard position != lastKept else { return }
        lastKept = position
        let earlier = keeping
        keeping = Task {
            await earlier?.value
            try? await store.setPlaybackPosition(position, of: itemID)
        }
    }

    /// Waits for the writes already asked for.
    func finishKeeping() async {
        await keeping?.value
    }

    /// Takes `asset` as the one to play when AVFoundation reads it as sound
    /// or pictures and says it can play it, unless a later opening has
    /// begun meanwhile.
    private func adopt(_ asset: AVURLAsset, source: Source, opening: Int) async -> Bool {
        guard let info = try? await MediaInspection.inspect(asset), info.hasAudio || info.hasVideo,
              (try? await asset.load(.isPlayable)) == true, !Task.isCancelled, opening == openings else { return false }
        duration = max(info.duration ?? 0, 0)
        hasVideo = info.hasVideo
        title = info.title
        artist = info.artist
        artwork = info.artwork
        self.source = source
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        #if os(iOS)
        retiredCopy = nil
        #endif
        watch(item)
        nowPlaying.update()
        return true
    }

    private func watch(_ item: AVPlayerItem) {
        unwatch()
        // Fired as time moves, and whenever playing starts or stops: a call
        // or another app taking the sound stops the player, and this is how
        // the button finds out.
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                if time.isNumeric { self.elapsed = min(max(time.seconds, 0), self.duration) }
                let wasPlaying = self.isPlaying
                self.isPlaying = self.player.timeControlStatus != .paused
                // Stopped or started by something else (a call, the system).
                if wasPlaying != self.isPlaying { self.nowPlaying.update() }
                if self.isPlaying, abs(self.elapsed - (self.lastKept ?? -.infinity)) >= Self.rememberEvery {
                    self.keepPosition()
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = false
                self.elapsed = self.duration
                // Finished: the next time starts at the beginning.
                self.keepPosition()
                self.nowPlaying.update()
                self.onFinished?()
            }
        }
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            let broken = item.status == .failed
            Task { @MainActor in
                guard broken, let self else { return }
                self.failed = true
                self.pause()
            }
        }
    }

    func togglePlay() async {
        if isPlaying { pause() } else { await play() }
    }

    /// Plays from where it is, or from the start once it has reached the end.
    func play() async {
        guard player.currentItem != nil, !failed else { return }
        if isAtEnd { await seek(to: 0) }
        holdAudio()
        player.defaultRate = rate
        player.play()
        isPlaying = true
        // The system's controls are this file's from its first play on.
        nowPlaying.start(for: self)
    }

    func pause() {
        player.pause()
        isPlaying = false
        keepPosition()
        nowPlaying.update()
    }

    /// What the lock screen calls it: its own title, or the item's name.
    var displayTitle: String { title ?? itemName ?? "" }

    /// Goes exactly to `seconds`, kept within the file. Moving it is the
    /// person's own choice, so "picked up at" no longer applies.
    func seek(to seconds: Double) async {
        let target = min(max(seconds, 0), duration)
        resumedFrom = nil
        elapsed = target
        await player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        nowPlaying.update()
    }

    func skip(by seconds: Double) async {
        await seek(to: elapsed + seconds)
    }

    /// The next speed in `rates`, applied at once when playing.
    func nextRate() {
        let index = Self.rates.firstIndex(of: rate) ?? 0
        rate = Self.rates[(index + 1) % Self.rates.count]
        player.defaultRate = rate
        if isPlaying { player.rate = rate }
        nowPlaying.update()
    }

    /// Stops for good when the player goes away: nothing keeps playing after
    /// Done, the sound is handed back to other apps, and the lock screen's
    /// controls go.
    func stop() {
        #if os(iOS)
        // First, so no floating window is left with nothing in it.
        pictureInPicture?.tearDown()
        pictureInPicture = nil
        retiredCopy = nil
        onVideoShown = nil
        #endif
        player.pause()
        isPlaying = false
        keepPosition()
        nowPlaying.stop()
        unwatch()
        player.replaceCurrentItem(with: nil)
        copy = nil
        onFinished = nil
        letGoOfAudio()
    }

    #if os(iOS)
    /// Heard with the ring switch on silent, as a player is; other audio
    /// stops for it, as it does for any player.
    private func holdAudio() {
        let mode: AVAudioSession.Mode = hasVideo ? .moviePlayback : .default
        // Held already, unless a list has gone from sound to a video or back.
        guard !holdsAudio || heldMode != mode else { return }
        holdsAudio = true
        heldMode = mode
        Self.audio.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: mode)
            try? session.setActive(true)
        }
    }

    private func letGoOfAudio() {
        guard holdsAudio else { return }
        holdsAudio = false
        heldMode = nil
        Self.audio.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
    #else
    private func holdAudio() {}
    private func letGoOfAudio() {}
    #endif
}

/// Times as a player shows them: 1:05, or 1:02:05 past an hour.
enum MediaTime {
    static func text(_ seconds: Double, showingHours: Bool, locale: Locale = .autoupdatingCurrent) -> String {
        let whole = Int(max(seconds, 0).rounded(.down))
        let style = Duration.TimeFormatStyle(pattern: showingHours ? .hourMinuteSecond : .minuteSecond).locale(locale)
        return Duration.seconds(whole).formatted(style)
    }
}
