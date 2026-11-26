#if os(iOS)
import SwiftUI
import UIKit

/// Import → Wi-Fi Transfer…: the address to open on a computer and the code
/// to type there, what has come and gone, and why to use it only on a
/// trusted network. The transfer runs only while this is on screen, the app
/// in front and unlocked; the screen stays awake meanwhile.
struct TransferSheet: View {
    let library: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(AppLock.self) private var appLock: AppLock?
    @State private var server: TransferServer?

    var body: some View {
        NavigationStack {
            List {
                Section { connection }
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
                Section {
                    Text(L10n.wifiNotice)
                        .font(.app(.footnote))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityIdentifier("wifi-notice")
                }
                if let server, !server.events.isEmpty {
                    Section(L10n.wifiActivity) {
                        ForEach(Array(server.events.reversed().enumerated()), id: \.element.id) { index, event in
                            activity(event)
                                .accessibilityIdentifier("wifi-event-\(index)")
                        }
                    }
                }
            }
            .navigationTitle(L10n.wifiTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.done) { dismiss() }
                        .accessibilityIdentifier("wifi-done")
                }
            }
        }
        .onAppear { begin() }
        .onDisappear { end() }
        .onChange(of: phase) { _, now in now == .active ? begin() : end() }
        .onChange(of: appLock?.isLocked ?? false) { _, locked in locked ? end() : begin() }
    }

    @ViewBuilder private var connection: some View {
        switch server?.state ?? .starting {
        case .running where server?.shownAddress != nil:
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                Text(L10n.wifiOpen)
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
        guard phase == .active, appLock?.isLocked != true else { return }
        let server = server ?? TransferServer(library: library)
        self.server = server
        server.start()
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func end() {
        server?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
#endif
