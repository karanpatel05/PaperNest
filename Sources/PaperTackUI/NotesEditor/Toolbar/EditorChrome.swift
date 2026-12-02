import PaperTackCore
import SwiftUI

/// The notes editor's surface: the app's own palette, so the editor and the
/// rest of the app look like one product in both appearances.
///
/// Since 2026-11-24 every value here is a `Theme` alias (owner: "Yes, fix
/// them", design-system audit), which replaced the editor's own Option 6 dark
/// palette of 2026-11-14 (#151222 / #241F37 / #49405F): after the quiet-chrome
/// change it no longer matched the graphite library. The names stay so the
/// editor's views need no edits.
enum EditorChrome {
    static let purple = Theme.accent
    static let deepPurple = Theme.deepAccent
    static let navy = Theme.navy
    static let lavender = Theme.lavender
    static let surface = Theme.surface
    static let secondaryBackground = Theme.homeBackground
    static let border = Theme.border
    static let secondaryText = Theme.secondaryText

    /// A chosen tool: one solid fill dark enough for its white label in either
    /// appearance (was a violet gradient).
    static let selection = Theme.filledAction

    static let toolbarRadius = Theme.Radius.panel
    static let panelRadius = Theme.Radius.panel
    static let controlRadius = Theme.Radius.control
}

/// The floating card every toolbar and panel section sits on.
struct EditorFloatingSurface: ViewModifier {
    var radius = EditorChrome.toolbarRadius
    var elevated = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(EditorChrome.surface)
                } else {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(EditorChrome.surface.opacity(0.82))
                    shape.fill(EditorChrome.lavender.opacity(0.18))
                }
            }
            .overlay { shape.strokeBorder(EditorChrome.border, lineWidth: 0.75) }
            // A soft neutral lift; colour belongs to the content, not the chrome.
            .shadow(color: .black.opacity(elevated ? 0.06 : 0), radius: 12, y: 4)
            .shadow(color: .black.opacity(elevated ? 0.04 : 0), radius: 2, y: 1)
    }
}

extension View {
    func editorFloatingSurface(radius: CGFloat = EditorChrome.toolbarRadius, elevated: Bool = true) -> some View {
        modifier(EditorFloatingSurface(radius: radius, elevated: elevated))
    }
}

/// One tool on the main toolbar: its glyph, and its name where there is room.
struct EditorToolButtonFace: View {
    let kind: NotebookToolIcon.Kind
    var title: String?
    var selected = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 4) {
            NotebookToolIcon(kind: kind, onAccent: selected)
            if let title {
                Text(verbatim: title)
                    .font(.app(.caption2).weight(.medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .foregroundStyle(selected ? Color.white : EditorChrome.navy)
        .padding(.horizontal, title == nil ? 0 : 8)
        .frame(minWidth: title == nil ? 44 : 58, minHeight: title == nil ? 44 : 52)
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            if selected {
                shape.fill(EditorChrome.selection)
            } else if hovered && isEnabled {
                shape.fill(EditorChrome.lavender)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .opacity(isEnabled ? 1 : 0.4)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
    }
}

/// A thin rule between groups of tools.
struct EditorToolbarDivider: View {
    var body: some View {
        Rectangle().fill(EditorChrome.border).frame(width: 1, height: 26).padding(.horizontal, 4)
            .accessibilityHidden(true)
    }
}

/// Draws ink into a SwiftUI canvas the way the page renderer draws it into a
/// page: a width at every point, and a see-through stroke faded as a whole so
/// its joins do not bead.
///
/// The pen panel's preview and the Mac's live stroke both go through this, so
/// neither can drift from what is saved.
enum InkPainter {
    static func draw(_ points: [InkPoint], width: Double, color: RGBAColor, tool: InkStroke.Tool = .pen,
                     cap: InkStroke.Cap? = nil, in context: inout GraphicsContext) {
        guard let first = points.first else { return }
        let alpha = color.alpha * (tool == .highlighter ? InkStroke.highlighterOpacity : 1)
        let paint = Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: 1)
        let lineCap: CGLineCap = cap == .flat ? .butt : .round
        var layer = context
        layer.opacity = alpha
        if tool == .highlighter { layer.blendMode = .multiply }
        layer.drawLayer { inner in
            let uniform = points.allSatisfy { $0.widthScale == first.widthScale }
            if uniform || points.count == 1 {
                var path = Path()
                path.move(to: CGPoint(x: first.x, y: first.y))
                for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
                if points.count == 1 { path.addLine(to: CGPoint(x: first.x, y: first.y)) }
                inner.stroke(path, with: .color(paint),
                             style: StrokeStyle(lineWidth: max(width * first.widthScale, 0.3),
                                                lineCap: lineCap, lineJoin: .round))
                return
            }
            for (a, b) in zip(points, points.dropFirst()) {
                var segment = Path()
                segment.move(to: CGPoint(x: a.x, y: a.y))
                segment.addLine(to: CGPoint(x: b.x, y: b.y))
                inner.stroke(segment, with: .color(paint),
                             style: StrokeStyle(lineWidth: max(width * (a.widthScale + b.widthScale) / 2, 0.3),
                                                lineCap: .round, lineJoin: .round))
            }
        }
    }
}
