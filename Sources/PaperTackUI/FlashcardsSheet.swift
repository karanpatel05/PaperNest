import Foundation
import Observation
import PaperTackCore
import PaperTackStore
import SwiftUI

/// Flashcards as a sheet shows them: one notebook's or document's deck, or
/// every deck in the library (`Scope.library`, the library's Flashcards).
/// Read from the library, changed there first, then shown (a card never
/// appears saved before it is). Each change is written against the card's
/// own notebook, so the library's deck studies and edits any card.
@MainActor @Observable
final class FlashcardDeck {
    enum Scope: Equatable {
        case item(ItemID)
        case library
    }

    let scope: Scope
    private let store: LibraryStore?
    /// Told after each change is saved (`LibrarySession.didChange`), so sync
    /// looks at once rather than at its next round.
    private let changed: () -> Void
    /// Whether the deck's document is read only now: its cards are then
    /// studied but not made, edited or deleted (owner, 2026-12-03: "Yes,
    /// lock everything except reading"). Read each time it is asked, so a
    /// sheet left open follows the document. Set by `init(document:)`.
    private var isLocked: @MainActor () -> Bool = { false }
    /// Set by `init(document:)`: the open document says whether it is read
    /// only (`isLocked`). Otherwise the library says, as the cards are read.
    private var followsDocument = false
    /// For a deck opened without its document's screen (the library's
    /// Flashcards place): the document was read only when its cards were
    /// last read (`LibraryStore.isReadOnly`), so the deck is locked the same
    /// way, from outside the editor too.
    private(set) var itemIsReadOnly = false
    private(set) var cards: [Flashcard] = []
    /// The notebooks and documents with cards, by name (`.library` only).
    private(set) var decks: [FlashcardDeckName] = []
    /// Where each card's picture is on this device, by original; none for a
    /// picture still only in iCloud.
    private(set) var pictureURLs: [AssetID: URL] = [:]
    /// Something to tell the person (a card that could not be saved), once.
    var problem: String?
    /// The last read of the cards failed. The cards already shown stay, and
    /// none shown is not the same as none kept: the sheets say so.
    private(set) var readFailed = false

    /// `changed` has no default, so a caller cannot leave sync out.
    init(itemID: ItemID, store: LibraryStore?, changed: @escaping () -> Void) {
        scope = .item(itemID)
        self.store = store
        self.changed = changed
    }

    /// Every deck in the library.
    init(libraryStore store: LibraryStore?, changed: @escaping () -> Void) {
        scope = .library
        self.store = store
        self.changed = changed
    }

    /// A notebook's or document's deck, from its own screen (the title
    /// menu's Flashcards…, Make Flashcard): each change tells the session
    /// (`LibrarySession.didChange`), so sync looks at once, and the deck is
    /// locked while the document is read only. Both start here, so neither
    /// can forget either.
    convenience init(document model: DocumentModel) {
        let session = model.session
        self.init(itemID: model.itemID, store: session.environment?.store, changed: { session.didChange() })
        isLocked = { [weak model] in model?.isReadOnly ?? false }
        followsDocument = true
    }

    /// Cards can be made, edited and deleted: not while the document is read
    /// only, whether it is open or the deck was opened from the library.
    /// Studying them is allowed either way.
    var editsCards: Bool { followsDocument ? !isLocked() : !itemIsReadOnly }

    /// The notebook or document, for one deck.
    var itemID: ItemID? {
        if case .item(let id) = scope { return id }
        return nil
    }

