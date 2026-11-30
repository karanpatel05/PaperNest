import SwiftUI

/// The small tool palette a squeeze of Apple Pencil Pro brings up beside the
/// tip: Select and the four drawing tools, and the settings of the tool in
/// hand. Picking one puts it in hand and puts the palette away.
struct PencilToolPalette: View {
    let inHand: EditorTool
    let pick: (EditorTool) -> Void
    /// Nil with Select in hand, which has no settings.
    let settings: (() -> Void)?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PencilShortcuts.paletteTools, id: \.self) { tool in
                let selected = tool == inHand
                Button { pick(tool) } label: {
                    EditorToolButtonFace(kind: tool.icon, selected: selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tool.title)
                .accessibilityValue(selected ? L10n.selectionOn : L10n.selectionOff)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("pencil-palette-\(tool.rawValue)")
            }
            if let settings {
                EditorToolbarDivider()
                Button(action: settings) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.pencilPaletteSettings)
                .accessibilityIdentifier("pencil-palette-settings")
            }
        }
        .foregroundStyle(EditorChrome.navy)
        .padding(.horizontal, Theme.Space.xs).padding(.vertical, 6)
        .editorFloatingSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.pencilPalette)
        .accessibilityIdentifier("pencil-palette")
    }
}

/// A squeeze's palette, while it is up: where the pencil was, in the
/// editor's space, or nil when it was not hovering.
struct PencilPaletteRequest: Equatable {
    var location: CGPoint?
}
