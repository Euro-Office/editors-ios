// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// Find and replace through the system's find bar (`findInteraction`): the engine searches and
/// selects the current match, which the canvas shows and scrolls to.
extension PageCanvasView: UIFindInteractionDelegate {

    func findInteraction(_ interaction: UIFindInteraction, sessionFor view: UIView) -> UIFindSession? {
        EngineFindSession(canvas: self)
    }

    func findInteraction(_ interaction: UIFindInteraction, didEnd session: UIFindSession) {
        run { try $0.endFind() }
    }

    func revealSelection() {
        guard let selection = selectionFrame else { return }
        scrollRectToVisible(contentView.convert(selection, to: self).insetBy(dx: -24, dy: -48), animated: true)
    }
}

final class EngineFindSession: UIFindSession {

    private weak var canvas: PageCanvasView?
    private var search: SearchState?
    private var query = ""
    private var matchCase = false
    private var wholeWords = false

    init(canvas: PageCanvasView) {
        self.canvas = canvas
        super.init()
    }

    override var resultCount: Int { search?.count ?? 0 }

    override var highlightedResultIndex: Int { search.map { $0.current >= 0 ? $0.current : NSNotFound } ?? NSNotFound }

    override var supportsReplacement: Bool { canvas?.editing == true }

    // ponytail: "Starts With" searches as "Contains", the engine has whole words only
    override func performSearch(query: String, options: UITextSearchOptions?) {
        self.query = query
        matchCase = !(options?.stringCompareOptions.contains(.caseInsensitive) ?? true)
        wholeWords = options?.wordMatchMethod == .fullWord
        find(forward: true)
    }

    override func highlightNextResult(in direction: UITextStorageDirection) {
        find(forward: direction == .forward)
    }

    override func invalidateFoundResults() {
        search = nil
        canvas?.findInteraction.updateResultCount()
        canvas?.run { try $0.endFind() }
    }

    override func performSingleReplacement(query: String, replacementString: String, options: UITextSearchOptions?) {
        replace(with: replacementString, all: false)
    }

    override func replaceAll(searchQuery: String, replacementString: String, options: UITextSearchOptions?) {
        replace(with: replacementString, all: true)
    }

    private func find(forward: Bool) {
        guard !query.isEmpty else { return }
        let (query, matchCase, wholeWords) = (query, matchCase, wholeWords)
        canvas?.run({ try $0.find(query, matchCase: matchCase, wholeWords: wholeWords, forward: forward) }, then: show)
    }

    private func replace(with replacement: String, all: Bool) {
        guard !query.isEmpty else { return }
        let (query, matchCase, wholeWords) = (query, matchCase, wholeWords)
        canvas?.run(edit: true, { try $0.replace(query, with: replacement, matchCase: matchCase, wholeWords: wholeWords, all: all) },
                    then: show)
    }

    private func show(_ state: EditorState) {
        search = state.search
        canvas?.findInteraction.updateResultCount()
        canvas?.revealSelection()
    }
}
#endif
