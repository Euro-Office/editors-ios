// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import PencilKit
import UIKit

/// PDFs in sdkjs' PDF editor, as Preview's Markup: selected text is highlighted, underlined or
/// struck through (the bar's markup menu and the edit menu), notes and text boxes are added, the
/// pen draws ink annotations with the system's tool picker (pens, marker, eraser; Apple Pencil
/// always draws, a finger only while the pen is on, two fingers scroll then), form fields are
/// filled with taps and the keyboard (Previous and Next above it, Tab), the thumbnails show in a
/// sidebar on iPad and a sheet on iPhone. All of it goes into the engine and is saved with the PDF.
@MainActor
final class PdfTools: NSObject, PKToolPickerObserver, UIPencilInteractionDelegate {

    static let sidebarWidth: CGFloat = 140

    /// Where the thumbnails' sidebar is, zero wide while it is hidden; the editor's content starts after it
    let sidebarGuide = UILayoutGuide()
    private(set) weak var canvas: PageCanvasView?
    private unowned let editor: UIViewController
    private lazy var sidebarWidth = sidebarGuide.widthAnchor.constraint(equalToConstant: 0)
    private var thumbnails: PdfThumbnailsController?
    private let toolPicker = PKToolPicker()
    private let inkResponder = InkResponder()
    private let inkGesture = UILongPressGestureRecognizer()
    private let strokeLayer = CAShapeLayer()
    private var stroke: [CGPoint] = []
    private var previousTool: PKTool = PKEraserTool(.vector)
    private var currentTool: PKTool = PKInkingTool(.pen, color: .black, width: 3)
    /// The pen is on: touches draw (or erase)
    private(set) var inkOn = false
    private var editing = false
    private var shownAnnotation: Int?
    private var shownChoice: String?
    /// A note was just added: sdkjs reports its comment as shown, which needs no alert
    private var addedNote = false

