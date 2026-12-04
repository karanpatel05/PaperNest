import PaperTackCore
import SwiftUI

/// Where Document Utilities remembers which of its two sections were open.
/// A preference about the panel, not about any document.
enum DocumentUtilitiesStorage {
    static let pagesExpanded = "documentUtilities.pagesExpanded"
    static let editExpanded = "documentUtilities.editExpanded"
    static let annotateExpanded = "documentUtilities.annotateExpanded"
    static let insertExpanded = "documentUtilities.insertExpanded"
    static let processExpanded = "documentUtilities.processExpanded"
    static let all = [pagesExpanded, editExpanded, annotateExpanded, insertExpanded, processExpanded]

    /// A launch pointed at a throwaway library — every UI test, every dev run
    /// — starts with both sections open, whatever an earlier launch left
    /// collapsed. Same rule, and same reason, as the tool settings.
    ///
    /// **Once per launch, and that is load-bearing.** Reading this constant
    /// runs the reset the first time only. It was first written as a function
    /// called from the editor's initializer, and hung the app: changing
    /// `UserDefaults` notifies every `@AppStorage` in the window, a view
    /// above the editor rebuilt, the editor was initialised again, and reset
    /// the defaults again — forever, at full CPU.
    @MainActor static let freshStartForThrowawayLibrary: Void = {
        let defaults = UserDefaults.standard
        guard EditorToolSettingsStore.standardStorage(defaults) == nil else { return }
        for key in all { defaults.removeObject(forKey: key) }
        NightMode.resetForThrowawayLibrary(defaults)
        TwoPageView.resetForThrowawayLibrary(defaults)
    }()
}

/// What a page thumbnail's menu can do. Each one acts on a real page through
/// the editor, so it saves, undoes and reports errors like the same action
/// anywhere else.
struct PageGalleryActions {
    var select: (PageID) -> Void
    /// Moves the page one place earlier (-1) or later (+1).
    var move: (PageID, Int) -> Void
    /// Puts the page at this position (a dragged thumbnail, on a Mac).
    var reorder: (PageID, Int) -> Void = { _, _ in }
    var duplicate: (PageID) -> Void
    var rotate: (PageID, _ clockwise: Bool) -> Void
    var delete: (PageID) -> Void
    var export: (PageID) -> Void
}

/// The one panel beside the document: its pages, and everything that can be
/// done to them.
///
/// It replaces a page strip on one side of the editor and a tools list on the
/// other, each with its own switch. There is one panel now and one way to
/// show it, so what is open beside the page is a single question.
struct DocumentUtilitiesSidebar<PagesRow: View, Sections: View, Footer: View>: View {
    @Bindable var model: DocumentModel
    let canClose: Bool
    /// A phone's drawer: the title and the way out on one row, so the tools
    /// get the room the logo and the second line took.
    var compactHeader = false
    /// Under the title on iPad and Mac. Nil where it would be wrong: a note
    /// is not a PDF.
    var subtitle: String?
    let close: () -> Void
    let pageActions: PageGalleryActions
    @ViewBuilder let pagesRow: () -> PagesRow
    @ViewBuilder let sections: () -> Sections
    @ViewBuilder let footer: () -> Footer
    @AppStorage(DocumentUtilitiesStorage.pagesExpanded) private var pagesExpanded = true
    @Environment(\.dynamicTypeSize) private var textSize

