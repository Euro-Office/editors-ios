// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// Takes the keyboard's input. The keyboard's document is the paragraph at the cursor
/// (`textContext`, from the engine after each command), so it can correct, capitalize and predict.
/// The main thread never waits for the engine (spell checking waits for the main thread), so
/// the keyboard's edits change `textContext` at once and the engine's paragraph replaces it once
/// all of them are done; the keyboard hears of other changes (taps, keys, undo).
///
/// Marked text (CJK input, dead keys) goes to the engine as composing text. Positions are UTF-16
/// offsets in the paragraph, placed by the cursor lines of its offsets (`textGeometry`, fetched once
/// the keyboard rests), or points (`TextPoint`) where the loupe and the selection handles are
/// outside the paragraph: the engine places the cursor or selects there.
extension PageCanvasView: UITextInput {

    // MARK: - The engine's paragraph

    /// Takes the paragraph after a command; `keyboard` if the keyboard sent the command.
    func received(_ context: TextContext?, keyboard: Bool) {
        if keyboard { keyboardCommands -= 1 }
        guard keyboardCommands == 0 else { return }
        guard editing else { return textContext = nil }
        var context = context
        // The engine's cursor stays at the end of the marked text, the keyboard's may be in it
        if keyboard, markedRange != nil, let local = textContext {
            context?.start = local.start
            context?.end = local.end
        }
        let same = context?.text == textContext?.text && context?.start == textContext?.start && context?.end == textContext?.end
        // Telling the keyboard of its own edits would reset its corrections
        if same {
            textContext = context
        } else {
            if !keyboard { markedRange = nil }
            inputDelegate?.selectionWillChange(self)
            inputDelegate?.textWillChange(self)
            textContext = context
            inputDelegate?.textDidChange(self)
            inputDelegate?.selectionDidChange(self)
        }
        if needsGeometry { requestGeometry() }
        updateOverlays()
        updateSelectionDisplay(selectionChanged: !same)
        if takesText != showsKeyboard {
            showsKeyboard = takesText
            showAssistantBar(showsKeyboard)
            reloadInputViews()
        }
    }

    /// Runs a command of the keyboard, after changing `textContext` as it will.
    private func send(_ text: String, replacing start: Int, _ end: Int, _ command: @escaping (EditorSession) throws -> EditorState) {
        if var context = textContext {
            let utf16 = Array(context.text.utf16)
            let start = min(start, utf16.count), end = min(max(end, start), utf16.count)
            context.text = String(decoding: utf16[..<start] + Array(text.utf16) + utf16[end...], as: UTF16.self)
            context.start = start + text.utf16.count
            context.end = context.start
            textContext = context
        }
        sendCommand(command)
    }

    private func sendCommand(edit: Bool = true, _ command: @escaping (EditorSession) throws -> EditorState) {
        keyboardCommands += 1
        run(edit: edit, reveal: true, keyboard: true, command)
    }

    /// Not while a picture or shape is selected without a cursor in its text: sdkjs would drop the
    /// first character and put the next ones next to it. Its keys (Delete, arrows) still work.
    /// Slides only have text in their shapes, PDFs only with a cursor (in a field, a text box).
    var takesText: Bool {
        (textContext != nil || state?.drawings.isEmpty != false && (state?.currentPage ?? -1) < 0)
            && (state?.pdf == nil || state?.cursor != nil)
    }

    /// The keyboard's suggestions and, on iPad, its shortcuts bar, which stays without the keyboard
    private func showAssistantBar(_ show: Bool) {
        let item = inputAssistantItem
        if assistantGroups == nil { assistantGroups = (item.leadingBarButtonGroups, item.trailingBarButtonGroups) }
        item.leadingBarButtonGroups = show ? assistantGroups?.leading ?? [] : []
        item.trailingBarButtonGroups = show ? assistantGroups?.trailing ?? [] : []
    }

    /// No keyboard while it can't type
    override var inputView: UIView? {
        get { showsKeyboard ? nil : noKeyboard }
        set {}
    }

    private var selection: (start: Int, end: Int) { (textContext?.start ?? 0, textContext?.end ?? 0) }

    // MARK: - Typing

    var hasText: Bool { !(textContext?.text.isEmpty ?? true) }

    func insertText(_ text: String) {
        guard takesText else { return }
        let (start, end) = markedRange.map { ($0.location, $0.location + $0.length) } ?? selection
        markedRange = nil
        switch text {
        case "\n":
            // The rest of the paragraph goes into the next one
            if var context = textContext {
                context.text = String(decoding: Array(context.text.utf16).dropFirst(end), as: UTF16.self)
                context.start = 0
                context.end = 0
                textContext = context
            }
            sendCommand { try $0.keyDown(13) }
        case "\t": send(text, replacing: start, end) { try $0.keyDown(9) }
        default: send(text, replacing: start, end) { try $0.commitText(text) }
        }
    }

