import Foundation

/// The triggers migrations added after the first sync schema (v10), by the
/// version that added them: handwriting's, then sync's for recordings and
/// flashcards. Tests of older migrations pin a library's triggers ("nothing
/// rebuilt, every trigger stays") and allow exactly these: a migration that
/// adds triggers adds a line here.
enum LaterTriggers {
    static let byVersion: [Int: Set<String>] = [
        17: ["handwriting_ink_inserted", "handwriting_ink_updated", "handwriting_ink_deleted"],
        25: ["sync_recordings_insert", "sync_recordings_update", "sync_recordings_delete", "sync_recordings_asset_insert"],
        28: ["sync_flashcards_insert", "sync_flashcards_update", "sync_flashcards_delete"],
    ]

    /// Those added by the migrations after `version`.
    static func after(_ version: Int) -> Set<String> {
        byVersion.filter { $0.key > version }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
    }
}
