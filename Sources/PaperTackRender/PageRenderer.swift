import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PaperTackCore
import PaperTackStore

public enum RenderError: Error, Equatable, Sendable {
    /// The page's original is not on this device (e.g. not downloaded yet).
    case sourceUnavailable
    case sourceDamaged
    case outputTooLarge
    case contextCreationFailed
}

/// One thing painted over a page's own content.
///
/// A page's objects come back from `LibraryStore.objects(on:)` in `zKey`
/// order and this list keeps that order, so an image placed over a stroke
/// covers it and a stroke drawn over an image covers that — whichever the
/// page says came last. There is no rule that images sit beneath ink.
///
/// `@unchecked Sendable` for the same reason as `PreparedSource`: the image
/// is decoded once and only read afterwards.
public enum PageLayer: @unchecked Sendable {
    case ink(InkStroke)
    /// A filled shape's inside alone, for a page drawn without its ink: the
    /// iPad's PencilKit canvas draws the outline over it but cannot fill.
    case fill(InkStroke)
    /// A decoded image and the frame it fills, in upright source points.
    case image(CGImage, CGRect)
    case text(TextBox)
}

/// Draws pages for display, thumbnails and export. Every path goes through
/// `draw(_:source:in:pageToContext:)`, so what is exported matches what is
/// shown.
public struct PageRenderer: Sendable {
    public let store: LibraryStore
    let cache: SourceCache

    /// Largest bitmap the renderer will allocate (about 400 MB at RGBA8).
    public static let maxPixelCount = 100_000_000

    public init(store: LibraryStore, cacheCapacity: Int = 6) {
        self.store = store
        cache = SourceCache(capacity: cacheCapacity)
    }

    // MARK: - Bitmaps

    /// Renders `page` with `pixelsPerPoint` resolution onto white.
    /// `includingInk: false` is for the ink editor, which draws the strokes
    /// it is editing over the page itself.
    /// `annotations` picks which of a PDF page's annotations are drawn:
    /// `.screen` to show the page, `.paper` for a picture that leaves the app.
    /// `layerView` draws a PDF page with the layers chosen on screen
    /// (`showLayers`); 0, the default, draws them as the file has them.
    public func renderImage(_ page: Page, pixelsPerPoint: CGFloat, includingInk: Bool = true,
                            excludingObjectIDs: Set<PageObjectID> = [],
                            annotations use: PageAnnotations.Use = .screen,
                            includingTape: Bool = true, layerView: Int = 0) async throws -> CGImage {
        let size = page.geometry.pageSize
        let width = max(1, Int((size.width * pixelsPerPoint).rounded()))
        let height = max(1, Int((size.height * pixelsPerPoint).rounded()))
        guard width * height <= Self.maxPixelCount else { throw RenderError.outputTooLarge }
        let source = try await prepareSource(for: page, pixelsPerPoint: pixelsPerPoint, annotations: use, layerView: layerView)
        let layers = try await layers(for: page, pixelsPerPoint: pixelsPerPoint, includingInk: includingInk,
                                      excludingObjectIDs: excludingObjectIDs, includingTape: includingTape)
        return try Self.bitmap(width: width, height: height) { ctx in
            let pageToContext = CGAffineTransform(a: CGFloat(width) / size.width, b: 0, c: 0, d: -CGFloat(height) / size.height,
                                                  tx: 0, ty: CGFloat(height))
            Self.draw(page, source: source, layers: layers, in: ctx, pageToContext: pageToContext)
        }
    }

