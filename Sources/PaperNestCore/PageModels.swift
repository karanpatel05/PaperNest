import CoreGraphics
import Foundation

/// One page of a document or notebook.
///
/// Coordinate convention (see docs/ARCHITECTURE.md, "Page coordinates"):
/// `sourceSize` is the upright, uncropped content in points (1/72 in) with a
/// top-left origin. Ink, text and OCR boxes are stored in that *content
/// space*, so `transform` (crop, then rotation) moves them with the page.
public struct Page: Identifiable, Hashable, Codable, Sendable {
    public var id: PageID
    public var itemID: ItemID
    /// Fractional-index key; pages sort by `(sortKey, id)`. See `SortKey`.
    public var sortKey: String
    public var sourceSize: CGSize
    public var content: PageContent
    public var transform: PageTransform
    /// Incremented on every committed change to this page. Derived caches
    /// (thumbnails, OCR) record the revision they were built from.
    public var revision: Int
    public var createdAt: Date
    public var modifiedAt: Date
    /// Whether the sticky notes this page's PDF carries were taken in as
    /// PaperNest's own notes when it was imported (`PDFNote`). They are then
    /// the page's comments, and the PDF's own copies are not drawn on screen
    /// or carried into an export, so no note shows twice. False for every
    /// page before this existed, which keeps showing the PDF's notes as the
    /// file draws them.
    public var pdfNotesTakenIn: Bool

    public init(
        id: PageID = .make(),
        itemID: ItemID,
        sortKey: String,
        sourceSize: CGSize,
        content: PageContent,
        transform: PageTransform = .identity,
        revision: Int = 1,
        createdAt: Date,
        modifiedAt: Date,
        pdfNotesTakenIn: Bool = false
    ) {
        self.id = id
        self.itemID = itemID
        self.sortKey = sortKey
        self.sourceSize = sourceSize
        self.content = content
        self.transform = transform
        self.revision = revision
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.pdfNotesTakenIn = pdfNotesTakenIn
    }

    private enum CodingKeys: String, CodingKey {
        case id, itemID, sortKey, sourceSize, content, transform, revision, createdAt, modifiedAt, pdfNotesTakenIn
    }

    // Written by hand so a page encoded before `pdfNotesTakenIn` still decodes.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(PageID.self, forKey: .id)
        itemID = try values.decode(ItemID.self, forKey: .itemID)
        sortKey = try values.decode(String.self, forKey: .sortKey)
        sourceSize = try values.decode(CGSize.self, forKey: .sourceSize)
        content = try values.decode(PageContent.self, forKey: .content)
        transform = try values.decode(PageTransform.self, forKey: .transform)
        revision = try values.decode(Int.self, forKey: .revision)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        modifiedAt = try values.decode(Date.self, forKey: .modifiedAt)
        pdfNotesTakenIn = try values.decodeIfPresent(Bool.self, forKey: .pdfNotesTakenIn) ?? false
    }

    public var geometry: PageGeometry {
        PageGeometry(sourceSize: sourceSize, crop: transform.crop, rotation: transform.rotation)
    }
}

public enum PageContent: Hashable, Codable, Sendable {
    /// A raster scan or photo stored as an immutable asset.
    case image(AssetID)
    /// One page of an imported PDF, kept as vector content.
    case pdfPage(AssetID, index: Int)
    /// A notebook page drawn from a template.
    case template(PageTemplate)

    public var assetID: AssetID? {
        switch self {
        case .image(let id), .pdfPage(let id, _): id
        case .template: nil
        }
    }
}

/// The paper a notebook page is drawn on. Stored by its raw value: an older
/// build reads a paper it does not know as `.blank`, and sync refuses a page
/// whose paper it does not understand rather than writing it back as blank.
/// Where each line goes is `PageTemplateLayout`.
public enum PageTemplate: String, Codable, Sendable, CaseIterable {
    case blank, lined, grid
    case dotted, cornell, checklist, meeting, planner, form
    // Since 2026-12-01. The raw values are stored and synced: never rename.
    case margin, dashedGrid, engineering, isometric, music
    case daily, monthly, projectPlan, storyboard

