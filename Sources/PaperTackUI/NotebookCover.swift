import PaperTackCore
import PaperTackStore
import SwiftUI

/// A decorative binding around real notebook metadata. No sample pages or titles.
struct NotebookCover: View {
    /// The corners of every notebook cover, and of the New Notebook tile.
    static let cornerRadius: CGFloat = 12

    let summary: LibraryStore.ItemSummary
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tint: Color { summary.item.colorLabel?.tint ?? Theme.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                tint.opacity(0.13)
                Canvas { context, size in
                    for index in 0..<8 {
                        let offset = CGFloat(index) * 22
                        var path = Path()
                        path.move(to: CGPoint(x: -20, y: offset))
                        path.addCurve(to: CGPoint(x: size.width + 20, y: offset - 25),
                                      control1: CGPoint(x: size.width * 0.4, y: offset + 65),
                                      control2: CGPoint(x: size.width * 0.6, y: offset - 70))
                        context.stroke(path, with: .color(tint.opacity(0.13)), lineWidth: 9)
                    }
                }.accessibilityHidden(true)
            }.frame(height: dynamicTypeSize.isAccessibilitySize ? 100 : 112).clipped()
            VStack(alignment: .leading, spacing: 10) {
                Text(summary.item.name).font(.app(.headline)).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Image(systemName: "doc")
                    Text(L10n.pageCount(summary.pageCount))
                    if summary.item.isFavorite { Image(systemName: "star.fill").foregroundStyle(Theme.accent) }
                }.font(.app(.caption)).foregroundStyle(.secondary)
            }.padding(.leading, 22).padding(.trailing, 12).padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 106, alignment: .topLeading)
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: NotebookCover.cornerRadius))
        .overlay { RoundedRectangle(cornerRadius: NotebookCover.cornerRadius).strokeBorder(tint.opacity(0.25), lineWidth: 1) }
        .overlay(alignment: .leading) { NotebookBinding(opacity: 0.65) }
        .shadow(color: Theme.paperShadow.opacity(0.5), radius: 3, y: 2)
    }
}

/// The spiral down a notebook cover's left edge.
struct NotebookBinding: View {
    var opacity = 0.65

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<12, id: \.self) { _ in
                Capsule().fill(Theme.secondaryText.opacity(opacity)).frame(width: 13, height: 4)
                    .overlay(alignment: .trailing) { Circle().fill(Theme.surface).frame(width: 3, height: 3) }
            }
        }
        .offset(x: -4)
        .accessibilityHidden(true)
    }
}

/// The notebook grid's New Notebook tile: a cover still to be made, the same
/// card, binding and shape as the notebooks beside it, quieter, with a plus
/// in its band and its name where a notebook's title goes.
struct NewNotebookCover: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Theme.accent.opacity(0.07)
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 48, height: 48)
                    .background(Theme.surface, in: Circle())
                    .overlay { Circle().strokeBorder(Theme.accent.opacity(0.22), lineWidth: 1) }
                    .shadow(color: Theme.paperShadow.opacity(0.6), radius: 4, y: 2)
                    .accessibilityHidden(true)
            }
            .frame(height: dynamicTypeSize.isAccessibilitySize ? 100 : 112)
            Text(L10n.newNotebook)
                .font(.app(.headline))
                .foregroundStyle(Theme.accent)
                .lineLimit(2)
                .padding(.leading, 22).padding(.trailing, 12).padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 106, alignment: .topLeading)
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: NotebookCover.cornerRadius))
        .overlay { RoundedRectangle(cornerRadius: NotebookCover.cornerRadius).strokeBorder(Theme.accent.opacity(0.18), lineWidth: 1) }
        .overlay(alignment: .leading) { NotebookBinding(opacity: 0.3) }
        .shadow(color: Theme.paperShadow.opacity(0.35), radius: 3, y: 2)
    }
}
