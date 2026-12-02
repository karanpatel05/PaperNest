import PaperTackCore
import SwiftUI

/// The row under the player's controls when it plays a folder or list:
/// shuffle, the one before, where it is in the list, the next one, and
/// repeat. A setting that is on is drawn in the accent on a tinted circle,
/// so it does not rest on colour alone.
struct PlayQueueBar: View {
    let model: FilePreviewModel

    var body: some View {
        if let queue = model.queue {
            HStack(spacing: 0) {
                setting("shuffle", isOn: queue.isShuffled, label: L10n.queueShuffle,
                        value: queue.isShuffled ? L10n.queueOn : L10n.queueOff, id: "queue-shuffle") {
                    model.toggleShuffle()
                }
                .frame(maxWidth: .infinity)
                // No hint: past 3 s it starts this one again rather than
                // playing the one before, so naming that one would mislead.
                step("backward.end.fill", label: L10n.queuePrevious, hint: nil, id: "queue-previous") {
                    await model.playPrevious()
                }
                .frame(maxWidth: .infinity)
                Text(verbatim: L10n.queuePosition(queue.number, queue.count))
                    .font(.app(.footnote).weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(L10n.queuePlace)
                    .accessibilityValue(L10n.queuePosition(queue.number, queue.count))
                    .accessibilityIdentifier("queue-position")
                step("forward.end.fill", label: L10n.queueNext, hint: queue.upNext.flatMap(hint), id: "queue-next") {
                    await model.playNext()
                }
                .disabled(queue.upNext == nil)
                .frame(maxWidth: .infinity)
                setting(queue.repeatMode == .one ? "repeat.1" : "repeat", isOn: queue.repeatMode != .off,
                        label: L10n.queueRepeat, value: repeatValue(queue.repeatMode), id: "queue-repeat") {
                    model.cycleRepeat()
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("queue-bar")
        }
    }

    /// "Plays Budget memo.", for the one Next would play.
    private func hint(_ id: ItemID) -> String? {
        model.name(of: id).map(L10n.queuePlays)
    }

    private func repeatValue(_ mode: PlayQueue<ItemID>.Repeat) -> String {
        switch mode {
        case .off: L10n.queueOff
        case .all: L10n.queueRepeatAll
        case .one: L10n.queueRepeatOne
        }
    }

    private func step(_ symbol: String, label: String, hint: String?, id: String,
                      action: @escaping @MainActor () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Theme.primaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(QueueButtonStyle())
        .accessibilityLabel(label)
        .accessibilityHint(hint ?? "")
        .accessibilityIdentifier(id)
    }

    private func setting(_ symbol: String, isOn: Bool, label: String, value: String, id: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Theme.accent : Theme.secondaryText)
                .frame(width: 36, height: 36)
                .background(Circle().fill(isOn ? Theme.accent.opacity(0.16) : Color.clear))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// Plain, dimmed when there is nowhere to go.
private struct QueueButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : PremiumButtonStyle.disabledOpacity)
    }
}