    func deleteBackward() {
        markedRange = nil
        var (start, end) = selection
        if start == end {
            // At the paragraph's start it joins the one before, which the keyboard doesn't know yet
            guard start > 0, let text = textContext?.text as NSString? else { return sendCommand { try $0.keyDown(8) } }
            start = text.rangeOfComposedCharacterSequence(at: start - 1).location
        }
        send("", replacing: start, end) { try $0.keyDown(8) }
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard let range = range as? TextOffsetRange else { return insertText(text) }
        markedRange = nil
        let start = range.from.offset, end = range.to.offset
        send(text, replacing: start, end) { try $0.replaceText(start: start, end: end, with: text) }
    }

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        guard takesText else { return }
        let text = markedText ?? ""
        let marked = markedRange ?? NSRange(location: selection.start, length: selection.end - selection.start)
        send(text, replacing: marked.location, marked.location + marked.length) { try $0.setComposingText(text) }
        markedRange = NSRange(location: marked.location, length: text.utf16.count)
        // The keyboard's cursor in the marked text; the engine's stays at its end
        let length = text.utf16.count
        textContext?.start = marked.location + min(selectedRange.location, length)
        textContext?.end = marked.location + min(selectedRange.location + selectedRange.length, length)
    }

    func unmarkText() {
        guard markedRange != nil else { return }
        markedRange = nil
        sendCommand { try $0.finishComposingText() }
    }

    /// The engine ended the composed text (a tap, a key): the keyboard forgets it too.
    func endComposition() {
        guard markedRange != nil else { return }
        inputDelegate?.textWillChange(self)
        markedRange = nil
        inputDelegate?.textDidChange(self)
    }

    // MARK: - The paragraph as the keyboard's document

    var markedTextRange: UITextRange? { markedRange.map { TextOffsetRange($0.location, $0.location + $0.length) } }

    var selectedTextRange: UITextRange? {
        get { textContext.map { TextOffsetRange($0.start, $0.end) } }
        set {
            guard editing, let newValue else { return }
            if let range = newValue as? TextOffsetRange {
                let start = range.from.offset, end = range.to.offset
                guard start != selection.start || end != selection.end else { return }
                textContext?.start = start
                textContext?.end = end
                markedRange = nil
                return sendCommand(edit: false) { try $0.setTextSelection(start: start, end: end) }
            }
            // The loupe or a selection handle: the engine finds the text at the point
            guard let start = target(of: newValue.start), let end = target(of: newValue.end) else { return }
            endComposition()
            if newValue.isEmpty || newValue.start is TextOffset {
                // The cursor, or the end handle: extends from the selection's start, as Shift-tap
                let extend = !newValue.isEmpty
                run({ session in
                    _ = try session.touch(.down, page: end.page, xMm: end.xMm, yMm: end.yMm, extend: extend)
                    return try session.touch(.up, page: end.page, xMm: end.xMm, yMm: end.yMm, extend: extend)
                })
            } else {
                run({ try $0.select(startPage: start.page, startXMm: start.xMm, startYMm: start.yMm,
                                    endPage: end.page, endXMm: end.xMm, endYMm: end.yMm) })
            }
        }
    }

    var beginningOfDocument: UITextPosition { TextOffset(0) }

    var endOfDocument: UITextPosition { TextOffset(textContext?.text.utf16.count ?? 0) }

    func text(in range: UITextRange) -> String? {
        guard let range = range as? TextOffsetRange, let text = textContext?.text as NSString? else { return nil }
        let start = min(range.from.offset, text.length), end = min(range.to.offset, text.length)
        return text.substring(with: NSRange(location: start, length: max(end - start, 0)))
    }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        if let from = fromPosition as? TextOffset, let to = toPosition as? TextOffset {
            return TextOffsetRange(from.offset, to.offset)
        }
        return TextPointRange(fromPosition, toPosition)
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let position = position as? TextOffset else { return nil }
        let result = position.offset + offset
        return (0...(textContext?.text.utf16.count ?? 0)).contains(result) ? TextOffset(result) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left: self.position(from: position, offset: -offset)
        case .right: self.position(from: position, offset: offset)
        default: nil
        }
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        if let a = (position as? TextOffset)?.offset, let b = (other as? TextOffset)?.offset {
            return a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
        }
        // Points by lines, then from left to right
        guard let a = contentPoint(of: position), let b = contentPoint(of: other) else { return .orderedSame }
        if abs(a.y - b.y) > (caretFrame?.height ?? 10) / 2 { return a.y < b.y ? .orderedAscending : .orderedDescending }
        return a.x < b.x ? .orderedAscending : a.x > b.x ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        ((toPosition as? TextOffset)?.offset ?? 0) - ((from as? TextOffset)?.offset ?? 0)
    }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        direction == .left || direction == .up
            ? textRange(from: beginningOfDocument, to: position) : textRange(from: position, to: endOfDocument)
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection { .natural }

    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // MARK: - Geometry: the cursor lines of the paragraph's offsets

    /// Offsets this many before and after the selection: the engine takes O(n) per offset
    private static let geometrySpan = 300

    private var geometry: TextGeometry? { textGeometry?.covers(textContext) == true ? textGeometry : nil }

    /// Another paragraph, text or layout, or the selection near the end of the known offsets
    private var needsGeometry: Bool {
        guard editing, let context = textContext else { return false }
        guard let geometry, state?.dirtyPages.isEmpty != false else { return true }
        let margin = Self.geometrySpan / 3
        return geometry.first > 0 && context.start - geometry.first < margin
            || geometry.last < context.text.utf16.count && geometry.last - context.end < margin
    }

    /// Fetches the cursor lines once the keyboard rests (typing changes them), on the engine's
    /// thread; the main thread answers from them without waiting
    private func requestGeometry() {
        geometryRequest += 1
        let request = geometryRequest
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, request == geometryRequest, keyboardCommands == 0, let context = textContext else { return }
            let offsets = Array(max(context.start - Self.geometrySpan, 0)...min(context.end + Self.geometrySpan, context.text.utf16.count))
            EngineThread.shared.async { [weak self, session] in
                guard let current = try? session.textContext(), current.id == context.id, current.text == context.text,
                      let carets = try? session.caretRects(at: offsets), carets.count == offsets.count else { return }
                let geometry = TextGeometry(id: context.id, text: context.text, first: offsets[0], carets: carets)
                DispatchQueue.main.async {
                    guard let self, request == self.geometryRequest else { return }
                    self.textGeometry = geometry
                    self.updateSelectionDisplay()
                }
            }
        }
    }

    /// A cursor line's rectangle in this view
    private func rect(of caret: Cursor) -> CGRect? {
        guard let top = contentPoint(page: caret.page, caret.x1, caret.y1),
              let bottom = contentPoint(page: caret.page, caret.x2, caret.y2) else { return nil }
        return contentView.convert(CGRect(x: min(top.x, bottom.x), y: min(top.y, bottom.y),
                                          width: abs(bottom.x - top.x), height: abs(bottom.y - top.y)), to: self)
    }

    /// Where a position is in the content view: its point, its cursor line, or an end of the engine's selection
    private func contentPoint(of position: UITextPosition) -> CGPoint? {
        if let point = position as? TextPoint { return point.point }
        guard let offset = (position as? TextOffset)?.offset else { return nil }
        if let caret = geometry?.caret(at: offset), let rect = rect(of: caret) {
            return contentView.convert(CGPoint(x: rect.midX, y: rect.midY), from: self)
        }
        let areas = selectionAreas
        guard let first = areas.first, let last = areas.last else { return caretFrame.map { CGPoint(x: $0.midX, y: $0.midY) } }
        // Just inside the text, so that the engine finds it there
        return offset <= selection.start ? CGPoint(x: first.minX + 0.5, y: first.midY) : CGPoint(x: last.maxX - 0.5, y: last.midY)
    }

    /// The page and the point on it in millimeters of a position, for the engine
    private func target(of position: UITextPosition) -> (page: Int, xMm: Double, yMm: Double)? {
        contentPoint(of: position).flatMap { target(at: $0) }
    }

    /// The engine's selection as rectangles in the content view
    private var selectionAreas: [CGRect] {
        (state?.selection ?? []).map { polygons([($0.page, $0.points)]).boundingBoxOfPath }.filter { !$0.isNull }
    }

    func firstRect(for range: UITextRange) -> CGRect {
        selectionRects(for: range).first?.rect ?? caretRect(for: range.end)
    }

    func caretRect(for position: UITextPosition) -> CGRect {
        if let offset = (position as? TextOffset)?.offset {
            // The engine's cursor, unless the keyboard or a handle moved it and the engine is still to follow
            if offset == selection.end, keyboardCommands == 0, let caret = caretFrame { return contentView.convert(caret, to: self) }
            if let caret = geometry?.caret(at: offset), let rect = rect(of: caret) { return rect }
            if let caret = caretFrame { return contentView.convert(caret, to: self) }
        }
        guard let point = contentPoint(of: position), let line = caretFrame ?? selectionAreas.first else { return .zero }
        return contentView.convert(CGRect(x: point.x, y: point.y - line.height / 2, width: 0, height: line.height), to: self)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        guard !range.isEmpty else { return [] }
        var rects = selectionAreas.map { contentView.convert($0, to: self) }
        // The engine's selection while it is the keyboard's: it may go on in other paragraphs
        let engines = keyboardCommands == 0 && (range as? TextOffsetRange).map { ($0.from.offset, $0.to.offset) == selection } == true
        if !engines, let range = range as? TextOffsetRange, let geometry {
            let lines = geometry.lineBoxes(from: range.from.offset, to: range.to.offset).compactMap { box -> CGRect? in
                guard let start = contentPoint(page: box.page, box.x1, box.y1), let end = contentPoint(page: box.page, box.x2, box.y2) else { return nil }
                return contentView.convert(CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y), to: self)
            }
            if !lines.isEmpty { rects = lines }
        }
        return rects.indices.map { SelectionRect(rects[$0], containsStart: $0 == 0, containsEnd: $0 == rects.count - 1) }
    }

    /// An offset where the paragraph has lines, else the point
    func closestPosition(to point: CGPoint) -> UITextPosition? {
        let point = contentView.convert(point, from: self)
        if let geometry, let target = target(at: point), let offset = geometry.offset(page: target.page, x: target.xMm, y: target.yMm) {
            return TextOffset(offset)
        }
        return TextPoint(point)
    }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        guard let offset = (closestPosition(to: point) as? TextOffset)?.offset, let range = range as? TextOffsetRange else { return closestPosition(to: point) }
        return TextOffset(min(max(offset, range.from.offset), range.to.offset))
    }

    func characterRange(at point: CGPoint) -> UITextRange? {
        guard let offset = (closestPosition(to: point) as? TextOffset)?.offset, let text = textContext?.text as NSString?, text.length > 0 else { return nil }
        let character = text.rangeOfComposedCharacterSequence(at: min(offset, text.length - 1))
        return TextOffsetRange(character.location, character.location + character.length)
    }
}

