import Foundation
import PaperTackCore
import PaperTackStore
import SwiftUI

/// Every deck in the library in one place, as GoodNotes keeps its study sets
/// in the library: how many cards are due today and new across them, Study
/// All (a sitting of the whole library's cards, `FlashcardStudyQueue` as for
/// one deck), and each notebook's or document's deck to open and edit. From
/// Home's Flashcards card.
struct LibraryFlashcardsSheet: View {
    private let session: LibrarySession
    @State private var deck: FlashcardDeck
    @State private var studying = false
    @State private var opened: FlashcardDeckName?
    @Environment(\.dismiss) private var dismiss

    init(session: LibrarySession) {
        self.session = session
        _deck = State(initialValue: FlashcardDeck(libraryStore: session.environment?.store,
                                                  changed: { session.didChange() }))
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L10n.flashcardsTitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.done) { dismiss() }.accessibilityIdentifier("library-flashcards-done")
                    }
                }
                .navigationDestination(isPresented: $studying) { FlashcardStudyView(deck: deck) }
                .sheet(item: $opened, onDismiss: { Task { await deck.refresh() } }) { opened in
                    FlashcardsSheet(itemID: opened.id, store: session.environment?.store,
                                    changed: { [session] in session.didChange() })
                }
                .alert(deck.problem ?? "", isPresented: Binding(get: { deck.problem != nil },
                                                               set: { if !$0 { deck.problem = nil } })) {
                    Button(L10n.ok, role: .cancel) {}
                }
        }
        .task { await deck.refresh() }
        // Back from a sitting: the counts as they now stand.
        .onChange(of: studying) { _, isStudying in
            if !isStudying { Task { await deck.refresh() } }
        }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 440)
        #endif
    }

    @ViewBuilder private var content: some View {
        if deck.cards.isEmpty {
            AppEmptyState(title: L10n.flashcardsEmptyTitle, systemImage: "rectangle.on.rectangle.angled",
                          description: L10n.flashcardsLibraryEmpty) { EmptyView() }
                .accessibilityIdentifier("library-flashcards-empty")
        } else {
            List {
                Section {
                    let counts = FlashcardDeck.counts(of: deck.cards)
                    Text(L10n.flashcardsSummary(counts.due, counts.new))
                        .accessibilityIdentifier("library-flashcards-summary")
                    Button { studying = true } label: {
                        Label(L10n.flashcardsStudyAll, systemImage: "brain.head.profile").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(counts.due + min(counts.new, FlashcardStudyQueue.newLimit) == 0)
                    .accessibilityIdentifier("library-flashcards-study")
                }
                Section(L10n.flashcardsDecks) {
                    ForEach(Array(deck.decks.enumerated()), id: \.element.id) { index, item in
                        deckRow(item, index: index)
                    }
                }
            }
        }
    }

    private func deckRow(_ item: FlashcardDeckName, index: Int) -> some View {
        let cards = deck.cards(of: item.id)
        let counts = FlashcardDeck.counts(of: cards)
        return Button { opened = item } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.name).font(.app(.body).weight(.medium)).lineLimit(2)
                    Text(L10n.flashcardsDeckDetail(counts.due, counts.new, cards.count))
                        .font(.app(.subheadline)).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-flashcards-deck-\(index)")
    }
}

/// Home's Flashcards card, there once the library has cards: what is due
/// today and new across every deck; it opens the library's Flashcards.
///
/// Home reads the counts (`summary(in:)`) and shows the card only when
/// there are cards. The reading is Home's, not the card's: a view that shows
/// nothing never appears, so a card loading itself would never be shown.
/// Home presents the sheet too, outside its navy text, which a sheet shown
/// from inside it would take on (it did: Study All navy on violet).
struct HomeFlashcardsCard: View {
    let summary: Summary
    let open: () -> Void

    struct Summary: Equatable {
        var cards: Int
        var due: Int
        var new: Int
    }

    /// The library's cards counted; nil while the library is not open.
    static func summary(in session: LibrarySession) async -> Summary? {
        guard let store = session.environment?.store, let cards = try? await store.allFlashcards() else { return nil }
        let counts = FlashcardDeck.counts(of: cards)
        return Summary(cards: cards.count, due: counts.due, new: counts.new)
    }

    var body: some View {
        Button(action: open) { card }
            .buttonStyle(PremiumButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.flashcardsTitle)
            .accessibilityValue(L10n.flashcardsSummary(summary.due, summary.new))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("home-flashcards")
    }

    private var card: some View {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.navy)
                .frame(width: 36, height: 36)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(L10n.flashcardsTitle).font(.app(.subheadline).weight(.medium)).foregroundStyle(Theme.navy)
                Text(L10n.flashcardsSummary(summary.due, summary.new))
                    .font(.app(.caption)).foregroundStyle(Theme.secondaryText)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(Theme.Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(Theme.border, lineWidth: 1) }
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
    }
}
