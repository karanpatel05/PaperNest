import Foundation
import PaperTackCore
import PaperTackStore
import SwiftUI

/// Every deck in the library in one place, as GoodNotes keeps its study sets
/// in the library: how many cards are due today and new across them, Study
/// All (a sitting of the whole library's cards, `FlashcardStudyQueue` as for
/// one deck), and each notebook's or document's deck to open and edit.
///
/// A place of its own, shown in the main area (`RootView`): the iPad's and
/// the Mac's sidebar row, the phone's Files tab, and Home's Flashcards card.
/// It sits in the detail column's navigation stack, so it has none of its
/// own; Study All is pushed onto that stack.
struct LibraryFlashcardsView: View {
    private let session: LibrarySession
    @State private var deck: FlashcardDeck
    /// A sitting on show (Study All), held by `RootView`: choosing
    /// Flashcards again ends it.
    @Binding private var studying: Bool
    @State private var opened: FlashcardDeckName?
    /// The library's cards have been read once: until then the place shows
    /// nothing rather than saying there are none.
    @State private var loaded = false
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    #endif

    init(session: LibrarySession, studying: Binding<Bool>) {
        self.session = session
        _studying = studying
        _deck = State(initialValue: FlashcardDeck(libraryStore: session.environment?.store,
                                                  changed: { session.didChange() }))
    }

    var body: some View {
        content
            // The whole main area: on the Mac the empty state is only as big
            // as its words, and the background stopped there (seen in dark,
            // 2026-12-03: a dark box on the split view's slate).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollContentBackground(.hidden)
            .background(Theme.libraryBackground)
            .navigationTitle(L10n.flashcardsTitle)
            #if os(iOS)
            // Inline on a phone, as the library's lists are (`LibraryView`).
            .navigationBarTitleDisplayMode(widthClass == .compact ? .inline : .large)
            #endif
            .navigationDestination(isPresented: $studying) { FlashcardStudyView(deck: deck) }
            .sheet(item: $opened, onDismiss: { Task { await deck.refresh() } }) { opened in
                FlashcardsSheet(itemID: opened.id, store: session.environment?.store,
                                changed: { [session] in session.didChange() })
            }
            .alert(deck.problem ?? "", isPresented: Binding(get: { deck.problem != nil },
                                                           set: { if !$0 { deck.problem = nil } })) {
                Button(L10n.ok, role: .cancel) {}
            }
            // Read when shown, and again on the session's change token
            // (this window's changes, other windows', sync's), as the
            // library's lists are. Tested: the first read and the counts
            // after a sitting. Not tested: a change from elsewhere while the
            // place is on show.
            .task(id: session.changeToken) {
                await deck.refresh()
                loaded = true
            }
            // Back from a sitting: the counts as they now stand.
            .onChange(of: studying) { _, isStudying in
                if !isStudying { Task { await deck.refresh() } }
            }
    }

    @ViewBuilder private var content: some View {
        if !loaded {
            Color.clear
        } else if deck.readFailed && deck.cards.isEmpty {
            AppEmptyState(title: L10n.flashcardsReadFailed, systemImage: "exclamationmark.triangle")
                .accessibilityIdentifier("library-flashcards-read-failed")
        } else if deck.cards.isEmpty {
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
                    // The fill behind a white label (`Theme.filledAction`): in
                    // the dark the accent is a light violet, and white on it
                    // could hardly be read (seen 2026-12-03).
                    .tint(Theme.filledAction)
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
/// It opens the library's Flashcards in the main area (`RootView`), as See
/// All opens Folders.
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
        // Named and valued on the button itself, as Transfer & Web's cards
        // are. Wrapped in an element of its own (`children: .ignore`) it lost
        // the button's press on the Mac: AXPress, which VoiceOver sends, did
        // nothing (seen 2026-12-03).
        Button(action: open) { card }
            .buttonStyle(PremiumButtonStyle())
            .accessibilityLabel(L10n.flashcardsTitle)
            .accessibilityValue(L10n.flashcardsSummary(summary.due, summary.new))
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
