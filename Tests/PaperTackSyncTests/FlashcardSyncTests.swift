import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore
@testable import PaperTackSync

/// Flashcards sync: a card made on one device reaches the others and a
/// deletion follows it; words edited on one device and studied on another
/// keep both; two sittings at once keep the later one whole; a deck made
/// before sync was on is uploaded; a notebook deleted for good elsewhere
/// comes back with its cards when restored. Each ends by comparing libraries.
@MainActor
@Suite struct FlashcardSyncTests {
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

    @Test func aCardReachesTheOtherDeviceAndADeletionFollows() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let notebook = try await pad.makeNotebook("Biology")
        let card = try await pad.store.addFlashcard(front: "Mitochondria", back: "The cell's power plant", to: notebook.id)
        try await pad.store.reviewFlashcard(card.id, of: notebook.id, grade: .good)
        await sync(pad, mac)
        let arrived = try #require(try await mac.store.flashcards(of: notebook.id).first)
        #expect(arrived.id == card.id && arrived.front == "Mitochondria" && arrived.back == "The cell's power plant")
        #expect(arrived.schedule.reviews == 1 && arrived.schedule.intervalDays == 2, "its study came with it")
        try await expectSame(pad, mac)

        try await mac.store.deleteFlashcard(card.id, of: notebook.id)
        await sync(mac, pad)
        #expect(try await pad.store.flashcards(of: notebook.id).isEmpty)
        try await expectSame(pad, mac)
    }

    /// Words edited on the iPad while the Mac studies the card: both stand.
    @Test func wordsEditedHereAndStudiedThereBothStand() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let notebook = try await pad.makeNotebook("Biology")
        let card = try await pad.store.addFlashcard(front: "Osmosis", back: "Water", to: notebook.id)
        await sync(pad, mac)

        try await pad.store.updateFlashcard(card.id, of: notebook.id, front: "Osmosis", back: "Water through a membrane")
        try await mac.store.reviewFlashcard(card.id, of: notebook.id, grade: .easy)
        await sync(pad, mac)
        for device in [pad, mac] {
            let merged = try #require(try await device.store.flashcards(of: notebook.id).first)
            #expect(merged.back == "Water through a membrane", "\(device.name) lost the edit")
            #expect(merged.schedule.reviews == 1 && merged.schedule.intervalDays == 4, "\(device.name) lost the study")
        }
        try await expectSame(pad, mac)
    }

    /// The same card studied on two devices at once: the later sitting wins,
    /// whole, never one's gap with the other's ease.
    @Test func twoSittingsAtOnceKeepTheLaterWhole() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let notebook = try await pad.makeNotebook("Biology")
        let card = try await pad.store.addFlashcard(front: "Ribosome", back: "Makes proteins", to: notebook.id)
        try await pad.store.reviewFlashcard(card.id, of: notebook.id, grade: .good)
        await sync(pad, mac)

        let padSitting = try await pad.store.reviewFlashcard(card.id, of: notebook.id, grade: .again)
        try await Task.sleep(for: .milliseconds(20))
        let macSitting = try await mac.store.reviewFlashcard(card.id, of: notebook.id, grade: .easy)
        #expect(padSitting.schedule != macSitting.schedule)
        await sync(pad, mac)
        for device in [pad, mac] {
            let merged = try #require(try await device.store.flashcards(of: notebook.id).first)
            #expect(merged.schedule == macSitting.schedule, "\(device.name): \(merged.schedule)")
        }
        try await expectSame(pad, mac)
    }

    @Test func aDeckMadeBeforeSyncWasOnIsUploaded() async throws {
        let cloud = FakeCloud()
        let pad = try TestDevice("iPad", cloud: cloud)
        await pad.sync.start()
        let notebook = try await pad.makeNotebook("Biology")
        _ = try await pad.store.addFlashcard(front: "Q1", back: "A1", to: notebook.id)
        _ = try await pad.store.addFlashcard(front: "Q2", back: "A2", to: notebook.id)
        #expect(try await pad.store.testOutboxCount() == 0, "nothing queued while sync is off")
        try await pad.sync.setEnabled(true)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        await sync(pad, mac)
        #expect(try await mac.store.flashcards(of: notebook.id).map(\.front) == ["Q1", "Q2"])
        try await expectSame(pad, mac)
    }

    @Test func aNotebookDeletedForGoodElsewhereComesBackWithItsCards() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let notebook = try await pad.makeNotebook("Biology")
        _ = try await pad.store.addFlashcard(front: "Kept", back: "Through it all", to: notebook.id)
        await sync(pad, mac)

        // The Mac is away while the iPad bins the notebook and empties the bin.
        try await pad.store.moveToRecentlyDeleted([notebook.id])
        try await pad.store.deletePermanently([notebook.id])
        await pad.syncNow()
        await mac.syncNow()
        #expect(try await mac.store.items(in: .recentlyDeleted).map(\.id) == [notebook.id])
        #expect(try await mac.store.flashcards(of: notebook.id).count == 1, "binned whole, cards and all")

        try await mac.store.restore([notebook.id])
        await sync(mac, pad)
        #expect(try await pad.store.flashcards(of: notebook.id).map(\.front) == ["Kept"])
        try await expectSame(pad, mac)
    }
}
