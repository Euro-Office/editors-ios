// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class EditorSessionTests: XCTestCase {

    private static let state = #"""
        {"selection": [], "drawings": [], "dirtyPages": {}, "layoutChanged": false, "layoutPending": false,
         "currentPage": -1, "modified": false, "interface": {}}
        """#

    private var scripts: [String] = []
    private var reply = ""

    // An engine that records the scripts; the state for commands, `reply` for the rest
    private lazy var session = EditorSession { [unowned self] script in
        scripts.append(script)
        return script.hasSuffix("eoEngine.getState()") ? Self.state : reply
    }

    private func command(_ script: String) -> String {
        "try { \(script); } catch (e) { eoEngine.reportError(e); } eoEngine.getState()"
    }

    // The scripts of editors-android's EditorDocument for the same calls
    func testCommandsRunTheScriptsOfTheKotlinCode() throws {
        _ = try session.touch(.down, page: 1, xMm: 10.5, yMm: 20)
        _ = try session.enterText("He said \"hi\"\n</script>")
        _ = try session.selectCells(c1: 0, r1: 0, c2: 2, r2: 3, enterText: "=SUM(A1)")
        _ = try session.setActiveSheet(1, enterText: "")
        _ = try session.setShapeOutline(nil)
        _ = try session.insertTable(cols: 3, rows: 2)
        _ = try session.setPageSetup(width: 210, height: 297, landscape: true, margins: [25.4, 20, 25.4, 20])
        _ = try session.setFill(.shape, .gradient(stops: [GradientStop(color: "theme:24", position: 0), GradientStop(color: "FFFFFF", position: 100)], radial: true))
        _ = try session.finishImageUploads(["media/a.png"])
        _ = try session.setChartData(ChartData(series: ["S1"], categories: ["A", "B"], values: [[1.5, nil]]))
        _ = try session.setNoteSettings(endnote: true, NoteSettings(position: .documentEnd, format: .lowerRoman, start: 1, restart: .continuous))
        _ = try session.convertNotes(.toEndnotes)
        _ = try session.setSpellLanguages([1031, 1036])
        _ = try session.coTick(50)
        XCTAssertEqual([
            command("eoEngine.mouse(0, 1, 10.5, 20.0, 1, false, false)"),
            command(#"eoEngine.enterText("He said \"hi\"\n<\/script>")"#),
            command(#"eoEngine.setCellText("=SUM(A1)"); eoEngine.selectCells(0, 0, 2, 3)"#),
            command("eoEngine.clearCells(); eoEngine.setActiveSheet(1)"),
            command(#"eoEngine.setShapeOutline("", 0.75, 6)"#),
            command("eoEngine.insertTable(3, 2, null)"),
            command(#"eoEngine.setPageSetup({"width":210,"height":297,"landscape":true,"left":25.4,"top":20,"right":25.4,"bottom":20})"#),
            command(#"eoEngine.setFill("shape", {"type":"gradient","angle":0,"radial":true,"stops":[{"color":"theme:24","position":0},{"color":"FFFFFF","position":100}]})"#),
            command(#"eoEngine.finishImageUploads("[\"media\\\/a.png\"]")"#),
            command(#"eoEngine.setChartData({"series":["S1"],"categories":["A","B"],"values":[[1.5,null]]})"#),
            command(#"eoEngine.setNoteSettings(true, {"pos":"docEnd","format":"lowerRoman","start":1,"restart":"continuous"})"#),
            command(#"eoEngine.convertNotes("toEndnotes")"#),
            command("eoEngine.setSpellLanguages([1031,1036])"),
            command("eoEngine.tick(50); eoEngine.coTick()")
        ], scripts)
    }

    func testAsyncCommandsReadTheStateInASecondScript() throws {
        let field = try JSON.decode(FormField.self, #"{"id": "f1", "type": "date"}"#)
        _ = try session.setFontName("Arial")
        _ = try session.setFormValue(field, "2026-10-27")
        _ = try session.setFormValue(field, true)
        XCTAssertEqual([
            #"try { eoEngine.setFontName("Arial"); } catch (e) { eoEngine.reportError(e); }"#, "eoEngine.getState()",
            #"try { eoEngine.setFormValue("f1", "date", "2026-10-27T00:00:00Z"); } catch (e) { eoEngine.reportError(e); }"#, "eoEngine.getState()",
            #"try { eoEngine.setFormValue("f1", "date", true); } catch (e) { eoEngine.reportError(e); }"#, "eoEngine.getState()"
        ], scripts)
    }

    func testChartRangeErrorsGoToTheCallback() throws {
        reply = "42"
        var error: Int?
        _ = try session.setChartRange("Sheet1!$A$1:$C$5") { error = $0 }
        XCTAssertEqual(42, error)
        XCTAssertEqual(#"try { String(eoEngine.setChartRange("Sheet1!$A$1:$C$5")); } catch (e) { eoEngine.reportError(e); '0'; }"#, scripts.first)
    }

    func testParsesQueries() throws {
        reply = #"[{"id": "c1", "text": "Hi", "user": "Ann", "time": "1700000000000", "replies": [{"text": "Yes", "time": 5}]}]"#
        let comment = try XCTUnwrap(session.comments().first)
        XCTAssertEqual(1_700_000_000_000, comment.time)
        XCTAssertEqual(5, comment.replies.first?.time)
        XCTAssertEqual(-1, comment.page)
        reply = "null"
        XCTAssertNil(try session.drawingColors())
        XCTAssertNil(session.slideBackground())
        reply = #""FFCC00""#
        XCTAssertEqual("FFCC00", session.slideBackground())
        reply = #"{"fill": "FF0000", "outline": null, "vert": 3, "shadow": "xyz", "chartPart": null}"#
        let colors = try XCTUnwrap(session.drawingColors())
        XCTAssertEqual("FF0000", colors.fill)
        XCTAssertNil(colors.outline)
        XCTAssertEqual(.rotatedDown, colors.textDirection)
        XCTAssertEqual(.custom, colors.shadow)
        XCTAssertEqual(.solid, colors.outlineDash)
        XCTAssertEqual(100, colors.opacity)
        reply = "not json"
        XCTAssertEqual([], session.fonts())
        reply = #"{"bullets": 2, "numbers": -1}"#
        XCTAssertEqual([.bullets: 2, .numbers: -1, .multilevel: -1], try session.listPresets())
    }

    // Replies of eo-render on editors-engine's tests/documents/utf8.txt, "aus" selected
    func testSystemTextInput() throws {
        reply = #"{"id":"663","text":"Grüße aus Köln ✓","start":6,"end":9}"#
        XCTAssertEqual(TextContext(id: "663", text: "Grüße aus Köln ✓", start: 6, end: 9), try session.textContext())
        reply = #"{"page":0,"x1":42.7020263671875,"y1":20.33761935763889,"x2":42.7020263671875,"y2":24.33393012152778}"#
        XCTAssertEqual(Cursor(page: 0, x1: 42.7020263671875, y1: 20.33761935763889, x2: 42.7020263671875, y2: 24.33393012152778), try session.caretRect(at: 6))
        reply = #"[{"page":0,"points":[42.7020263671875,20,49.05303955078125,20,49.05303955078125,24.33393012152778,42.7020263671875,24.33393012152778]}]"#
        XCTAssertEqual([SelectionArea(page: 0, points: [42.7020263671875, 20, 49.05303955078125, 20, 49.05303955078125, 24.33393012152778, 42.7020263671875, 24.33393012152778])],
                       try session.selectionRects(start: 6, end: 9))
        reply = "null"
        XCTAssertNil(try session.textContext())
        XCTAssertNil(try session.caretRect(at: 0))
        _ = try session.setTextSelection(start: 6, end: 9)
        _ = try session.replaceText(start: 6, end: 9, with: "\"aus\"")
        XCTAssertEqual([
            "eoEngine.getTextContext ? eoEngine.getTextContext() : 'null'", "eoEngine.getCaretRect(6)", "eoEngine.getSelectionRects(6, 9)",
            "eoEngine.getTextContext ? eoEngine.getTextContext() : 'null'", "eoEngine.getCaretRect(0)",
            command("eoEngine.setTextSelection(6, 9)"), command(#"eoEngine.replaceText(6, 9, "\"aus\"")"#)
        ], scripts)
    }

    func testQuotesAsAndroidsJsonObject() {
        XCTAssertEqual(#""a\"b\\c\/d""#, JSON.quote(#"a"b\c/d"#))
        XCTAssertEqual(#""\t\b\n\r\f\u0001\u001f""#, JSON.quote("\t\u{08}\n\r\u{0C}\u{01}\u{1F}"))
        XCTAssertEqual("\"ü€😀\u{2028}\"", JSON.quote("ü€😀\u{2028}"))
        XCTAssertEqual(#""\r\n""#, JSON.quote("\r\n"))
    }

    func testWritesValuesAsOrgJson() {
        XCTAssertEqual("[]", JSON.string([String]()))
        XCTAssertEqual(#"{"a":1,"b":null,"c":2.5}"#, JSON.string(["c": 2.5, "b": nil, "a": 1] as [String: Any?]))
        XCTAssertEqual("[true,3,-0.5]", JSON.string([true, 3, -0.5] as [Any?]))
    }
}
