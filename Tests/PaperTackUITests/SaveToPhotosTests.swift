import Foundation
import Testing
@testable import PaperTackUI

/// What Save to Photos hands the photo library, with a stand-in library that
/// records what it is given and answers as told.
@Suite struct SaveToPhotosTests {
    final class Library: PhotoLibraryWriting, @unchecked Sendable {
        private let lock = NSLock()
        private var _asked = 0
        private var _added: [[URL]] = []
        let allows: Bool
        let fails: Bool

        init(allows: Bool = true, fails: Bool = false) {
            self.allows = allows
            self.fails = fails
        }

        var asked: Int { lock.withLock { _asked } }
        var added: [[URL]] { lock.withLock { _added } }

        func requestAddAccess() async -> Bool {
            lock.withLock { _asked += 1 }
            return allows
        }

        func add(_ media: [URL]) async throws {
            if fails { throw CocoaError(.fileWriteUnknown) }
            lock.withLock { _added.append(media) }
        }
    }

    private let folder = URL(fileURLWithPath: "/tmp/save-to-photos")
    private func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// Pictures only, in their order, all in one change.
    @Test func picturesGoInOrderInOneChange() async {
        let library = Library()
        let files = [file("Report-1.jpg"), file("notes.txt"), file("Report-2.png"), file("cover.heic"), file("all.zip")]
        let result = await SaveToPhotos.save(files, to: library)
        #expect(result == .saved(3))
        #expect(library.added == [[file("Report-1.jpg"), file("Report-2.png"), file("cover.heic")]])
    }

    /// Nothing that is a picture: Photos access is not even asked for.
    @Test func nothingToSaveAsksForNothing() async {
        let library = Library()
        #expect(await SaveToPhotos.save([file("Report.pdf"), file("Report.zip")], to: library) == .nothingToSave)
        #expect(library.asked == 0 && library.added.isEmpty)
    }

    @Test func refusedAccessAddsNothing() async {
        let library = Library(allows: false)
        #expect(await SaveToPhotos.save([file("Page.jpg")], to: library) == .denied)
        #expect(library.asked == 1 && library.added.isEmpty)
    }

    @Test func aFailedChangeIsReported() async {
        let library = Library(fails: true)
        #expect(await SaveToPhotos.save([file("Page.jpg")], to: library) == .failed)
    }

    @Test func picturesAreKnownByWhatTheyAre() {
        let pictures = SaveToPhotos.media(in: [file("a.JPG"), file("b.jpeg"), file("c.tiff"), file("d.gif"),
                                               file("e.docx"), file("f"), file("g.pdf")])
        #expect(pictures.map(\.lastPathComponent) == ["a.JPG", "b.jpeg", "c.tiff", "d.gif"])
    }

    /// Videos go too, in their place among the pictures; sound alone does not.
    @Test func videosGoAndSoundAloneDoesNot() async {
        let library = Library()
        let files = [file("Harbour.mov"), file("Walk.m4a"), file("Cover.jpg"), file("Clip.mp4"), file("Talk.mp3")]
        #expect(await SaveToPhotos.save(files, to: library) == .saved(3))
        #expect(library.added == [[file("Harbour.mov"), file("Cover.jpg"), file("Clip.mp4")]])
        #expect(await SaveToPhotos.save([file("Walk.m4a")], to: library) == .nothingToSave)
    }
}
