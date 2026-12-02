import AVFoundation
import Foundation
import PaperTackCore
import Speech

/// What was said in a recording, recognised **on this device**: the audio is
/// never sent anywhere. The first time a language is used, the system may
/// download Apple's speech model for it; that downloads a model, it does not
/// upload the recording.
///
/// iOS 26 and macOS 26 (`SpeechAnalyzer`). `SpeechTranscriber` is used where
/// the device has it, `DictationTranscriber` otherwise. The iOS Simulator has
/// neither working (measured 2026-11-25: `SpeechTranscriber.isAvailable` is
/// false, and the dictation model offers no audio format), so it reports
/// `unavailable`. No speech permission is asked for: analysing a file needs
/// none (measured on macOS 26).
public enum Transcription {
    public enum Failure: Error, Equatable, Sendable {
        /// This device or system cannot recognise speech on the device.
        case unavailable
        /// There is no on-device recognition for this language.
        case unsupportedLanguage
        /// The language's model is not installed and could not be fetched.
        case modelUnavailable
        /// The audio could not be read.
        case unreadable
    }

    /// How far it has got.
    public enum Phase: Sendable, Equatable {
        /// Getting the language's model ready, downloading it the first time.
        case preparingModel
        /// Recognising, 0 to 1 through the recording.
        case transcribing(Double)
    }

    /// Whether this system can transcribe at all (iOS 26, macOS 26). A device
    /// may still lack it; `transcribe` then says `unavailable`.
    public static var systemSupportsTranscription: Bool {
        if #available(iOS 26, macOS 26, *) { true } else { false }
    }

    /// Recognises what is said in `audio`, a file `AVAudioFile` reads (M4A,
    /// WAVE, CAF…), in `language`, and returns it in the recogniser's short
    /// pieces, each with its time (`TranscriptLines.lines` joins them). No
    /// speech gives no pieces. Cancelling the task stops it and throws
    /// `CancellationError`.
    public static func transcribe(_ audio: URL, language: Locale,
                                  progress: @escaping @Sendable (Phase) -> Void = { _ in }) async throws
        -> [TranscriptLines.Piece] {
        guard #available(iOS 26, macOS 26, *) else { throw Failure.unavailable }
        if SpeechTranscriber.isAvailable {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else {
                throw Failure.unsupportedLanguage
            }
            let module = SpeechTranscriber(locale: locale, preset: .timeIndexedTranscriptionWithAlternatives)
            return try await Engine.run(module, locale: locale, audio: audio, progress: progress) {
                String($0.text.characters)
            }
        }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) else {
            throw Failure.unsupportedLanguage
        }
        let module = DictationTranscriber(locale: locale, preset: .timeIndexedLongDictation)
        return try await Engine.run(module, locale: locale, audio: audio, progress: progress) {
            String($0.text.characters)
        }
    }
}

