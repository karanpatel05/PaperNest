import Foundation
import PaperTackCore
import PaperTackExport
import PaperTackStore
import SwiftUI

/// The selection as it was when the sheet opened. Later library refreshes
/// must not change what the archive contains.
struct BulkExportRequest: Identifiable {
    let id = UUID()
    let ids: [ItemID]
}

/// Exports several chosen documents as one ZIP of PDFs. The archive writer is
/// the same one the Settings backup uses; only the set of documents differs.
///
/// It is made at the original size first. A smaller level makes it again
/// (`remake(at:)`): scanned pages with no text of their own and pictures are
/// re-encoded where that is smaller, everything else goes in as it is, and
/// the new archive is measured against the original-size one, the same writer
/// both times, so "smaller" is a like-for-like answer.
@MainActor @Observable
final class BulkExportModel {
    enum Phase {
        case idle
        case exporting(ExportProgress)
        case ready(ExportOutput)
        /// What went wrong, as a sentence (`ExportSheet.message(forFailure:)`).
        case failed(String)
    }

    let session: LibrarySession
    private(set) var phase: Phase = .idle
    /// The level the archive under way or ready is made at; nil for the
    /// original size.
    private(set) var preset: CompressionPreset?
    /// The original-size archive's bytes, once made.
    private(set) var originalArchiveBytes: Int64?
    private var task: Task<Void, Never>?
    private var ids: [ItemID] = []
    private var archiveName = ""
    /// Counts the runs, so one cancelled for a remake leaves the next alone.
    private var run = 0

    init(session: LibrarySession) {
        self.session = session
    }

    var output: ExportOutput? {
        if case .ready(let output) = phase { return output }
        return nil
    }

    /// The original-size archive's bytes and this one's, when this one was
    /// made at a smaller level and both are known.
    var comparison: (original: Int64, now: Int64)? {
        guard preset != nil, let original = originalArchiveBytes, let output else { return nil }
        return (original, output.totalByteCount)
    }

    /// Exports `ids` in the order given. Documents with no pages are skipped;
    /// if none of them has a page the export fails rather than writing an
    /// empty archive.
    func start(_ ids: [ItemID], archiveName: String, preset: CompressionPreset? = nil) {
        guard let env = session.environment, case .idle = phase, !ids.isEmpty else { return }
        self.ids = ids
        self.archiveName = archiveName
        self.preset = preset
        run += 1
        let mine = run
        phase = .exporting(ExportProgress(completedPages: 0, totalPages: 0))
        task = Task {
            do {
                var entries: [LibraryExportEntry] = []
                for id in ids {
                    guard let item = try await env.store.item(id), !item.isDeleted else { continue }
                    if let payload = try await env.store.filePayload(id) {
                        // A file goes in as itself, not re-rendered as a PDF,
                        // and its original is resolved through the record's
                        // own kind: an assumed kind names a file that was
                        // never written and costs the whole archive.
                        entries.append(.file(name: item.name, originalFilename: payload.originalFilename,
                                             url: try await env.store.originalURL(for: payload.assetID)))
                    } else {
                        entries.append(.document(LibraryExportItem(name: item.name, pages: try await env.store.pages(of: id))))
                    }
                }
                // A free user's PDFs carry the PaperTack mark, as any export of
                // theirs does. Decided once entitlements have loaded, so a
                // paying user is not marked for opening this soon after launch.
                if !SubscriptionStore.shared.hasLoaded { await SubscriptionStore.shared.refresh() }
                // Cancelled while waiting: nothing is started, so nothing is left behind.
                try Task.checkCancellation()
                let pdfOptions = ExportOptions(format: .pdf, paperSize: .original, pdfImageQuality: .balanced,
                                               attribution: Watermark.freeExportMark)
                let output = try await env.exporter.exportArchive(entries, archiveName: archiveName,
                                                                  pdfOptions: pdfOptions, preset: preset) { progress in
                    Task { @MainActor in
                        if self.run == mine, case .exporting = self.phase { self.phase = .exporting(progress) }
                    }
                }
                // A cancel that lands after the last page still throws the
                // finished archive away, so nothing is left in the temporary
                // directory and the user sees the state they asked for.
                if Task.isCancelled || run != mine {
                    output.removeTemporaryFiles()
                } else {
                    if preset == nil { originalArchiveBytes = output.totalByteCount }
                    phase = .ready(output)
                }
            } catch is CancellationError {
                if run == mine { phase = .idle }
            } catch {
                if run == mine { phase = .failed(ExportSheet.message(forFailure: error)) }
            }
        }
    }

    /// Makes the archive again at `preset` (nil: the original size), throwing
    /// away the one made or being made.
    func remake(at preset: CompressionPreset?) {
        guard !ids.isEmpty else { return }
        if case .failed = phase {} else if preset == self.preset { return }
        task?.cancel()
        if case .ready(let output) = phase { output.removeTemporaryFiles() }
        phase = .idle
        start(ids, archiveName: archiveName, preset: preset)
    }

    func cancel() {
        run += 1
        task?.cancel()
        phase = .idle
    }

    /// Drops the temporary archive once it has been saved, shared or dismissed.
    func finish() {
        run += 1
        task?.cancel()
        if case .ready(let output) = phase { output.removeTemporaryFiles() }
        phase = .idle
    }
}

