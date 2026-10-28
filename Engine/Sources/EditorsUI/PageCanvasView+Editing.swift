// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit
import UniformTypeIdentifiers

/// Editing as in Pages: a tap places the cursor (and shows the edit menu when it is on the
/// cursor), a double tap selects a word, a long press shows the loupe (UITextInteraction, see
/// PageCanvasView+TextInput) or drags a selected picture or shape, Shift-tap extends the
/// selection, a tap on a misspelled word shows its suggestions. Keys and the edit menu's
/// commands go to the engine.
extension PageCanvasView {

    func addGestures() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        // Not waiting for a double tap: the cursor moves right away, as in Pages
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        longPress.addTarget(self, action: #selector(longPressed))
        addGestureRecognizer(longPress)
    }

    /// A long press selects in text the keyboard doesn't see and moves pictures and shapes;
    /// UITextInteraction's loupe takes it elsewhere
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === longPress else { return super.gestureRecognizerShouldBegin(recognizer) }
        return !interactionShouldBegin(textInteraction, at: recognizer.location(in: self))
    }

    override var canBecomeFirstResponder: Bool { editing }

    override var undoManager: UndoManager? { editing ? engineUndoManager : super.undoManager }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: contentView)
        guard editing, let target = target(at: point) else { return }
        let onCaret = isFirstResponder && caretFrame.map { $0.insetBy(dx: -22 / zoomScale, dy: -11 / zoomScale).contains(point) } == true
        let extend = recognizer.modifierFlags.contains(.shift)
        endComposition()
        becomeFirstResponder()
        let spellChecker = spellChecker
        run({ session in
            _ = try session.touch(.down, page: target.page, xMm: target.xMm, yMm: target.yMm, extend: extend)
            let state = try session.touch(.up, page: target.page, xMm: target.xMm, yMm: target.yMm, extend: extend)
            return try Self.withSuggestions(state, session, spellChecker)
        }, then: { [weak self] state in
            // On a misspelled word: its suggestions
            if onCaret || state.spelling?.word != nil { self?.showEditMenu(at: point) }
        })
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: contentView)
        guard editing else { return zoom(at: point) }
        guard let target = target(at: point) else { return }
        run({ session in
            _ = try session.touch(.down, page: target.page, xMm: target.xMm, yMm: target.yMm, clickCount: 2)
            return try session.touch(.up, page: target.page, xMm: target.xMm, yMm: target.yMm, clickCount: 2)
        }, then: { [weak self] _ in self?.showEditMenu(at: point) })
    }

    // ponytail: no scrolling at the edges while dragging
    @objc private func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        let point = recognizer.location(in: contentView)
        guard editing, let target = target(at: point) else { return }
        let action: TouchAction
        switch recognizer.state {
        case .began:
            endComposition()
            becomeFirstResponder()
            editMenu.dismissMenu()
            action = .down
        case .changed: action = .move
        case .ended, .cancelled: action = .up
        default: return
        }
        run({ try $0.touch(action, page: target.page, xMm: target.xMm, yMm: target.yMm) },
            then: { [weak self] _ in if action == .up { self?.showEditMenu(at: point) } })
    }

    func showEditMenu(at contentPoint: CGPoint) {
        let point = convert(contentPoint, from: contentView)
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    // MARK: - Edit menu and keyboard shortcuts

    private var hasSelection: Bool { state.map { !$0.selection.isEmpty || !$0.drawings.isEmpty } ?? false }

    /// sdkjs' own format keeps the formatting; documents and presentations have their own
    private var internalType: String { "eu.eurooffice.editors.\((state?.currentPage ?? -1) >= 0 ? "slides" : "documents")" }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(cut(_:)), #selector(copy(_:)): editing && hasSelection
        case #selector(paste(_:)): editing && (UIPasteboard.general.hasStrings || UIPasteboard.general.contains(pasteboardTypes: [internalType]))
        case #selector(selectAll(_:)): editing
        // The keyboard sees no text to fill in (AutoFill, text from the camera)
        default: !NSStringFromSelector(action).localizedCaseInsensitiveContains("fill")
            && action != #selector(captureTextFromCamera(_:)) && super.canPerformAction(action, withSender: sender)
        }
    }

    override func cut(_ sender: Any?) { copySelection(cut: true) }

    override func copy(_ sender: Any?) { copySelection(cut: false) }

    private func copySelection(cut: Bool) {
        let internalType = internalType
        run(edit: cut, { session in
            let content = try session.copy()
            DispatchQueue.main.async {
                var item: [String: Any] = [UTType.utf8PlainText.identifier: content.text]
                if !content.internal.isEmpty { item[internalType] = Data(content.internal.utf8) }
                UIPasteboard.general.setItems([item])
            }
            return cut ? try session.cut() : try session.state()
        })
    }

    override func paste(_ sender: Any?) {
        let pasteboard = UIPasteboard.general
        let text = pasteboard.string ?? ""
        let internalText = pasteboard.data(forPasteboardType: internalType).flatMap { String(data: $0, encoding: .utf8) }
        endComposition()
        run(edit: true, reveal: true) { try $0.paste(text, internal: internalText) }
    }

    override func selectAll(_ sender: Any?) {
        endComposition()
        run({ try $0.selectAll() }, then: { [weak self] _ in self?.showEditMenuAtSelection() })
    }

    /// Shows the edit menu above the visible part of the selection
    func showEditMenuAtSelection() {
        let visible = convert(bounds, to: contentView)
        let selection = (selectionFrame ?? visible).intersection(visible)
        showEditMenu(at: CGPoint(x: selection.midX, y: selection.isNull ? visible.midY : selection.minY))
    }

    override var keyCommands: [UIKeyCommand]? { editing ? Self.keyCommands : nil }

    /// Keys the text system doesn't send as text, with their web key codes: arrows, Home, End,
    /// Page Up and Down, forward delete; with Option by words, with Command to the line's or
    /// the document's start or end
    private static let keyCommands: [UIKeyCommand] = {
        func command(_ input: String, _ flags: UIKeyModifierFlags, _ keyCode: Int, ctrl: Bool) -> UIKeyCommand {
            let command = UIKeyCommand(title: "", action: #selector(keyPressed), input: input, modifierFlags: flags,
                                       propertyList: [keyCode, flags.contains(.shift), ctrl])
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        let keys = [(UIKeyCommand.inputLeftArrow, 37), (UIKeyCommand.inputUpArrow, 38), (UIKeyCommand.inputRightArrow, 39),
                    (UIKeyCommand.inputDownArrow, 40), (UIKeyCommand.inputHome, 36), (UIKeyCommand.inputEnd, 35),
                    (UIKeyCommand.inputPageUp, 33), (UIKeyCommand.inputPageDown, 34), (UIKeyCommand.inputDelete, 46)]
        let lineAndDocument = [(UIKeyCommand.inputLeftArrow, 36, false), (UIKeyCommand.inputRightArrow, 35, false),
                               (UIKeyCommand.inputUpArrow, 36, true), (UIKeyCommand.inputDownArrow, 35, true)]
        return keys.flatMap { input, keyCode in
            [[], .shift, .alternate, [.alternate, .shift]].map { command(input, $0, keyCode, ctrl: $0.contains(.alternate)) }
        } + lineAndDocument.flatMap { input, keyCode, ctrl in
            [.command, [.command, .shift]].map { command(input, $0, keyCode, ctrl: ctrl) }
        } + [command("\t", .shift, 9, ctrl: false)]
    }()

    @objc private func keyPressed(_ command: UIKeyCommand) {
        guard let values = command.propertyList as? [Any], let keyCode = values[0] as? Int,
              let shift = values[1] as? Bool, let ctrl = values[2] as? Bool else { return }
        key(keyCode, shift: shift, ctrl: ctrl)
    }

    func key(_ keyCode: Int, shift: Bool = false, ctrl: Bool = false) {
        endComposition()
        editMenu.dismissMenu()
        run(edit: [8, 9, 13, 46].contains(keyCode), reveal: true) { try $0.keyDown(keyCode, shift: shift, ctrl: ctrl) }
    }
}
#endif
