import Foundation
import PaperTackCore
import PaperTackImport
import SwiftUI

/// Acrobat's signature panel: the digital signatures in this document's
/// original PDFs, each checked (`PDFSignaturesInLibrary`), with what was found
/// said plainly. Nothing is stored; the originals are read each time.
struct PDFSignaturesSheet: View {
    let model: DocumentModel
    @Environment(\.dismiss) private var dismiss
    @State private var listing: PDFSignaturesInLibrary.Listing?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L10n.signaturesTitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.done) { dismiss() }.accessibilityIdentifier("signatures-done")
                    }
                }
        }
        .task(id: model.pages.map(\.id)) { await load() }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 380)
        #endif
    }

    @ViewBuilder private var content: some View {
        if let listing {
            if listing.signatures.isEmpty && listing.unreadableSources == 0 {
                AppEmptyState(title: L10n.signaturesEmpty, systemImage: "signature", description: L10n.signaturesEmptyDetail)
                    .accessibilityIdentifier("signatures-empty")
            } else {
                Form {
                    if listing.unreadableSources > 0 {
                        Section {
                            Label(L10n.signaturesMissing, systemImage: "icloud.and.arrow.down")
                                .accessibilityIdentifier("signatures-missing")
                        }
                    }
                    if !listing.signatures.isEmpty {
                        Section {
                            ForEach(Array(listing.signatures.enumerated()), id: \.element.id) { index, signature in
                                PDFSignatureRow(signature: signature)
                                    .accessibilityIdentifier("signature-row-\(index)")
                            }
                        } footer: { Text(L10n.signaturesNote) }
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .background(EditorChrome.secondaryBackground)
                .accessibilityIdentifier("signatures-list")
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func load() async {
        guard let store = model.session.environment?.store else {
            listing = PDFSignaturesInLibrary.Listing()
            return
        }
        let found = await PDFSignaturesInLibrary.list(in: model.pages, store: store)
        guard !Task.isCancelled else { return }
        listing = found
    }
}

/// One signature: who, what checking found, and what else it says.
struct PDFSignatureRow: View {
    let signature: PDFSignature

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.sm) {
            Image(systemName: Self.symbol(signature.status))
                .foregroundStyle(Self.tint(signature.status))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(verbatim: signature.signer ?? L10n.signaturesUnknownSigner)
                    .font(.app(.body).weight(.semibold))
                Text(Self.verdict(signature.status))
                    .fixedSize(horizontal: false, vertical: true)
                if signature.changedAfter {
                    Text(L10n.signaturesChangedAfter)
                        .font(.app(.caption))
                        .foregroundStyle(EditorChrome.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let signedAt = signature.signedAt {
                    Text(L10n.signaturesSignedAt(signedAt.formatted(date: .abbreviated, time: .shortened)))
                        .font(.app(.caption))
                        .foregroundStyle(EditorChrome.secondaryText)
                }
                ForEach(Self.details(signature), id: \.self) { line in
                    Text(verbatim: line)
                        .font(.app(.caption))
                        .foregroundStyle(EditorChrome.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, Theme.Space.xxs)
        .accessibilityElement(children: .combine)
    }

    static func details(_ signature: PDFSignature) -> [String] {
        [signature.reason.map(L10n.signaturesReason), signature.location.map(L10n.signaturesLocation),
         signature.source.map(L10n.signaturesFrom)].compactMap { $0 }
    }

    static func verdict(_ status: PDFSignature.Status) -> String {
        switch status {
        case .valid: L10n.signaturesValid
        case .unconfirmed: L10n.signaturesUnconfirmed
        case .invalid: L10n.signaturesInvalid
        case .uncheckable(let reason):
            switch reason {
            case .unsupportedFormat: L10n.signaturesUncheckableFormat
            case .unsupportedAlgorithm: L10n.signaturesUncheckableAlgorithm
            case .missingCertificate: L10n.signaturesUncheckableCertificate
            case .malformed: L10n.signaturesUncheckableMalformed
            case .timestamp: L10n.signaturesUncheckableTimestamp
            }
        }
    }

    static func symbol(_ status: PDFSignature.Status) -> String {
        switch status {
        case .valid: "checkmark.seal.fill"
        case .unconfirmed: "checkmark.seal"
        case .invalid: "xmark.seal.fill"
        case .uncheckable: "questionmark.circle"
        }
    }

    static func tint(_ status: PDFSignature.Status) -> Color {
        switch status {
        case .valid: Theme.success
        case .unconfirmed: Theme.warning
        case .invalid: Theme.danger
        case .uncheckable: EditorChrome.secondaryText
        }
    }
}
