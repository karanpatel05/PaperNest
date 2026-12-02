#if os(macOS)
import AppKit
import Foundation
import PaperTackCore
import SwiftUI
import Testing
@testable import PaperTackUI

/// The app lock's covers on the Mac: one over every window while the library
/// is hidden, kept to it, and gone on unlocking. The windows here are never
/// put on screen (they stand in for the app's, which `NSApp` would list), so
/// what being key does to the keyboard is not tested here.
@MainActor @Suite(.serialized) struct AppLockMacTests {
    final class Device: AppLockAuthenticating, @unchecked Sendable {
        func availability() -> AppLockAvailability { .available(.touchID) }
        func authenticate(reason: String) async -> AppLockOutcome { .success }
    }

    private func lockedLock() -> AppLock {
        let defaults = UserDefaults(suiteName: "AppLockMacTests-\(UUID().uuidString)")!
        defaults.set(true, forKey: AppLock.enabledKey)
        return AppLock(defaults: defaults, authenticator: Device())
    }

    /// The app's window list as a test changes it.
    final class Windows { var list: [NSWindow] = [] }

    private func window(_ rect: CGRect) -> NSWindow {
        let window = NSWindow(contentRect: rect, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func everyWindowGetsACoverThatFollowsItAndUnlockingTakesThemAway() {
        let lock = lockedLock()
        let main = window(CGRect(x: 100, y: 100, width: 800, height: 600))
        let sheet = window(CGRect(x: 300, y: 300, width: 400, height: 200))
        let shown = Windows()
        shown.list = [main, sheet]
        let covers = AppLockCovers(lock: lock, windows: { shown.list }, isOnScreen: { _ in true })

        covers.show(true)
        #expect(covers.covered.count == 2)
        for (covered, cover) in covers.covered {
            #expect(cover.frame == covered.frame, "the cover is the window's own size and place")
            #expect(cover.parent === covered, "a child window, so it moves with the window")
            #expect(cover is AppLockCoverWindow && cover.canBecomeKey, "it can take the keyboard")
        }
        #expect(!covers.covered.contains { $0.cover.isVisible }, "nothing was put on this Mac's screen")

        // A window resized while locked: its cover follows.
        main.setFrame(CGRect(x: 50, y: 50, width: 1000, height: 700), display: false)
        covers.sync()
        #expect(covers.covered.first { $0.window === main }?.cover.frame == main.frame)

        // A window that appears while locked (Settings, an alert) is covered;
        // one that goes loses its cover.
        let settings = window(CGRect(x: 0, y: 0, width: 480, height: 500))
        shown.list.append(settings)
        covers.sync()
        #expect(covers.covered.contains { $0.window === settings })
        shown.list.removeAll { $0 === sheet }
        covers.sync()
        #expect(covers.covered.count == 2 && !covers.covered.contains { $0.window === sheet })
        #expect(sheet.childWindows?.isEmpty ?? true)

        covers.show(false)
        #expect(covers.covered.isEmpty)
        #expect((main.childWindows ?? []).isEmpty && (settings.childWindows ?? []).isEmpty)
    }

    @Test func aCoverIsNeverCoveredAndWindowsOffScreenAreLeftAlone() {
        let lock = lockedLock()
        let main = window(CGRect(x: 0, y: 0, width: 600, height: 400))
        let hidden = window(CGRect(x: 0, y: 0, width: 300, height: 200))
        let listed = Windows()
        listed.list = [main, hidden]
        let covers = AppLockCovers(lock: lock, windows: { listed.list }, isOnScreen: { $0 !== hidden })
        covers.show(true)
        // AppKit lists the covers among the app's windows too.
        listed.list += covers.covered.map(\.cover)
        covers.sync()
        covers.sync()
        #expect(covers.covered.count == 1 && covers.covered.first?.window === main)
        covers.show(false)
    }

    /// The lock screen on a cover, and the Mac's Settings section, as drawn.
    @Test func theLockScreenAndTheMacSettingsSection() async throws {
        let lock = lockedLock()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pn-applock-mac")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        func render(_ view: some View, _ size: CGSize, _ name: String) async throws {
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            host.layoutSubtreeIfNeeded()
            let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))
            window.contentView = nil
        }

        try await render(AppLockScreen(lock: lock).modifier(AppTypography()), CGSize(width: 800, height: 560), "locked.png")
        // The library behind the lock in its window: only the backdrop shows.
        try await render(Text(verbatim: "SECRET DOCUMENT").font(.largeTitle).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .appLocked(lock), CGSize(width: 800, height: 560), "backdrop.png")
        let open = AppLock(defaults: UserDefaults(suiteName: "AppLockMacTests-\(UUID().uuidString)")!, authenticator: Device())
        try await render(Form { AppLockSettingsSection(lock: open) }.formStyle(.grouped).modifier(AppTypography()),
                         CGSize(width: 480, height: 260), "settings-off.png")
        await lock.unlock()
        try await render(Form { AppLockSettingsSection(lock: lock) }.formStyle(.grouped).modifier(AppTypography()),
                         CGSize(width: 480, height: 420), "settings-on.png")
        lock.watchTheMac().covers.show(false)
    }
}
#endif
