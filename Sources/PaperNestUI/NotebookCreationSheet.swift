import PaperNestCore
import SwiftUI

struct NotebookCreationSheet: View {
    let model: LibraryModel
    let created: (ItemID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var template: PageTemplate = .blank
    @State private var saving = false
    @State private var failed = false
    @State private var proFeature: ProFeature?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L10n.documentName, text: $name)
                        .accessibilityIdentifier("notebook-name")
                }
                // The papers in three groups, as the Insert panel orders them.
                ForEach(PageTemplate.Group.allCases, id: \.self) { group in
                Section {
                    ForEach(PageTemplate.papers(in: group), id: \.self) { paper in
                        Button {
                            template = paper
                        } label: {
                            HStack {
                                Text(paper.notebookTitle)
                                Spacer()
                                Image(systemName: template == paper ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(Theme.accent)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("notebook-paper-\(paper.rawValue)")
                        .accessibilityValue(template == paper ? L10n.selectionOn : L10n.selectionOff)
                    }
                } header: {
                    Text(group.title)
                } footer: {
                    if group == PageTemplate.Group.allCases.last { Text(L10n.notebookFooter) }
                }
                }
            }
            .formStyle(.grouped)
            .disabled(saving)
            .navigationTitle(L10n.newNotebook)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.createDocument) { Task { await save() } }
                        .accessibilityIdentifier("notebook-create")
                        .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert(L10n.genericErrorTitle, isPresented: $failed) {
                Button(L10n.ok) {}
            } message: { Text(L10n.saveFailed) }
            .interactiveDismissDisabled(saving)
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 350)
        #endif
        .proPaywall($proFeature)
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let id = try await model.createNotebook(named: name, template: template)
            created(id)
            dismiss()
        } catch let error as ProAccessError { proFeature = error.feature } catch { failed = true }
    }
}

extension PageTemplate {
    var notebookTitle: String {
        switch self {
        case .blank: L10n.notebookBlank
        case .lined: L10n.notebookLined
        case .grid: L10n.notebookGrid
        case .dotted: L10n.notebookDotted
        case .cornell: L10n.notebookCornell
        case .checklist: L10n.notebookChecklist
        case .meeting: L10n.notebookMeeting
        case .planner: L10n.notebookPlanner
        case .form: L10n.notebookForm
        case .margin: L10n.notebookMargin
        case .dashedGrid: L10n.notebookDashedGrid
        case .engineering: L10n.notebookEngineering
        case .isometric: L10n.notebookIsometric
        case .music: L10n.notebookMusic
        case .daily: L10n.notebookDaily
        case .monthly: L10n.notebookMonthly
        case .projectPlan: L10n.notebookProjectPlan
        case .storyboard: L10n.notebookStoryboard
        }
    }
}
