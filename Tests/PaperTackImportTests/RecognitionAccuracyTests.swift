import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PaperTackCore
@testable import PaperTackRender

/// Release checklist M4: text recognition in English, French and Spanish,
/// measured against synthetic pages whose words are known.
///
/// Each language has eight lines of everyday document text with that
/// language's accents and punctuation, drawn two ways:
/// - **clean**: a Letter page at 200 dpi, black on white;
/// - **scan**: at 150 dpi on grey paper, turned 0.8°, flecked with specks and
///   saved as a JPEG at quality 0.5, like a poor office scan.
///
/// Each is read by the app's recognizer (Vision, accurate, with language
/// correction) on its own queue, as Recognize Text reads it, with the
/// languages it asks for by default (en, fr, es in that order) and with the
/// page's own language first, as a reader who chose it would have. Not on
/// Swift concurrency's threads: a reading that blocks one of those while
/// Vision works can starve Vision itself (`ScanImageProcessorTests`'s
/// watchdog stopped a run that way when this test first read there). Scores print as `ACCURACY` lines:
/// - **CER**: character errors (edit distance) over the characters printed;
/// - **WER**: word errors over the words printed, punctuation at a word's
///   ends set aside;
/// - **accented words**: words with a letter outside ASCII read exactly.
/// Quotes and apostrophes are compared as plain ones; Vision returns either.
@Suite struct RecognitionAccuracyTests {
    struct Sample: Sendable {
        let language: String
        let lines: [String]
    }

    static let samples: [String: Sample] = [
        "en": Sample(language: "en-US", lines: [
            "Invoice number 4471, issued on 12 March 2026.",
            "Please pay the balance within thirty days.",
            "The meeting moved to Thursday at half past two.",
            "Our quarterly revenue grew by eleven percent.",
            "Keep this receipt for your records.",
            "Shipping address: 18 Willow Street, Portland.",
            "Contact the front desk if you have questions.",
            "The warranty covers parts and labour for a year.",
        ]),
        "fr": Sample(language: "fr-FR", lines: [
            "Facture n° 4471, émise le 12 mars 2026.",
            "Veuillez régler le solde sous trente jours.",
            "La réunion est déplacée à jeudi, quatorze heures.",
            "Le chiffre d’affaires a augmenté de onze pour cent.",
            "Conservez ce reçu pour vos dossiers.",
            "Adresse de livraison : 18 rue des Écoles, Lyon.",
            "Une élève très sûre d’elle a reçu le prix.",
            "Garantie : pièces et main-d’œuvre pendant un an.",
        ]),
        "es": Sample(language: "es-ES", lines: [
            "Factura n.º 4471, emitida el 12 de marzo de 2026.",
            "Por favor, pague el saldo en treinta días.",
            "La reunión se trasladó al jueves a las dos y media.",
            "Los ingresos del trimestre crecieron un once por ciento.",
            "Conserve este recibo para sus archivos.",
            "Dirección de envío: calle Mayor 18, Sevilla.",
            "¿Tiene preguntas? Llame a la recepción, señor Núñez.",
            "La garantía cubre piezas y mano de obra durante un año.",
        ]),
    ]

    enum Variant: String, CaseIterable, Sendable { case clean, scan }

    // MARK: - The pages

