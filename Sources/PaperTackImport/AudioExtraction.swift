import AVFoundation
import Foundation

/// The sound of a video, or an audio file, written again as AAC in an M4A
/// file, by the system's own encoder.
///
/// Not MP3: Apple's frameworks have no MP3 encoder, and bringing one in
/// (LAME) is a licensing decision, not a technical one.
///
/// Read and written sample by sample (`AVAssetReader` into `AVAssetWriter`),
/// not by `AVAssetExportSession`, so it says how far it has got and stops
/// as soon as it is cancelled; and its callback API is deprecated on macOS
/// 15 while this package still supports 14. The source is only read.
public enum AudioExtraction {
    public enum Failure: Error, Equatable, Sendable {
        /// There is no sound in the file to take.
        case noAudio
        /// AVFoundation could not read the file or write the sound.
        case unreadable
    }

    /// Whether the file at `url` has sound AVFoundation can read.
    public static func hasAudio(_ url: URL) async -> Bool {
        (try? await MediaInspection.inspect(at: url))?.hasAudio ?? false
    }

    /// Writes the sound of `source` to `destination`, an `.m4a` that does
    /// not exist yet, as AAC: mono or stereo as the source is, at its own
    /// sample rate where AAC takes it. The file's own title, artist, album
    /// and cover go with it. `progress` hears how far it has got, 0 to 1.
    ///
    /// Cancelling the task stops it, removes what was written, and throws
    /// `CancellationError`. Any other failure removes it too.
    public static func writeM4A(from source: URL, to destination: URL,
                                progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let asset = AVURLAsset(url: source)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Failure.unreadable
        }
        guard !tracks.isEmpty else { throw Failure.noAudio }
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let format = try? await tracks[0].load(.formatDescriptions).first
        let description = format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let channels = min(max(Int(description?.mChannelsPerFrame ?? 2), 1), 2)
        // AAC takes 8 to 48 kHz; anything above is written at 44.1 kHz.
        let sourceRate = description?.mSampleRate ?? 44_100
        let rate = (8_000...48_000).contains(sourceRate) ? sourceRate : 44_100
        let info = try? await MediaInspection.inspect(asset)

        do {
            nonisolated(unsafe) let reader = try AVAssetReader(asset: asset)
            nonisolated(unsafe) let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: channels,
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw Failure.unreadable }
            reader.add(output)

            nonisolated(unsafe) let writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
            nonisolated(unsafe) let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: channels,
                // The encoder picks a bit rate it takes at this sample rate. A
                // fixed 96 kbps was refused on iOS for 22.05 kHz mono (system
                // speech, many voice memos): "AudioCodecInitialize failed".
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ])
            input.expectsMediaDataInRealTime = false
            writer.metadata = tags(info)
            guard writer.canAdd(input) else { throw Failure.unreadable }
            writer.add(input)
            guard reader.startReading(), writer.startWriting() else { throw Failure.unreadable }
            writer.startSession(atSourceTime: .zero)

            // Fed as the writer asks, on a queue of its own: reading a sample
            // blocks, and blocking Swift's few cooperative threads with it
            // deadlocked the test suite once several ran at once.
            let run = Run()
            let outcome: Run.Outcome = await withTaskCancellationHandler {
                await withCheckedContinuation { (finished: CheckedContinuation<Run.Outcome, Never>) in
                    run.whenFinished { finished.resume(returning: $0) }
                    input.requestMediaDataWhenReady(on: DispatchQueue(label: "PaperTack.audio-extraction")) {
                        while input.isReadyForMoreMediaData {
                            if run.isCancelled { return run.finish(.cancelled) }
                            guard let buffer = output.copyNextSampleBuffer() else {
                                return run.finish(reader.status == .completed ? .done : .failed)
                            }
                            guard input.append(buffer) else { return run.finish(.failed) }
                            let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                            if duration > 0, time.isFinite { progress(min(max(time / duration, 0), 1)) }
                        }
                    }
                }
            } onCancel: {
                run.cancel()
            }
            switch outcome {
            case .done:
                input.markAsFinished()
                await writer.finishWriting()
                guard writer.status == .completed else { throw Failure.unreadable }
            case .cancelled:
                reader.cancelReading()
                writer.cancelWriting()
                throw CancellationError()
            case .failed:
                reader.cancelReading()
                writer.cancelWriting()
                throw Failure.unreadable
            }
            progress(1)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw (error is CancellationError || error is Failure) ? error : Failure.unreadable
        }
    }

    /// One extraction's state between the caller and the writer's queue:
    /// whether it was cancelled, and its one ending.
    private final class Run: @unchecked Sendable {
        enum Outcome: Sendable { case done, cancelled, failed }
        private let lock = NSLock()
        private var cancelled = false
        private var ended = false
        private var onFinish: (@Sendable (Outcome) -> Void)?

        var isCancelled: Bool { lock.withLock { cancelled } }

        /// What to do with the ending, set before the writer asks for data.
        func whenFinished(_ callback: @escaping @Sendable (Outcome) -> Void) {
            lock.withLock { onFinish = callback }
        }

        /// Seen by the writer's queue at its next sample.
        func cancel() {
            lock.withLock { cancelled = true }
        }

        func finish(_ outcome: Outcome) {
            let callback: (@Sendable (Outcome) -> Void)? = lock.withLock {
                guard !ended else { return nil }
                ended = true
                return onFinish
            }
            callback?(outcome)
        }
    }

    /// The source's own title, artist, album and cover, as the M4A carries them.
    private static func tags(_ info: MediaInfo?) -> [AVMetadataItem] {
        guard let info else { return [] }
        func item(_ identifier: AVMetadataIdentifier, _ value: (any NSCopying & NSObjectProtocol)?,
                  _ dataType: CFString) -> AVMetadataItem? {
            guard let value else { return nil }
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value
            item.dataType = dataType as String
            return item
        }
        return [
            item(.commonIdentifierTitle, info.title.map { $0 as NSString }, kCMMetadataBaseDataType_UTF8),
            item(.commonIdentifierArtist, info.artist.map { $0 as NSString }, kCMMetadataBaseDataType_UTF8),
            item(.commonIdentifierAlbumName, info.albumName.map { $0 as NSString }, kCMMetadataBaseDataType_UTF8),
            item(.commonIdentifierArtwork, info.artwork.map { $0 as NSData }, kCMMetadataBaseDataType_RawData),
        ].compactMap { $0 }
    }
}
