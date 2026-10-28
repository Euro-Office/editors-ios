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

    private let drawing = #"{"page": 0, "points": [0, 0, 1, 0, 1, 1, 0, 1]}"#

    func testSelectionKind() throws {
        XCTAssertEqual(.text, try state(#", "drawings": [], "structure": {"inTable": false}"#).selectionKind)
        XCTAssertEqual(.table, try state(#", "drawings": [], "structure": {"inTable": true}"#).selectionKind)
        XCTAssertEqual(.drawing, try state(#", "drawings": [\#(drawing)], "structure": {"inTable": true}"#).selectionKind)
        let chart = #", "chart": {"type": 0, "title": false, "legend": 0, "labels": false, "gridlines": false, "dataInCells": false, "titleText": "", "axes": false, "horizontalTitle": "", "verticalTitle": "", "range": "", "styles": 0}"#
        XCTAssertEqual(.chart, try state(#", "drawings": [\#(drawing)]"# + chart).selectionKind)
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