    /// The lines drawn on a Letter page: 200 dpi clean, or 150 dpi as a poor scan.
    static func page(_ lines: [String], _ variant: Variant) -> CGImage {
        let dpi: CGFloat = variant == .clean ? 200 : 150
        let width = Int(8.5 * dpi), height = Int(11 * dpi)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let paper: CGFloat = variant == .clean ? 1 : 0.93
        context.setFillColor(CGColor(red: paper, green: paper, blue: paper * 0.98, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if variant == .scan {
            context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
            context.rotate(by: 0.8 * .pi / 180)
            context.translateBy(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2)
        }
        let ink: CGFloat = variant == .clean ? 0 : 0.15
        let font = CTFontCreateWithName("Helvetica" as CFString, 12 * dpi / 72, nil)
        let color = CGColor(red: ink, green: ink, blue: ink, alpha: 1)
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
        for (index, text) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes)!)
            context.textPosition = CGPoint(x: dpi, y: CGFloat(height) - dpi - CGFloat(index) * 0.3 * dpi)
            CTLineDraw(line, context)
        }
        var image = context.makeImage()!
        if variant == .scan {
            // Specks, then a JPEG's blocks.
            var generator = SeededGenerator(seed: 19)
            context.setFillColor(CGColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 1))
            for _ in 0..<2500 {
                let x = CGFloat.random(in: 0..<CGFloat(width), using: &generator)
                let y = CGFloat.random(in: 0..<CGFloat(height), using: &generator)
                context.fill(CGRect(x: x, y: y, width: 1.5, height: 1.5))
            }
            let jpeg = NSMutableData()
            let destination = CGImageDestinationCreateWithData(jpeg as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.5] as CFDictionary)
            CGImageDestinationFinalize(destination)
            image = CGImage(jpegDataProviderSource: CGDataProvider(data: jpeg as CFData)!, decode: nil,
                            shouldInterpolate: true, intent: .defaultIntent)!
        }
        return image
    }

    // MARK: - Scoring

    struct Score: CustomStringConvertible {
        let cer: Double
        let wer: Double
        let accentedRead: Int
        let accentedTotal: Int

        init(truth: [String], read: [String]) {
            let printed = Self.normalized(truth.joined(separator: " "))
            let recognized = Self.normalized(read.joined(separator: " "))
            cer = Double(Self.distance(Array(printed), Array(recognized))) / Double(max(printed.count, 1))
            let printedWords = Self.words(printed), readWords = Self.words(recognized)
            wer = Double(Self.distance(printedWords, readWords)) / Double(max(printedWords.count, 1))
            let accented = printedWords.filter { $0.unicodeScalars.contains { !$0.isASCII && CharacterSet.letters.contains($0) } }
            var pool = readWords
            var found = 0
            for word in accented {
                if let index = pool.firstIndex(of: word) { pool.remove(at: index); found += 1 }
            }
            accentedRead = found
            accentedTotal = accented.count
        }

        var description: String {
            String(format: "CER %.2f%% | WER %.2f%% | accented words %d/%d", cer * 100, wer * 100, accentedRead, accentedTotal)
        }

        static func normalized(_ text: String) -> String {
            let plain = text.precomposedStringWithCanonicalMapping
                .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
                .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
                .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
            return plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        static func words(_ text: String) -> [String] {
            text.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }
                .filter { !$0.isEmpty }
        }

        static func distance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
            guard !a.isEmpty else { return b.count }
            guard !b.isEmpty else { return a.count }
            var previous = Array(0...b.count)
            var current = [Int](repeating: 0, count: b.count + 1)
            for i in 1...a.count {
                current[0] = i
                for j in 1...b.count {
                    current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                }
                swap(&previous, &current)
            }
            return previous[b.count]
        }
    }

    // MARK: - The run

    /// The languages asked for: the app's default, and the page's language first.
    static func settings(for code: String) -> [(String, [String])] {
        let defaults = TextRecognizer.supportedLanguages(from: TextRecognizer.preferredLanguages)
        guard let own = samples[code]?.language, defaults.first != own else { return [("default", defaults)] }
        return [("default", defaults), ("\(code) first", TextRecognizer.supportedLanguages(from: [own] + defaults.filter { $0 != own }))]
    }

    @Test(arguments: ["en", "fr", "es"])
    func readsTheLanguage(_ code: String) async throws {
        let sample = try #require(Self.samples[code])
        for variant in Variant.allCases {
            let image = Self.page(sample.lines, variant)
            for (setting, languages) in Self.settings(for: code) {
                let read = try await TextRecognizer(languages: languages)
                    .recognizeOnADedicatedThread(image, priority: .someoneIsWaiting).map(\.text)
                let score = Score(truth: sample.lines, read: read)
                print("ACCURACY | \(code) | \(variant.rawValue) | \(setting) | \(score)")
                if score.cer > 0 { print("ACCURACY-READ | \(code) | \(variant.rawValue) | \(setting) | \(read.joined(separator: " / "))") }
                #expect(score.cer <= (variant == .clean ? Self.cleanLimit : Self.scanLimit),
                        "\(code), \(variant.rawValue), \(setting): \(score)")
            }
        }
    }

    static let cleanLimit = 0.02
    static let scanLimit = 0.05
}

/// A repeatable source of specks.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
