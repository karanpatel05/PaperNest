import Foundation
import SwiftUI
import Testing
@testable import PaperNestUI
#if os(macOS)
import AppKit
#endif

/// The Document Tools panel after the 2026-11-26 review (owner: "Yes, fix
/// them"): what keeps its tiles readable at large text, and what keeps two
/// tools from looking alike.
@Suite struct DocumentToolsPanelTests {
    /// The width tiles lay out in: a 402-point phone less the panel's and the
    /// card's insets, and the 320-point iPad column less the same.
    static let phoneWidth: CGFloat = 402 - 2 * Theme.Space.sm - 2 * Theme.Space.sm
    static let padColumnWidth: CGFloat = 320 - 2 * Theme.Space.sm - 2 * Theme.Space.sm

    private func columns(_ size: DynamicTypeSize, width: CGFloat) -> Int {
        ToolGridLayout.forTextSize(size, touch: true).columns(for: width)
    }

    /// Three across cut "Text or Image Stamp" off and broke "Attachments" in
    /// the middle of the word at accessibility sizes.
    @Test func tilesGoToFewerColumnsAsTextGrows() {
        #expect(columns(.large, width: Self.phoneWidth) == 3)
        #expect(columns(.xxxLarge, width: Self.phoneWidth) == 3)
        #expect(columns(.accessibility1, width: Self.phoneWidth) == 2)
        #expect(columns(.accessibility2, width: Self.phoneWidth) == 2)
        #expect(columns(.accessibility3, width: Self.phoneWidth) == 1)
        #expect(columns(.accessibility5, width: Self.phoneWidth) == 1)
        #expect(columns(.large, width: Self.padColumnWidth) == 2)
        #expect(columns(.accessibility1, width: Self.padColumnWidth) == 1)
    }

