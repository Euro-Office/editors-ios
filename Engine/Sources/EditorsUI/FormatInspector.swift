// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import SwiftUI
import UIKit

/// What the format inspector and the insert popover show and do: the editor's state, the lists
/// the engine has (fonts, styles, colors) and its commands (see EditorInspector).
@MainActor @Observable
final class InspectorModel {
    var state: EditorState?
    var fonts: [String] = []
    var styles: [String] = []
    var colors: [String] = []
    /// The selected drawing's fill and outline, while one is selected
    var drawing: DrawingColors?
    /// Runs an editing command on the engine
    @ObservationIgnored var perform: (@escaping (EditorSession) throws -> EditorState) -> Void = { _ in }
    /// Spreadsheets: shows the functions to insert into the active cell
    @ObservationIgnored var showFunctions: (() -> Void)?
    /// Reads from the engine, on its thread (nil without a document)
    @ObservationIgnored var query: (@escaping (EditorSession?) -> Void) -> Void = { $0(nil) }
    /// Pictures of the engine's choices (`EditorSession.previews`) `width` points wide
    @ObservationIgnored var previews: (_ kind: String, _ width: CGFloat, _ done: @escaping ([PreviewImage]) -> Void) -> Void = { $2([]) }
    /// Presentations: the notes pane under the slide
    var notesShown = false
    @ObservationIgnored var showNotes: ((Bool) -> Void)?

    /// The text's format, in spreadsheets the active cell's
    var format: TextFormat { state?.sheet.map { TextFormat(cell: $0.cellFormat) } ?? state?.format ?? TextFormat() }
    var toolbar: ToolbarState? { state?.toolbar }

    func run(_ command: @escaping (EditorSession) throws -> EditorState) { perform(command) }
}

/// A choice of `EditorSession.previews` with its picture
struct PreviewImage: Identifiable {
    let preview: EditorsKit.Preview
    let image: UIImage?
    var id: String { preview.id }
}

/// The format inspector, like Pages': tabs for the selection's text and paragraphs, and for
/// the table, shape, picture or chart it is in.
struct FormatInspectorView: View {

    enum Tab: Hashable { case text, paragraph, table, drawing, cell, slide }

    @Bindable var model: InspectorModel
    var onClose: () -> Void
    @State private var tab = Tab.text

    private var tabs: [Tab] {
        // Presentations: the slide's tab, first while nothing is selected
        if let state = model.state, state.currentPage >= 0 {
            if state.cursor == nil && state.drawings.isEmpty && state.selection.isEmpty { return [.slide] }
            return selectionTabs + [.slide]
        }
        return selectionTabs
    }

    private var selectionTabs: [Tab] {
        let isSheet = model.state?.sheet != nil
        switch model.state?.selectionKind ?? .text {
        case .text where isSheet: return [.cell, .text]
        case .text: return [.text, .paragraph]
        // Pictures have no text
        case .picture: return [.drawing]
        case .shape where isSheet, .chart where isSheet, .table where isSheet: return [.drawing, .text]
        case .table: return [.table, .text, .paragraph]
        case .shape, .chart: return [.drawing, .text, .paragraph]
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                switch tab {
                case .text: TextPanel(model: model)
                case .paragraph: ParagraphPanel(model: model)
                case .table: TablePanel(model: model)
                case .drawing: DrawingPanel(model: model)
                case .cell: CellPanel(model: model)
                case .slide: SlidePanel(model: model)
                }
            }
            .listSectionSpacing(.compact)
            // The tabs right under the title and in place while the panel scrolls, as in Pages: a
            // first section of the form would leave a section header's gap above them
            .contentMargins(.top, 12, for: .scrollContent)
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker(String(localized: "Format"), selection: $tab) {
                    ForEach(tabs, id: \.self) { Text(title($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("inspector.tabs")
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(.systemGroupedBackground))
            }
            .navigationTitle(String(localized: "Format"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Close"), systemImage: "xmark", action: onClose)
                        .accessibilityIdentifier("inspector.close")
                }
            }
        }
        .onAppear { tab = tabs[0] }
        .onChange(of: tabs) { _, tabs in tab = tabs[0] }
    }

    private func title(_ tab: Tab) -> String {
        switch tab {
        case .text: return String(localized: "Text")
        case .paragraph: return String(localized: "Paragraph")
        case .table: return String(localized: "Table")
        case .cell: return String(localized: "Cell")
        case .slide: return String(localized: "Slide")
        case .drawing:
            switch model.state?.selectionKind {
            case .chart: return String(localized: "Chart")
            case .picture: return String(localized: "Picture")
            default: return String(localized: "Shape")
            }
        }
    }
}

// MARK: - Text

private struct TextPanel: View {
    let model: InspectorModel

