import Foundation
import PaperTackCore
import PaperTackRender
import PaperTackStore
import SwiftUI

/// What Document Properties shows: the document as the library holds it,
/// and each PDF it was made from as that file describes itself.
struct DocumentPropertiesSummary: Equatable {
    struct Source: Equatable, Identifiable {
        let id: AssetID
        let fileName: String?
        let byteCount: Int64
        /// Nil when the file is not on this device, or does not open.
        let properties: PDFProperties?
        let isOnDevice: Bool
    }

    var name: String
    var pageCount: Int
    /// The size every page has, in points; nil when they differ.
    var pageSize: CGSize?
    /// The originals the pages are made from, each counted once.
    var librarySize: Int64
    var added: Date
    var modified: Date
    /// The PDFs, in the order their first page appears.
    var sources: [Source]
    var pictures: Int
    var paper: Int

    static func load(item: PaperTackCore.LibraryItem, pages: [Page], store: LibraryStore) async -> DocumentPropertiesSummary {
        var assets: [AssetID] = []
        var pdfs: [AssetID] = []
        var pictures = 0
        var paper = 0
        for page in pages {
            switch page.content {
            case .pdfPage(let asset, _):
                if !assets.contains(asset) { assets.append(asset); pdfs.append(asset) }
            case .image(let asset):
                pictures += 1
                if !assets.contains(asset) { assets.append(asset) }
            case .template:
                paper += 1
            }
        }
        var size: Int64 = 0
        var records: [AssetID: AssetRecord] = [:]
        for asset in assets {
            guard let record = try? await store.assetRecord(asset) else { continue }
            records[asset] = record
            size += record.byteCount
        }
        var sources: [Source] = []
        for asset in pdfs {
            let record = records[asset]
            let data = try? await store.assetData(asset).0
            sources.append(Source(id: asset, fileName: record?.originalFilename, byteCount: record?.byteCount ?? 0,
                                  properties: data.flatMap(PDFProperties.read), isOnDevice: data != nil))
        }
        let sizes = Set(pages.map { SizeKey($0.geometry.pageSize) })
        return DocumentPropertiesSummary(name: item.name, pageCount: pages.count,
                                         pageSize: sizes.count == 1 ? pages.first?.geometry.pageSize : nil,
                                         librarySize: size, added: item.createdAt, modified: item.modifiedAt,
                                         sources: sources, pictures: pictures, paper: paper)
    }

    /// Sizes equal to a tenth of a point.
    private struct SizeKey: Hashable {
        let width: Int, height: Int
        init(_ size: CGSize) { width = Int((size.width * 10).rounded()); height = Int((size.height * 10).rounded()) }
    }

    /// A page size as people say it: in inches where the measurement system
    /// is American, in centimetres elsewhere (the locale's own unit name and
    /// decimal mark), with Letter or A4 named when it is one of them, either
    /// way up.
    static func describe(_ points: CGSize, usesInches: Bool = Locale.current.measurementSystem == .us,
                         locale: Locale = .current) -> String {
        let style = Measurement<UnitLength>.FormatStyle(width: .abbreviated, locale: locale, usage: .asProvided,
                                                         numberFormatStyle: .number.precision(.fractionLength(0...2)))
        let unit: UnitLength = usesInches ? .inches : .centimeters
        func length(_ value: CGFloat) -> String {
            Measurement(value: Double(value) / 72, unit: UnitLength.inches).converted(to: unit).formatted(style)
        }
        let measured = "\(length(points.width)) × \(length(points.height))"
        let short = min(points.width, points.height), long = max(points.width, points.height)
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 2 }
        if near(short, 612), near(long, 792) { return "\(measured) (\(L10n.paperLetter))" }
        if near(short, 595.28), near(long, 841.89) { return "\(measured) (\(L10n.paperA4))" }
        return measured
    }
}

/// What the Description section is editing: the document's description as
/// typed, keywords on one line.
struct DocumentInfoDraft: Equatable {
    var title = ""
    var author = ""
    var subject = ""
    var keywords = ""

    init() {}

    init(_ info: DocumentInfo) {
        title = info.title ?? ""
        author = info.author ?? ""
        subject = info.subject ?? ""
        keywords = info.keywordLine ?? ""
    }

