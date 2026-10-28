// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class TextGeometryTests: XCTestCase {

    func testScriptsAndReplies() throws {
        var scripts: [String] = []
        var reply = ""
        let session = EditorSession { scripts.append($0); return reply }
        reply = #"[{"page":0,"x1":42.7,"y1":20.3,"x2":42.7,"y2":24.3},{"page":0,"x1":45,"y1":20.3,"x2":45,"y2":24.3}]"#
        XCTAssertEqual([Cursor(page: 0, x1: 42.7, y1: 20.3, x2: 42.7, y2: 24.3), Cursor(page: 0, x1: 45, y1: 20.3, x2: 45, y2: 24.3)],
                       try session.caretRects(at: [6, 7]))
        reply = "null"
        XCTAssertNil(try session.caretRects(at: [0]))
        reply = "8"
        XCTAssertEqual(8, session.textOffset(page: 1, xMm: 10.5, yMm: 20))
        reply = "-1"
        XCTAssertNil(session.textOffset(page: 1, xMm: 10.5, yMm: 20))
        XCTAssertEqual(["eoEngine.getCaretRects([6, 7])", "eoEngine.getCaretRects([0])",
                        "String(eoEngine.getOffsetAt(1, 10.5, 20.0))", "String(eoEngine.getOffsetAt(1, 10.5, 20.0))"], scripts)
    }

    // "ab cd" wrapped after "ab ": offsets 2..4 known, 3 starts the second line
    private let geometry = TextGeometry(id: "1", text: "ab cd", first: 2, carets: [
        Cursor(page: 0, x1: 30, y1: 10, x2: 30, y2: 15),
        Cursor(page: 0, x1: 20, y1: 16, x2: 20, y2: 21),
        Cursor(page: 0, x1: 25, y1: 16, x2: 25, y2: 21)
    ])

    func testCaretsOfKnownOffsets() {
        XCTAssertEqual(2, geometry.first)
        XCTAssertEqual(4, geometry.last)
        XCTAssertEqual(20, geometry.caret(at: 3)?.x1)
        XCTAssertNil(geometry.caret(at: 1))
        XCTAssertNil(geometry.caret(at: 5))
        XCTAssertTrue(geometry.covers(TextContext(id: "1", text: "ab cd", start: 0, end: 0)))
        XCTAssertFalse(geometry.covers(TextContext(id: "1", text: "ab c", start: 0, end: 0)))
        XCTAssertFalse(geometry.covers(nil))
    }

    func testOffsetAtAPoint() {
        XCTAssertEqual(2, geometry.offset(page: 0, x: 33, y: 12), "end of the first line")
        XCTAssertEqual(3, geometry.offset(page: 0, x: 16, y: 18), "start of the second line")
        XCTAssertNil(geometry.offset(page: 0, x: 100, y: 12), "beside the lines: another column")
        XCTAssertNil(geometry.offset(page: 0, x: 10, y: 18), "before them")
        XCTAssertEqual(4, geometry.offset(page: 0, x: 24, y: 18))
        XCTAssertEqual(3, geometry.offset(page: 0, x: 21, y: 15.5), "between the lines, the nearer one")
        XCTAssertNil(geometry.offset(page: 0, x: 20, y: 5), "above the paragraph")
        XCTAssertNil(geometry.offset(page: 0, x: 20, y: 25), "below it")
        XCTAssertNil(geometry.offset(page: 1, x: 20, y: 18), "another page")
    }

    func testOneBoxPerLine() {
        let boxes = geometry.lineBoxes(from: 0, to: 9).map { [Double($0.page), $0.x1, $0.y1, $0.x2, $0.y2] }
        XCTAssertEqual([[0, 20, 16, 25, 21]], boxes, "the first line's known part is a point")
        XCTAssertTrue(geometry.lineBoxes(from: 3, to: 3).isEmpty)
        let wide = TextGeometry(id: "1", text: "abc", first: 0, carets: (0...3).map {
            Cursor(page: 0, x1: Double(10 + $0), y1: 10, x2: Double(10 + $0), y2: 15)
        })
        XCTAssertEqual([[0, 11, 10, 13, 15]], wide.lineBoxes(from: 1, to: 3).map { [Double($0.page), $0.x1, $0.y1, $0.x2, $0.y2] })
    }
}
