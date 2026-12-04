import AVFoundation
import Foundation
import Observation
import PaperTackCore
import PaperTackStore
import SwiftUI

/// Records audio into a notebook or document, and plays its recordings back.
///
/// The microphone is asked for the first time Record Audio is chosen. A
/// recording is made to a temporary M4A (AAC, mono) and kept in the library
/// only once it has stopped and been written there; until then nothing in
/// the library names it. Closing the document stops and keeps it.
@MainActor @Observable
final class DocumentAudio {
    enum RecorderState: Equatable {
        case idle
        case recording(since: Date)
        case saving
    }

    let itemID: ItemID
    private let session: LibrarySession
    private(set) var recorderState: RecorderState = .idle
    private(set) var recordings: [Recording] = []
    /// The recording playing now, if any.
    private(set) var playing: Recording.ID?
    /// Playing with the notes: the page shows the ink written by the moment
    /// playing (`RecordingReplayOverlay`).
    private(set) var isReplaying = false
    private(set) var isPaused = false
    /// Something to tell the person (microphone refused, a failure), once.
    var problem: String?

    private var recorder: AVAudioRecorder?
    private var file: URL?
    private var player: AVAudioPlayer?
    private var finished: PlayerFinished?
    private var clock: Task<Void, Never>?

    init(itemID: ItemID, session: LibrarySession) {
        self.itemID = itemID
        self.session = session
    }

    var isRecording: Bool {
        if case .recording = recorderState { return true }
        return false
    }

    private var store: LibraryStore? { session.environment?.store }

    func refresh() async {
        recordings = (try? await store?.recordings(of: itemID)) ?? recordings
    }

    // MARK: Recording

    func startRecording() async {
        guard recorderState == .idle else { return }
        stopPlaying()
        #if DEBUG
        // UI tests: a file stands in for the microphone, which the Simulator
        // cannot be made to hear.
        if Self.debugRecordingFile != nil {
            recorderState = .recording(since: Date())
            return
        }
        #endif
        guard await Self.microphoneAllowed() else {
            problem = L10n.recordingMicrophoneDenied
            return
        }
        do {
            #if os(iOS)
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try audioSession.setActive(true)
            #endif
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackRecording-\(UUID().uuidString).m4a")
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ])
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            file = url
            recorderState = .recording(since: Date())
        } catch {
            problem = L10n.recordingFailed
            deactivateSession()
        }
    }

    /// Stops the recording and keeps it in the library.
    func stopRecording() async {
        guard case .recording(let since) = recorderState else { return }
        recorderState = .saving
        let recorded = file
        recorder?.stop()
        recorder = nil
        file = nil
        deactivateSession()
        #if DEBUG
        let url = Self.debugRecordingCopy() ?? recorded
        #else
        let url = recorded
        #endif
        defer { recorderState = .idle }
        guard let url else { return }
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            guard let store else { throw CancellationError() }
            let data = try Data(contentsOf: url)
            let duration = (try? AVAudioPlayer(contentsOf: url).duration) ?? 0
            _ = try await store.addRecording(data, duration: duration,
                                             named: L10n.recordingName(recordings.count + 1), startedAt: since, to: itemID)
            await refresh()
        } catch {
            problem = L10n.recordingFailed
        }
    }

    // MARK: Playing

    func togglePlay(_ recording: Recording) async {
        if playing == recording.id {
            stopPlaying()
            return
        }
        await play(recording)
    }

    /// Plays `recording` with the notes: from the start, the page showing the
    /// ink written by the moment playing.
    func replay(_ recording: Recording) async {
        await play(recording)
        if playing == recording.id { isReplaying = true }
    }

    private func play(_ recording: Recording) async {
        stopPlaying()
        guard recorderState == .idle, let store else {
            problem = L10n.recordingCannotPlay
            return
        }
        if (try? await store.audioIsOnlyInICloud(recording)) == true {
            // Made on another device and not here yet: say so, and fetch it.
            problem = L10n.recordingInICloud
            if let sync = session.sync { Task { await sync.download(itemID) } }
            return
        }
        guard let url = try? await store.audioURL(of: recording) else {
            problem = L10n.recordingCannotPlay
            return
        }
        do {
            #if os(iOS)
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            #endif
            let player = try AVAudioPlayer(contentsOf: url)
            let finished = PlayerFinished { [weak self] in
                Task { @MainActor in
                    guard let self, self.playing == recording.id else { return }
                    self.stopPlaying()
                }
            }
            player.delegate = finished
            guard player.play() else { throw CocoaError(.fileReadUnknown) }
            self.player = player
            self.finished = finished
            playing = recording.id
            startClock()
        } catch {
            problem = L10n.recordingCannotPlay
        }
    }

    /// Pauses the recording playing, or carries on from where it paused.
    func togglePause() {
        guard let player else { return }
        if isPaused {
            isPaused = !player.play()
        } else {
            player.pause()
            isPaused = true
        }
        playbackTime = player.currentTime
    }

    /// Plays from `offset` seconds into the recording playing.
    func seek(to offset: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(0, offset), player.duration)
        playbackTime = player.currentTime
        if isPaused { isPaused = !player.play() }
    }

    /// The recording playing, if any.
    var playingRecording: Recording? { playing.flatMap { id in recordings.first { $0.id == id } } }

    /// The moment of writing the replay has reached: the recording's start
    /// and how far it has played. Nil when nothing plays with the notes.
    var replayMoment: Date? {
        guard isReplaying, let recording = playingRecording else { return nil }
        return recording.createdAt.addingTimeInterval(playbackTime)
    }

    func stopPlaying() {
        clock?.cancel()
        clock = nil
        playbackTime = 0
        player?.stop()
        player = nil
        finished = nil
        isReplaying = false
        isPaused = false
        if playing != nil {
            playing = nil
            deactivateSession()
        }
    }

    /// How far the recording playing now has got, in seconds. Kept four
    /// times a second while it plays, so the views showing it (the playback
    /// bar, the replayed ink and its accessibility value) update through
    /// observation rather than each on a timer of its own.
    private(set) var playbackTime: TimeInterval = 0

    private func startClock() {
        clock?.cancel()
        playbackTime = player?.currentTime ?? 0
        clock = Task { [weak self] in
            while !Task.isCancelled, let self, let player = self.player {
                self.playbackTime = player.currentTime
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func delete(_ recording: Recording) async {
        if playing == recording.id { stopPlaying() }
        do {
            try await store?.deleteRecording(recording.id, of: itemID)
        } catch {
            problem = L10n.recordingFailed
        }
        await refresh()
    }

    private func deactivateSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private static func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .denied: false
        case .undetermined: await AVAudioApplication.requestRecordPermission()
        @unknown default: false
        }
    }

    #if DEBUG
    /// A copy of the stand-in file, as if it had just been recorded.
    private static func debugRecordingCopy() -> URL? {
        guard let stand = debugRecordingFile else { return nil }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackRecording-\(UUID().uuidString).m4a")
        return (try? FileManager.default.copyItem(at: stand, to: copy)) != nil ? copy : nil
    }

    private static var debugRecordingFile: URL? {
        guard let path = UserDefaults.standard.string(forKey: "PaperTackDebugRecordingFile"), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }
    #endif

    static func clock(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds.rounded(.down))).formatted(.time(pattern: .minuteSecond))
    }
}

