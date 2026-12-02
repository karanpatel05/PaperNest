#if os(macOS)
import AppKit
import PaperTackCore
import SwiftUI

extension View {
    /// Hides the library behind the app lock on the Mac. Put it on the root
    /// of every scene (the library windows and Settings). Two layers: a
    /// backdrop drawn with the window's own content, so even the first frame
    /// after launch shows nothing; and a cover window over every window the
    /// app has — sheets, alerts, panels and Settings included — which takes
    /// the clicks and the keyboard (`AppLockCovers`).
    public func appLocked(_ lock: AppLock) -> some View {
        modifier(AppLockModifier(lock: lock))
    }
}

private struct AppLockModifier: ViewModifier {
    let lock: AppLock

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(lock.hidesLibrary)
            .overlay {
                if lock.hidesLibrary { AppLockScreen(lock: lock, isBackdrop: true) }
            }
            .onChange(of: lock.hidesLibrary, initial: true) { _, hidden in
                lock.watchTheMac().covers.show(hidden)
            }
            .environment(lock)
    }
}

extension AppLock {
    /// Starts listening to the Mac once; the first window to appear does it.
    @discardableResult
    func watchTheMac() -> AppLockMacSupport {
        if let macSupport { return macSupport }
        let support = AppLockMacSupport(lock: self)
        macSupport = support
        // The launch's own "became active" may have come before anyone listened.
        if NSApplication.shared.isActive { appBecameActive() }
        return support
    }
}

/// What tells the lock about the Mac: PaperTack leaving the front and
/// coming back, and the Mac sleeping, locking its screen or switching user.
/// One for the app's lifetime, like its lock.
@MainActor final class AppLockMacSupport {
    let covers: AppLockCovers
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(lock: AppLock) {
        covers = AppLockCovers(lock: lock)
        let app = NotificationCenter.default
        observe(app, NSApplication.didResignActiveNotification, lock) { $0.appResignedActive() }
        observe(app, NSApplication.didBecomeActiveNotification, lock) { $0.appBecameActive() }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification,
                     NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspace, name, lock) { $0.macLocked() }
        }
        // The screen locked without the display sleeping (⌃⌘Q, Lock Screen in
        // the Apple menu). macOS documents no notice for that; this
        // distributed one is undocumented but long-standing.
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"), lock) {
            $0.macLocked()
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ lock: AppLock,
                         _ action: @escaping @MainActor (AppLock) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak lock] _ in
            MainActor.assumeIsolated {
                guard let lock else { return }
                action(lock)
            }
        }
        observers.append((center, token))
    }
}

/// A borderless window over one of the app's windows, showing the lock
/// screen. It can be key, so the keyboard reaches it and not a field in the
/// hidden window under it.
final class AppLockCoverWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Covers every window the app has while the library is hidden: each gets a
/// cover as a child window, so it moves with it, kept to its frame, and one
/// over the key window is made key. Windows that appear while locked (a new
/// window, Settings, an alert from work that was running) are covered as
/// they come. On unlocking the covers go and the window that was key is key
/// again.
@MainActor final class AppLockCovers {
    private struct Entry {
        weak var window: NSWindow?
        let cover: AppLockCoverWindow
    }

    private let lock: AppLock
    private let windows: @MainActor () -> [NSWindow]
    private let isOnScreen: @MainActor (NSWindow) -> Bool
    private var entries: [Entry] = []
    private(set) var isShown = false
    private weak var keyBefore: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    /// `windows` and `isOnScreen` let tests give their own.
    init(lock: AppLock,
         windows: @escaping @MainActor () -> [NSWindow] = { NSApplication.shared.windows },
         isOnScreen: @escaping @MainActor (NSWindow) -> Bool = { $0.isVisible }) {
        self.lock = lock
        self.windows = windows
        self.isOnScreen = isOnScreen
    }

    /// The covers now on screen, by the window each covers.
    var covered: [(window: NSWindow, cover: NSWindow)] {
        entries.compactMap { entry in entry.window.map { ($0, entry.cover as NSWindow) } }
    }

    func show(_ shown: Bool) {
        guard shown != isShown else {
            if shown { sync() }
            return
        }
        isShown = shown
        if shown {
            keyBefore = windows().first { $0.isKeyWindow && !($0 is AppLockCoverWindow) }
            sync()
            startWatching()
        } else {
            stopWatching()
            for entry in entries { remove(entry) }
            entries = []
            if let keyBefore, isOnScreen(keyBefore) { keyBefore.makeKey() }
            keyBefore = nil
        }
    }

    /// Brings the covers in line with the windows there are now.
    func sync() {
        guard isShown else { return }
        let targets = windows().filter { !($0 is AppLockCoverWindow) && isOnScreen($0) }
        entries.removeAll { entry in
            guard let window = entry.window, targets.contains(where: { $0 === window }) else {
                remove(entry)
                return true
            }
            return false
        }
        for window in targets {
            let cover = entries.first { $0.window === window }?.cover ?? makeCover(over: window)
            if cover.frame != window.frame { cover.setFrame(window.frame, display: true) }
        }
        // Keystrokes go to a cover: the one over the window that is key.
        if let key = windows().first(where: { $0.isKeyWindow }), !(key is AppLockCoverWindow),
           let cover = entries.first(where: { $0.window === key })?.cover {
            cover.makeKey()
        }
    }

    private func makeCover(over window: NSWindow) -> AppLockCoverWindow {
        let cover = AppLockCoverWindow(contentRect: window.frame, styleMask: [.borderless],
                                       backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.hasShadow = false
        cover.isOpaque = false
        cover.backgroundColor = .clear
        cover.collectionBehavior = [.fullScreenAuxiliary]
        let host = NSHostingView(rootView: AppLockScreen(lock: lock).modifier(AppTypography()))
        host.wantsLayer = true
        // Close to a window's own corners, so none of the cover pokes out.
        host.layer?.cornerRadius = 10
        host.layer?.masksToBounds = true
        cover.contentView = host
        window.addChildWindow(cover, ordered: .above)
        entries.append(Entry(window: window, cover: cover))
        return cover
    }

    private func remove(_ entry: Entry) {
        entry.cover.parent?.removeChildWindow(entry.cover)
        entry.cover.orderOut(nil)
        entry.cover.contentView = nil
    }

    private func startWatching() {
        let center = NotificationCenter.default
        for name in [NSApplication.didUpdateNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didResizeNotification, NSWindow.didChangeOcclusionStateNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            })
        }
        // And in case a window came without any of those notices.
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
    }

    private func stopWatching() {
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers = []
        timer?.invalidate()
        timer = nil
    }
}
#endif
