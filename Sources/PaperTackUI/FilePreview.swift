import Foundation
import PaperTackCore
import PaperTackImport
import PaperTackStore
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

/// The root's: the same, and also where a floating video's player comes
/// back when picture in picture is asked to restore it. Every window has a
/// root, and the floating video is the session's, so the first root to see a
/// request claims it and only that window shows the player.
struct RootFilePreviewPresentation: ViewModifier {
    @Binding var request: FilePreviewRequest?
    var floating: FloatingVideo
    @State private var root = UUID()

    private var restoring: Binding<FloatingVideo.Restore?> {
        Binding(get: { floating.restoring(for: root) },
                set: { if $0 == nil { floating.dismissRestoring(for: root) } })
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .modifier(FilePreviewPresentation(request: $request))
            .fullScreenCover(item: restoring) { FilePreviewSheet(restoring: $0.model) }
        #else
        content
            .modifier(FilePreviewPresentation(request: $request))
            .sheet(item: restoring) { FilePreviewSheet(restoring: $0.model) }
        #endif
    }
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

    /// A floating video's player, shown again.
    init(restoring model: FilePreviewModel) {
        _model = State(initialValue: model)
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
                .task {
                    // Opening another file ends a video floating meanwhile.
                    if !model.started { session.floatingVideo.end() }
                    await model.start(in: session.environment?.store, floating: session.floatingVideo)
                }
                // Floating, the player steps aside for the library.
                .onChange(of: model.isFloating) { _, floating in if floating { dismiss() } }
        }
        // Done, a swipe down or the window closing: nothing keeps playing,
        // unless the video floats in picture in picture.
        .onDisappear { if !model.isFloating { model.close() } }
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
        // A video, on a device that floats one.
        if let pip = model.player?.pictureInPicture, model.player?.hasVideo == true {
            ToolbarItem(placement: .cancellationAction) {
                Button { pip.isActive ? pip.stop() : pip.start() } label: {
                    Label(L10n.pipButton, systemImage: pip.isActive ? "pip.exit" : "pip.enter")
                }
                .disabled(!pip.isPossible && !pip.isActive)
                .accessibilityAddTraits(pip.isActive ? .isSelected : [])
                .accessibilityIdentifier("media-pip")
            }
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