extension PageCanvasView: UITextInteractionDelegate {
    /// The loupe and the selection handles while there is text at the cursor; a selected picture
    /// or shape takes long presses (PageCanvasView+Editing)
    func interactionShouldBegin(_ interaction: UITextInteraction, at point: CGPoint) -> Bool {
        editing && textContext != nil && state?.drawings.isEmpty != false
    }

    /// UITextInteraction's cursor, selection and handles: shown while the keyboard sees the
    /// text, and moved with the engine's cursor and the zoom
    /// `selectionChanged` false: only the geometry changed (the keyboard's own edit, zoom)
    func updateSelectionDisplay(selectionChanged: Bool = true) {
        guard let display = interactions.lazy.compactMap({ $0 as? UITextSelectionDisplayInteraction }).first else { return }
        display.isActivated = editing && isFirstResponder && textContext != nil
        if selectionChanged { display.setNeedsSelectionUpdate() } else { display.layoutManagedSubviews() }
    }

    /// UITextInteraction draws the system's cursor, selection and handles and shows the loupe;
    /// taps stay the engine's (PageCanvasView+Editing), as they reach other paragraphs, shapes and spelling
    func addTextInteraction() {
        textInteraction.textInput = self
        textInteraction.delegate = self
        addInteraction(textInteraction)
        for recognizer in textInteraction.gesturesForFailureRequirements where recognizer is UITapGestureRecognizer {
            recognizer.isEnabled = false
        }
    }
}

