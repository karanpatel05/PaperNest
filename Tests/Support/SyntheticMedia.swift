import AVFoundation
import CoreVideo
import Foundation

/// Generated media with more than one track; no real recording is used.
public enum SyntheticMedia {
    /// A QuickTime movie with a picture and sound: flat grey frames over a
    /// silent mono AAC track, `seconds` long. Written by the system's own
    /// encoders, the two tracks fed side by side as the writer asks for them.
    public static func movieWithSound(seconds: Double = 3, framesPerSecond: Int32 = 10) async throws -> Data {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SyntheticMovie-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let wave = directory.appendingPathComponent("sound.wav")
        let movie = directory.appendingPathComponent("movie.mov")
        try SyntheticDocuments.wavAudio(seconds: seconds, sampleRate: 44_100).write(to: wave)

        let sound = AVURLAsset(url: wave)
        guard let track = try await sound.loadTracks(withMediaType: .audio).first else {
            throw SyntheticDocuments.FixtureError.couldNotWrite
        }
        nonisolated(unsafe) let reader = try AVAssetReader(asset: sound)
        nonisolated(unsafe) let samples = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(samples)

        nonisolated(unsafe) let writer = try AVAssetWriter(outputURL: movie, fileType: .mov)
        nonisolated(unsafe) let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        nonisolated(unsafe) let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        video.expectsMediaDataInRealTime = false
        audio.expectsMediaDataInRealTime = false
        nonisolated(unsafe) let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video,
                                                                             sourcePixelBufferAttributes: nil)
        writer.add(video)
        writer.add(audio)
        guard reader.startReading(), writer.startWriting() else {
            throw writer.error ?? reader.error ?? SyntheticDocuments.FixtureError.couldNotWrite
        }
        writer.startSession(atSourceTime: .zero)

        let frameCount = Int(seconds * Double(framesPerSecond))
        final class Count: @unchecked Sendable { var value = 0; var videoDone = false; var audioDone = false }
        let made = Count()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            group.enter()
            group.enter()
            video.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic-movie-video")) {
                while video.isReadyForMoreMediaData, made.value < frameCount {
                    var buffer: CVPixelBuffer?
                    CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA,
                                        [kCVPixelBufferCGImageCompatibilityKey: true] as CFDictionary, &buffer)
                    guard let buffer else { break }
                    CVPixelBufferLockBaseAddress(buffer, [])
                    memset(CVPixelBufferGetBaseAddress(buffer), Int32(60 + made.value % 8 * 20),
                           CVPixelBufferGetBytesPerRow(buffer) * 64)
                    CVPixelBufferUnlockBaseAddress(buffer, [])
                    frames.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(made.value),
                                                                       timescale: framesPerSecond))
                    made.value += 1
                }
                if made.value >= frameCount, !made.videoDone {
                    made.videoDone = true
                    video.markAsFinished()
                    group.leave()
                }
            }
            audio.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic-movie-audio")) {
                while audio.isReadyForMoreMediaData, !made.audioDone {
                    guard let buffer = samples.copyNextSampleBuffer() else {
                        made.audioDone = true
                        audio.markAsFinished()
                        group.leave()
                        return
                    }
                    audio.append(buffer)
                }
            }
            group.notify(queue: .global()) { done.resume() }
        }
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return try Data(contentsOf: movie)
    }

    /// `text` read aloud by the system's own voice for `language`, as a CAF
    /// file: generated speech, nobody's recording. For transcription tests,
    /// which compare stable words, never the exact text.
    public static func spokenAudio(_ text: String, language: String = "en-US") async throws -> Data {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SyntheticSpeech-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("spoken.caf")
        try await speak(text, language: language, to: url)
        return try Data(contentsOf: url)
    }

    /// The synthesiser's callback is made here, outside any actor: it is
    /// called on the synthesiser's own queue.
    private nonisolated static func speak(_ text: String, language: String, to url: URL) async throws {
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        let writer = SpeechFile(url: url)
        await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
            writer.whenDone { finished.resume() }
            synthesizer.write(utterance) { writer.take($0) }
        }
        withExtendedLifetime(synthesizer) {}
        guard writer.wroteAnything else { throw SyntheticDocuments.FixtureError.couldNotWrite }
    }

    /// Writes the synthesiser's buffers to a file until it sends an empty one.
    private final class SpeechFile: @unchecked Sendable {
        private let url: URL
        private let lock = NSLock()
        private var file: AVAudioFile?
        private var finished = false
        private var done: (@Sendable () -> Void)?
        private(set) var wroteAnything = false

        init(url: URL) { self.url = url }

        func whenDone(_ callback: @escaping @Sendable () -> Void) { lock.withLock { done = callback } }

        func take(_ buffer: AVAudioBuffer) {
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            let callback: (@Sendable () -> Void)? = lock.withLock {
                if pcm.frameLength == 0 {
                    guard !finished else { return nil }
                    finished = true
                    file = nil
                    return done
                }
                if file == nil {
                    file = try? AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                            commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                if (try? file?.write(from: pcm)) != nil { wroteAnything = true }
                return nil
            }
            callback?()
        }
    }
}

