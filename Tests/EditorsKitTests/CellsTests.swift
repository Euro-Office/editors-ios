// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class CellsTests: XCTestCase {

    func testColumnNames() {
        XCTAssertEqual(["A", "B", "Z", "AA", "AZ", "BA", "ZZ", "AAA", "XFD"],
                       [0, 1, 25, 26, 51, 52, 701, 702, CellNames.maxColumn].map(CellNames.column))
    }

    func testReferences() {
        XCTAssertEqual("B2", CellNames.reference(c1: 1, r1: 1, c2: 1, r2: 1))
        XCTAssertEqual("B2:C5", CellNames.reference(c1: 1, r1: 1, c2: 2, r2: 4))
        XCTAssertEqual("A:C", CellNames.reference(c1: 0, r1: 0, c2: 2, r2: CellNames.maxRow))
        XCTAssertEqual("2:4", CellNames.reference(c1: 0, r1: 1, c2: CellNames.maxColumn, r2: 3))
    }

    func testCellCommandsRunTheEngineCommands() throws {
        var scripts: [String] = []
        let session = EditorSession { script in
            scripts.append(script)
            return #"{"selection": [], "drawings": [], "dirtyPages": {}, "layoutChanged": false, "layoutPending": false, "currentPage": -1, "modified": false, "interface": {}}"#
        }
        _ = try session.insertCells(.rows)
        _ = try session.deleteCells(.columns)
        _ = try session.setNumberFormatType(.percent)
        _ = try session.setBorders(.outer)
        _ = try session.setVerticalAlign(.top)
        _ = try session.duplicateSheet()
        for command in ["insertCells(4)", "deleteCells(3)", "setNumberFormatType(8)", #"setBorders("outer")"#, "setVerticalAlign(4)",
                        "duplicateSheet()"] {
            XCTAssertTrue(scripts.contains { $0.contains("eoEngine.\(command)") }, command)
        }
    }

    func testWarningMessages() {
        XCTAssertEqual("The formula uses a function that doesn't exist.", CellWarning.message(-304))
        XCTAssertEqual("The sheet is protected.", CellWarning.message(1030))
        XCTAssertNil(CellWarning.message(-1))
    }

    func testTextFormatOfACell() throws {
        var cell = CellFormat()
        cell.fontName = "Arial"
        cell.fontSize = 11
        cell.color = "FF0000"
        cell.strikeout = true
        let format = TextFormat(cell: cell)
        XCTAssertEqual(["Arial", "FF0000"], [format.fontName, format.color])
        XCTAssertEqual(11, format.fontSize)
        XCTAssertTrue(format.strikeout)
    }
}