    func refresh() async {
        guard let store else { return }
        do {
            switch scope {
            case .item(let id):
                cards = try await store.flashcards(of: id)
                itemIsReadOnly = try await store.isReadOnly(id)
            case .library:
                cards = try await store.allFlashcards()
                decks = try await store.flashcardDecks().map { FlashcardDeckName(id: $0.id, name: $0.name) }
            }
            readFailed = false
        } catch {
            readFailed = true
        }
        var urls: [AssetID: URL] = [:]
        for picture in cards.compactMap(\.picture) where urls[picture.assetID] == nil {
            guard (try? await store.flashcardPictureIsOnlyInICloud(picture)) == false,
                  let url = try? await store.flashcardPictureURL(picture) else { continue }
            urls[picture.assetID] = url
        }
        pictureURLs = urls
    }

    /// Where `picture` is on this device, or nil while it is only in iCloud.
    func pictureURL(_ picture: FlashcardPicture) -> URL? { pictureURLs[picture.assetID] }

    /// The cards of one notebook or document in the deck.
    func cards(of item: ItemID) -> [Flashcard] { cards.filter { $0.itemID == item } }

    /// How many of `cards` are due today (not counting new ones) and how many
    /// are new, as the deck and the library's Flashcards say.
    nonisolated static func counts(of cards: [Flashcard], at now: Date = Date(),
                                   calendar: Calendar = .autoupdatingCurrent) -> (due: Int, new: Int) {
        let due = cards.filter { !$0.schedule.isNew && FlashcardScheduler.isDue($0.schedule, at: now, calendar: calendar) }
        return (due.count, cards.filter(\.schedule.isNew).count)
    }

    /// Due today, not counting new cards.
    func dueCount(at now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) -> Int {
        Self.counts(of: cards, at: now, calendar: calendar).due
    }

    var newCount: Int { cards.filter(\.schedule.isNew).count }

    /// A new card in this deck's notebook; the library's deck has none to add to.
    @discardableResult
    func add(front: String, back: String, picture: FlashcardPictureEdit = .unchanged) async -> Bool {
        do {
            guard editsCards, let store, let itemID else { throw CancellationError() }
            _ = try await store.addFlashcard(front: front, back: back, picture: picture, to: itemID)
            await saved()
            return true
        } catch {
            problem = L10n.flashcardFailed
            return false
        }
    }

    @discardableResult
    func update(_ card: Flashcard, front: String, back: String, picture: FlashcardPictureEdit = .unchanged) async -> Bool {
        do {
            guard editsCards, let store else { throw CancellationError() }
            try await store.updateFlashcard(card.id, of: card.itemID, front: front, back: back, picture: picture)
            await saved()
            return true
        } catch {
            problem = L10n.flashcardFailed
            return false
        }
    }

    func delete(_ card: Flashcard) async {
        guard editsCards, (try? await store?.deleteFlashcard(card.id, of: card.itemID)) != nil else { return }
        await saved()
    }

    /// Records the answer, then shows the card as it now stands.
    @discardableResult
    func review(_ card: Flashcard, grade: FlashcardGrade) async -> Bool {
        do {
            guard let store else { throw CancellationError() }
            try await store.reviewFlashcard(card.id, of: card.itemID, grade: grade)
            await saved()
            return true
        } catch {
            problem = L10n.flashcardFailed
            return false
        }
    }

    private func saved() async {
        changed()
        await refresh()
    }
}

/// A notebook or document that has cards, as the library's Flashcards lists it.
struct FlashcardDeckName: Identifiable, Hashable {
    let id: ItemID
    let name: String
}

/// One sitting of study: the cards due today, earliest first, then new cards
/// in the order they were made, at most `newLimit` of them. A card answered
/// Again goes to the back of the sitting and comes round once more; any
/// other answer takes it out.
struct FlashcardStudyQueue: Equatable {
    static let newLimit = 20

    private(set) var remaining: [Flashcard.ID]
    /// Cards answered with something other than Again.
    private(set) var finished = 0
    /// The cards in the sitting.
    let total: Int

