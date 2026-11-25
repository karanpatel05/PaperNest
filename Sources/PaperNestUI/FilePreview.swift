import Foundation
import PaperNestCore
import PaperNestImport
import PaperNestStore
import SwiftUI

#if os(iOS)
import QuickLook
import UIKit
#else
import AppKit
import QuickLookUI
#endif

struct FilePreviewRequest: Identifiable {
    let id = UUID()
    let summary: LibraryStore.ItemSummary
    /// For a recording found by what was said in it: where to play from,
    /// in place of where it was left.
    var startAt: Double? = nil
    /// The folder or list it was opened from, as shown: a recording plays
    /// the other recordings in it after it.
    var list: [LibraryStore.ItemSummary] = []
}

/// Both library tiles and Recent use the same presentation and dismissal path.
struct FilePreviewPresentation: ViewModifier {
    @Binding var request: FilePreviewRequest?

    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: $request) { FilePreviewSheet(request: $0) }
        #else
        content.sheet(item: $request) { FilePreviewSheet(request: $0) }
        #endif
    }
}

#if os(iOS)
private struct QuickLookPreview: UIViewControllerRepresentable {
    let copy: PreparedFileCopy
    let title: String

    func makeCoordinator() -> Coordinator { Coordinator(copy: copy, title: title) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        // No editing delegate: the system preview stays read-only.
        return preview
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource, QLPreviewItem {
        // Keep the copy alive until the native controller also releases it.
        let copy: PreparedFileCopy
        let title: String

        init(copy: PreparedFileCopy, title: String) {
            self.copy = copy
            self.title = title
        }

        nonisolated var previewItemURL: URL? { copy.url }
        nonisolated var previewItemTitle: String? { title }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { self }
    }
}
#else
private struct QuickLookPreview: NSViewRepresentable {
    let copy: PreparedFileCopy
    let title: String

    func makeCoordinator() -> Coordinator { Coordinator(copy: copy, title: title) }

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.shouldCloseWithWindow = false
        view.previewItem = context.coordinator
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) {
        view.close()
    }

    final class Coordinator: NSObject, QLPreviewItem {
        let copy: PreparedFileCopy
        let title: String

        init(copy: PreparedFileCopy, title: String) {
            self.copy = copy
            self.title = title
        }

        var previewItemURL: URL? { copy.url }
        var previewItemTitle: String? { title }
    }
}
#endif

struct FilePreviewSheet: View {
    @Environment(LibrarySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var model: FilePreviewModel
    @State private var showingDetails = false
    @State private var showingTranscript = false

    init(request: FilePreviewRequest) {
        _model = State(initialValue: FilePreviewModel(request: request))
    }

    var body: some View {
        NavigationStack {
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // One in a list that will not play: the way on stays.
                    if model.queue != nil, model.preparedCopy != nil || model.isFailed {
                        PlayQueueBar(model: model)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(Theme.surface)
                    }
                }
                .navigationTitle(model.current.item.name)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                // Over a video's black, the bar's buttons are drawn for the dark.
                .toolbarColorScheme(model.player?.hasVideo == true ? .dark : nil, for: .navigationBar)
                #endif
                .toolbar { toolbar }
                .sheet(isPresented: $showingDetails) {
                    FileDetailsSheet(request: FileDetailsRequest(summary: model.current), existingCopy: model.preparedCopy)
                }
                .task { await model.start(in: session.environment?.store) }
        }
        // Done, a swipe down or the window closing: nothing keeps playing.
        .onDisappear { model.close() }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 640, minHeight: 420, idealHeight: 560)
        #endif
    }

    @ViewBuilder private var preview: some View {
        switch model.content {
        case .player(let playback):
            // A container of its own, so the controls keep their own
            // identifiers rather than all taking this one.
            MediaPlayerView(playback: playback, name: model.current.item.name, summary: model.current,
                            showsTranscript: $showingTranscript,
                            queueBar: model.queue == nil ? nil : AnyView(PlayQueueBar(model: model)))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("file-preview")
        case .quickLook(let copy):
            QuickLookPreview(copy: copy, title: model.current.item.name)
                // A new item in a list is a new preview, not the last one's.
                .id(model.current.id)
                .accessibilityIdentifier("file-preview")
        case .failed:
            AppEmptyState(title: L10n.filePreviewFailed, systemImage: "doc.questionmark",
                          description: L10n.filePreviewFailedDescription)
                .accessibilityIdentifier("file-preview-error")
        case .loading:
            ProgressView()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button { showingDetails = true } label: {
                Label(L10n.fileShowDetails, systemImage: "info.circle")
            }
            .accessibilityIdentifier("file-preview-info")
        }
        // Audio and video only, on a system that can transcribe.
        if model.player != nil, Transcription.systemSupportsTranscription {
            ToolbarItem(placement: .cancellationAction) {
                Button { showingTranscript.toggle() } label: {
                    Label(L10n.transcriptTitle, systemImage: "text.quote")
                }
                .accessibilityAddTraits(showingTranscript ? .isSelected : [])
                .accessibilityIdentifier("media-transcript")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(L10n.done) { dismiss() }
                .accessibilityIdentifier("file-preview-done")
        }
    }
}
