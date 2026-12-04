import Foundation
import SQLite3

public enum StoreError: Error, Equatable, Sendable {
    case database(code: Int32, message: String)
    /// The library was written by a newer app version. It is left untouched
    /// rather than risk damaging data this version does not understand.
    case newerSchema(found: Int, supported: Int)
    case itemNotFound
    case folderNotFound
    case pageNotFound
    /// The bookmark is gone, or its page is: there is nothing to rename.
    case bookmarkNotFound
    case assetMissing(String)
    case assetChecksumMismatch(String)
    case invalidComment
    case invalidOrder
    /// Something was offered for a page that could not be put on one: bytes
    /// the renderer cannot decode as an image, or a frame with no area. Both
    /// are refused at the write, because the alternative is finding out when
    /// someone opens the page and the object is already saved.
    case invalidPlacement
    case notebookPageChanged
    /// Recognition or the page changed while a text-markup picker was open.
    case recognitionChanged
    /// Saved marks or page geometry changed while the markup manager was open.
    case pageObjectsChanged
    /// A recolor was asked for on something that has no ink colour — a placed
    /// image, or a text box, whose colour is not what that picker means.
    /// Refused rather than quietly skipped, so no caller can believe a mark
    /// was recoloured when it was left alone.
    case cannotRecolor
    /// A link to an address PaperTack will not open (`MarkLink.isFollowable`).
    case invalidLinkTarget
    /// A link to a page that is not there to go to: deleted, or in a
    /// document in Recently Deleted.
    case linkTargetMissing
    /// The document is read only on this device (`ReadOnlyItems.swift`): its
    /// name stays as it is until editing is allowed.
    case readOnly
    case io(String)
    /// The disk is full: a write was refused for want of space. Whatever was
    /// being written is left out whole, so nothing names a partial file.
    case noSpace
    /// A migration left dangling references behind; the library is rolled
    /// back to its previous, consistent version.
    case migrationBrokeReferences(String)
}

extension StoreError {
    /// Whether `error` is the disk being full, wherever it came from: this
    /// store's own `.noSpace`, SQLite's `SQLITE_FULL`, POSIX `ENOSPC` or
    /// `EDQUOT`, or Foundation's out-of-space error, directly or as the
    /// underlying error of another. One question every caller asks, so a
    /// full disk is said as one in import, export and backup alike.
    public static func isOutOfSpace(_ error: any Error) -> Bool {
        isOutOfSpace(error, depth: 0)
    }

    private static func isOutOfSpace(_ error: any Error, depth: Int) -> Bool {
        guard depth < 8 else { return false }
        if let store = error as? StoreError {
            switch store {
            case .noSpace: return true
            // Extended result codes are on: compare the primary code.
            case .database(let code, _): return code & 0xff == SQLITE_FULL
            default: return false
            }
        }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) || ns.code == Int(EDQUOT) { return true }
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isOutOfSpace(underlying, depth: depth + 1)
        }
        return false
    }

    /// Whether the volume holding `url` is all but full: for writers that
    /// fail with no reason given (a PDF context, PDFKit's `write(to:)`), the
    /// one way to tell a full disk from another failure. Asked straight after
    /// the failure, before anything written is cleaned up.
    public static func volumeIsNearlyFull(at url: URL) -> Bool {
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe = probe.deletingLastPathComponent()
        }
        guard let free = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        else { return false }
        return free < nearlyFullBytes
    }

    /// Below this much free space a failed write is taken to be for want of
    /// space. A write that ran out stopped at the volume's last free block,
    /// so what is left then is a few blocks at most.
    static let nearlyFullBytes = 16 << 20
}
