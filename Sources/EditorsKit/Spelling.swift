// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import CoreFoundation
import Foundation

/// Answers sdkjs' spelling requests with a word checker of the platform (iOS: `UITextChecker`),
/// whose languages are locale identifiers ("en_US", "de"). sdkjs asks by LCID: each request's
/// language is the checker's language for it (the same one, else one of the same language); words
/// of other languages count as correct. Unknown LCIDs (0) get `fallback` (the keyboard's language).
public struct WordSpellChecker: SpellChecker {
    public var languages: [String], fallback: String?
    public var isCorrect: (_ word: String, _ language: String) -> Bool
    public var guesses: (_ word: String, _ language: String) -> [String]

    public init(languages: [String], fallback: String?, isCorrect: @escaping (String, String) -> Bool,
                guesses: @escaping (String, String) -> [String]) {
        self.languages = languages; self.fallback = fallback; self.isCorrect = isCorrect; self.guesses = guesses
    }

    /// The LCIDs to give `EditorSession.setSpellLanguages`: all locales of the checker's languages.
    public static func lcids(for languages: [String]) -> [Int] {
        let codes = Set(languages.map(languageCode))
        return Set(Locale.availableIdentifiers.filter { codes.contains(languageCode($0)) }.map(lcid)).subtracting([0]).sorted()
    }

    public func answer(_ requests: String) -> String {
        guard var array = (try? JSONSerialization.jsonObject(with: Data(requests.utf8))) as? [[String: Any]] else { return "[]" }
        var resolved: [Int: String?] = [:]
        func language(_ lcid: Int) -> String? {
            if let known = resolved[lcid] { return known }
            let identifier = lcid > 0 ? CFLocaleCreateLocaleIdentifierFromWindowsLocaleCode(nil, UInt32(lcid)).map { $0.rawValue as String } : nil
            let language = identifier.map(match) ?? fallback.flatMap(match)
            resolved[lcid] = language
            return language
        }
        for i in array.indices {
            let words = array[i]["usrWords"] as? [String] ?? []
            let lcids = array[i]["usrLang"] as? [Int] ?? []
            let languages = words.indices.map { lcids.indices.contains($0) ? language(lcids[$0]) : fallback.flatMap(match) }
            if array[i]["type"] as? String == "suggest" {
                array[i]["usrSuggest"] = zip(words, languages).map { word, language in
                    language.map { Array(guesses(word, $0).prefix(5)) } ?? []
                }
            } else {
                // Words without a language count as correct
                array[i]["usrCorrect"] = zip(words, languages).map { word, language in language.map { isCorrect(word, $0) } ?? true }
            }
        }
        return (try? JSONSerialization.data(withJSONObject: array)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// The checker's language for a locale: the same one, else the first of the same language.
    func match(_ identifier: String) -> String? {
        let identifier = identifier.replacingOccurrences(of: "-", with: "_")
        return languages.first { $0 == identifier } ?? languages.first { Self.languageCode($0) == Self.languageCode(identifier) }
    }

    private static func languageCode(_ identifier: String) -> String {
        String(identifier.prefix { $0 != "_" && $0 != "-" }).lowercased()
    }

    private static func lcid(_ identifier: String) -> Int {
        Int(CFLocaleGetWindowsLocaleCodeFromLocaleIdentifier(CFLocaleIdentifier(rawValue: identifier as CFString)))
    }
}
