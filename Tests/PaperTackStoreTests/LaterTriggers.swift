import Foundation

/// The triggers migrations added after the first sync schema (v10), by the
/// version that added them: handwriting's, then sync's for recordings,
/// flashcards and the browser's bookmarks and visits; and those a later
/// migration dropped (flashcards', v32). Tests of older migrations pin a
/// library's triggers ("nothing rebuilt, every trigger stays") and allow
/// exactly these: a migration that adds or drops triggers adds a line here.
enum LaterTriggers {
    static let byVersion: [Int: Set<String>] = [
        17: ["handwriting_ink_inserted", "handwriting_ink_updated", "handwriting_ink_deleted"],
        25: ["sync_recordings_insert", "sync_recordings_update", "sync_recordings_delete", "sync_recordings_asset_insert"],
        28: ["sync_flashcards_insert", "sync_flashcards_update", "sync_flashcards_delete"],
        29: ["sync_web_bookmarks_insert", "sync_web_bookmarks_update", "sync_web_bookmarks_delete",
             "sync_web_visits_insert", "sync_web_visits_update", "sync_web_visits_delete"],
    ]

    static let droppedByVersion: [Int: Set<String>] = [
        32: ["sync_flashcards_insert", "sync_flashcards_update", "sync_flashcards_delete"],
    ]

    /// Those added by the migrations after `version`.
    static func after(_ version: Int) -> Set<String> {
        byVersion.filter { $0.key > version }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
    }

    /// Those dropped by the migrations after `version`: a library from
    /// `version` has them, the latest schema does not.
    static func droppedAfter(_ version: Int) -> Set<String> {
        droppedByVersion.filter { $0.key > version }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
    }
}