@available(iOS 26, macOS 26, *)
private enum Engine {
    static func run<Module: SpeechModule>(_ module: Module, locale: Locale, audio: URL,
                                          progress: @escaping @Sendable (Transcription.Phase) -> Void,
                                          text: @escaping @Sendable (Module.Result) -> String) async throws
        -> [TranscriptLines.Piece] {
        try await prepareModel(module, locale: locale, progress: progress)

        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: audio) } catch { throw Transcription.Failure.unreadable }
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module],
                                                                         considering: file.processingFormat) else {
            throw Transcription.Failure.unavailable
        }
        guard let input = ConvertedAudio(file: file, to: format) else { throw Transcription.Failure.unreadable }

        progress(.transcribing(0))
        let analyzer = SpeechAnalyzer(modules: [module])
        let collected = Task {
            var pieces: [TranscriptLines.Piece] = []
            for try await result in module.results {
                let range = result.range
                let piece = TranscriptLines.Piece(start: range.start.seconds, end: range.end.seconds, text: text(result))
                pieces.append(piece)
                if duration > 0, piece.end.isFinite { progress(.transcribing(min(max(piece.end / duration, 0), 1))) }
            }
            return pieces
        }
        do {
            try await withTaskCancellationHandler {
                if let last = try await analyzer.analyzeSequence(input) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
            try Task.checkCancellation()
            let pieces = try await collected.value
            progress(.transcribing(1))
            return pieces
        } catch {
            collected.cancel()
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw (error as? Transcription.Failure) ?? Transcription.Failure.unreadable
        }
    }

    /// Makes sure the language's model is on the device, fetching it the
    /// first time.
    static func prepareModel(_ module: some SpeechModule, locale: Locale,
                             progress: @escaping @Sendable (Transcription.Phase) -> Void) async throws {
        switch await AssetInventory.status(forModules: [module]) {
        case .installed:
            return
        case .unsupported:
            throw Transcription.Failure.unsupportedLanguage
        case .supported, .downloading:
            progress(.preparingModel)
            // Some systems take the model only for a reserved language.
            _ = try? await AssetInventory.reserve(locale: locale)
            do {
                try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw Transcription.Failure.modelUnavailable
            }
            guard await AssetInventory.status(forModules: [module]) == .installed else {
                throw Transcription.Failure.modelUnavailable
            }
        @unknown default:
            throw Transcription.Failure.unavailable
        }
    }
}

/// The audio file, read and converted chunk by chunk as the analyzer asks
/// for it: never all in memory, and never read ahead of what is wanted.
@available(iOS 26, macOS 26, *)
private struct ConvertedAudio: AsyncSequence, Sendable {
    typealias Element = AnalyzerInput
    let source: Source

    init?(file: AVAudioFile, to format: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return nil }
        source = Source(file: file, converter: converter, format: format)
    }

    func makeAsyncIterator() -> Iterator { Iterator(source: source) }

    struct Iterator: AsyncIteratorProtocol {
        let source: Source
        mutating func next() async throws -> AnalyzerInput? { try source.next() }
    }

    /// Read one at a time, by whoever iterates; not shared.
    final class Source: @unchecked Sendable {
        private let file: AVAudioFile
        private let converter: AVAudioConverter
        private let format: AVAudioFormat
        private var drained = false
        private static let chunk: AVAudioFrameCount = 16_384

        init(file: AVAudioFile, converter: AVAudioConverter, format: AVAudioFormat) {
            self.file = file
            self.converter = converter
            self.format = format
        }

        func next() throws -> AnalyzerInput? {
            try Task.checkCancellation()
            while file.framePosition < file.length {
                guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: Self.chunk) else {
                    throw Transcription.Failure.unreadable
                }
                do { try file.read(into: input, frameCount: Self.chunk) } catch { throw Transcription.Failure.unreadable }
                guard input.frameLength > 0 else { break }
                if let output = try convert(input), output.frameLength > 0 { return AnalyzerInput(buffer: output) }
            }
            // The converter may still hold the last few samples.
            guard !drained else { return nil }
            drained = true
            if let output = try convert(nil), output.frameLength > 0 { return AnalyzerInput(buffer: output) }
            return nil
        }

        /// Converts `input`, or with nil empties the converter at the end.
        private func convert(_ input: AVAudioPCMBuffer?) throws -> AVAudioPCMBuffer? {
            let frames = Double(input?.frameLength ?? Self.chunk)
            let capacity = AVAudioFrameCount(frames * format.sampleRate / file.processingFormat.sampleRate) + 1_024
            guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
            let feed = Feed(input)
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, outStatus in feed.next(outStatus) }
            if status == .error { throw Transcription.Failure.unreadable }
            return output
        }
    }

    /// Hands the converter one buffer, then says there is no more for now,
    /// or, at the end, that the stream has ended.
    private final class Feed: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        private let atEnd: Bool
        init(_ buffer: AVAudioPCMBuffer?) {
            self.buffer = buffer
            atEnd = buffer == nil
        }
        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            if let given = buffer {
                buffer = nil
                status.pointee = .haveData
                return given
            }
            status.pointee = atEnd ? .endOfStream : .noDataNow
            return nil
        }
    }
}
