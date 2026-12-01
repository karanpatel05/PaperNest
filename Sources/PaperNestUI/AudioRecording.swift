import AVFoundation
import Foundation
import Observation
import PaperNestCore
import PaperNestStore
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
    /// Something to tell the person (microphone refused, a failure), once.
    var problem: String?

    private var recorder: AVAudioRecorder?
    private var file: URL?
    private var player: AVAudioPlayer?
    private var finished: PlayerFinished?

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
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestRecording-\(UUID().uuidString).m4a")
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
        guard case .recording = recorderState else { return }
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
                                             named: L10n.recordingName(recordings.count + 1), to: itemID)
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
        stopPlaying()
        guard recorderState == .idle, let store, let url = try? await store.audioURL(of: recording) else {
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
        } catch {
            problem = L10n.recordingCannotPlay
        }
    }

    func stopPlaying() {
        player?.stop()
        player = nil
        finished = nil
        if playing != nil {
            playing = nil
            deactivateSession()
        }
    }

    /// How far the recording playing now has got, in seconds.
    var playbackTime: TimeInterval { player?.currentTime ?? 0 }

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
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestRecording-\(UUID().uuidString).m4a")
        return (try? FileManager.default.copyItem(at: stand, to: copy)) != nil ? copy : nil
    }

    private static var debugRecordingFile: URL? {
        guard let path = UserDefaults.standard.string(forKey: "PaperNestDebugRecordingFile"), !path.isEmpty else { return nil }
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

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if case .recording(let since) = audio.recorderState {
                    RecordingCapsule(since: since) { Task { await audio.stopRecording() } }
                        .padding(.bottom, Theme.Space.xxxl * 2)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(isPresented: $isShowingRecordings) { RecordingsSheet(audio: audio) }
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