    private(set) lazy var markupButton: UIBarButtonItem = {
        let button = UIBarButtonItem(title: String(localized: "Markup"), image: UIImage(systemName: "highlighter"),
                                     menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] in $0(self?.markupMenu() ?? []) }]))
        button.accessibilityIdentifier = "pdf.markup"
        return button
    }()
    private(set) lazy var inkButton: UIBarButtonItem = {
        let button = UIBarButtonItem(title: String(localized: "Draw"), image: UIImage(systemName: "pencil.tip.crop.circle"),
                                     primaryAction: UIAction { [weak self] _ in self.map { $0.setInk(!$0.inkOn) } })
        button.accessibilityIdentifier = "pdf.ink"
        return button
    }()
    private(set) lazy var thumbnailsButton: UIBarButtonItem = {
        let button = UIBarButtonItem(title: String(localized: "Pages"), image: UIImage(systemName: "sidebar.leading"),
                                     primaryAction: UIAction { [weak self] _ in self?.toggleThumbnails() })
        button.accessibilityIdentifier = "pdf.thumbnails"
        return button
    }()
    /// Above the keyboard while filling: the previous and next field (Shift-Tab, Tab)
    private(set) lazy var formBar: UIToolbar = {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        @MainActor func item(_ identifier: String, _ title: String, _ symbol: String, _ action: @escaping (PageCanvasView) -> Void) -> UIBarButtonItem {
            let item = UIBarButtonItem(title: title, image: UIImage(systemName: symbol),
                                       primaryAction: UIAction { [weak self] _ in self?.canvas.map(action) })
            item.accessibilityIdentifier = identifier
            return item
        }
        bar.items = [item("pdf.previousField", String(localized: "Previous Field"), "chevron.up") { $0.key(9, shift: true) },
                     item("pdf.nextField", String(localized: "Next Field"), "chevron.down") { $0.key(9) },
                     .flexibleSpace(),
                     item("pdf.hideKeyboard", String(localized: "Hide Keyboard"), "keyboard.chevron.compact.down") { _ = $0.resignFirstResponder() }]
        return bar
    }()

    init(editor: UIViewController) {
        self.editor = editor
        super.init()
        let view = editor.view!
        view.addLayoutGuide(sidebarGuide)
        NSLayoutConstraint.activate([
            sidebarGuide.topAnchor.constraint(equalTo: view.topAnchor),
            sidebarGuide.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sidebarGuide.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebarWidth
        ])
        toolPicker.selectedTool = currentTool
        toolPicker.addObserver(self)
        inkGesture.minimumPressDuration = 0
        inkGesture.allowableMovement = .greatestFiniteMagnitude
        inkGesture.addTarget(self, action: #selector(inkTouched))
        strokeLayer.fillColor = nil
        strokeLayer.lineCap = .round
        strokeLayer.lineJoin = .round
        strokeLayer.zPosition = 1
    }

    /// Takes over a PDF's canvas: its fields are filled from now on
    func attach(_ canvas: PageCanvasView) {
        self.canvas = canvas
        canvas.pdfTools = self
        canvas.addGestureRecognizer(inkGesture)
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        canvas.addInteraction(pencil)
        canvas.addSubview(inkResponder)
        inkResponder.canvas = canvas
        canvas.contentView.layer.addSublayer(strokeLayer)
        updateGestures()
    }

    /// For the next document: the pen and the thumbnails go, and the sidebar's guide with them
    func remove() {
        setInk(false)
        hideThumbnails()
        canvas = nil
        sidebarGuide.owningView?.removeLayoutGuide(sidebarGuide)
    }

    func setEditing(_ editing: Bool) {
        self.editing = editing
        markupButton.isHidden = !editing
        inkButton.isHidden = !editing
        if !editing { setInk(false) }
        updateGestures()
    }

    func update(_ state: EditorState) {
        thumbnails?.redraw(state.dirtyPages, layoutChanged: state.layoutChanged)
        guard editing, let canvas, let pdf = state.pdf else { return }
        // A tapped annotation: its menu (delete, its note)
        if pdf.annotation != shownAnnotation {
            shownAnnotation = pdf.annotation
            if pdf.annotation != nil, !inkOn {
                let frame = canvas.polygons(state.drawings.map { ($0.page, $0.points) }).boundingBoxOfPath
                if !frame.isNull { canvas.showEditMenu(at: CGPoint(x: frame.midX, y: frame.minY)) }
            }
        }
        if !state.shownComments.isEmpty {
            if addedNote { addedNote = false } else { showComments(state.shownComments) }
        }
        showChoice(pdf.field)
    }

    // MARK: - Markup, notes, text boxes

    private func markupMenu() -> [UIMenuElement] {
        let selected = canvas?.state?.pdf?.textSelected == true
        return [UIMenu(options: .displayInline, children: markupActions(enabled: selected)),
                UIMenu(options: .displayInline, children: [
                    action("pdf.textBox", String(localized: "Text Box"), "character.textbox") { $0.addTextBox() },
                    action("pdf.note", String(localized: "Note"), "note.text") { $0.addNote() },
                    UIMenu(title: String(localized: "Shape"), image: UIImage(systemName: "square.on.circle"), children: shapeActions())
                ])]
    }

    /// The shapes of the other editors' insert popover, in the middle of the current page
    private func shapeActions() -> [UIAction] {
        InsertView.shapes.filter { $0.0 != "textRect" }.map { preset, symbol, title in
            action("pdf.shape.\(preset)", title, symbol) { tools in
                tools.setInk(false)
                tools.canvas?.run(edit: true) { try $0.insertShape(preset) }
            }
        }
    }

    private func markupActions(enabled: Bool = true) -> [UIAction] {
        [(PdfMarkupKind.highlight, String(localized: "Highlight"), "highlighter", "FFEB3B"),
         (.underline, String(localized: "Underline"), "underline", "3366D9"),
         (.strikeout, String(localized: "Strikethrough"), "strikethrough", "D92626")].map { kind, title, symbol, color in
            let action = action("pdf.\(kind.rawValue)", title, symbol) { $0.canvas?.run(edit: true) { try $0.markup(kind, color: color) } }
            if !enabled { action.attributes = .disabled }
            return action
        }
    }

    /// The edit menu's own commands for PDFs: marking up selected text, deleting a selected annotation
    func menuElements() -> [UIMenuElement] {
        guard editing, let pdf = canvas?.state?.pdf else { return [] }
        if pdf.textSelected {
            return markupActions() + [action("pdf.note", String(localized: "Add Note"), "note.text") { $0.addNote() }]
        }
        if pdf.annotation != nil {
            return [action("pdf.delete", String(localized: "Delete"), "trash") { $0.canvas?.run(edit: true) { try $0.deleteSelection() } }]
        }
        return []
    }

    private func action(_ identifier: String, _ title: String, _ symbol: String, _ perform: @escaping (PdfTools) -> Void) -> UIAction {
        let action = UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in self.map(perform) }
        action.accessibilityIdentifier = identifier
        return action
    }

    /// The middle of the part of the view shown: its page and the point in mm
    private var visibleCenter: (page: Int, xMm: Double, yMm: Double)? {
        guard let canvas else { return nil }
        let visible = canvas.convert(canvas.bounds, to: canvas.contentView)
        return canvas.target(at: CGPoint(x: visible.midX, y: visible.midY))
    }

    /// A text box in the middle of the view, typed into at once
    private func addTextBox() {
        guard let canvas, let (page, x, y) = visibleCenter else { return }
        setInk(false)
        canvas.becomeFirstResponder()
        // All of it on the page: sdkjs makes it 200 x 85 points
        let width = canvas.pageViews[page].bounds.width / pointsPerMm
        canvas.run(edit: true) { try $0.addFreeText(page: page, xMm: min(max(x, 36), width - 36), yMm: max(y, 16)) }
    }

    /// A note on the selected text, else in the middle of the view
    private func addNote() {
        guard let canvas else { return }
        setInk(false)
        let onText = canvas.state?.pdf?.textSelected == true
        let center = visibleCenter
        let alert = UIAlertController(title: String(localized: "Add Note"), message: nil, preferredStyle: .alert)
        alert.addTextField { $0.accessibilityIdentifier = "pdf.noteText" }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Add"), style: .default) { [weak self, weak alert] _ in
            let text = alert?.textFields?.first?.text ?? ""
            guard !text.isEmpty else { return }
            self?.addedNote = true
            canvas.run(edit: true) { session in
                if !onText, let (page, x, y) = center {
                    _ = try session.touch(.down, page: page, xMm: x, yMm: y)
                    _ = try session.touch(.up, page: page, xMm: x, yMm: y)
                }
                return try session.addComment(text)
            }
        })
        editor.present(alert, animated: true)
    }

    /// The note of a tapped annotation
    private func showComments(_ ids: [String]) {
        guard let canvas, editor.presentedViewController == nil else { return }
        EngineThread.shared.async { [weak self, session = canvas.session] in
            let comments = ((try? session.comments()) ?? []).filter { ids.contains($0.id) }
            DispatchQueue.main.async {
                guard let self, let comment = comments.first else { return }
                let text = ([comment.text] + comment.replies.map { "\($0.user): \($0.text)" }).joined(separator: "\n\n")
                let alert = UIAlertController(title: comment.user.isEmpty ? String(localized: "Note") : comment.user, message: text, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
                    self?.canvas?.run(edit: true) { try $0.deleteComment(id: comment.id) }
                })
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                self.editor.present(alert, animated: true)
            }
        }
    }

    // MARK: - Forms

    /// The options of a combo box or list box being filled, in a popover at the field, once
    /// when it is tapped; a list box's stay open and show what the engine selected
    private func showChoice(_ choice: PdfChoiceField?) {
        if let picker = editor.presentedViewController as? ChoicePicker {
            if let choice, choice.id == picker.choice.id {
                picker.choice = choice
            } else {
                picker.dismiss(animated: true)
            }
        }
        guard choice?.id != shownChoice else { return }
        shownChoice = choice?.id
        guard let choice, let canvas, canvas.pageViews.indices.contains(choice.page), editor.presentedViewController == nil else { return }
        let page = canvas.pageViews[choice.page].frame, scale = pointsPerMm
        let picker = ChoicePicker(choice: choice) { [weak canvas] index in
            canvas?.run(edit: true) { try $0.selectPdfFieldOption(index) }
        }
        picker.popoverPresentationController?.sourceView = canvas.contentView
        picker.popoverPresentationController?.sourceRect = CGRect(x: page.minX + choice.x * scale, y: page.minY + choice.y * scale,
                                                                  width: choice.width * scale, height: choice.height * scale)
        editor.present(picker, animated: true)
    }

    // MARK: - Ink

    /// Points of the content view per millimeter of the pages, at zoom 1
    private var pointsPerMm: CGFloat {
        guard let canvas, let a = canvas.target(at: CGPoint(x: 100, y: 100)),
              let b = canvas.target(at: CGPoint(x: 200, y: 100)), b.xMm > a.xMm else { return 1 }
        return 100 / CGFloat(b.xMm - a.xMm)
    }

    func setInk(_ on: Bool) {
        guard on != inkOn, let canvas else { return }
        inkOn = on
        inkButton.isSelected = on
        updateGestures()
        if on {
            canvas.editMenu.dismissMenu()
            toolPicker.setVisible(true, forFirstResponder: inkResponder)
            inkResponder.becomeFirstResponder()
            applyTool()
        } else {
            toolPicker.setVisible(false, forFirstResponder: inkResponder)
            canvas.run { try $0.stopInk() }
            if editing { canvas.becomeFirstResponder() }
        }
    }

    /// Pencil draws while editing, a finger only while the pen is on (two fingers scroll then);
    /// taps go to the page while it is off
    private func updateGestures() {
        guard let canvas else { return }
        let touchTypes = { (types: [UITouch.TouchType]) in types.map { NSNumber(value: $0.rawValue) } }
        inkGesture.isEnabled = editing
        inkGesture.allowedTouchTypes = touchTypes(inkOn ? [.direct, .pencil] : [.pencil])
        canvas.panGestureRecognizer.allowedTouchTypes = touchTypes(editing ? [.direct, .indirect, .indirectPointer] : [.direct, .indirect, .indirectPointer, .pencil])
        canvas.panGestureRecognizer.minimumNumberOfTouches = inkOn ? 2 : 1
        for recognizer in canvas.gestureRecognizers ?? [] where recognizer is UITapGestureRecognizer || recognizer === canvas.longPress {
            recognizer.isEnabled = !inkOn
        }
    }

    func toolPickerSelectedToolDidChange(_ toolPicker: PKToolPicker) {
        previousTool = currentTool
        currentTool = toolPicker.selectedTool
        applyTool()
    }

    private var erasing: Bool { currentTool is PKEraserTool }

    /// The picker's pen or eraser in the engine; the lasso doesn't draw
    private func applyTool() {
        guard inkOn, let canvas else { return }
        if erasing { return canvas.run { try $0.startInkEraser() } }
        guard let ink = currentTool as? PKInkingTool else { return canvas.run { try $0.stopInk() } }
        let color = ink.color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let hex = String(format: "%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
        let opacity = Double(alpha) * (ink.inkType == .marker ? 0.4 : 1)
        let widthMm = Double(ink.width) * 25.4 / 72
        canvas.run { try $0.startInk(color: hex, widthMm: widthMm, opacity: opacity) }
    }

    /// Apple Pencil's double tap: the eraser and back, the previous tool, or the tool picker
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard editing else { return }
        switch UIPencilInteraction.preferredTapAction {
        case .switchEraser:
            setInk(true)
            toolPicker.selectedTool = erasing ? (previousTool is PKEraserTool ? PKInkingTool(.pen, color: .black, width: 3) : previousTool)
                : PKEraserTool(.vector)
        case .switchPrevious:
            setInk(true)
            toolPicker.selectedTool = previousTool
        case .showColorPalette, .showInkAttributes:
            setInk(!inkOn)
        default: break
        }
    }

    @objc private func inkTouched(_ recognizer: UILongPressGestureRecognizer) {
        guard let canvas else { return }
        let point = recognizer.location(in: canvas.contentView)
        switch recognizer.state {
        case .began:
            // Apple Pencil starts drawing
            setInk(true)
            stroke = [point]
        case .changed:
            stroke.append(point)
        case .ended:
            finishStroke()
        default:
            stroke = []
        }
        drawStroke()
    }

    /// The stroke while it is drawn, until the engine's page shows it
    private func drawStroke() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        if let first = stroke.first {
            path.move(to: first)
            path.addLines(between: stroke)
        }
        strokeLayer.path = path
        if let ink = currentTool as? PKInkingTool {
            strokeLayer.strokeColor = ink.color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor
            strokeLayer.lineWidth = ink.width * 25.4 / 72 * pointsPerMm
            strokeLayer.opacity = ink.inkType == .marker ? 0.4 : 1
        } else {
            strokeLayer.strokeColor = UIColor.systemGray.cgColor
            strokeLayer.lineWidth = 2 / (canvas?.zoomScale ?? 1)
            strokeLayer.opacity = 0.6
        }
        CATransaction.commit()
    }

    /// Sends the stroke to the engine in one script: the pen draws it, the eraser erases the ink it crosses
    private func finishStroke() {
        guard let canvas, let first = stroke.first, let start = canvas.target(at: first) else { return }
        let page = start.page
        var points: [(Double, Double)] = []
        for point in stroke {
            guard let target = canvas.target(at: point), target.page == page else { continue }
            // ponytail: fixed 0.3 mm spacing, enough for the engine's smoothing
            if let last = points.last, abs(last.0 - target.xMm) + abs(last.1 - target.yMm) < 0.3 { continue }
            points.append((target.xMm, target.yMm))
        }
        stroke = []
        guard currentTool is PKInkingTool || erasing else { return drawStroke() }
        if points.count == 1 { points.append((points[0].0 + 0.1, points[0].1)) }
        let script = points.enumerated().map { index, point in
            "eoEngine.mouse(\(index == 0 ? 0 : index == points.count - 1 ? 2 : 1), \(page), \(point.0), \(point.1), 1, false, false);"
        }.joined()
        canvas.run(edit: true, { session in
            _ = session.execute("try { \(script) } catch (e) { eoEngine.reportError(e); }")
            return try session.state()
        }, then: { [weak self] _ in self?.clearStrokeWhenDrawn(page, tries: 100) })
    }

    /// The preview goes once the page's new base image is there (or tiles show the page)
    private func clearStrokeWhenDrawn(_ page: Int, tries: Int) {
        guard let canvas, stroke.isEmpty else { return }
        let pageView = canvas.pageViews[page]
        if tries == 0 || !pageView.needsBase || pageView.showsTiles {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                if self?.stroke.isEmpty == true { self?.drawStroke() }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.clearStrokeWhenDrawn(page, tries: tries - 1) }
    }

    // MARK: - Thumbnails

    private func toggleThumbnails() {
        if thumbnails != nil { hideThumbnails() } else { showThumbnails() }
    }

    private func showThumbnails() {
        guard let canvas else { return }
        let controller = PdfThumbnailsController(canvas: canvas) { [weak self] in
            if self?.editor.traitCollection.horizontalSizeClass == .compact { self?.hideThumbnails() }
        }
        thumbnails = controller
        thumbnailsButton.isSelected = true
        if editor.traitCollection.horizontalSizeClass == .regular {
            // ponytail: stays a sidebar when the width becomes compact (split view), hide and show it again
            editor.addChild(controller)
            controller.view.translatesAutoresizingMaskIntoConstraints = false
            editor.view.addSubview(controller.view)
            NSLayoutConstraint.activate([
                controller.view.topAnchor.constraint(equalTo: editor.view.topAnchor),
                controller.view.bottomAnchor.constraint(equalTo: editor.view.bottomAnchor),
                controller.view.trailingAnchor.constraint(equalTo: sidebarGuide.trailingAnchor),
                controller.view.widthAnchor.constraint(equalToConstant: Self.sidebarWidth)
            ])
            controller.didMove(toParent: editor)
            setSidebarWidth(Self.sidebarWidth)
        } else {
            let navigation = UINavigationController(rootViewController: controller)
            let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.hideThumbnails() })
            done.accessibilityIdentifier = "pdf.thumbnails.done"
            controller.navigationItem.rightBarButtonItem = done
            if let sheet = navigation.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
            }
            navigation.presentationController?.delegate = controller
            controller.onDismiss = { [weak self] in
                self?.thumbnails = nil
                self?.thumbnailsButton.isSelected = false
            }
            editor.present(navigation, animated: true)
        }
    }

    private func hideThumbnails() {
        guard let controller = thumbnails else { return }
        thumbnails = nil
        thumbnailsButton.isSelected = false
        if controller.parent === editor {
            controller.willMove(toParent: nil)
            setSidebarWidth(0) {
                controller.view.removeFromSuperview()
                controller.removeFromParent()
            }
        } else {
            controller.navigationController?.dismiss(animated: true)
        }
    }

    private func setSidebarWidth(_ width: CGFloat, completion: (() -> Void)? = nil) {
        editor.view.layoutIfNeeded()
        sidebarWidth.constant = width
        UIView.animate(withDuration: 0.3, animations: { self.editor.view.layoutIfNeeded() }) { _ in completion?() }
    }
}

