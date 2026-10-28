// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import PhotosUI
import SwiftUI

/// The insert popover, like Pages' "+": a table, a shape, a picture or a chart at the cursor.
struct InsertView: View {

    enum Tab: Hashable { case table, shape, picture, chart }

    let model: InspectorModel
    /// A picture's data from the photo library
    var insertPicture: (Data) -> Void
    var onDone: () -> Void
    @State private var tab = Tab.table
    @State private var rows = 3
    @State private var columns = 3
    @State private var photo: PhotosPickerItem?

    private static let shapes: [(String, String, String)] = [
        ("rect", "rectangle", String(localized: "Rectangle")), ("roundRect", "rectangle.roundedtop", String(localized: "Rounded Rectangle")),
        ("ellipse", "circle", String(localized: "Oval")), ("triangle", "triangle", String(localized: "Triangle")),
        ("diamond", "diamond", String(localized: "Diamond")), ("hexagon", "hexagon", String(localized: "Hexagon")),
        ("star5", "star", String(localized: "Star")), ("rightArrow", "arrow.right", String(localized: "Arrow")),
        ("line", "line.diagonal", String(localized: "Line")), ("wedgeRoundRectCallout", "bubble.left", String(localized: "Callout")),
        ("heart", "heart", String(localized: "Heart")), ("textRect", "character.textbox", String(localized: "Text Box"))
    ]
    private static let charts: [(ChartType, String, String)] = [
        (.bar, "chart.bar", String(localized: "Column")), (.horizontalBar, "chart.bar.xaxis", String(localized: "Bar")),
        (.line, "chart.xyaxis.line", String(localized: "Line")), (.area, "chart.line.uptrend.xyaxis", String(localized: "Area")),
        (.pie, "chart.pie", String(localized: "Pie")), (.doughnut, "circle.circle", String(localized: "Doughnut")),
        (.scatter, "chart.dots.scatter", String(localized: "Scatter"))
    ]

    var body: some View {
        VStack(spacing: 16) {
            Picker(String(localized: "Insert"), selection: $tab) {
                Label(String(localized: "Table"), systemImage: "tablecells").tag(Tab.table)
                Label(String(localized: "Shape"), systemImage: "square.on.circle").tag(Tab.shape)
                Label(String(localized: "Picture"), systemImage: "photo").tag(Tab.picture)
                Label(String(localized: "Chart"), systemImage: "chart.bar").tag(Tab.chart)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("inspector.insert.tabs")

            switch tab {
            case .table: table
            case .shape: grid(Self.shapes.map { ($0.0, $0.1, $0.2) }) { preset in insert { try $0.insertShape(preset) } }
            case .picture: picture
            case .chart: grid(Self.charts.map { (String($0.0.rawValue), $0.1, $0.2) }) { type in
                insert { try $0.insertChart(Int(type) ?? 0) }
            }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(minWidth: 320, minHeight: 340)
    }

    private func insert(_ command: @escaping (EditorSession) throws -> EditorState) {
        model.run(command)
        onDone()
    }

    private var table: some View {
        VStack(spacing: 16) {
            // The table's cells, as many as chosen
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach(0..<rows, id: \.self) { _ in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.3)).frame(height: 14)
                        }
                    }
                }
            }
            .frame(maxWidth: 220)
            .accessibilityHidden(true)
            Stepper(value: $rows, in: 1...20) { LabeledContent(String(localized: "Rows"), value: "\(rows)") }
                .accessibilityIdentifier("inspector.insert.rows")
            Stepper(value: $columns, in: 1...10) { LabeledContent(String(localized: "Columns"), value: "\(columns)") }
                .accessibilityIdentifier("inspector.insert.columns")
            Button(String(localized: "Insert Table")) { insert { [rows, columns] in try $0.insertTable(cols: columns, rows: rows) } }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("inspector.insert.table")
        }
    }

    private var picture: some View {
        PhotosPicker(selection: $photo, matching: .images) {
            Label(String(localized: "Choose from Photos"), systemImage: "photo.on.rectangle")
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("inspector.insert.photo")
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    insertPicture(data)
                    onDone()
                }
            }
        }
    }

    private func grid(_ items: [(String, String, String)], pick: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 12)], spacing: 12) {
            ForEach(items, id: \.0) { id, icon, title in
                Button { pick(id) } label: {
                    Image(systemName: icon)
                        .font(.title)
                        .frame(width: 64, height: 56)
                        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityIdentifier("inspector.insert.\(id)")
            }
        }
    }
}
#endif
