import Foundation

/// Ordered schema migrations, tracked in `PRAGMA user_version`. Each runs in
/// its own transaction together with its version bump, so an interrupted
/// migration leaves the previous, consistent version in place.
enum Schema {
    struct Migration {
        let version: Int
        let sql: String
        /// SQLite cannot alter a CHECK constraint, so such a change rebuilds
        /// the table. With foreign keys enforced, `DROP TABLE items` performs
        /// an implicit delete that **cascades into `pages`** and empties the
        /// library — verified, not assumed. These migrations therefore run
        /// with foreign keys disabled and are checked with
        /// `PRAGMA foreign_key_check` before they commit, which is SQLite's
        /// documented procedure for this.
        var rebuildsTables = false
    }

    static var latestVersion: Int { migrations.last!.version }

    static let migrations: [Migration] = [
        Migration(version: 1, sql: """
        CREATE TABLE folders (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            parent_id TEXT REFERENCES folders(id),
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL,
            deleted_at REAL
        );

        CREATE TABLE items (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('document', 'notebook')),
            name TEXT NOT NULL,
            folder_id TEXT REFERENCES folders(id),
            is_favorite INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL,
            deleted_at REAL,
            schema_version INTEGER NOT NULL
        );
        CREATE INDEX items_by_folder ON items(folder_id, deleted_at);

        CREATE TABLE tags (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL UNIQUE COLLATE NOCASE
        );

        CREATE TABLE item_tags (
            item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
            PRIMARY KEY (item_id, tag_id)
        );

        -- Immutable originals. `id` is the SHA-256 of the file's bytes.
        CREATE TABLE assets (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('pdf', 'jpeg', 'png')),
            byte_count INTEGER NOT NULL,
            original_filename TEXT,
            availability TEXT NOT NULL CHECK (availability IN ('local', 'remoteOnly')),
            created_at REAL NOT NULL
        );

        CREATE TABLE pages (
            id TEXT PRIMARY KEY NOT NULL,
            item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            sort_key TEXT NOT NULL,
            source_width REAL NOT NULL CHECK (source_width > 0),
            source_height REAL NOT NULL CHECK (source_height > 0),
            content_kind TEXT NOT NULL CHECK (content_kind IN ('image', 'pdfPage', 'template')),
            asset_id TEXT REFERENCES assets(id),
            pdf_page_index INTEGER,
            template TEXT,
            transform_json TEXT NOT NULL,
            revision INTEGER NOT NULL,
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL,
            CHECK ((content_kind = 'template') = (asset_id IS NULL))
        );
        CREATE INDEX pages_by_item ON pages(item_id, sort_key, id);
        CREATE INDEX pages_by_asset ON pages(asset_id);

        -- Previous transforms, newest last, so edits can be reviewed/reverted
        -- without ever rewriting the original.
        CREATE TABLE page_transform_history (
            page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            revision INTEGER NOT NULL,
            transform_json TEXT NOT NULL,
            recorded_at REAL NOT NULL,
            PRIMARY KEY (page_id, revision)
        );

        -- Ink, text boxes and placed images (editor arrives in M3).
        CREATE TABLE page_objects (
            id TEXT PRIMARY KEY NOT NULL,
            page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            z_key TEXT NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('ink', 'text', 'image')),
            payload_json TEXT NOT NULL,
            modified_at REAL NOT NULL
        );
        CREATE INDEX page_objects_by_page ON page_objects(page_id, z_key, id);

        -- OCR results (engine arrives in M4). Stale when source_revision is
        -- older than the page's revision.
        CREATE TABLE page_recognition (
            page_id TEXT PRIMARY KEY NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            source_revision INTEGER NOT NULL,
            engine_version TEXT NOT NULL,
            status TEXT NOT NULL CHECK (status IN ('pending', 'completed', 'failed')),
            result_json TEXT NOT NULL
        );

        -- Derived full-text index; rebuildable from the tables above.
        CREATE VIRTUAL TABLE search_index USING fts5(
            item_id UNINDEXED,
            page_id UNINDEXED,
            field UNINDEXED,
            content,
            tokenize = 'unicode61 remove_diacritics 2'
        );
        """),
        // v2: deleted pages are kept (and keep their originals referenced)
        // until the next launch, so an in-session undo can always restore
        // them. Later this column also feeds sync tombstones.
        Migration(version: 2, sql: """
        ALTER TABLE pages ADD COLUMN deleted_at REAL;
        CREATE INDEX pages_live ON pages(item_id, deleted_at, sort_key, id);
        """),
        // v3: a rescanned/replaced page's previous content, kept (with its
        // original referenced) until the next launch so undo can restore it.
        Migration(version: 3, sql: """
        CREATE TABLE page_content_history (
            page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            revision INTEGER NOT NULL,
            source_width REAL NOT NULL,
            source_height REAL NOT NULL,
            content_kind TEXT NOT NULL CHECK (content_kind IN ('image', 'pdfPage', 'template')),
            asset_id TEXT REFERENCES assets(id),
            pdf_page_index INTEGER,
            template TEXT,
            transform_json TEXT NOT NULL,
            replaced_at REAL NOT NULL,
            PRIMARY KEY (page_id, revision)
        );
        CREATE INDEX page_content_history_by_asset ON page_content_history(asset_id);
        """),
        Migration(version: 4, sql: """
        ALTER TABLE items ADD COLUMN color_label TEXT
            CHECK (color_label IN ('red', 'orange', 'yellow', 'green', 'blue', 'purple', 'gray'));
        """),
        // F2a: a library item can be a file rather than a sequence of pages.
        // Both CHECK constraints have to be widened, which means rebuilding
        // the two tables; see `Migration.rebuildsTables`.
        Migration(version: 5, sql: """
        CREATE TABLE items_v5 (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('document', 'notebook', 'file')),
            name TEXT NOT NULL,
            folder_id TEXT REFERENCES folders(id),
            is_favorite INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL,
            deleted_at REAL,
            schema_version INTEGER NOT NULL,
            color_label TEXT CHECK (color_label IN ('red', 'orange', 'yellow', 'green', 'blue', 'purple', 'gray'))
        );
        INSERT INTO items_v5 (id, kind, name, folder_id, is_favorite, created_at, modified_at, deleted_at, schema_version, color_label)
            SELECT id, kind, name, folder_id, is_favorite, created_at, modified_at, deleted_at, schema_version, color_label FROM items;
        DROP TABLE items;
        ALTER TABLE items_v5 RENAME TO items;
        CREATE INDEX items_by_folder ON items(folder_id, deleted_at);

        CREATE TABLE assets_v5 (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('pdf', 'jpeg', 'png', 'file')),
            byte_count INTEGER NOT NULL,
            original_filename TEXT,
            availability TEXT NOT NULL CHECK (availability IN ('local', 'remoteOnly')),
            created_at REAL NOT NULL
        );
        INSERT INTO assets_v5 (id, kind, byte_count, original_filename, availability, created_at)
            SELECT id, kind, byte_count, original_filename, availability, created_at FROM assets;
        DROP TABLE assets;
        ALTER TABLE assets_v5 RENAME TO assets;

        -- One row per file item: the bytes it holds, and what they are.
        CREATE TABLE file_items (
            item_id TEXT PRIMARY KEY NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            asset_id TEXT NOT NULL REFERENCES assets(id),
            uti TEXT NOT NULL,
            original_filename TEXT NOT NULL,
            byte_count INTEGER NOT NULL
        );
        CREATE INDEX file_items_by_asset ON file_items(asset_id);
        """, rebuildsTables: true),
        // F2c: photos from the system library are HEIC. Verified against
        // ImageIO before being offered, so this is a format we can actually
        // read, not one we hope to.
        Migration(version: 6, sql: """
        CREATE TABLE assets_v6 (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('pdf', 'jpeg', 'png', 'heic', 'file')),
            byte_count INTEGER NOT NULL,
            original_filename TEXT,
            availability TEXT NOT NULL CHECK (availability IN ('local', 'remoteOnly')),
            created_at REAL NOT NULL
        );
        INSERT INTO assets_v6 (id, kind, byte_count, original_filename, availability, created_at)
            SELECT id, kind, byte_count, original_filename, availability, created_at FROM assets;
        DROP TABLE assets;
        ALTER TABLE assets_v6 RENAME TO assets;
        """, rebuildsTables: true),
        // Page-level comments share page object lifetime and composition.
        Migration(version: 7, sql: """
        CREATE TABLE page_objects_v7 (
            id TEXT PRIMARY KEY NOT NULL,
            page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            z_key TEXT NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('ink', 'text', 'image', 'comment')),
            payload_json TEXT NOT NULL,
            modified_at REAL NOT NULL
        );
        INSERT INTO page_objects_v7 SELECT id, page_id, z_key, kind, payload_json, modified_at FROM page_objects;
        DROP TABLE page_objects;
        ALTER TABLE page_objects_v7 RENAME TO page_objects;
        CREATE INDEX page_objects_by_page ON page_objects(page_id, z_key, id);
        """, rebuildsTables: true),
        // WebP, the same way HEIC arrived in v6 and for the same reason: the
        // format was checked against ImageIO before being offered. The answer
        // was narrower this time — it reads WebP and cannot write it — so this
        // widens what may be *stored*, and nothing anywhere produces one.
        Migration(version: 8, sql: """
        CREATE TABLE assets_v8 (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('pdf', 'jpeg', 'png', 'heic', 'webp', 'file')),
            byte_count INTEGER NOT NULL,
            original_filename TEXT,
            availability TEXT NOT NULL CHECK (availability IN ('local', 'remoteOnly')),
            created_at REAL NOT NULL
        );
        INSERT INTO assets_v8 (id, kind, byte_count, original_filename, availability, created_at)
            SELECT id, kind, byte_count, original_filename, availability, created_at FROM assets;
        DROP TABLE assets;
        ALTER TABLE assets_v8 RENAME TO assets;
        """, rebuildsTables: true),
        // Row 23: ink a person drew once, kept so it can be placed again.
        // A picture of a signature, not a cryptographic one — the strokes are
        // ordinary ink and nothing here attests to anything.
        Migration(version: 9, sql: """
        CREATE TABLE signatures (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            strokes_json TEXT NOT NULL,
            created_at REAL NOT NULL
        );
        CREATE INDEX signatures_by_created ON signatures(created_at, id);
        """),
        // M2: what iCloud sync remembers, and the triggers that queue every
        // change in the transaction that made it. See `SyncSchema`.
        Migration(version: 10, sql: SyncSchema.sql),
        // The reader's bookmarks: one per page, gone with the page. A new
        // table and nothing rebuilt, so every sync trigger v10 made is left
        // exactly where it was. Not synced — see `Bookmarks.swift`.
        Migration(version: 11, sql: """
        CREATE TABLE bookmarks (
            id TEXT PRIMARY KEY NOT NULL,
            page_id TEXT NOT NULL UNIQUE REFERENCES pages(id) ON DELETE CASCADE,
            name TEXT NOT NULL,
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL
        );
        """),
        // Pages someone saved to start other pages from (`SavedTemplates.swift`).
        // A new table and nothing rebuilt, so v10's sync triggers stay where
        // they were; like bookmarks, templates are not synced. A template
        // keeps originals alive: its background through `asset_id`, and its
        // placed pictures inside `objects_json`, which every check of whether
        // an asset is still used reads too.
        Migration(version: 12, sql: """
        CREATE TABLE saved_templates (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            source_width REAL NOT NULL,
            source_height REAL NOT NULL,
            content_kind TEXT NOT NULL CHECK (content_kind IN ('image', 'pdfPage', 'template')),
            asset_id TEXT REFERENCES assets(id),
            pdf_page_index INTEGER,
            template TEXT,
            transform_json TEXT NOT NULL,
            objects_json TEXT NOT NULL,
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL
        );
        """),
        // Details someone reviewed and kept, read off one page of a document
        // (`DocumentDetails.swift`): a receipt's, a card's or an invoice's.
        // One per document, gone with it or with the page they were read
        // from. A new table, nothing rebuilt, not synced. Not indexed: the
        // page's own text already makes them findable.
        Migration(version: 13, sql: """
        CREATE TABLE document_details (
            item_id TEXT PRIMARY KEY NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            page_revision INTEGER NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('receipt', 'businessCard', 'invoice')),
            details_json TEXT NOT NULL,
            modified_at REAL NOT NULL
        );
        """),
        // Stamps someone made and kept to place again (`SavedStamps.swift`):
        // words, style and colour only, so nothing here keeps an original
        // alive. A new table, nothing rebuilt, not synced, not indexed.
        Migration(version: 14, sql: """
        CREATE TABLE saved_stamps (
            id TEXT PRIMARY KEY NOT NULL,
            design_json TEXT NOT NULL,
            created_at REAL NOT NULL
        );
        """),
        // Images someone kept to place again as stamps (`SavedStamps.swift`).
        // **A picture stamp keeps its original alive**, as a template does:
        // `asset_id` counts in every check of whether an asset is still used
        // (`isAssetKeptAside`), or the launch sweep would delete the row's
        // asset — and trip this foreign key partway. One per image. A new
        // table, nothing rebuilt, not synced.
        Migration(version: 15, sql: """
        CREATE TABLE saved_picture_stamps (
            id TEXT PRIMARY KEY NOT NULL,
            asset_id TEXT NOT NULL UNIQUE REFERENCES assets(id),
            pixel_width REAL NOT NULL,
            pixel_height REAL NOT NULL,
            created_at REAL NOT NULL
        );
        """),
        // A presenter's private note on a page (`SpeakerNotes.swift`): one
        // per page, gone with the page. Written by the person, not read off
        // the page, so it is never exported, indexed or rendered. A new
        // table, nothing rebuilt, not synced.
        Migration(version: 16, sql: """
        CREATE TABLE speaker_notes (
            page_id TEXT PRIMARY KEY NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            text TEXT NOT NULL,
            modified_at REAL NOT NULL
        );
        """),
        // Handwriting read off a page's ink (`HandwritingSearch.swift`).
        // Derived, like OCR: read on each device, not synced, kept in the
        // backup with the rest of the database.
        //
        // `page_ink_generation` counts every change to a page's ink rows, and
        // a reading records the count it was made at; it is current only
        // while they match. The count is kept by triggers on `page_objects`,
        // so every path that writes ink — an edit, undo, sync, a restore, a
        // purge — moves it, and the same triggers take the page's handwriting
        // out of the search index at once, so words that may no longer be
        // there never answer a search. A text box or an image is not ink and
        // leaves both alone.
        Migration(version: 17, sql: """
        CREATE TABLE handwriting_recognition (
            page_id TEXT PRIMARY KEY NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            ink_generation INTEGER NOT NULL,
            engine_version TEXT NOT NULL,
            result_json TEXT NOT NULL,
            recognized_at REAL NOT NULL
        );
        CREATE TABLE page_ink_generation (
            page_id TEXT PRIMARY KEY NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
            generation INTEGER NOT NULL
        );
        CREATE TRIGGER handwriting_ink_inserted AFTER INSERT ON page_objects WHEN NEW.kind = 'ink' BEGIN
            INSERT INTO page_ink_generation (page_id, generation) VALUES (NEW.page_id, 1)
                ON CONFLICT(page_id) DO UPDATE SET generation = generation + 1;
            DELETE FROM search_index WHERE page_id = NEW.page_id AND field = 'ink';
        END;
        CREATE TRIGGER handwriting_ink_updated AFTER UPDATE ON page_objects WHEN NEW.kind = 'ink' OR OLD.kind = 'ink' BEGIN
            INSERT INTO page_ink_generation (page_id, generation) VALUES (NEW.page_id, 1)
                ON CONFLICT(page_id) DO UPDATE SET generation = generation + 1;
            DELETE FROM search_index WHERE page_id = NEW.page_id AND field = 'ink';
            INSERT INTO page_ink_generation (page_id, generation)
                SELECT OLD.page_id, 1 WHERE OLD.page_id != NEW.page_id
                ON CONFLICT(page_id) DO UPDATE SET generation = generation + 1;
            DELETE FROM search_index WHERE page_id = OLD.page_id AND field = 'ink';
        END;
        CREATE TRIGGER handwriting_ink_deleted AFTER DELETE ON page_objects WHEN OLD.kind = 'ink' BEGIN
            INSERT INTO page_ink_generation (page_id, generation)
                SELECT OLD.page_id, 1 WHERE EXISTS (SELECT 1 FROM pages WHERE id = OLD.page_id)
                ON CONFLICT(page_id) DO UPDATE SET generation = generation + 1;
            DELETE FROM search_index WHERE page_id = OLD.page_id AND field = 'ink';
        END;
        """),
        // Where a mark leads when its badge is tapped (`MarkLinks.swift`): a
        // page of any document, or a web address. On the mark's own row, so
        // moving, resizing, copying, undoing and syncing a mark carry it. A
        // column added, nothing rebuilt, so v10's sync triggers and v17's
        // handwriting triggers stay exactly where they were. Null for every
        // mark that was there before.
        Migration(version: 18, sql: """
        ALTER TABLE page_objects ADD COLUMN link_json TEXT;
        """),
        // Whether a PDF page's own sticky notes were taken in as PaperTack's
        // notes when the file was imported (`Page.pdfNotesTakenIn`): its
        // comments then stand for them, and the PDF's copies are not drawn
        // or exported. Synced as a page field of its own; the sync triggers
        // are left exactly as they are (v10 is built from today's
        // `SyncSchema`), and the column is set only as a page is created.
        // 0 for every page before this, which keeps drawing its PDF's notes.
        Migration(version: 19, sql: """
        ALTER TABLE pages ADD COLUMN pdf_notes_taken_in INTEGER NOT NULL DEFAULT 0;
        """),
        // What a saved signature is for (`SavedSignature.kind`): a signature
        // or initials. One column added, nothing rebuilt: the signatures'
        // sync triggers fire on any change to a row, so they carry it as
        // they are. 'signature' for every row saved before.
        Migration(version: 20, sql: """
        ALTER TABLE signatures ADD COLUMN kind TEXT NOT NULL DEFAULT 'signature';
        """),
        // Where an audio or video file item was left (`PlaybackPositions.swift`),
        // so it opens there again. A new table and nothing rebuilt, so v10's
        // sync triggers stay where they were; like bookmarks, not synced. The
        // row goes with its item when the item is deleted for good. WITHOUT
        // ROWID: keyed by the item itself, it needs no index of its own, so
        // the library's indexes are exactly what they were.
        Migration(version: 21, sql: """
        CREATE TABLE playback_positions (
            item_id TEXT PRIMARY KEY NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            seconds REAL NOT NULL,
            modified_at REAL NOT NULL
        ) WITHOUT ROWID;
        """),
        // What was said in an audio or video file item (`Transcripts.swift`),
        // recognised on the device and corrected by hand: one per item, its
        // lines as JSON. A new table and nothing rebuilt, so v10's sync
        // triggers stay where they were; not synced, like bookmarks. Gone with
        // its item when the item is deleted for good. WITHOUT ROWID, so the
        // library's indexes are exactly what they were.
        Migration(version: 22, sql: """
        CREATE TABLE transcripts (
            item_id TEXT PRIMARY KEY NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            locale TEXT NOT NULL,
            lines_json TEXT NOT NULL,
            edited INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL
        ) WITHOUT ROWID;
        """),
        // The page a document or notebook was last read at
        // (`ReadingPositions.swift`), so it opens there again. A new table and
        // nothing rebuilt, so v10's sync triggers stay where they were; not
        // synced, like playback positions. Gone with its item when the item is
        // deleted for good; a page id that no longer names one of the item's
        // pages is ignored when read. WITHOUT ROWID, so the library's indexes
        // are exactly what they were.
        Migration(version: 23, sql: """
        CREATE TABLE reading_positions (
            item_id TEXT PRIMARY KEY NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            page_id TEXT NOT NULL,
            modified_at REAL NOT NULL
        ) WITHOUT ROWID;
        """),
        // Audio recorded in a notebook or document (`Recordings.swift`): the
        // recording's audio is an ordinary content-addressed asset, kept as
        // long as a recording names it (`assetsKeptAside`). A new table and
        // nothing rebuilt, so v10's sync triggers stay where they were; not
        // synced yet. Gone with its item when the item is deleted for good.
        // WITHOUT ROWID and keyed by the item first, so an item's recordings
        // are found without an index of their own: the library's indexes are
        // exactly what they were.
        Migration(version: 24, sql: """
        CREATE TABLE recordings (
            item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            id TEXT NOT NULL,
            asset_id TEXT NOT NULL REFERENCES assets(id),
            name TEXT NOT NULL,
            duration REAL NOT NULL CHECK (duration >= 0),
            created_at REAL NOT NULL,
            PRIMARY KEY (item_id, id)
        ) WITHOUT ROWID;
        """),
        // Recordings join sync (`SyncSchema.recordingTriggerSQL`): their own
        // record type, the item their parent, the audio uploaded as an
        // original. Triggers, and the recordings already kept queued if sync
        // is on; no table is rebuilt.
        Migration(version: 25, sql: SyncSchema.recordingTriggerSQL + SyncSchema.queueRecordingsKeptBeforeSyncSQL),
        // A document's description as a PDF carries it (`DocumentInfoStore`):
        // title, author, subject and keywords (one line, comma-separated),
        // nil where not set. Columns added, nothing rebuilt, so every trigger
        // stays; `sync_items_update` fires on any change to the row, so they
        // sync as the item's fields.
        Migration(version: 26, sql: """
        ALTER TABLE items ADD COLUMN info_title TEXT;
        ALTER TABLE items ADD COLUMN info_author TEXT;
        ALTER TABLE items ADD COLUMN info_subject TEXT;
        ALTER TABLE items ADD COLUMN info_keywords TEXT;
        """),
        // History (flashcards were removed in v32): flashcards made for a
        // notebook or document (`FlashcardStore`, gone): the
        // words on each side, and where the card stands in spaced repetition,
        // its review time kept apart from when its words changed. A new table
        // keyed by the item first, WITHOUT ROWID, so the library's indexes and
        // triggers are exactly what they were. Gone with its item. Synced
        // since v28.
        Migration(version: 27, sql: """
        CREATE TABLE flashcards (
            item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            id TEXT NOT NULL,
            front TEXT NOT NULL,
            back TEXT NOT NULL,
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL,
            due_at REAL,
            interval_days REAL NOT NULL DEFAULT 0,
            ease REAL NOT NULL DEFAULT 2.5,
            reviews INTEGER NOT NULL DEFAULT 0,
            lapses INTEGER NOT NULL DEFAULT 0,
            reviewed_at REAL,
            PRIMARY KEY (item_id, id)
        ) WITHOUT ROWID;
        """),
        // History (dropped in v32): flashcards join sync
        // (`SyncSchema.flashcardTriggerSQL`): their own
        // record type, the item their parent. Triggers, and the cards already
        // kept queued if sync is on; no table is rebuilt.
        Migration(version: 28, sql: SyncSchema.flashcardTriggerSQL + SyncSchema.queueFlashcardsKeptBeforeSyncSQL),
        // The web browser's bookmarks and History (`BrowserStore`), library
        // data so they sync with iCloud (owner, 2026-12-02: "Sync them
        // through iCloud"). Each row its own record, with no parent; ids are
        // random, never derived from the address (a record's name is not
        // encrypted). Several bookmarks of one address can meet after a sync;
        // the store keeps one (`syncSettleBrowser`), so nothing makes the
        // address unique. New tables, WITHOUT ROWID, and their triggers; no
        // index (at most a thousand visits and a few hundred bookmarks), so
        // the library's indexes are exactly what they were.
        Migration(version: 29, sql: """
        CREATE TABLE web_bookmarks (
            id TEXT PRIMARY KEY NOT NULL,
            url TEXT NOT NULL,
            title TEXT NOT NULL,
            created_at REAL NOT NULL,
            modified_at REAL NOT NULL
        ) WITHOUT ROWID;
        CREATE TABLE web_visits (
            id TEXT PRIMARY KEY NOT NULL,
            url TEXT NOT NULL,
            title TEXT NOT NULL,
            visited_at REAL NOT NULL
        ) WITHOUT ROWID;
        """ + SyncSchema.browserTriggerSQL),
        // History (dropped in v32): a picture on a flashcard (`FlashcardStore`,
        // gone): an image original,
        // written durably before the row names it, and the side it shows on
        // ('front' or 'back'), both nil for a card of words alone. Columns
        // added, nothing rebuilt, so every trigger stays and v28's update
        // trigger syncs a picture's change with the card. `assetsKeptAside`
        // keeps a card's picture from the sweep.
        Migration(version: 30, sql: """
        ALTER TABLE flashcards ADD COLUMN picture_asset_id TEXT REFERENCES assets(id);
        ALTER TABLE flashcards ADD COLUMN picture_side TEXT;
        """),
        // Documents and notebooks left read only (`ReadOnlyItems.swift`), so
        // they open read only again: a row is the whole fact. A new table and
        // nothing rebuilt, so every trigger stays; not synced, like reading
        // positions: how this device shows a document, not a change to it.
        // Gone with its item when the item is deleted for good. WITHOUT
        // ROWID, so the library's indexes are exactly what they were.
        Migration(version: 31, sql: """
        CREATE TABLE read_only_items (
            item_id TEXT PRIMARY KEY NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            modified_at REAL NOT NULL
        ) WITHOUT ROWID;
        """),
        // Flashcards removed (owner, 2026-12-04: "remove flashcards
        // completely"). Their sync triggers (v28) and the table with its
        // picture columns (v27, v30) go, and so does anything queued for,
        // confirmed by or held back from iCloud for a card. A card's picture
        // is an ordinary original that nothing names now, so the launch sweep
        // takes it. No other table refers to `flashcards`: nothing is rebuilt,
        // and every other trigger and index stays. v27–v30 stay as they were,
        // because a library made before them still runs them first.
        Migration(version: 32, sql: """
        DROP TRIGGER IF EXISTS sync_flashcards_insert;
        DROP TRIGGER IF EXISTS sync_flashcards_update;
        DROP TRIGGER IF EXISTS sync_flashcards_delete;
        DROP TABLE IF EXISTS flashcards;
        DELETE FROM sync_outbox WHERE record_type = 'flashcard';
        DELETE FROM sync_records WHERE record_type = 'flashcard';
        DELETE FROM sync_deferred WHERE record_type = 'flashcard';
        """),
    ]
}