/// The options of a combo box or list box: a tap chooses one (a combo box's closes the list)
private final class ChoicePicker: UITableViewController, UIPopoverPresentationControllerDelegate {
    var choice: PdfChoiceField { didSet { tableView.reloadData() } }
    private let onSelect: (Int) -> Void

    init(choice: PdfChoiceField, onSelect: @escaping (Int) -> Void) {
        self.choice = choice
        self.onSelect = onSelect
        super.init(style: .plain)
        modalPresentationStyle = .popover
        popoverPresentationController?.delegate = self
        preferredContentSize = CGSize(width: 240, height: min(CGFloat(choice.options.count) * 44, 352))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.accessibilityIdentifier = "pdf.fieldOptions"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "option")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { choice.options.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "option", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = choice.options[indexPath.row]
        cell.contentConfiguration = content
        let selected = choice.selected.contains(indexPath.row)
        cell.accessoryType = selected ? .checkmark : .none
        cell.accessibilityTraits = selected ? [.button, .selected] : .button
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onSelect(indexPath.row)
        if choice.type == .comboBox { dismiss(animated: true) }
    }

    // A popover on iPhone too, next to the field
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}

/// Takes the first responder while the pen is on, so that the tool picker shows without the keyboard
private final class InkResponder: UIView {
    weak var canvas: PageCanvasView?
    override var canBecomeFirstResponder: Bool { true }
    // The picker's undo and redo are the engine's
    override var undoManager: UndoManager? { canvas?.engineUndoManager }
}

extension PageCanvasView {
    /// Previous and Next field above the keyboard while filling a PDF's form
    override var inputAccessoryView: UIView? { state?.pdf != nil && showsKeyboard ? pdfTools?.formBar : nil }
}
#endif
