// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// The engine's JSON as Android's org.json reads and writes it, so the scripts match editors-android's.
enum JSON {

    /// A string as a JSON (and JavaScript) literal, escaped as Android's `JSONObject.quote` does.
    static func quote(_ string: String) -> String {
        var out = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"", "\\", "/": out += "\\\(scalar)"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\u{0C}": out += "\\f"
            case "\u{00}"..."\u{1F}": out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    /// An object that keeps the order of its fields, as org.json's does.
    struct Object: ExpressibleByDictionaryLiteral {
        var fields: [(String, Any?)] = []

        init(_ fields: [(String, Any?)] = []) { self.fields = fields }

        init(dictionaryLiteral elements: (String, Any?)...) { fields = elements }

        mutating func put(_ name: String, _ value: Any?) { fields.append((name, value)) }
    }

    /// A value as org.json's `toString()` writes it; dictionaries sorted by key.
    static func string(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: return "null"
        case let bool as Bool: return String(bool)
        case let int as Int: return String(int)
        case let double as Double: return number(double)
        case let string as String: return quote(string)
        case let object as Object: return "{" + object.fields.map { quote($0.0) + ":" + string($0.1) }.joined(separator: ",") + "}"
        case let dictionary as [String: Any?]: return string(Object(dictionary.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }))
        case let array as [Any?]: return "[" + array.map { string($0) }.joined(separator: ",") + "]"
        default: preconditionFailure("not a JSON value: \(value!)")
        }
    }

    // org.json writes whole numbers without ".0"
    private static func number(_ value: Double) -> String {
        if value == value.rounded(.towardZero), abs(value) < 9.2e18 { return String(Int64(value)) }
        return "\(value)"
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    /// The string a JSON value is, or nil for other values and invalid JSON (org.json's `JSONTokener.nextValue() as? String`).
    static func stringValue(_ json: String) -> String? {
        try? decode(String.self, json)
    }

    static func strings(_ json: String) -> [String] {
        (try? decode([String].self, json)) ?? []
    }
}

struct JSONKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(_ name: String) { stringValue = name }
    init(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { nil }
}

/// org.json's `get*` (required, throws) and `opt*` (a fallback when missing, null or of another type).
extension KeyedDecodingContainer where Key == JSONKey {

    func get<T: Decodable>(_ name: String) throws -> T {
        try decode(T.self, forKey: JSONKey(name))
    }

    func opt<T: Decodable>(_ name: String, _ fallback: T) -> T {
        opt(name) ?? fallback
    }

    func opt<T: Decodable>(_ name: String) -> T? {
        (try? decodeIfPresent(T.self, forKey: JSONKey(name))) ?? nil
    }

    /// A nested object or array, nil when missing or null; one that is there has to be valid.
    func object<T: Decodable>(_ name: String) throws -> T? {
        try decodeIfPresent(T.self, forKey: JSONKey(name))
    }

    func isNull(_ name: String) -> Bool {
        !contains(JSONKey(name)) || ((try? decodeNil(forKey: JSONKey(name))) ?? false)
    }

    /// org.json's `optString`, which also reads numbers (times come as either).
    func optString(_ name: String) -> String {
        if let string: String = opt(name) { return string }
        if let int: Int = opt(name) { return String(int) }
        return ""
    }
}

extension Decoder {
    func object() throws -> KeyedDecodingContainer<JSONKey> {
        try container(keyedBy: JSONKey.self)
    }
}
