// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import SwiftUI

/// The format inspector's Cell tab, as Numbers': the selected cells' data format, fill, borders
/// and merging.
struct CellPanel: View {
    let model: InspectorModel

    private static let formats: [(NumberFormatType, String)] = [
        (.general, String(localized: "Automatic")), (.number, String(localized: "Number")),
        (.currency, String(localized: "Currency")), (.accounting, String(localized: "Accounting")),
        (.percent, String(localized: "Percentage")), (.scientific, String(localized: "Scientific")),
        (.fraction, String(localized: "Fraction")), (.date, String(localized: "Date")),
        (.longDate, String(localized: "Long Date")), (.time, String(localized: "Time")), (.text, String(localized: "Text"))
    ]
    private static let borders: [(CellBorders, String, String)] = [
        (.all, "square.grid.2x2", String(localized: "All Borders")), (.outer, "square", String(localized: "Outside Borders")),
        (.inner, "plus", String(localized: "Inside Borders")), (.left, "square.lefthalf.filled", String(localized: "Left Border")),
        (.top, "square.tophalf.filled", String(localized: "Top Border")), (.right, "square.righthalf.filled", String(localized: "Right Border")),
        (.bottom, "square.bottomhalf.filled", String(localized: "Bottom Border")), (.none, "square.dashed", String(localized: "No Borders"))
    ]

    var body: some View {
        let cell = model.state?.sheet?.cellFormat ?? CellFormat()
        Section(String(localized: "Data Format")) {
            Picker(String(localized: "Format"), selection: Binding(
                get: { cell.numFormatType },
                set: { type in if let format = NumberFormatType(rawValue: type) { model.run { try $0.setNumberFormatType(format) } } }
            )) {
                if NumberFormatType(rawValue: cell.numFormatType) == nil { Text(String(localized: "Custom")).tag(cell.numFormatType) }
                ForEach(Self.formats, id: \.0) { Text($0.1).tag($0.0.rawValue) }
            }
            .accessibilityIdentifier("inspector.numberFormat")
            HStack {
                Text(String(localized: "Decimals"))
                Spacer()
                Button(String(localized: "Fewer Decimals"), systemImage: "minus") { model.run { try $0.changeDecimals(more: false) } }
                    .accessibilityIdentifier("inspector.decimals.fewer")
                Button(String(localized: "More Decimals"), systemImage: "plus") { model.run { try $0.changeDecimals(more: true) } }
                    .accessibilityIdentifier("inspector.decimals.more")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
        }
        Section(String(localized: "Fill")) {
            Swatches(colors: model.colors, selected: cell.fill, none: String(localized: "None"), id: "inspector.cellFill") { color in
                model.run { try $0.setCellFill(color) }
            }
        }
        Section(String(localized: "Borders")) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                ForEach(Self.borders, id: \.0) { borders, icon, title in
                    Button { model.run { try $0.setBorders(borders) } } label: {
                        Image(systemName: icon)
                            .font(.title3)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("inspector.borders.\(borders.rawValue)")
                }
            }
            .padding(.vertical, 4)
        }
        Section {
            Toggle(String(localized: "Merge Cells"), isOn: Binding(get: { cell.merged }, set: { on in model.run { try $0.setMerge(on) } }))
                .accessibilityIdentifier("inspector.merge")
        }
    }
}

/// The Text tab's alignment of the selected cells: horizontal, vertical and wrapping.
struct CellAlignmentSections: View {
    let model: InspectorModel

    private static let alignments: [(EditorsKit.Alignment, String, String)] = [
        (.left, "text.alignleft", String(localized: "Left")), (.center, "text.aligncenter", String(localized: "Center")),
        (.right, "text.alignright", String(localized: "Right")), (.justify, "text.justify", String(localized: "Justify"))
    ]
    private static let verticals: [(CellVerticalAlignment, String, String)] = [
        (.top, "align.vertical.top", String(localized: "Top")), (.center, "align.vertical.center", String(localized: "Middle")),
        (.bottom, "align.vertical.bottom", String(localized: "Bottom"))
    ]

    var body: some View {
        let cell = model.state?.sheet?.cellFormat ?? CellFormat()
        Section(String(localized: "Alignment")) {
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
            Picker(String(localized: "Vertical Alignment"), selection: Binding(
                get: { cell.verticalAlign },
                set: { value in if let alignment = CellVerticalAlignment(rawValue: value) { model.run { try $0.setVerticalAlign(alignment) } } }
            )) {
                ForEach(Self.verticals, id: \.0) { alignment, icon, title in
                    Label(title, systemImage: icon).labelStyle(.iconOnly).tag(alignment.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("inspector.verticalAlignment")
            Toggle(String(localized: "Wrap Text"), isOn: Binding(get: { cell.wrap }, set: { on in model.run { try $0.setWrap(on) } }))
                .accessibilityIdentifier("inspector.wrap")
        }
    }
}
#endif
