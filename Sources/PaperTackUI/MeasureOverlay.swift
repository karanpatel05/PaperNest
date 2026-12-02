import PaperTackCore
import PaperTackStore
import SwiftUI

/// Measuring on the page being read: taps place points, and a bar picks
/// Distance, Perimeter or Area, the scale, Finish and Done. A finished
/// measurement is saved as marks (`DocumentModel.addMeasurement`).
///
/// The kind and the scale are the device's tool settings, remembered between
/// documents; they are not part of any document.
struct MeasureOverlay: View {
    let model: DocumentModel
    let page: Page
    let sourceToView: CGAffineTransform
    let visible: CGRect
    let undoManager: UndoManager?
    let done: () -> Void

    @AppStorage("measure.kind") private var kindRaw = MeasureKind.distance.rawValue
    @AppStorage("measure.scale") private var scaleJSON = ""
    @Environment(\.locale) private var locale
    /// Night mode turns everything drawn over the page, this overlay included.
    @Environment(\.pageNightMode) private var isNight
    @State private var points: [CGPoint] = []
    @State private var isSaving = false
    @State private var isEditingScale = false

    private static let ink = RGBAColor(red: 0.82, green: 0.16, blue: 0.2)

    private var kind: MeasureKind { MeasureKind(rawValue: kindRaw) ?? .distance }

    private var scale: MeasureScale {
        if let data = scaleJSON.data(using: .utf8), let saved = try? JSONDecoder().decode(MeasureScale.self, from: data),
           saved.isValid { return saved }
        return .actualSize(metric: locale.measurementSystem != .us)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tapped($0.location) })
                .accessibilityElement()
                .accessibilityLabel(L10n.measure)
                .accessibilityValue(runningLabel ?? L10n.measureHint)
                .accessibilityIdentifier("measure-canvas")
            Canvas { context, _ in draw(in: &context) }
                .allowsHitTesting(false)
            if !visible.isNull, !visible.isEmpty {
                bar.nightFilter(isNight)
                    .position(x: visible.midX, y: visible.minY + 40)
            }
        }
        .onChange(of: page.id) { _, _ in points = [] }
        .onChange(of: kindRaw) { _, _ in points = [] }
        .sheet(isPresented: $isEditingScale) {
            MeasureScaleSheet(scale: scale) { chosen in
                if let data = try? JSONEncoder().encode(chosen) { scaleJSON = String(decoding: data, as: UTF8.self) }
            }
        }
    }

    // MARK: Bar

    private var bar: some View {
        VStack(spacing: 6) {
            Picker(L10n.measure, selection: $kindRaw) {
                Text(L10n.measureDistance).tag(MeasureKind.distance.rawValue)
                Text(L10n.measurePerimeter).tag(MeasureKind.perimeter.rawValue)
                Text(L10n.measureArea).tag(MeasureKind.area.rawValue)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("measure-kind")
            HStack(spacing: 4) {
                Button { isEditingScale = true } label: {
                    Label(scaleSummary, systemImage: "ruler").lineLimit(1).minimumScaleFactor(0.7)
                        .frame(minHeight: 36).contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.measureScale)
                .accessibilityValue(scaleSummary)
                .accessibilityIdentifier("measure-scale")
                Spacer(minLength: 4)
                Button { if !points.isEmpty { points.removeLast() } } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 36, height: 36)
                }
                .disabled(points.isEmpty)
                .accessibilityLabel(L10n.measureUndoPoint)
                .accessibilityIdentifier("measure-undo-point")
                if kind != .distance {
                    Button { finish() } label: {
                        Image(systemName: "checkmark").frame(width: 36, height: 36)
                    }
                    .disabled(points.count < (kind == .area ? 3 : 2) || isSaving)
                    .accessibilityLabel(L10n.measureFinish)
                    .accessibilityIdentifier("measure-finish")
                }
                Button { points = []; done() } label: {
                    Image(systemName: "xmark").frame(width: 36, height: 36)
                }
                .accessibilityLabel(L10n.measureDone)
                .accessibilityIdentifier("measure-done")
            }
            if let runningLabel {
                Text(verbatim: runningLabel).font(.app(.caption).weight(.semibold))
                    .accessibilityIdentifier("measure-running")
            }
        }
        .font(.app(.subheadline).weight(.medium))
        .foregroundStyle(EditorChrome.navy)
        .buttonStyle(.plain)
        .padding(10)
        .frame(width: min(max(visible.width - 24, 220), 380))
        .editorFloatingSurface(radius: 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("measure-bar")
    }

    private var scaleSummary: String {
        L10n.measureScaleSummary(Measure.label(scale.paperLength, unit: scale.paperUnit, isArea: false, locale: locale),
                                 Measure.label(scale.realLength, unit: scale.realUnit, isArea: false, locale: locale))
    }

    /// What the points so far measure, as it would be labelled.
    private var runningLabel: String? {
        switch kind {
        case .distance, .perimeter:
            guard points.count > 1 else { return nil }
            return Measure.label(scale.realLength(ofPoints: Measure.length(points, closed: false)),
                                 unit: scale.realUnit, isArea: false, locale: locale)
        case .area:
            guard points.count > 2 else { return nil }
            return Measure.label(scale.realArea(ofSquarePoints: Measure.area(points)), unit: scale.realUnit,
                                 isArea: true, locale: locale)
        }
    }

    // MARK: Points

    private func tapped(_ location: CGPoint) {
        guard !isSaving else { return }
        let source = location.applying(sourceToView.inverted())
        let sheet = CGRect(origin: .zero, size: page.sourceSize)
        let point = CGPoint(x: min(max(source.x, sheet.minX), sheet.maxX), y: min(max(source.y, sheet.minY), sheet.maxY))
        // An area closes when its first corner is tapped again.
        if kind == .area, points.count >= 3, let first = points.first,
           hypot(first.applying(sourceToView).x - location.x, first.applying(sourceToView).y - location.y) < 16 {
            finish()
            return
        }
        points.append(point)
        if kind == .distance, points.count == 2 { finish() }
    }

    private func finish() {
        let measured = points, measuredKind = kind, snapshot = page, chosen = scale
        guard measured.count >= (measuredKind == .area ? 3 : 2) else { return }
        guard SubscriptionStore.shared.allows(.markup) else { model.proPaywall = .markup; return }
        isSaving = true
        Task {
            do {
                try await model.addMeasurement(measuredKind, points: measured, scale: chosen, color: Self.ink,
                                               on: snapshot, undoManager: undoManager, locale: locale)
                points = []
            } catch StoreError.pageObjectsChanged {
                model.presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.markupChanged)
                points = []
            } catch {
                model.presentedError = .saveFailed()
            }
            isSaving = false
        }
    }

    private func draw(in context: inout GraphicsContext) {
        let shown = points.map { $0.applying(sourceToView) }
        guard let first = shown.first else { return }
        let color = Color(red: Self.ink.red, green: Self.ink.green, blue: Self.ink.blue)
        var path = Path()
        path.move(to: first)
        for point in shown.dropFirst() { path.addLine(to: point) }
        if kind == .area, shown.count > 2 { path.closeSubpath() }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
        for (index, point) in shown.enumerated() {
            let size: CGFloat = index == 0 && kind == .area ? 12 : 8
            context.fill(Path(ellipseIn: CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)),
                         with: .color(color))
        }
    }
}

