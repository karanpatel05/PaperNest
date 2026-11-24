import Foundation
import PaperNestCore

extension LibraryStore {
    /// Queues `key` to be sent, but only while sync is on and not applying a
    /// remote change — the same condition the sync triggers check. For a
    /// change to something the triggers do not watch, such as whether a
    /// page's PDF notes were taken in (`Page.pdfNotesTakenIn`).
    func syncEnqueueIfOn(_ key: SyncRecordKey, parent: String?) throws {
        let active = try db.query("SELECT enabled = 1 AND applying_remote = 0 FROM sync_control") { $0.bool(0) }.first ?? false
        guard active else { return }
        try syncEnqueue(key, change: "save", parent: parent)
    }
}
