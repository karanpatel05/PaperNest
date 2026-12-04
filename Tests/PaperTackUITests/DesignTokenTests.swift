import Foundation
import SwiftUI
import Testing
@testable import PaperTackUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Guards for the design tokens in `Theme` (design-system audit, owner
/// 2026-11-24: "Yes, fix them"). The source checks read the views the way
/// `AppFontTests.noViewSetsASystemTextStyle` does.
@Suite struct DesignTokenTests {
    /// Literal corner sizes left in the views. New code uses `Theme.Radius`;
    /// when you replace some literals, lower this number to the new count.
    static let cornerRadiusCeiling = 166

    /// Views that colour text with SwiftUI's `.secondary`, a faded version of
    /// whatever is around it: on Profile it measured 3.1:1 on white
    /// (accessibility pass, 2026-12-04). New code uses `Theme.secondaryText`;
    /// when you replace some, lower this number to the new count.
    static let systemSecondaryCeiling = 73

    /// Paddings and stack spacing sit on a 2-point grid (`Theme.Space` for new
    /// code). A line that needs an odd value says why with "odd on purpose".
    @Test func paddingAndSpacingAreEven() throws {
        let pattern = try Regex(#"(?:\.padding\((?:\.[A-Za-z]+,\s*)?|spacing:\s*)(\d+(?:\.\d+)?)(?=\s*[,)])"#)
        var offenders: [String] = []
        for line in try Self.sourceLines() where !line.text.contains("odd on purpose") {
            for match in line.text.matches(of: pattern) {
                guard let value = match.output[1].substring.flatMap({ Double($0) }),
                      value.truncatingRemainder(dividingBy: 2) != 0 else { continue }
                offenders.append("\(line.file):\(line.number) (\(value))")
            }
        }
        #expect(offenders.isEmpty, "use an even value or Theme.Space: \(offenders.sorted())")
    }

    /// Warnings, errors and success use `Theme.warning`, `.danger` and
    /// `.success`: system orange is hard to read on white, and the three were
    /// different shades in every sheet. Colours that are not status (tag
    /// colours, the laser pointer, the PDF file badge) are written differently
    /// and are not caught.
    @Test func statusTextUsesTheThemeColours() throws {
        let pattern = try Regex(#"(?:\.foregroundStyle\(\s*|\.tint\(\s*|tint:\s*)(?:Color)?\.(?:red|orange|green)\b|Color\.(?:red|orange|green)\b"#)
        let offenders = try Self.sourceLines().filter { $0.text.contains(pattern) }.map { "\($0.file):\($0.number)" }
        #expect(offenders.isEmpty, "use Theme.warning, Theme.danger or Theme.success: \(offenders.sorted())")
    }

    @Test func literalCornerSizesDoNotGrow() throws {
        let pattern = try Regex(#"cornerRadius:\s*\d"#)
        let count = try Self.sourceLines().reduce(0) { $0 + $1.text.matches(of: pattern).count }
        #expect(count <= Self.cornerRadiusCeiling, "\(count) literal corner sizes: use Theme.Radius in new code")
    }

    /// The radius names and the older aliases agree, and the notes editor
    /// draws from the same tokens instead of a palette of its own.
    @Test func theEditorUsesTheThemeTokens() {
        #expect(Theme.Radius.small < Theme.Radius.control)
        #expect(Theme.Radius.control < Theme.Radius.card)
        #expect(Theme.Radius.card < Theme.Radius.panel)
        #expect(Theme.radius == Theme.Radius.panel)
        #expect(Theme.controlRadius == Theme.Radius.control)
        #expect(Theme.cardRadius == Theme.Radius.card)
        #expect(EditorChrome.panelRadius == Theme.Radius.panel)
        #expect(EditorChrome.controlRadius == Theme.Radius.control)
        #expect(EditorChrome.purple == Theme.accent)
        #expect(EditorChrome.surface == Theme.surface)
        #expect(EditorChrome.border == Theme.border)
        let spaces = [Theme.Space.xxs, Theme.Space.xs, Theme.Space.sm, Theme.Space.md,
                      Theme.Space.lg, Theme.Space.xl, Theme.Space.xxl, Theme.Space.xxxl]
        #expect(spaces == spaces.sorted())
        #expect(spaces.allSatisfy { $0.truncatingRemainder(dividingBy: 4) == 0 })
    }

    /// Status text is read at caption size, so it needs 4.5:1 on the surfaces
    /// it sits on, by day and at night.
    @MainActor @Test(arguments: [false, true])
    func statusColoursAreReadable(dark: Bool) {
        for (name, colour) in [("warning", Theme.warning), ("danger", Theme.danger), ("success", Theme.success)] {
            for background in [Theme.surface, Theme.homeBackground] {
                let ratio = Self.contrast(Self.rgb(colour, dark: dark), Self.rgb(background, dark: dark))
                #expect(ratio >= 4.5, "\(name) is \(ratio):1 \(dark ? "at night" : "by day")")
            }
        }
    }

    /// Secondary text is read at caption and footnote sizes, so the theme's
    /// colour for it needs 4.5:1 on every surface it sits on, by day and at night.
    @MainActor @Test(arguments: [false, true])
    func secondaryTextIsReadable(dark: Bool) {
        for (name, background) in [("surface", Theme.surface), ("homeBackground", Theme.homeBackground),
                                   ("libraryBackground", Theme.libraryBackground), ("raised", Theme.raised),
                                   ("lavender", Theme.lavender)] {
            let ratio = Self.contrast(Self.rgb(Theme.secondaryText, dark: dark), Self.rgb(background, dark: dark))
            #expect(ratio >= 4.5, "secondary text on \(name) is \(ratio):1 \(dark ? "at night" : "by day")")
        }
    }

    /// The paywall's plan prices: grey on a plain card, navy on a selected one
    /// (owner, 2026-12-04: 4.5:1 by day and at night; the grey was 4.47:1 and
    /// 4.32:1 on `Theme.selection`).
    @MainActor @Test(arguments: [false, true])
    func planPricesAreReadable(dark: Bool) {
        for (selected, background) in [(false, Theme.surface), (true, Theme.selection)] {
            let colour = ProPaywallView.planDetailColour(selected: selected)
            let ratio = Self.contrast(Self.rgb(colour, dark: dark), Self.rgb(background, dark: dark))
            #expect(ratio >= 4.5, "\(selected ? "a selected" : "a") plan's price is \(ratio):1 \(dark ? "at night" : "by day")")
        }
    }

    @Test func systemSecondaryTextDoesNotGrow() throws {
        let pattern = try Regex(#"\.foregroundStyle\(\.secondary\)"#)
        let count = try Self.sourceLines().reduce(0) { $0 + $1.text.matches(of: pattern).count }
        #expect(count <= Self.systemSecondaryCeiling, "\(count) views colour text with .secondary: use Theme.secondaryText in new code")
    }

    /// A disabled primary button fades; it used to keep its full colour.
    @MainActor @Test func aDisabledPrimaryButtonDims() throws {
        func centreAlpha(enabled: Bool) throws -> Double {
            let view = Button {} label: { Color.black.frame(width: 20, height: 20) }
                .buttonStyle(PremiumButtonStyle())
                .disabled(!enabled)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            var pixel = [UInt8](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                let size = CGSize(width: image.width, height: image.height)
                context?.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            }
            return Double(pixel[3]) / 255
        }
        #expect(try centreAlpha(enabled: true) > 0.95)
        let disabled = try centreAlpha(enabled: false)
        #expect(abs(disabled - PremiumButtonStyle.disabledOpacity) < 0.05, "disabled alpha \(disabled)")
    }

    // MARK: - Helpers

    struct SourceLine {
        let file: String
        let number: Int
        let text: Substring
    }

    static func sourceLines() throws -> [SourceLine] {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PaperTackUI")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        #expect(files.count > 50)
        return try files.flatMap { file in
            try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated()
                .map { SourceLine(file: file.lastPathComponent, number: $0.offset + 1, text: $0.element) }
        }
    }

    typealias RGB = (red: Double, green: Double, blue: Double)

    @MainActor static func rgb(_ colour: Color, dark: Bool) -> RGB {
        #if os(macOS)
        var result: RGB = (0, 0, 0)
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            if let c = NSColor(colour).usingColorSpace(.sRGB) {
                result = (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
            }
        }
        return result
        #else
        let c = UIColor(colour).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
        #endif
    }

    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        func luminance(_ c: RGB) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
        }
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
