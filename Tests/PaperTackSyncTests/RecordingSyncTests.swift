import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore
@testable import PaperTackSync

/// Recordings sync: a recording made on one device reaches the others with
/// its audio, a deletion follows it, a library recorded in before sync was on
/// is uploaded whole, audio downloaded only when opened waits in iCloud with
/// its document saying so, and a document deleted for good elsewhere comes
/// back with its recordings when restored. Most end by comparing libraries.
@MainActor
@Suite struct RecordingSyncTests {
    private func sync(_ devices: TestDevice..., rounds: Int = 3) async {
        for _ in 0..<rounds {
            for device in devices { await device.syncNow() }
        }
    }

    private func expectSame(_ devices: TestDevice..., sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let first = try await devices[0].dump()
        #expect(!first.isEmpty, sourceLocation: sourceLocation)
        for device in devices.dropFirst() {
            #expect(try await device.dump() == first, "\(device.name) differs from \(devices[0].name)", sourceLocation: sourceLocation)
        }
    }

    private let began = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func aRecordingReachesTheOtherDeviceWithItsAudio() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let notebook = try await pad.makeNotebook("Lecture")
        let audio = Data("AAC-synthetic-lecture".utf8)
        let recording = try await pad.store.addRecording(audio, duration: 754.5, named: "Recording 1", startedAt: began,
                                                         to: notebook.id)
        await sync(pad, mac)

        let arrived = try await mac.store.recordings(of: notebook.id)
        #expect(arrived.map(\.id) == [recording.id])
        let copy = try #require(arrived.first)
        #expect(copy.name == "Recording 1" && copy.duration == 754.5 && copy.createdAt == began)
        #expect(try await mac.store.assetData(recording.assetID).0 == audio, "the audio came with it")
        try await expectSame(pad, mac)

        // Deleted on the Mac: gone from the iPad.
        try await mac.store.deleteRecording(recording.id, of: notebook.id)
        await sync(mac, pad)
        #expect(try await pad.store.recordings(of: notebook.id).isEmpty)
        try await expectSame(pad, mac)
    }

    /// With files downloaded only when opened, a recording arrives listed but
    /// its audio stays in iCloud, and the document says so until it is opened.
    @Test func aRecordingMadeElsewhereWaitsInICloudUntilItsDocumentIsOpened() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let phone = try await TestDevice.syncing("iPhone", cloud: cloud)
        await phone.sync.setDownloadsOnDemand(true)
        let notebook = try await pad.makeNotebook("Lecture")
        await sync(pad, phone)
        #expect(phone.sync.cloudOnlyItems.isEmpty, "a blank notebook has nothing in iCloud only")

        let audio = Data("AAC-on-demand".utf8)
        let recording = try await pad.store.addRecording(audio, duration: 4, named: "Recording 1", startedAt: began,
                                                         to: notebook.id)
        await sync(pad, phone)
        #expect(try await phone.store.recordings(of: notebook.id).map(\.id) == [recording.id])
        let listed = try #require(try await phone.store.recordings(of: notebook.id).first)
        #expect(try await phone.store.audioIsOnlyInICloud(listed), "Play says so rather than failing")
        #expect(phone.sync.cloudOnlyItems == [notebook.id], "the audio is only in iCloud")

        #expect(await phone.sync.download(notebook.id))
        #expect(try await phone.store.assetData(recording.assetID).0 == audio)
        #expect(try await !phone.store.audioIsOnlyInICloud(listed))
        #expect(phone.sync.cloudOnlyItems.isEmpty)
    }

    @Test func aRecordingIsHeldBackUntilItsAudioIsInICloud() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let notebook = try await pad.makeNotebook("Lecture")
        // Offline, so a sync the device starts by itself cannot upload the
        // audio before the first look (one full run saw it already gone).
        cloud.isOnline = false
        let recording = try await pad.store.addRecording(Data("AAC-held".utf8), duration: 3, named: "Recording 1",
                                                         startedAt: began, to: notebook.id)
        await pad.syncNow()
        #expect(try await pad.store.syncAssetBlocksSending(recording.assetID), "its audio is waiting to go up")
        cloud.isOnline = true
        await pad.syncNow()
        #expect(try await !pad.store.syncAssetBlocksSending(recording.assetID))
        #expect(pad.sync.counts.pendingChanges == 0)
    }

    @Test func recordingsMadeBeforeSyncWasOnAreUploaded() async throws {
        let cloud = FakeCloud()
        let pad = try TestDevice("iPad", cloud: cloud)
        await pad.sync.start()
        let notebook = try await pad.makeNotebook("Lecture")
        _ = try await pad.store.addRecording(Data("AAC-before".utf8), duration: 9, named: "Recording 1", startedAt: began,
                                             to: notebook.id)
        #expect(try await pad.store.testOutboxCount() == 0, "nothing queued while sync is off")
        try await pad.sync.setEnabled(true)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        await sync(pad, mac)
        #expect(try await mac.store.recordings(of: notebook.id).map(\.name) == ["Recording 1"])
        try await expectSame(pad, mac)
    }

    @Test func aDocumentDeletedForGoodElsewhereComesBackWithItsRecordings() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let notebook = try await pad.makeNotebook("Lecture")
        let audio = Data("AAC-kept".utf8)
        _ = try await pad.store.addRecording(audio, duration: 5, named: "Recording 1", startedAt: began, to: notebook.id)
        await sync(pad, mac)

        // The Mac is away while the iPad bins the notebook and empties the bin.
        try await pad.store.moveToRecentlyDeleted([notebook.id])
        try await pad.store.deletePermanently([notebook.id])
        await pad.syncNow()
        await mac.syncNow()
        #expect(try await mac.store.items(in: .recentlyDeleted).map(\.id) == [notebook.id])
        #expect(try await mac.store.recordings(of: notebook.id).count == 1, "binned whole, recordings and all")

        // Restoring it sends it back, recording included.
        try await mac.store.restore([notebook.id])
        await sync(mac, pad)
        let back = try await pad.store.recordings(of: notebook.id)
        #expect(back.map(\.name) == ["Recording 1"])
        #expect(try await pad.store.assetData(try #require(back.first).assetID).0 == audio)
        try await expectSame(pad, mac)
    }
}