    /// Side by side while the names fit; the tools' own grid once text is at
    /// an accessibility size.
    private var pagesRowLayout: AnyLayout {
        textSize.isAccessibilitySize
            ? AnyLayout(ToolGridLayout.forTextSize(textSize))
            : AnyLayout(HStackLayout(spacing: Theme.Space.xs))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.sm) {
                if !compactHeader {
                    BrandMark.image(size: 22)
                        .foregroundStyle(Color.white)
                        .frame(width: 38, height: 38)
                        .background(EditorChrome.selection, in: Circle())
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.documentUtilities).font(.app(.headline)).accessibilityAddTraits(.isHeader)
                    if !compactHeader, let subtitle {
                        Text(verbatim: subtitle).font(.app(.caption)).foregroundStyle(EditorChrome.secondaryText)
                    }
                }
                Spacer(minLength: 4)
                EditorCloseButton(label: L10n.documentUtilitiesClose, id: "pdf-tools-close", action: close)
                    .disabled(!canClose)
            }
            .padding(.leading, compactHeader ? Theme.Space.md : Theme.Space.sm).padding(.trailing, 4)
            // On a phone the row is 36 points tall; the close button keeps its
            // 44-point target by reaching 4 points past the row either way.
            .padding(.vertical, compactHeader ? -4 : 6)
            ScrollView {
                VStack(spacing: Theme.Space.sm) {
                    UtilitiesSection(title: L10n.documentUtilitiesPages(model.pages.count), systemImage: "doc.on.doc",
                                     isExpanded: $pagesExpanded, id: "utilities-section-pages") {
                        PageThumbnailGallery(model: model, actions: pageActions)
                        pagesRowLayout { pagesRow() }
                            .buttonStyle(UtilityTileStyle(compact: true))
                            .labelStyle(UtilityTileLabelStyle())
                    }
                    sections()
                }
                .padding([.horizontal, .bottom], Theme.Space.sm)
                .padding(.top, compactHeader ? Theme.Space.xxs : Theme.Space.sm)
            }
            .accessibilityIdentifier("pdf-tools-list")
            footer()
                .padding(.horizontal, Theme.Space.sm).padding(.top, Theme.Space.xs).padding(.bottom, Theme.Space.sm)
        }
        .foregroundStyle(EditorChrome.navy)
        .tint(EditorChrome.purple)
        .background(EditorChrome.secondaryBackground)
    }
}

/// A folding card of tools, laid out as many to a row as fit. Remembers
/// whether it was open, under its own key.
struct ToolGridSection<Content: View>: View {
    let title: String
    let systemImage: String
    let id: String
    @ViewBuilder let content: () -> Content
    @AppStorage private var isExpanded: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    init(title: String, systemImage: String, storageKey: String, id: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.id = id
        self.content = content
        _isExpanded = AppStorage(wrappedValue: true, storageKey)
    }

    var body: some View {
        UtilitiesSection(title: title, systemImage: systemImage, isExpanded: $isExpanded, id: id) {
            let grid = ToolGridLayout.forTextSize(textSize)
            grid { content() }
                .buttonStyle(UtilityTileStyle())
                .labelStyle(UtilityTileLabelStyle())
        }
    }
}

/// The pinned Export / Save action at the foot of the panel.
struct UtilitiesExportButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label { Text(L10n.toolsExportSave) } icon: { Image(systemName: "square.and.arrow.up") }
                .font(.app(.subheadline).weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(Color.white)
                .background(EditorChrome.selection, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("utilities-export")
    }
}

/// One collapsible card inside the panel. The header is the whole control.
struct UtilitiesSection<Content: View>: View {
    let title: String
    let systemImage: String
    @Binding var isExpanded: Bool
    let id: String
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Grows with the text, so a larger symbol does not spill over the card's
    /// edge or into the title as it did in a fixed 22 points.
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    // Slate: violet is for what is selected or switched on.
                    Image(systemName: systemImage).frame(width: min(iconWidth, 44))
                        .foregroundStyle(EditorChrome.secondaryText)
                    Text(verbatim: title).font(.app(.subheadline).weight(.semibold))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up").font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isExpanded ? 0 : 180))
                }
                .padding(.horizontal, Theme.Space.sm).frame(minHeight: 44).contentShape(Rectangle())
                .hoverWash(radius: Theme.Radius.card)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? L10n.sectionExpanded : L10n.sectionCollapsed)
            .accessibilityIdentifier(id)
            if isExpanded {
                VStack(alignment: .leading, spacing: Theme.Space.xs) { content() }
                    .padding(.horizontal, Theme.Space.sm).padding(.bottom, Theme.Space.sm)
            }
        }
        .background(EditorChrome.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(EditorChrome.border, lineWidth: 0.75)
        }
    }
}

/// The document's real pages, side by side.
struct PageThumbnailGallery: View {
    @Bindable var model: DocumentModel
    let actions: PageGalleryActions

