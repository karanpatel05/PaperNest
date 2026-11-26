import Foundation
import PaperNestCore
import PaperNestRender
import SwiftUI

/// Acrobat's Layers panel: the layers of this document's original PDFs
/// (`PDFLayers`), each shown or hidden on screen with a switch. Nothing is
/// stored and nothing leaves the screen: the choice lasts while the
/// document is open (`PDFLayerViews`), and exports and prints show the
/// layers as the file has them.
struct PDFLayersSheet: View {
    let model: DocumentModel
    @Environment(\.dismiss) private var dismiss
    @State private var listing: Listing?
    @State private var couldNotChange = false
    /// The choice as switched here, shown at once while its copy is made.
    @State private var chosen: [AssetID: Set<Int>] = [:]

    struct LayeredFile: Identifiable {
        let asset: AssetID
        /// The file's name, given when the document has pages from several.
        let name: String?
        let list: PDFLayerList
        let data: Data
        var id: AssetID { asset }
    }

    struct Listing {
        var files: [LayeredFile] = []
        /// Originals that could not be read here (only in iCloud, or gone).
        var unreadable = 0
    }

    private var views: PDFLayerViews { model.session.layerViews }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L10n.layersTitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.done) { dismiss() }.accessibilityIdentifier("layers-done")
                    }
                }
        }
        .task(id: model.pages.map(\.id)) { await load() }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    @ViewBuilder private var content: some View {
        if let listing {
            if listing.files.isEmpty && listing.unreadable == 0 {
                AppEmptyState(title: L10n.layersEmpty, systemImage: "square.3.layers.3d",
                              description: L10n.layersEmptyDetail)
                    .accessibilityIdentifier("layers-empty")
            } else {
                Form {
                    if listing.unreadable > 0 {
                        Section {
                            Label(L10n.layersMissing, systemImage: "icloud.and.arrow.down")
                                .accessibilityIdentifier("layers-missing")
                        }
                    }
                    ForEach(Array(listing.files.enumerated()), id: \.element.id) { position, file in
                        section(for: file, at: position, isLast: position == listing.files.count - 1)
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .background(EditorChrome.secondaryBackground)
                .accessibilityIdentifier("layers-list")
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func section(for file: LayeredFile, at position: Int, isLast: Bool) -> some View {
        Section {
            ForEach(file.list.layers) { layer in
                Toggle(isOn: visibility(of: layer, in: file)) {
                    HStack(spacing: Theme.Space.xs) {
                        Text(verbatim: layer.name ?? L10n.layersUnnamed(layer.index + 1))
                            .lineLimit(2)
                        if layer.isLocked {
                            Image(systemName: "lock.fill")
                                .font(.app(.caption))
                                .foregroundStyle(EditorChrome.secondaryText)
                                .accessibilityLabel(L10n.layersLockedLayer)
                        }
                    }
                }
                .padding(.leading, CGFloat(min(layer.depth, 4)) * Theme.Space.md)
                .disabled(!file.list.canChange || layer.isLocked)
                .accessibilityIdentifier("layer-\(position)-\(layer.index)")
            }
            if file.list.canChange {
                Button(L10n.layersReset) { reset(file) }
                    .disabled(hidden(in: file) == file.list.hiddenByDefault)
                    .accessibilityIdentifier("layers-reset-\(position)")
            }
        } header: {
            if let name = file.name { Text(verbatim: name) }
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                if !file.list.canChange {
                    Text(L10n.layersCannotChange).accessibilityIdentifier("layers-cannot-change-\(position)")
                }
                if couldNotChange, isLast {
                    Text(L10n.layersFailed).foregroundStyle(Theme.warning).accessibilityIdentifier("layers-failed")
                }
                if isLast { Text(L10n.layersNote) }
            }
        }
    }

    private func hidden(in file: LayeredFile) -> Set<Int> {
        chosen[file.asset] ?? views.hidden(in: file.asset) ?? file.list.hiddenByDefault
    }

    private func visibility(of layer: PDFLayer, in file: LayeredFile) -> Binding<Bool> {
        Binding(
            get: { !hidden(in: file).contains(layer.index) },
            set: { shown in
                var chosen = hidden(in: file)
                if shown { chosen.remove(layer.index) } else { chosen.insert(layer.index) }
                apply(chosen, to: file)
            })
    }

    private func reset(_ file: LayeredFile) { apply(file.list.hiddenByDefault, to: file) }

    private func apply(_ hidden: Set<Int>, to file: LayeredFile) {
        guard let renderer = model.session.environment?.renderer else { return }
        chosen[file.asset] = hidden
        Task {
            let changed = await views.show(file.asset, hiding: hidden, defaults: file.list.hiddenByDefault,
                                           original: file.data, renderer: renderer)
            if !changed {
                couldNotChange = true
                // Back to what the page shows.
                if chosen[file.asset] == hidden { chosen[file.asset] = nil }
            }
        }
    }

    private func load() async {
        guard let environment = model.session.environment else {
            listing = Listing()
            return
        }
        var firstPage: [AssetID: Page] = [:]
        var order: [AssetID] = []
        for page in model.pages {
            guard case .pdfPage(let asset, _) = page.content, firstPage[asset] == nil else { continue }
            firstPage[asset] = page
            order.append(asset)
        }
        var found = Listing()
        for asset in order {
            guard let page = firstPage[asset], let data = try? await environment.renderer.sourcePDFData(for: page) else {
                found.unreadable += 1
                continue
            }
            guard let list = await Task.detached(priority: .userInitiated, operation: { PDFLayers.list(in: data) }).value
            else { continue }
            let name = order.count > 1 ? (try? await environment.store.assetRecord(asset))?.originalFilename : nil
            found.files.append(LayeredFile(asset: asset, name: name, list: list, data: data))
        }
        guard !Task.isCancelled else { return }
        listing = found
    }
}
