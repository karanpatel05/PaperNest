import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
@testable import PaperNestUI

/// Edit Picture and Remove Picture as the selection bar calls them: one undo
/// step each, the lifted picture above its patch, and the patch alone.
@MainActor @Suite(.serialized) struct PictureEditWorkflowTests {
    /// A page with a 200 × 150 picture drawn at (100, 400) in PDF space.
    static func flyer() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        let bitmap = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        bitmap.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)); bitmap.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        ctx.draw(bitmap.makeImage()!, in: CGRect(x: 100, y: 400, width: 200, height: 150))
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    private func fixture() async throws -> (URL, LibraryStore, DocumentModel, LibrarySession) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PictureEditWorkflow-\(UUID())")
        let library = LibrarySession(libraryURL: root)
        await library.bootstrap()
        let env = try #require(library.environment)
        let item = try await env.importer.importItem(.data(Self.flyer(), name: "Flyer.pdf"))
        let model = DocumentModel(itemID: item.id, session: library)
        await model.load()
        return (root, env.store, model, library)
    }

    @Test(arguments: [true, false]) func aPictureEditIsOneUndoStep(lifting: Bool) async throws {
        let (root, store, model, library) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let page = try #require(model.selectedPage)
        let renderer = try #require(library.environment?.renderer)
        let picture = try #require(try await renderer.pictures(on: page).first)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let lifted = try await model.editPicture(on: page, picture: picture, lifting: lifting, undoManager: undo)
        undo.endUndoGrouping()
        let objects = try await store.objects(on: page.id)
        #expect(objects.count == (lifting ? 2 : 1))
        guard case .text(let patch) = objects.first?.payload else { Issue.record("no patch"); return }
        #expect(patch.text.isEmpty && patch.covers?.count == 1)
        if lifting {
            #expect(lifted == objects.last)
            guard case .image(let image) = lifted?.payload else { Issue.record("nothing lifted"); return }
            #expect(abs(image.frame.width - 200) < 0.5 && abs(image.frame.height - 150) < 0.5)
        } else {
            #expect(lifted == nil)
        }
        #expect(undo.undoActionName == (lifting ? L10n.pictureEdit : L10n.pictureRemove))
        undo.undo()
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try await store.objects(on: page.id).isEmpty)
        #expect(model.presentedError == nil)
    }
}
