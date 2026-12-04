import PaperTackCore
import PaperTackStore
import SwiftUI

/// Home. One set of quick actions, the documents touched most recently and,
/// folders. Every count and row comes from the library store.
/// Phone uses recent rows; wider layouts use spacious preview cards.
/// Scan and Files stay in the phone bar; iPad keeps its Scan action.
struct DashboardView: View {
    @Bindable var model: LibraryModel
    var compact: Bool
    var openFile: (LibraryStore.ItemSummary) -> Void
    var showLibrary: () -> Void
    var showFolders: () -> Void
    /// The library's Flashcards, a place in the main area (`RootView`).
    var showFlashcards: () -> Void
    var openFolder: (Folder) -> Void
    var newFolder: () -> Void
    var renameFolder: (Folder) -> Void
    var deleteFolder: (Folder) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Matches the `.title2` the name beside it is set in, and grows with it.
    @ScaledMetric(relativeTo: .title2) private var headerMarkSize: CGFloat = 29
    @ScaledMetric(relativeTo: .title2) private var profileGlyphSize: CGFloat = 26
    @State private var showProfile = false
    @State private var homeSearch = ""
    @State private var creatingNotebook = false
    @State private var createdItemID: ItemID?
    @State private var renaming: LibraryStore.ItemSummary?
    @State private var renameText = ""
    @State private var exporting: LibraryStore.ItemSummary?
    /// The library's cards counted, for the Flashcards card; nil until read.
    @State private var flashcards: HomeFlashcardsCard.Summary?

    /// The approved Home preview shows three; See All opens the complete library.
    private var recent: [LibraryStore.ItemSummary] {
        Array(model.dashboardItems.prefix(3))
    }

