import CoreGraphics
import CoreText
import Darwin
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PaperTackCore
import PaperTackExport
import PaperTackImport
import PaperTackRender
import PaperTackStore
@testable import PaperTackUI

/// Release checklist item 18: time and peak memory for 1-, 20- and 100-page
/// documents. Synthetic only: a text PDF (44 lines of real text a page) and a
/// scanned PDF (a 200-dpi JPEG of text a page). Each step is the app's own:
/// import (`DocumentImporter`), the document opening (`DocumentModel.load`
/// and its first page at screen size), turning through every page at screen
/// size (`renderThumbnail`, 2,000 px, as `ThumbnailCache` asks), export as it
/// is and redrawn on A4 (`Exporter`), and Recognize Text's reading of every
/// page (`renderSourceForRecognition` at 2×, `TextRecognizer`).
///
/// **Opt-in**: slow, so off unless `PAPERTACK_BENCH=1` (on iOS,
/// `TEST_RUNNER_PAPERTACK_BENCH=1`). Results print as `BENCH` lines. Peak
/// memory is the process's physical footprint, sampled every 2 ms while a
/// step runs; "added" is that peak less the footprint just before the step.
/// Runs on the Mac (`swift test`) and in the iOS `PaperTack-Canvas` bundle.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PAPERTACK_BENCH"] == "1"))
struct PerformanceBenchmarks {
    enum Kind: String, CaseIterable { case text = "text PDF", scan = "scanned PDF" }

    // MARK: - Measuring

    nonisolated static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// The highest footprint seen while it runs.
    final class PeakSampler: @unchecked Sendable {
        private let lock = NSLock()
        private var peak: UInt64 = 0
        private var running = true
        private var thread: Thread?

        func start() {
            peak = PerformanceBenchmarks.footprint()
            let thread = Thread { [self] in
                while true {
                    let now = PerformanceBenchmarks.footprint()
                    lock.lock()
                    if now > peak { peak = now }
                    let go = running
                    lock.unlock()
                    if !go { return }
                    usleep(2_000)
                }
            }
            thread.qualityOfService = .userInitiated
            self.thread = thread
            thread.start()
        }

        func stop() -> UInt64 {
            let last = PerformanceBenchmarks.footprint()
            lock.lock()
            running = false
            if last > peak { peak = last }
            let found = peak
            lock.unlock()
            return found
        }
    }

    struct Measurement {
        let seconds: Double
        let peakMB: Double
        let addedMB: Double
    }

    private static func megabytes(_ bytes: UInt64) -> Double { Double(bytes) / 1_048_576 }

    private func measure<T>(_ body: () async throws -> T) async rethrows -> (T, Measurement) {
        let before = Self.footprint()
        let sampler = PeakSampler()
        sampler.start()
        let clock = ContinuousClock()
        let start = clock.now
        let value = try await body()
        let elapsed = clock.now - start
        let peak = sampler.stop()
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return (value, Measurement(seconds: seconds, peakMB: Self.megabytes(peak),
                                   addedMB: Self.megabytes(peak > before ? peak - before : 0)))
    }

    private func report(_ kind: Kind, _ pages: Int, _ step: String, _ m: Measurement, _ note: String = "") {
        let line = String(format: "BENCH | %@ | %d | %@ | %.3f s | peak %.0f MB | added %.0f MB | %@",
                          kind.rawValue, pages, step, m.seconds, m.peakMB, m.addedMB, note)
        print(line)
        fflush(stdout)
    }

    // MARK: - Documents

    private static let sentences = [
        "The quarterly report shows steady growth across every region we measured this year.",
        "Invoices are due within thirty days of receipt unless a different term was agreed.",
        "Meeting notes: review the budget, confirm the venue, and send the agenda by Friday.",
        "Temperatures stayed mild through the week, with light rain expected on Sunday evening.",
    ]

    private static func line(_ page: Int, _ index: Int) -> String {
        "Page \(page + 1), line \(index + 1). \(sentences[(page + index) % sentences.count])"
    }

