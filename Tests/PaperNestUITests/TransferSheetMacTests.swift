#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
import PaperNestCore
import PaperNestStore
@testable import PaperNestUI

/// Wi-Fi transfer's window on the Mac: open, the transfer runs and answers
/// (real HTTP, on the loopback), and the window shows its address and code,
/// and a QR code that reads as the two together; closed, the transfer stops. The window's clicks are not driven here.
@MainActor @Suite(.serialized) struct TransferSheetMacTests {
    private func answer(_ url: URL) async -> Int? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        guard let (_, response) = try? await URLSession(configuration: configuration).data(from: url) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }

    @Test func theTransferRunsWhileItsWindowIsOpenAndStopsWhenItCloses() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TransferSheet-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let model = LibraryModel(session: session)
        let server = TransferServer(library: model, loopbackOnly: true)
        #expect(server.state == .stopped)

        let host = NSHostingView(rootView: TransferSheet(library: model, server: server).environment(session))
        let size = CGSize(width: 520, height: 560)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        #expect(await waitFor(timeout: .seconds(10)) { if case .running = server.state { true } else { false } },
                "opening the window did not start the transfer: \(server.state)")
        guard case .running(let port) = server.state else { return }
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/"))
        #expect(await answer(url) == 200, "the open transfer did not answer")
        #expect(server.shownAddress == "http://127.0.0.1:\(port)")
        let link = try #require(server.link, "a running transfer has no link for its QR code")
        #expect(link == "http://127.0.0.1:\(port)/#\(server.code)")

        // For a look: the window as drawn.
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        if let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: picture)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pn-transfer-mac")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? picture.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("window.png"))
            // The window's QR code, read as a camera would read it.
            let read = picture.cgImage.map(QRCodeTests.read) ?? []
            #expect(read == [link], "the window's QR code read as \(read)")
        }

        window.contentView = nil
        #expect(await waitFor(timeout: .seconds(10)) { server.state == .stopped }, "closing the window left the transfer running")
        #expect(await answer(url) == nil, "the closed transfer still answered")
    }
}
#endif