/// A position in the paragraph, in UTF-16 units.
final class TextOffset: UITextPosition {
    let offset: Int
    init(_ offset: Int) { self.offset = offset }
}

final class TextOffsetRange: UITextRange {
    let from: TextOffset, to: TextOffset
    init(_ from: Int, _ to: Int) {
        self.from = TextOffset(from)
        self.to = TextOffset(to)
    }
    override var start: UITextPosition { from }
    override var end: UITextPosition { to }
    override var isEmpty: Bool { from.offset == to.offset }
}

/// A point in the content view: where the loupe or a selection handle is.
final class TextPoint: UITextPosition {
    let point: CGPoint
    init(_ point: CGPoint) { self.point = point }
}

/// A range with a point at one end or both.
final class TextPointRange: UITextRange {
    private let from: UITextPosition, to: UITextPosition
    init(_ from: UITextPosition, _ to: UITextPosition) {
        self.from = from
        self.to = to
    }
    override var start: UITextPosition { from }
    override var end: UITextPosition { to }
    override var isEmpty: Bool { from === to || (from as? TextPoint).map { $0.point == (to as? TextPoint)?.point } == true }
}

final class SelectionRect: UITextSelectionRect {
    private let frame: CGRect, start: Bool, end: Bool
    init(_ frame: CGRect, containsStart: Bool, containsEnd: Bool) {
        self.frame = frame
        start = containsStart
        end = containsEnd
    }
    override var rect: CGRect { frame }
    override var writingDirection: NSWritingDirection { .natural }
    override var containsStart: Bool { start }
    override var containsEnd: Bool { end }
    override var isVertical: Bool { false }
}
#endif
