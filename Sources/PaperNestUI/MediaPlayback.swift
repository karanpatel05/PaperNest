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
/// Nothing here is stored: where a file was left is not remembered yet.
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

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var copy: PreparedFileCopy?
    #if os(iOS)
    @ObservationIgnored private var holdsAudio = false
    /// Audio-session calls can block; they are made off the main thread, in
    /// order, as Read Aloud makes its own.
    private static let audio = DispatchQueue(label: "PaperNest.media-audio-session")
    #endif

    var isAtEnd: Bool { duration > 0 && elapsed >= duration - 0.05 }

    /// Finds the file and gets it ready to play, streaming the stored file
    /// when its type allows it.
    func open(_ payload: FilePayload, in store: LibraryStore) async -> Opening {
        guard let record = try? await store.assetRecord(payload.assetID), record.availability == .local else {
            return .missing
        }
        let stored = store.assets.url(for: payload.assetID, kind: record.kind)
        guard FileManager.default.fileExists(atPath: stored.path) else { return .missing }
        if let mime = UTType(payload.uti)?.preferredMIMEType,
           await adopt(AVURLAsset(url: stored, options: [AVURLAssetOverrideMIMETypeKey: mime]), source: .stored) {
            return .ready
        }
        guard !Task.isCancelled, let copy = try? await FileKind.prepareTemporaryCopy(of: payload, in: store) else {
            return .missing
        }
        if await adopt(AVURLAsset(url: copy.url), source: .copy) {
            self.copy = copy
            return .ready
        }
        return .notPlayable(copy)
    }

    /// Takes `asset` as the one to play when AVFoundation reads it as sound
    /// or pictures and says it can play it.
    private func adopt(_ asset: AVURLAsset, source: Source) async -> Bool {
        guard let info = try? await MediaInspection.inspect(asset), info.hasAudio || info.hasVideo,
              (try? await asset.load(.isPlayable)) == true, !Task.isCancelled else { return false }
        duration = max(info.duration ?? 0, 0)
        hasVideo = info.hasVideo
        title = info.title
        artist = info.artist
        artwork = info.artwork
        self.source = source
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        watch(item)
        return true
    }

    private func watch(_ item: AVPlayerItem) {
        // Fired as time moves, and whenever playing starts or stops: a call
        // or another app taking the sound stops the player, and this is how
        // the button finds out.
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                if time.isNumeric { self.elapsed = min(max(time.seconds, 0), self.duration) }
                self.isPlaying = self.player.timeControlStatus != .paused
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = false
                self.elapsed = self.duration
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
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// Goes exactly to `seconds`, kept within the file.
    func seek(to seconds: Double) async {
        let target = min(max(seconds, 0), duration)
        elapsed = target
        await player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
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
    }

    /// Stops for good when the player goes away: nothing keeps playing after
    /// Done, and the sound is handed back to other apps.
    func stop() {
        player.pause()
        isPlaying = false
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObservation = nil
        player.replaceCurrentItem(with: nil)
        copy = nil
        letGoOfAudio()
    }

    #if os(iOS)
    /// Heard with the ring switch on silent, as a player is; other audio
    /// stops for it, as it does for any player.
    private func holdAudio() {
        guard !holdsAudio else { return }
        holdsAudio = true
        let mode: AVAudioSession.Mode = hasVideo ? .moviePlayback : .default
        Self.audio.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: mode)
            try? session.setActive(true)
        }
    }

    private func letGoOfAudio() {
        guard holdsAudio else { return }
        holdsAudio = false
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
