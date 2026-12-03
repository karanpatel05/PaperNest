import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore
@testable import PaperTackSync

/// The browser's bookmarks and History sync (schema v29): a bookmark reaches
/// the other device and its rename and removal follow; one page bookmarked on
/// two devices at once ends as one bookmark; a rename there outlives a removal
/// here; visits reach the other device and Clear History empties both; two
/// histories together keep the same newest visits on both; and the page and
/// its title travel encrypted. Each ends by comparing libraries.
@MainActor
@Suite struct BrowserSyncTests {
    private func url(_ path: String) -> URL { URL(string: "https://example.com\(path)")! }

    private func sync(_ devices: TestDevice..., rounds: Int = 3) async {
        for _ in 0..<rounds {
            for device in devices { await device.syncNow() }
        }
    }

    private func expectSame(_ a: TestDevice, _ b: TestDevice, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let first = try await a.dump()
        #expect(!first.isEmpty, sourceLocation: sourceLocation)
        #expect(try await b.dump() == first, "\(b.name) differs from \(a.name)", sourceLocation: sourceLocation)
    }

    @Test func aBookmarkReachesTheOtherDeviceAndItsRenameAndRemovalFollow() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let bookmark = try #require(try await pad.store.addWebBookmark(url("/report"), title: "Harbour Report"))
        await sync(pad, mac)
        #expect(try await mac.store.webBookmarks().map(\.id) == [bookmark.id])
        try await expectSame(pad, mac)

        try await mac.store.renameWebBookmark(bookmark.id, to: "The harbour")
        await sync(mac, pad)
        #expect(try await pad.store.webBookmarks().map(\.title) == ["The harbour"])
        try await expectSame(pad, mac)

        try await pad.store.removeWebBookmark(bookmark.id)
        await sync(pad, mac)
        #expect(try await mac.store.webBookmarks().isEmpty)
    }

    /// The same page kept on both devices before either synced: one
    /// bookmark, the same on both, named as the later of the two.
    @Test func onePageBookmarkedOnTwoDevicesEndsAsOneBookmark() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        _ = try await pad.store.addWebBookmark(url("/report"), title: "Harbour Report")
        try await Task.sleep(for: .milliseconds(20))
        _ = try await mac.store.addWebBookmark(url("/report"), title: "Harbour report, the Mac's")
        await sync(pad, mac, rounds: 4)
        let onPad = try await pad.store.webBookmarks(), onMac = try await mac.store.webBookmarks()
        #expect(onPad.count == 1 && onMac.count == 1, "pad \(onPad.map(\.title)), mac \(onMac.map(\.title))")
        #expect(onPad.first?.id == onMac.first?.id, "the two devices kept different bookmarks")
        #expect(onPad.first?.title == "Harbour report, the Mac's", "not named as the later: \(String(describing: onPad.first?.title))")
        try await expectSame(pad, mac)
        #expect(cloud.recordCount(of: .webBookmark) == 1, "the other copy was left in iCloud")
    }

    /// Renamed on one device while the other removed it: whichever reaches
    /// iCloud last decides, as for every record, and both devices agree. A
    /// removal sent after the rename removes it; a rename sent after the
    /// removal brings it back, renamed.
    @Test func aRenameAndARemovalEndTheSameOnBothDevices() async throws {
        for removalLast in [true, false] {
            let cloud = FakeCloud()
            let pad = try await TestDevice.syncing("iPad", cloud: cloud)
            let mac = try await TestDevice.syncing("Mac", cloud: cloud)
            let bookmark = try #require(try await pad.store.addWebBookmark(url("/report"), title: "Harbour Report"))
            await sync(pad, mac)
            try await pad.store.removeWebBookmark(bookmark.id)
            try await mac.store.renameWebBookmark(bookmark.id, to: "Keep this")
            if removalLast { await sync(mac, pad) } else { await sync(pad, mac) }
            let expected = removalLast ? [String]() : ["Keep this"]
            for device in [pad, mac] {
                #expect(try await device.store.webBookmarks().map(\.title) == expected, "\(device.name), removal last: \(removalLast)")
            }
            #expect(try await pad.dump() == mac.dump(), "the devices differ, removal last: \(removalLast)")
        }
    }

    @Test func visitsReachTheOtherDeviceAndClearHistoryEmptiesBoth() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        try await pad.store.recordWebVisit(url("/a"), title: "A")
        try await pad.store.recordWebVisit(url("/b"), title: "B")
        await sync(pad, mac)
        try await mac.store.recordWebVisit(url("/c"), title: "C")
        await sync(mac, pad)
        #expect(try await pad.store.webVisits().map(\.title) == ["C", "B", "A"])
        try await expectSame(pad, mac)

        try await mac.store.clearWebVisits()
        await sync(mac, pad)
        #expect(try await pad.store.webVisits().isEmpty, "Clear History did not reach the other device")
        #expect(cloud.recordCount(of: .webVisit) == 0)
    }

    /// Each device past half the limit: together they keep the newest
    /// `visitLimit`, the same ones on both, and iCloud holds no more.
    @Test func twoHistoriesTogetherKeepTheSameNewestVisits() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let each = BrowserStore.visitLimit * 3 / 5
        for index in 0..<each { try await pad.store.recordWebVisit(url("/pad/\(index)"), title: "pad \(index)") }
        for index in 0..<each { try await mac.store.recordWebVisit(url("/mac/\(index)"), title: "mac \(index)") }
        await sync(pad, mac, rounds: 8)
        let onPad = try await pad.store.webVisits(), onMac = try await mac.store.webVisits()
        #expect(onPad.count == BrowserStore.visitLimit && onMac.count == BrowserStore.visitLimit, "pad \(onPad.count), mac \(onMac.count)")
        #expect(onPad.map(\.id) == onMac.map(\.id), "the devices kept different visits")
        #expect(onPad.first?.title == "mac \(each - 1)" && onPad.last?.title == "pad \(2 * each - BrowserStore.visitLimit)")
        #expect(cloud.recordCount(of: .webVisit) == BrowserStore.visitLimit, "trimmed visits stayed in iCloud")
        try await expectSame(pad, mac)
    }

    @Test func aBookmarkMadeBeforeSyncWasOnIsUploaded() async throws {
        let cloud = FakeCloud()
        let pad = try TestDevice("iPad", cloud: cloud)
        await pad.sync.start()
        _ = try await pad.store.addWebBookmark(url("/early"), title: "Early")
        try await pad.store.recordWebVisit(url("/early"), title: "Early")
        try await pad.sync.setEnabled(true)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        await sync(pad, mac)
        #expect(try await mac.store.webBookmarks().map(\.title) == ["Early"])
        #expect(try await mac.store.webVisits().map(\.title) == ["Early"])
        try await expectSame(pad, mac)
    }
}

