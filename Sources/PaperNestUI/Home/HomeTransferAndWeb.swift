import SwiftUI

/// Wi-Fi Transfer and the web browser, as the app offers them outside
/// Import's menu (owner, 2026-11-29: "Wifi transfer and web browser should
/// be on Home screen", then "it should be on left sidebar"). On iPad and the
/// Mac, Wi-Fi Transfer is a row of the left sidebar and the browser a place
/// of its own there (owner, 2026-12-01: "Web browser should have separate
/// section"). A phone has no sidebar: its sidebar column is Home itself, so
/// there both are Home's last section, and the browser is also a tab.
struct TransferAndWebEntry: Identifiable {
    /// "wifi" or "web": the end of the row's and the card's identifiers.
    let id: String
    let title: String
    /// One line on what it is for: under the title on a card, the hint and
    /// the tooltip on a sidebar row.
    let detail: String
    let glyph: TwoToneGlyph
    let action: () -> Void

    /// Wi-Fi Transfer, then the web browser. Both do what Import's menu does
    /// in the library: the transfer's sheet; the Browser place.
    @MainActor static func entries(for model: LibraryModel) -> [TransferAndWebEntry] {
        [
            TransferAndWebEntry(id: "wifi", title: L10n.wifiTitle, detail: L10n.transferWebWifiDetail, glyph: .wifi) {
                model.isShowingTransfer = true
            },
            TransferAndWebEntry(id: "web", title: L10n.transferWebBrowser, detail: L10n.transferWebBrowserDetail,
                                glyph: .browser) {
                model.isShowingWebPage = true
            },
        ]
    }
}

/// A row of the left sidebar that does something instead of going somewhere:
/// it opens its sheet and leaves the selected place as it was. It has no
/// tag, so the list never selects it, and it is drawn like the unselected
/// places above it (`RootView.sidebarLabel`).
struct SidebarActionRow: View {
    let entry: TransferAndWebEntry
    let glyphSize: CGFloat
    /// At the largest text sizes the sidebar's rows are words only.
    let wordsOnly: Bool

    var body: some View {
        Button(action: entry.action) {
            Group {
                if wordsOnly {
                    Text(entry.title).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label {
                        Text(entry.title)
                    } icon: {
                        SidebarGlyph(glyph: entry.glyph, selected: false, size: glyphSize)
                    }
                }
            }
            .font(.app(.body))
            .foregroundStyle(Theme.primaryText)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(entry.detail)
        .accessibilityIdentifier("sidebar-\(entry.id)")
        #if os(macOS)
        .help(entry.detail)
        #endif
    }
}

/// The phone's Home, last section: a heading and a card for each entry, side
/// by side, or one to a row at accessibility text sizes. The symbol sits
/// over the words at every size, so the words have the card's whole width:
/// beside them, "Navigateur" broke in the middle at the largest sizes.
struct HomeTransferAndWebSection: View {
    let model: LibraryModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var glyphSize: CGFloat = 24
    @ScaledMetric(relativeTo: .title2) private var tileSize: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            Text(L10n.transferWebTitle)
                .font(.app(.headline))
                .foregroundStyle(Theme.navy)
                .fixedSize(horizontal: false, vertical: true)
                // As tall as the headings above it, which carry a See All.
                .frame(minHeight: 44)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("home-transfer-web-heading")
            cards
        }
        .buttonStyle(PremiumButtonStyle())
        // Home's end: a little air between the cards and the bottom bar.
        .padding(.bottom, Theme.Space.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-transfer-web")
    }

    @ViewBuilder private var cards: some View {
        let entries = TransferAndWebEntry.entries(for: model)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: Theme.Space.sm) {
                ForEach(entries) { card($0) }
            }
        } else {
            // Both cards are as tall as the taller, as the quick actions are.
            HStack(alignment: .top, spacing: Theme.Space.sm) {
                ForEach(entries) { card($0) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card(_ entry: TransferAndWebEntry) -> some View {
        Button(action: entry.action) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) { tile(entry); words(entry) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(Theme.Space.sm)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(Theme.border, lineWidth: 1) }
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
        }
        // Named by its title; the line under it is the hint.
        .accessibilityLabel(entry.title)
        .accessibilityHint(entry.detail)
        .accessibilityIdentifier("home-\(entry.id)")
    }

    /// Slate on a raised tile: violet is the primary action's and the
    /// selection's.
    private func tile(_ entry: TransferAndWebEntry) -> some View {
        TwoToneIcon(glyph: entry.glyph, palette: .slate, size: glyphSize)
            .frame(width: tileSize, height: tileSize)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
    }

    private func words(_ entry: TransferAndWebEntry) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(entry.title)
                .font(.app(.subheadline).weight(.medium))
                .foregroundStyle(Theme.navy)
            Text(entry.detail)
                .font(.app(.caption))
                .foregroundStyle(Theme.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