    var body: some View {
        let format = model.format
        Section {
            if !model.styles.isEmpty {
                NavigationLink {
                    NameList(title: String(localized: "Paragraph Style"), names: model.styles, selected: format.style) { name in
                        model.run { try $0.setStyle(name) }
                    }
                } label: {
                    LabeledContent(String(localized: "Paragraph Style"), value: format.style)
                }
                .accessibilityIdentifier("inspector.style")
            }
        }
        Section {
            NavigationLink {
                NameList(title: String(localized: "Font"), names: model.fonts, selected: format.fontName, searchable: true) { name in
                    model.run { try $0.setFontName(name) }
                }
            } label: {
                LabeledContent(String(localized: "Font"), value: format.fontName)
            }
            .accessibilityIdentifier("inspector.font")
            Stepper(value: Binding(get: { format.fontSize }, set: { size in model.run { try $0.setFontSize(size) } }), in: 1...409, step: 1) {
                LabeledContent(String(localized: "Size"), value: format.fontSize > 0 ? "\(format.fontSize.formatted()) pt" : "")
            }
            .accessibilityIdentifier("inspector.size")
            HStack(spacing: 8) {
                StyleToggle(String(localized: "Bold"), "bold", id: "inspector.bold", on: model.toolbar?.bold == true) { on in
                    model.run { try $0.setBold(on) }
                }
                StyleToggle(String(localized: "Italic"), "italic", id: "inspector.italic", on: model.toolbar?.italic == true) { on in
                    model.run { try $0.setItalic(on) }
                }
                StyleToggle(String(localized: "Underline"), "underline", id: "inspector.underline", on: model.toolbar?.underline == true) { on in
                    model.run { try $0.setUnderline(on) }
                }
                StyleToggle(String(localized: "Strikethrough"), "strikethrough", id: "inspector.strikethrough", on: format.strikeout) { on in
                    model.run { try $0.setStrikeout(on) }
                }
            }
        }
        Section(String(localized: "Text Color")) {
            Swatches(colors: model.colors, selected: format.color, none: String(localized: "Automatic"), id: "inspector.color") { color in
                model.run { try $0.setTextColor(color) }
            }
        }
        if model.state?.sheet == nil {
            Section(String(localized: "Highlight")) {
                Swatches(colors: highlightColors, selected: format.highlight, none: String(localized: "None"), id: "inspector.highlight") { color in
                    model.run { try $0.setHighlight(color) }
                }
            }
        } else if model.state?.drawings.isEmpty == true {
            CellAlignmentSections(model: model)
        }
    }
}

/// Word's highlight colors, which docx keeps
private let highlightColors = ["FFFF00", "00FF00", "00FFFF", "FF00FF", "0000FF", "FF0000", "000080", "008080", "008000",
                               "800080", "800000", "808000", "808080", "C0C0C0", "000000"]

// MARK: - Paragraph

private struct ParagraphPanel: View {
    let model: InspectorModel

    private static let alignments: [(EditorsKit.Alignment, String, String)] = [
        (.left, "text.alignleft", String(localized: "Left")), (.center, "text.aligncenter", String(localized: "Center")),
        (.right, "text.alignright", String(localized: "Right")), (.justify, "text.justify", String(localized: "Justify"))
    ]
    private static let lineSpacings = [1.0, 1.15, 1.5, 2.0, 2.5, 3.0]