    /// The thumbnail scrolled to. Bound to the strip's own scroll position,
    /// so bringing the current page into view moves the strip sideways and
    /// never the panel around it — a `ScrollViewReader` scrolls every
    /// enclosing scroll view, and opened the panel scrolled past Pages.
    @State private var scrolledID: PageID?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Lazy: a long PDF renders the thumbnails that are in view,
            // not all of them the moment the panel opens.
            LazyHStack(alignment: .top, spacing: 10) {
                ForEach(Array(model.pages.enumerated()), id: \.element.id) { index, page in
                    card(page, index: index).id(page.id)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 2).padding(.vertical, 4)
        }
        .scrollPosition(id: $scrolledID, anchor: .center)
        .onChange(of: model.selectedPageID, initial: true) { _, id in
            guard let id else { return }
            withAnimation { scrolledID = id }
        }
        .accessibilityLabel(L10n.pages)
    }

    /// Tapping a thumbnail goes to its page. On a Mac it is also what you drag
    /// to reorder — and a Mac `Button` keeps the mouse press for itself, so a
    /// drag never starts on one. There the thumbnail is a tap target instead,
    /// with the button trait and action kept for VoiceOver and the keyboard.
    /// Mac only: on iPad a long press already opens the page menu, and the
    /// same gesture cannot mean both. Move Earlier/Later works everywhere.
    @ViewBuilder
    private func pickable(_ face: some View, page: Page, index: Int) -> some View {
        #if os(macOS)
        if model.isReadOnly {
            // Read only: a page to go to, not to move.
            face.onTapGesture { actions.select(page.id) }
        } else {
            face
                .onTapGesture { actions.select(page.id) }
                .draggable(page.id.rawValue)
                .dropDestination(for: String.self) { dropped, _ in
                    guard let raw = dropped.first, raw != page.id.rawValue else { return false }
                    actions.reorder(PageID(rawValue: raw), index)
                    return true
                }
        }
        #else
        Button { actions.select(page.id) } label: { face }
            .buttonStyle(.plain)
        #endif
    }

    private func card(_ page: Page, index: Int) -> some View {
        let selected = page.id == model.selectedPageID
        let count = model.pages.count
        let face = VStack(spacing: 4) {
            PageImageView(page: page, pixelSize: 220, accessibilityLabel: L10n.pageLabel(index + 1, of: count))
                .frame(width: 62, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .padding(4)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .strokeBorder(selected ? EditorChrome.purple : EditorChrome.border, lineWidth: selected ? 2 : 0.75)
                }
            Text(verbatim: "\(index + 1)")
                .font(.app(.caption2).monospacedDigit().weight(selected ? .bold : .regular))
                .foregroundStyle(selected ? EditorChrome.purple : EditorChrome.secondaryText)
        }
        .contentShape(Rectangle())
        return pickable(face, page: page, index: index)
        .hoverWash(radius: Theme.Radius.control)
        .contextMenu {
            if model.isReadOnly {
                // Read only (owner, 2026-12-03: "Yes, lock everything except
                // reading"): the page can be exported, nothing else.
                Button { actions.export(page.id) } label: {
                    Label { Text(L10n.export) } icon: { Image(systemName: "square.and.arrow.up") }
                }
            } else {
                Button { actions.move(page.id, -1) } label: {
                    Label { Text(L10n.scannerMoveEarlier) } icon: { Image(systemName: "arrow.left") }
                }.disabled(index == 0)
                Button { actions.move(page.id, 1) } label: {
                    Label { Text(L10n.scannerMoveLater) } icon: { Image(systemName: "arrow.right") }
                }.disabled(index == count - 1)
                Divider()
                Button { actions.rotate(page.id, false) } label: {
                    Label { Text(L10n.rotateLeft) } icon: { Image(systemName: "rotate.left") }
                }
                Button { actions.rotate(page.id, true) } label: {
                    Label { Text(L10n.rotateRight) } icon: { Image(systemName: "rotate.right") }
                }
                Button { actions.duplicate(page.id) } label: {
                    Label { Text(L10n.duplicate) } icon: { Image(systemName: "plus.square.on.square") }
                }
                Button { actions.export(page.id) } label: {
                    Label { Text(L10n.export) } icon: { Image(systemName: "square.and.arrow.up") }
                }
                Divider()
                Button(role: .destructive) { actions.delete(page.id) } label: {
                    Label { Text(L10n.deletePage) } icon: { Image(systemName: "trash") }
                }
            }
        }
        // One element per page, and it has to say it is a button: wrapping the
        // card to give it a menu makes a plain element of it otherwise, which
        // VoiceOver would read without offering to open the page.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.pageLabel(index + 1, of: count))
        .accessibilityValue(selected ? L10n.selectedPage : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { actions.select(page.id) }
        .accessibilityIdentifier("page-thumbnail-\(index + 1)")
    }
}

