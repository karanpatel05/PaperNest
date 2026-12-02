import CoreGraphics
import CoreImage
import Foundation
import SwiftUI
import Testing
@testable import PaperTackUI

/// The QR code is a real one: what `QRCode` draws, Core Image's own reader
/// reads back as the same text, from the bare picture and from the card the
/// transfer shows, by day and at night.
@MainActor @Suite struct QRCodeTests {
    /// Every QR code a reader finds in `image`.
    static func read(_ image: CGImage) -> [String] {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return (detector?.features(in: CIImage(cgImage: image)) ?? [])
            .compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    /// `image` on white with a margin around it, as the card gives it: a
    /// reader wants a quiet zone around a code.
    static func onWhite(_ image: CGImage, margin: Int = 80) throws -> CGImage {
        let (width, height) = (image.width + margin * 2, image.height + margin * 2)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: margin, y: margin, width: image.width, height: image.height))
        return try #require(context.makeImage())
    }

    @Test(arguments: ["http://192.168.1.20:51234/#482913", "http://10.0.0.7:8080/#007341",
                      "http://169.254.201.117:65535/#999999", "Transfert Wi-Fi: código, façade, 日本"])
    func theCodeReadsBackAsItsText(message: String) throws {
        let code = try #require(QRCode.image(for: message))
        #expect(code.width == code.height, "a QR code is square")
        // Whole modules, and at least the 21 of the smallest code there is.
        #expect(code.width % QRCode.pixelsPerModule == 0)
        #expect(code.width / QRCode.pixelsPerModule >= 21)
        #expect(Self.read(try Self.onWhite(code)) == [message])
    }

    @Test func noTextNoCode() {
        #expect(QRCode.image(for: "") == nil)
    }

    /// The largest QR code holds under 3,000 bytes: more gets no picture
    /// rather than a wrong one.
    @Test func tooMuchTextNoCode() {
        #expect(QRCode.image(for: String(repeating: "a", count: 5000)) == nil)
    }

    /// The card is white with dark modules in both appearances, so a camera
    /// reads it at night as well.
    @Test(arguments: [ColorScheme.light, .dark])
    func theCardReadsInBothAppearances(scheme: ColorScheme) throws {
        let message = "http://192.168.1.20:51234/#482913"
        let renderer = ImageRenderer(content: QRCodeView(message: message).frame(width: 240, height: 240)
            .environment(\.colorScheme, scheme))
        renderer.scale = 2
        let card = try #require(renderer.cgImage)
        #expect(Self.read(card) == [message], "\(scheme)")
        // The margin is white, not the appearance's own surface.
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            // The pixel 16 in from the left edge, half-way down: inside the card's margin.
            context?.draw(card, in: CGRect(x: -16, y: -CGFloat(card.height) / 2 + 0.5,
                                           width: CGFloat(card.width), height: CGFloat(card.height)))
        }
        #expect(pixel[0] > 240 && pixel[1] > 240 && pixel[2] > 240, "the card's margin is \(pixel) in \(scheme)")
    }
}
