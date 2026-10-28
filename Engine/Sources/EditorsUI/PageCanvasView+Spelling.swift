// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// Spell checking while editing: the engine asks for words to check (`SpellingState.pending`),
/// `UITextChecker` answers in slices on the engine's thread and the engine underlines the
/// misspelled ones. A tap on one shows its suggestions in the edit menu.
extension PageCanvasView: UIEditMenuInteractionDelegate {

    /// Turns spell checking on (with the system's languages) or off (no underlines while viewing).
    func spellCheck(_ on: Bool) {
        if on, spellChecker == nil {
            let checker = TextChecker()
            spellChecker = WordSpellChecker(languages: UITextChecker.availableLanguages,
                                            fallback: UITextInputMode.activeInputModes.first?.primaryLanguage,
                                            isCorrect: checker.isCorrect, guesses: checker.guesses)
        }
        let languages = UITextChecker.availableLanguages
        run { session in
            guard on else { return try session.setSpellCheck(false) }
            _ = try session.setSpellCheck(true)
            return try session.setSpellLanguages(WordSpellChecker.lcids(for: languages))
        }
    }

    /// Answers the engine's requests for 30 ms at a time, so that edits get in between.
    func checkSpelling(_ state: EditorState) {
        guard editing, state.spelling?.pending == true, let spellChecker, !checkingSpelling else { return }
        checkingSpelling = true
        run({ try $0.checkSpelling(spellChecker, budgetMs: 30) }, then: { [weak self] state in
            self?.checkingSpelling = false
            self?.checkSpelling(state)
        })
    }

    /// After a tap on a misspelled word: its suggestions, which the engine asks the checker for.
    static func withSuggestions(_ state: EditorState, _ session: EditorSession, _ spellChecker: SpellChecker?) throws -> EditorState {
        guard let spellChecker, state.spelling?.word != nil, state.spelling?.word?.variants == nil else { return state }
        return try session.checkSpelling(spellChecker, budgetMs: 30)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard editing, spellChecker != nil, let word = state?.spelling?.word else {
            return UIMenu(children: suggestedActions + (pdfTools?.menuElements() ?? []))
        }
        let replacements = (word.variants ?? []).map { variant in
            UIAction(title: variant) { [weak self] _ in self?.run(edit: true) { try $0.replaceMisspelled(variant) } }
        }
        let learn = UIAction(title: String(localized: "Learn Spelling")) { [weak self] _ in
            UITextChecker.learnWord(word.word)
            self?.run { try $0.ignoreMisspelled(all: true) }
        }
        let ignore = UIAction(title: String(localized: "Ignore Spelling")) { [weak self] _ in
            self?.run { try $0.ignoreMisspelled(all: true) }
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: replacements),
                                 UIMenu(options: .displayInline, children: [learn, ignore])] + suggestedActions)
    }
}

/// UITextChecker for the engine's thread. UITextChecker is main-thread only, so each word is checked
/// there; this can't deadlock, as the main thread never waits for the engine's thread.
private final class TextChecker: @unchecked Sendable {
    @MainActor private lazy var checker = UITextChecker()

    func isCorrect(_ word: String, _ language: String) -> Bool {
        onMain { checker in
            checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: (word as NSString).length),
                                          startingAt: 0, wrap: false, language: language).location == NSNotFound
        }
    }

    func guesses(_ word: String, _ language: String) -> [String] {
        onMain { checker in
            checker.guesses(forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word, language: language) ?? []
        }
    }

    private func onMain<T>(_ body: @MainActor (UITextChecker) -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { body(checker) }
        }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { body(checker) } }
    }
}
#endif