/// The two records on the way to CloudKit, and how they merge.
@Suite struct BrowserRecordTests {
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserRecords-\(UUID())")

    @Test func bothRecordsTravelWithThePageAndTitleEncrypted() throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let bookmark = SyncRecord(key: SyncRecordKey(.webBookmark, "b"), fields: [
            "pageURL": .string("https://es.wikipedia.org/wiki/Faro_de_H%C3%A9rcules"), "pageTitle": .string("Torre de Hércules"),
            "createdAt": .double(816273913.25), "modifiedAt": .double(816273914.5), SyncRecord.layoutVersionField: .int(1),
        ])
        let visit = SyncRecord(key: SyncRecordKey(.webVisit, "v"), fields: [
            "pageURL": .string("https://example.com/a"), "pageTitle": .string("A"), "visitedAt": .double(816273915),
            SyncRecord.layoutVersionField: .int(1),
        ])
        for (record, type) in [(bookmark, "WebBookmark"), (visit, "WebVisit")] {
            let ck = try CloudRecordMapper.cloudRecord(for: record, systemFields: nil, temporaryDirectory: scratch)
            #expect(ck.recordType == type)
            for field in ["pageURL", "pageTitle"] {
                #expect(ck[field] == nil && ck.encryptedValues[field] as String? == record.string(field), "\(type) \(field)")
            }
            #expect(CloudRecordMapper.incoming(from: ck)?.record == record, "\(type) changed on the way")
        }
    }

    @Test func aBookmarkTakesTheLaterNameAndAVisitTheLaterVisit() {
        let base: SyncFields = ["pageURL": .string("https://example.com/a"), "pageTitle": .string("A"),
                                "createdAt": .double(10), "modifiedAt": .double(10)]
        var here = base, there = base
        here["pageTitle"] = .string("Here"); here["modifiedAt"] = .double(30)
        there["pageTitle"] = .string("There"); there["modifiedAt"] = .double(20); there["createdAt"] = .double(5)
        let merged = SyncMerge.resolve(.webBookmark, base: base, local: here, incoming: there).merged
        #expect(merged["pageTitle"] == .string("Here") && merged["modifiedAt"] == .double(30) && merged["createdAt"] == .double(5))

        let early: SyncFields = ["pageURL": .string("https://example.com/a"), "pageTitle": .string("Early"), "visitedAt": .double(10)]
        let late: SyncFields = ["pageURL": .string("https://example.com/a"), "pageTitle": .string("Late"), "visitedAt": .double(20)]
        #expect(SyncMerge.resolve(.webVisit, base: early, local: late, incoming: early).merged == late)
        #expect(SyncMerge.resolve(.webVisit, base: early, local: early, incoming: late).merged == late)
    }
}
