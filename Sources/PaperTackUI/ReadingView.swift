import PaperTackCore
import PaperTackRender
import SwiftUI

/// The reading view's text, page by page: each page's words reflowed
/// (`Reflow`), read once when the view opens — the page the reader was on
/// first, then the rest in order — and kept for as long as the view is open.
@MainActor @Observable final class ReadingViewModel {
    enum PageText: Equatable {
        case loading
        case blocks([ReflowBlock])
        /// The page could not be read (its original is not on this device,
        /// say), which is not the same as a page with no words on it.
        case unreadable
    }

    let pages: [Page]
    private(set) var texts: [PageID: PageText] = [:]

    init(pages: [Page]) {
        self.pages = pages
    }

    func text(of page: Page) -> PageText { texts[page.id] ?? .loading }

    /// Reads every page's words, starting with `start`. Handwriting is read
    /// only where asked (a notebook's pages); typed boxes always are.
    func load(with renderer: PageRenderer, startingAt start: PageID?, includingHandwriting: Bool) async {
        var order = pages
        if let start, let index = order.firstIndex(where: { $0.id == start }) {
            order.insert(order.remove(at: index), at: 0)
        }
        let geometries = Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0.geometry) })
        try? await renderer.textLayouts(for: order, includingHandwriting: includingHandwriting) { [weak self] id, result in
            await self?.set(id, result.map { Reflow.blocks(from: $0, geometry: geometries[id] ?? PageGeometry(sourceSize: .zero)) })
        }
    }

    private func set(_ id: PageID, _ result: Result<[ReflowBlock], any Error>) {
        switch result {
        case .success(let blocks): texts[id] = .blocks(blocks)
        case .failure: texts[id] = .unreadable
        }
    }
}

/// What the reading view opens on.
struct ReadingViewRequest: Identifiable {
    let id = UUID()
    let start: PageID?
}

/// A document's text reflowed to fit the screen, at a size the reader picks,
/// as Acrobat's reflow does: headings and paragraphs, page by page, with each
/// page's number to go back to it on the page itself.
///
/// It shows the words the page carries — the PDF's own, recognised text, typed
/// boxes, and a notebook's handwriting once it has been read. Nothing is read
/// off the page here: recognition stays where it always was, so this view is
/// free like the rest of reading.
struct ReadingView: View {
    let model: DocumentModel
    let request: ReadingViewRequest
    /// Closes the view and turns to a page of the document.
    let showPage: (PageID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reading: ReadingViewModel
    /// An index into `sizes`, kept between openings.
    @AppStorage("readingView.textSize") private var sizeIndex = ReadingView.defaultSizeIndex

    static let sizes: [CGFloat] = [13, 15, 17, 19, 22, 26, 30, 36]
    static let defaultSizeIndex = 2

    init(model: DocumentModel, request: ReadingViewRequest, showPage: @escaping (PageID) -> Void) {
        self.model = model
        self.request = request
        self.showPage = showPage
        _reading = State(initialValue: ReadingViewModel(pages: model.pages))
    }

    private var size: CGFloat { Self.sizes[min(max(sizeIndex, 0), Self.sizes.count - 1)] }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) {
                        ForEach(Array(reading.pages.enumerated()), id: \.element.id) { index, page in
                            section(page, number: index + 1).id(page.id)
                        }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                }
                .background(Theme.surface)
                .accessibilityIdentifier("reading-view")
                .task {
                    guard let renderer = model.session.environment?.renderer else { return }
                    // Shown at the page the reader was on: once its section is
                    // in the stack, before the rest has been read.
                    await Task.yield()
                    if let start = request.start { reader.scrollTo(start, anchor: .top) }
                    await reading.load(with: renderer, startingAt: request.start,
                                       includingHandwriting: model.item?.kind == .notebook)
                }
            }
            .navigationTitle(model.item?.name ?? "")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 720, minHeight: 560, idealHeight: 800)
        #endif
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(L10n.done) { dismiss() }.accessibilityIdentifier("reading-view-done")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { sizeIndex = max(sizeIndex - 1, 0) } label: {
                Image(systemName: "textformat.size.smaller")
            }
            .disabled(sizeIndex <= 0)
            .accessibilityLabel(L10n.readingViewSmaller)
            .accessibilityValue(String(Int(size)))
            .accessibilityIdentifier("reading-view-smaller")
            Button { sizeIndex = min(sizeIndex + 1, Self.sizes.count - 1) } label: {
                Image(systemName: "textformat.size.larger")
            }
            .disabled(sizeIndex >= Self.sizes.count - 1)
            .accessibilityLabel(L10n.readingViewLarger)
            .accessibilityValue(String(Int(size)))
            .accessibilityIdentifier("reading-view-larger")
        }
    }

    @ViewBuilder private func section(_ page: Page, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { showPage(page.id) } label: {
                HStack(spacing: 6) {
                    Text(L10n.readingViewPage(number))
                    Image(systemName: "arrow.up.forward.square").imageScale(.small)
                }
                .font(.app(size: 13, weight: .semibold, relativeTo: .caption))
                .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.readingViewShowPage)
            .accessibilityIdentifier("reading-view-page-\(number)")
            switch reading.text(of: page) {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            case .unreadable:
                note(L10n.readingViewUnreadable, id: "reading-view-unreadable-\(number)")
            case .blocks(let blocks) where blocks.isEmpty:
                note(L10n.readingViewNoText, id: "reading-view-empty-\(number)")
            case .blocks(let blocks):
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    paragraph(block)
                }
            }
            Divider().padding(.top, 6)
        }
    }

    @ViewBuilder private func paragraph(_ block: ReflowBlock) -> some View {
        switch block {
        case .heading(let text):
            Text(verbatim: text)
                .font(.app(size: size * 1.3, weight: .semibold, relativeTo: .title3))
                .foregroundStyle(Theme.primaryText)
                .accessibilityAddTraits(.isHeader)
                .textSelection(.enabled)
        case .paragraph(let text):
            Text(verbatim: text)
                .font(.app(size: size, relativeTo: .body))
                .lineSpacing(size * 0.35)
                .foregroundStyle(Theme.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text)
            .font(.app(size: 15, relativeTo: .callout))
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .accessibilityIdentifier(id)
    }
}
