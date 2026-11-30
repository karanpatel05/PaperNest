#if os(iOS)
import SwiftUI
import UIKit

extension PencilAction {
    /// The reader's choice in Settings → Apple Pencil, in the app's terms.
    /// A system shortcut is the system's to run, so here it is nothing.
    init(_ preferred: UIPencilPreferredAction) {
        switch preferred {
        case .switchEraser: self = .switchEraser
        case .switchPrevious: self = .switchPrevious
        case .showColorPalette: self = .showColorPalette
        case .showInkAttributes: self = .showInkAttributes
        case .ignore: self = .ignore
        default:
            if #available(iOS 17.5, *), preferred == .showContextualPalette {
                self = .showContextualPalette
            } else {
                self = .ignore
            }
        }
    }
}

/// Apple Pencil's double-tap and squeeze for the editor: an invisible view
/// carrying a `UIPencilInteraction`, which hands each one on as the reader
/// set it up in Settings. It takes no touches; a pencil interaction does not
/// need them.
struct PencilInteractionHost: UIViewRepresentable {
    /// Off while something covers the editor, so a double-tap meant for a
    /// sheet or a presentation changes no tool underneath it.
    var isEnabled: Bool
    var handle: (PencilAction, CGPoint?) -> Void

    /// The one way in, for UIKit's events and for the debug keys that stand
    /// in for them in UI tests: the reader's preference, mapped, with where
    /// the pencil was hovering (in this view's space) if it was.
    @MainActor
    static func deliver(_ preferred: UIPencilPreferredAction, at location: CGPoint?,
                        to handle: (PencilAction, CGPoint?) -> Void) {
        let action = PencilAction(preferred)
        guard action != .ignore else { return }
        handle(action, location)
    }

    func makeCoordinator() -> Coordinator { Coordinator(handle: handle) }

    func makeUIView(context: Context) -> PassThroughView {
        let view = PassThroughView()
        view.backgroundColor = .clear
        let interaction = UIPencilInteraction()
        interaction.delegate = context.coordinator
        interaction.isEnabled = isEnabled
        view.addInteraction(interaction)
        context.coordinator.interaction = interaction
        return view
    }

    func updateUIView(_ view: PassThroughView, context: Context) {
        context.coordinator.handle = handle
        context.coordinator.interaction?.isEnabled = isEnabled
    }

    /// Lets every touch through to the page and the tools above it.
    final class PassThroughView: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    }

    @MainActor final class Coordinator: NSObject, UIPencilInteractionDelegate {
        var handle: (PencilAction, CGPoint?) -> Void
        weak var interaction: UIPencilInteraction?

        init(handle: @escaping (PencilAction, CGPoint?) -> Void) {
            self.handle = handle
        }

        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
            PencilInteractionHost.deliver(UIPencilInteraction.preferredTapAction, at: tap.hoverPose?.location, to: handle)
        }

        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            // Once, as the squeeze lets go.
            guard squeeze.phase == .ended else { return }
            PencilInteractionHost.deliver(UIPencilInteraction.preferredSqueezeAction, at: squeeze.hoverPose?.location,
                                          to: handle)
        }

        /// iOS 17.0–17.4, which knows only the double-tap and not where the
        /// pencil was. Later systems call the method above instead.
        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            if #available(iOS 17.5, *) { return }
            PencilInteractionHost.deliver(UIPencilInteraction.preferredTapAction, at: nil, to: handle)
        }
    }
}
#endif
