import Foundation
import MediaPlayer
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The file in the player, as the lock screen, Control Center and the Mac's
/// Now Playing show it: its title, artist, cover and time, with play/pause,
/// 15 seconds back and forward, and scrubbing from there.
///
/// The system's controls are taken when the file first plays and given back
/// when the player goes away (Done). Between those, the time shown is moved
/// on by the system from the rate given here, so the information is sent
/// again only when something changes: play, pause, a jump, the speed, the end.
///
/// Playing from a list, the system shows next and previous instead of the
/// 15-second skips (it shows one pair or the other).
@MainActor final class NowPlaying {
    /// What the system's buttons ask for.
    enum Action: Equatable {
        case play, pause, toggle
        case skip(Double)
        case seek(Double)
        case next, previous
    }

    private weak var playback: MediaPlayback?
    private var targets: [(MPRemoteCommand, Any)] = []
    private let center = MPNowPlayingInfoCenter.default()
    private let commands = MPRemoteCommandCenter.shared()

    /// Whether the system's controls are this player's.
    var isActive: Bool { !targets.isEmpty }

    /// Takes the system's controls for `playback`, once, and shows it.
    func start(for playback: MediaPlayback) {
        self.playback = playback
        if targets.isEmpty {
            commands.skipForwardCommand.preferredIntervals = [15]
            commands.skipBackwardCommand.preferredIntervals = [15]
            listen(commands.playCommand) { _ in .play }
            listen(commands.pauseCommand) { _ in .pause }
            listen(commands.togglePlayPauseCommand) { _ in .toggle }
            listen(commands.skipForwardCommand) { event in
                .skip((event as? MPSkipIntervalCommandEvent)?.interval ?? 15)
            }
            listen(commands.skipBackwardCommand) { event in
                .skip(-((event as? MPSkipIntervalCommandEvent)?.interval ?? 15))
            }
            listen(commands.changePlaybackPositionCommand) { event in
                (event as? MPChangePlaybackPositionCommandEvent).map { .seek($0.positionTime) }
            }
            listen(commands.nextTrackCommand) { _ in .next }
            listen(commands.previousTrackCommand) { _ in .previous }
        }
        update()
    }

    /// Does what a system button asks. `.noActionableNowPlayingItem` once
    /// the player has gone.
    @discardableResult
    func perform(_ action: Action) async -> MPRemoteCommandHandlerStatus {
        guard let playback else { return .noActionableNowPlayingItem }
        switch action {
        case .play: await playback.play()
        case .pause: playback.pause()
        case .toggle: await playback.togglePlay()
        case .skip(let seconds): await playback.skip(by: seconds)
        case .seek(let seconds): await playback.seek(to: seconds)
        case .next:
            guard let list = playback.list, list.canPlayNext else { return .noSuchContent }
            await list.playNext()
        case .previous:
            guard let list = playback.list else { return .noSuchContent }
            await list.playPrevious()
        }
        update()
        return .success
    }

    /// Sends what the player shows now.
    func update() {
        guard let playback, isActive else { return }
        let list = playback.list
        commands.nextTrackCommand.isEnabled = list?.canPlayNext ?? false
        commands.previousTrackCommand.isEnabled = list != nil
        commands.skipForwardCommand.isEnabled = list == nil
        commands.skipBackwardCommand.isEnabled = list == nil
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: playback.displayTitle,
            MPMediaItemPropertyPlaybackDuration: playback.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playback.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playback.isPlaying ? Double(playback.rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(playback.rate),
            MPNowPlayingInfoPropertyMediaType: (playback.hasVideo ? MPNowPlayingInfoMediaType.video
                                                                  : MPNowPlayingInfoMediaType.audio).rawValue,
        ]
        if let artist = playback.artist { info[MPMediaItemPropertyArtist] = artist }
        if let cover = playback.artwork.flatMap(Self.artwork(from:)) { info[MPMediaItemPropertyArtwork] = cover }
        center.nowPlayingInfo = info
        #if os(macOS)
        center.playbackState = playback.isPlaying ? .playing : .paused
        #endif
    }

    /// Gives the system's controls back and clears what it shows.
    func stop() {
        for (command, target) in targets {
            command.removeTarget(target)
            // The command center is the whole app's: left as it was found.
            command.isEnabled = true
        }
        targets = []
        center.nowPlayingInfo = nil
        #if os(macOS)
        center.playbackState = .stopped
        #endif
        playback = nil
    }

    private func listen(_ command: MPRemoteCommand, _ action: @escaping @Sendable (MPRemoteCommandEvent) -> Action?) {
        command.isEnabled = true
        targets.append((command, command.addTarget(handler: Self.handler(for: self, action))))
    }

    /// A command's handler, made outside the main actor: the system may call
    /// it from any queue, and a closure formed on the main actor would trap
    /// there. It reads what was asked, then hands it to the main actor.
    nonisolated private static func handler(for owner: NowPlaying,
                                            _ action: @escaping @Sendable (MPRemoteCommandEvent) -> Action?)
        -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { [weak owner] event in
            guard let owner, let wanted = action(event) else { return .commandFailed }
            Task { @MainActor in await owner.perform(wanted) }
            return .success
        }
    }

    /// The file's own cover, drawn by the system at whatever size it wants.
    /// Decoded from the bytes inside the request, so nothing that cannot
    /// cross threads is kept for it; and made outside the main actor, because
    /// the system asks for it from its own queue.
    nonisolated private static func artwork(from data: Data) -> MPMediaItemArtwork? {
        #if os(iOS)
        guard let size = UIImage(data: data)?.size else { return nil }
        return MPMediaItemArtwork(boundsSize: size) { _ in UIImage(data: data) ?? UIImage() }
        #else
        guard let size = NSImage(data: data)?.size else { return nil }
        return MPMediaItemArtwork(boundsSize: size) { _ in NSImage(data: data) ?? NSImage() }
        #endif
    }
}

/// A list being played, as the player and the system's controls see it.
@MainActor protocol MediaPlaylist: AnyObject {
    /// Next would play something: false at the end with repeat off.
    var canPlayNext: Bool { get }
    func playNext() async
    /// Back to the start of the one playing, or the one before it.
    func playPrevious() async
}