    /// A transparent, page-sized preview of the selected editable objects.
    /// Used only while moving a selection: no original page content is loaded
    /// or painted, and no metadata or assets are changed.
    public func renderSelection(_ page: Page, objectIDs: Set<PageObjectID>,
                                pixelsPerPoint: CGFloat) async throws -> CGImage {
        let size = page.geometry.pageSize
        guard pixelsPerPoint.isFinite, pixelsPerPoint > 0,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            throw RenderError.outputTooLarge
        }
        let pixelWidth = max(1, (size.width * pixelsPerPoint).rounded())
        let pixelHeight = max(1, (size.height * pixelsPerPoint).rounded())
        // Check before conversion or integer multiplication, including values
        // too large to represent as Int, so a bad scale cannot trap or allocate.
        guard pixelWidth.isFinite, pixelHeight.isFinite,
              pixelWidth <= CGFloat(Self.maxPixelCount), pixelHeight <= CGFloat(Self.maxPixelCount),
              pixelWidth * pixelHeight <= CGFloat(Self.maxPixelCount) else { throw RenderError.outputTooLarge }
        let width = Int(pixelWidth), height = Int(pixelHeight)
        let selected = try await store.objects(on: page.id).filter { objectIDs.contains($0.id) }
        let layers = try await preparedLayers(selected, pixelsPerPoint: pixelsPerPoint, includingInk: true)
        return try Self.bitmap(width: width, height: height, transparent: true) { ctx in
            let pageToContext = CGAffineTransform(a: CGFloat(width) / size.width, b: 0,
                c: 0, d: -CGFloat(height) / size.height, tx: 0, ty: CGFloat(height))
            ctx.concatenate(pageToContext)
            ctx.clip(to: CGRect(origin: .zero, size: size))
            ctx.concatenate(page.geometry.sourceToPage)
            Self.drawLayers(layers, in: ctx)
        }
    }

    /// Renders with the longer page edge at `maxPixelSize` pixels.
    public func renderThumbnail(_ page: Page, maxPixelSize: CGFloat, includingInk: Bool = true,
                            excludingObjectIDs: Set<PageObjectID> = [], layerView: Int = 0) async throws -> CGImage {
        let size = page.geometry.pageSize
        return try await renderImage(page, pixelsPerPoint: maxPixelSize / max(size.width, size.height), includingInk: includingInk,
                                     excludingObjectIDs: excludingObjectIDs, layerView: layerView)
    }

    /// Draws `asset`'s pages, wherever a render asks for `view`, from `data`:
    /// a copy of the PDF showing the layers someone chose (`PDFLayers`).
    /// Nil puts the file's own layers back. Only a render that names the
    /// view draws from it; exports, prints, OCR and redaction read the
    /// original.
    public func showLayers(_ data: Data?, for asset: AssetID, view: Int) async {
        await cache.setLayerView(data.map { (view, $0) }, for: asset)
    }

    /// The page's recognized text, but only when it still describes the page:
    /// a result from an older revision is stale and must not be exported or
    /// searched. Mirrors the rule `LibraryStore.saveRecognition` indexes by.
    public func recognizedLines(for page: Page) async throws -> [RecognizedLine] {
        guard let recognition = try await store.recognition(for: page.id),
              recognition.status == .completed, recognition.sourceRevision == page.revision else { return [] }
        return recognition.lines
    }

    /// The text the page's own PDF carries, for callers exporting text. Nil
    /// when the page carries none. Beside `recognizedLines(for:)` so the
    /// exporter reaches stored text through the renderer rather than holding a
    /// store reference of its own.
    public func embeddedText(for page: Page) async throws -> String? {
        try await store.embeddedText(for: page.id)
    }

    /// The bytes of the PDF this page came from, or nil when it did not come
    /// from one. For a caller that needs the original file rather than a
    /// drawing of it: exporting a page nobody has edited copies it instead of
    /// reproducing its marks, which is what keeps links and form fields.
    public func sourcePDFData(for page: Page) async throws -> Data? {
        guard case .pdfPage(let assetID, _) = page.content else { return nil }
        return try await cache.pdfData(assetID, store: store)
    }

    /// The page's ink, in paint order.
    /// A page's ink alone.
    ///
    /// **Not what to draw with.** `draw` takes `layers(for:pixelsPerPoint:)`,
    /// which carries placed images as well and keeps the page's own order;
    /// painting from this would silently leave a placed image out, which is
    /// the fault that `isUntouched` used to have.
    public func inkStrokes(for page: Page) async throws -> [InkStroke] {
        try await store.objects(on: page.id).compactMap { object in
            if case .ink(let stroke) = object.payload { stroke } else { nil }
        }
    }

    /// Everything painted over the page, in the page's own order, with any
    /// placed image already decoded at a size that suits `pixelsPerPoint`.
    ///
    /// `includingInk: false` is for the ink editor, which paints the strokes it
    /// is editing itself. A placed image is not ink and stays either way, or
    /// the page would appear to lose it the moment someone started drawing.
    ///
    /// A placed image whose asset is not on this device throws rather than
    /// being skipped: a page quietly missing part of itself is worse than one
    /// that says it cannot be drawn.
    public func layers(for page: Page, pixelsPerPoint: CGFloat,
                       includingInk: Bool = true, excludingObjectIDs: Set<PageObjectID> = [],
                       includingTape: Bool = true) async throws -> [PageLayer] {
        // A text box hidden while it is typed in or dragged keeps its patches
        // drawn: they belong to the page's words, not to the box, and without
        // them the old words would show through under the editor.
        let objects = try await store.objects(on: page.id).compactMap { object -> PageObject? in
            // Tape is a study aid on the screen; a page leaving the app is
            // written without it.
            if !includingTape, case .ink(let stroke) = object.payload, stroke.drawsAsTape { return nil }
            guard excludingObjectIDs.contains(object.id) else { return object }
            guard case .text(let box) = object.payload, let covers = box.covers, !covers.isEmpty else { return nil }
            var patches = object
            patches.payload = .text(TextBox(frame: box.frame, text: "", covers: covers))
            return patches
        }
        return try await preparedLayers(objects, pixelsPerPoint: pixelsPerPoint, includingInk: includingInk)
    }

    /// Prepare just the requested objects, preserving their store paint order.
    /// Filtering happens before asset decoding so unrelated unavailable images
    /// cannot prevent a selection preview from rendering.
    private func preparedLayers(_ objects: [PageObject], pixelsPerPoint: CGFloat,
                                includingInk: Bool) async throws -> [PageLayer] {
        var layers: [PageLayer] = []
        for object in objects {
            switch object.payload {
            case .ink(let stroke):
                if includingInk { layers.append(.ink(stroke)) } else if stroke.fill != nil { layers.append(.fill(stroke)) }
            case .image(let placed):
                let longestEdge = max(placed.frame.width, placed.frame.height) * pixelsPerPoint
                let image = try await cache.uprightImage(
                    placed.assetID, maxPixelSize: max(1, Int(longestEdge.rounded(.up))), store: store)
                layers.append(.image(image, placed.frame))
            case .text(let textBox):
                layers.append(.text(textBox))
            case .comment:
                // A page comment is private: it belongs in neither a rendering
                // nor an export, which `PageCommentWorkflowTests` pins.
                break
            }
        }
        return layers
    }

    static func bitmap(width: Int, height: Int, transparent: Bool = false,
                       draw: (CGContext) -> Void) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: (transparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)
        else { throw RenderError.contextCreationFailed }
        if transparent { ctx.clear(CGRect(x: 0, y: 0, width: width, height: height)) }
        ctx.interpolationQuality = .high
        draw(ctx)
        guard let image = ctx.makeImage() else { throw RenderError.contextCreationFailed }
        return image
    }

    // MARK: - Sources

    /// Original content prepared for drawing at a given resolution.
    public enum PreparedSource: @unchecked Sendable {
        /// Upright raster, filters already applied, covering `covering` (a
        /// rectangle of the source in points): the whole source for images,
        /// just the crop for rasterized PDF pages.
        case image(CGImage, covering: CGRect)
        /// Vector PDF page. `CGPDFDocument` is created per preparation, so it
        /// is never shared across concurrent draws. `annotations` are the
        /// marks the page keeps outside its content (a form's answers,
        /// another app's boxes), nil when it keeps none.
        case pdf(CGPDFDocument, pageNumber: Int, annotations: PageAnnotations?)
        case template(PageTemplate)
    }

    /// The page's original, upright and uncropped, with no adjustments or
    /// ink: the space text recognition stores its boxes in. Deliberately not
    /// `prepareSource`, which applies the user's crop and filters — text must
    /// be read from the paper, not from the current view of it.
    public func renderSourceForRecognition(_ page: Page, pixelsPerPoint: CGFloat) async throws -> CGImage? {
        switch page.content {
        case .template:
            return nil
        case .image(let assetID):
            let needed = Int((max(page.sourceSize.width, page.sourceSize.height) * pixelsPerPoint).rounded(.up))
            return try await cache.uprightImage(assetID, maxPixelSize: needed, store: store)
        case .pdfPage(let assetID, let index):
            let data = try await cache.pdfData(assetID, store: store)
            guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
                  index + 1 <= document.numberOfPages else { throw RenderError.sourceDamaged }
            // Read as a reader sees the paper, form answers included, so the
            // words recognised agree with the page on screen.
            return try Self.rasterizePDFPage(document, pageNumber: index + 1, sourceSize: page.sourceSize,
                                             region: CGRect(origin: .zero, size: page.sourceSize),
                                             pixelsPerPoint: pixelsPerPoint,
                                             annotations: PageAnnotations.load(from: data, document: document,
                                                                               pageNumber: index + 1, use: .screen,
                                                                               hidingNotes: page.pdfNotesTakenIn))
        }
    }

    /// Loads and prepares a page's original. Raster sources are decoded at
    /// no more than the resolution needed. PDF pages stay vector unless they
    /// need pixel filters; then only the cropped region is rasterized, so a
    /// tight crop shown large never needs a huge whole-page bitmap.
    /// `rasterizingPDFPages` turns a PDF page into pixels even when nothing
    /// about it needs pixel processing. Only compression asks for this, and
    /// only for a page with no text to lose: rasterizing is how a scanned PDF's
    /// size can change at all, since vector content is copied as it stands.
    ///
    /// `annotations` says which of a PDF page's annotations are drawn with
    /// it: `.screen` for showing the page, `.paper` for a page that is being
    /// printed or redrawn into an exported file (`PageAnnotations.Use`).
    public func prepareSource(for page: Page, pixelsPerPoint: CGFloat,
                              rasterizingPDFPages: Bool = false,
                              annotations use: PageAnnotations.Use = .screen,
                              layerView: Int = 0) async throws -> PreparedSource {
        switch page.content {
        case .template(let template):
            return .template(template)
        case .image(let assetID):
            let needed = Int((max(page.sourceSize.width, page.sourceSize.height) * pixelsPerPoint).rounded(.up))
            let image = try await cache.uprightImage(assetID, maxPixelSize: needed, store: store)
            return .image(ImageAdjustments.apply(page.transform, to: image), covering: CGRect(origin: .zero, size: page.sourceSize))
        case .pdfPage(let assetID, let index):
            let data = try await cache.pdfData(assetID, store: store, layerView: layerView)
            guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
                  index + 1 <= document.numberOfPages else { throw RenderError.sourceDamaged }
            let marks = PageAnnotations.load(from: data, document: document, pageNumber: index + 1, use: use,
                                             hidingNotes: page.pdfNotesTakenIn)
            guard page.transform.needsPixelProcessing || rasterizingPDFPages else {
                return .pdf(document, pageNumber: index + 1, annotations: marks)
            }
            let region = page.geometry.cropRect
            let raster = try Self.rasterizePDFPage(document, pageNumber: index + 1, sourceSize: page.sourceSize,
                                                   region: region, pixelsPerPoint: pixelsPerPoint,
                                                   annotations: marks)
            return .image(ImageAdjustments.apply(page.transform, to: raster), covering: region)
        }
    }

    /// The page's content as an upright raster, with **no transform applied**:
    /// no crop, no rotation, no filter, and the whole sheet rather than the
    /// visible part of it.
    ///
    /// Redaction needs the paper exactly as it is. Its rectangles are given in
    /// uncropped source space, and the page keeps its transform afterwards, so
    /// a raster that had already been cropped or filtered would apply those
    /// edits a second time and move the rectangles off their words.
    public func uprightSourceRaster(for page: Page, pixelsPerPoint: CGFloat) async throws -> CGImage {
        let whole = CGRect(origin: .zero, size: page.sourceSize)
        switch page.content {
        case .image(let assetID):
            let needed = Int((max(page.sourceSize.width, page.sourceSize.height) * pixelsPerPoint).rounded(.up))
            return try await cache.uprightImage(assetID, maxPixelSize: needed, store: store)
        case .pdfPage(let assetID, let index):
            let data = try await cache.pdfData(assetID, store: store)
            guard let provider = CGDataProvider(data: data as CFData),
                  let document = CGPDFDocument(provider),
                  index + 1 <= document.numberOfPages else { throw RenderError.sourceDamaged }
            // With the page's marks: what is redacted is the page as the
            // reader saw it, and an answer outside the rectangles survives.
            return try Self.rasterizePDFPage(document, pageNumber: index + 1, sourceSize: page.sourceSize,
                                             region: whole, pixelsPerPoint: pixelsPerPoint,
                                             annotations: PageAnnotations.load(from: data, document: document,
                                                                               pageNumber: index + 1, use: .screen,
                                                                               hidingNotes: page.pdfNotesTakenIn))
        case .template(let template):
            let width = max(1, Int((whole.width * pixelsPerPoint).rounded()))
            let height = max(1, Int((whole.height * pixelsPerPoint).rounded()))
            guard width * height <= Self.maxPixelCount else { throw RenderError.outputTooLarge }
            return try Self.bitmap(width: width, height: height) { ctx in
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                ctx.scaleBy(x: CGFloat(width) / whole.width, y: CGFloat(height) / whole.height)
                Self.drawTemplate(template, size: whole.size, in: ctx)
            }
        }
    }

    /// Rasterizes `region` (source points) of a PDF page onto white.
    ///
    /// Public so compression can reduce a PDF kept as a loose file, which has
    /// no `Page` and no store to go through, without a second rasterizer.
    /// `annotations` are drawn over the content when given.
    public static func rasterizePDFPage(_ document: CGPDFDocument, pageNumber: Int, sourceSize: CGSize,
                                 region: CGRect, pixelsPerPoint: CGFloat,
                                 annotations: PageAnnotations? = nil) throws -> CGImage {
        let width = max(1, Int((region.width * pixelsPerPoint).rounded()))
        let height = max(1, Int((region.height * pixelsPerPoint).rounded()))
        guard width * height <= maxPixelCount else { throw RenderError.outputTooLarge }
        return try bitmap(width: width, height: height) { ctx in
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let sx = CGFloat(width) / region.width
            let sy = CGFloat(height) / region.height
            // Source space (y-down) → bitmap (y-up), with `region` filling it.
            ctx.concatenate(CGAffineTransform(a: sx, b: 0, c: 0, d: -sy, tx: -region.minX * sx, ty: CGFloat(height) + region.minY * sy))
            drawPDFContent(document, pageNumber: pageNumber, sourceSize: sourceSize, annotations: annotations, in: ctx)
        }
    }

    // MARK: - Drawing

    /// Draws a page and its ink. `pageToContext` maps page space (points,
    /// y-down) into the context's user space; the page is clipped to its
    /// bounds and painted on white so transparent originals never lose dark
    /// content. Ink is in source space, so it follows crop and rotation.
    /// `ink` has no default: every caller decides, so none drops it silently.
    public static func draw(_ page: Page, source: PreparedSource, layers: [PageLayer], in ctx: CGContext, pageToContext: CGAffineTransform) {
        let geometry = page.geometry
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.concatenate(pageToContext)
        let pageRect = CGRect(origin: .zero, size: geometry.pageSize)
        ctx.clip(to: pageRect)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(pageRect)
        ctx.concatenate(geometry.sourceToPage)

        switch source {
        case .image(let image, let covering):
            ctx.saveGState()
            ctx.concatenate(PageGeometry.yUpToYDown(in: covering))
            ctx.interpolationQuality = .high
            ctx.draw(image, in: covering)
            ctx.restoreGState()
        case .pdf(let document, let pageNumber, let annotations):
            drawPDFContent(document, pageNumber: pageNumber, sourceSize: page.sourceSize,
                           annotations: annotations, in: ctx)
        case .template(let template):
            drawTemplate(template, size: page.sourceSize, in: ctx)
        }
        drawLayers(layers, in: ctx)
    }

    /// Both page export and transient previews paint the same source-space layers.
    private static func drawLayers(_ layers: [PageLayer], in ctx: CGContext) {
        for layer in layers {
            switch layer {
            case .ink(let stroke): drawInk(stroke, in: ctx)
            case .fill(let stroke): drawFill(of: stroke, in: ctx)
            case .image(let image, let frame): drawPlacedImage(image, in: frame, in: ctx)
            case .text(let textBox): drawTextBox(textBox, in: ctx)
            }
        }
    }

    /// Draws a text box in source space, as **real text**.
    ///
    /// Not glyph outlines. Into a PDF context this emits text operators, so
    /// the words someone typed can be selected, copied and searched in the
    /// exported file — a picture of text would look identical and be useless,
    /// and `textInABoxIsRealTextInTheExportedPDF` reads them back out to say
    /// which one this is.
    ///
    /// The flip is the one `drawSearchableText` uses rather than a second idea
    /// of which way is up: translate to the box's bottom edge in y-down source
    /// space and scale y by −1, which leaves `CTFrameDraw` laying the first
    /// line against the box's top and running down the page.
    ///
    /// Text longer than its box is **clipped** by the frame path, with nothing
    /// to say so.
    ///
    /// A stamp draws its border or tint first, then its words centred inside
    /// it (`textLayout`), still as real text.
    static func drawTextBox(_ textBox: TextBox, in ctx: CGContext) {
        // Patches over the page's own words that this text replaces, first,
        // so the new words sit on clean paper (`TextEdit`).
        for cover in textBox.covers ?? [] {
            ctx.setFillColor(CGColor(srgbRed: cover.color.red, green: cover.color.green, blue: cover.color.blue, alpha: 1))
            ctx.fill(cover.rect)
        }
        if textBox.stamp != nil { drawStampBackground(textBox, in: ctx) }
        if textBox.callout != nil { drawCallout(textBox, in: ctx) }
        guard let frame = textLayout(textBox)?.frame else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: textBox.frame.minX, y: textBox.frame.maxY)
        ctx.scaleBy(x: 1, y: -1)
        CTFrameDraw(frame, ctx)
    }

    /// A callout's border, leader and arrowhead, in its words' colour, under
    /// its words (`Callout`).
    static func drawCallout(_ textBox: TextBox, in ctx: CGContext) {
        let c = textBox.color
        let color = CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(Callout.lineWidth(of: textBox))
        ctx.setLineJoin(.miter)
        ctx.stroke(Callout.border(of: textBox))
        if let line = Callout.leader(of: textBox), let head = Callout.arrowhead(of: textBox) {
            ctx.move(to: line.start)
            // The line stops where the arrowhead starts, so its end is sharp.
            ctx.addLine(to: CGPoint(x: (head[1].x + head[2].x) / 2, y: (head[1].y + head[2].y) / 2))
            ctx.strokePath()
            ctx.move(to: head[0])
            ctx.addLine(to: head[1])
            ctx.addLine(to: head[2])
            ctx.closePath()
            ctx.fillPath()
        }
    }

    /// Tape: an opaque band in the stroke's colour, square-ended, with faint
    /// diagonal stripes so it reads as tape and not as a block of paint. It
    /// hides what is under it completely, whatever the colour's alpha.
    static func drawTape(_ stroke: InkStroke, in ctx: CGContext) {
        guard let first = stroke.points.first, stroke.width > 0 else { return }
        let c = stroke.color
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: first.x, y: first.y))
        for p in stroke.points.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
        if stroke.points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)) }
        let band = path.copy(strokingWithWidth: stroke.width, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
        ctx.addPath(band)
        ctx.setFillColor(CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1))
        ctx.fillPath()
        ctx.addPath(band)
        ctx.clip()
        let box = band.boundingBox
        let step = max(4, stroke.width / 3)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18))
        ctx.setLineWidth(max(1, step / 3))
        var x = box.minX - box.height
        while x < box.maxX {
            ctx.move(to: CGPoint(x: x, y: box.maxY))
            ctx.addLine(to: CGPoint(x: x + box.height, y: box.minY))
            x += step
        }
        ctx.strokePath()
    }

    /// A stamp's border (outlined) or tint (filled), under its words, in the
    /// box's frame in source space. The border sits inside the frame, so a
    /// stamp's frame is everything it paints.
    private static func drawStampBackground(_ box: TextBox, in ctx: CGContext) {
        guard let style = box.stamp, box.frame.width > 0, box.frame.height > 0 else { return }
        let color = box.color
        ctx.saveGState()
        defer { ctx.restoreGState() }
        switch style {
        case .outlined:
            let line = CGFloat(box.stampLineWidth)
            let rect = box.frame.insetBy(dx: line / 2, dy: line / 2)
            guard rect.width > 0, rect.height > 0 else { return }
            let radius = min(CGFloat(box.stampCornerRadius), rect.width / 2, rect.height / 2)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setStrokeColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha))
            ctx.setLineWidth(line)
            ctx.strokePath()
        case .filled:
            let radius = min(CGFloat(box.stampCornerRadius), box.frame.width / 2, box.frame.height / 2)
            ctx.addPath(CGPath(roundedRect: box.frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue,
                                     alpha: color.alpha * Self.stampTint))
            ctx.fillPath()
        }
    }

    /// How strongly a filled stamp's colour tints the paper behind its words.
    static let stampTint = 0.14

    /// The frame a stamp needs: its words on their lines, unwrapped, plus its
    /// padding and border. Measured with the same layout it is drawn with, so
    /// "APPROUVÉ" gets the room "APPROVED" does not need.
    public static func stampSize(for box: TextBox) -> CGSize {
        var measured = box
        measured.stamp = box.stamp ?? .outlined
        guard !measured.text.isEmpty, measured.fontSize > 0 else { return .zero }
        let setter = CTFramesetterCreateWithAttributedString(attributedText(measured))
        let fitted = CTFramesetterSuggestFrameSizeWithConstraints(
            setter, CFRange(location: 0, length: 0), nil,
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), nil)
        let pad = measured.stampPadding
        let line = measured.stamp == .outlined ? CGFloat(measured.stampLineWidth) : 0
        // A point of slack each way, so the layout never wraps a word it was measured unwrapped.
        return CGSize(width: ceil(fitted.width) + 2 + 2 * (pad.width + line),
                      height: ceil(fitted.height) + 2 + 2 * (pad.height + line))
    }

    /// A picture of a stamp alone, drawn by `drawTextBox` — what the stamp
    /// sheet previews is what is placed. `scale` pixels per source point.
    public static func stampPicture(_ box: TextBox, scale: CGFloat) throws -> CGImage {
        var placed = box
        placed.frame.origin = .zero
        let width = max(1, Int((box.frame.width * scale).rounded(.up)))
        let height = max(1, Int((box.frame.height * scale).rounded(.up)))
        return try bitmap(width: width, height: height, transparent: true) { ctx in
            ctx.scaleBy(x: scale, y: scale)
            ctx.concatenate(PageGeometry.yUpToYDown(in: CGRect(origin: .zero, size: box.frame.size)))
            drawTextBox(placed, in: ctx)
        }
    }

    /// Visible glyph bounds in the same upright source space as the text box.
    /// Selection must not require enclosing its unused width/height. Shared
    /// CoreText layout preserves wrapping, alignment, styles and font fallback.
    public static func textSelectionRects(_ textBox: TextBox) -> [CGRect] {
        guard textBox.color.alpha > 0, let layout = textLayout(textBox),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        let lines = CTFrameGetLines(layout.frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(layout.frame, CFRange(location: 0, length: 0), &origins)
        let mapping = PageGeometry.yUpToYDown(in: CGRect(origin: .zero, size: textBox.frame.size))
            .concatenating(CGAffineTransform(translationX: textBox.frame.minX, y: textBox.frame.minY))
        var result: [CGRect] = []
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                for index in 0..<CTRunGetGlyphCount(run) {
                    let bounds = CTRunGetImageBounds(run, context, CFRange(location: index, length: 1))
                    guard !bounds.isNull, !bounds.isEmpty else { continue }
                    // Line origins are relative to the path's rectangle, which a stamp insets.
                    let rect = bounds.offsetBy(dx: origin.x + layout.origin.x, dy: origin.y + layout.origin.y)
                        .applying(mapping).intersection(textBox.frame)
                    if !rect.isNull, !rect.isEmpty { result.append(rect) }
                }
            }
        }
        return result
    }

    /// The laid-out words and the rectangle they were laid out in, in the
    /// box's own y-up coordinates. An ordinary box fills its frame from the
    /// top; a stamp's words are centred inside its border and padding.
    private static func textLayout(_ textBox: TextBox) -> (frame: CTFrame, origin: CGPoint)? {
        guard !textBox.text.isEmpty, textBox.fontSize > 0,
              textBox.frame.width > 0, textBox.frame.height > 0 else { return nil }
        let setter = CTFramesetterCreateWithAttributedString(attributedText(textBox))
        var rect = CGRect(origin: .zero, size: textBox.frame.size)
        if textBox.stamp != nil {
            // The insets are the same on opposite sides, so this y-down
            // rectangle is also the right one in y-up coordinates.
            let content = textBox.stampContentRect
            guard content.width > 0, content.height > 0 else { return nil }
            let fitted = CTFramesetterSuggestFrameSizeWithConstraints(
                setter, CFRange(location: 0, length: 0), nil,
                CGSize(width: content.width, height: .greatestFiniteMagnitude), nil)
            let height = min(content.height, ceil(fitted.height) + 1)
            rect = CGRect(x: content.minX, y: content.minY + (content.height - height) / 2,
                          width: content.width, height: height)
        }
        let path = CGPath(rect: rect, transform: nil)
        return (CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil), rect.origin)
    }

    /// The box's words with its font, colour and alignment. A stamp's lines
    /// after the first (its date) are smaller and not bold.
    private static func attributedText(_ textBox: TextBox) -> NSAttributedString {
        let font = CTFontCreateWithName(textBox.postScriptFontName as CFString, CGFloat(textBox.fontSize), nil)
        var alignment: CTTextAlignment = switch textBox.alignment {
        case .leading: .left
        case .center: .center
        case .trailing: .right
        }
        let style = withUnsafeMutablePointer(to: &alignment) { pointer -> CTParagraphStyle in
            var setting = CTParagraphStyleSetting(spec: .alignment,
                                                  valueSize: MemoryLayout<CTTextAlignment>.size,
                                                  value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let color = textBox.color
        let attributed = NSMutableAttributedString(string: textBox.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
        ])
        let firstBreak = (textBox.text as NSString).rangeOfCharacter(from: .newlines).location
        if textBox.stamp != nil, firstBreak != NSNotFound {
            var detail = textBox
            detail.isBold = false
            let detailFont = CTFontCreateWithName(detail.postScriptFontName as CFString,
                                                  CGFloat(textBox.fontSize * TextBox.stampDetailScale), nil)
            let rest = NSRange(location: firstBreak, length: (textBox.text as NSString).length - firstBreak)
            attributed.addAttribute(NSAttributedString.Key(kCTFontAttributeName as String), value: detailFont, range: rest)
        }
        return attributed
    }

    /// Draws a placed image into its frame in source space.
    ///
    /// The flip is the same one the page's own raster content uses, so there
    /// is one mapping from source space to the context and no second idea of
    /// which way is up in here.
    static func drawPlacedImage(_ image: CGImage, in frame: CGRect, in ctx: CGContext) {
        guard frame.width > 0, frame.height > 0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.concatenate(PageGeometry.yUpToYDown(in: frame))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: frame)
    }

    /// A filled shape's inside: the outline's points joined and closed,
    /// painted in the stroke's fill colour. Nothing for a stroke without a
    /// fill or with too few points to enclose anything.
    static func drawFill(of stroke: InkStroke, in ctx: CGContext) {
        guard let fill = stroke.fill, fill.alpha > 0, stroke.points.count >= 3 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(CGColor(srgbRed: fill.red, green: fill.green, blue: fill.blue, alpha: fill.alpha))
        ctx.addLines(between: stroke.points.map { CGPoint(x: $0.x, y: $0.y) })
        ctx.closePath()
        ctx.fillPath()
    }

    /// One stroke drawn in source space exactly as the page draws it, for a
    /// view that draws ink itself (a recording's replay fades the ink not yet
    /// written).
    public static func drawStroke(_ stroke: InkStroke, in ctx: CGContext) {
        drawInk(stroke, in: ctx)
    }

    /// Draws one stroke in source space. Pen ink is opaque, its width
    /// following each point (consecutive segments of the same width share
    /// one path, keeping PDFs small). Highlighter ink is one translucent
    /// path, multiplied so the page shows through.
    static func drawInk(_ stroke: InkStroke, in ctx: CGContext) {
        guard let first = stroke.points.first else { return }
        if stroke.drawsAsTape { drawTape(stroke, in: ctx); return }
        // A filled shape: its inside first, so the outline lies over the edge.
        if stroke.fill != nil { drawFill(of: stroke, in: ctx) }
        let c = stroke.color
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(stroke.cap == .flat ? .butt : .round)
        ctx.setLineJoin(.round)
        let point = { (p: InkPoint) in CGPoint(x: p.x, y: p.y) }

        // A see-through pen whose width varies — a pencil, a faded brush —
        // is drawn opaque into a layer and the layer faded as a whole. Drawn
        // segment by segment at its own alpha, every join between two widths
        // would overlap and show as a darker bead along the line.
        let isUniform = stroke.points.allSatisfy { stroke.width(at: $0) == stroke.width(at: first) }
        if stroke.tool == .pen, c.alpha < 0.999, !isUniform, stroke.points.count > 1 {
            ctx.setAlpha(c.alpha)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { ctx.endTransparencyLayer() }
            var opaque = stroke
            opaque.color.alpha = 1
            opaque.fill = nil  // Drawn once already, outside the layer.
            drawInk(opaque, in: ctx)
            return
        }

        if stroke.tool == .highlighter || c.alpha < 0.999 {
            let opacity = stroke.tool == .highlighter ? InkStroke.highlighterOpacity : 1
            if stroke.tool == .highlighter { ctx.setBlendMode(.multiply) }
            ctx.setStrokeColor(CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha * opacity))
            ctx.setLineWidth(stroke.width)
            ctx.move(to: point(first))
            // A tap leaves a dot: a zero-length segment with round caps.
            for p in stroke.points.dropFirst() { ctx.addLine(to: point(p)) }
            if stroke.points.count == 1 { ctx.addLine(to: point(first)) }
            ctx.strokePath()
            return
        }

        ctx.setStrokeColor(CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha))
        // Generated text marks (and other constant-width pens) must retain
        // their exact width. Freehand run quantization below can otherwise
        // erase a thin line or expand its caps beyond the source bounds.
        if stroke.points.allSatisfy({ stroke.width(at: $0) == stroke.width(at: first) }) {
            ctx.setLineWidth(stroke.width(at: first))
            ctx.move(to: point(first))
            for p in stroke.points.dropFirst() { ctx.addLine(to: point(p)) }
            if stroke.points.count == 1 { ctx.addLine(to: point(first)) }
            ctx.strokePath()
            return
        }
        func rounded(_ w: Double) -> Double { (w * 4).rounded() / 4 }
        var runWidth = rounded((stroke.width(at: stroke.points[0]) + stroke.width(at: stroke.points[1])) / 2)
        ctx.move(to: point(first))
        for i in 1..<stroke.points.count {
            let a = stroke.points[i - 1], b = stroke.points[i]
            let w = rounded((stroke.width(at: a) + stroke.width(at: b)) / 2)
            if w != runWidth {
                ctx.setLineWidth(runWidth)
                ctx.strokePath()
                ctx.move(to: point(a))
                runWidth = w
            }
            ctx.addLine(to: point(b))
        }
        ctx.setLineWidth(runWidth)
        ctx.strokePath()
    }

    /// Draws a PDF page as vectors into a context currently in source space,
    /// then the marks it keeps in annotations, which `drawPDFPage` leaves out.
    static func drawPDFContent(_ document: CGPDFDocument, pageNumber: Int, sourceSize: CGSize,
                               annotations: PageAnnotations? = nil, in ctx: CGContext) {
        guard let pdfPage = document.page(at: pageNumber) else { return }
        let box = pdfPage.getBoxRect(.cropBox)
        let rotation = Int(pdfPage.rotationAngle)
        let upright = PageGeometry.uprightPDFSize(box: box, rotationDegrees: rotation)
        ctx.saveGState()
        // Stored source sizes come from the same boxes, so this scale is 1
        // unless a page's metadata was rounded; it keeps content inside.
        ctx.concatenate(CGAffineTransform(scaleX: sourceSize.width / upright.width, y: sourceSize.height / upright.height))
        ctx.concatenate(PageGeometry.pdfToSource(box: box, rotationDegrees: rotation))
        ctx.clip(to: box)
        ctx.drawPDFPage(pdfPage)
        // Same user space, same clip: a mark outside the crop box is cut off
        // just as content there is.
        annotations?.draw(in: ctx)
        ctx.restoreGState()
    }

    /// Draws a paper's printed lines (`PageTemplateLayout`) in source space.
    /// Rules and boxes are one stroked path and dots one filled path: the
    /// same drawing goes into every exported PDF, and dotted paper has some
    /// 1,500 dots.
    ///
    /// Since 2026-12-01 a paper may also have fills, tinted very lightly in
    /// the rules' colour and drawn first; a dash for its rules (its boxes
    /// stay solid); rounded boxes; and accent lines, drawn last. The first
    /// papers have none of these and draw exactly as they did.
    static func drawTemplate(_ template: PageTemplate, size: CGSize, in ctx: CGContext) {
        let layout = PageTemplateLayout.layout(for: template, size: size)
        guard !layout.isEmpty else { return }
        let color = CGColor(red: 0.62, green: 0.72, blue: 0.85, alpha: 1)
        ctx.saveGState()
        func addBox(_ rect: CGRect) {
            let radius = min(layout.cornerRadius, min(rect.width, rect.height) / 4)
            if radius > 0 {
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            } else {
                ctx.addRect(rect)
            }
        }
        if !layout.fills.isEmpty {
            ctx.setFillColor(CGColor(red: 0.62, green: 0.72, blue: 0.85, alpha: 0.16))
            for fill in layout.fills { addBox(fill) }
            ctx.fillPath()
        }
        if !layout.segments.isEmpty || !layout.boxes.isEmpty {
            ctx.setStrokeColor(color)
            ctx.setLineWidth(0.5)
            if let dash = layout.dash { ctx.setLineDash(phase: 0, lengths: dash) }
            for segment in layout.segments {
                ctx.move(to: segment.from)
                ctx.addLine(to: segment.to)
            }
            if layout.dash != nil {
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            }
            for box in layout.boxes { addBox(box) }
            ctx.strokePath()
        }
        if !layout.accentSegments.isEmpty {
            switch layout.accent {
            case .strongerRule:
                ctx.setStrokeColor(CGColor(red: 0.45, green: 0.57, blue: 0.76, alpha: 1))
                ctx.setLineWidth(0.8)
            case .margin:
                ctx.setStrokeColor(CGColor(red: 0.91, green: 0.56, blue: 0.62, alpha: 1))
                ctx.setLineWidth(0.8)
            }
            for segment in layout.accentSegments {
                ctx.move(to: segment.from)
                ctx.addLine(to: segment.to)
            }
            ctx.strokePath()
        }
        if !layout.dots.isEmpty {
            let r = PageTemplateLayout.dotRadius
            ctx.setFillColor(color)
            for dot in layout.dots { ctx.addEllipse(in: CGRect(x: dot.x - r, y: dot.y - r, width: 2 * r, height: 2 * r)) }
            ctx.fillPath()
        }
        ctx.restoreGState()
    }
}