/// Lays its children out as many to a row as keep each at least
/// `minimumWidth` wide — two in an iPad column, three on a phone, more on a
/// wide Mac panel — every row as tall as its tallest tile. Not lazy on
/// purpose: every tool is in the hierarchy whether or not it has been
/// scrolled to, so VoiceOver, the keyboard and tests can all find it.
struct ToolGridLayout: Layout {
    var spacing: CGFloat = 8
    var minimumWidth: CGFloat = {
        #if os(macOS)
        // Four across in the default 320-point column, five when it is
        // dragged wider — the denser grid the Mac mockup shows.
        58
        #else
        96
        #endif
    }()
    /// The fewest tiles a row may hold. One only at accessibility text sizes,
    /// where two tiles side by side cannot hold a word.
    var minimumColumns = 2

    /// The grid for a text size. Three across on a phone cut names off and
    /// broke words once text reached an accessibility size (review,
    /// 2026-11-26): there tiles get wide enough for two across, and at the
    /// largest three sizes one. `touch` is false on a Mac, which has no
    /// text-size setting and keeps its denser grid.
    static func forTextSize(_ size: DynamicTypeSize, touch: Bool = usesTouchMetrics) -> ToolGridLayout {
        guard touch else { return ToolGridLayout(minimumWidth: 58) }
        if size >= .accessibility3 { return ToolGridLayout(minimumWidth: 260, minimumColumns: 1) }
        if size.isAccessibilitySize { return ToolGridLayout(minimumWidth: 150, minimumColumns: 1) }
        return ToolGridLayout(minimumWidth: 96)
    }

    static var usesTouchMetrics: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    /// The width the grid lays out in. SwiftUI may ask for an ideal size
    /// with no width at all, or with an infinite one — a Mac inspector
    /// column measures its content that way — and an infinite width turned
    /// into a column count traps. Both mean "as wide as you like", answered
    /// with the panel's usual inner width.
    static func usableWidth(_ proposed: CGFloat?) -> CGFloat {
        guard let proposed, proposed.isFinite, proposed > 0 else { return 272 }
        return proposed
    }

