// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class SelectionTests: XCTestCase {

    private func state(_ extra: String = "") throws -> EditorState {
        try EditorState.parse("""
            {"selection": [], "dirtyPages": {}, "layoutChanged": false, "layoutPending": false,
             "currentPage": -1, "modified": false, "interface": {}\(extra)}
            """)
    }

    private func drawing(_ kind: String? = nil) -> String {
        #"{"page": 0, "points": [0, 0, 1, 0, 1, 1, 0, 1]"# + (kind.map { #", "kind": "\#($0)"}"# } ?? "}")
    }

    func testSelectionKind() throws {
        XCTAssertEqual(.text, try state(#", "drawings": [], "structure": {"inTable": false}"#).selectionKind)
        XCTAssertEqual(.table, try state(#", "drawings": [], "structure": {"inTable": true}"#).selectionKind)
        XCTAssertEqual(.picture, try state(#", "drawings": [\#(drawing("picture"))], "structure": {"inTable": true}"#).selectionKind)
        XCTAssertEqual(.shape, try state(#", "drawings": [\#(drawing("shape")), \#(drawing("picture"))]"#).selectionKind)
        XCTAssertEqual(.shape, try state(#", "drawings": [\#(drawing("smartArt"))]"#).selectionKind)
        // While dragged, without kinds
        XCTAssertEqual(.shape, try state(#", "drawings": [\#(drawing())]"#).selectionKind)
        let chart = #", "chart": {"type": 0, "title": false, "legend": 0, "labels": false, "gridlines": false, "dataInCells": false, "titleText": "", "axes": false, "horizontalTitle": "", "verticalTitle": "", "range": "", "styles": 0}"#
        XCTAssertEqual(.chart, try state(#", "drawings": [\#(drawing("chart"))]"# + chart).selectionKind)
        // Presentations: a table is a drawing, its text has the table's format
        XCTAssertEqual(.table, try state(#", "drawings": [\#(drawing("table"))]"#).selectionKind)
        XCTAssertEqual(.table, try state(#", "drawings": [], "format": {"Table": {"Style": "", "CellFill": null, "Borders": {}}}"#).selectionKind)
    }

    func testDrawingKinds() throws {
        let drawings = try state(#", "drawings": [\#(drawing("picture")), \#(drawing("group")), \#(drawing("slicer")), \#(drawing())]"#).drawings
        XCTAssertEqual([.picture, .group, .other, nil], drawings.map(\.kind))
    }

    func testTableFormat() throws {
        let format = try state(#"""
            , "drawings": [], "format": {"FontName": "Arial", "Table": {"Style": "{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}",
             "CellFill": "FF0000", "Borders": {"Left": {"Color": "000000", "Width": 0.5}, "Top": null,
             "Right": {"Color": "00FF00", "Width": 1.5}, "Bottom": null, "InsideH": null, "InsideV": null}}}
            """#).format
        let table = try XCTUnwrap(format.table)
        XCTAssertEqual("{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}", table.style)
        XCTAssertEqual("FF0000", table.cellFill)
        XCTAssertEqual([.left, .right], Set(table.borders.keys))
        XCTAssertEqual("00FF00", table.borders[.right]?.color)
        XCTAssertEqual(1.5, table.borders[.right]?.widthMm)
        // Cells of different fills; no fill; no table
        XCTAssertNil(try state(#", "drawings": [], "format": {"Table": {"Style": "", "CellFill": null, "Borders": {}}}"#).format.table?.cellFill)
        XCTAssertEqual("", try state(#", "drawings": [], "format": {"Table": {"Style": "", "CellFill": "", "Borders": {}}}"#).format.table?.cellFill)
        XCTAssertNil(try state(#", "drawings": [], "format": {}"#).format.table)
    }

    func testTableActionsAndChartsRunTheEngineCommands() throws {
        var scripts: [String] = []
        let session = EditorSession { script in
            scripts.append(script)
            return #"{"selection": [], "drawings": [], "dirtyPages": {}, "layoutChanged": false, "layoutPending": false, "currentPage": -1, "modified": false, "interface": {}}"#
        }
        _ = try session.tableAction(.rowBelow)
        _ = try session.insertChart(.pie)
        XCTAssertEqual([
            #"try { eoEngine.tableAction("rowBelow"); } catch (e) { eoEngine.reportError(e); } eoEngine.getState()"#,
            "try { eoEngine.insertChart(14); } catch (e) { eoEngine.reportError(e); } eoEngine.getState()"
        ], scripts)
    }
}