struct BulkExportSheet: View {
    let request: BulkExportRequest
    @Environment(LibrarySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var model: BulkExportModel?
    @State private var isShowingSaver = false
    /// Saved through the dialog. The share button is a ShareLink, which does
    /// not say whether anything was shared, so only saving counts.
    @State private var handedOver = false
    /// The size chosen: nil is the original size.
    @State private var size: CompressionPreset?
    /// A smaller size is Pro, as Compress is; refused, the paywall says so.
    @State private var proFeature: ProFeature?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.zipper")
                            .font(.app(.title2).weight(.medium))
                            .foregroundStyle(EditorChrome.purple)
                            .frame(width: 48, height: 56)
                            .background(EditorChrome.lavender, in: RoundedRectangle(cornerRadius: 14))
                            .accessibilityHidden(true)
                        Text(L10n.selectionCount(request.ids.count))
                            .font(.app(.headline))
                            .accessibilityAddTraits(.isHeader)
                    }
                    PanelSection(title: L10n.archiveSizeTitle) {
                        sizePicker.disabled(isExporting)
                        Text(L10n.archiveSizeRule)
                            .font(.app(.caption))
                            .foregroundStyle(EditorChrome.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: size) { old, new in
                        if new != nil, !SubscriptionStore.shared.allows(.compress) {
                            proFeature = .compress
                            size = old
                            return
                        }
                        model?.remake(at: new)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        body(for: model?.phase ?? .idle)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(EditorChrome.surface, in: RoundedRectangle(cornerRadius: 16))
                    Text(L10n.exportZipFooter)
                        .font(.app(.footnote))
                        .foregroundStyle(EditorChrome.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if !SubscriptionStore.shared.allows(.removeWatermark) {
                        Text(L10n.exportWatermarkFreeRedrawNote)
                            .font(.app(.footnote))
                            .foregroundStyle(EditorChrome.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("export-zip-mark-note")
                    }
                }
                .padding(20)
            }
            .navigationTitle(L10n.exportZipTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.done) { close() }
                        .accessibilityIdentifier("bulk-export-done")
                }
            }
            .modifier(SaveExportedFiles(isPresented: $isShowingSaver, output: model?.output, format: .pdf) {
                handedOver = true
                close()
            })
            // Free version: a full-screen ad may follow, after the sheet (`Ads`).
            .onDisappear { if handedOver { Ads.exportFinished() } }
            .proPaywall($proFeature)
            .task {
                guard model == nil else { return }
                let model = BulkExportModel(session: session)
                self.model = model
                let date = Date().formatted(.iso8601.year().month().day())
                model.start(request.ids, archiveName: L10n.exportZipArchiveName(date))
            }
        }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(width: 460, height: 480)
        #endif
    }

    private var isExporting: Bool {
        if case .exporting = model?.phase { true } else { false }
    }

    /// Original, Light, Strong or Smallest. On a Mac the native segmented
    /// control, as Compress uses there (`CompressSheet.levelPicker` says why).
    @ViewBuilder private var sizePicker: some View {
        #if os(macOS)
        Picker(L10n.archiveSizeTitle, selection: $size) {
            Text(L10n.archiveSizeOriginal).tag(CompressionPreset?.none)
            Text(L10n.compressLight).tag(CompressionPreset?.some(.light))
            Text(L10n.compressStrong).tag(CompressionPreset?.some(.strong))
            Text(L10n.compressSmallest).tag(CompressionPreset?.some(.smallest))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("zip-size")
        #else
        PanelSegmented(options: [
            .init(value: CompressionPreset?.none, title: L10n.archiveSizeOriginal, id: "zip-size-original"),
            .init(value: CompressionPreset?.some(.light), title: L10n.compressLight, id: "zip-size-light"),
            .init(value: CompressionPreset?.some(.strong), title: L10n.compressStrong, id: "zip-size-strong"),
            .init(value: CompressionPreset?.some(.smallest), title: L10n.compressSmallest, id: "zip-size-smallest"),
        ], selection: $size)
        #endif
    }

    @ViewBuilder
    private func body(for phase: BulkExportModel.Phase) -> some View {
        switch phase {
        case .idle:
            ProgressView()
        case .exporting(let progress):
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: progress.fraction) {
                    Text(L10n.exportProgress(min(progress.completedPages + 1, max(progress.totalPages, 1)),
                                             max(progress.totalPages, 1)))
                        .font(.app(.caption))
                }
                Button(L10n.cancel, role: .cancel) { close() }
            }
            .accessibilityIdentifier("bulk-export-progress")
        case .ready(let output):
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.exportReady(ByteCountFormatter.string(fromByteCount: output.totalByteCount, countStyle: .file)))
                    .accessibilityIdentifier("bulk-export-status")
                if let comparison = model?.comparison {
                    Group {
                        if comparison.now < comparison.original {
                            let saved = Double(comparison.original - comparison.now) / Double(comparison.original)
                            Text(L10n.compressResult(Self.bytes(comparison.original), Self.bytes(comparison.now),
                                                     saved.formatted(.percent.precision(.fractionLength(0)))))
                        } else {
                            Text(L10n.archiveSizeNoGain)
                        }
                    }
                    .font(.app(.subheadline).weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("zip-size-result")
                }
                VStack(alignment: .leading, spacing: 10) {
                    ShareLink(items: output.files) {
                        Label(L10n.exportShare, systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("bulk-export-share")
                    Button(L10n.exportSave) { isShowingSaver = true }
                        .accessibilityIdentifier("bulk-export-save")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        case .failed(let message):
            Text(message)
                .foregroundStyle(Theme.danger)
                .accessibilityIdentifier("bulk-export-status")
        }
    }

    private func close() {
        model?.finish()
        dismiss()
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
