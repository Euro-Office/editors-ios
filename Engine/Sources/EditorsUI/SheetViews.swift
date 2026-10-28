// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import SwiftUI
import UIKit

/// The selection over a sheet's page (a subview of it, so it scrolls and zooms with it): the
/// selected cells with their handles, the active cell, the text being typed into it and the
/// selected drawings. While no cell is edited it is the first responder: keys, typing (which
/// starts editing the active cell), copy and paste go to the sheet editor.
final class SheetGridView: UIView, UIKeyInput {

    weak var editor: SheetEditor?
    /// Points per millimeter of the page at zoom 1
    var scale: CGFloat = 1
    /// The canvas' zoom, for lines of the same width at any zoom
    var zoom: CGFloat = 1 { didSet { setNeedsLayout() } }
    var geometry = SheetGeometry(cols: [0], rows: [0]) { didSet { setNeedsLayout() } }
    var sheet: SheetState? { didSet { setNeedsLayout() } }
    var drawings: [DrawingFrame] = [] { didSet { setNeedsLayout() } }
    /// Text typed into the active cell and not entered yet, shown over it
    var editingText: String? { didSet { setNeedsLayout() } }

    private let selectionLayer = CAShapeLayer()
    private let activeLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let drawingsLayer = CAShapeLayer()
    private let editingLabel = UILabel()
    private let noKeyboard = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.zPosition = 1
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        selectionLayer.opacity = 0.12
        for shape in [activeLayer, drawingsLayer] { shape.fillColor = nil }
        for shape in [selectionLayer, activeLayer, handlesLayer, drawingsLayer] { layer.addSublayer(shape) }
        editingLabel.backgroundColor = .white
        editingLabel.textColor = .black
        editingLabel.layer.zPosition = 2
        addSubview(editingLabel)
        accessibilityIdentifier = "cells.grid"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The cells' rectangle in the view, within the columns and rows the geometry has
    func rect(c1: Int, r1: Int, c2: Int, r2: Int) -> CGRect {
        let cols = geometry.cols, rows = geometry.rows
        guard cols.count > 1, rows.count > 1 else { return .zero }
        let x1 = cols[min(c1, cols.count - 1)], x2 = cols[min(c2 + 1, cols.count - 1)]
        let y1 = rows[min(r1, rows.count - 1)], y2 = rows[min(r2 + 1, rows.count - 1)]
        return CGRect(x: x1 * scale, y: y1 * scale, width: (x2 - x1) * scale, height: (y2 - y1) * scale)
    }

    /// The cell under a point of the view
    func cell(at point: CGPoint) -> (col: Int, row: Int) {
        (geometry.columnAt(max(point.x, 0) / scale), geometry.rowAt(max(point.y, 0) / scale))
    }

    var selectionRect: CGRect? { sheet.map { rect(c1: $0.c1, r1: $0.r1, c2: $0.c2, r2: $0.r2) } }

