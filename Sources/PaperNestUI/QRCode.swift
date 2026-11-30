import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// A QR code for a piece of text, made by Core Image.
enum QRCode {
    /// Pixels to a module. Each module is drawn as a sharp square this size,
    /// so the picture stays crisp at any size a screen shows it, whatever a
    /// renderer does when it scales.
    static let pixelsPerModule = 20

    /// The code as a picture, black on white. Nil for no text, or for more
    /// than a code holds.
    static func image(for message: String) -> CGImage? {
        guard !message.isEmpty else { return nil }
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(message.utf8)
        // Medium: reads through a smudge or a reflection on a screen, without
        // the finer modules the higher levels need for the same text.
        generator.correctionLevel = "M"
        guard let modules = generator.outputImage, !modules.extent.isEmpty else { return nil }
        let scale = CGFloat(pixelsPerModule)
        let output = modules.samplingNearest().transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// A QR code on a white card. White in both appearances: cameras read dark
/// modules on a light ground, and the card's own margin is the quiet zone a
/// scanner needs around the code. Square, and as wide as it is given room.
struct QRCodeView: View {
    let message: String

    var body: some View {
        if let image = QRCode.image(for: message) {
            Image(decorative: image, scale: 1)
                .interpolation(.high)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
                .padding(Theme.Space.md)
                .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(Theme.border, lineWidth: 1) }
        }
    }
}