    /// How many folder cards Home shows before See All takes over.
    private static let folderLimit = 8

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 16 : 16) {
            header
            if compact {
                greeting
                searchField
            }
            HomeQuickActionsRow(actions: quickActions, tinted: compact)
            recentSection
            // Every deck's cards, once the library has any; it opens the
            // library's Flashcards, as the sidebar's row and the phone's
            // Files tab do.
            if let flashcards, flashcards.cards > 0 {
                HomeFlashcardsCard(summary: flashcards, open: showFlashcards)
            }
            if !model.folders.isEmpty { foldersSection }
            // The phone has no sidebar to keep these in (owner, 2026-11-29).
            if compact { HomeTransferAndWebSection(model: model) }
        }
        .foregroundStyle(Theme.navy)
        // A search submitted from Home belongs to that library visit. Returning
        // Home must not leave an invisible filter on later folder navigation.
        .onAppear {
            model.searchText = ""
            Task { await loadFlashcards() }
        }
        // Read again once the library is open and whenever it changes.
        .task(id: "\(model.session.environment != nil)-\(model.session.changeToken)") { await loadFlashcards() }
        .sheet(isPresented: $creatingNotebook, onDismiss: openCreatedNotebook) {
            NotebookCreationSheet(model: model) { createdItemID = $0 }
        }
        .sheet(item: $exporting) { ExportLoader(itemID: $0.id, currentPageID: nil) }
        .alert(L10n.renameTitle, isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { item in
            TextField(L10n.renamePlaceholder, text: $renameText)
            Button(L10n.cancel, role: .cancel) { renaming = nil }
            Button(L10n.ok) {
                let name = renameText
                Task { await model.rename(item.id, to: name) }
                renaming = nil
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            Task { await model.importFiles(files, chooseLocation: true) }
            return true
        }
        #if os(macOS)
        .onPasteCommand(of: Clipboard.pasteableTypes) { _ in
            guard let content = Clipboard.read() else { return }
            switch content {
            case .files(let urls): Task { await model.importFiles(urls, chooseLocation: true) }
            case .image(let data):
                Task { await model.importImages([data], name: L10n.pastedImageName(Date().formatted()), chooseLocation: true) }
            }
        }
        #endif
    }

    private func loadFlashcards() async {
        guard let summary = await HomeFlashcardsCard.summary(in: model.session), summary != flashcards else { return }
        flashcards = summary
    }

    // MARK: - Header

    private var header: some View {
        Group {
            if compact && dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        BrandMark.image(size: headerMarkSize).foregroundStyle(Theme.accent)
                        Spacer(minLength: 12)
                        headerControls
                    }
                    Text(verbatim: Brand.displayName).font(.app(.title2).weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("home-brand")
                }
            } else if compact {
                HStack(spacing: 12) {
                    HStack(spacing: 10) {
                        BrandMark.image(size: headerMarkSize).foregroundStyle(Theme.accent)
                        Text(verbatim: Brand.displayName).font(.app(.title2).weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("home-brand")
                    }
                    Spacer(minLength: 8)
                    headerControls
                }
            } else if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 16) {
                    HStack { greeting; Spacer(minLength: 8); headerControls }
                    searchField
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) {
                        greeting
                        Spacer(minLength: 16)
                        searchField.frame(minWidth: 200, idealWidth: 260, maxWidth: 320)
                        headerControls
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        HStack { greeting; Spacer(minLength: 8); headerControls }
                        searchField
                    }
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
            TextField(L10n.homeSearchPlaceholder, text: $homeSearch)
                .textFieldStyle(.plain)
                .onSubmit(submitSearch)
                .accessibilityIdentifier("home-search")
                #if os(iOS)
                .submitLabel(.search)
                #endif
            if !homeSearch.isEmpty {
                Button(action: submitSearch) {
                    Image(systemName: "arrow.right.circle.fill").font(.title3)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
                .accessibilityLabel(L10n.find)
                .accessibilityIdentifier("home-search-submit")
            }
        }
        .font(.app(.body))
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay { RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(Theme.border, lineWidth: 1) }
    }

    private func submitSearch() {
        let query = homeSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        model.contentKind = .all
        model.searchText = query
        showLibrary()
    }

    @ViewBuilder private var headerControls: some View {
        if compact {
            // Draws nothing in a build without iCloud. The wide layouts show
            // sync in the sidebar instead.
            CloudSyncStatusView(session: model.session, style: .compact)
        }
        Button { showProfile = true } label: {
            TwoToneIcon(glyph: .profile, palette: .slate, size: profileGlyphSize)
                .frame(minWidth: 44, minHeight: 44)
                .background(Theme.raised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.profile)
        .accessibilityIdentifier("home-profile")
        #if os(macOS)
        .help(L10n.profile)
        #endif
        .sheet(isPresented: $showProfile) { ProfileView(session: model.session, store: .shared) }
    }

    private var greeting: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text(HomeGreeting.text(at: context.date)).font(compact ? .app(.title2).weight(.semibold) : .app(.title).weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home-greeting")
                Text(L10n.homeSubtitle).font(.app(.subheadline)).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Quick actions

    /// New Note, Import File (Files or Photos) and New Folder everywhere. iPad adds Scan, which
    /// its sidebar does not have; the phone has Scan in its bottom bar; the
    /// Mac has no camera to scan with.
    private var quickActions: [HomeQuickAction] {
        var actions: [HomeQuickAction] = []
        #if os(iOS)
        if !compact {
            actions.append(HomeQuickAction(id: "home-scan", title: L10n.scan, glyph: .scan,
                                           isEnabled: DocumentCameraView.isSupported,
                                           hint: DocumentCameraView.isSupported ? "" : L10n.scanUnsupported) {
                model.isShowingScanner = true
            })
        }
        #endif
        actions.append(HomeQuickAction(id: "home-new-note", title: L10n.homeNewNote, glyph: .newNote) {
            creatingNotebook = true
        })
        // Files or Photos (owner, 2026-11-24): one card, a menu. The phone's
        // Home has the web page and Wi-Fi transfer in a section of their own,
        // so its card does not repeat them.
        actions.append(HomeQuickAction(id: "home-import", title: L10n.homeImportFile, glyph: .importFile,
                                       choices: compact ? ImportSource.homeChoices(for: model)
                                                        : ImportSource.choices(for: model)) {
            model.isShowingFileImporter = true
        })
        actions.append(HomeQuickAction(id: "home-new-folder", title: L10n.newFolder, glyph: .newFolder,
                                       action: newFolder))
        return actions
    }

    private func openCreatedNotebook() {
        guard let id = createdItemID else { return }
        createdItemID = nil
        model.open(id)
    }

    // MARK: - Recent documents

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(L10n.homeRecentDocuments, identifier: "home-recent-heading") {
                Button {
                    model.contentKind = .all
                    showLibrary()
                } label: { seeAllLabel }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.homeSeeAll + ", " + L10n.homeRecentDocuments)
                    .accessibilityIdentifier("home-see-all")
            }
            if recent.isEmpty {
                AppEmptyState(title: L10n.premiumEmpty, systemImage: "doc", description: L10n.premiumEmptyDetail)
                    .frame(maxWidth: .infinity)
            } else {
                // A container of its own, so the identifier names the list
                // and each row keeps its own label for VoiceOver and tests.
                recentContent
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("home-recent")
            }
        }
    }

    @ViewBuilder private var recentContent: some View {
        if compact || dynamicTypeSize.isAccessibilitySize {
            HomeRecentList(items: recent, sizes: model.dashboardSizes, open: open, actions: actions)
        } else {
            HomeRecentCards(items: recent, open: open, actions: actions)
        }
    }

    // MARK: - Folders

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(L10n.homeMyFolders, identifier: "home-folders-heading") {
                Button(action: showFolders) { seeAllLabel }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.homeSeeAll + ", " + L10n.folders)
                    .accessibilityIdentifier("home-folders-all")
            }
            LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
                      ? [GridItem(.flexible())]
                      : [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
                      spacing: 14) {
                ForEach(Array(model.folders.prefix(Self.folderLimit).enumerated()), id: \.element.id) { index, folder in
                    FolderCard(folder: folder, count: model.counts.folders[folder.id, default: 0],
                               tint: FolderTint.color(at: index),
                               open: { openFolder(folder) }, rename: { renameFolder(folder) },
                               delete: { deleteFolder(folder) }, homeStyle: true)
                }
            }
        }
    }

    // MARK: - Pieces

    private func sectionHeader<Trailing: View>(_ title: String, identifier: String,
                                               @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.app(.headline)).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(identifier)
            Spacer(minLength: 8)
            trailing().font(.app(.subheadline)).frame(minHeight: 44)
        }
    }

    private var seeAllLabel: some View {
        HStack(spacing: 4) {
            Text(L10n.homeSeeAll)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
        }
        .foregroundStyle(Theme.accent)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func actions(_ summary: LibraryStore.ItemSummary) -> some View {
        Button(L10n.open) { open(summary) }
        // A document left read only keeps its name; organising it stays.
        if !summary.isReadOnly {
            Button(L10n.rename) { renameText = summary.item.name; renaming = summary }
        }
        Button(summary.item.isFavorite ? L10n.removeFavorite : L10n.addFavorite) {
            Task { await model.setFavorite(summary.id, !summary.item.isFavorite) }
        }
        Menu(L10n.moveToFolder) {
            Button(L10n.noFolder) { Task { await model.move([summary.id], to: nil) } }
            ForEach(model.folders) { folder in
                Button(folder.name) { Task { await model.move([summary.id], to: folder.id) } }
            }
        }
        if summary.pageCount > 0 { Button(L10n.export) { exporting = summary } }
        Button(L10n.delete, role: .destructive) { Task { await model.moveToRecentlyDeleted([summary.id]) } }
    }

    private func open(_ summary: LibraryStore.ItemSummary) {
        if summary.file != nil {
            openFile(summary)
        } else {
            if compact {
                model.open(summary.id)
            } else {
                // Home already lives in the detail NavigationStack. Changing
                // split selection here rebuilds its root and discards the push.
                model.path = [summary.id]
            }
        }
    }
}
