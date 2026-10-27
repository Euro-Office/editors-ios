// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class TextOptionsTests: XCTestCase {

    func testParsesTheEngineOptions() {
        XCTAssertEqual(TextOptions(encoding: 44, delimiter: 2), TextOptions.parse(#"{"encoding":44,"delimiter":2}"#))
        XCTAssertEqual(TextOptions(encoding: 46, delimiter: -1), TextOptions.parse(#"{"encoding":46,"delimiter":-1}"#))
    }

    func testOtherFilesHaveNone() {
        XCTAssertNil(TextOptions.parse("null"))
        XCTAssertNil(TextOptions.parse(""))
    }

    func testEncodingsAreCoresInOrder() {
        XCTAssertEqual(Array(0...53), TextEncoding.all.map(\.index))
        XCTAssertEqual("UTF-8", TextEncoding.all[46].charsetName)
    }

    func testDelimitersHaveX2tsValues() {
        XCTAssertEqual(.semicolon, CsvDelimiter(rawValue: 2))
        XCTAssertNil(CsvDelimiter(rawValue: -1))
    }
}