    init(cards: [Flashcard], at now: Date, calendar: Calendar = .autoupdatingCurrent, newLimit: Int = newLimit) {
        let due = cards.filter { !$0.schedule.isNew && FlashcardScheduler.isDue($0.schedule, at: now, calendar: calendar) }
            .sorted { ($0.schedule.dueAt ?? .distantPast, $0.createdAt) < ($1.schedule.dueAt ?? .distantPast, $1.createdAt) }
        let new = cards.filter(\.schedule.isNew).prefix(newLimit)
        remaining = (due + new).map(\.id)
        total = remaining.count
    }

    var current: Flashcard.ID? { remaining.first }
    var isDone: Bool { remaining.isEmpty }
    /// 1-based, for "Card 3 of 12".
    var position: Int { min(finished + 1, max(total, 1)) }

    mutating func answer(_ grade: FlashcardGrade) {
        guard !remaining.isEmpty else { return }
        let card = remaining.removeFirst()
        if grade == .again { remaining.append(card) } else { finished += 1 }
    }
}

/// What a grade would give, shown under it: "10 min", "2 d", "3 mo".
enum FlashcardIntervalText {
    static func after(_ schedule: FlashcardSchedule, grade: FlashcardGrade, at now: Date = Date()) -> String {
        let next = FlashcardScheduler.next(after: schedule, grade: grade, at: now)
        let seconds = (next.dueAt ?? now).timeIntervalSince(now)
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = seconds < 86_400 ? [.minute, .hour] : [.day, .month, .year]
        var calendar = Calendar.autoupdatingCurrent
        calendar.locale = Locale(identifier: ResourceBundle.ui.preferredLocalizations.first ?? "en")
        formatter.calendar = calendar
        return formatter.string(from: max(seconds, 60)) ?? ""
    }
}

/// Flashcards for a notebook or document, from the title menu: the cards,
/// how many are due today, New Card, and Study. Studying shows a card's front,
/// then its back, and asks how well it was remembered.
struct FlashcardsSheet: View {
    @State private var deck: FlashcardDeck
    @Environment(\.dismiss) private var dismiss
    /// For its change token: the deck is read again when the library changes
    /// while the sheet is open (another window, sync), not only when it opens.
    @Environment(LibrarySession.self) private var session: LibrarySession?
    @State private var editing: FlashcardEditorRequest?
    @State private var studying = false

    /// `changed` is told after each change is saved (the session's
    /// `didChange`, so sync looks at once).
    init(itemID: ItemID, store: LibraryStore?, changed: @escaping () -> Void) {
        _deck = State(initialValue: FlashcardDeck(itemID: itemID, store: store, changed: changed))
    }

