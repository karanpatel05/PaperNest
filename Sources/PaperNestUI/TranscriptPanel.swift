import CoreTransferable
import Foundation
import Observation
import PaperNestCore
import PaperNestImport
import PaperNestStore
import SwiftUI
import UniformTypeIdentifiers

/// A recording's transcript as the panel shows it: loaded from the library,
/// made on the device, corrected line by line, and kept.
@MainActor @Observable final class TranscriptModel {
    enum Phase: Equatable { case preparing, transcribing(Double) }

    private(set) var transcript: Transcript?
    private(set) var loaded = false
    /// Set while transcribing.
    private(set) var phase: Phase?
    /// Why the last attempt gave nothing.
    private(set) var message: String?
    /// The words in each line's field, typed but perhaps not yet kept.
    var drafts: [String] = []
    /// Choosing a language again over an existing transcript.
    var isRedoing = false
    @ObservationIgnored private var work: Task<Void, Never>?

    func load(_ itemID: ItemID, from store: LibraryStore) async {
        transcript = try? await store.transcript(of: itemID)
        drafts = transcript?.lines.map(\.text) ?? []
        loaded = true
    }

    /// Makes the transcript on the device: a copy of the file, its sound as
    /// an M4A, then recognised; kept only once it has words.
    func transcribe(_ summary: LibraryStore.ItemSummary, language: String, store: LibraryStore) {
        guard work == nil, let payload = summary.file else { return }
        phase = .preparing
        message = nil
        work = Task {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("PaperNestTranscript-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let copy = try await FileKind.prepareTemporaryCopy(of: payload, in: store)
                let audio = directory.appendingPathComponent("audio.m4a")
                try await AudioExtraction.writeM4A(from: copy.url, to: audio)
                let pieces = try await Transcription.transcribe(audio, language: Locale(identifier: language)) { step in
                    Task { @MainActor in
                        guard self.phase != nil else { return }
                        switch step {
                        case .preparingModel: self.phase = .preparing
                        case .transcribing(let done): self.phase = .transcribing(done)
                        }
                    }
                }
                let lines = TranscriptLines.lines(from: pieces)
                if lines.isEmpty {
                    message = L10n.transcriptNoSpeech
                } else {
                    let made = Transcript(locale: language, lines: lines)
                    try await store.saveTranscript(made, for: summary.id)
                    transcript = made
                    drafts = lines.map(\.text)
                    isRedoing = false
                }
            } catch is CancellationError {
                message = nil
            } catch let failure as Transcription.Failure {
                switch failure {
                case .unavailable: message = L10n.transcriptUnavailable
                case .unsupportedLanguage: message = L10n.transcriptUnsupported
                case .modelUnavailable: message = L10n.transcriptModelUnavailable
                case .unreadable: message = L10n.transcriptFailed
                }
            } catch AudioExtraction.Failure.noAudio {
                message = L10n.transcriptNoSpeech
            } catch {
                message = L10n.transcriptFailed
            }
            phase = nil
            work = nil
        }
    }

    func cancel() {
        work?.cancel()
    }

    /// Keeps the line's typed words, if they changed. The line counts as
    /// corrected only once the library has them.
    func keepLine(_ index: Int, of itemID: ItemID, in store: LibraryStore) async {
        guard let transcript, transcript.lines.indices.contains(index), drafts.indices.contains(index) else { return }
        let typed = drafts[index].trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != transcript.lines[index].text else { return }
        if let kept = try? await store.setTranscriptLine(index, to: typed, of: itemID) {
            self.transcript = kept
        }
    }

    /// Keeps every line typed but not yet kept: on Done, and when the panel goes.
    func keepAll(of itemID: ItemID, in store: LibraryStore) async {
        for index in drafts.indices { await keepLine(index, of: itemID, in: store) }
    }

    func delete(of itemID: ItemID, in store: LibraryStore) async {
        guard (try? await store.deleteTranscript(of: itemID)) != nil else { return }
        transcript = nil
        drafts = []
        isRedoing = false
    }
}

