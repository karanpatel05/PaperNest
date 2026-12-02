import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import PaperTackUI

/// Wi-Fi Transfer and the web browser outside Import's menu (owner,
/// 2026-11-29): two rows of the left sidebar on iPad and the Mac, a section
/// of Home on a phone. One list of entries feeds both.
@MainActor @Suite(.serialized) struct TransferAndWebTests {
    private func model() async -> (LibraryModel, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TransferAndWeb-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        return (LibraryModel(session: session), root)
    }

    @Test func theEntriesOpenTheTransferAndTheWebPage() async {
        let (model, root) = await model()
        defer { try? FileManager.default.removeItem(at: root) }
        let entries = TransferAndWebEntry.entries(for: model)
        #expect(entries.map(\.id) == ["wifi", "web"])
        #expect(entries.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
        #expect(entries.map(\.title) == [L10n.wifiTitle, L10n.transferWebBrowser])
        #expect(!model.isShowingTransfer && !model.isShowingWebPage)
        entries[0].action()
        #expect(model.isShowingTransfer && !model.isShowingWebPage)
        model.isShowingTransfer = false
        entries[1].action()
        #expect(model.isShowingWebPage && !model.isShowingTransfer)
    }

    /// Opening either leaves the library where it was: they are things to
    /// do, not places, so the sidebar's selection does not move.
    @Test func openingOneDoesNotChangeThePlace() async {
        let (model, root) = await model()
        defer { try? FileManager.default.removeItem(at: root) }
        model.sidebarSelection = .favorites
        let (scope, kind) = (model.scope, model.contentKind)
        for entry in TransferAndWebEntry.entries(for: model) { entry.action() }
        #expect(model.sidebarSelection == .favorites)
        #expect(model.scope == scope && model.contentKind == kind)
        #expect(model.path.isEmpty)
    }

    /// Nothing on Home appears twice: the phone's Home has the two in a
    /// section, so its Import File card is Files or Photos. The library's
    /// Import, and Home's card where the sidebar has them, keep all four.
    @Test func thePhonesImportCardIsFilesOrPhotos() async {
        let (model, root) = await model()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(ImportSource.homeChoices(for: model).map(\.id) == ["import-files", "import-photos"])
        #expect(ImportSource.choices(for: model).map(\.id) == ["import-files", "import-photos", "import-web", "import-wifi"])
    }

    /// The sidebar's row and the phone's card draw, in both appearances and
    /// at the largest text, with something in them: a blank row would still
    /// be tappable and say nothing.
    @Test(arguments: [ColorScheme.light, .dark], [DynamicTypeSize.large, .accessibility5])
    func theRowAndTheCardDraw(scheme: ColorScheme, size: DynamicTypeSize) async throws {
        let (model, root) = await model()
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = try #require(TransferAndWebEntry.entries(for: model).first)
        let row = ImageRenderer(content: SidebarActionRow(entry: entry, glyphSize: 18, wordsOnly: size.isAccessibilitySize)
            .frame(width: 240).environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, size))
        let section = ImageRenderer(content: HomeTransferAndWebSection(model: model)
            .frame(width: 361).environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, size))
        row.scale = 2
        section.scale = 2
        for (name, picture) in [("row", row.cgImage), ("section", section.cgImage)] {
            let image = try #require(picture, "\(name) drew nothing")
            #expect(image.width > 100 && image.height >= 36, "\(name) is \(image.width)x\(image.height)")
            #expect(Self.inkedFraction(image) > 0.005, "\(name) is blank in \(scheme) at \(size)")
            // For a look: each as drawn.
            Self.keep(image, as: "\(name)-\(scheme)-\(size.isAccessibilitySize ? "largest" : "regular")")
        }
        // One to a row at accessibility sizes: the section is then the taller.
        let regular = ImageRenderer(content: HomeTransferAndWebSection(model: model).frame(width: 361)
            .environment(\.dynamicTypeSize, .large))
        if size.isAccessibilitySize {
            #expect(try #require(section.cgImage).height > (try #require(regular.cgImage)).height)
        }
    }

    /// Writes `image` to the temporary folder `pn-transfer-web`, for a look.
    private static func keep(_ image: CGImage, as name: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pn-transfer-web")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name + ".png") as CFURL
        guard let destination = CGImageDestinationCreateWithURL(file, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    /// The share of pixels that are not transparent.
    private static func inkedFraction(_ image: CGImage) -> Double {
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var inked = 0
        for index in stride(from: 3, to: pixels.count, by: 4) where pixels[index] > 16 { inked += 1 }
        return Double(inked) / Double(width * height)
    }
}
