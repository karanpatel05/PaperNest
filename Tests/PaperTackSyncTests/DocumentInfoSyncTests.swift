import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore
@testable import PaperTackSync

/// A document's description syncs as four fields of its item: set on one
/// device it is on the other, cleared it is cleared, and a title set on one
/// device while the author is set on another keeps both. Each ends by
/// comparing the libraries.
@MainActor
@Suite struct DocumentInfoSyncTests {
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

    @Test func setOnOneDeviceItIsOnTheOtherAndClearedItIsCleared() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let notebook = try await pad.makeNotebook("Lease")
        let info = DocumentInfo(title: "Bail 2026 — été", author: "Ana", subject: "Lease", keywords: ["lease", "été"])
        try await pad.store.setDocumentInfo(info, of: notebook.id)
        await sync(pad, mac)
        #expect(try await mac.store.documentInfo(of: notebook.id) == info)
        try await expectSame(pad, mac)

        try await mac.store.setDocumentInfo(DocumentInfo(), of: notebook.id)
        await sync(mac, pad)
        #expect(try await pad.store.documentInfo(of: notebook.id).isEmpty)
        try await expectSame(pad, mac)
    }

    @Test func aTitleSetHereAndAnAuthorSetThereBothStand() async throws {
        let cloud = FakeCloud()
        let pad = try await TestDevice.syncing("iPad", cloud: cloud)
        let mac = try await TestDevice.syncing("Mac", cloud: cloud)
        let notebook = try await pad.makeNotebook("Lease")
        await sync(pad, mac)

        try await pad.store.setDocumentInfo(DocumentInfo(title: "Bail"), of: notebook.id)
        try await mac.store.setDocumentInfo(DocumentInfo(author: "Ana"), of: notebook.id)
        await sync(pad, mac)
        let both = DocumentInfo(title: "Bail", author: "Ana")
        #expect(try await pad.store.documentInfo(of: notebook.id) == both)
        #expect(try await mac.store.documentInfo(of: notebook.id) == both)
        try await expectSame(pad, mac)
    }
}
