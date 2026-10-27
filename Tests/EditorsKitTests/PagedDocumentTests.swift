// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class PagedDocumentTests: XCTestCase {

    // "ab cd\nef": each character 2 mm wide, lines 5 mm high
    private let text = PageText(
        "ab cd\nef",
        boxes: [
            0, 0, 2, 5, 2, 0, 4, 5, 4, 0, 6, 5, 6, 0, 8, 5, 8, 0, 10, 5,
            0, 0, 0, 0,
            0, 6, 2, 11, 2, 6, 4, 11
        ]
    )

    func testTextBlocksAreTheLinesOfAPage() {
        XCTAssertEqual(
            [TextBlock(text: "ab cd", left: 0, top: 0, right: 10, bottom: 5), TextBlock(text: "ef", left: 0, top: 6, right: 4, bottom: 11)],
            text.textBlocks()
        )
    }

    func testFindsTheCharacterAtAPointNotASpace() {
        XCTAssertEqual(1, text.indexAt(3, 2))
        // On the space: the nearest character instead
        XCTAssertNotEqual(2, text.indexAt(5, 2))
        XCTAssertEqual(7, text.indexAt(3, 9))
    }
}
