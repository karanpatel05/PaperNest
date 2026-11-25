import Foundation
import Observation
import PaperNestCore
import PaperNestImport
import PaperNestStore
import SwiftUI
import UniformTypeIdentifiers

/// What a media file's Info sheet offers to do with its sound, if anything.
enum AudioExtractionOffer: Equatable {
    /// A video with sound: its sound as an M4A.
    case extract
    /// Audio in another form (WAVE, AIFF, MP3, Core Audio…): as an M4A.
    case convert

    var title: String { self == .extract ? L10n.audioExtract : L10n.audioConvert }

    /// What `file` gets: a video only if it has sound, audio only if it is
    /// not already MPEG-4 audio, and nothing AVFoundation cannot read.
    static func `for`(_ file: URL, uti: String) async -> AudioExtractionOffer? {
        guard let type = UTType(uti) else { return nil }
        let offer: AudioExtractionOffer
        if type.conforms(to: .movie) {
            offer = .extract
        } else if type.conforms(to: .audio), !type.conforms(to: .mpeg4Audio) {
            offer = .convert
        } else {
            return nil
        }
        return await AudioExtraction.hasAudio(file) ? offer : nil
    }

    /// The new item's name: "Harbour clip (Audio)", "Walk (M4A)".
    func name(for itemName: String) -> String {
        self == .extract ? L10n.audioExtractedName(itemName) : "\(itemName) (M4A)"
    }
}

/// One extraction at a time: how far it has got, then what came of it.
@MainActor @Observable final class AudioExtractionJob {
    private(set) var progress: Double?
    private(set) var result: String?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Writes the sound of `source` as an M4A and adds it to the library
    /// beside the item it came from. The original is only read.
    func start(_ offer: AudioExtractionOffer, from source: URL, for summary: LibraryStore.ItemSummary,
               in session: LibrarySession) {
        guard work == nil, let store = session.environment?.store else { return }
        progress = 0
        result = nil
        let name = offer.name(for: summary.item.name)
        let folder = summary.item.folderID
        work = Task {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("PaperNestAudio-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let safeName = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                let output = directory.appendingPathComponent(safeName).appendingPathExtension("m4a")
                // The job lives until its work ends: the work holds it.
                try await AudioExtraction.writeM4A(from: source, to: output) { value in
                    Task { @MainActor in
                        if self.progress != nil { self.progress = value }
                    }
                }
                let item = try await FileItemImporter(store: store).importFile(at: output, into: folder)
                session.didChange()
                result = L10n.audioSaved(item.name)
            } catch is CancellationError {
                result = nil
            } catch AudioExtraction.Failure.noAudio {
                result = L10n.audioNoSound
            } catch {
                result = L10n.audioFailed
            }
            progress = nil
            work = nil
        }
    }

    func cancel() {
        work?.cancel()
    }
}

/// Extract Audio or Convert to M4A in a media file's Info sheet: the button,
/// then progress with Cancel, then where the new file went.
///
/// The job is the sheet's, not the row's, and the sheet cancels it when it
/// closes. In a `Form` each view of this `Group` is a row of its own, so the
/// button's row disappears the moment progress replaces it: a cancel tied
/// to the row stopped every extraction as it began (seen on iPhone).
struct AudioExtractionRow: View {
    let offer: AudioExtractionOffer
    let source: URL
    let summary: LibraryStore.ItemSummary
    let job: AudioExtractionJob
    @Environment(LibrarySession.self) private var session

    var body: some View {
        Group {
            if let progress = job.progress {
                HStack(spacing: Theme.Space.sm) {
                    ProgressView(value: progress) {
                        Text(L10n.audioWorking).font(.app(.footnote))
                    }
                    .accessibilityIdentifier("file-extract-progress")
                    Button(L10n.cancel, role: .cancel) { job.cancel() }
                        .accessibilityIdentifier("file-extract-cancel")
                }
            } else {
                Button { job.start(offer, from: source, for: summary, in: session) } label: {
                    Label(offer.title, systemImage: "waveform")
                }
                .accessibilityIdentifier("file-extract-audio")
            }
            if let result = job.result {
                Text(result)
                    .font(.app(.footnote))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("file-extract-result")
            }
        }
    }
}
