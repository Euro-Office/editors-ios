// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// Takes the keyboard's input. The document's text stays in the engine: the keyboard only sees
/// the text it is composing (marked text: CJK input, dead keys), which goes to the engine as
/// composing text and is committed when the keyboard unmarks it, as on Android.
extension PageCanvasView: UITextInput {

    // MARK: - Typing

    var hasText: Bool { true }

    func insertText(_ text: String) {
        clearMarkedText()
        switch text {
        case "\n": key(13)
        case "\t": key(9)
        default: run(edit: true, reveal: true) { try $0.commitText(text) }
        }
    }

    func deleteBackward() {
        clearMarkedText()
        key(8)
    }

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        let text = markedText ?? ""
        self.markedText = text
        markedSelection = selectedRange
        composing = true
        run(edit: true, reveal: true) { try $0.setComposingText(text) }
    }

    func unmarkText() {
        guard composing else { return }
        clearMarkedText()
        run(edit: true) { try $0.finishComposingText() }
    }

    /// The engine ended the composed text (a tap, a key): the keyboard forgets it too.
    func endComposition() {
        guard composing else { return }
        inputDelegate?.textWillChange(self)
        clearMarkedText()
        inputDelegate?.textDidChange(self)
    }

    private func clearMarkedText() {
        composing = false
        markedText = ""
        markedSelection = NSRange(location: 0, length: 0)
    }

    // MARK: - The marked text as the keyboard's document

    var markedTextRange: UITextRange? { composing ? TextOffsetRange(0, markedText.utf16.count) : nil }

    var selectedTextRange: UITextRange? {
        get { TextOffsetRange(markedSelection.location, markedSelection.location + markedSelection.length) }
        // ponytail: moving the cursor with the keyboard's space bar does nothing until there is a text model (M2b)
        set {}
    }

    var beginningOfDocument: UITextPosition { TextOffset(0) }

    var endOfDocument: UITextPosition { TextOffset(markedText.utf16.count) }

    func text(in range: UITextRange) -> String? {
        guard let range = range as? TextOffsetRange else { return nil }
        let text = markedText as NSString
        let start = min(range.from.offset, text.length), end = min(range.to.offset, text.length)
        return text.substring(with: NSRange(location: start, length: max(end - start, 0)))
    }

    func replace(_ range: UITextRange, withText text: String) { insertText(text) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let from = fromPosition as? TextOffset, let to = toPosition as? TextOffset else { return nil }
        return TextOffsetRange(from.offset, to.offset)
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let position = position as? TextOffset else { return nil }
        let result = position.offset + offset
        return (0...markedText.utf16.count).contains(result) ? TextOffset(result) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left: self.position(from: position, offset: -offset)
        case .right: self.position(from: position, offset: offset)
        default: nil
        }
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let a = (position as? TextOffset)?.offset ?? 0, b = (other as? TextOffset)?.offset ?? 0
        return a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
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

    // MARK: - Geometry: the cursor, where the keyboard shows its candidates

    func firstRect(for range: UITextRange) -> CGRect { caretRect(for: range.start) }

    func caretRect(for position: UITextPosition) -> CGRect {
        caretFrame.map { contentView.convert($0, to: self) } ?? .zero
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }

    func closestPosition(to point: CGPoint) -> UITextPosition? { endOfDocument }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.end }

    func characterRange(at point: CGPoint) -> UITextRange? { nil }
}

/// A position in the marked text, in UTF-16 units.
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
#endif
