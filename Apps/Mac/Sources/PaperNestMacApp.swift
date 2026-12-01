import AppKit
import PaperNestCore
import PaperNestUI
import SwiftUI

/// Native macOS app. Built by the Xcode project (project.yml) for release,
/// and by `scripts/build-mac-app.sh` with Command Line Tools for development.
@main
struct PaperNestMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session = LibrarySession()
    /// Settings → Privacy. Read before the first frame, so a locked library
    /// never shows, even for a moment. Driven by AppKit's notices, not the
    /// scene phase (`AppLockMac.swift`).
    @State private var appLock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup(Brand.displayName, id: MacFileHandOver.libraryWindowID) {
            RootView(session: session)
                .frame(minWidth: 760, minHeight: 520)
                .appLocked(appLock)
        }
        // No new window for a file sent from Finder: the app delegate hands
        // it to one already open (`MacFileHandOver`).
        .handlesExternalEvents(matching: [])
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await session.appBecameActive() } }
        }
        .commands {
            PaperNestCommands(isLocked: appLock.hidesLibrary)
        }

        // The web browser, a window of its own (owner, 2026-12-01: "separate
        // window no pop up"); one for the app, brought forward when asked
        // again. No window for a file sent from Finder, as for the library.
        Window(WebBrowserScene.title, id: WebBrowserScene.id) {
            WebBrowserScene.window(session: session)
                .appLocked(appLock)
        }
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 900, height: 780)

        // PaperNest > Settings… (⌘,)
        Settings {
            SettingsView(session: session)
                .appLocked(appLock)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (`swift run`); harmless
        // inside an app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            sender.reply(toApplicationShouldTerminate: await PaperNestPendingEdits.finishAll())
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Finder's Open With, a file dropped on the Dock icon, `open -a`: the
    /// files go to a library window already open, into the Inbox
    /// (`MacFileHandOver`), rather than each opening a window of its own.
    func application(_ application: NSApplication, open urls: [URL]) {
        MacFileHandOver.receive(urls)
    }
}