    /// The open document's deck, from its title menu (`FlashcardDeck(document:)`).
    init(model: DocumentModel) {
        _deck = State(initialValue: FlashcardDeck(document: model))
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L10n.flashcardsTitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { toolbar }
                .navigationDestination(isPresented: $studying) { FlashcardStudyView(deck: deck) }
                .sheet(item: $editing) { request in FlashcardEditor(deck: deck, request: request) }
                .alert(deck.problem ?? "", isPresented: Binding(get: { deck.problem != nil }, set: { if !$0 { deck.problem = nil } })) {
                    Button(L10n.ok, role: .cancel) {}
                }
        }
        .task(id: session?.changeToken) { await deck.refresh() }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button(L10n.done) { dismiss() }.accessibilityIdentifier("flashcards-done")
        }
        if deck.editsCards {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = FlashcardEditorRequest(card: nil) } label: { Label(L10n.flashcardNew, systemImage: "plus") }
                    .accessibilityIdentifier("flashcards-new")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if deck.readFailed && deck.cards.isEmpty {
            AppEmptyState(title: L10n.flashcardsReadFailed, systemImage: "exclamationmark.triangle")
                .accessibilityIdentifier("flashcards-read-failed")
        } else if deck.cards.isEmpty {
            AppEmptyState(title: L10n.flashcardsEmptyTitle, systemImage: "rectangle.on.rectangle.angled",
                          description: L10n.flashcardsEmptyMessage) {
                Button(L10n.flashcardNew) { editing = FlashcardEditorRequest(card: nil) }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.filledAction)
                    .accessibilityIdentifier("flashcards-new-empty")
            }
            .accessibilityIdentifier("flashcards-empty")
            // Read only: no card to make (the toolbar's New is gone too).
            .disabled(!deck.editsCards)
        } else {
            List {
                Section {
                    let due = deck.dueCount(), new = deck.newCount
                    Text(L10n.flashcardsSummary(due, new))
                        .accessibilityIdentifier("flashcards-summary")
                    Button { studying = true } label: {
                        Label(L10n.flashcardsStudy, systemImage: "brain.head.profile").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    // White on the accent was hard to read in dark mode.
                    .tint(Theme.filledAction)
                    .disabled(due + min(new, FlashcardStudyQueue.newLimit) == 0)
                    .accessibilityIdentifier("flashcards-study")
                } footer: {
                    Text(L10n.flashcardsFooter)
                }
                Section(L10n.flashcardsCount(deck.cards.count)) {
                    ForEach(Array(deck.cards.enumerated()), id: \.element.id) { index, card in
                        cardRow(card, index: index)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cardRow(_ card: Flashcard, index: Int) -> some View {
        if deck.editsCards {
            Button { editing = FlashcardEditorRequest(card: card) } label: { cardFace(card) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("flashcard-\(index)")
                .swipeActions {
                    Button(role: .destructive) { Task { await deck.delete(card) } } label: { Label(L10n.flashcardDelete, systemImage: "trash") }
                }
                .contextMenu {
                    Button(role: .destructive) { Task { await deck.delete(card) } } label: { Label(L10n.flashcardDelete, systemImage: "trash") }
                }
        } else {
            // Read only: the card to read, not to open or delete.
            cardFace(card)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("flashcard-\(index)")
        }
    }

    private func cardFace(_ card: Flashcard) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if card.front.isEmpty && card.back.isEmpty {
                    Text(L10n.flashcardPicture).font(.app(.body).weight(.medium)).foregroundStyle(Theme.secondaryText)
                } else {
                    Text(verbatim: card.front).font(.app(.body).weight(.medium)).lineLimit(2)
                    Text(verbatim: card.back).font(.app(.subheadline)).foregroundStyle(Theme.secondaryText).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let picture = card.picture {
                FlashcardPictureView(url: deck.pictureURL(picture), maxHeight: 44)
                    .frame(width: 56)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

struct FlashcardEditorRequest: Identifiable {
    let id = UUID()
    /// Nil for a new card.
    let card: Flashcard?
    /// A new card's front to begin with: the lasso's words
    /// (`SelectionFlashcard`). Empty for a card typed from scratch.
    var front = ""
    /// Shown under the front: where its words came from, or why some are not
    /// there.
    var note: String?
    /// Words still on their way for the front (handwriting being read). When
    /// they come they replace the front, unless it was changed meanwhile.
    var reading: (@MainActor () async -> FlashcardFrontReading)?
    /// A new card's picture to begin with: the lasso's selection, drawn.
    var picture: FlashcardEditorPicture?
}

/// What reading a selection's handwriting gave a new card's front.
struct FlashcardFrontReading: Equatable {
    let front: String
    let note: String?
}

/// A card's two sides, typed. Save keeps it and closes; a card with nothing
/// on either side cannot be saved.
struct FlashcardEditor: View {
    let deck: FlashcardDeck
    let request: FlashcardEditorRequest
    /// Called once the card is saved, before the editor closes.
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var front: String
    @State private var back: String
    @State private var note: String?
    @State private var picture: FlashcardEditorPicture?
    @State private var saving = false
    @State private var isReading = false
    @State private var hasRead = false

    init(deck: FlashcardDeck, request: FlashcardEditorRequest, onSave: @escaping () -> Void = {}) {
        self.deck = deck
        self.request = request
        self.onSave = onSave
        _front = State(initialValue: request.card?.front ?? request.front)
        _back = State(initialValue: request.card?.back ?? "")
        _note = State(initialValue: request.note)
        _picture = State(initialValue: request.picture ?? request.card?.picture.map {
            FlashcardEditorPicture(source: .kept($0.assetID), side: $0.side, url: deck.pictureURL($0))
        })
    }

    /// Nothing to keep: no words on either side and no picture.
    private var isEmpty: Bool {
        picture == nil && front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L10n.flashcardFrontPrompt, text: $front, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityIdentifier("flashcard-front")
                    if isReading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(L10n.handwritingReading).foregroundStyle(Theme.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("flashcard-reading")
                    }
                } header: {
                    Text(L10n.flashcardFront)
                } footer: {
                    if let note {
                        Text(note).accessibilityIdentifier("flashcard-note")
                    }
                }
                Section(L10n.flashcardBack) {
                    TextField(L10n.flashcardBackPrompt, text: $back, axis: .vertical)
                        .lineLimit(2...8)
                        .accessibilityIdentifier("flashcard-back")
                }
                pictureSection
            }
            .formStyle(.grouped)
            .navigationTitle(request.card == nil ? L10n.flashcardNew : L10n.flashcardEdit)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }.accessibilityIdentifier("flashcard-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.flashcardSave) { Task { await save() } }
                        .disabled(isEmpty || saving)
                        .accessibilityIdentifier("flashcard-save")
                }
            }
        }
        .task { await readFront() }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    /// The picture, which side it is on (inline rows: a pop-up menu would cut
    /// the French and Spanish short), and Remove Picture.
    @ViewBuilder private var pictureSection: some View {
        if let picture {
            Section(L10n.flashcardPicture) {
                FlashcardPictureView(url: picture.url)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.flashcardPicture)
                    .accessibilityValue(picture.side == .front ? L10n.flashcardFront : L10n.flashcardBack)
                    .accessibilityIdentifier("flashcard-picture")
                sideRow(.front)
                sideRow(.back)
                Button(role: .destructive) { self.picture = nil } label: {
                    Label(L10n.flashcardRemovePicture, systemImage: "trash")
                }
                .accessibilityIdentifier("flashcard-picture-remove")
            }
        }
    }

    private func sideRow(_ side: FlashcardPicture.Side) -> some View {
        let isOn = picture?.side == side
        return Button { picture?.side = side } label: {
            HStack {
                Text(side == .front ? L10n.flashcardPictureOnFront : L10n.flashcardPictureOnBack)
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if isOn { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("flashcard-picture-\(side.rawValue)")
        .accessibilityValue(isOn ? L10n.selectionOn : L10n.selectionOff)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Waits for the words still on their way, once; they take the front's
    /// place only if it is as it was when the reading began.
    private func readFront() async {
        guard let reading = request.reading, !hasRead else { return }
        hasRead = true
        isReading = true
        let begun = front
        let result = await reading()
        isReading = false
        if front == begun { front = result.front }
        note = result.note
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let edit = FlashcardEditorPicture.edit(from: request.card?.picture, to: picture)
        let saved = if let card = request.card {
            await deck.update(card, front: front, back: back, picture: edit)
        } else {
            await deck.add(front: front, back: back, picture: edit)
        }
        if saved {
            onSave()
            dismiss()
        }
    }
}

/// One sitting: the front, Show Answer, the back, and four answers, each with
/// the gap it would give. Every answer is saved before the next card shows.
struct FlashcardStudyView: View {
    let deck: FlashcardDeck
    @State private var queue: FlashcardStudyQueue?
    @State private var showingBack = false
    @State private var saving = false

    var body: some View {
        Group {
            if let queue, let id = queue.current, let card = deck.cards.first(where: { $0.id == id }) {
                cardFace(card, queue: queue)
            } else if queue != nil {
                finished
            } else {
                ProgressView()
            }
        }
        .navigationTitle(L10n.flashcardsStudy)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            if queue == nil { queue = FlashcardStudyQueue(cards: deck.cards, at: Date()) }
        }
    }

    private func cardFace(_ card: Flashcard, queue: FlashcardStudyQueue) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(L10n.flashcardsProgress(queue.position, queue.total))
                    .font(.app(.footnote)).foregroundStyle(Theme.secondaryText)
                    .accessibilityIdentifier("flashcard-progress")
                VStack(alignment: .leading, spacing: 14) {
                    Text(L10n.flashcardFront).font(.app(.caption).weight(.semibold)).foregroundStyle(Theme.secondaryText)
                    if !card.front.isEmpty {
                        Text(verbatim: card.front).font(.app(.title3).weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    studyPicture(card, on: .front)
                    if showingBack {
                        Divider()
                        Text(L10n.flashcardBack).font(.app(.caption).weight(.semibold)).foregroundStyle(Theme.secondaryText)
                        // No blank line above a picture that is the whole answer.
                        if !card.back.isEmpty || card.picture?.side != .back {
                            Text(verbatim: card.back).font(.app(.body))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("flashcard-answer")
                        }
                        studyPicture(card, on: .back)
                    }
                }
                .padding(20)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("flashcard-card")
                .accessibilityValue(showingBack ? L10n.flashcardBack : L10n.flashcardFront)
                if showingBack {
                    grades(card)
                } else {
                    Button { showingBack = true } label: { Text(L10n.flashcardShowAnswer).frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.filledAction)
                        .controlSize(.large)
                        .accessibilityIdentifier("flashcard-show-answer")
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder private func studyPicture(_ card: Flashcard, on side: FlashcardPicture.Side) -> some View {
        if let picture = card.picture, picture.side == side {
            FlashcardPictureView(url: deck.pictureURL(picture), maxHeight: 260)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.flashcardPicture)
                .accessibilityIdentifier("flashcard-study-picture-\(side.rawValue)")
        }
    }

    /// Two by two, so the words and their gaps fit an iPhone in every language.
    private func grades(_ card: Flashcard) -> some View {
        let now = Date()
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(FlashcardGrade.allCases, id: \.self) { grade in
                // Saving is set before the answer's work starts, so a second
                // quick tap cannot grade the card twice.
                Button {
                    guard !saving else { return }
                    saving = true
                    Task { await answer(card, grade) }
                } label: {
                    VStack(spacing: 2) {
                        Text(grade.title).font(.app(.body).weight(.semibold))
                        Text(verbatim: FlashcardIntervalText.after(card.schedule, grade: grade, at: now))
                            .font(.app(.caption)).foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.bordered)
                .tint(grade == .again ? Theme.danger : Theme.accent)
                .disabled(saving)
                .accessibilityIdentifier("flashcard-grade-\(grade)")
            }
        }
    }

    /// Called with `saving` already set (see `grades`).
    private func answer(_ card: Flashcard, _ grade: FlashcardGrade) async {
        defer { saving = false }
        guard await deck.review(card, grade: grade) else { return }
        queue?.answer(grade)
        showingBack = false
    }

    private var finished: some View {
        AppEmptyState(title: L10n.flashcardsFinishedTitle, systemImage: "checkmark.circle",
                      description: finishedMessage) { EmptyView() }
            .accessibilityIdentifier("flashcards-finished")
    }

    private var finishedMessage: String {
        let studied = L10n.flashcardsFinishedMessage(queue?.finished ?? 0)
        guard let next = deck.cards.compactMap(\.schedule.dueAt).filter({ $0 > Date() }).min() else { return studied }
        let when = next.formatted(.relative(presentation: .named, unitsStyle: .wide))
        return studied + " " + L10n.flashcardsNextDue(when)
    }
}