    /// How the paper pickers group papers.
    public enum Group: String, CaseIterable, Sendable {
        /// Surfaces to write and draw on.
        case paper
        /// Pages laid out for organising: notes, lists, plans, calendars.
        case planning
        /// Pages for music and pictures.
        case creative
    }

    public var group: Group {
        switch self {
        case .blank, .lined, .margin, .grid, .dashedGrid, .engineering, .dotted, .isometric: .paper
        case .cornell, .checklist, .meeting, .form, .daily, .planner, .monthly, .projectPlan: .planning
        case .music, .storyboard: .creative
        }
    }

    /// Every paper, group by group, as the pickers and the Insert panel show them.
    public static var pickerOrder: [PageTemplate] { Group.allCases.flatMap(papers(in:)) }

    /// The papers of `group`, in the order the pickers show them.
    public static func papers(in group: Group) -> [PageTemplate] {
        let order: [PageTemplate] = [.blank, .lined, .margin, .grid, .dashedGrid, .engineering, .dotted, .isometric,
                                     .cornell, .checklist, .meeting, .form, .daily, .planner, .monthly, .projectPlan,
                                     .music, .storyboard]
        return order.filter { $0.group == group }
    }
}

/// Non-destructive edits applied over the original. The original asset is
/// never rewritten; "revert" means restoring `.identity`.
public struct PageTransform: Hashable, Codable, Sendable {
    public var crop: NormalizedRect
    public var rotation: QuarterTurns
    public var filter: PageFilter
    /// -1...1, 0 = unchanged.
    public var brightness: Double
    /// 0.25...4, 1 = unchanged.
    public var contrast: Double

    public init(
        crop: NormalizedRect = .full,
        rotation: QuarterTurns = .none,
        filter: PageFilter = .original,
        brightness: Double = 0,
        contrast: Double = 1
    ) {
        self.crop = crop
        self.rotation = rotation
        self.filter = filter
        self.brightness = min(max(brightness, -1), 1)
        self.contrast = min(max(contrast, 0.25), 4)
    }

    public static let identity = PageTransform()

    /// True when pixels must be processed (not just positioned) to render.
    public var needsPixelProcessing: Bool {
        filter != .original || brightness != 0 || contrast != 1
    }
}

public enum PageFilter: String, Codable, Sendable, CaseIterable {
    case original
    case grayscale
    case blackAndWhite
}

/// Clockwise quarter turns.
public enum QuarterTurns: Int, Codable, Sendable, CaseIterable {
    case none = 0, clockwise90 = 1, half = 2, clockwise270 = 3

    public var degrees: Int { rawValue * 90 }
    public var swapsAxes: Bool { rawValue % 2 == 1 }

    public func rotatedClockwise() -> QuarterTurns { QuarterTurns(rawValue: (rawValue + 1) % 4)! }
    public func rotatedCounterclockwise() -> QuarterTurns { QuarterTurns(rawValue: (rawValue + 3) % 4)! }

    /// Maps a clockwise angle in degrees (as found in PDF `/Rotate`) to quarter turns.
    public init(normalizingDegrees degrees: Int) {
        let d = ((degrees % 360) + 360) % 360
        self = QuarterTurns(rawValue: (d + 45) / 90 % 4)!
    }
}