    /// The selection's handles: its top left and bottom right corners
    var handles: [CGPoint] {
        guard let selection = selectionRect, drawings.isEmpty else { return [] }
        return [CGPoint(x: selection.minX, y: selection.minY), CGPoint(x: selection.maxX, y: selection.maxY)]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tint = tintColor.cgColor, line = 2 / zoom
        selectionLayer.fillColor = tint
        activeLayer.strokeColor = tint
        activeLayer.lineWidth = line
        handlesLayer.fillColor = UIColor.white.cgColor
        handlesLayer.strokeColor = tint
        handlesLayer.lineWidth = line
        drawingsLayer.strokeColor = tint
        drawingsLayer.lineWidth = line / 2

        let shown = drawings.isEmpty ? sheet : nil
        let selection = shown.map { rect(c1: $0.c1, r1: $0.r1, c2: $0.c2, r2: $0.r2) }
        selectionLayer.path = selection.flatMap { $0.width > 0 && $0.height > 0 && shown?.isSingleCell == false ? CGPath(rect: $0, transform: nil) : nil }
        activeLayer.path = shown.map { CGPath(rect: rect(c1: $0.col, r1: $0.row, c2: $0.col, r2: $0.row), transform: nil) }
        let handles = CGMutablePath()
        let radius = 5 / zoom
        for point in self.handles { handles.addEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)) }
        handlesLayer.path = handles
        let frames = CGMutablePath()
        for drawing in drawings {
            let corners = stride(from: 0, to: drawing.points.count - 1, by: 2).map {
                CGPoint(x: drawing.points[$0] * scale, y: drawing.points[$0 + 1] * scale)
            }
            if corners.count > 2 { frames.addLines(between: corners + [corners[0]]) }
            for corner in corners { frames.addEllipse(in: CGRect(x: corner.x - radius, y: corner.y - radius, width: 2 * radius, height: 2 * radius)) }
        }
        drawingsLayer.path = frames
        CATransaction.commit()

        // Typed text over the active cell, as wide as it needs
        editingLabel.isHidden = editingText == nil || shown == nil
        if let text = editingText, let sheet = shown {
            let cell = rect(c1: sheet.col, r1: sheet.row, c2: sheet.col, r2: sheet.row)
            editingLabel.font = .systemFont(ofSize: max(cell.height * 0.6, 4))
            editingLabel.text = text
            let width = max(cell.width, editingLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: cell.height)).width + 4)
            editingLabel.frame = CGRect(x: cell.minX, y: cell.minY, width: width, height: cell.height).insetBy(dx: line / 2, dy: line / 2)
        }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsLayout()
    }

    // MARK: - Keys (UIKeyInput), no on-screen keyboard

    override var canBecomeFirstResponder: Bool { editor != nil }
    override var inputView: UIView? { noKeyboard }
    var hasText: Bool { false }
    var autocorrectionType = UITextAutocorrectionType.no
    func insertText(_ text: String) { editor?.typed(text) }
    func deleteBackward() { editor?.clear() }

    override var undoManager: UndoManager? { editor?.undoManager }

    override var keyCommands: [UIKeyCommand]? { Self.keyCommands }

    /// Arrows move the selection (with Shift extend it), Tab and Return move to the next cell
    private static let keyCommands: [UIKeyCommand] = {
        func command(_ input: String, _ flags: UIKeyModifierFlags, _ move: (Int, Int)) -> UIKeyCommand {
            let command = UIKeyCommand(title: "", action: #selector(keyPressed), input: input, modifierFlags: flags,
                                       propertyList: [move.0, move.1, flags.contains(.shift) && !["\t", "\r"].contains(input)])
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        let arrows = [(UIKeyCommand.inputLeftArrow, (-1, 0)), (UIKeyCommand.inputRightArrow, (1, 0)),
                      (UIKeyCommand.inputUpArrow, (0, -1)), (UIKeyCommand.inputDownArrow, (0, 1))]
        return arrows.flatMap { input, move in [command(input, [], move), command(input, .shift, move)] }
            + [command("\t", [], (1, 0)), command("\t", .shift, (-1, 0)), command("\r", [], (0, 1)), command("\r", .shift, (0, -1))]
            + [UIKeyCommand(input: UIKeyCommand.inputDelete, modifierFlags: [], action: #selector(deletePressed))]
    }()

    @objc private func keyPressed(_ command: UIKeyCommand) {
        guard let values = command.propertyList as? [Any], let dCol = values[0] as? Int, let dRow = values[1] as? Int,
              let extend = values[2] as? Bool else { return }
        editor?.move(dCol, dRow, extend: extend)
    }

    @objc private func deletePressed() { editor?.clear() }

    // MARK: - Edit menu and Command-X, C, V

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        [#selector(cut(_:)), #selector(copy(_:)), #selector(paste(_:)), #selector(delete(_:))].contains(action)
    }

    override func cut(_ sender: Any?) { editor?.copySelection(cut: true) }
    override func copy(_ sender: Any?) { editor?.copySelection(cut: false) }
    override func paste(_ sender: Any?) { editor?.paste() }
    override func delete(_ sender: Any?) { editor?.clear() }
}

/// Column letters above the sheet or row numbers beside it, at the columns' and rows' places
/// on the screen; the selected ones highlighted.
final class SheetHeaderView: UIView {

    let columns: Bool
    /// The visible columns or rows: index and extent along the axis, in the view's coordinates
    var items: [(index: Int, start: CGFloat, end: CGFloat)] = [] { didSet { setNeedsDisplay() } }
    var selected: ClosedRange<Int>? { didSet { setNeedsDisplay() } }

    init(columns: Bool) {
        self.columns = columns
        super.init(frame: .zero)
        isOpaque = true
        contentMode = .redraw
        accessibilityIdentifier = columns ? "cells.columnHeaders" : "cells.rowHeaders"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ rect: CGRect) {
        UIColor.secondarySystemBackground.setFill()
        fill(bounds)
        let separator = UIColor.separator, font = UIFont.systemFont(ofSize: 11, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        for item in items where item.end - item.start > 0.5 {
            let cell = columns ? CGRect(x: item.start, y: 0, width: item.end - item.start, height: bounds.height)
                : CGRect(x: 0, y: item.start, width: bounds.width, height: item.end - item.start)
            let isSelected = selected?.contains(item.index) == true
            if isSelected {
                tintColor.withAlphaComponent(0.2).setFill()
                fill(cell)
            }
            separator.setFill()
            fill(columns ? CGRect(x: cell.maxX - 0.5, y: 0, width: 0.5, height: cell.height)
                       : CGRect(x: 0, y: cell.maxY - 0.5, width: cell.width, height: 0.5))
            let title = columns ? CellNames.column(item.index) : String(item.index + 1)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .paragraphStyle: paragraph, .foregroundColor: isSelected ? tintColor! : UIColor.secondaryLabel
            ]
            let height = font.lineHeight
            guard cell.width > 8, cell.height > height / 2 else { continue }
            (title as NSString).draw(in: CGRect(x: cell.minX, y: cell.midY - height / 2, width: cell.width, height: height), withAttributes: attributes)
        }
        separator.setFill()
        fill(columns ? CGRect(x: 0, y: bounds.maxY - 0.5, width: bounds.width, height: 0.5)
                   : CGRect(x: bounds.maxX - 0.5, y: 0, width: 0.5, height: bounds.height))
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplay()
    }

    /// Blended, as the colors are translucent (UIRectFill copies)
    private func fill(_ rect: CGRect) { UIBezierPath(rect: rect).fill() }
}

/// The formula bar's field: Tab and Shift-Tab move to the next cell, Escape cancels.
final class FormulaField: UITextField {
    var onMove: ((_ dCol: Int, _ dRow: Int) -> Void)?
    var onCancel: (() -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        let commands = [UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(tab)),
                        UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(backTab)),
                        UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(up)),
                        UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func tab() { onMove?(1, 0) }
    @objc private func backTab() { onMove?(-1, 0) }
    @objc private func up() { onMove?(0, -1) }
    @objc private func escape() { onCancel?() }
}

/// Functions to insert: the common ones first, all of the engine's below, searchable.
struct FunctionList: View {
    let functions: [String]
    let pick: (String) -> Void
    let onCancel: () -> Void
    @State private var search = ""

    static let common = ["SUM", "AVERAGE", "COUNT", "COUNTA", "MIN", "MAX", "IF", "ROUND", "SUMIF", "COUNTIF",
                         "VLOOKUP", "XLOOKUP", "CONCAT", "TODAY", "NOW"]

    var body: some View {
        NavigationStack {
            let matches = search.isEmpty ? functions : functions.filter { $0.localizedCaseInsensitiveContains(search) }
            List {
                if search.isEmpty {
                    Section(String(localized: "Common")) {
                        ForEach(Self.common.filter(functions.contains), id: \.self, content: row)
                    }
                }
                Section(String(localized: "All Functions")) {
                    ForEach(matches, id: \.self, content: row)
                }
            }
            .searchable(text: $search)
            .navigationTitle(String(localized: "Functions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                }
            }
        }
        .accessibilityIdentifier("cells.functions")
    }

    private func row(_ name: String) -> some View {
        Button(name) { pick(name) }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("cells.function.\(name)")
    }
}
#endif
