import AVFoundation
import PaperNestStore
import SwiftUI

#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The player an audio or video file item opens in: the picture or the
/// file's own cover and title, a scrubber with the time gone and left, and
/// play, 15 seconds back and forward, speed and, for a video, fit or fill.
/// Played from a folder or list, the list's own row comes last.
struct MediaPlayerView: View {
    @Bindable var playback: MediaPlayback
    /// The item's name, shown when the file carries no title of its own.
    let name: String
    /// The item, for its transcript.
    var summary: LibraryStore.ItemSummary?
    /// The transcript in place of the cover; the controls stay below it.
    var showsTranscript: Binding<Bool> = .constant(false)
    /// Shuffle, previous, the place in the list, next and repeat.
    var queueBar: AnyView? = nil
    /// Where the scrubber is being dragged to, until it is let go.
    @State private var scrub: Double?
    @State private var isScrubbing = false

    var body: some View {
        VStack(spacing: 0) {
            stage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if playback.failed {
                AppEmptyState(title: L10n.mediaFailed, systemImage: "exclamationmark.triangle",
                              description: L10n.mediaFailedDescription)
                    .frame(maxHeight: 220)
                    .accessibilityIdentifier("media-error")
                if let queueBar {
                    queueBar
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Theme.surface)
                }
            } else {
                controls
            }
        }
        .background(playback.hasVideo ? Color.black : Theme.libraryBackground)
    }

    // MARK: Picture or cover

    @ViewBuilder private var stage: some View {
        if showsTranscript.wrappedValue, let summary {
            transcriptStage(summary)
        } else if playback.hasVideo {
            video
        } else {
            VStack(spacing: 18) {
                cover
                    .frame(width: 220, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .shadow(color: Theme.paperShadow, radius: 14, y: 6)
                    .accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(verbatim: playback.title ?? name)
                        .font(.app(.title3).weight(.semibold))
                        .foregroundStyle(Theme.primaryText)
                    if let artist = playback.artist {
                        Text(verbatim: artist)
                            .font(.app(.body))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 24)
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("media-audio")
        }
    }

    /// The transcript where the cover was; a video's picture above it, smaller.
    @ViewBuilder private func transcriptStage(_ summary: LibraryStore.ItemSummary) -> some View {
        // One panel per recording: moving on in a list puts this one's
        // typing away under its own recording and loads the next one's.
        let panel = TranscriptPanel(summary: summary, playback: playback) { showsTranscript.wrappedValue = false }
            .id(summary.id)
        if playback.hasVideo {
            VStack(spacing: 0) {
                video
                    .frame(maxHeight: 220)
                panel
            }
        } else {
            panel
        }
    }

    /// The picture, or, while it floats in picture in picture, a note that
    /// it does. The view stays under the note, so the layer is back in a
    /// window for the picture to return to.
    private var video: some View {
        VideoSurface(playback: playback, fills: playback.fillsFrame, label: L10n.mediaVideo)
            .accessibilityIdentifier("media-video")
            .overlay {
                if playback.isPictureInPictureActive {
                    VStack(spacing: 12) {
                        Image(systemName: "pip")
                            .font(.system(size: 44, weight: .regular))
                            .accessibilityHidden(true)
                        Text(L10n.pipPlaying)
                            .font(.app(.callout))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("media-pip-placeholder")
                }
            }
    }

    @ViewBuilder private var cover: some View {
        if let data = playback.artwork, let image = Self.image(from: data) {
            image.resizable().scaledToFill()
        } else {
            ZStack {
                Theme.lavender
                Image(systemName: "music.note")
                    .font(.system(size: 72, weight: .regular))
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private static func image(from data: Data) -> Image? {
        #if os(iOS)
        UIImage(data: data).map(Image.init(uiImage:))
        #else
        NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }

    // MARK: Controls

    private var showsHours: Bool { playback.duration >= 3600 }
    private var shownElapsed: Double { scrub ?? playback.elapsed }
    private var elapsedText: String { MediaTime.text(shownElapsed, showingHours: showsHours) }
    private var remainingText: String {
        let left = max(playback.duration.rounded() - shownElapsed.rounded(.down), 0)
        return "−" + MediaTime.text(left, showingHours: showsHours)
    }

    private var controls: some View {
        VStack(spacing: 14) {
            if playback.pictureInPicture?.failed == true {
                Text(L10n.pipFailed)
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("media-pip-failed")
            }
            if let resumedFrom = playback.resumedFrom { resumedRow(resumedFrom) }
            Slider(value: Binding(get: { shownElapsed }, set: { value in
                if isScrubbing { scrub = value } else { Task { await playback.seek(to: value) } }
            }), in: 0...max(playback.duration, 0.01)) { editing in
                isScrubbing = editing
                guard !editing, let target = scrub else { return }
                Task {
                    await playback.seek(to: target)
                    scrub = nil
                }
            }
            .tint(Theme.accent)
            .accessibilityLabel(L10n.mediaPosition)
            .accessibilityValue(L10n.mediaPositionValue(elapsedText, MediaTime.text(playback.duration, showingHours: showsHours)))
            .accessibilityIdentifier("media-scrubber")

            HStack {
                Text(verbatim: elapsedText)
                    .accessibilityLabel(L10n.mediaElapsed)
                    .accessibilityValue(elapsedText)
                    .accessibilityIdentifier("media-elapsed")
                Spacer()
                Text(verbatim: remainingText)
                    .accessibilityLabel(L10n.mediaRemaining)
                    .accessibilityValue(remainingText)
                    .accessibilityIdentifier("media-remaining")
            }
            .font(.app(.caption).monospacedDigit())
            .foregroundStyle(Theme.secondaryText)

            HStack(spacing: 0) {
                speedButton.frame(maxWidth: .infinity)
                roundButton("gobackward.15", L10n.mediaBack, id: "media-back") { await playback.skip(by: -15) }
                    .frame(maxWidth: .infinity)
                playButton.frame(maxWidth: .infinity)
                roundButton("goforward.15", L10n.mediaForward, id: "media-forward") { await playback.skip(by: 15) }
                    .frame(maxWidth: .infinity)
                Group {
                    if playback.hasVideo { fillButton } else { Color.clear.frame(width: 44, height: 44) }
                }
                .frame(maxWidth: .infinity)
            }
            if let queueBar {
                Divider()
                queueBar
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .background(Theme.surface)
        .environment(\.colorScheme, playback.hasVideo ? .dark : colorScheme)
    }

    @Environment(\.colorScheme) private var colorScheme

    /// "Picked up at 12:34", and the way back to the beginning. Gone once
    /// the person moves it themselves.
    private func resumedRow(_ seconds: Double) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            Text(L10n.mediaResumedAt(MediaTime.text(seconds, showingHours: showsHours)))
                .font(.app(.footnote))
                .foregroundStyle(Theme.secondaryText)
                .accessibilityIdentifier("media-resumed")
            Spacer(minLength: 8)
            Button(L10n.mediaStartOver) {
                Task { await playback.startOver() }
            }
            .font(.app(.footnote).weight(.semibold))
            .foregroundStyle(Theme.accent)
            .accessibilityIdentifier("media-start-over")
        }
    }

    private var playButton: some View {
        Button {
            Task { await playback.togglePlay() }
        } label: {
            // The accent is light in dark mode, so the glyph is the surface
            // colour rather than white: dark on light there, light on dark here.
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Theme.surface)
                .frame(width: 64, height: 64)
                .background(Circle().fill(Theme.accent))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playback.isPlaying ? L10n.mediaPause : L10n.mediaPlay)
        .accessibilityIdentifier("media-play")
        .keyboardShortcut(.space, modifiers: [])
    }

    private func roundButton(_ symbol: String, _ label: String, id: String,
                             action: @escaping @MainActor () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Theme.primaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private var speedButton: some View {
        let speed = playback.rate.formatted(.number.precision(.fractionLength(0...2))) + "×"
        return Button {
            playback.nextRate()
        } label: {
            Text(verbatim: speed)
                .font(.app(.subheadline).weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.primaryText)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.mediaSpeed)
        .accessibilityValue(speed)
        .accessibilityIdentifier("media-speed")
    }

    private var fillButton: some View {
        Button {
            playback.fillsFrame.toggle()
        } label: {
            Image(systemName: playback.fillsFrame ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Theme.primaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.mediaFill)
        .accessibilityAddTraits(playback.fillsFrame ? .isSelected : [])
        .accessibilityIdentifier("media-fill")
    }
}

/// The video's picture, drawn by the player's own layer: fitted inside the
/// frame, or filling it.
#if os(iOS)
private struct VideoSurface: UIViewRepresentable {
    let playback: MediaPlayback
    let fills: Bool
    let label: String

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.isAccessibilityElement = true
        view.accessibilityTraits = .image
        view.host(playback.playerLayer)
        view.onWindow = { [weak playback] in playback?.videoIsOnScreen() }
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        playback.playerLayer.player = playback.player
        playback.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        view.accessibilityLabel = label
        view.accessibilityValue = nil
    }

    /// Holds the player's own layer, which moves to whichever of these is
    /// newest (the cover's and the transcript's), sized to it.
    final class PlayerLayerView: UIView {
        private var hosted: AVPlayerLayer?
        /// Called each time it is put in a window, once it has a size: a
        /// picture coming back from picture in picture needs a frame to go to.
        var onWindow: (() -> Void)?
        private var reportPending = false

        func host(_ layer: AVPlayerLayer) {
            layer.removeFromSuperlayer()
            self.layer.addSublayer(layer)
            hosted = layer
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let hosted, hosted.superlayer === layer { hosted.frame = bounds }
            CATransaction.commit()
            if reportPending, window != nil, !bounds.isEmpty {
                reportPending = false
                onWindow?()
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            // Back from another view that took it meanwhile.
            if let hosted, hosted.superlayer !== layer { host(hosted) }
            reportPending = true
            setNeedsLayout()
        }
    }
}
#else
private struct VideoSurface: NSViewRepresentable {
    let playback: MediaPlayback
    let fills: Bool
    let label: String

    func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.host(playback.playerLayer)
        view.onWindow = { [weak playback] in playback?.videoIsOnScreen() }
        return view
    }

    func updateNSView(_ view: PlayerLayerView, context: Context) {
        playback.playerLayer.player = playback.player
        playback.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        view.setAccessibilityLabel(label)
    }

    /// Holds the player's own layer, which moves to whichever of these is
    /// newest (the cover's and the transcript's), sized to it. Layer-hosting
    /// with a plain layer of its own, which AppKit leaves alone, so the
    /// shared layer can move in and out of it.
    final class PlayerLayerView: NSView {
        private let container = CALayer()
        private var hosted: AVPlayerLayer?
        /// Called each time it is put in a window, once it has a size: a
        /// picture coming back from picture in picture needs a frame to go to.
        var onWindow: (() -> Void)?
        private var reportPending = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            // Layer-hosting: the layer is given before layers are turned on.
            layer = container
            wantsLayer = true
        }

        required init?(coder: NSCoder) { nil }

        func host(_ layer: AVPlayerLayer) {
            layer.removeFromSuperlayer()
            container.addSublayer(layer)
            hosted = layer
            needsLayout = true
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            needsLayout = true
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let hosted, hosted.superlayer === container { hosted.frame = bounds }
            CATransaction.commit()
            if reportPending, window != nil, !bounds.isEmpty {
                reportPending = false
                onWindow?()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // Back from another view that took it meanwhile.
            if let hosted, hosted.superlayer !== container { host(hosted) }
            reportPending = true
            needsLayout = true
        }
    }
}
#endif
