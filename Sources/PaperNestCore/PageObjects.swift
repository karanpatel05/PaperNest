import CoreGraphics
import Foundation

/// Editable content placed on a page: ink, typed text or an inserted image.
/// Positions are in the page's content space (see `Page`), so they follow the
/// page through crop and rotation.
///
/// The editor UI for these arrives in milestone M3; the model and persistence
/// exist now so the schema is settled before many screens depend on it.
public struct PageObject: Identifiable, Hashable, Codable, Sendable {
    public var id: PageObjectID
    public var pageID: PageID
    /// Paint order; higher draws later. Fractional-index key like page order.
    public var zKey: String
    public var payload: Payload
    public var modifiedAt: Date
    /// Where the mark leads when its badge is tapped, or nil for an ordinary
    /// mark — every mark saved before links existed, which encodes as it did.
    public var link: MarkLink?

    public init(id: PageObjectID = .make(), pageID: PageID, zKey: String, payload: Payload, modifiedAt: Date,
                link: MarkLink? = nil) {
        self.id = id
        self.pageID = pageID
        self.zKey = zKey
        self.payload = payload
        self.modifiedAt = modifiedAt
        self.link = link
    }

    private enum CodingKeys: String, CodingKey {
        case id, pageID, zKey, payload, modifiedAt, link
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(PageObjectID.self, forKey: .id)
        pageID = try values.decode(PageID.self, forKey: .pageID)
        zKey = try values.decode(String.self, forKey: .zKey)
        payload = try values.decode(Payload.self, forKey: .payload)
        modifiedAt = try values.decode(Date.self, forKey: .modifiedAt)
        // A link of a kind a later build adds reads as no link here rather
        // than failing the mark, as a text box's unknown stamp style does.
        link = (try? values.decodeIfPresent(MarkLink.self, forKey: .link)) ?? nil
    }

    public enum Payload: Hashable, Codable, Sendable {
        case ink(InkStroke)
        case text(TextBox)
        case image(PlacedImage)
        /// Private comment, of the whole page or pinned to a spot on it; not
        /// painted, and in a PDF only as a note when the export asks.
        ///
        /// A comment with no spot encodes exactly as it did before spots
        /// existed (`{"comment":{"_0":…}}`), and a build from before spots
        /// reads a pinned one as a comment of the whole page. Likewise its
        /// replies (`CommentReply`): nil when there are none, never empty, so
        /// a comment without replies encodes as before; a build from before
        /// replies shows only the comment, and drops the replies if it edits it.
        case comment(String, spot: CommentSpot? = nil, replies: [CommentReply]? = nil)

        public var kind: String {
            switch self {
            case .ink: "ink"
            case .text: "text"
            case .image: "image"
            case .comment: "comment"
            }
        }
    }
}

/// An sRGB color with alpha, all components 0...1.
public struct RGBAColor: Hashable, Codable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
}

/// Editable vector ink. This app-owned format (rather than a PencilKit
/// `PKDrawing` blob) renders identically on Mac, merges per stroke during
/// sync, and converts to/from PencilKit on iPad.
public struct InkStroke: Hashable, Codable, Sendable {
    public enum Tool: String, Codable, Sendable {
        case pen, highlighter
    }

    /// How a stroke's ends are finished.
    public enum Cap: String, Codable, Sendable {
        case round, flat
    }

    public var tool: Tool
    /// The color the user picked, at full strength. The highlighter's
    /// translucency is added when drawing (`highlighterOpacity`), never
    /// stored, so it can't be applied twice.
    public var color: RGBAColor
    /// Nominal width in source points; each point scales it.
    public var width: Double
    public var points: [InkPoint]
    /// Nil means round, which is every stroke saved before this existed and
    /// every pen stroke since. Only a flat-edged highlighter sets it, so the
    /// stored form of all other ink is byte-for-byte what it always was.
    public var cap: Cap?
    /// Tape: a strip that hides what is under it until it is tapped (`Tape`).
    /// Nil for every other stroke, which encodes exactly as it did; an older
    /// build draws tape as an ordinary highlight.
    public var isTape: Bool?
    /// The colour inside a closed shape, already at the strength it is drawn
    /// (a light fill is the outline's colour, see-through). Nil for every
    /// stroke without one — all ink but filled shapes — which encodes exactly
    /// as it did; an older build draws the outline alone.
    public var fill: RGBAColor?

    /// Whether this stroke is drawn as tape.
    public var drawsAsTape: Bool { isTape == true }

    /// How opaque highlighter ink is drawn over the page.
    public static let highlighterOpacity = 0.35

    /// Drawn width at a point, in source points. The renderer and the
    /// PencilKit conversion both use this, so exports match the editor.
    public func width(at point: InkPoint) -> Double {
        width * min(max(point.widthScale, 0.05), 4)
    }

