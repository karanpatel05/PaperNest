import PaperTackStore
import SwiftUI

/// A document's recordings: each with its length and when it was made, a
/// play button, and Delete (asked about first: it cannot be undone). No
/// Delete while the document is read only (owner, 2026-12-03: "Yes, lock
/// everything except reading").
struct RecordingsSheet: View {
    let audio: DocumentAudio
    var isReadOnly = false
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: Recording?

    var body: some View {
        NavigationStack {
            Group {
                if audio.recordings.isEmpty {
                    ContentUnavailableView {
                        Label(L10n.recordingsEmptyTitle, systemImage: "waveform")
                    } description: {
                        Text(L10n.recordingsEmptyMessage)
                    }
                    .accessibilityIdentifier("recordings-empty")
                } else {
                    List {
                        ForEach(Array(audio.recordings.enumerated()), id: \.element.id) { index, recording in
                            row(recording, index: index)
                        }
                    }
                }
            }
            .navigationTitle(L10n.recordingsTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.done) { dismiss() }.accessibilityIdentifier("recordings-done")
                }
            }
            .confirmationDialog(L10n.recordingDeleteTitle(deleting?.name ?? ""),
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button(L10n.delete, role: .destructive) {
                    if let recording = deleting { Task { await audio.delete(recording) } }
                    deleting = nil
                }
                .accessibilityIdentifier("recording-delete-confirm")
                Button(L10n.cancel, role: .cancel) { deleting = nil }
            } message: {
                Text(L10n.recordingDeleteMessage)
            }
        }
        .task { await audio.refresh() }
        // Playing with the notes carries on over the page; anything else stops.
        .onDisappear { if !audio.isReplaying { audio.stopPlaying() } }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }

    private func row(_ recording: Recording, index: Int) -> some View {
        let isPlaying = audio.playing == recording.id
        return HStack(spacing: Theme.Space.sm) {
            Button {
                Task { await audio.togglePlay(recording) }
            } label: {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isPlaying ? L10n.recordingPause : L10n.recordingPlay)
            .accessibilityValue(isPlaying ? L10n.recordingPlaying : L10n.recordingPaused)
            .accessibilityIdentifier("recording-play-\(index)")
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(recording.name).font(.app(.body))
                Group {
                    if isPlaying {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(verbatim: "\(DocumentAudio.clock(audio.playbackTime)) / \(DocumentAudio.clock(recording.duration))")
                        }
                    } else {
                        Text(verbatim: "\(DocumentAudio.clock(recording.duration)) · \(recording.createdAt.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
                .font(.app(.footnote)).monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("recording-row-\(index)")
            Spacer(minLength: 0)
            Button {
                Task {
                    await audio.replay(recording)
                    if audio.isReplaying { dismiss() }
                }
            } label: {
                Label(L10n.replayWithNotes, systemImage: "pencil.and.scribble").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("recording-replay-\(index)")
            if !isReadOnly {
                Button(role: .destructive) { deleting = recording } label: {
                    Label(L10n.recordingDelete, systemImage: "trash").labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("recording-delete-\(index)")
            }
        }
        .padding(.vertical, Theme.Space.xxs)
    }
}
