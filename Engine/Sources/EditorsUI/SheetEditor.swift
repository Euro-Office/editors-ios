// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Spreadsheets, as in Numbers: the canvas shows the sheet as one page, this adds what is around
/// it. Column and row headers stay at the edges (a tap selects a column or row, dragging selects
/// more, a tap on a selected one shows its menu, dragging a selected one's edge resizes, a double
/// tap on it fits a column), frozen rows and columns stay in view (`FrozenPaneView`), the sheet
/// tabs at the bottom (a tap switches, the active one's menu renames, duplicates, moves, hides
/// and deletes; "+" adds one).
///
/// While editing, a tap selects a cell (a tap on the selection shows the edit menu), dragging
/// its handles or a long press and drag extends the selection, a double tap or typing edits the
/// active cell in the formula bar above the sheet: Return and Tab enter the text and move to the
/// next cell, the checkmark enters it, Escape and the cross drop it. While a formula is typed, a
/// tap on a cell inserts its reference. Pictures, shapes and charts are selected by a tap and
/// moved and resized by a long press and drag (`touchDrawing`); a tap into a selected shape's
/// text edits it with the keyboard (the grid takes the keys, see SheetGridView).
@MainActor
final class SheetEditor: NSObject, UIGestureRecognizerDelegate, UITextFieldDelegate, UIEditMenuInteractionDelegate {

    private static let headerHeight: CGFloat = 24, headerWidth: CGFloat = 44, barHeight: CGFloat = 44, tabsHeight: CGFloat = 44

    private unowned let editor: UIViewController
    private unowned let canvas: PageCanvasView
    private let model: InspectorModel
    private var sheet: SheetState?
    private var geometry = SheetGeometry(cols: [0], rows: [0])
    private var editing = false
    /// The active cell as the commands sent so far leave it, ahead of the engine's states
    private var active: (col: Int, row: Int) = (0, 0)
    /// Selecting commands sent and not answered yet
    private var selecting = 0
    /// The formula bar's text was typed and not entered yet
    private var hasTyped = false
    /// The reference the last tap inserted into a formula, which the next one replaces
    private var reference: NSRange?
    private var functions: [String] = []
    private var observations: [NSKeyValueObservation] = []

    let grid = SheetGridView()
    private let columnHeader = SheetHeaderView(columns: true)
    private let rowHeader = SheetHeaderView(columns: false)
    private let corner = UIView()
    private let formulaBar = UIView()
    private let nameLabel = UILabel()
    private let field = FormulaField()
    private let confirmButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private let functionButton = UIButton(type: .system)
    private let tabs = UIStackView()
    private let tabsBar = UIView()
    private let tabsBackground = UIView()
    /// Frozen rows, frozen columns, and where both meet
    private let frozenPanes = [FrozenPaneView(), FrozenPaneView(), FrozenPaneView()]
    /// The line where a column or row being resized ends
    private let resizeGuide = UIView()
    /// A column or row being resized: in its header, its start and end
    private var resizing: (index: Int, start: CGFloat, end: CGFloat)?
    /// Where the last touch on a header began (a pan begins some points away)
    private var headerTouch = CGPoint.zero
    /// The last tap on a column's edge, for a double tap that fits it
    private var edgeTap: (index: Int, time: Date)?
    private lazy var formulaBarHeight = formulaBar.heightAnchor.constraint(equalToConstant: 0)
    private lazy var cellMenu = UIEditMenuInteraction(delegate: self)
    private lazy var columnMenu = UIEditMenuInteraction(delegate: self)
    private lazy var rowMenu = UIEditMenuInteraction(delegate: self)
    private let tap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private let longPress = UILongPressGestureRecognizer()
    private let handlePan = UIPanGestureRecognizer()
    /// The cell a drag started at (long press, the handle's opposite corner), or nil for a drawing
    private var dragAnchor: (col: Int, row: Int)?
    private var dragCell: (col: Int, row: Int)?

    var undoManager: UndoManager { canvas.engineUndoManager }

