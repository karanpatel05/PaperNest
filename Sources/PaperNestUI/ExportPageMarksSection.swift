import PaperNestExport
import SwiftUI

/// Page numbers, a header and a footer for the export (`PageMarks`): written
/// on the exported copy only, never on the document. Inline choices rather
/// than pop-up menus, which cut French and Spanish words short.
struct ExportPageMarksSection: View {
    @Binding var marks: PageMarks

    private static let styles: [PageMarks.NumberStyle?] = [nil, .plain, .ofTotal, .bates]

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.pageMarksNumbers).font(.app(.subheadline))
                tiles {
                    ForEach(Self.styles, id: \.self) { style in
                        ChoiceTile(title: Self.name(of: style), systemImage: Self.symbol(for: style),
                                   isSelected: marks.numbers == style,
                                   identifier: "export-page-numbers-\(style?.rawValue ?? "none")") {
                            marks.numbers = style
                        }
                        .accessibilityValue(marks.numbers == style ? L10n.selectedPage : L10n.selectionOff)
                    }
                }
            }
            if marks.numbers != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.pageMarksPosition).font(.app(.subheadline))
                    tiles {
                        ForEach(PageMarks.Position.allCases, id: \.self) { position in
                            ChoiceTile(title: Self.name(of: position), systemImage: Self.symbol(for: position),
                                       isSelected: marks.numberPosition == position,
                                       identifier: "export-number-position-\(position.rawValue)") {
                                marks.numberPosition = position
                            }
                            .accessibilityValue(marks.numberPosition == position ? L10n.selectedPage : L10n.selectionOff)
                        }
                    }
                }
                Stepper(value: $marks.firstNumber, in: 0...999_999) {
                    Text(L10n.pageMarksStartAt(marks.firstNumber))
                }
                .accessibilityIdentifier("export-number-start")
                if marks.numbers == .bates {
                    field(L10n.pageMarksPrefix, text: $marks.batesPrefix, prompt: Text(verbatim: "ABC"),
                          identifier: "export-bates-prefix")
                    Stepper(value: $marks.batesDigits, in: 3...10) {
                        Text(L10n.pageMarksDigits(marks.batesDigits))
                    }
                    .accessibilityIdentifier("export-bates-digits")
                }
            }
            field(L10n.pageMarksHeader, text: $marks.header, prompt: Text(L10n.pageMarksHeaderPlaceholder),
                  identifier: "export-page-header")
            field(L10n.pageMarksFooter, text: $marks.footer, prompt: Text(L10n.pageMarksFooterPlaceholder),
                  identifier: "export-page-footer")
        } header: {
            Text(L10n.pageMarksTitle)
        } footer: {
            Text(L10n.pageMarksNote)
        }
    }

    /// A text field with its name above it. A form shows only the prompt, so
    /// once something is typed nothing would say which field it is; the name
    /// is also what VoiceOver reads for the field.
    private func field(_ title: String, text: Binding<String>, prompt: Text, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.app(.subheadline)).accessibilityHidden(true)
            TextField(title, text: text, prompt: prompt)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
    }

    /// Side by side when they fit, one under another when they do not.
    @ViewBuilder private func tiles<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content() }.fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) { content() }
        }
    }

    static func name(of style: PageMarks.NumberStyle?) -> String {
        switch style {
        case nil: L10n.pageMarksNone
        case .plain: L10n.pageMarksPlain
        case .ofTotal: L10n.pageMarksOfTotal
        case .bates: L10n.pageMarksBates
        }
    }

    static func symbol(for style: PageMarks.NumberStyle?) -> String {
        switch style {
        case nil: "circle.slash"
        case .plain: "number"
        case .ofTotal: "number.square"
        case .bates: "barcode"
        }
    }

    static func name(of position: PageMarks.Position) -> String {
        switch position {
        case .bottomCenter: L10n.pageMarksBottomCenter
        case .bottomRight: L10n.pageMarksBottomRight
        case .topRight: L10n.pageMarksTopRight
        }
    }

    static func symbol(for position: PageMarks.Position) -> String {
        switch position {
        case .bottomCenter: "arrow.down.to.line"
        case .bottomRight: "arrow.down.right"
        case .topRight: "arrow.up.right"
        }
    }
}
