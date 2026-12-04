import PaperTackCore
import PaperTackStore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The app's main window: a sidebar of library scopes and a navigation
/// stack from the library grid into documents. Adapts from iPhone (stacked)
/// to iPad and Mac (side by side).
public struct RootView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(macOS)
    @ScaledMetric(relativeTo: .body) private var sidebarGlyphSize: CGFloat = 18
    #else
    @ScaledMetric(relativeTo: .body) private var sidebarGlyphSize: CGFloat = 24
    #endif
    @ScaledMetric(relativeTo: .title3) private var tabGlyphSize: CGFloat = 24
    @AppStorage("PaperTackWelcomeCompleted") private var welcomeCompleted = false
    @State private var editingGuard = DocumentEditingGuard()
    @State private var documentTabs = DocumentTabs()
    @State private var model: LibraryModel
    @State private var folderPrompt: FolderPrompt?
    @State private var folderName = ""
    @State private var deletingFolder: Folder?
    @State private var dashboardVisible = true
    /// The wide layouts' Folders screen, reached from the sidebar and from
    /// Home's See All. Like Home it is a destination of its own, not a scope.
    @State private var foldersVisible = false
    /// The phone's Files tab: the same root column as Home, showing the
    /// library's scopes and folders instead of the dashboard.
    @State private var compactFiles = false
    /// The web browser, a place of its own (owner, 2026-12-01: "Web browser
    /// should have separate section"): the phone's Browser tab, the wide
    /// sidebar's Web Browser row. Shown in the detail column.
    @State private var browserVisible = false
    /// The library's Flashcards, a place of its own (2026-12-03): the wide
    /// sidebar's row, a row on the phone's Files tab, and Home's Flashcards
    /// card. Shown in the detail column; on a phone it is pushed over Home
    /// or Files, whichever it was opened from.
    @State private var flashcardsVisible = false
    /// Study All on show in the Flashcards place. Held here, not in the
    /// place, so choosing Flashcards (again, or after leaving it) ends the
    /// sitting, as Home and the lists go back to their top.
    @State private var flashcardsStudying = false
    /// The split view's columns; a document's Hide Toolbars hides the
    /// sidebar (`HideAppSidebarAction`) and gives back what was shown.
    /// `.all` to begin with, as the split view chose before it had a
    /// binding: with `.automatic` an iPad held upright opened a document
    /// with its sidebar folded away (seen on iPad Pro 13, 2026-12-03).
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var columnsBeforeHiding: NavigationSplitViewVisibility?
    /// This window's browser tabs, kept while another place is shown. Made
    /// the first time the browser is shown: a tab holds a web view, and a
    /// `@State` initial value is built each time the view is.
    @State private var browserTabs: BrowserTabs?
    /// Where the browser's downloads go: the folder on show when Import →
    /// Web Page… was chosen in one; the top level otherwise.
    @State private var browserDownloadFolder: FolderID?
    /// Where the phone's bottom bar begins, in the window: the browser keeps
    /// its downloads above it (the detail column is not inset for the bar).
    @State private var compactBarTop: CGFloat = .infinity
    /// The bottom strip the system keeps clear (the home indicator's), read
    /// outside the phone's bottom bar. See the list's bottom margin.
    @State private var systemBottomInset: CGFloat = 0
    @State private var homeFilePreview: FilePreviewRequest?
    @State private var showFirstProOffer = false
    @AppStorage("PaperTackFirstProOfferHandled") private var proOfferHandled = false
    @AppStorage("PaperTackFirstProOfferPending") private var proOfferPending = false
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #else
    @Environment(\.openSettings) private var openSettings
    #endif

    /// View-only destinations let Home, Notes and Folders participate in native list selection.
    private enum SidebarDestination: Hashable {
        case home
        case notes
        case folders
        case browser
        case flashcards
        case library(LibraryStore.Scope)
    }

    /// The name prompt for creating or renaming a folder.
    enum FolderPrompt: Identifiable {
        case create
        case rename(Folder)

        var id: String {
            switch self {
            case .create: "create"
            case .rename(let folder): folder.id.rawValue
            }
        }
    }

    public init(session: LibrarySession) {
        AppFont.prepare()
        #if DEBUG
        // Isolate first-launch persistence checks from the user's app settings.
        if let key = UserDefaults.standard.string(forKey: "PaperTackDebugWelcomeKey") {
            _welcomeCompleted = AppStorage(wrappedValue: false, key)
        }
        #endif
        #if os(iOS)
        let startsAtHome = UIDevice.current.userInterfaceIdiom == .phone
        #else
        let startsAtHome = false
        #endif
        _model = State(initialValue: LibraryModel(session: session, startsAtHome: startsAtHome))
    }

    /// iPhone (compact width) shows a home in the sidebar column: capture
    /// buttons and recent documents above the library and folders.
    private var showsHome: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    private var sidebarTitle: String {
        #if os(iOS)
        // Home is already named in the tab/sidebar. Its dashboard owns the
        // brand and greeting; destination titles belong to the detail column.
        return ""
        #else
        return Brand.displayName
        #endif
    }

    public var body: some View {
        Group {
            switch model.session.state {
            case .loading:
                ProgressView(L10n.loadingLibrary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let title, let message):
                AppEmptyState(title: title, systemImage: "exclamationmark.triangle", description: message)
            case .ready:
                if shouldShowWelcome {
                    WelcomeView {
                        welcomeCompleted = true
                        guard !proOfferHandled else { return }
                        proOfferPending = true
                        Task { await presentFirstProOfferIfEligible() }
                    }
                } else {
                    splitView
                }
            }
        }
        .modifier(RootFilePreviewPresentation(request: $homeFilePreview, floating: model.session.floatingVideo))
        .sheet(isPresented: $showFirstProOffer) {
            ProPaywallView(store: .shared).onAppear { proOfferHandled = true; proOfferPending = false }
        }
        .environment(model.session)
        .environment(editingGuard)
        .environment(\.hideAppSidebar, HideAppSidebarAction { hide in hideSidebar(hide) })
        .disabled(editingGuard.isClosing)
        #if os(macOS)
        .background(WindowTextEditGuard(guardState: editingGuard).frame(width: 0, height: 0))
        .onAppear { editingGuard.finishWindow = { [documentTabs] in await documentTabs.confirmWindowClose() } }
        #endif
        .tint(Theme.accent)
        .task {
            await model.session.bootstrap()
            // An automatic backup that is due starts once the library is open.
            AutoBackup.shared.runIfDue(model.session)
            await SubscriptionStore.shared.start()
            await presentFirstProOfferIfEligible()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            AutoBackup.shared.runIfDue(model.session)
            Task { await SubscriptionStore.shared.refresh(); await presentFirstProOfferIfEligible() }
        }
        .onChange(of: SubscriptionStore.shared.hasProAccess) { _, hasAccess in
            if hasAccess { model.session.resumeTextRecognition() }
        }
        .onChange(of: showsHome, initial: true) { _, compact in model.usesCompactNavigation = compact }
        .modifier(AppTypography())
    }

    private func presentFirstProOfferIfEligible() async {
        guard welcomeCompleted, proOfferPending, !proOfferHandled else { return }
        let store = SubscriptionStore.shared
        await store.refresh()
        guard store.lastRefreshSucceeded else { return }
        if store.configuration.canPurchase && !store.hasProAccess && !store.eligibleTrialIDs.isEmpty {
            showFirstProOffer = true
        } else {
            proOfferHandled = true
            proOfferPending = false
        }
    }

    private var shouldShowWelcome: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "PaperTackDebugSkipWelcome") { return false }
        #endif
        return !welcomeCompleted
    }

    /// Hide Toolbars in a document: the sidebar goes, and comes back as it was.
    private func hideSidebar(_ hide: Bool) {
        if hide {
            if columnsBeforeHiding == nil { columnsBeforeHiding = columnVisibility }
            withAnimation { columnVisibility = .detailOnly }
        } else if let before = columnsBeforeHiding {
            columnsBeforeHiding = nil
            withAnimation { columnVisibility = before }
        }
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: sidebarBinding) {
                if showsHome {
                    if compactFiles {
                        compactFilesRows
                    } else {
                        Section {} header: {
                            dashboard(compact: true).textCase(nil).id("dashboard-top")
                        }
                    }
                } else {
                    wideSidebarRows
                }
            }
            .listStyle(.sidebar)
            // On a phone the list stopped with its last points under the
            // bottom bar: its bottom inset counted the bar and not the home
            // indicator's strip beneath it (measured on iPhone 17, 2026-11-30:
            // the foot of Home rested 34 points under the bar's edge, with
            // nothing left to scroll). This adds the strip's height back.
            .safeAreaPadding(.bottom, showsHome ? systemBottomInset : 0)
            // The system tints the selected row's label rather than filling the
            // row, so this has to read on the sidebar in both appearances.
            .tint(Theme.accent)
            .scrollContentBackground(.hidden)
            .background(showsHome ? Theme.libraryBackground : Theme.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !showsHome {
                    CloudSyncCard(session: model.session, action: showSyncSettings)
                        .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 6)
                }
            }
            .onChange(of: model.sidebarSelection) { _, selected in
                if selected != nil {
                    dashboardVisible = false; foldersVisible = false; browserVisible = false; flashcardsVisible = false
                }
            }
            .task(id: model.session.changeToken) { await model.reloadSidebar() }
            .navigationDestination(item: $model.homeDocument) { id in
                DocumentWorkspace(initialID: id, session: model.session, tabs: documentTabs,
                                  closeEditor: CloseDocumentAction(model: model, presentation: .overHome))
            }
            .alert(folderPromptTitle, isPresented: folderPromptBinding, presenting: folderPrompt) { prompt in
                TextField(L10n.renamePlaceholder, text: $folderName)
                Button(L10n.cancel, role: .cancel) {}
                Button(L10n.ok) {
                    let name = folderName
                    switch prompt {
                    case .create: Task { await model.createFolder(named: name) }
                    case .rename(let folder): Task { await model.renameFolder(folder.id, to: name) }
                    }
                }
            }
            .confirmationDialog(deletingFolder.map { L10n.deleteFolderTitle($0.name) } ?? "",
                                isPresented: deleteFolderBinding, titleVisibility: .visible, presenting: deletingFolder) { folder in
                Button(L10n.deleteFolderConfirm, role: .destructive) { Task { await model.deleteFolder(folder.id) } }
                Button(L10n.cancel, role: .cancel) {}
            } message: { _ in
                Text(L10n.deleteFolderMessage)
            }
            .navigationTitle(sidebarTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationSplitViewColumnWidth(min: usesLargeSidebar ? 420 : 200,
                                            ideal: usesLargeSidebar ? 460 : 240)
        } detail: {
            NavigationStack(path: $model.path) {
                Group {
                    if browserVisible, let browserTabs {
                        WebBrowserView(session: model.session, tabs: browserTabs,
                                       downloadFolder: browserDownloadFolder, open: openDownload,
                                       bottomBarTop: showsHome ? compactBarTop : .infinity)
                    } else if flashcardsVisible {
                        LibraryFlashcardsView(session: model.session, studying: $flashcardsStudying)
                    } else if dashboardVisible && !showsHome {
                        ScrollView {
                            dashboard(compact: false).padding(24)
                                .frame(maxWidth: 1400).frame(maxWidth: .infinity)
                        }
                        .background(Theme.libraryBackground)
                        // Home appears once in navigation on every platform.
                        .navigationTitle("")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                    } else if foldersVisible && !showsHome {
                        FoldersView(model: model, open: openFolder, newFolder: promptNewFolder,
                                    rename: promptRename, delete: { deletingFolder = $0 })
                    } else {
                        LibraryView(model: model)
                    }
                }
                    // iPad and Mac: under Home, Folders and the lists, where a
                    // document opened on top covers it. Not while selecting,
                    // so the selection bar keeps the bottom edge, and not
                    // under the browser, which had none as a full screen.
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !showsHome && !model.isSelectingItems && !browserVisible { LibraryAdSlot() }
                    }
                    .navigationDestination(for: ItemID.self) { id in
                        DocumentWorkspace(initialID: id, session: model.session, tabs: documentTabs,
                                          closeEditor: CloseDocumentAction(model: model, presentation: .onPath))
                    }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Hidden while the library is selecting, so its own selection bar
            // has the bottom edge to itself.
            // The phone's ad slot sits above the bar, under the same rule.
            if showsHome && model.homeDocument == nil && model.path.isEmpty && !model.isSelectingItems {
                VStack(spacing: 0) {
                    // Not over the Browser tab, which had none as a full screen.
                    if !browserVisible { LibraryAdSlot() }
                    compactNavigation
                }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { compactBarTop = $0 }
            }
        }
        // Outside the bar's inset, so this is the system's own (the home
        // indicator's strip), for the list's foot above.
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { systemBottomInset = $0 }
        .modifier(LibraryPresentations(model: model, showHome: showHomeAfterScan))
        .modifier(BrowserRouting(model: model, tabs: browserTabs, show: showBrowserFromImport))
        .focusedSceneValue(\.libraryModel, model)
        .receivesFiles(model)
        #if DEBUG
        .task { await openDebugItemIfRequested() }
        #endif
    }

    // MARK: - Sidebar rows

    /// iPad and Mac: the brand, the seven places the library has, then the
    /// web browser and Wi-Fi Transfer.
    @ViewBuilder private var wideSidebarRows: some View {
        Section {
            sidebarDestination(L10n.homeTitle, glyph: .home, destination: .home)
                .tag(SidebarDestination.home)
                .accessibilityIdentifier("sidebar-home")
            sidebarDestination(L10n.premiumNotes, glyph: .notes, destination: .notes)
                .tag(SidebarDestination.notes)
                .accessibilityIdentifier("sidebar-notes")
            sidebarDestination(L10n.allDocuments, glyph: .allDocuments, destination: .library(.all))
                .tag(SidebarDestination.library(.all))
                .accessibilityIdentifier("sidebar-documents")
            sidebarDestination(L10n.folders, glyph: .folder, destination: .folders)
                .badge(usesLargeSidebar ? 0 : model.folders.count)
                .tag(SidebarDestination.folders)
                .accessibilityIdentifier("sidebar-folders")
            sidebarDestination(L10n.favorites, glyph: .favorites, destination: .library(.favorites))
                .badge(usesLargeSidebar ? 0 : model.counts.favorites)
                .tag(SidebarDestination.library(.favorites))
                .accessibilityIdentifier("sidebar-favorites")
            // Always here, like Favorites: an empty library's Flashcards say
            // how to make cards. Home's card is a summary, there once there
            // are cards.
            sidebarDestination(L10n.flashcardsTitle, glyph: .flashcards, destination: .flashcards)
                .tag(SidebarDestination.flashcards)
                .accessibilityIdentifier("sidebar-flashcards")
            sidebarDestination(L10n.recentlyDeleted, glyph: .trash, destination: .library(.recentlyDeleted))
                .badge(usesLargeSidebar ? 0 : model.counts.recentlyDeleted)
                .tag(SidebarDestination.library(.recentlyDeleted))
                .accessibilityIdentifier("sidebar-recently-deleted")
        } header: {
            HStack(spacing: 8) {
                BrandMark.image(size: 26).foregroundStyle(Theme.accent)
                // The mark is hidden from accessibility, so the name is the
                // one element here. Combining the row left the name in the
                // tree a second time.
                Text(verbatim: Brand.displayName).font(.app(.title3).weight(.semibold)).foregroundStyle(Theme.navy)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sidebar-brand")
            }
            .textCase(nil)
            .padding(.bottom, 8)
        }
        // The web browser, a place of its own (owner, 2026-12-01: "Web
        // browser should have separate section"), shown in the main area.
        Section {
            sidebarDestination(L10n.transferWebBrowser, glyph: .browser, destination: .browser)
                .tag(SidebarDestination.browser)
                .accessibilityIdentifier("sidebar-web")
        }
        // Wi-Fi Transfer (owner, 2026-11-29): a thing to do, not a place, so
        // it opens its sheet and the selection stays.
        Section {
            ForEach(TransferAndWebEntry.entries(for: model).filter { $0.id == "wifi" }) { entry in
                SidebarActionRow(entry: entry, glyphSize: sidebarGlyphSize, wordsOnly: usesLargeSidebar)
            }
        }
    }

    /// The phone's Files tab: every document, the two special scopes, the
    /// library's Flashcards, and the folders with their own management.
    @ViewBuilder private var compactFilesRows: some View {
        Section {
            sidebarDestination(L10n.allDocuments, glyph: .allDocuments, destination: .library(.all))
                .tag(SidebarDestination.library(.all))
                .accessibilityIdentifier("files-documents")
            sidebarDestination(L10n.favorites, glyph: .favorites, destination: .library(.favorites))
                .badge(model.counts.favorites)
                .tag(SidebarDestination.library(.favorites))
                .accessibilityIdentifier("files-favorites")
            // The phone has no sidebar; its Files tab lists the places.
            sidebarDestination(L10n.flashcardsTitle, glyph: .flashcards, destination: .flashcards)
                .tag(SidebarDestination.flashcards)
                .accessibilityIdentifier("files-flashcards")
            sidebarDestination(L10n.recentlyDeleted, glyph: .trash, destination: .library(.recentlyDeleted))
                .badge(model.counts.recentlyDeleted)
                .tag(SidebarDestination.library(.recentlyDeleted))
                .accessibilityIdentifier("files-recently-deleted")
        } header: {
            Text(L10n.homeFiles).font(.app(.largeTitle).weight(.semibold)).foregroundStyle(Theme.navy)
                .textCase(nil).padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("files-title")
        }
        Section {
            ForEach(model.folders) { folder in
                sidebarDestination(folder.name, glyph: .folder, destination: .library(.folder(folder.id)))
                    .badge(model.counts.folders[folder.id, default: 0])
                    .tag(SidebarDestination.library(.folder(folder.id)))
                    .contextMenu {
                        Button(L10n.rename) { promptRename(folder) }
                        Button(L10n.deleteFolder, role: .destructive) { deletingFolder = folder }
                    }
                    .accessibilityIdentifier("sidebar-folder")
            }
            Button(action: promptNewFolder) {
                Label {
                    Text(L10n.newFolder)
                } icon: {
                    TwoToneIcon(glyph: .newFolder, size: sidebarGlyphSize)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityIdentifier("sidebar-new-folder")
        } header: {
            Text(L10n.folders)
        }
    }

    private func promptNewFolder() {
        folderName = ""
        folderPrompt = .create
    }

    private func promptRename(_ folder: Folder) {
        folderName = folder.name
        folderPrompt = .rename(folder)
    }

    private func openFolder(_ folder: Folder) {
        model.path = []
        model.contentKind = .all
        dashboardVisible = false
        foldersVisible = false
        browserVisible = false
        flashcardsVisible = false
        model.sidebarSelection = .folder(folder.id)
    }

    /// A scan was saved and dealt with: Home, with nothing pushed over it.
    private func showHomeAfterScan() {
        model.path = []
        model.homeDocument = nil
        if showsHome { showCompactHome() } else { sidebarBinding.wrappedValue = .home }
    }

    private func showSyncSettings() {
        #if os(iOS)
        model.isShowingSettings = true
        #else
        openSettings()
        #endif
    }

    // MARK: - The phone's bottom bar

    private func showCompactHome() {
        browserVisible = false
        flashcardsVisible = false
        compactFiles = false
        model.sidebarSelection = nil
        dashboardVisible = true
    }

    private func showCompactNotes() {
        browserVisible = false
        flashcardsVisible = false
        model.path = []
        model.contentKind = .notes
        dashboardVisible = false
        model.sidebarSelection = .all
    }

    private func showCompactFiles() {
        browserVisible = false
        flashcardsVisible = false
        model.path = []
        compactFiles = true
        model.sidebarSelection = nil
        dashboardVisible = true
    }

    /// The phone's Browser tab; the wide sidebar's Web Browser row.
    private func showBrowser() {
        if browserTabs == nil { browserTabs = BrowserTabs() }
        model.path = []
        dashboardVisible = false
        foldersVisible = false
        flashcardsVisible = false
        browserVisible = true
    }

    /// Import → Web Page… and Home's card: the browser, downloading into the
    /// folder on show, if one is.
    private func showBrowserFromImport() {
        browserDownloadFolder = model.currentFolderID
        showBrowser()
    }

    /// The browser's Open on a saved download: the file, shown from Home.
    private func openDownload(_ id: ItemID) {
        browserVisible = false
        flashcardsVisible = false
        if showsHome { showCompactHome() } else { dashboardVisible = true }
        model.pendingOpen = id
        Task {
            // Once the browser has made way (a phone goes back to Home).
            try? await Task.sleep(for: .milliseconds(350))
            await model.finishWebPage()
        }
    }

    private var compactHomeSelected: Bool { !browserVisible && model.sidebarSelection == nil && !compactFiles }
    private var compactNotesSelected: Bool {
        !browserVisible && model.sidebarSelection != nil && model.contentKind == .notes
    }
    private var compactFilesSelected: Bool {
        guard !browserVisible else { return false }
        return model.sidebarSelection == nil ? compactFiles : model.contentKind != .notes
    }

    /// Home, Notes, Scan, Files, Browser. Scan opens the scanner rather than
    /// a place, so it is never the selected tab.
    private var compactNavigation: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Menu {
                    Button(L10n.homeTitle, action: showCompactHome)
                    Button(L10n.premiumNotes, action: showCompactNotes)
                        .accessibilityIdentifier("home-notes")
                    #if os(iOS)
                    Button(L10n.scan) { model.isShowingScanner = true }.disabled(!DocumentCameraView.isSupported)
                    #endif
                    Button(L10n.homeFiles, action: showCompactFiles)
                        .accessibilityIdentifier("home-files")
                    Button(L10n.webSectionTab) {
                        browserDownloadFolder = nil
                        showBrowser()
                    }
                    .accessibilityIdentifier("browser-tab")
                } label: {
                    Label(L10n.sidebarLibrary, systemImage: "line.3.horizontal")
                        .font(.app(.body)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .foregroundStyle(Theme.accent)
                .accessibilityIdentifier("home-navigation-menu")
            } else {
                navigationButtons
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.surface)
        .overlay(alignment: .top) { Theme.border.frame(height: 0.5) }
    }

    private var navigationButtons: some View {
        HStack(spacing: 4) {
            Button(action: showCompactHome) {
                tabLabel(L10n.homeTitle, glyph: .home, selected: compactHomeSelected)
            }
            .accessibilityIdentifier("home-tab")
            .accessibilityAddTraits(compactHomeSelected ? .isSelected : [])
            Button(action: showCompactNotes) {
                tabLabel(L10n.premiumNotes, glyph: .notes, selected: compactNotesSelected)
            }
            .accessibilityIdentifier("home-notes")
            .accessibilityAddTraits(compactNotesSelected ? .isSelected : [])
            #if os(iOS)
            Button { model.isShowingScanner = true } label: {
                tabLabel(L10n.premiumScan, glyph: .scan, selected: false)
            }
            .disabled(!DocumentCameraView.isSupported)
            .accessibilityHint(DocumentCameraView.isSupported ? "" : L10n.scanUnsupported)
            .accessibilityIdentifier("library-scan")
            #endif
            Button(action: showCompactFiles) {
                tabLabel(L10n.homeFiles, glyph: .folder, selected: compactFilesSelected)
            }
            .accessibilityIdentifier("home-files")
            .accessibilityAddTraits(compactFilesSelected ? .isSelected : [])
            Button {
                browserDownloadFolder = nil
                showBrowser()
            } label: {
                tabLabel(L10n.webSectionTab, glyph: .browser, selected: browserVisible)
            }
            .accessibilityIdentifier("browser-tab")
            .accessibilityAddTraits(browserVisible ? .isSelected : [])
        }
    }

    private var sidebarBinding: Binding<SidebarDestination?> {
        Binding(get: {
            if browserVisible { return .browser }
            if flashcardsVisible { return .flashcards }
            if !showsHome {
                if dashboardVisible { return .home }
                if foldersVisible { return .folders }
            }
            guard let scope = model.sidebarSelection else { return nil }
            // The wide sidebar has one Folders row, which stays lit while a
            // folder opened from it is showing.
            if !showsHome, case .folder(.some) = scope { return .folders }
            if model.contentKind == .notes && scope == .all { return .notes }
            return .library(scope)
        }, set: { selected in
            Task {
            guard await editingGuard.finish?() ?? true else { return }
            switch selected {
            case .browser:
                browserDownloadFolder = nil
                showBrowser()
            case .home:
                browserVisible = false
                flashcardsVisible = false
                // Reset the library scope as before, so returning to the same
                // scope after Home reloads the correct content.
                model.sidebarSelection = .all
                model.sidebarSelection = nil
                model.path = []
                foldersVisible = false
                dashboardVisible = true
            case .folders:
                browserVisible = false
                flashcardsVisible = false
                // The same reset as Home, so opening the folder that was
                // showing before reloads it.
                model.sidebarSelection = .all
                model.sidebarSelection = nil
                model.path = []
                dashboardVisible = false
                foldersVisible = true
            case .notes:
                browserVisible = false
                flashcardsVisible = false
                model.path = []
                model.contentKind = .notes
                dashboardVisible = false
                foldersVisible = false
                model.sidebarSelection = .all
            case .flashcards:
                browserVisible = false
                // The same reset as Home, so the place that was showing
                // before reloads when it is chosen again.
                model.sidebarSelection = .all
                model.sidebarSelection = nil
                model.path = []
                dashboardVisible = false
                foldersVisible = false
                // Every way in comes here: the place starts at its top, with
                // no sitting, also when it is chosen again while on show.
                flashcardsStudying = false
                flashcardsVisible = true
            case .library(let scope):
                browserVisible = false
                flashcardsVisible = false
                model.path = []
                dashboardVisible = false
                foldersVisible = false
                model.contentKind = scope == .all ? .documents : .all
                model.sidebarSelection = scope
            case nil:
                // Compact navigation clears selection when returning Home
                // (and Back from a place pushed over Home or Files). On iPad
                // and the Mac a click in the sidebar's empty space lands here
                // too: the place on show stays.
                if showsHome {
                    browserVisible = false
                    flashcardsVisible = false
                }
                model.sidebarSelection = nil
            }
            }
        })
    }

    private func tabLabel(_ title: String, glyph: TwoToneGlyph, selected: Bool) -> some View {
        VStack(spacing: 4) {
            TwoToneIcon(glyph: glyph, palette: selected ? .accent : .inactive, size: tabGlyphSize)
            Text(title).font(.app(.caption2).weight(selected ? .semibold : .regular))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(selected ? Theme.accent : Theme.secondaryText)
        .frame(minWidth: 52, maxWidth: .infinity, minHeight: 48)
        .background(selected ? Theme.lavender : .clear, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }

    private func dashboard(compact: Bool) -> some View {
        DashboardView(model: model, compact: compact, openFile: { summary in
            homeFilePreview = FilePreviewRequest(summary: summary)
        }, showLibrary: {
            dashboardVisible = false
            browserVisible = false
            flashcardsVisible = false
            model.sidebarSelection = .all
        }, showFolders: {
            sidebarBinding.wrappedValue = .folders
        }, showFlashcards: {
            sidebarBinding.wrappedValue = .flashcards
        }, openFolder: openFolder, newFolder: promptNewFolder,
           renameFolder: promptRename, deleteFolder: { deletingFolder = $0 })
    }

    private var usesLargeSidebar: Bool { dynamicTypeSize.isAccessibilitySize && !showsHome }

    @ViewBuilder
    private func sidebarDestination(_ title: String, glyph: TwoToneGlyph, destination: SidebarDestination) -> some View {
        #if os(iOS)
        if showsHome {
            sidebarLabel(title, glyph: glyph, destination: destination)
        } else {
            // Let List own selection and keyboard focus together. A custom row
            // background makes iPadOS draw a separate rectangular focus halo.
            Button {
                sidebarBinding.wrappedValue = destination
            } label: {
                sidebarLabel(title, glyph: glyph, destination: destination)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        #else
        Button {
            sidebarBinding.wrappedValue = destination
        } label: {
            sidebarLabel(title, glyph: glyph, destination: destination)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #endif
    }

    @ViewBuilder
    private func sidebarLabel(_ title: String, glyph: TwoToneGlyph, destination: SidebarDestination) -> some View {
        let selected = sidebarBinding.wrappedValue == destination
        Group {
            if usesLargeSidebar {
                Text(title).fixedSize(horizontal: false, vertical: true)
            } else {
                Label {
                    Text(title)
                } icon: {
                    // The selected place is violet, the rest grey (owner's samples, 2026-11-22).
                    SidebarGlyph(glyph: glyph, selected: selected, size: sidebarGlyphSize)
                }
            }
        }
        .font(.app(.body))
        .foregroundStyle(selected ? Theme.accent : Theme.primaryText)
        .padding(.horizontal, 10)
        .frame(minHeight: 36, alignment: .leading)
        .background(selected ? Theme.lavender : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var folderPromptTitle: String {
        switch folderPrompt {
        case .rename: L10n.renameFolderTitle
        case .create, nil: L10n.newFolder
        }
    }

    private var folderPromptBinding: Binding<Bool> {
        Binding(get: { folderPrompt != nil }, set: { if !$0 { folderPrompt = nil } })
    }

    private var deleteFolderBinding: Binding<Bool> {
        Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } })
    }

    #if DEBUG
    /// Dev/screenshot hook, debug builds only: `-PaperTackDebugOpenItem <name>`
    /// opens that document as if it had been tapped.
    /// Screenshot hook: `-PaperTackDebugShowTools YES` opens the Tools sheet
    /// at launch, so the screen can be captured in each language without taps.
    private func openDebugItemIfRequested() async {
        if let path = UserDefaults.standard.string(forKey: "PaperTackDebugImportFile") {
            await model.importFiles([URL(fileURLWithPath: path)], chooseLocation: true)
            return
        }
        if UserDefaults.standard.string(forKey: "PaperTackDebugScannerImages") != nil { model.isShowingScanner = true }
        // The capture screen with recorded looks instead of a camera (`ScannerWorkspaceView`).
        if UserDefaults.standard.string(forKey: "PaperTackDebugScannerFrames") != nil { model.isShowingScanner = true }
        if UserDefaults.standard.bool(forKey: "PaperTackDebugShowTools") { model.isShowingTools = true }
        // The web browser's window, as the sidebar's row opens it.
        if UserDefaults.standard.bool(forKey: "PaperTackDebugShowWebBrowser") { model.isShowingWebPage = true }
        // Looked up until the library answers, and opened again if the split
        // view took Home back over it just after launch (`DebugLaunch`).
        guard let name = UserDefaults.standard.string(forKey: "PaperTackDebugOpenItem"),
              let store = model.session.environment?.store,
              let id = await DebugLaunch.item(named: name, in: store)
        else { return }
        await DebugLaunch.open(id, in: model)
    }
    #endif
}

struct LibraryModelKey: FocusedValueKey {
    typealias Value = LibraryModel
}

struct DocumentCommandsKey: FocusedValueKey {
    typealias Value = DocumentCommandContext
}

/// What the Page menu needs from the focused document window.
struct DocumentCommandContext {
    let model: DocumentModel
    let undoManager: UndoManager?
    let showExport: () -> Void
    let showAddPages: () -> Void
    let showReplacePage: () -> Void
    let showCrop: () -> Void
    let showOutline: () -> Void
    /// Opens find in the document. Defaulted so a context built without it still compiles.
    var showFind: () -> Void = {}
    var showGoToPage: () -> Void = {}
    let showTextBox: () -> Void
    let showInsertImage: () -> Void
    var beforeAction: (() async -> Bool)? = nil
}

extension FocusedValues {
    var libraryModel: LibraryModel? {
        get { self[LibraryModelKey.self] }
        set { self[LibraryModelKey.self] = newValue }
    }

    var documentCommands: DocumentCommandContext? {
        get { self[DocumentCommandsKey.self] }
        set { self[DocumentCommandsKey.self] = newValue }
    }
}

/// Import → Web Page… and Home's card ask for the browser
/// (`LibraryModel.isShowingWebPage`): the window shows its Browser place. A
/// modifier of its own, so RootView's chains stay short. On the Mac, the
/// window's tabs close with it: downloads still arriving stop.
private struct BrowserRouting: ViewModifier {
    let model: LibraryModel
    let tabs: BrowserTabs?
    let show: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: model.isShowingWebPage, initial: true) { _, asked in
                guard asked else { return }
                model.isShowingWebPage = false
                show()
            }
            #if os(macOS)
            .onDisappear { tabs?.closeAll() }
            #endif
    }
}
