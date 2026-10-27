// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// How a plain-text file (txt, csv) is read and saved again: its `encoding`, an index in core's
/// list (`TextEncoding.all`), and a csv's `delimiter` (`CsvDelimiter.rawValue`); -1 is guessed by
/// the engine when opening, and means none for txt.
public struct TextOptions: Equatable, Decodable {
    public var encoding = -1
    public var delimiter = -1

    public init(encoding: Int = -1, delimiter: Int = -1) {
        self.encoding = encoding; self.delimiter = delimiter
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        self.init(encoding: try json.get("encoding"), delimiter: json.opt("delimiter", -1))
    }

    /// eoEngine.textOptions as JSON; nil for other files.
    public static func parse(_ json: String) -> TextOptions? { try? JSON.decode(TextOptions.self, json) }
}

/// An encoding of core's (UnicodeConverter_Encodings.h): its index, Java's (IANA) name and its label.
public struct TextEncoding: Equatable {
    public var index: Int, charsetName: String, label: String

    public static let all = [
        TextEncoding(index: 0, charsetName: "ISO-8859-6", label: "Arabic (ISO 8859-6)"),
        TextEncoding(index: 1, charsetName: "IBM720", label: "Arabic (OEM 720)"),
        TextEncoding(index: 2, charsetName: "windows-1256", label: "Arabic (Windows)"),
        TextEncoding(index: 3, charsetName: "ISO-8859-4", label: "Baltic (ISO 8859-4)"),
        TextEncoding(index: 4, charsetName: "ISO-8859-13", label: "Baltic (ISO 8859-13)"),
        TextEncoding(index: 5, charsetName: "IBM775", label: "Baltic (OEM 775)"),
        TextEncoding(index: 6, charsetName: "windows-1257", label: "Baltic (Windows)"),
        TextEncoding(index: 7, charsetName: "ISO-8859-14", label: "Celtic (ISO 8859-14)"),
        TextEncoding(index: 8, charsetName: "ISO-8859-5", label: "Cyrillic (ISO 8859-5)"),
        TextEncoding(index: 9, charsetName: "KOI8-R", label: "Cyrillic (KOI8-R)"),
        TextEncoding(index: 10, charsetName: "KOI8-U", label: "Cyrillic (KOI8-U)"),
        TextEncoding(index: 11, charsetName: "x-MacCyrillic", label: "Cyrillic (Mac)"),
        TextEncoding(index: 12, charsetName: "IBM855", label: "Cyrillic (OEM 855)"),
        TextEncoding(index: 13, charsetName: "IBM866", label: "Cyrillic (OEM 866)"),
        TextEncoding(index: 14, charsetName: "windows-1251", label: "Cyrillic (Windows)"),
        TextEncoding(index: 15, charsetName: "IBM852", label: "Central European (OEM 852)"),
        TextEncoding(index: 16, charsetName: "windows-1250", label: "Central European (Windows)"),
        TextEncoding(index: 17, charsetName: "Big5", label: "Chinese (Big5 Traditional)"),
        TextEncoding(index: 18, charsetName: "GBK", label: "Chinese (GBK Simplified)"),
        TextEncoding(index: 19, charsetName: "ISO-8859-2", label: "Eastern European (ISO 8859-2)"),
        TextEncoding(index: 20, charsetName: "ISO-8859-7", label: "Greek (ISO 8859-7)"),
        TextEncoding(index: 21, charsetName: "x-IBM737", label: "Greek (OEM 737)"),
        TextEncoding(index: 22, charsetName: "IBM869", label: "Greek (OEM 869)"),
        TextEncoding(index: 23, charsetName: "windows-1253", label: "Greek (Windows)"),
        TextEncoding(index: 24, charsetName: "ISO-8859-8", label: "Hebrew (ISO 8859-8)"),
        TextEncoding(index: 25, charsetName: "IBM862", label: "Hebrew (OEM 862)"),
        TextEncoding(index: 26, charsetName: "windows-1255", label: "Hebrew (Windows)"),
        TextEncoding(index: 27, charsetName: "Shift_JIS", label: "Japanese (Shift-JIS)"),
        TextEncoding(index: 28, charsetName: "x-windows-949", label: "Korean (Windows)"),
        TextEncoding(index: 29, charsetName: "EUC-KR", label: "Korean (EUC)"),
        TextEncoding(index: 30, charsetName: "IBM861", label: "North European (Icelandic OEM 861)"),
        TextEncoding(index: 31, charsetName: "IBM865", label: "North European (Nordic OEM 865)"),
        TextEncoding(index: 32, charsetName: "x-windows-874", label: "Thai (TIS-620)"),
        TextEncoding(index: 33, charsetName: "ISO-8859-3", label: "Turkish (ISO 8859-3)"),
        TextEncoding(index: 34, charsetName: "ISO-8859-9", label: "Turkish (ISO 8859-9)"),
        TextEncoding(index: 35, charsetName: "IBM857", label: "Turkish (OEM 857)"),
        TextEncoding(index: 36, charsetName: "windows-1254", label: "Turkish (Windows)"),
        TextEncoding(index: 37, charsetName: "ISO-8859-1", label: "Western European (ISO 8859-1)"),
        TextEncoding(index: 38, charsetName: "ISO-8859-15", label: "Western European (ISO 8859-15)"),
        TextEncoding(index: 39, charsetName: "IBM850", label: "Western European (OEM 850)"),
        TextEncoding(index: 40, charsetName: "IBM00858", label: "Western European (OEM 858)"),
        TextEncoding(index: 41, charsetName: "IBM860", label: "Western European (OEM 860: Portuguese)"),
        TextEncoding(index: 42, charsetName: "IBM863", label: "Western European (OEM 863: French)"),
        TextEncoding(index: 43, charsetName: "IBM437", label: "Western European (OEM-US)"),
        TextEncoding(index: 44, charsetName: "windows-1252", label: "Western European (Windows)"),
        TextEncoding(index: 45, charsetName: "windows-1258", label: "Vietnamese (Windows)"),
        TextEncoding(index: 46, charsetName: "UTF-8", label: "Unicode (UTF-8)"),
        TextEncoding(index: 47, charsetName: "UTF-7", label: "Unicode (UTF-7)"),
        TextEncoding(index: 48, charsetName: "UTF-16LE", label: "Unicode (UTF-16)"),
        TextEncoding(index: 49, charsetName: "UTF-16BE", label: "Unicode (UTF-16 Big Endian)"),
        TextEncoding(index: 50, charsetName: "UTF-32LE", label: "Unicode (UTF-32)"),
        TextEncoding(index: 51, charsetName: "UTF-32BE", label: "Unicode (UTF-32 Big Endian)"),
        TextEncoding(index: 52, charsetName: "EUC-JP", label: "Japanese (EUC-JP)"),
        TextEncoding(index: 53, charsetName: "GB18030", label: "Chinese (GB18030)")
    ]
}

/// A csv's delimiter, with x2t's value (TCsvDelimiter).
public enum CsvDelimiter: Int, CaseIterable {
    case comma = 4, semicolon = 2, tab = 1, colon = 3, space = 5

    public var char: Character {
        switch self {
        case .comma: return ","
        case .semicolon: return ";"
        case .tab: return "\t"
        case .colon: return ":"
        case .space: return " "
        }
    }
}