/// "On paper = in reality": a drawing's scale, chosen with inline rows (a
/// pop-up menu would cut French and Spanish words short).
struct MeasureScaleSheet: View {
    let save: (MeasureScale) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var paperLength: Double
    @State private var paperUnit: MeasureUnit
    @State private var realLength: Double
    @State private var realUnit: MeasureUnit
    @State private var metric: Bool

    init(scale: MeasureScale, save: @escaping (MeasureScale) -> Void) {
        self.save = save
        _paperLength = State(initialValue: scale.paperLength)
        _paperUnit = State(initialValue: scale.paperUnit)
        _realLength = State(initialValue: scale.realLength)
        _realUnit = State(initialValue: scale.realUnit)
        _metric = State(initialValue: scale.realUnit.isMetric)
    }

    private var chosen: MeasureScale {
        MeasureScale(paperLength: paperLength, paperUnit: paperUnit, realLength: realLength, realUnit: realUnit)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L10n.measureOnPaper) {
                    TextField(L10n.measureOnPaper, value: $paperLength, format: .number)
                        .accessibilityIdentifier("measure-paper-length")
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Picker(L10n.measureOnPaper, selection: $paperUnit) {
                        ForEach(MeasureUnit.paper, id: \.self) { unit in Text(verbatim: symbol(unit)).tag(unit) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("measure-paper-unit")
                }
                Section(L10n.measureInReality) {
                    TextField(L10n.measureInReality, value: $realLength, format: .number)
                        .accessibilityIdentifier("measure-real-length")
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Picker(L10n.measureInReality, selection: $metric) {
                        Text(L10n.measureMetric).tag(true)
                        Text(L10n.measureImperial).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: metric) { _, isMetric in
                        if realUnit.isMetric != isMetric { realUnit = isMetric ? .metres : .feet }
                    }
                    Picker(L10n.measureInReality, selection: $realUnit) {
                        ForEach(metric ? MeasureUnit.metric : MeasureUnit.imperial, id: \.self) { unit in
                            Text(verbatim: symbol(unit)).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("measure-real-unit")
                }
                Section {
                    Button(L10n.measureActualSize) {
                        let actual = MeasureScale.actualSize(metric: metric)
                        paperLength = actual.paperLength; paperUnit = actual.paperUnit
                        realLength = actual.realLength; realUnit = actual.realUnit
                    }
                    .accessibilityIdentifier("measure-actual-size")
                }
            }
            .navigationTitle(L10n.measureScale)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.measureDone) { save(chosen); dismiss() }
                        .disabled(!chosen.isValid)
                        .accessibilityIdentifier("measure-scale-done")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }
                }
            }
        }
    }

    /// A unit's short symbol in the reader's language: "in", "cm", "pi".
    private func symbol(_ unit: MeasureUnit) -> String {
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitStyle = .medium
        formatter.unitOptions = .providedUnit
        return formatter.string(from: unit.unitLength)
    }
}

extension MeasureUnit {
    var unitLength: UnitLength {
        switch self {
        case .millimetres: .millimeters
        case .centimetres: .centimeters
        case .metres: .meters
        case .kilometres: .kilometers
        case .inches: .inches
        case .feet: .feet
        case .yards: .yards
        case .miles: .miles
        }
    }
}