    func columns(for width: CGFloat) -> Int {
        let width = Self.usableWidth(width)
        return max(minimumColumns, Int((width + spacing) / (minimumWidth + spacing)))
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> (column: CGFloat, rows: [(height: CGFloat, items: [LayoutSubview])]) {
        let count = columns(for: width)
        let column = max((width - spacing * CGFloat(count - 1)) / CGFloat(count), 0)
        let rows = stride(from: 0, to: subviews.count, by: count).map { start in
            let items = Array(subviews[start..<min(start + count, subviews.count)])
            let height = items.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
            return (height, items)
        }
        return (column, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = Self.usableWidth(proposal.width)
        let all = rows(subviews, width: width).rows
        let height = all.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(all.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laid = rows(subviews, width: bounds.width)
        var y = bounds.minY
        for row in laid.rows {
            for (offset, item) in row.items.enumerated() {
                item.place(at: CGPoint(x: bounds.minX + CGFloat(offset) * (laid.column + spacing), y: y),
                           proposal: ProposedViewSize(width: laid.column, height: row.height))
            }
            y += row.height + spacing
        }
    }
}

/// A compact tool: symbol above its name.
struct UtilityTileLabelStyle: LabelStyle {
    /// The symbol's own colour, where it differs from the name's (a tool that
    /// is switched on).
    var iconTint: Color?

    func makeBody(configuration: Configuration) -> some View {
        UtilityTileFace(icon: configuration.icon, title: configuration.title, iconTint: iconTint)
    }
}

/// What is drawn on a tool tile. A view of its own so the symbol can grow
/// with the text: it stayed 19 points while the name beside it doubled.
private struct UtilityTileFace<Icon: View, Title: View>: View {
    let icon: Icon
    let title: Title
    var iconTint: Color?
    @Environment(\.dynamicTypeSize) private var textSize
    #if os(macOS)
    // Denser on a Mac: a pointer does not need a finger-sized target, and
    // the mockup fits four or five tools across the panel.
    private let iconSize: CGFloat = 15
    private let gap: CGFloat = 4
    private var titleFont: Font { .app(.caption2) }
    private let smallestScale: CGFloat = 0.85
    // Three lines: in the Mac's narrow tiles two cut "Text or Image Stamp" off.
    private let nameLines = 3
    #else
    @ScaledMetric(relativeTo: .caption) private var iconSize: CGFloat = 19
    private let gap: CGFloat = 6
    private var titleFont: Font { .app(.caption) }
    private let smallestScale: CGFloat = 0.8
    private let nameLines = 2
    #endif

    /// Large enough to match the text, not so large it crowds the name out.
    private var symbolSize: CGFloat { min(iconSize, 34) }

    /// The tile's own colour (Delete Page's red, say) unless it is given one.
    @ViewBuilder private var symbol: some View {
        if let iconTint {
            icon.font(.system(size: symbolSize)).foregroundStyle(iconTint)
        } else {
            icon.font(.system(size: symbolSize))
        }
    }

    var body: some View {
        if textSize >= .accessibility3 {
            // One tile to a row at the largest sizes: the name beside the
            // symbol, reading like a list.
            HStack(spacing: Theme.Space.sm) {
                symbol.frame(width: symbolSize + 8)
                title.font(titleFont).multilineTextAlignment(.leading).lineLimit(3)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.xs)
        } else {
            VStack(spacing: gap) {
                symbol.frame(height: symbolSize + 4)
                title.font(titleFont).multilineTextAlignment(.center)
                    .lineLimit(textSize.isAccessibilitySize ? 3 : nameLines).minimumScaleFactor(smallestScale)
            }
        }
    }
}

/// A light wash under the pointer, on the platforms that have one.
private struct HoverWash: ViewModifier {
    var radius: CGFloat = 12
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(EditorChrome.purple.opacity(hovered && isEnabled ? 0.08 : 0))
                    .allowsHitTesting(false)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(EditorChrome.purple.opacity(hovered && isEnabled ? 0.45 : 0), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .onHover { hovered = $0 }
    }
}

extension View {
    fileprivate func hoverWash(radius: CGFloat = 12) -> some View { modifier(HoverWash(radius: radius)) }
}

struct UtilityTileStyle: ButtonStyle {
    /// The Pages row's actions, a little shorter than a tool tile.
    var compact = false
    /// A tool that is a mode and is switched on.
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    /// What a tile is filled with. A tool that is on is marked the way a
    /// selection is; the solid violet fill is Export / Save's alone.
    static func fill(isOn: Bool, pressed: Bool) -> Color {
        isOn || pressed ? EditorChrome.lavender : Theme.raised
    }

    private var height: CGFloat {
        #if os(macOS)
        compact ? 44 : 50
        #else
        compact ? 56 : 68
        #endif
    }

    private let radius = Theme.Radius.control

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 4).padding(.vertical, 6)
            // Fills the row it is laid out in, so a row of one-line and
            // two-line names is one height.
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: .infinity)
            .foregroundStyle(configuration.role == .destructive ? Theme.danger : EditorChrome.navy)
            // A fill and no outline: the card around the tiles is the box.
            .background(Self.fill(isOn: isOn, pressed: configuration.isPressed),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                if isOn {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(EditorChrome.purple, lineWidth: 1.5)
                }
            }
            .hoverWash(radius: radius)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

/// A longer action, on a row of its own.
struct UtilityRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.app(.subheadline))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 2)
            .foregroundStyle(configuration.role == .destructive ? Theme.danger : EditorChrome.navy)
            .background(configuration.isPressed ? EditorChrome.lavender : EditorChrome.secondaryBackground,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(EditorChrome.border, lineWidth: 0.75)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

/// A tool that is a mode — on or off. While it is on it is marked like a
/// selection: a lavender tile with a violet edge and symbol.
struct UtilityToggleTile: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    let id: String

    var body: some View {
        Button { isOn.toggle() } label: {
            Label { Text(verbatim: title) } icon: { Image(systemName: systemImage) }
        }
        .buttonStyle(UtilityTileStyle(isOn: isOn))
        .labelStyle(UtilityTileLabelStyle(iconTint: isOn ? EditorChrome.purple : nil))
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? L10n.selectionOn : L10n.selectionOff)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// A small "Pro" on a tool whose tile itself asks for a subscription. Compress
/// and Redact open the paywall from the tile; nothing on it said so. The mark
/// is there only while the subscription is missing.
private struct ProMark: ViewModifier {
    let feature: ProFeature

    func body(content: Content) -> some View {
        let locked = !SubscriptionStore.shared.allows(feature)
        content
            .overlay(alignment: .topTrailing) {
                if locked {
                    Text(L10n.utilitiesProMark)
                        .font(.app(.caption2).weight(.semibold))
                        .foregroundStyle(EditorChrome.purple)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(EditorChrome.lavender, in: Capsule())
                        .padding(4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityValue(locked ? L10n.utilitiesProMark : "")
    }
}

/// Switches a tool off and says why. A dimmed tile gave no reason: touching
/// it now shows one, VoiceOver reads it as the hint, and a pointer gets it as
/// the tooltip.
private struct DisabledReason: ViewModifier {
    let reason: String
    let isDisabled: Bool
    @State private var isShowing = false

    func body(content: Content) -> some View {
        content
            .disabled(isDisabled)
            .accessibilityHint(isDisabled ? reason : "")
            .help(isDisabled ? reason : "")
            .overlay {
                if isDisabled {
                    // A disabled button takes no touches; this takes the one
                    // that asks why.
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { isShowing = true }
                        .accessibilityHidden(true)
                }
            }
            .popover(isPresented: $isShowing) {
                Text(verbatim: reason)
                    .font(.app(.footnote))
                    .foregroundStyle(EditorChrome.navy)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Theme.Space.sm)
                    .frame(maxWidth: 260)
                    .presentationCompactAdaptation(.popover)
                    .accessibilityIdentifier("utilities-disabled-reason")
            }
    }
}

/// A small chevron on a tile that opens a menu, so it does not look like the
/// tiles beside it that act at once. It replaces the system's own indicator,
/// which showed on some of these menus and not on others.
private struct MenuMark: ViewModifier {
    /// For a menu that is switched off inside its own definition, where the
    /// environment out here cannot see it.
    var dimmed = false
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .caption2) private var size: CGFloat = 9

    func body(content: Content) -> some View {
        content
            .menuIndicator(.hidden)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "chevron.down")
                    .font(.system(size: min(size, 16), weight: .bold))
                    .foregroundStyle(EditorChrome.secondaryText)
                    .opacity(isEnabled && !dimmed ? 1 : 0.45)
                    .padding(6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

extension View {
    func proMark(_ feature: ProFeature) -> some View { modifier(ProMark(feature: feature)) }

    /// Marks a Document Tools tile that opens a menu.
    func menuTile(dimmed: Bool = false) -> some View { modifier(MenuMark(dimmed: dimmed)) }

    /// `disabled(_:)`, with the reason shown to someone who touches the tile.
    func disabled(_ isDisabled: Bool, because reason: String) -> some View {
        modifier(DisabledReason(reason: reason, isDisabled: isDisabled))
    }
}

/// The one control that shows and hides Document Utilities.
struct UtilitiesToggleButton: View {
    /// ⌥⌘I, as Pages and Keynote show and hide their inspector. It was ⌥⌘0,
    /// which Select also has (⌥⌘0…9 pick the tools, in toolbar order), and
    /// ⌘0 is Zoom to Fit.
    /// Nonisolated, as the tools' keys are (`NotesEditorToolbar.shortcut`), so
    /// tests read it without the main actor.
    nonisolated static var shortcut: KeyEquivalent { "i" }
    @Binding var isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Off while a tool is busy or the document is read only; the plain
    /// style would not show it.
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { isOn.toggle() }
        } label: {
            Image(systemName: "square.3.layers.3d")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(isOn ? Color.white : EditorChrome.navy)
                .frame(width: 36, height: 36)
                .background {
                    if isOn { Circle().fill(EditorChrome.selection) } else { Circle().fill(EditorChrome.lavender) }
                }
                .overlay { Circle().strokeBorder(EditorChrome.purple.opacity(isOn ? 0.6 : 0.25), lineWidth: 1) }
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.documentUtilities)
        .accessibilityValue(isOn ? L10n.selectionOn : L10n.selectionOff)
        .accessibilityIdentifier("editor-panels")
        .keyboardShortcut(Self.shortcut, modifiers: [.command, .option])
        .help(L10n.documentUtilitiesToggleHelp)
    }
}

/// Document Tools on a phone: the same panel, rising from the bottom.
///
/// Drawn inside the editor rather than as a system sheet, because half of
/// what is in it opens a sheet or a picker of its own, and a sheet cannot
/// present from underneath another one. It behaves like one all the same:
/// a handle, two heights, and a swipe down to put it away.
struct UtilitiesDrawer<Content: View>: View {
    let close: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isExpanded = false
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func settle(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { change() }
    }

    var body: some View {
        GeometryReader { proxy in
            let height = isExpanded ? proxy.size.height * 0.92 : min(proxy.size.height * 0.6, 560)
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    // The handle is the drag target, so a drag never fights
                    // the scrolling list of tools below it.
                    // Slate, not the hairline colour: on the paper background
                    // that was about 1.2:1 and the handle could not be seen.
                    Capsule().fill(EditorChrome.secondaryText.opacity(0.45)).frame(width: 36, height: 5)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 4)
                            .onChanged { drag = $0.translation.height }
                            .onEnded { value in
                                let moved = value.translation.height
                                settle {
                                    drag = 0
                                    if moved > 90 { if isExpanded { isExpanded = false } else { close() } }
                                    else if moved < -60 { isExpanded = true }
                                }
                            })
                        .onTapGesture { settle { isExpanded.toggle() } }
                        .accessibilityElement()
                        .accessibilityLabel(isExpanded ? L10n.drawerCollapse : L10n.drawerExpand)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { settle { isExpanded.toggle() } }
                        .accessibilityIdentifier("utilities-drawer-handle")
                    content()
                }
                .frame(maxWidth: .infinity)
                .frame(height: max(height - min(drag, 0), 200))
                .offset(y: max(drag, 0))
                .background(EditorChrome.secondaryBackground)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 16, y: -4)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { close() }
            }
        }
        // Down to the bottom edge of the screen, like any drawer: stopping at
        // the safe area left a strip of page showing underneath it.
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