    var body: some View {
        let format = model.format
        Section {
            Picker(String(localized: "Alignment"), selection: Binding(
                get: { model.toolbar?.alignment?.rawValue ?? -1 },
                set: { value in if let alignment = EditorsKit.Alignment(rawValue: value) { model.run { try $0.setAlignment(alignment) } } }
            )) {
                ForEach(Self.alignments, id: \.0) { alignment, icon, title in
                    Label(title, systemImage: icon).labelStyle(.iconOnly).tag(alignment.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("inspector.alignment")
        }
        Section(String(localized: "Lists")) {
            Picker(String(localized: "List"), selection: Binding(
                get: { format.list },
                // -1 removes the list
                set: { list in model.run { try $0.setList(type: max(list, 0), subtype: list < 0 ? -1 : 1) } }
            )) {
                Text(String(localized: "None")).tag(-1)
                Label(String(localized: "Bullets"), systemImage: "list.bullet").tag(0)
                Label(String(localized: "Numbers"), systemImage: "list.number").tag(1)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("inspector.list")
            HStack {
                Text(String(localized: "Indent"))
                Spacer()
                Button(String(localized: "Decrease Indent"), systemImage: "decrease.indent") { model.run { try $0.indent(false) } }
                    .accessibilityIdentifier("inspector.outdent")
                Button(String(localized: "Increase Indent"), systemImage: "increase.indent") { model.run { try $0.indent(true) } }
                    .accessibilityIdentifier("inspector.indent")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
        }
        Section(String(localized: "Spacing")) {
            Picker(String(localized: "Line Spacing"), selection: Binding(
                get: { format.lineRule == 1 ? format.line : -1 },
                set: { line in model.run { try $0.setLineSpacing(rule: 1, value: line) } }
            )) {
                if format.lineRule != 1 { Text(String(localized: "Custom")).tag(-1.0) }
                ForEach(Self.lineSpacings, id: \.self) { Text($0.formatted()).tag($0) }
            }
            .accessibilityIdentifier("inspector.lineSpacing")
            PointStepper(title: String(localized: "Before Paragraph"), mm: format.spacingBefore, id: "inspector.spaceBefore") { mm in
                model.run { try $0.setParagraphSpacing(beforeMm: mm, afterMm: format.spacingAfter) }
            }
            PointStepper(title: String(localized: "After Paragraph"), mm: format.spacingAfter, id: "inspector.spaceAfter") { mm in
                model.run { try $0.setParagraphSpacing(beforeMm: format.spacingBefore, afterMm: mm) }
            }
        }
    }
}

/// Spacing in mm, shown and stepped in points (6 pt), as Pages does
private struct PointStepper: View {
    let title: String, mm: Double, id: String
    let set: (Double) -> Void

    var body: some View {
        let points = max(mm, 0) * 72 / 25.4
        Stepper {
            LabeledContent(title, value: "\(Int(points.rounded())) pt")
        } onIncrement: {
            set(((points / 6).rounded(.down) + 1) * 6 * 25.4 / 72)
        } onDecrement: {
            set(max(((points / 6).rounded(.up) - 1) * 6, 0) * 25.4 / 72)
        }
        .accessibilityIdentifier(id)
    }
}

// MARK: - Table, shape, picture, chart

private struct TablePanel: View {
    let model: InspectorModel

    private static let actions: [(TableAction, String, String)] = [
        (.rowAbove, "arrow.up.to.line", String(localized: "Add Row Above")),
        (.rowBelow, "arrow.down.to.line", String(localized: "Add Row Below")),
        (.columnLeft, "arrow.left.to.line", String(localized: "Add Column Before")),
        (.columnRight, "arrow.right.to.line", String(localized: "Add Column After")),
        (.merge, "rectangle.compress.vertical", String(localized: "Merge Cells")),
        (.split, "rectangle.split.2x1", String(localized: "Split Cell")),
        (.deleteRow, "minus.rectangle", String(localized: "Delete Row")),
        (.deleteColumn, "minus.rectangle.portrait", String(localized: "Delete Column")),
        (.deleteTable, "trash", String(localized: "Delete Table"))
    ]

    private static let sides: [(TableBorderSide, String)] = [
        (.top, String(localized: "Top")), (.bottom, String(localized: "Bottom")), (.left, String(localized: "Left")),
        (.right, String(localized: "Right")), (.insideH, String(localized: "Inside Horizontal")), (.insideV, String(localized: "Inside Vertical"))
    ]

    @State private var styleNames: [String: String] = [:]

    var body: some View {
        if let table = model.format.table {
            Section {
                NavigationLink {
                    PreviewGrid(model: model, kind: "tableStyles", title: String(localized: "Table Style"), width: 100,
                                selected: { model.format.table?.style }) { id in
                        model.run { try $0.setTableStyle(id) }
                    }
                } label: {
                    LabeledContent(String(localized: "Table Style"), value: styleNames[table.style] ?? "")
                }
                .accessibilityIdentifier("inspector.table.style")
            }
            .task(id: table.style) { await loadStyleNames() }
        }
        Section {
            ForEach(Self.actions, id: \.0) { action, icon, title in
                Button(title, systemImage: icon) { model.run { try $0.tableAction(action) } }
                    .foregroundStyle(action == .deleteTable ? .red : .primary)
                    .accessibilityIdentifier("inspector.table.\(action.rawValue)")
            }
        }
        if let table = model.format.table {
            // ponytail: shown only, the engine has no commands to set cell fills and borders yet
            Section(String(localized: "Cells")) {
                LabeledContent(String(localized: "Fill")) { ColorValue(color: table.cellFill) }
                    .accessibilityIdentifier("inspector.table.fill")
            }
            Section(String(localized: "Borders")) {
                ForEach(Self.sides, id: \.0) { side, title in
                    LabeledContent(title) { ColorValue(color: table.borders[side]?.color ?? "", widthMm: table.borders[side]?.widthMm) }
                        .accessibilityIdentifier("inspector.table.border.\(side.rawValue)")
                }
            }
        }
    }

    private func loadStyleNames() async {
        guard styleNames.isEmpty else { return }
        let previews: [EditorsKit.Preview] = await withCheckedContinuation { continuation in
            model.query { continuation.resume(returning: (try? $0?.previews("tableStyles")) ?? []) }
        }
        styleNames = Dictionary(previews.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
}

/// A color of the selection: "RRGGBB", "" for none, nil when the selected parts differ; a border's width
private struct ColorValue: View {
    let color: String?
    var widthMm: Double?

    var body: some View {
        if let color, !color.isEmpty {
            HStack {
                if let widthMm { Text("\((widthMm * 72 / 25.4).formatted(.number.precision(.fractionLength(0...1)))) pt") }
                Circle().fill(Color(hex: color)).overlay(Circle().strokeBorder(Color(.separator))).frame(width: 22, height: 22)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityValue(color)
        } else {
            Text(color == nil ? String(localized: "Mixed") : String(localized: "None"))
        }
    }
}

/// Pictures of the engine's choices (table styles, designs) to pick from
struct PreviewGrid: View {
    let model: InspectorModel
    let kind: String, title: String, width: CGFloat
    /// The id of the current choice, if the engine knows it
    var selected: () -> String? = { nil }
    let pick: (String) -> Void
    @State private var items: [PreviewImage]?

    var body: some View {
        ScrollView {
            if let items {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: width), spacing: 12)], spacing: 12) {
                    ForEach(items) { item in
                        let isSelected = item.id == selected()
                        Button { pick(item.id) } label: {
                            VStack(spacing: 4) {
                                Group {
                                    if let image = item.image { Image(uiImage: image).resizable().scaledToFit() } else { Color.white.aspectRatio(1.4, contentMode: .fit) }
                                }
                                .clipShape(.rect(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(isSelected ? Color.accentColor : Color(.separator), lineWidth: isSelected ? 3 : 0.5))
                                Text(item.preview.name).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.preview.name)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("inspector.\(kind).\(item.id)")
                    }
                }
                .padding()
            } else {
                ProgressView().padding()
            }
        }
        .navigationTitle(title)
        .task {
            guard items == nil else { return }
            items = await withCheckedContinuation { continuation in model.previews(kind, width) { continuation.resume(returning: $0) } }
        }
    }
}

private struct DrawingPanel: View {
    let model: InspectorModel

    private static let charts: [(ChartType, String, String)] = [
        (.bar, "chart.bar", String(localized: "Column")), (.horizontalBar, "chart.bar.xaxis", String(localized: "Bar")),
        (.line, "chart.xyaxis.line", String(localized: "Line")), (.area, "chart.line.uptrend.xyaxis", String(localized: "Area")),
        (.pie, "chart.pie", String(localized: "Pie")), (.doughnut, "circle.circle", String(localized: "Doughnut")),
        (.scatter, "chart.dots.scatter", String(localized: "Scatter"))
    ]
    private static let order: [(DrawingOrder, String, String)] = [
        (.toFront, "square.3.layers.3d.top.filled", String(localized: "Bring to Front")),
        (.forward, "square.2.layers.3d.top.filled", String(localized: "Bring Forward")),
        (.backward, "square.2.layers.3d.bottom.filled", String(localized: "Send Backward")),
        (.toBack, "square.3.layers.3d.bottom.filled", String(localized: "Send to Back"))
    ]

    var body: some View {
        if let chart = model.state?.chart {
            Section(String(localized: "Chart Type")) {
                ForEach(Self.charts, id: \.0) { type, icon, title in
                    Button { model.run { try $0.setChartType(type.rawValue) } } label: {
                        HStack {
                            Label(title, systemImage: icon)
                            Spacer()
                            if chart.type == type.rawValue { Image(systemName: "checkmark") }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
        // Pictures have no fill or outline of their own
        if let drawing = model.drawing, drawing.fill != nil || drawing.outline != nil {
            Section(String(localized: "Fill")) {
                Swatches(colors: model.colors, selected: drawing.fill ?? "", none: String(localized: "None"), id: "inspector.fill") { color in
                    model.run { try $0.setShapeFill(color) }
                }
            }
            Section(String(localized: "Border")) {
                Swatches(colors: model.colors, selected: drawing.outline ?? "", none: String(localized: "None"), id: "inspector.outline") { color in
                    model.run { try $0.setShapeOutline(color, widthMm: drawing.outlineWidthMm ?? 0.75, dash: drawing.outlineDash) }
                }
            }
        }
        Section(String(localized: "Arrange")) {
            ForEach(Self.order, id: \.0) { order, icon, title in
                Button(title, systemImage: icon) { model.run { try $0.arrange(order) } }
                    .foregroundStyle(.primary)
            }
            Button(String(localized: "Delete"), systemImage: "trash", role: .destructive) { model.run { try $0.deleteSelection() } }
                .accessibilityIdentifier("inspector.delete")
        }
    }
}

// MARK: - Controls

/// Bold, italic, ...: a button that shows whether it is on, as Pages' are
private struct StyleToggle: View {
    let title: String, icon: String, id: String, on: Bool
    let set: (Bool) -> Void

    init(_ title: String, _ icon: String, id: String, on: Bool, set: @escaping (Bool) -> Void) {
        self.title = title; self.icon = icon; self.id = id; self.on = on; self.set = set
    }

    var body: some View {
        Button { set(!on) } label: {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderless)
        .background(on ? Color.accentColor.opacity(0.2) : Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
        .foregroundStyle(on ? Color.accentColor : .primary)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// A row of colors ("RRGGBB") with "none" first ("" for the commands)
struct Swatches: View {
    let colors: [String], selected: String, none: String, id: String
    let pick: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                swatch(nil)
                ForEach(colors, id: \.self) { swatch($0) }
            }
            .padding(.vertical, 4)
        }
    }

    private func swatch(_ color: String?) -> some View {
        let isSelected = (color ?? "").caseInsensitiveCompare(selected) == .orderedSame
        return Button { pick(color) } label: {
            Circle()
                .fill(color.map(Color.init(hex:)) ?? Color(.systemBackground))
                .overlay {
                    if color == nil { Image(systemName: "line.diagonal").foregroundStyle(.red) }
                }
                .overlay(Circle().strokeBorder(Color(.separator)))
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color ?? none)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(id).\(color ?? "none")")
    }
}

/// Fonts and styles to choose from, the current one checked
struct NameList: View {
    let title: String, names: [String], selected: String
    var searchable = false
    let pick: (String) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let shown = search.isEmpty ? names : names.filter { $0.localizedCaseInsensitiveContains(search) }
        List(shown, id: \.self) { name in
            Button {
                pick(name)
                dismiss()
            } label: {
                HStack {
                    Text(name).foregroundStyle(.primary)
                    Spacer()
                    if name == selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
            }
        }
        .navigationTitle(title)
        .modifier(Searchable(on: searchable, text: $search))
    }
}

private struct Searchable: ViewModifier {
    let on: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if on { content.searchable(text: $text) } else { content }
    }
}

extension Color {
    /// "RRGGBB"
    init(hex: String) {
        let value = Int(hex, radix: 16) ?? 0
        self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
#endif
