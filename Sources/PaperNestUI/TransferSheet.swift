import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Import → Wi-Fi Transfer…: the address to open on a computer and the code
/// to type there, what has come and gone, and why to use it only on a
/// trusted network. The transfer runs only while this is open and the app is
/// unlocked; on iPhone and iPad also only while the app is in front, with the
/// screen kept awake. On the Mac it carries on while other apps are in front
/// (another device is doing the sending), and the Mac is kept from idle sleep;
/// with the app lock on, it stops when the lock closes, which there can be
/// after the time chosen away from PaperNest (Settings → Privacy).
struct TransferSheet: View {
    let library: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(AppLock.self) private var appLock: AppLock?
    @State private var server: TransferServer?
    #if os(macOS)
    /// Holds off idle sleep while the transfer is open.
    @State private var awake: NSObjectProtocol?
    #endif

    /// `server` lets a test give its own (on the loopback).
    init(library: LibraryModel, server: TransferServer? = nil) {
        self.library = library
        _server = State(initialValue: server)
    }

    var body: some View {
        NavigationStack {
            List {
                // Wrong codes, then what has come and gone, lead once there
                // are any: on a phone the QR code and the address fill the
                // screen, and neither a warning nor an arriving file should
                // wait under them to be scrolled to.
                if let server, server.wrongCodes > 0 {
                    Section {
                        Label(L10n.wifiWrongCodes(server.wrongCodes), systemImage: "exclamationmark.shield")
                            .foregroundStyle(Theme.danger)
                            // Read as its words, not its picture's name.
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(L10n.wifiWrongCodes(server.wrongCodes))
                            .accessibilityIdentifier("wifi-wrong")
                    }
                }
                activitySection
                if let link = server?.link {
                    Section { scan(link) }
                }
                Section { connection }
                Section {
                    Text(Self.notice)
                        .font(.app(.footnote))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityIdentifier("wifi-notice")
                }
            }
            .navigationTitle(L10n.wifiTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.done) { dismiss() }
                        .accessibilityIdentifier("wifi-done")
                }
            }
        }
        .onAppear { begin() }
        .onDisappear { end() }
        #if os(iOS)
        .onChange(of: phase) { _, now in now == .active ? begin() : end() }
        #endif
        .onChange(of: appLock?.isLocked ?? false) { _, locked in locked ? end() : begin() }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 460, idealHeight: 560)
        #endif
    }

    #if os(iOS)
    private static var open: String { L10n.wifiOpen }
    private static var notice: String { L10n.wifiNotice }
    #else
    private static var open: String { L10n.wifiOpenMac }
    private static var notice: String { L10n.wifiNoticeMac }
    #endif

    /// The newest first.
    @ViewBuilder private var activitySection: some View {
        if let server, !server.events.isEmpty {
            Section(L10n.wifiActivity) {
                ForEach(Array(server.events.reversed().enumerated()), id: \.element.id) { index, event in
                    activity(event)
                        .accessibilityIdentifier("wifi-event-\(index)")
                }
            }
        }
    }

    /// The QR code's side, kept to a size a camera reads from arm's length
    /// and a phone's sheet has room for.
    private static let codeWidth: CGFloat = 240

    /// The first way in (owner, 2026-11-29: "wifi transfer should be QR
    /// based"): a QR code of the address with the code (`TransferLink`), for
    /// a phone's or a tablet's camera. The address and code under it stay,
    /// for a computer with no camera to point.
    private func scan(_ link: String) -> some View {
        VStack(spacing: Theme.Space.md) {
            Text(L10n.wifiScan)
                .font(.app(.subheadline))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            QRCodeView(message: link)
                .frame(maxWidth: Self.codeWidth)
                // One element, read as what it is; the picture's modules are not.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.wifiQRLabel)
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier("wifi-qr")
        }
        .padding(.vertical, Theme.Space.xs)
    }

    @ViewBuilder private var connection: some View {
        switch server?.state ?? .starting {
        case .running where server?.shownAddress != nil:
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                Text(Self.open)
                    .font(.app(.subheadline))
                    .foregroundStyle(Theme.secondaryText)
                Text(verbatim: server?.shownAddress ?? "")
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .foregroundStyle(Theme.primaryText)
                    .textSelection(.enabled)
                    .accessibilityLabel(L10n.wifiAddress)
                    .accessibilityValue(server?.shownAddress ?? "")
                    .accessibilityIdentifier("wifi-address")
                Text(L10n.wifiCode)
                    .font(.app(.subheadline))
                    .foregroundStyle(Theme.secondaryText)
                Text(verbatim: spaced(server?.code ?? ""))
                    .font(.system(size: 40, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel(L10n.wifiCodeLabel)
                    .accessibilityValue(server?.code ?? "")
                    .accessibilityIdentifier("wifi-code")
            }
            .padding(.vertical, Theme.Space.xs)
        case .noNetwork, .running:
            Label(L10n.wifiNoNetwork, systemImage: "wifi.slash")
                .accessibilityIdentifier("wifi-no-network")
        case .failed:
            Label(L10n.wifiFailed, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Theme.danger)
                .accessibilityIdentifier("wifi-failed")
        case .starting, .stopped:
            HStack(spacing: Theme.Space.sm) {
                ProgressView()
                Text(L10n.wifiStarting).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func activity(_ event: TransferServer.Event) -> some View {
        let (text, symbol): (String, String) = switch event.kind {
        case .received(let name): (L10n.wifiReceived(name), "arrow.down.circle")
        case .notAdded(let name): (L10n.wifiNotAdded(name), "exclamationmark.circle")
        case .sent(let name): (L10n.wifiSent(name), "arrow.up.circle")
        }
        return Label(text, systemImage: symbol)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }

    /// "482 913", easier to read and type.
    private func spaced(_ code: String) -> String {
        code.count == 6 ? String(code.prefix(3)) + " " + String(code.suffix(3)) : code
    }

    private func begin() {
        guard appLock?.isLocked != true else { return }
        #if os(iOS)
        guard phase == .active else { return }
        #endif
        let server = server ?? TransferServer(library: library)
        self.server = server
        server.start()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #else
        if awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated],
                                                         reason: "Wi-Fi Transfer")
        }
        #endif
    }

    private func end() {
        server?.stop()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #else
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        #endif
    }
}
