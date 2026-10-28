// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import SwiftUI
import UIKit

/// Frozen columns and rows (`cols` and `rows` of them), moved right and down by `dx` and `dy`
/// points of the page to stay in view.
struct FrozenPanes: Equatable {
    var cols = 0, rows = 0
    var dx: CGFloat = 0, dy: CGFloat = 0
}

/// The selection over a sheet's page (a subview of it, so it scrolls and zooms with it): the
/// selected cells with their handles, the active cell, the text being typed into it, the
/// selected drawings and the cursor in a shape's text. While no cell is edited it is the first
/// responder: keys, typing (which starts editing the active cell or goes into the shape's text
/// being edited), copy and paste go to the sheet editor.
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
    /// Frozen cells show where the panes are (see FrozenPaneView)
    var frozen = FrozenPanes() { didSet { if frozen != oldValue { setNeedsLayout() } } }
    /// The cursor and the selection in the text of a shape being edited
    var textCursor: Cursor? { didSet { setNeedsLayout() } }
    var textSelection: [SelectionArea] = [] { didSet { setNeedsLayout() } }
    /// The text of a shape is edited: the keyboard shows and types into it
    var takesText = false {
        didSet { if takesText != oldValue, isFirstResponder { reloadInputViews() } }
    }

    private let selectionLayer = CAShapeLayer()
    private let activeLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let drawingsLayer = CAShapeLayer()
    private let textCursorLayer = CAShapeLayer()
    private let textSelectionLayer = CAShapeLayer()
    private let editingLabel = UILabel()
    private let noKeyboard = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.zPosition = 1
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        selectionLayer.opacity = 0.12
        textSelectionLayer.opacity = 0.25
        for shape in [activeLayer, drawingsLayer, textCursorLayer] { shape.fillColor = nil }
        for shape in [selectionLayer, activeLayer, handlesLayer, drawingsLayer, textSelectionLayer, textCursorLayer] { layer.addSublayer(shape) }
        editingLabel.backgroundColor = .white
        editingLabel.textColor = .black
        editingLabel.layer.zPosition = 2
        addSubview(editingLabel)
        accessibilityIdentifier = "cells.grid"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The cells' rectangle in the view, within the columns and rows the geometry has; frozen
    /// cells where their pane is, the others not under the panes
    func rect(c1: Int, r1: Int, c2: Int, r2: Int) -> CGRect {
        let cols = geometry.cols, rows = geometry.rows
        guard cols.count > 1, rows.count > 1 else { return .zero }
        let x1 = edge(cols, c1, cell: c1, frozen.cols, frozen.dx), x2 = edge(cols, c2 + 1, cell: c2, frozen.cols, frozen.dx)
        let y1 = edge(rows, r1, cell: r1, frozen.rows, frozen.dy), y2 = edge(rows, r2 + 1, cell: r2, frozen.rows, frozen.dy)
        return CGRect(x: x1, y: y1, width: max(x2 - x1, 0), height: max(y2 - y1, 0))
    }

    /// Where a column's or row's edge shows: frozen ones moved with their pane, the others not under it
    private func edge(_ edges: [Double], _ index: Int, cell: Int, _ frozenCount: Int, _ shift: CGFloat) -> CGFloat {
        let position = edges[min(index, edges.count - 1)] * scale
        guard frozenCount > 0, shift > 0 else { return position }
        return cell < frozenCount ? position + shift : max(position, edges[min(frozenCount, edges.count - 1)] * scale + shift)
    }

    /// The point of the page that shows at a point of the view: in a frozen pane, a frozen cell's
    func pagePoint(_ point: CGPoint) -> CGPoint {
        func unshift(_ value: CGFloat, _ edges: [Double], _ frozenCount: Int, _ shift: CGFloat) -> CGFloat {
            guard frozenCount > 0, shift > 0, value >= shift, value < edges[min(frozenCount, edges.count - 1)] * scale + shift else { return value }
            return value - shift
        }
        return CGPoint(x: unshift(point.x, geometry.cols, frozen.cols, frozen.dx), y: unshift(point.y, geometry.rows, frozen.rows, frozen.dy))
    }

    /// The cell under a point of the view
    func cell(at point: CGPoint) -> (col: Int, row: Int) {
        let point = pagePoint(point)
        return (geometry.columnAt(max(point.x, 0) / scale), geometry.rowAt(max(point.y, 0) / scale))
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
        textCursorLayer.strokeColor = tint
        textCursorLayer.lineWidth = line
        textSelectionLayer.fillColor = tint
        let cursor = CGMutablePath()
        if let textCursor {
            cursor.move(to: CGPoint(x: textCursor.x1 * scale, y: textCursor.y1 * scale))
            cursor.addLine(to: CGPoint(x: textCursor.x2 * scale, y: textCursor.y2 * scale))
        }
        textCursorLayer.path = cursor
        let selected = CGMutablePath()
        for area in textSelection {
            let corners = stride(from: 0, to: area.points.count - 1, by: 2).map { CGPoint(x: area.points[$0] * scale, y: area.points[$0 + 1] * scale) }
            if corners.count > 2 { selected.addLines(between: corners + [corners[0]]) }
        }
        textSelectionLayer.path = selected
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
    override var inputView: UIView? { takesText ? nil : noKeyboard }
    var hasText: Bool { takesText }
    var autocorrectionType = UITextAutocorrectionType.no
    func insertText(_ text: String) { editor?.typed(text) }
    func deleteBackward() { editor?.clear() }

    override var undoManager: UndoManager? { editor?.undoManager }

    override var keyCommands: [UIKeyCommand]? { takesText ? Self.keyCommands : Self.keyCommands.filter { $0.input != UIKeyCommand.inputEscape } }

    /// Arrows move the selection (with Shift extend it), Tab and Return move to the next cell; in
    /// a shape's text they are the text's keys (with their web key codes), Escape leaves it
    private static let keyCommands: [UIKeyCommand] = {
        func command(_ input: String, _ flags: UIKeyModifierFlags, _ move: (Int, Int), _ keyCode: Int) -> UIKeyCommand {
            let command = UIKeyCommand(title: "", action: #selector(keyPressed), input: input, modifierFlags: flags,
                                       propertyList: [move.0, move.1, flags.contains(.shift) && !["\t", "\r"].contains(input), keyCode])
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        let arrows = [(UIKeyCommand.inputLeftArrow, (-1, 0), 37), (UIKeyCommand.inputRightArrow, (1, 0), 39),
                      (UIKeyCommand.inputUpArrow, (0, -1), 38), (UIKeyCommand.inputDownArrow, (0, 1), 40)]
        return arrows.flatMap { input, move, keyCode in [command(input, [], move, keyCode), command(input, .shift, move, keyCode)] }
            + [command("\t", [], (1, 0), 9), command("\t", .shift, (-1, 0), 9), command("\r", [], (0, 1), 13), command("\r", .shift, (0, -1), 13),
               command(UIKeyCommand.inputEscape, [], (0, 0), 27)]
            + [UIKeyCommand(input: UIKeyCommand.inputDelete, modifierFlags: [], action: #selector(deletePressed))]
    }()

    @objc private func keyPressed(_ command: UIKeyCommand) {
        guard let values = command.propertyList as? [Any], let dCol = values[0] as? Int, let dRow = values[1] as? Int,
              let extend = values[2] as? Bool, let keyCode = values[3] as? Int else { return }
        if takesText {
            editor?.textKey(keyCode, shift: command.modifierFlags.contains(.shift))
        } else if keyCode != 27 {
            editor?.move(dCol, dRow, extend: extend)
        }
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
    /// A column or row being resized: its end moved by `delta`, the next ones with it
    var resize: (index: Int, delta: CGFloat)? { didSet { setNeedsDisplay() } }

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
        for var item in items where item.end - item.start > 0.5 {
            if let resize, item.index >= resize.index {
                item.end += resize.delta
                if item.index > resize.index { item.start += resize.delta }
            }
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

/// A frozen part of the sheet's page over the page, moved to stay in view as Numbers' header rows
/// and columns do: the part of the page's base image and its own tiles of it, a line at its
/// right and bottom edges.
final class FrozenPaneView: UIView {

    private var tiles: TilesView?
    private let line = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .white
        // Over the page's tiles, below the selection
        layer.zPosition = 0.5
        line.strokeColor = UIColor.gray.cgColor
        line.fillColor = nil
        layer.addSublayer(line)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows `source`, a part of the page, at `origin` of the page
    func show(_ page: PageView, _ source: CGRect, at origin: CGPoint, lineWidth: CGFloat) {
        let size = page.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        if tiles?.bounds.size != size {
            tiles?.removeFromSuperview()
            let tiles = TilesView(document: page.document, page: Int32(page.page), frame: page.bounds)
            insertSubview(tiles, at: 0)
            self.tiles = tiles
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = CGRect(origin: origin, size: source.size)
        tiles?.frame.origin = CGPoint(x: -source.minX, y: -source.minY)
        layer.contents = page.layer.contents
        layer.contentsRect = CGRect(x: source.minX / size.width, y: source.minY / size.height,
                                    width: source.width / size.width, height: source.height / size.height)
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: bounds.maxX, y: 0), CGPoint(x: bounds.maxX, y: bounds.maxY), CGPoint(x: 0, y: bounds.maxY)])
        line.path = path
        line.lineWidth = lineWidth
        CATransaction.commit()
    }

    /// The page changed: its tiles are drawn again
    func redraw() { tiles?.setNeedsDisplay() }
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