    private static func draw(_ lines: [String], in context: CGContext, height: CGFloat, size: CGFloat,
                             left: CGFloat, top: CGFloat, leading: CGFloat) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorFromContextAttributeName: true] as CFDictionary
        for (index, text) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes)!)
            context.textPosition = CGPoint(x: left, y: height - top - CGFloat(index) * leading)
            CTLineDraw(line, context)
        }
    }

    /// Letter pages of 44 lines of 11-point Helvetica, as real text.
    static func textPDF(pages: Int) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        for page in 0..<pages {
            context.beginPDFPage(nil)
            draw((0..<44).map { line(page, $0) }, in: context, height: 792, size: 11, left: 54, top: 60, leading: 15)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// Letter pages, each one JPEG of text at 200 dpi (1,700 × 2,200), as a
    /// scanner's PDF has them.
    static func scannedPDF(pages: Int) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdf = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        for page in 0..<pages {
            let bitmap = CGContext(data: nil, width: 1700, height: 2200, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            bitmap.setFillColor(CGColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1))
            bitmap.fill(CGRect(x: 0, y: 0, width: 1700, height: 2200))
            draw((0..<44).map { line(page, $0) }, in: bitmap, height: 2200, size: 30, left: 150, top: 170, leading: 42)
            let jpeg = NSMutableData()
            let destination = CGImageDestinationCreateWithData(jpeg as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, bitmap.makeImage()!,
                                       [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
            CGImageDestinationFinalize(destination)
            let image = CGImage(jpegDataProviderSource: CGDataProvider(data: jpeg as CFData)!, decode: nil,
                                shouldInterpolate: true, intent: .defaultIntent)!
            pdf.beginPDFPage(nil)
            pdf.draw(image, in: box)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return data as Data
    }

    // MARK: - The run

    @Test(arguments: [1, 20, 100])
    func measureEachStep(pages count: Int) async throws {
        for kind in Kind.allCases {
            try await run(kind, pages: count)
        }
    }

    private func run(_ kind: Kind, pages count: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackBench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = kind == .text ? Self.textPDF(pages: count) : Self.scannedPDF(pages: count)

        let session = LibrarySession(libraryURL: directory)
        let (_, opened) = await measure { await session.bootstrap() }
        let env = try #require(session.environment)
        report(kind, count, "library open (empty)", opened)

        let (item, imported) = try await measure {
            try await env.importer.importItem(.data(source, name: "Bench \(count)"))
        }
        report(kind, count, "import", imported, String(format: "%.1f MB file", Double(source.count) / 1_048_576))

        let model = DocumentModel(itemID: item.id, session: session)
        let (first, open) = try await measure { () async throws -> CGImage? in
            await model.load()
            guard let page = model.pages.first else { return nil }
            return try await env.renderer.renderThumbnail(page, maxPixelSize: 2000)
        }
        #expect(model.pages.count == count && first != nil, "the document did not open")
        report(kind, count, "open (load + first page)", open)

        let pages = model.pages
        let (_, turned) = try await measure {
            for page in pages { _ = try await env.renderer.renderThumbnail(page, maxPixelSize: 2000) }
        }
        report(kind, count, "turn every page (2,000 px)", turned,
               String(format: "%.0f ms a page", turned.seconds * 1000 / Double(count)))

        let (unchanged, exported) = try await measure {
            try await env.exporter.export(itemName: item.name, pages: pages, options: ExportOptions(format: .pdf))
        }
        report(kind, count, "export PDF (unchanged)", exported)
        unchanged.removeTemporaryFiles()

        let (redrawn, exportedA4) = try await measure {
            try await env.exporter.export(itemName: item.name, pages: pages,
                                          options: ExportOptions(format: .pdf, paperSize: .a4))
        }
        report(kind, count, "export PDF (redrawn, A4)", exportedA4,
               String(format: "%.0f ms a page", exportedA4.seconds * 1000 / Double(count)))
        redrawn.removeTemporaryFiles()

        let recognizer = TextRecognizer(languages: TextRecognizer.supportedLanguages(from: ["en-US"]))
        let (found, read) = try await measure { () async throws -> Int in
            var lines = 0
            for page in pages {
                guard let image = try await env.renderer.renderSourceForRecognition(page, pixelsPerPoint: 2) else { continue }
                lines += try await recognizer.recognizeOnADedicatedThread(image).count
            }
            return lines
        }
        report(kind, count, "recognize text", read,
               String(format: "%.0f ms a page, %d lines read of %d", read.seconds * 1000 / Double(count), found, 44 * count))
    }
}