/// Small LRU cache of decoded originals; bounded so large libraries never
/// accumulate decoded images in memory.
actor SourceCache {
    private struct ImageKey: Hashable {
        let asset: AssetID
        let maxPixelSize: Int
    }

    private let capacity: Int
    private var images: [ImageKey: CGImage] = [:]
    private var pdfs: [AssetID: Data] = [:]
    /// Copies showing the layers chosen on screen, kept apart from the LRU:
    /// one per asset, for as long as its document is open.
    private var layerViews: [AssetID: (view: Int, data: Data)] = [:]
    private var order: [AnyHashable] = []

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    func uprightImage(_ asset: AssetID, maxPixelSize: Int, store: LibraryStore) async throws -> CGImage {
        // Bucket requested sizes so nearby zoom levels share a decode.
        let bucket = Self.bucket(maxPixelSize)
        let key = ImageKey(asset: asset, maxPixelSize: bucket)
        if let hit = images[key] {
            touch(key)
            return hit
        }
        let data = try await load(asset, store: store)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw RenderError.sourceDamaged }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // applies EXIF orientation
            kCGImageSourceThumbnailMaxPixelSize: bucket,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw RenderError.sourceDamaged }
        images[key] = image
        touch(key)
        return image
    }

    func setLayerView(_ view: (Int, Data)?, for asset: AssetID) {
        layerViews[asset] = view
    }

    /// The asset's PDF, or its copy for `layerView` when that is the view
    /// it was given.
    func pdfData(_ asset: AssetID, store: LibraryStore, layerView: Int) async throws -> Data {
        if layerView != 0, let shown = layerViews[asset], shown.view == layerView { return shown.data }
        return try await pdfData(asset, store: store)
    }

    func pdfData(_ asset: AssetID, store: LibraryStore) async throws -> Data {
        if let hit = pdfs[asset] {
            touch(asset)
            return hit
        }
        let data = try await load(asset, store: store)
        pdfs[asset] = data
        touch(asset)
        return data
    }

    private func load(_ asset: AssetID, store: LibraryStore) async throws -> Data {
        do {
            return try await store.assetData(asset).0
        } catch {
            throw RenderError.sourceUnavailable
        }
    }

    static func bucket(_ size: Int) -> Int {
        var b = 256
        while b < size { b *= 2 }
        return min(b, 16_384)
    }

    private func touch(_ key: AnyHashable) {
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > capacity {
            let evicted = order.removeFirst()
            if let k = evicted.base as? ImageKey { images[k] = nil }
            if let k = evicted.base as? AssetID { pdfs[k] = nil }
        }
    }
}
