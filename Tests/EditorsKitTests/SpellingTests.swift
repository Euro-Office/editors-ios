// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class SpellingTests: XCTestCase {

    private var asked: [String] = []

    // English knows "hello", German "hallo"
    private lazy var checker = WordSpellChecker(
        languages: ["en_US", "de"], fallback: "en-GB",
        isCorrect: { [unowned self] word, language in
            asked.append("\(word):\(language)")
            return word == (language == "de" ? "hallo" : "hello")
        },
        guesses: { word, language in ["\(word)-\(language)", "2", "3", "4", "5", "6"] })

    private func answer(_ requests: String) throws -> [[String: Any]] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(checker.answer(requests).utf8)) as? [[String: Any]])
    }

    func testChecksWordsInTheirLanguageAndKeepsTheRequestsFields() throws {
        // 1033 en-US, 3079 de-AT (German), 1041 Japanese (no checker: correct), 0 (the fallback)
        let result = try answer(#"[{"type":"spell","usrWords":["hello","hallo","hallo","x","hallo"],"usrLang":[1033,3079,1033,1041,0],"RecalcId":7}]"#)
        XCTAssertEqual([true, true, false, true, false], result[0]["usrCorrect"] as? [Bool])
        XCTAssertEqual(7, result[0]["RecalcId"] as? Int)
        XCTAssertEqual(["hello:en_US", "hallo:de", "hallo:en_US", "hallo:en_US"], asked)
    }

    func testSuggestsAtMostFiveGuesses() throws {
        let result = try answer(#"[{"type":"suggest","usrWords":["helo"],"usrLang":[1031]}]"#)
        XCTAssertEqual([["helo-de", "2", "3", "4", "5"]], result[0]["usrSuggest"] as? [[String]])
    }

    func testInvalidRequestsGetNoAnswers() {
        XCTAssertEqual("[]", checker.answer(""))
    }

    func testLanguagesAreAllLocalesOfTheCheckersLanguages() {
        let lcids = WordSpellChecker.lcids(for: ["en_US", "de"])
        XCTAssertTrue([1033, 2057, 1031, 3079].allSatisfy(lcids.contains))
        XCTAssertFalse(lcids.contains(1036))
    }
}