/// The transcript as a text file to share: "<name>.txt", a line each with
/// its time.
struct TranscriptText: Transferable {
    let name: String
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { item in
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("PaperNestTranscriptText-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let safe = item.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            let url = directory.appendingPathComponent(safe).appendingPathExtension("txt")
            try item.text.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}

/// The player's transcript, in place of the cover (a video's picture shrinks
/// above it), so the player's controls and time stay in sight below: a line's
/// time plays from there.
struct TranscriptPanel: View {
    let summary: LibraryStore.ItemSummary
    let playback: MediaPlayback
    /// Back to the cover, once typed lines are kept.
    let close: () -> Void
    @Environment(LibrarySession.self) private var session
    @State private var model = TranscriptModel()
    @State private var language = TranscriptPanel.languages.first ?? "en_US"
    @State private var confirmingAgain = false
    @State private var confirmingDelete = false
    @FocusState private var focusedLine: Int?

    /// The device's language when it is not one of PaperNest's own, then
    /// English, French and Spanish.
    static var languages: [String] {
        var seen = Set<String>()
        return ([Locale.current.identifier] + ["en_US", "fr_FR", "es_ES"]).filter { identifier in
            let code = Locale(identifier: identifier).language.languageCode?.identifier ?? identifier
            return seen.insert(code).inserted
        }
    }

    private static func name(of identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    private var store: LibraryStore? { session.environment?.store }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.surface)
        .modifier(TranscriptConfirmations(confirmingAgain: $confirmingAgain, confirmingDelete: $confirmingDelete,
                                          redo: { model.isRedoing = true },
                                          delete: { Task { await deleteTranscript() } }))
        .task {
            guard !model.loaded, let store else { return }
            await model.load(summary.id, from: store)
        }
        .onDisappear {
            model.cancel()
            guard let store else { return }
            let (model, id) = (model, summary.id)
            Task { await model.keepAll(of: id, in: store) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("transcript-panel")
    }

    @ViewBuilder private var content: some View {
        if !model.loaded {
            ProgressView()
        } else if let transcript = model.transcript, !model.isRedoing {
            lines(transcript)
        } else {
            start
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Space.sm) {
            Text(L10n.transcriptTitle)
                .font(.app(.headline))
                .foregroundStyle(Theme.primaryText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.Space.xs)
            if let transcript = model.transcript, !model.isRedoing {
                ShareLink(item: TranscriptText(name: summary.item.name, text: transcript.plainText),
                          preview: SharePreview(summary.item.name)) {
                    Label(L10n.transcriptShare, systemImage: "square.and.arrow.up")
                }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("transcript-share")
                Menu {
                    Button(L10n.transcriptAgain, systemImage: "arrow.clockwise") {
                        if transcript.edited { confirmingAgain = true } else { model.isRedoing = true }
                    }
                    .accessibilityIdentifier("transcript-again")
                    Button(L10n.transcriptDelete, systemImage: "trash", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("transcript-delete")
                } label: {
                    Label(L10n.transcriptOptions, systemImage: "ellipsis.circle")
                }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("transcript-options")
            }
            // Not "Done": the player's own Done is just above.
            Button {
                guard let store else { return close() }
                Task {
                    await model.keepAll(of: summary.id, in: store)
                    close()
                }
            } label: {
                Label(L10n.transcriptHide, systemImage: "xmark.circle.fill")
            }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("transcript-hide")
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.xs)
    }

    // MARK: Before there is a transcript

    private var start: some View {
        Form {
            Section {
                Text(L10n.transcriptPrivacy)
                    .font(.app(.subheadline))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("transcript-privacy")
            }
            Section(L10n.transcriptLanguage) {
                ForEach(Self.languages, id: \.self) { identifier in
                    Button { language = identifier } label: {
                        HStack {
                            Text(verbatim: Self.name(of: identifier)).foregroundStyle(Theme.primaryText)
                            Spacer()
                            if language == identifier {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                    }
                    .disabled(model.phase != nil)
                    .accessibilityAddTraits(language == identifier ? .isSelected : [])
                    .accessibilityIdentifier("transcript-language-\(identifier)")
                }
            }
            Section {
                if let phase = model.phase {
                    working(phase)
                } else {
                    Button { startTranscribing() } label: {
                        Label(L10n.transcriptStart, systemImage: "waveform.and.mic")
                    }
                    .accessibilityIdentifier("transcript-start")
                    if model.isRedoing {
                        Button(L10n.cancel, role: .cancel) { model.isRedoing = false }
                            .accessibilityIdentifier("transcript-redo-cancel")
                    }
                }
                if let message = model.message {
                    Text(message)
                        .font(.app(.footnote))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("transcript-message")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func working(_ phase: TranscriptModel.Phase) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Group {
                switch phase {
                case .preparing:
                    ProgressView { Text(L10n.transcriptPreparing).font(.app(.footnote)) }
                case .transcribing(let done):
                    ProgressView(value: done) { Text(L10n.transcriptWorking).font(.app(.footnote)) }
                }
            }
            .accessibilityIdentifier("transcript-progress")
            Button(L10n.cancel, role: .cancel) { model.cancel() }
                .accessibilityIdentifier("transcript-cancel")
        }
    }

    private func startTranscribing() {
        guard let store else { return }
        model.transcribe(summary, language: language, store: store)
    }

    // MARK: The transcript

    private func lines(_ transcript: Transcript) -> some View {
        let hours = (transcript.lines.last?.end ?? 0) >= 3600
        return ScrollViewReader { reader in
            List {
                Section {
                    ForEach(Array(transcript.lines.enumerated()), id: \.offset) { index, line in
                        row(index, line, current: isCurrent(index, in: transcript), hours: hours)
                            .id(index)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(L10n.transcriptFooter(Self.name(of: transcript.locale)))
                        if transcript.edited { Text(L10n.transcriptEdited) }
                    }
                    .font(.app(.footnote))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("transcript-footer")
                }
            }
            .onChange(of: currentLine(in: transcript)) { _, line in
                guard let line, focusedLine == nil else { return }
                withAnimation { reader.scrollTo(line, anchor: .center) }
            }
        }
    }

    private func row(_ index: Int, _ line: TranscriptLine, current: Bool, hours: Bool) -> some View {
        let time = Transcript.timestamp(line.start, showingHours: hours)
        return HStack(alignment: .firstTextBaseline, spacing: Theme.Space.sm) {
            Button {
                Task { await playback.seek(to: line.start) }
            } label: {
                Text(verbatim: time)
                    .font(.app(.footnote).monospacedDigit().weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.transcriptPlayFrom(time))
            .accessibilityIdentifier("transcript-time-\(index)")
            TextField(L10n.transcriptLineAt(time), text: draft(index), axis: .vertical)
                .font(.app(.body))
                .focused($focusedLine, equals: index)
                .onSubmit { keep(index) }
                .accessibilityLabel(L10n.transcriptLineAt(time))
                .accessibilityIdentifier("transcript-line-\(index)")
        }
        .listRowBackground(current ? Theme.lavender : nil)
        .onChange(of: focusedLine) { old, _ in
            if old == index { keep(index) }
        }
    }

    private func draft(_ index: Int) -> Binding<String> {
        Binding(get: { model.drafts.indices.contains(index) ? model.drafts[index] : "" },
                set: { if model.drafts.indices.contains(index) { model.drafts[index] = $0 } })
    }

    private func keep(_ index: Int) {
        guard let store else { return }
        Task { await model.keepLine(index, of: summary.id, in: store) }
    }

    /// The line being heard: the last one started at or before the time.
    private func currentLine(in transcript: Transcript) -> Int? {
        transcript.lines.lastIndex { $0.start <= playback.elapsed + 0.05 }
    }

    private func isCurrent(_ index: Int, in transcript: Transcript) -> Bool {
        playback.isPlaying && currentLine(in: transcript) == index
    }

    private func deleteTranscript() async {
        guard let store else { return }
        await model.delete(of: summary.id, in: store)
    }
}

/// The panel's two questions, kept apart from its body.
private struct TranscriptConfirmations: ViewModifier {
    @Binding var confirmingAgain: Bool
    @Binding var confirmingDelete: Bool
    let redo: () -> Void
    let delete: () -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog(L10n.transcriptAgain, isPresented: $confirmingAgain, titleVisibility: .visible) {
                Button(L10n.transcriptAgain, role: .destructive, action: redo)
            } message: {
                Text(L10n.transcriptAgainConfirm)
            }
            .confirmationDialog(L10n.transcriptDelete, isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button(L10n.transcriptDelete, role: .destructive, action: delete)
            } message: {
                Text(L10n.transcriptDeleteConfirm)
            }
    }
}
