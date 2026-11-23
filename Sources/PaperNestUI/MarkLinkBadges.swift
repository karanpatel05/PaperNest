import PaperNestCore
import SwiftUI

/// Opens another document at one of its pages: what following a link on a
/// mark into another document does.
struct OpenLinkedPageAction: Sendable {
    let handler: @MainActor @Sendable (ItemID, PageID) -> Void

    @MainActor func callAsFunction(_ item: ItemID, _ page: PageID) { handler(item, page) }
}

extension EnvironmentValues {
    /// Set by the document workspace, which opens the document beside this
    /// one as a tab; nil where there is none.
    @Entry var openLinkedPage: OpenLinkedPageAction?
}

/// A small badge on each group of linked marks on the page. A tap on it
/// follows the link whatever tool is in hand: to a page of this document, to
/// another document, or — asked first, with the whole address shown — out to
/// the web.
///
/// Only the badges take touches. Everywhere else the page belongs to the
/// tool under this layer, so writing beside linked ink is writing.
struct MarkLinkBadges: View {
    let model: DocumentModel
    let page: Page
    /// Source space to this view's space, as every layer over the page gets.
    let sourceToView: CGAffineTransform
    /// Marks drawn somewhere else for now (being dragged, or being typed in),
    /// whose badges would point at an empty place.
    let hiddenIDs: Set<PageObjectID>
    /// Turns to another page of this document.
    let showPage: (PageID) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.openLinkedPage) private var openLinkedPage
    /// Night mode turns everything over the page; the badge stays as it is.
    @Environment(\.pageNightMode) private var isNight
    @State private var descriptions: [String: String] = [:]
    @State private var asked: URL?
    @State private var isMissing = false

    /// The badge's drawn size, and the area that takes a tap.
    static let badgeSide: CGFloat = 24
    static let target: CGFloat = 44

    private var placements: [MarkLink.Placement] {
        MarkLink.placements(in: model.selectedPageObjects.filter { $0.pageID == page.id && !hiddenIDs.contains($0.id) })
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(placements, id: \.link.group) { placement in
                    badge(for: placement.link)
                        .position(Self.position(for: placement.bounds.applying(sourceToView), in: proxy.size))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .task(id: placements.map(\.link)) { await describeAll() }
        .alert(L10n.linkOpenTitle, isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }),
               presenting: asked) { url in
            Button(L10n.linkOpen) { openURL(url) }
            Button(L10n.linkCopy) { Clipboard.write(text: url.absoluteString) }
            Button(L10n.cancel, role: .cancel) {}
        } message: { url in
            Text(verbatim: url.absoluteString)
        }
        .alert(L10n.markLinkMissingTitle, isPresented: $isMissing) {
            Button(L10n.ok, role: .cancel) {}
        } message: {
            Text(L10n.markLinkMissing)
        }
    }

    /// Just outside the top-right corner of the linked marks, where it hides
    /// none of them, and held inside the page so it can always be reached.
    static func position(for rect: CGRect, in size: CGSize) -> CGPoint {
        let inset = target / 2
        let x = rect.maxX + badgeSide / 2 + 2, y = rect.minY - badgeSide / 2 - 2
        return CGPoint(x: min(max(x, inset), max(size.width - inset, inset)),
                       y: min(max(y, inset), max(size.height - inset, inset)))
    }

    private func badge(for link: MarkLink) -> some View {
        Button { follow(link) } label: {
            Image(systemName: Self.symbol(for: link))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Self.badgeSide, height: Self.badgeSide)
                .background(Theme.accent, in: Circle())
                .overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
                .shadow(color: Theme.paperShadow, radius: 2, y: 1)
                .frame(width: Self.target, height: Self.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .nightFilter(isNight)
        .accessibilityLabel(descriptions[link.group] ?? L10n.markLinkTitle)
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("mark-link")
        .help(descriptions[link.group] ?? L10n.markLinkTitle)
    }

    private static func symbol(for link: MarkLink) -> String {
        switch link.target {
        case .page: "link"
        case .url: "globe"
        }
    }

    private func describeAll() async {
        var found: [String: String] = [:]
        for placement in placements { found[placement.link.group] = await model.describe(placement.link) }
        if !Task.isCancelled { descriptions = found }
    }

    private func follow(_ link: MarkLink) {
        Task {
            switch await model.destination(of: link) {
            case .page(let id): showPage(id)
            case .otherDocument(let item, let id):
                if let openLinkedPage { openLinkedPage(item, id) } else { isMissing = true }
            case .web(let url): asked = url
            case .missing: isMissing = true
            }
        }
    }
}