    public init(tool: Tool, color: RGBAColor, width: Double, points: [InkPoint], cap: Cap? = nil,
                isTape: Bool? = nil, fill: RGBAColor? = nil) {
        self.tool = tool
        self.color = color
        self.width = width
        self.points = points
        self.cap = cap
        self.isTape = isTape
        self.fill = fill
    }
}

public struct InkPoint: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    /// Width here relative to the stroke's `width` (1 = nominal). From
    /// PencilKit this is the point's size, which already reflects pressure
    /// and tilt; input without pressure uses 1.
    public var widthScale: Double
    /// Seconds since the first point of the stroke.
    public var time: Double

    public init(x: Double, y: Double, widthScale: Double = 1, time: Double = 0) {
        self.x = x
        self.y = y
        self.widthScale = widthScale
        self.time = time
    }
}

public struct TextBox: Hashable, Codable, Sendable {
    public enum Alignment: String, Codable, Sendable {
        case leading, center, trailing
    }

    public enum FontFamily: String, Codable, CaseIterable, Sendable {
        case sans, serif, monospaced
    }

    public var frame: CGRect
    public var text: String
    public var fontSize: Double
    public var color: RGBAColor
    public var alignment: Alignment
    public var fontFamily: FontFamily
    public var isBold: Bool
    public var isItalic: Bool
    /// Drawn as a stamp: its words inside a border or on a tint, the first
    /// line large and any further line (a date) smaller. Nil for an ordinary
    /// text box — every box saved before stamps — which encodes exactly as
    /// it did. An older build ignores the key and shows the words alone.
    public var stamp: StampStyle?
    /// Patches over the page's own words that this box's text replaces
    /// (`TextEdit`). Nil for every ordinary box, which encodes exactly as it
    /// did; an older build shows the words without the patches.
    public var covers: [TextCover]?
    /// A callout's point: where on the page its leader line and arrowhead
    /// aim, in source points (`Callout`). Nil for every other box, which
    /// encodes exactly as it did; an older build shows the words alone.
    public var callout: CGPoint?

    public init(frame: CGRect, text: String, fontSize: Double = 14, color: RGBAColor = .black,
                alignment: Alignment = .leading, fontFamily: FontFamily = .sans,
                isBold: Bool = false, isItalic: Bool = false, stamp: StampStyle? = nil,
                covers: [TextCover]? = nil, callout: CGPoint? = nil) {
        self.frame = frame
        self.text = text
        self.fontSize = fontSize
        self.color = color
        self.alignment = alignment
        self.fontFamily = fontFamily
        self.isBold = isBold
        self.isItalic = isItalic
        self.stamp = stamp
        self.covers = covers
        self.callout = callout
    }

    /// Shared by the native editor and CoreText rendering/export.
    public var postScriptFontName: String {
        switch (fontFamily, isBold, isItalic) {
        case (.sans, false, false): "Helvetica"
        case (.sans, true, false): "Helvetica-Bold"
        case (.sans, false, true): "Helvetica-Oblique"
        case (.sans, true, true): "Helvetica-BoldOblique"
        case (.serif, false, false): "TimesNewRomanPSMT"
        case (.serif, true, false): "TimesNewRomanPS-BoldMT"
        case (.serif, false, true): "TimesNewRomanPS-ItalicMT"
        case (.serif, true, true): "TimesNewRomanPS-BoldItalicMT"
        case (.monospaced, false, false): "Courier"
        case (.monospaced, true, false): "Courier-Bold"
        case (.monospaced, false, true): "Courier-Oblique"
        case (.monospaced, true, true): "Courier-BoldOblique"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case frame, text, fontSize, color, alignment, fontFamily, isBold, isItalic, stamp, covers, callout
    }

    /// Old libraries have no font keys; their Helvetica appearance is retained.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        frame = try values.decode(CGRect.self, forKey: .frame)
        text = try values.decode(String.self, forKey: .text)
        fontSize = try values.decode(Double.self, forKey: .fontSize)
        color = try values.decode(RGBAColor.self, forKey: .color)
        alignment = try values.decode(Alignment.self, forKey: .alignment)
        fontFamily = try values.decodeIfPresent(FontFamily.self, forKey: .fontFamily) ?? .sans
        isBold = try values.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        isItalic = try values.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        // A style a later build adds reads as plain text here rather than
        // failing the whole page.
        stamp = (try? values.decodeIfPresent(StampStyle.self, forKey: .stamp)) ?? nil
        covers = (try? values.decodeIfPresent([TextCover].self, forKey: .covers)) ?? nil
        callout = (try? values.decodeIfPresent(CGPoint.self, forKey: .callout)) ?? nil
    }
}

public struct PlacedImage: Hashable, Codable, Sendable {
    public var assetID: AssetID
    public var frame: CGRect

    public init(assetID: AssetID, frame: CGRect) {
        self.assetID = assetID
        self.frame = frame
    }
}

