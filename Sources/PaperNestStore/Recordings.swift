import Foundation
import PaperNestCore

/// Audio recorded in a notebook or document (schema v24).
public struct Recording: Identifiable, Hashable, Sendable {
    public typealias ID = Identifier<Recording>

    public var id: ID
    public var itemID: ItemID
    /// The audio: an ordinary content-addressed original (`.file`, AAC in M4A).
    public var assetID: AssetID
    public var name: String
    /// Seconds.
    public var duration: Double
    /// When the recording began.
    public var createdAt: Date

    public init(id: ID, itemID: ItemID, assetID: AssetID, name: String, duration: Double, createdAt: Date) {
        self.id = id
        self.itemID = itemID
        self.assetID = assetID
        self.name = name
        self.duration = duration
        self.createdAt = createdAt
    }
}

/// A notebook's or document's recordings.
///
/// The audio is written durably as an asset before any row names it, like
/// every other original, and stays for as long as a recording names it
/// (`assetsKeptAside`). Deleting a recording, or its item for good, lets the
/// file go with the rows.
///
/// **Synced** (schema v25): a recording is a record of its item and its audio
/// goes up with the other originals first (`docs/ARCHITECTURE.md`, "Sync").
/// On another device it is listed at once and its audio downloads with the
/// document (`audioIsOnlyInICloud` until then). **Recording is not editing a
/// page:** the item's dates do not move.
extension LibraryStore {
    /// The item's recordings, oldest first.
    public func recordings(of itemID: ItemID) throws -> [Recording] {
        try db.query("""
            SELECT id, asset_id, name, duration, created_at FROM recordings
            WHERE item_id = ? ORDER BY created_at, id
            """, [.text(itemID.rawValue)]) {
            Recording(id: Recording.ID(rawValue: $0.text(0)), itemID: itemID, assetID: AssetID(sha256: $0.text(1)),
                      name: $0.text(2), duration: $0.double(3), createdAt: $0.date(4))
        }
    }

    /// Keeps `audio` (an M4A file's bytes) as a new recording of the item. A
    /// document or notebook in the library only. `startedAt` is when the
    /// recording began, which ties it to the ink written while it ran; it
    /// defaults to now.
    public func addRecording(_ audio: Data, duration: Double, named name: String, startedAt: Date? = nil,
                             to itemID: ItemID) throws -> Recording {
        guard let item = try item(itemID), !item.isDeleted, item.kind != .file else { throw StoreError.itemNotFound }
        let staged = try assets.store(audio, kind: .file, originalFilename: "\(name).m4a")
        let recording = Recording(id: .make(), itemID: itemID, assetID: staged.id, name: name,
                                  duration: duration.isFinite ? max(0, duration) : 0, createdAt: startedAt ?? now())
        try db.transaction {
            // Checked again inside the write: the item may have gone meanwhile.
            guard let item = try self.item(itemID), !item.isDeleted else { throw StoreError.itemNotFound }
            try insertAssetRows([staged], at: recording.createdAt)
            try db.run("""
                INSERT INTO recordings (item_id, id, asset_id, name, duration, created_at) VALUES (?, ?, ?, ?, ?, ?)
                """, [.text(itemID.rawValue), .text(recording.id.rawValue), .text(staged.id.sha256),
                      .text(recording.name), .double(recording.duration), .date(recording.createdAt)])
        }
        return recording
    }

    /// Deletes the recording for good, and its audio unless something else
    /// still uses the same bytes.
    public func deleteRecording(_ id: Recording.ID, of itemID: ItemID) throws {
        let orphaned = try db.transaction { () -> [(AssetID, AssetKind)] in
            let removed = try db.run("DELETE FROM recordings WHERE item_id = ? AND id = ?",
                                     [.text(itemID.rawValue), .text(id.rawValue)])
            guard removed > 0 else { throw StoreError.itemNotFound }
            return try deleteUnreferencedAssetRows()
        }
        // Files go only after the rows are gone; a crash here leaves an
        // orphan file that the launch sweep removes.
        for (asset, kind) in orphaned { try? assets.remove(asset, kind: kind) }
    }

    /// Where the recording's audio is on disk, to play.
    public func audioURL(of recording: Recording) throws -> URL {
        try originalURL(for: recording.assetID)
    }

    /// Whether the recording was made on another device and its audio has not
    /// downloaded here yet.
    public func audioIsOnlyInICloud(_ recording: Recording) throws -> Bool {
        try assetRecord(recording.assetID)?.availability == .remoteOnly
    }

    /// The audio every recording names: never swept.
    func assetsKeptByRecordings() throws -> Set<AssetID> {
        Set(try db.query("SELECT asset_id FROM recordings") { AssetID(sha256: $0.text(0)) })
    }
}