/// A rectangle in unit coordinates (0...1) with a top-left origin.
public struct NormalizedRect: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    /// Smallest crop accepted, as a fraction of the source side, so a crop
    /// can never produce a zero-size page.
    public static let minimumSide = 0.02

    public init(x: Double, y: Double, width: Double, height: Double) {
        let minSide = Self.minimumSide
        let cx = min(max(x, 0), 1 - minSide)
        let cy = min(max(y, 0), 1 - minSide)
        self.x = cx
        self.y = cy
        self.width = min(max(width, minSide), 1 - cx)
        self.height = min(max(height, minSide), 1 - cy)
    }

    /// Keeps the rectangle exactly as given. A line of recognized text is
    /// often thinner than the minimum crop side, and OCR boxes are not crops:
    /// inflating them would misplace a text layer or a highlight.
    public static func exact(x: Double, y: Double, width: Double, height: Double) -> NormalizedRect {
        var rect = NormalizedRect(x: 0, y: 0, width: 1, height: 1)
        rect.x = x
        rect.y = y
        rect.width = width
        rect.height = height
        return rect
    }

    public static let full = NormalizedRect(x: 0, y: 0, width: 1, height: 1)

    /// Equal within floating-point rounding, so a crop that maps back to
    /// where it started isn't recorded as an edit.
    public func isApproximately(_ other: NormalizedRect, tolerance: Double = 1e-6) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }

    public func denormalized(in size: CGSize) -> CGRect {
        CGRect(x: x * size.width, y: y * size.height, width: width * size.width, height: height * size.height)
    }
}

public enum AssetKind: String, Codable, Sendable {
    case pdf, jpeg, png
    /// Verified against ImageIO on this platform before being offered: it
    /// encodes, decodes and keeps dpi. See the TEST_MATRIX row for F2c.
    case heic
    /// Verified the same way, and the answer was narrower: ImageIO lists
    /// `org.webmproject.webp` among the types it *reads* and nothing among
    /// the types it *writes*. So a WebP can be imported and rendered, and one
    /// can never be produced — converting *to* WebP needs a third-party
    /// encoder. A multi-frame (animated) file decodes to its first frame;
    /// that is not animation support.
    case webp
    /// Bytes we keep but do not interpret. The real name and type live on the
    /// item, because one asset can be shared by items that name it
    /// differently.
    case file

    /// Whether the renderer can decode this as an image and draw it.
    ///
    /// Exhaustive on purpose, so a new kind has to decide rather than inherit
    /// an answer. `pdf` is drawable, but as a page's own content through Core
    /// Graphics rather than as a picture placed on one; `file` is whatever
    /// someone imported and may be anything at all.
    public var isDrawableImage: Bool {
        switch self {
        case .jpeg, .png, .heic, .webp: true
        case .pdf, .file: false
        }
    }

    public var fileExtension: String {
        switch self {
        case .pdf: "pdf"
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        case .webp: "webp"
        case .file: "bin"
        }
    }
}

/// What a `file` item holds. The bytes are immutable and shared by hash; the
/// name shown in the library is the item's, not this one.
public struct FilePayload: Hashable, Codable, Sendable {
    public var assetID: AssetID
    public var uti: String
    public var originalFilename: String
    public var byteCount: Int64

    public init(assetID: AssetID, uti: String, originalFilename: String, byteCount: Int64) {
        self.assetID = assetID
        self.uti = uti
        self.originalFilename = originalFilename
        self.byteCount = byteCount
    }
}

public enum AssetAvailability: String, Codable, Sendable {
    /// Bytes are on this device.
    case local
    /// Metadata is known (e.g. from sync) but bytes are not downloaded yet.
    /// Such pages must never be presented as available offline.
    case remoteOnly
}

/// Metadata for an immutable original stored in the asset store.
public struct AssetRecord: Hashable, Codable, Sendable {
    public var id: AssetID
    public var kind: AssetKind
    public var byteCount: Int64
    public var originalFilename: String?
    public var availability: AssetAvailability
    public var createdAt: Date

    public init(
        id: AssetID,
        kind: AssetKind,
        byteCount: Int64,
        originalFilename: String?,
        availability: AssetAvailability = .local,
        createdAt: Date
    ) {
        self.id = id
        self.kind = kind
        self.byteCount = byteCount
        self.originalFilename = originalFilename
        self.availability = availability
        self.createdAt = createdAt
    }
}