/// Tells the model when a recording has played to its end.
private final class PlayerFinished: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let done: @Sendable () -> Void
    init(_ done: @escaping @Sendable () -> Void) { self.done = done }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { done() }
}

/// What a document screen shows for its audio: the capsule while recording
/// (with Stop), the list of recordings, and anything to tell the person.
struct DocumentAudioPresentation: ViewModifier {
    let audio: DocumentAudio
    @Binding var isShowingRecordings: Bool
    /// The document is read only: its recordings play, and are not deleted.
    var isReadOnly = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if case .recording(let since) = audio.recorderState {
                    RecordingCapsule(since: since) { Task { await audio.stopRecording() } }
                        .padding(.bottom, Theme.Space.xxxl * 2)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if audio.isReplaying, let recording = audio.playingRecording, !isShowingRecordings {
                    PlaybackCapsule(audio: audio, recording: recording)
                        .padding(.bottom, Theme.Space.xxxl * 2)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(isPresented: $isShowingRecordings) { RecordingsSheet(audio: audio, isReadOnly: isReadOnly) }
            .alert(audio.problem ?? "", isPresented: Binding(get: { audio.problem != nil }, set: { if !$0 { audio.problem = nil } })) {
                Button(L10n.ok, role: .cancel) {}
            }
            .task { await audio.refresh() }
            .onDisappear {
                audio.stopPlaying()
                Task { await audio.stopRecording() }
            }
    }
}

/// While a recording plays with the notes: its name, how far it has played,
/// Pause (or Play) and Stop.
private struct PlaybackCapsule: View {
    let audio: DocumentAudio
    let recording: Recording

    var body: some View {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: "waveform").foregroundStyle(Theme.accent)
            Text(verbatim: "\(recording.name) · \(DocumentAudio.clock(audio.playbackTime)) / \(DocumentAudio.clock(recording.duration))")
                .font(.app(.callout)).monospacedDigit().lineLimit(1)
            Button { audio.togglePause() } label: {
                Label(audio.isPaused ? L10n.recordingPlay : L10n.recordingPause,
                      systemImage: audio.isPaused ? "play.fill" : "pause.fill")
                    .labelStyle(.iconOnly).frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityValue(audio.isPaused ? L10n.recordingPaused : L10n.recordingPlaying)
            .accessibilityIdentifier("playback-pause")
            Button { audio.stopPlaying() } label: {
                Label(L10n.recordingStop, systemImage: "stop.fill").labelStyle(.iconOnly).frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("playback-stop")
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.xs)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("playback-capsule")
    }
}

/// A red dot, the time recorded so far, and Stop.
private struct RecordingCapsule: View {
    let since: Date
    let stop: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.sm) {
            Circle().fill(Theme.danger).frame(width: 10, height: 10)
            TimelineView(.periodic(from: since, by: 1)) { context in
                Text(L10n.recordingLive(DocumentAudio.clock(context.date.timeIntervalSince(since))))
                    .font(.app(.callout)).monospacedDigit()
            }
            Button(action: stop) {
                Label(L10n.recordingStop, systemImage: "stop.fill").labelStyle(.iconOnly)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("recording-stop")
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.xs)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recording-capsule")
    }
}
