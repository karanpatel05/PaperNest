import CoreTransferable
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Where Import brings things in from (owner, 2026-11-24): the Files picker,
/// or the photo library, or a web page, saved as a PDF, or a Wi-Fi transfer.
enum ImportSource {
    /// The phone's Import File card on Home: Files or Photos. The web page
    /// and Wi-Fi transfer have a section of their own on that Home (owner,
    /// 2026-11-29), and nothing on Home appears twice.
    @MainActor static func homeChoices(for model: LibraryModel) -> [HomeQuickAction.Choice] {
        [
            HomeQuickAction.Choice(id: "import-files", title: L10n.importFromFiles, systemImage: "folder") {
                model.isShowingFileImporter = true
            },
            HomeQuickAction.Choice(id: "import-photos", title: L10n.importPhotos, systemImage: "photo.on.rectangle") {
                model.isShowingPhotoImport = true
            },
        ]
    }

    /// The library's Import button, and Home's card on iPad and the Mac: all four.
    @MainActor static func choices(for model: LibraryModel) -> [HomeQuickAction.Choice] {
        var choices = homeChoices(for: model)
        choices.append(HomeQuickAction.Choice(id: "import-web", title: L10n.importWebPage, systemImage: "globe") {
            model.isShowingWebPage = true
        })
        choices.append(HomeQuickAction.Choice(id: "import-wifi", title: L10n.importWifi, systemImage: "wifi") {
            model.isShowingTransfer = true
        })
        return choices
    }
}

/// The photo picker's choices, as menu items for a button of any shape.
struct ImportSourceMenuItems: View {
    let model: LibraryModel

    var body: some View {
        ForEach(ImportSource.choices(for: model)) { choice in
            Button(choice.title, systemImage: choice.systemImage, action: choice.action)
                .accessibilityIdentifier(choice.id)
        }
    }
}

/// The photo library's picker, attached once at the library's root: pictures
/// and videos, twenty at most, each imported as itself into one place asked
/// for once. A modifier of its own, so the root's chain stays short; it also
/// opens the web browser (a window of its own on the Mac, full screen on
/// iPhone and iPad) and Wi-Fi Transfer, for the same reason.
struct PhotoImportPresentation: ViewModifier {
    @Bindable var model: LibraryModel
    @State private var picked: [PhotosPickerItem] = []
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $model.isShowingPhotoImport, selection: $picked, maxSelectionCount: 20,
                          matching: .any(of: [.images, .videos]))
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task {
                    let loaded = await PickedFromPhotos.load(items)
                    await model.importPhotos(loaded.photos, videos: loaded.videos, unreadable: loaded.unreadable,
                                             chooseLocation: true)
                    loaded.removeTemporaryFiles()
                }
            }
            #if os(iOS)
            // Full screen, not a sheet over the library. On an iPad a window
            // of its own was tried (2026-12-01): it took the whole screen,
            // put the library in the "hidden windows" shelf, did not hand
            // the screen back on Done, and came back in front at the next
            // launch.
            .fullScreenCover(isPresented: $model.isShowingWebPage, onDismiss: {
                Task { await model.finishWebPage() }
            }) {
                WebBrowserView(session: model.session, presenter: model, downloadFolder: model.currentFolderID,
                               isWindow: false)
            }
            .sheet(isPresented: $model.isShowingTransfer) {
                TransferSheet(library: model)
            }
            #else
            .onChange(of: model.isShowingWebPage) { _, asked in
                guard asked else { return }
                model.isShowingWebPage = false
                openWindow(id: WebBrowserScene.id)
            }
            .sheet(isPresented: $model.isShowingTransfer) {
                TransferSheet(library: model)
            }
            #endif
    }
}

/// A video handed over by the photo picker, as a file of its own.
///
/// The picker's file is temporary and gone once the hand-over ends, so it is
/// copied out, as a file: a long video is never held in memory.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("PaperNestPicked-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let copy = directory.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// What the photo picker handed back, loaded one at a time so a large
/// selection is never in memory at once: pictures as their bytes (each
/// becomes a document, as before) and videos as files (each kept as itself,
/// and played).
struct PickedFromPhotos {
    var photos: [(data: Data, name: String)] = []
    var videos: [URL] = []
    /// What could not be loaded, named for the error message.
    var unreadable: [String] = []

    static func load(_ items: [PhotosPickerItem]) async -> PickedFromPhotos {
        var picked = PickedFromPhotos()
        for (index, item) in items.enumerated() {
            let suggested = item.itemIdentifier.map { String($0.prefix(8)) } ?? "\(index + 1)"
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    picked.videos.append(movie.url)
                } else {
                    picked.unreadable.append("Video \(suggested)")
                }
            } else if let data = try? await item.loadTransferable(type: Data.self) {
                picked.photos.append((data, "Photo \(suggested)"))
            } else {
                picked.unreadable.append("Photo \(suggested)")
            }
        }
        return picked
    }

    /// The videos' copies, removed once the library has made its own.
    func removeTemporaryFiles() {
        for url in videos { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }
}