/// Text recognized on one page. Boxes are normalized to the upright,
/// uncropped source (top-left origin), the same space as page objects, so
/// they stay aligned after crop/rotation and in exported searchable PDFs.
///
/// The OCR engine arrives in milestone M4.
public struct PageRecognition: Hashable, Codable, Sendable {
    public enum Status: String, Codable, Sendable {
        case pending, completed, failed
    }

    public var pageID: PageID
    /// The page revision the text was recognized from; a newer page
    /// revision makes this result stale.
    public var sourceRevision: Int
    public var engineVersion: String
    public var status: Status
    public var languages: [String]
    public var lines: [RecognizedLine]
    /// When someone last corrected these lines by hand; nil for what the
    /// engine read and nobody has touched.
    ///
    /// A corrected result is the person's text, not the engine's, so a newer
    /// engine is no reason to read the page again and throw the corrections
    /// away (`pagesNeedingRecognition` leaves it alone). New paper is: a
    /// result from an older revision is stale whoever wrote it. Optional, so
    /// every result stored before corrections existed decodes as untouched.
    public var correctedAt: Date?

    public init(pageID: PageID, sourceRevision: Int, engineVersion: String, status: Status, languages: [String],
                lines: [RecognizedLine], correctedAt: Date? = nil) {
        self.pageID = pageID
        self.sourceRevision = sourceRevision
        self.engineVersion = engineVersion
        self.status = status
        self.languages = languages
        self.lines = lines
        self.correctedAt = correctedAt
    }

    public var text: String { lines.map(\.text).joined(separator: "\n") }

    /// Whether this is the same result as `other` apart from the revision it
    /// is pinned to. Drawing on a page carries a current result forward to
    /// the new revision without changing a word of it (`bumpRevision`), so a
    /// correction's undo must still recognize it afterwards.
    public func isSameResult(as other: PageRecognition) -> Bool {
        var pinned = other
        pinned.sourceRevision = sourceRevision
        return pinned == self
    }
}

/// One word of a recognised line, with its own place on the page.
///
/// Boxes come from Vision rather than from dividing the line's box by
/// character count: a proportional font makes that drift, and a highlight
/// that drifts lands on the wrong ink.
public struct RecognizedWord: Hashable, Codable, Sendable {
    public var text: String
    public var box: NormalizedRect

    public init(text: String, box: NormalizedRect) {
        self.text = text
        self.box = box
    }
}

public struct RecognizedLine: Hashable, Codable, Sendable {
    public var text: String
    public var box: NormalizedRect
    public var confidence: Double
    /// The line's words, where Vision could place them.
    ///
    /// Empty for every result recognised before this existed — those are still
    /// stored, and a reader treats empty as "fall back to the whole line"
    /// rather than as a failure. Nothing is recomputed behind the user's back.
    ///
    /// It can also hold fewer entries than the line has words: Vision does not
    /// always return a box for a range, and a word without one is dropped
    /// rather than given an invented box.
    public var words: [RecognizedWord]

    public init(text: String, box: NormalizedRect, confidence: Double,
                words: [RecognizedWord] = []) {
        self.text = text
        self.box = box
        self.confidence = confidence
        self.words = words
    }

    // Written by hand so a result stored before `words` existed still decodes.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        box = try container.decode(NormalizedRect.self, forKey: .box)
        confidence = try container.decode(Double.self, forKey: .confidence)
        words = try container.decodeIfPresent([RecognizedWord].self, forKey: .words) ?? []
    }
}

extension PageObject {
    /// Where the mark is drawn on the page, in source points, ink's width
    /// included. Nil for a private comment, which is never drawn.
    public var drawnSourceBounds: CGRect? {
        switch payload {
        case .ink(let stroke):
            guard let first = stroke.points.first else { return nil }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            var widest = stroke.width(at: first)
            for point in stroke.points {
                minX = min(minX, point.x); maxX = max(maxX, point.x)
                minY = min(minY, point.y); maxY = max(maxY, point.y)
                widest = max(widest, stroke.width(at: point))
            }
            guard [minX, maxX, minY, maxY, widest].allSatisfy(\.isFinite) else { return nil }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                .insetBy(dx: -widest / 2, dy: -widest / 2)
        case .text(let box): return Callout.drawnBounds(of: box)
        case .image(let image): return image.frame
        case .comment: return nil
        }
    }

    public var commentText: String? {
        if case .comment(let text, _, _) = payload { return text }
        return nil
    }

    /// Where the comment is pinned, or nil for a comment of the whole page
    /// (and for anything that is not a comment).
    public var commentSpot: CommentSpot? {
        if case .comment(_, let spot, _) = payload { return spot }
        return nil
    }

    /// The comment's replies, oldest first; none for anything else.
    public var commentReplies: [CommentReply] {
        if case .comment(_, _, let replies) = payload { return replies ?? [] }
        return []
    }
}