    init(editor: UIViewController, canvas: PageCanvasView, model: InspectorModel) {
        self.editor = editor
        self.canvas = canvas
        self.model = model
        super.init()
        // Cells at about the size of Numbers' (a row 18 points high)
        canvas.minimumScale = 3.5
        grid.editor = self
        grid.addInteraction(cellMenu)
        columnHeader.addInteraction(columnMenu)
        rowHeader.addInteraction(rowMenu)
        layOut()
        showTypingButtons(false)
        addGestures()
        // Typed text goes into its cell before the inspector's commands
        let perform = model.perform
        model.perform = { [weak self] command in
            self?.enterTyped()
            perform(command)
        }
        model.showFunctions = { [weak self] in self?.showFunctions() }
        observations = [canvas.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateHeaders() } },
                        canvas.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.scrolled() } }]
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown), name: UIResponder.keyboardDidShowNotification, object: nil)
        setEditing(false)
    }

    func remove() {
        observations = []
        for view in [grid, columnHeader, rowHeader, corner, formulaBar, tabsBar, tabsBackground, resizeGuide] + frozenPanes { view.removeFromSuperview() }
        canvas.contentInset = .zero
        for recognizer in [tap, doubleTap, longPress, handlePan] { canvas.removeGestureRecognizer(recognizer) }
    }

    // MARK: - Layout

    private func layOut() {
        let view = editor.view!
        nameLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        nameLabel.textColor = .secondaryLabel
        nameLabel.textAlignment = .center
        nameLabel.accessibilityIdentifier = "cells.name"
        field.borderStyle = .roundedRect
        field.clearButtonMode = .never
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.spellCheckingType = .no
        field.returnKeyType = .next
        field.delegate = self
        field.placeholder = String(localized: "Value or formula")
        field.accessibilityIdentifier = "cells.formula"
        field.addTarget(self, action: #selector(fieldChanged), for: .editingChanged)
        field.onMove = { [weak self] in self?.enterAndMove($0, $1) }
        field.onCancel = { [weak self] in self?.cancelTyping() }
        configure(functionButton, "function", String(localized: "Insert Function"), "cells.function") { $0.showFunctions() }
        configure(cancelButton, "xmark.circle.fill", String(localized: "Cancel"), "cells.cancel") { $0.cancelTyping() }
        configure(confirmButton, "checkmark.circle.fill", String(localized: "Enter"), "cells.confirm") { $0.confirm() }
        let barStack = UIStackView(arrangedSubviews: [nameLabel, functionButton, field, cancelButton, confirmButton])
        barStack.spacing = 8
        barStack.alignment = .center
        barStack.translatesAutoresizingMaskIntoConstraints = false
        formulaBar.backgroundColor = .systemBackground
        formulaBar.clipsToBounds = true
        formulaBar.addSubview(barStack)
        formulaBar.accessibilityIdentifier = "cells.formulaBar"

        tabs.spacing = 6
        tabs.translatesAutoresizingMaskIntoConstraints = false
        let tabsScroll = UIScrollView()
        tabsScroll.showsHorizontalScrollIndicator = false
        tabsScroll.translatesAutoresizingMaskIntoConstraints = false
        tabsScroll.addSubview(tabs)
        tabsBar.backgroundColor = .secondarySystemBackground
        tabsBar.addSubview(tabsScroll)
        tabsBar.accessibilityIdentifier = "cells.tabs"
        let tabsLine = UIView()
        tabsLine.backgroundColor = .separator
        tabsLine.translatesAutoresizingMaskIntoConstraints = false
        tabsBar.addSubview(tabsLine)

        corner.backgroundColor = .secondarySystemBackground
        corner.accessibilityIdentifier = "cells.selectAll"
        corner.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(selectAll)))
        for header in [columnHeader, rowHeader] {
            header.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(headerTapped)))
            let pan = UIPanGestureRecognizer(target: self, action: #selector(headerDragged))
            pan.delegate = self
            header.addGestureRecognizer(pan)
        }

        resizeGuide.backgroundColor = view.tintColor
        resizeGuide.isHidden = true
        resizeGuide.isUserInteractionEnabled = false

        // The bar's color down to the screen's edge
        tabsBackground.backgroundColor = .secondarySystemBackground
        tabsBackground.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tabsBackground)
        for subview in [formulaBar, columnHeader, rowHeader, corner, tabsBar] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        view.addSubview(resizeGuide)
        let safe = view.safeAreaLayoutGuide
        let tabsBottom = tabsBar.bottomAnchor.constraint(equalTo: safe.bottomAnchor)
        tabsBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            formulaBar.topAnchor.constraint(equalTo: safe.topAnchor),
            formulaBar.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            formulaBar.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            formulaBarHeight,
            barStack.leadingAnchor.constraint(equalTo: formulaBar.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            barStack.trailingAnchor.constraint(equalTo: formulaBar.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            barStack.centerYAnchor.constraint(equalTo: formulaBar.centerYAnchor),
            nameLabel.widthAnchor.constraint(equalToConstant: 64),
            field.heightAnchor.constraint(equalToConstant: 34),

            corner.topAnchor.constraint(equalTo: formulaBar.bottomAnchor),
            corner.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            corner.widthAnchor.constraint(equalToConstant: Self.headerWidth),
            corner.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            columnHeader.topAnchor.constraint(equalTo: corner.topAnchor),
            columnHeader.leadingAnchor.constraint(equalTo: corner.trailingAnchor),
            columnHeader.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            columnHeader.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            rowHeader.topAnchor.constraint(equalTo: corner.bottomAnchor),
            rowHeader.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            rowHeader.widthAnchor.constraint(equalToConstant: Self.headerWidth),
            rowHeader.bottomAnchor.constraint(equalTo: tabsBar.topAnchor),

            tabsBar.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            tabsBar.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            tabsBar.heightAnchor.constraint(equalToConstant: Self.tabsHeight),
            tabsBar.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor),
            tabsBar.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor),
            tabsBottom,
            tabsBackground.topAnchor.constraint(equalTo: tabsBar.topAnchor),
            tabsBackground.leadingAnchor.constraint(equalTo: tabsBar.leadingAnchor),
            tabsBackground.trailingAnchor.constraint(equalTo: tabsBar.trailingAnchor),
            tabsBackground.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tabsLine.topAnchor.constraint(equalTo: tabsBar.topAnchor),
            tabsLine.leadingAnchor.constraint(equalTo: tabsBar.leadingAnchor),
            tabsLine.trailingAnchor.constraint(equalTo: tabsBar.trailingAnchor),
            tabsLine.heightAnchor.constraint(equalToConstant: 0.5),
            tabsScroll.topAnchor.constraint(equalTo: tabsBar.topAnchor),
            tabsScroll.bottomAnchor.constraint(equalTo: tabsBar.bottomAnchor),
            tabsScroll.leadingAnchor.constraint(equalTo: tabsBar.safeAreaLayoutGuide.leadingAnchor),
            tabsScroll.trailingAnchor.constraint(equalTo: tabsBar.safeAreaLayoutGuide.trailingAnchor),
            tabs.topAnchor.constraint(equalTo: tabsScroll.contentLayoutGuide.topAnchor, constant: 6),
            tabs.bottomAnchor.constraint(equalTo: tabsScroll.contentLayoutGuide.bottomAnchor, constant: -6),
            tabs.leadingAnchor.constraint(equalTo: tabsScroll.contentLayoutGuide.leadingAnchor, constant: 8),
            tabs.trailingAnchor.constraint(equalTo: tabsScroll.contentLayoutGuide.trailingAnchor, constant: -8),
            tabs.heightAnchor.constraint(equalTo: tabsScroll.frameLayoutGuide.heightAnchor, constant: -12)
        ])
    }

    private func configure(_ button: UIButton, _ symbol: String, _ title: String, _ identifier: String,
                           _ action: @escaping (SheetEditor) -> Void) {
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3)), for: .normal)
        button.addAction(UIAction { [weak self] _ in self.map(action) }, for: .primaryActionTriggered)
        button.accessibilityLabel = title
        button.accessibilityIdentifier = identifier
        button.setContentHuggingPriority(.required, for: .horizontal)
    }

    /// The cells start below the headers and the bar, the page's margin is dropped
    private func updateInsets() {
        let gap = PageCanvasView.gap, top = canvas.contentInset.top
        canvas.contentInset = UIEdgeInsets(top: formulaBarHeight.constant + Self.headerHeight - gap, left: Self.headerWidth - gap,
                                           bottom: Self.tabsHeight - gap, right: -gap)
        // The cells stay where they were below the bar that shows or hides
        canvas.contentOffset.y -= canvas.contentInset.top - top
    }

    func setEditing(_ editing: Bool) {
        self.editing = editing
        if !editing {
            enterTyped()
            field.text = sheet?.text
        }
        formulaBarHeight.constant = editing ? Self.barHeight : 0
        updateInsets()
        grid.isHidden = !editing && canvas.state?.search == nil
        grid.takesText = editing && editsShapeText
        if editing { grid.becomeFirstResponder() } else if grid.isFirstResponder { grid.resignFirstResponder() }
        updateUndo()
        updateTabs(force: true)
    }

    // MARK: - State

    func update(_ state: EditorState, edited: Bool) {
        guard let sheet = state.sheet else { return }
        let previous = self.sheet
        self.sheet = sheet
        if let geometry = sheet.geometry { self.geometry = geometry }
        if selecting == 0 { active = (sheet.col, sheet.row) }
        grid.geometry = geometry
        grid.sheet = sheet
        grid.drawings = state.drawings
        grid.textCursor = state.cursor
        grid.textSelection = state.selection
        grid.takesText = editing && editsShapeText
        if !state.dirtyPages.isEmpty { frozenPanes.forEach { $0.redraw() } }
        grid.isHidden = !editing && state.search == nil
        scrolled()
        updateUndo()

        nameLabel.text = sheet.name
        grid.accessibilityLabel = String(localized: "Cell \(sheet.name)")
        grid.accessibilityValue = sheet.text
        let cellChanged = previous.map { $0.col != sheet.col || $0.row != sheet.row || $0.active != sheet.active } ?? true
        // The bar shows the active cell's content unless something is typed (also into the next cell, before it is there)
        if !hasTyped { field.text = sheet.text }
        if cellChanged, previous != nil { reveal(col: sheet.col, row: sheet.row) }
        updateTabs()
        if let warning = sheet.warning, edited {
            if let message = CellWarning.message(warning) {
                showAlert(message)
            } else {
                showAlert(String(localized: "The cells can't be changed this way."), message: String(localized: "Error \(warning)"))
            }
        }
        // Back from the inspector or a menu: keys go to the sheet again
        if editing, !field.isFirstResponder, !grid.isFirstResponder, editor.presentedViewController == nil {
            grid.becomeFirstResponder()
        }
    }

    private func updateUndo() {
        canvas.engineUndoManager.canUndoNow = editing && canvas.state?.toolbar.canUndo == true
        canvas.engineUndoManager.canRedoNow = editing && canvas.state?.toolbar.canRedo == true
    }

    /// The page's size or the zoom changed
    private func scrolled() {
        guard let page = canvas.pageViews.first else { return }
        if grid.superview !== page {
            grid.frame = page.bounds
            page.addSubview(grid)
        }
        grid.scale = geometry.widthMm > 0 ? page.bounds.width / geometry.widthMm : 1
        grid.zoom = canvas.zoomScale
        updateHeaders()
    }

    private func updateHeaders() {
        guard grid.superview != nil, geometry.colCount > 0, geometry.rowCount > 0 else { return }
        updateFrozenPanes()
        let left = columnHeader.convert(CGPoint.zero, to: grid).x
        let right = columnHeader.convert(CGPoint(x: columnHeader.bounds.width, y: 0), to: grid).x
        columnHeader.items = shown(geometry.cols, grid.frozen.cols, from: left, to: right, at: geometry.columnAt).map { col in
            let cell = grid.rect(c1: col, r1: 0, c2: col, r2: 0)
            return (col, grid.convert(CGPoint(x: cell.minX, y: 0), to: columnHeader).x, grid.convert(CGPoint(x: cell.maxX, y: 0), to: columnHeader).x)
        }
        let top = rowHeader.convert(CGPoint.zero, to: grid).y
        let bottom = rowHeader.convert(CGPoint(x: 0, y: rowHeader.bounds.height), to: grid).y
        rowHeader.items = shown(geometry.rows, grid.frozen.rows, from: top, to: bottom, at: geometry.rowAt).map { row in
            let cell = grid.rect(c1: 0, r1: row, c2: 0, r2: row)
            return (row, grid.convert(CGPoint(x: 0, y: cell.minY), to: rowHeader).y, grid.convert(CGPoint(x: 0, y: cell.maxY), to: rowHeader).y)
        }
        let shown = editing ? sheet : nil
        // Whole columns don't highlight all rows, nor whole rows all columns
        columnHeader.selected = shown.flatMap { $0.isWholeRows && !$0.isWholeColumns ? nil : $0.c1...$0.c2 }
        rowHeader.selected = shown.flatMap { $0.isWholeColumns && !$0.isWholeRows ? nil : $0.r1...$0.r2 }
    }

    /// The columns or rows in view between two points of the grid: the frozen ones, then the
    /// ones from their pane's edge on
    private func shown(_ edges: [Double], _ frozen: Int, from start: CGFloat, to end: CGFloat, at index: (Double) -> Int) -> [Int] {
        let scale = grid.scale
        let first = index(max(start / scale, edges[0]) + edges[frozen] - edges[0]), last = index(end / scale)
        return Array(0..<frozen) + (first <= last ? Array(first...last) : [])
    }

    /// Frozen rows stay below the column headers and frozen columns beside the row headers: panes
    /// over the page show them there
    private func updateFrozenPanes() {
        guard let page = grid.superview as? PageView else { return }
        let scale = grid.scale, cols = geometry.cols, rows = geometry.rows
        let frozenCols = min(sheet?.frozenCol ?? 0, geometry.colCount), frozenRows = min(sheet?.frozenRow ?? 0, geometry.rowCount)
        let x = cols[0] * scale, y = rows[0] * scale
        let width = cols[frozenCols] * scale - x, height = rows[frozenRows] * scale - y
        // How far the page is scrolled under the headers
        let visible = corner.convert(CGPoint(x: corner.bounds.maxX, y: corner.bounds.maxY), to: grid)
        // Not for a point's rounding: each pane renders tiles
        let dx = frozenCols > 0 && visible.x - x > 1 ? visible.x - x : 0, dy = frozenRows > 0 && visible.y - y > 1 ? visible.y - y : 0
        grid.frozen = FrozenPanes(cols: frozenCols, rows: frozenRows, dx: dx, dy: dy)
        let panes = [(dy > 0, CGRect(x: 0, y: y, width: page.bounds.width, height: height), CGPoint(x: 0, y: y + dy)),
                     (dx > 0, CGRect(x: x, y: 0, width: width, height: page.bounds.height), CGPoint(x: x + dx, y: 0)),
                     (dx > 0 && dy > 0, CGRect(x: x, y: y, width: width, height: height), CGPoint(x: x + dx, y: y + dy))]
        for (pane, (shown, source, origin)) in zip(frozenPanes, panes) {
            pane.isHidden = !shown
            guard shown else { continue }
            if pane.superview !== page { page.addSubview(pane) }
            pane.show(page, source, at: origin, lineWidth: 1 / canvas.zoomScale)
        }
    }

    /// Scrolls the cell into view
    private func reveal(col: Int, row: Int) {
        guard grid.superview != nil else { return }
        let cell = grid.convert(grid.rect(c1: col, r1: row, c2: col, r2: row), to: canvas)
        canvas.scrollRectToVisible(cell.insetBy(dx: -8, dy: -8), animated: true)
    }

    @objc private func keyboardShown() {
        if field.isFirstResponder { reveal(col: active.col, row: active.row) }
        // The shape's cursor above the keyboard (and the tabs on it)
        guard grid.takesText, let cursor = grid.textCursor, let view = editor.view else { return }
        view.layoutIfNeeded()
        let caret = grid.convert(CGPoint(x: cursor.x2 * grid.scale, y: cursor.y2 * grid.scale), to: view)
        let bottom = tabsBar.frame.minY - 16
        if caret.y > bottom { canvas.setContentOffset(CGPoint(x: canvas.contentOffset.x, y: canvas.contentOffset.y + caret.y - bottom), animated: true) }
    }

    // MARK: - Commands

    private func run(edit: Bool = true, _ command: @escaping (EditorSession) throws -> EditorState,
                     then: ((EditorState) -> Void)? = nil) {
        canvas.run(edit: edit, command, then: then)
    }

    /// Selects cells, entering the typed text first; while a formula is typed, inserts their reference instead
    func select(c1: Int, r1: Int, c2: Int, r2: Int, then: ((EditorState) -> Void)? = nil) {
        if isTypingFormula { return insertReference(CellNames.reference(c1: c1, r1: r1, c2: c2, r2: r2)) }
        let text = takeTyped()
        if field.isFirstResponder { grid.becomeFirstResponder() }
        selectCells(c1: c1, r1: r1, c2: c2, r2: r2, enterText: text, then: then)
    }

    private func selectCells(c1: Int, r1: Int, c2: Int, r2: Int, enterText: String?, then: ((EditorState) -> Void)? = nil) {
        active = (c1, r1)
        selecting += 1
        run(edit: enterText != nil, { try $0.selectCells(c1: c1, r1: r1, c2: c2, r2: r2, enterText: enterText) }) { [weak self] state in
            self?.selecting -= 1
            then?(state)
        }
    }

    /// Arrows, Tab and Return on the sheet; with `extend` the selection grows from the active cell
    func move(_ dCol: Int, _ dRow: Int, extend: Bool) {
        guard let sheet else { return }
        if extend {
            let col = sheet.col == sheet.c1 ? sheet.c2 : sheet.c1, row = sheet.row == sheet.r1 ? sheet.r2 : sheet.r1
            selectCells(c1: sheet.col, r1: sheet.row, c2: max(col + dCol, 0), r2: max(row + dRow, 0), enterText: nil)
        } else {
            let col = max(active.col + dCol, 0), row = max(active.row + dRow, 0)
            selectCells(c1: col, r1: row, c2: col, r2: row, enterText: nil)
        }
    }

    /// Return and Tab in the formula bar: enters the text and goes on typing in the next cell
    private func enterAndMove(_ dCol: Int, _ dRow: Int) {
        let text = takeTyped()
        field.text = ""
        reference = nil
        let col = max(active.col + dCol, 0), row = max(active.row + dRow, 0)
        selectCells(c1: col, r1: row, c2: col, r2: row, enterText: text)
    }

    /// The checkmark: enters the text, back to the sheet
    private func confirm() {
        enterTyped()
        grid.becomeFirstResponder()
    }

    private func cancelTyping() {
        hasTyped = false
        reference = nil
        field.text = sheet?.text
        grid.editingText = nil
        if field.isFirstResponder { grid.becomeFirstResponder() }
    }

    /// The text of a shape is edited: the keyboard types into it
    private var editsShapeText: Bool { canvas.state.map { $0.cursor != nil || !$0.selection.isEmpty } ?? false }

    /// Keys in a shape's text, with their web key codes
    func textKey(_ keyCode: Int, shift: Bool = false) {
        run(edit: [8, 9, 13, 46].contains(keyCode)) { try $0.keyDown(keyCode, shift: shift) }
    }

    func clear() {
        if editsShapeText { return textKey(8) }
        if canvas.state?.drawings.isEmpty == false { return run { try $0.keyDown(46) } }
        run { try $0.clearCells() }
    }

    /// Typing on the sheet starts editing the active cell with it
    func typed(_ text: String) {
        if editsShapeText { return text == "\n" ? textKey(13) : run { try $0.commitText(text) } }
        guard canvas.state?.drawings.isEmpty != false else { return }
        if text == "\n" { return move(0, 1, extend: false) }
        if text == "\t" { return move(1, 0, extend: false) }
        startTyping(text)
    }

    private func startTyping(_ text: String?) {
        guard editing else { return }
        field.becomeFirstResponder()
        if let text {
            field.text = text
            fieldChanged()
        }
    }

    // MARK: - The formula bar

    private var isTypingFormula: Bool { field.isFirstResponder && field.text?.hasPrefix("=") == true }

    private func takeTyped() -> String? {
        guard hasTyped else { return nil }
        hasTyped = false
        grid.editingText = nil
        return field.text ?? ""
    }

    private func enterTyped() {
        guard let text = takeTyped() else { return }
        run { try $0.setCellText(text) }
    }

    func textFieldDidBeginEditing(_ textField: UITextField) { showTypingButtons(true) }

    private func showTypingButtons(_ shown: Bool) {
        cancelButton.isHidden = !shown
        confirmButton.isHidden = !shown
    }

    @objc private func fieldChanged() {
        hasTyped = true
        reference = nil
        grid.editingText = field.text
    }

    func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool { editing && canvas.state?.drawings.isEmpty != false }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        enterAndMove(0, 1)
        return false
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        showTypingButtons(false)
        enterTyped()
    }

    private func insertReference(_ text: String) {
        guard let range = field.selectedTextRange, let current = field.text as NSString? else { return }
        let cursor = field.offset(from: field.beginningOfDocument, to: range.start)
        // The last tap's reference is replaced while the cursor is still after it
        let replaced = reference.flatMap { $0.location + $0.length == cursor ? $0 : nil } ?? NSRange(location: cursor, length: 0)
        field.text = current.replacingCharacters(in: replaced, with: text)
        let end = replaced.location + (text as NSString).length
        if let position = field.position(from: field.beginningOfDocument, offset: end) {
            field.selectedTextRange = field.textRange(from: position, to: position)
        }
        hasTyped = true
        grid.editingText = field.text
        reference = NSRange(location: replaced.location, length: (text as NSString).length)
    }

    /// The engine's functions, the common ones first: inserts "NAME(" at the cursor, or starts a formula
    func showFunctions() {
        let present = { [weak self] in
            guard let self else { return }
            weak var controller: UIViewController?
            let list = FunctionList(functions: functions, pick: { [weak self] name in
                controller?.dismiss(animated: true)
                self?.insertFunction(name)
            }, onCancel: { controller?.dismiss(animated: true) })
            let host = UIHostingController(rootView: list)
            controller = host
            host.modalPresentationStyle = .popover
            host.preferredContentSize = CGSize(width: 320, height: 480)
            host.popoverPresentationController?.sourceView = functionButton.window != nil && !formulaBar.isHidden ? functionButton : formulaBar
            host.popoverPresentationController?.sourceRect = (host.popoverPresentationController?.sourceView ?? formulaBar).bounds
            host.sheetPresentationController?.detents = [.medium(), .large()]
            editor.present(host, animated: true)
        }
        // From the insert popover: it closes first
        let show = { [weak self] in
            guard let presented = self?.editor.presentedViewController else { return present() }
            presented.dismiss(animated: true, completion: present)
        }
        if !functions.isEmpty { return show() }
        EngineThread.shared.async { [weak self, session = canvas.session] in
            let names = session.functions()
            DispatchQueue.main.async {
                self?.functions = names
                show()
            }
        }
    }

    private func insertFunction(_ name: String) {
        guard editing else { return }
        let insert = "\(name)("
        if field.isFirstResponder || hasTyped, field.text?.hasPrefix("=") == true {
            field.becomeFirstResponder()
            field.replace(field.selectedTextRange ?? field.textRange(from: field.endOfDocument, to: field.endOfDocument)!, withText: insert)
        } else {
            startTyping("=" + insert)
        }
        fieldChanged()
    }

    // MARK: - Touches on the sheet

    private func addGestures() {
        tap.addTarget(self, action: #selector(tapped))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.addTarget(self, action: #selector(doubleTapped))
        longPress.minimumPressDuration = 0.3
        longPress.addTarget(self, action: #selector(dragged))
        handlePan.addTarget(self, action: #selector(dragged))
        for recognizer in [tap, doubleTap, longPress, handlePan] {
            recognizer.delegate = self
            canvas.addGestureRecognizer(recognizer)
        }
        // The canvas zooms on a double tap while not editing, scrolls unless a handle is dragged
        for recognizer in canvas.gestureRecognizers ?? [] where recognizer !== doubleTap {
            if let other = recognizer as? UITapGestureRecognizer, other.numberOfTapsRequired == 2 { other.require(toFail: doubleTap) }
        }
        canvas.panGestureRecognizer.require(toFail: handlePan)
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard editing, grid.superview != nil else { return false }
        if recognizer === handlePan {
            let point = recognizer.location(in: grid), radius = 22 / canvas.zoomScale
            return grid.handles.contains { hypot($0.x - point.x, $0.y - point.y) < radius }
        }
        return true
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let header = recognizer.view as? SheetHeaderView { headerTouch = touch.location(in: header) }
        return true
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer === tap
    }

    private func sheetPoint(_ recognizer: UIGestureRecognizer) -> (xMm: Double, yMm: Double) {
        let point = grid.pagePoint(recognizer.location(in: grid))
        return (point.x / grid.scale, point.y / grid.scale)
    }

    /// On a picture, shape or chart of the sheet
    private func isOnDrawing(_ recognizer: UIGestureRecognizer) -> Bool {
        let (x, y) = sheetPoint(recognizer)
        let frames = (sheet?.objects ?? []) + (canvas.state?.drawings.map(\.points) ?? [])
        return frames.contains { points in
            let corners = stride(from: 0, to: points.count - 1, by: 2).map { CGPoint(x: points[$0], y: points[$0 + 1]) }
            guard corners.count > 2 else { return false }
            let path = CGMutablePath()
            path.addLines(between: corners)
            return path.boundingBoxOfPath.insetBy(dx: -3, dy: -3).contains(CGPoint(x: x, y: y))
        }
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: grid)
        let (col, row) = grid.cell(at: point)
        if !isTypingFormula, isOnDrawing(recognizer) {
            enterTyped()
            grid.becomeFirstResponder()
            let (x, y) = sheetPoint(recognizer)
            return run { _ = try $0.touchDrawing(.down, xMm: x, yMm: y); return try $0.touchDrawing(.up, xMm: x, yMm: y) }
        }
        // On the selection: its menu
        if let sheet, !field.isFirstResponder, canvas.state?.drawings.isEmpty != false,
           (sheet.c1...sheet.c2).contains(col), (sheet.r1...sheet.r2).contains(row) {
            return cellMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        }
        cellMenu.dismissMenu()
        select(c1: col, r1: row, c2: col, r2: row)
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        let (col, row) = grid.cell(at: recognizer.location(in: grid))
        if isOnDrawing(recognizer) { return }
        cellMenu.dismissMenu()
        if field.isFirstResponder, active == (col, row) { return }
        select(c1: col, r1: row, c2: col, r2: row) { [weak self] state in
            self?.field.text = state.sheet?.text
            self?.startTyping(nil)
        }
    }

    /// A long press and drag extends the selection from the pressed cell (on a drawing: moves
    /// it); a handle's drag from its opposite corner
    @objc private func dragged(_ recognizer: UIGestureRecognizer) {
        let point = recognizer.location(in: grid)
        let cell = grid.cell(at: point)
        let (x, y) = sheetPoint(recognizer)
        switch recognizer.state {
        case .began:
            cellMenu.dismissMenu()
            if recognizer === longPress, !isTypingFormula, isOnDrawing(recognizer) {
                dragAnchor = nil
                return run(edit: false) { try $0.touchDrawing(.down, xMm: x, yMm: y) }
            }
            if recognizer === handlePan, let sheet {
                let topLeft = grid.handles.first.map { hypot($0.x - point.x, $0.y - point.y) } ?? .infinity
                let bottomRight = grid.handles.last.map { hypot($0.x - point.x, $0.y - point.y) } ?? .infinity
                dragAnchor = topLeft < bottomRight ? (sheet.c2, sheet.r2) : (sheet.c1, sheet.r1)
            } else {
                dragAnchor = cell
            }
            dragCell = nil
            fallthrough
        case .changed:
            guard let anchor = dragAnchor else { return run(edit: false) { try $0.touchDrawing(.move, xMm: x, yMm: y) } }
            guard dragCell.map({ $0 != cell }) ?? true else { return }
            dragCell = cell
            if isTypingFormula {
                insertReference(CellNames.reference(c1: min(anchor.col, cell.col), r1: min(anchor.row, cell.row),
                                                    c2: max(anchor.col, cell.col), r2: max(anchor.row, cell.row)))
            } else if recognizer === handlePan {
                selectCells(c1: anchor.col, r1: anchor.row, c2: cell.col, r2: cell.row, enterText: nil)
            } else {
                // The active cell stays the pressed one
                let text = takeTyped()
                if field.isFirstResponder { grid.becomeFirstResponder() }
                selectCells(c1: anchor.col, r1: anchor.row, c2: cell.col, r2: cell.row, enterText: text)
            }
        case .ended, .cancelled:
            if dragAnchor == nil { run { try $0.touchDrawing(.up, xMm: x, yMm: y) } }
            dragAnchor = nil
        default: break
        }
    }

    // MARK: - Headers

    private func headerIndex(_ recognizer: UIGestureRecognizer, _ header: SheetHeaderView) -> Int {
        let cell = grid.cell(at: recognizer.location(in: grid))
        return header.columns ? cell.col : cell.row
    }

    @objc private func headerTapped(_ recognizer: UITapGestureRecognizer) {
        guard editing, let header = recognizer.view as? SheetHeaderView, let sheet else { return }
        // A double tap on a selected column's edge fits its width
        if header.columns, let edge = edge(header, at: recognizer.location(in: header)) {
            if let last = edgeTap, last.index == edge.index, Date().timeIntervalSince(last.time) < 0.35 {
                edgeTap = nil
                return change(columns: true, edge.index) { try $0.autoFitColumns() }
            }
            edgeTap = (edge.index, Date())
        }
        let index = headerIndex(recognizer, header)
        let whole = header.columns ? sheet.isWholeColumns && (sheet.c1...sheet.c2).contains(index)
            : sheet.isWholeRows && (sheet.r1...sheet.r2).contains(index)
        if whole, !isTypingFormula {
            let menu = header.columns ? columnMenu : rowMenu
            return menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: recognizer.location(in: header)))
        }
        selectHeaders(header.columns, index, index)
    }

    @objc private func headerDragged(_ recognizer: UIPanGestureRecognizer) {
        guard editing, let header = recognizer.view as? SheetHeaderView else { return }
        if resizing != nil || recognizer.state == .began && !isTypingFormula, let started = resizing ?? edge(header, at: headerTouch) {
            return resize(header, started, recognizer)
        }
        let index = headerIndex(recognizer, header)
        switch recognizer.state {
        case .began:
            dragAnchor = (index, index)
            dragCell = (index, index)
            selectHeaders(header.columns, index, index)
        case .changed:
            guard let anchor = dragAnchor, dragCell?.col != index else { return }
            dragCell = (index, index)
            selectHeaders(header.columns, anchor.col, index)
        default:
            dragAnchor = nil
        }
    }

    /// A selected column's or row's end near a point of its header, where dragging resizes it,
    /// as in Numbers: dragging elsewhere selects (rows are too short to tell an edge from a row)
    private func edge(_ header: SheetHeaderView, at point: CGPoint) -> (index: Int, start: CGFloat, end: CGFloat)? {
        let position = header.columns ? point.x : point.y
        return header.items.filter { header.selected?.contains($0.index) == true && $0.end - $0.start > 1 && abs($0.end - position) < 10 }
            .min { abs($0.end - position) < abs($1.end - position) }
    }

    /// Dragging a column's or row's end: the header and a line show the new size, which is set at the end
    private func resize(_ header: SheetHeaderView, _ edge: (index: Int, start: CGFloat, end: CGFloat), _ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: header)
        // From its size, not its extent in the header: a frozen pane can cover a part of it
        let edges = header.columns ? geometry.cols : geometry.rows, pointsPerMm = grid.scale * canvas.zoomScale
        let size = edges[min(edge.index + 1, edges.count - 1)] - edges[min(edge.index, edges.count - 1)]
        // At least about a millimeter
        let mm = max(size + Double((header.columns ? translation.x : translation.y) / pointsPerMm), 1)
        let end = edge.end + CGFloat(mm - size) * pointsPerMm
        switch recognizer.state {
        case .began, .changed:
            resizing = edge
            cellMenu.dismissMenu()
            header.resize = (edge.index, end - edge.end)
            let view = editor.view!, line = 1 / (view.window?.screen.scale ?? 2)
            if header.columns {
                let x = header.convert(CGPoint(x: end, y: 0), to: view).x
                resizeGuide.frame = CGRect(x: x - line, y: header.frame.minY, width: 2 * line, height: tabsBar.frame.minY - header.frame.minY)
            } else {
                let y = header.convert(CGPoint(x: 0, y: end), to: view).y
                resizeGuide.frame = CGRect(x: header.frame.minX, y: y - line, width: canvas.frame.maxX - header.frame.minX, height: 2 * line)
            }
            resizeGuide.isHidden = false
        default:
            resizing = nil
            header.resize = nil
            resizeGuide.isHidden = true
            guard recognizer.state == .ended else { return }
            change(columns: header.columns, edge.index) { header.columns ? try $0.setColumnWidth(mm) : try $0.setRowHeight(mm) }
        }
    }

    /// Changes a column or row: the selected ones when it is one of them, else only it (the
    /// selection stays)
    private func change(columns: Bool, _ index: Int, _ command: @escaping (EditorSession) throws -> EditorState) {
        guard let sheet else { return }
        enterTyped()
        let selected = columns ? sheet.isWholeColumns && (sheet.c1...sheet.c2).contains(index)
            : sheet.isWholeRows && (sheet.r1...sheet.r2).contains(index)
        // From the active cell to the opposite corner, as it was
        let corner = (col: sheet.col == sheet.c1 ? sheet.c2 : sheet.c1, row: sheet.row == sheet.r1 ? sheet.r2 : sheet.r1)
        run { session in
            if selected { return try command(session) }
            _ = columns ? try session.selectColumns(c1: index, c2: index) : try session.selectRows(r1: index, r2: index)
            let changed = try command(session)
            // What changed comes along with the selection's state
            var state = try session.selectCells(c1: sheet.col, r1: sheet.row, c2: corner.col, r2: corner.row)
            if state.sheet?.geometry == nil { state.sheet?.geometry = changed.sheet?.geometry }
            state.dirtyPages.formUnion(changed.dirtyPages)
            state.layoutChanged = state.layoutChanged || changed.layoutChanged
            // A refusal (a protected sheet) shows
            if state.sheet?.warning == nil { state.sheet?.warning = changed.sheet?.warning }
            return state
        }
    }

    private func selectHeaders(_ columns: Bool, _ from: Int, _ to: Int) {
        let (first, last) = (min(from, to), max(from, to))
        if isTypingFormula {
            return insertReference(columns ? CellNames.reference(c1: first, r1: 0, c2: last, r2: CellNames.maxRow)
                                   : CellNames.reference(c1: 0, r1: first, c2: CellNames.maxColumn, r2: last))
        }
        let text = takeTyped()
        if field.isFirstResponder { grid.becomeFirstResponder() }
        active = (columns ? from : 0, columns ? 0 : from)
        selecting += 1
        run(edit: text != nil, { session in
            columns ? try session.selectColumns(c1: from, c2: to, enterText: text) : try session.selectRows(r1: from, r2: to, enterText: text)
        }) { [weak self] _ in self?.selecting -= 1 }
    }

    @objc private func selectAll() {
        guard editing else { return }
        select(c1: 0, r1: 0, c2: CellNames.maxColumn, r2: CellNames.maxRow)
    }

    // MARK: - Menus

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        func action(_ title: String, _ symbol: String, destructive: Bool = false,
                    _ command: @escaping (EditorSession) throws -> EditorState) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), attributes: destructive ? .destructive : []) { [weak self] _ in
                self?.run(command)
            }
        }
        guard let sheet else { return nil }
        if interaction === cellMenu {
            var actions = [
                UIAction(title: String(localized: "Cut"), image: UIImage(systemName: "scissors")) { [weak self] _ in self?.copySelection(cut: true) },
                UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in self?.copySelection(cut: false) },
                UIAction(title: String(localized: "Paste"), image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in self?.paste() },
                action(String(localized: "Delete"), "delete.left") { try $0.clearCells() },
                UIAction(title: String(localized: "Edit"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                    self?.field.text = self?.sheet?.text
                    self?.startTyping(nil)
                }
            ]
            if !sheet.isSingleCell { actions.append(action(String(localized: "Fill"), "arrow.down.to.line") { try $0.fillSelection() }) }
            return UIMenu(children: actions)
        }
        let columns = interaction === columnMenu
        let first = columns ? sheet.c1 : sheet.r1, last = columns ? sheet.c2 : sheet.r2
        let block: CellBlock = columns ? .columns : .rows
        let count = last - first + 1
        let before = action(columns ? String(localized: "Add Column Before") : String(localized: "Add Row Above"),
                            columns ? "arrow.left.to.line" : "arrow.up.to.line") { try $0.insertCells(block) }
        let after = action(columns ? String(localized: "Add Column After") : String(localized: "Add Row Below"),
                           columns ? "arrow.right.to.line" : "arrow.down.to.line") { session in
            _ = columns ? try session.selectColumns(c1: last + 1, c2: last + count) : try session.selectRows(r1: last + 1, r2: last + count)
            return try session.insertCells(block)
        }
        let delete = action(columns ? String(localized: "Delete Column") : String(localized: "Delete Row"), "trash", destructive: true) {
            try $0.deleteCells(block)
        }
        let hide = action(String(localized: "Hide"), "eye.slash") { columns ? try $0.hideColumns(true) : try $0.hideRows(true) }
        // The hidden ones next to the selection
        let show = action(String(localized: "Unhide"), "eye") { session in
            _ = columns ? try session.selectColumns(c1: max(first - 1, 0), c2: last + 1) : try session.selectRows(r1: max(first - 1, 0), r2: last + 1)
            return columns ? try session.hideColumns(false) : try session.hideRows(false)
        }
        var actions = [before, after, delete, hide, show]
        if columns { actions.append(action(String(localized: "Fit Width"), "arrow.left.and.right") { try $0.autoFitColumns() }) }
        // Freezes up to the selected ones, keeping the other direction's
        let frozen = columns ? sheet.frozenCol : sheet.frozenRow
        let freeze = frozen > 0
            ? action(columns ? String(localized: "Unfreeze Columns") : String(localized: "Unfreeze Rows"), "snowflake.slash") { session in
                columns ? try session.freezePanes(col: 0, row: sheet.frozenRow) : try session.freezePanes(col: sheet.frozenCol, row: 0)
            }
            : action(columns ? String(localized: "Freeze Columns") : String(localized: "Freeze Rows"), "snowflake") { session in
                columns ? try session.freezePanes(col: last + 1, row: sheet.frozenRow) : try session.freezePanes(col: sheet.frozenCol, row: last + 1)
            }
        actions.append(freeze)
        return UIMenu(children: actions)
    }

    // MARK: - Clipboard

    /// sdkjs' own format keeps formats and formulas
    private static let internalType = "eu.eurooffice.editors.cells"

    func copySelection(cut: Bool) {
        run(edit: cut, { session in
            let content = try session.copy()
            DispatchQueue.main.async {
                var item: [String: Any] = [UTType.utf8PlainText.identifier: content.text]
                if !content.internal.isEmpty { item[Self.internalType] = Data(content.internal.utf8) }
                UIPasteboard.general.setItems([item])
            }
            return cut ? try session.cut() : try session.state()
        })
    }

    func paste() {
        let pasteboard = UIPasteboard.general
        let text = pasteboard.string ?? ""
        let internalText = pasteboard.data(forPasteboardType: Self.internalType).flatMap { String(data: $0, encoding: .utf8) }
        guard !text.isEmpty || internalText != nil else { return }
        run { try $0.paste(text, internal: internalText) }
    }

    // MARK: - Sheet tabs

    private var shownTabs: [String] = []

    private func updateTabs(force: Bool = false) {
        guard let sheet else { return }
        let key = sheet.sheets.map { "\($0.name)\($0.hidden)" } + ["\(sheet.active)", "\(editing)"]
        guard force || key != shownTabs else { return }
        shownTabs = key
        tabs.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if editing {
            let add = UIButton(configuration: .plain(), primaryAction: UIAction(image: UIImage(systemName: "plus")) { [weak self] _ in self?.addSheet() })
            add.accessibilityLabel = String(localized: "Add Sheet")
            add.accessibilityIdentifier = "cells.addSheet"
            tabs.addArrangedSubview(add)
        }
        for (index, info) in sheet.sheets.enumerated() where !info.hidden {
            let isActive = index == sheet.active
            var configuration: UIButton.Configuration = isActive ? .tinted() : .plain()
            configuration.title = info.name
            configuration.cornerStyle = .capsule
            configuration.baseForegroundColor = isActive ? nil : .label
            let button = UIButton(configuration: configuration, primaryAction: isActive ? nil : UIAction { [weak self] _ in
                self?.showSheet(index)
            })
            if isActive, editing {
                button.menu = sheetMenu(sheet, index)
                button.showsMenuAsPrimaryAction = true
            }
            button.accessibilityIdentifier = "cells.tab.\(index)"
            button.accessibilityTraits.insert(isActive ? .selected : [])
            tabs.addArrangedSubview(button)
        }
    }

    private func showSheet(_ index: Int) {
        let text = takeTyped()
        if field.isFirstResponder { grid.becomeFirstResponder() }
        run(edit: text != nil) { try $0.setActiveSheet(index, enterText: text) }
    }

    private func addSheet() {
        enterTyped()
        let names = Set(sheet?.sheets.map { $0.name.lowercased() } ?? [])
        let name = (1...).lazy.map { String(localized: "Sheet\($0)") }.first { !names.contains($0.lowercased()) }!
        run { try $0.addSheet(name) }
    }

    private func sheetMenu(_ sheet: SheetState, _ index: Int) -> UIMenu {
        let visible = sheet.sheets.indices.filter { !sheet.sheets[$0].hidden }
        let position = visible.firstIndex(of: index) ?? 0
        let name = sheet.sheets[index].name
        var actions = [UIAction(title: String(localized: "Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in
            self?.rename(name)
        }, UIAction(title: String(localized: "Duplicate"), image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in
            self?.enterTyped()
            self?.run { try $0.duplicateSheet() }
        }]
        if position > 0 {
            actions.append(UIAction(title: String(localized: "Move Left"), image: UIImage(systemName: "arrow.left")) { [weak self] _ in
                self?.run { try $0.moveSheet(visible[position - 1]) }
            })
        }
        if position < visible.count - 1 {
            // Before the sheet after the next one, or at the end
            let target = position + 2 < visible.count ? visible[position + 2] : sheet.sheets.count
            actions.append(UIAction(title: String(localized: "Move Right"), image: UIImage(systemName: "arrow.right")) { [weak self] _ in
                self?.run { try $0.moveSheet(target) }
            })
        }
        var more: [UIMenuElement] = []
        let hidden = sheet.sheets.indices.filter { sheet.sheets[$0].hidden }
        if !hidden.isEmpty {
            more.append(UIMenu(title: String(localized: "Unhide Sheet"), image: UIImage(systemName: "eye"), children: hidden.map { hiddenIndex in
                UIAction(title: sheet.sheets[hiddenIndex].name) { [weak self] _ in self?.run { try $0.showSheet(hiddenIndex) } }
            }))
        }
        if visible.count > 1 {
            more.append(UIAction(title: String(localized: "Hide"), image: UIImage(systemName: "eye.slash")) { [weak self] _ in
                self?.run { try $0.hideSheet() }
            })
            more.append(UIAction(title: String(localized: "Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.confirmDelete(name)
            })
        }
        return UIMenu(children: actions + [UIMenu(options: .displayInline, children: more)])
    }

    private func rename(_ name: String) {
        let alert = UIAlertController(title: String(localized: "Rename Sheet"), message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = name
            field.clearButtonMode = .whileEditing
            field.accessibilityIdentifier = "cells.sheetName"
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Rename"), style: .default) { [weak self, weak alert] _ in
            let newName = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespaces) ?? ""
            if !newName.isEmpty, newName != name { self?.run { try $0.renameSheet(newName) } }
        })
        editor.present(alert, animated: true)
    }

    private func confirmDelete(_ name: String) {
        let alert = UIAlertController(title: String(localized: "Delete “\(name)”?"), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
            self?.run { try $0.deleteSheet() }
        })
        editor.present(alert, animated: true)
    }

    private func showAlert(_ title: String, message: String? = nil) {
        guard editor.presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        editor.present(alert, animated: true)
    }
}
#endif