    var info: DocumentInfo {
        DocumentInfo(title: title, author: author, subject: subject, keywords: DocumentInfo.keywords(from: keywords))
    }
}

/// Acrobat Reader's Document Properties: the document's pages, size and
/// dates, and for each PDF it was made from, its description, application,
/// dates, version and security, read from the originals each time it opens.
/// Above them, Acrobat's Description: the title, author, subject and keywords
/// the person sets for the document, written into every PDF exported from it
/// (`DocumentInfoStore`). Done keeps them; so does closing the sheet any other
/// way.
struct DocumentPropertiesSheet: View {
    let model: DocumentModel
    @Environment(\.dismiss) private var dismiss
    @State private var summary: DocumentPropertiesSummary?
    @State private var draft = DocumentInfoDraft()
    /// What the store holds; nil until it has been read.
    @State private var kept: DocumentInfo?
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L10n.propertiesTitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.done) {
                            Task { if await save() { dismiss() } }
                        }
                        .accessibilityIdentifier("properties-done")
                    }
                }
                .alert(L10n.propertiesSaveFailed, isPresented: $saveFailed) {
                    Button(L10n.ok, role: .cancel) {}
                }
        }
        .task(id: model.pages.map(\.id)) { await load() }
        .onDisappear {
            // Closed some other way than Done: what was typed is kept too.
            guard !model.isReadOnly, isEdited, let store = model.session.environment?.store, let itemID = model.item?.id else { return }
            let info = draft.info
            Task { try? await store.setDocumentInfo(info, of: itemID) }
        }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 460)
        #endif
    }

    @ViewBuilder private var content: some View {
        if let summary {
            Form {
                Section {
                    field(L10n.propertiesPDFTitle, text: $draft.title, prompt: summary.name, id: "properties-edit-title")
                    field(L10n.propertiesAuthor, text: $draft.author, prompt: L10n.propertiesNotSet, id: "properties-edit-author")
                    field(L10n.propertiesSubject, text: $draft.subject, prompt: L10n.propertiesNotSet, id: "properties-edit-subject")
                    field(L10n.propertiesKeywords, text: $draft.keywords, prompt: L10n.propertiesKeywordsPrompt,
                          id: "properties-edit-keywords")
                } header: {
                    Text(L10n.propertiesDescription)
                } footer: {
                    Text(L10n.propertiesDescriptionFooter)
                }
                Section(L10n.propertiesDocument) {
                    row(L10n.propertiesName, summary.name, id: "properties-name")
                    row(L10n.pages, summary.pageCount.formatted(), id: "properties-pages")
                    row(L10n.propertiesPageSize, summary.pageSize.map { DocumentPropertiesSummary.describe($0) } ?? L10n.propertiesPageSizeVaries,
                        id: "properties-page-size")
                    if summary.pictures > 0 {
                        row(L10n.propertiesPictures, summary.pictures.formatted(), id: "properties-pictures")
                    }
                    if summary.paper > 0 {
                        row(L10n.propertiesPaper, summary.paper.formatted(), id: "properties-paper")
                    }
                    row(L10n.propertiesLibrarySize, ByteCountFormatter.string(fromByteCount: summary.librarySize, countStyle: .file),
                        id: "properties-library-size")
                    row(L10n.propertiesAdded, summary.added.formatted(date: .long, time: .shortened), id: "properties-added")
                    row(L10n.propertiesModified, summary.modified.formatted(date: .long, time: .shortened), id: "properties-modified")
                }
                if summary.sources.isEmpty {
                    Section {
                        Text(L10n.propertiesNoPDF)
                            .font(.app(.footnote)).foregroundStyle(Theme.secondaryText)
                            .accessibilityIdentifier("properties-no-pdf")
                    }
                }
                ForEach(Array(summary.sources.enumerated()), id: \.element.id) { index, source in
                    sourceSection(source, index: index, count: summary.sources.count)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(EditorChrome.secondaryBackground)
            .accessibilityIdentifier("properties-list")
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func sourceSection(_ source: DocumentPropertiesSummary.Source, index: Int, count: Int) -> some View {
        Section {
            if let name = source.fileName {
                row(L10n.propertiesFile, name, id: "properties-file-\(index)")
            }
            row(L10n.propertiesFileSize, ByteCountFormatter.string(fromByteCount: source.byteCount, countStyle: .file),
                id: "properties-file-size-\(index)")
            if let pdf = source.properties {
                optionalRow(L10n.propertiesPDFTitle, pdf.title, id: "properties-title-\(index)")
                optionalRow(L10n.propertiesAuthor, pdf.author, id: "properties-author-\(index)")
                optionalRow(L10n.propertiesSubject, pdf.subject, id: "properties-subject-\(index)")
                optionalRow(L10n.propertiesKeywords, pdf.keywords.isEmpty ? nil : pdf.keywords.formatted(.list(type: .and, width: .narrow)),
                            id: "properties-keywords-\(index)")
                optionalRow(L10n.propertiesCreator, pdf.creator, id: "properties-creator-\(index)")
                optionalRow(L10n.propertiesProducer, pdf.producer, id: "properties-producer-\(index)")
                optionalRow(L10n.propertiesCreated, pdf.created?.formatted(date: .long, time: .shortened), id: "properties-created-\(index)")
                optionalRow(L10n.propertiesModified, pdf.modified?.formatted(date: .long, time: .shortened), id: "properties-pdf-modified-\(index)")
                row(L10n.propertiesVersion, pdf.version, id: "properties-version-\(index)")
                row(L10n.propertiesSecurity, pdf.isEncrypted ? L10n.propertiesEncrypted : L10n.propertiesSecurityNone,
                    id: "properties-security-\(index)")
                if pdf.isEncrypted || !pdf.allowsPrinting || !pdf.allowsCopying {
                    row(L10n.propertiesPrinting, pdf.allowsPrinting ? L10n.propertiesAllowed : L10n.propertiesNotAllowed,
                        id: "properties-printing-\(index)")
                    row(L10n.propertiesCopying, pdf.allowsCopying ? L10n.propertiesAllowed : L10n.propertiesNotAllowed,
                        id: "properties-copying-\(index)")
                }
            }
        } header: {
            Text(count > 1 ? L10n.propertiesSourceNumbered(index + 1) : L10n.propertiesSource)
        } footer: {
            if !source.isOnDevice {
                Text(L10n.propertiesNotOnDevice)
            } else if source.properties == nil {
                Text(L10n.propertiesUnreadable)
            } else if source.properties?.isEncrypted == true, source.properties?.title == nil, source.properties?.producer == nil {
                Text(L10n.propertiesLocked)
            }
        }
    }

    /// One line of the description: its label, and what is typed, after it.
    /// Read only, the words as they are, to read and copy (owner,
    /// 2026-12-03: "Yes, lock everything except reading").
    @ViewBuilder
    private func field(_ label: String, text: Binding<String>, prompt: String, id: String) -> some View {
        if model.isReadOnly {
            row(label, text.wrappedValue.isEmpty ? prompt : text.wrappedValue, id: id)
        } else {
            LabeledContent(label) {
                TextField(label, text: text, prompt: Text(verbatim: prompt))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier(id)
            }
        }
    }

    private var isEdited: Bool { kept.map { draft.info != $0 } ?? false }

    /// Keeps what was typed; false when that failed (the sheet stays open).
    /// Nothing is kept while the document is read only.
    private func save() async -> Bool {
        guard !model.isReadOnly, isEdited, let store = model.session.environment?.store, let itemID = model.item?.id else { return true }
        do {
            kept = try await store.setDocumentInfo(draft.info, of: itemID)
            return true
        } catch {
            saveFailed = true
            return false
        }
    }

    private func row(_ label: String, _ value: String, id: String) -> some View {
        LabeledContent(label) {
            Text(verbatim: value).textSelection(.enabled).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func optionalRow(_ label: String, _ value: String?, id: String) -> some View {
        if let value { row(label, value, id: id) }
    }

    private func load() async {
        guard let store = model.session.environment?.store, let item = model.item else { return }
        if kept == nil, let info = try? await store.documentInfo(of: item.id) {
            kept = info
            draft = DocumentInfoDraft(info)
        }
        let found = await DocumentPropertiesSummary.load(item: item, pages: model.pages, store: store)
        guard !Task.isCancelled else { return }
        summary = found
    }
}