    /// A pointer does not need the room a finger does, and the Mac has no
    /// text-size setting: its denser grid is the same whatever is asked.
    @Test func theMacGridDoesNotChange() {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let layout = ToolGridLayout.forTextSize(size, touch: false)
            #expect(layout.minimumWidth == 58)
            #expect(layout.columns(for: Self.padColumnWidth) == 4)
        }
    }

    /// Every row is as tall as its tallest tile: a tile laid out in a taller
    /// row fills it. They used to keep their own heights, so a row of one-line
    /// and two-line names was ragged.
    @MainActor @Test func tilesInARowAreTheSameHeight() throws {
        let layout = ToolGridLayout(spacing: 8, minimumWidth: 96)
        let grid = layout {
            Button {} label: { Label { Text(verbatim: "Crop") } icon: { Image(systemName: "crop") } }
            Button {} label: {
                Label { Text(verbatim: "A name long enough to need a second line") } icon: { Image(systemName: "crop") }
            }
        }
        .buttonStyle(UtilityTileStyle())
        .labelStyle(UtilityTileLabelStyle())
        .frame(width: 200)
        let renderer = ImageRenderer(content: grid)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        // Two tiles of 96 in 200: the first tile's fill reaches the last row
        // of pixels of the grid, as the second (taller) tile's does.
        func alpha(x: Int, y: Int) throws -> UInt8 {
            var pixel = [UInt8](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                // Core Graphics counts rows from the bottom.
                context?.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
            }
            return pixel[3]
        }
        let lastRow = image.height - 3
        #expect(try alpha(x: 150, y: lastRow) > 200, "the tall tile should reach the bottom")
        #expect(try alpha(x: 48, y: lastRow) > 200, "the short tile stops above the bottom of its row")
    }

    /// Two tools that do different things must not share a picture. Read from
    /// the source, like `DesignTokenTests`: Comments and Callout both used
    /// `text.bubble`, Signatures and Text or Image Stamp both `checkmark.seal`.
    @Test func lookAlikeToolsHaveTheirOwnIcons() throws {
        let source = try String(contentsOf: Self.sources.appendingPathComponent("DocumentView.swift"), encoding: .utf8)
        func symbol(of title: String) throws -> String {
            let pattern = try Regex("Label\\(L10n\\.\(title), systemImage: \"([^\"]+)\"\\)")
            let match = try #require(source.firstMatch(of: pattern), "no tile labelled L10n.\(title)")
            return String(try #require(match.output[1].substring))
        }
        #expect(try symbol(of: "comments") != symbol(of: "calloutTitle"))
        #expect(try symbol(of: "signaturesTitle") != symbol(of: "textStampTitle"))
        #expect(try symbol(of: "signaturesTitle") != symbol(of: "signatureTitle"))
        // Symbol Stamp (checkmark, cross, star) and Text or Image Stamp were
        // "Stamp" and a second stamp, with two seals for pictures.
        #expect(try symbol(of: "stampTitle") != symbol(of: "textStampTitle"))
        #expect(L10n.stampTitle != L10n.textStampTitle)
        #if os(macOS)
        for title in ["comments", "calloutTitle", "signaturesTitle", "textStampTitle", "stampTitle"] {
            let name = try symbol(of: title)
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name) is not an SF Symbol")
        }
        #endif
    }

    /// One Rotate in the panel. The Pages row had a second one with the same
    /// name and picture that turned the page at once, beside the Edit card's
    /// Rotate, which asks which way.
    @Test func thePagesRowHasNoSecondRotate() throws {
        let source = try String(contentsOf: Self.sources.appendingPathComponent("DocumentView.swift"), encoding: .utf8)
        #expect(!source.contains("utilities-rotate-page"))
        #expect(source.contains("\"utilities-rotate\""))
    }

    /// A tile that opens a menu carries the menu mark, and none keeps the
    /// system's own indicator hidden without it: Add Page, Rotate, Filter,
    /// Replace Page and Image looked like the tiles that act at once.
    @Test func tilesThatOpenAMenuAreMarked() throws {
        let source = try String(contentsOf: Self.sources.appendingPathComponent("DocumentView.swift"), encoding: .utf8)
        #expect(!source.contains(".menuIndicator(.hidden)"), "a menu tile hides its indicator without the menu mark")
        #expect(source.contains("rotateMenu.menuTile("))
        #expect(source.contains("filterMenu.menuTile("))
        #expect(source.components(separatedBy: ".menuTile(").count - 1 == 5)
    }

    /// A tool that is switched on is marked the way a selection is — lavender,
    /// with a violet edge — and no longer filled like Export / Save, the
    /// panel's one primary action.
    @MainActor @Test(arguments: [false, true])
    func aToolThatIsOnIsNotFilledLikeThePrimaryAction(dark: Bool) throws {
        let on = UtilityTileStyle.fill(isOn: true, pressed: false)
        #expect(on == EditorChrome.lavender)
        #expect(on != EditorChrome.selection)
        #expect(UtilityTileStyle.fill(isOn: false, pressed: false) == Theme.raised)
        // Its name stays readable on that fill.
        let ratio = DesignTokenTests.contrast(DesignTokenTests.rgb(EditorChrome.navy, dark: dark),
                                              DesignTokenTests.rgb(EditorChrome.lavender, dark: dark))
        #expect(ratio >= 7, "name on a switched-on tile is \(ratio):1")
        let icon = DesignTokenTests.contrast(DesignTokenTests.rgb(EditorChrome.purple, dark: dark),
                                             DesignTokenTests.rgb(EditorChrome.lavender, dark: dark))
        #expect(icon >= 3, "icon on a switched-on tile is \(icon):1")
    }

    /// The Pro mark's small text has to be readable where it sits.
    @MainActor @Test(arguments: [false, true])
    func theProMarkIsReadable(dark: Bool) {
        let ratio = DesignTokenTests.contrast(DesignTokenTests.rgb(EditorChrome.purple, dark: dark),
                                              DesignTokenTests.rgb(EditorChrome.lavender, dark: dark))
        #expect(ratio >= 4.5, "Pro mark is \(ratio):1")
    }

    static var sources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PaperNestUI")
    }
}