/// What the lower bar's display button opens: how the page is shown.
struct DisplaySettingsPopover: View {
    @Binding var zoom: CGFloat
    @Binding var fingerDrawing: Bool
    /// Night mode, where the editor offers it.
    var nightMode: Binding<Bool>?
    /// Two-page view and its cover option, where there is room for them.
    var twoPages: Binding<Bool>?
    var coverAlone: Binding<Bool>?
    /// Nil where fitting the width is what "fit" already does (a phone).
    var fitWidth: (() -> Void)?
    let close: () -> Void

    var body: some View {
        // As tall as what is in it where there is room (a popover on iPad
        // and Mac). On a phone it is a half-height sheet, and with the
        // Reading section added there is more here than half a phone shows,
        // so there it scrolls.
        ViewThatFits(in: .vertical) {
            settings
            ScrollView { settings }.accessibilityIdentifier("display-settings-scroll")
        }
        .foregroundStyle(EditorChrome.navy)
        .tint(EditorChrome.purple)
        #if os(macOS)
        // A Mac popover takes its content's smallest width. At that width the
        // seven zoom choices stacked into a column and pushed Fit Page, Night
        // Mode and Two Pages out of the popover. Wide enough for one row.
        .frame(width: 540)
        #else
        .frame(minWidth: 300, idealWidth: 360, maxWidth: .infinity)
        #endif
        .background(EditorChrome.secondaryBackground)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.displaySettings).font(.app(.headline)).accessibilityAddTraits(.isHeader)
                Spacer()
                EditorCloseButton(label: L10n.done, id: "studio-settings-done", isCancelAction: true, action: close)
            }
            PanelSection(title: L10n.displayZoom) {
                PanelSegmented(options: PageZoom.steps.map {
                    .init(value: $0, title: Double($0).formatted(.percent.precision(.fractionLength(0))),
                          id: "display-zoom-\(Int(($0 * 100).rounded()))")
                }, selection: $zoom)
                HStack(spacing: 8) {
                    fitButton(L10n.zoomToFit, symbol: "arrow.up.left.and.down.right.magnifyingglass", id: "display-fit-page") { zoom = 1 }
                    if let fitWidth {
                        fitButton(L10n.displayFitWidth, symbol: "arrow.left.and.right", id: "display-fit-width", action: fitWidth)
                    }
                }
            }
            if nightMode != nil || twoPages != nil {
                ReadingSection(nightMode: nightMode, twoPages: twoPages, coverAlone: coverAlone)
            }
            #if os(iOS)
            PanelSection(title: L10n.markup) {
                PanelToggleRow(title: L10n.drawWithFinger, systemImage: "hand.draw", isOn: $fingerDrawing,
                               id: "studio-finger-drawing", detail: L10n.toolFingerDetail)
            }
            #endif
        }
        .padding(16)
    }

    private func fitButton(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }
                .font(.app(.subheadline).weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(EditorChrome.lavender, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
