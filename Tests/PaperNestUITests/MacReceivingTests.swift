#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import PaperNestUI

/// Files sent to PaperNest on the Mac (Finder's Open With, the Dock icon,
/// `open -a`): what the app delegate hands over is taken by one library
/// window, or a window is opened to take it; and the Mac offers itself for
/// the same kinds of file as iPhone and iPad. The system's delivery itself
/// was measured with `open -a` on the dev app (TEST_MATRIX "Receiving files
/// on the Mac"), not here.
@MainActor @Suite(.serialized) struct MacReceivingTests {
    private func reset() -> (Int, (() -> Void)?) {
        _ = MacFileHandOver.take()
        return (MacFileHandOver.windows, MacFileHandOver.openWindow)
    }

    private func restore(_ saved: (Int, (() -> Void)?)) {
        MacFileHandOver.windows = saved.0
        MacFileHandOver.openWindow = saved.1
        _ = MacFileHandOver.take()
    }

    @Test func withNoWindowOpenOneIsOpenedAndTakesTheFiles() {
        let saved = reset()
        defer { restore(saved) }
        MacFileHandOver.windows = 0
        var opened = 0
        MacFileHandOver.openWindow = { opened += 1 }
        let file = URL(fileURLWithPath: "/tmp/Sent note.txt")
        MacFileHandOver.receive([file, URL(string: "https://example.com/page")!])
        #expect(opened == 1, "no window was opened for the files")
        #expect(MacFileHandOver.take() == [file], "a web address was taken as a file, or the file was lost")
        #expect(MacFileHandOver.take().isEmpty, "taken twice")
    }

    @Test func withAWindowOpenItIsToldAndNoNewWindowIsOpened() async {
        let saved = reset()
        defer { restore(saved) }
        MacFileHandOver.windows = 1
        var opened = 0
        MacFileHandOver.openWindow = { opened += 1 }
        final class Count: @unchecked Sendable {
            private let lock = NSLock()
            private var n = 0
            var value: Int { lock.withLock { n } }
            func add() { lock.withLock { n += 1 } }
        }
        let told = Count()
        let token = NotificationCenter.default.addObserver(forName: MacFileHandOver.arrived, object: nil, queue: nil) { _ in
            told.add()
        }
        defer { NotificationCenter.default.removeObserver(token) }
        MacFileHandOver.receive([URL(fileURLWithPath: "/tmp/A.pdf"), URL(fileURLWithPath: "/tmp/B.pdf")])
        #expect(told.value == 1 && opened == 0)
        #expect(MacFileHandOver.take().map(\.lastPathComponent) == ["A.pdf", "B.pdf"])
    }

    @Test func nothingButWebAddressesChangesNothing() {
        let saved = reset()
        defer { restore(saved) }
        MacFileHandOver.windows = 0
        var opened = 0
        MacFileHandOver.openWindow = { opened += 1 }
        MacFileHandOver.receive([URL(string: "https://example.com")!])
        #expect(opened == 0 && MacFileHandOver.take().isEmpty)
    }

    /// The Mac offers PaperNest for the kinds iPhone and iPad do, as an
    /// alternative (never the default), in the Xcode target's Info.plist and
    /// in the one the dev build script writes.
    @Test func theMacOffersItselfForTheSameFilesAsIOS() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func types(_ plist: String) throws -> (role: String?, rank: String?, kinds: [String]) {
            let data = try Data(contentsOf: root.appendingPathComponent(plist))
            let dictionary = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let entries = try #require(dictionary["CFBundleDocumentTypes"] as? [[String: Any]], "\(plist) declares no document types")
            let entry = try #require(entries.first)
            return (entry["CFBundleTypeRole"] as? String, entry["LSHandlerRank"] as? String,
                    entry["LSItemContentTypes"] as? [String] ?? [])
        }
        let mac = try types("Apps/Mac/Info.plist")
        let iOS = try types("Apps/iOS/Info.plist")
        #expect(mac.role == "Viewer" && mac.rank == "Alternate")
        #expect(mac.kinds == iOS.kinds, "the Mac's list differs from iOS's")
        #expect(mac.kinds.contains("public.data") && mac.kinds.contains("com.adobe.pdf"))
        let script = try String(contentsOf: root.appendingPathComponent("scripts/build-mac-app.sh"), encoding: .utf8)
        #expect(script.contains("<key>CFBundleDocumentTypes</key>") && script.contains("<string>Alternate</string>"))
        for kind in mac.kinds {
            #expect(script.contains("<string>\(kind)</string>"), "the dev app does not offer itself for \(kind)")
        }
    }
}
#endif
