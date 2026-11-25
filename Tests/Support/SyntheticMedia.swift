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
}
