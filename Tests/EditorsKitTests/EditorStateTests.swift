// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class EditorStateTests: XCTestCase {

    // The fields every state of the engine has (engine.js getState)
    private func state(_ extra: String = "") throws -> EditorState {
        try EditorState.parse("""
            {"cursor": {"page": 1, "x1": 10, "y1": 20, "x2": 10, "y2": 25},
             "selection": [{"page": 0, "points": [0, 0, 5, 0, 5, 5, 0, 5]}],
             "drawings": [], "dirtyPages": {"0": true, "2": true}, "layoutChanged": false,
             "layoutPending": true, "currentPage": -1, "modified": true,
             "interface": {"Bold": true, "PrAlign": 2, "CanUndo": true}, "error": null\(extra)}
            """)
    }

    func testParsesCursorSelectionPagesAndToolbar() throws {
        let parsed = try state()
        XCTAssertEqual(Cursor(page: 1, x1: 10, y1: 20, x2: 10, y2: 25), parsed.cursor)
        XCTAssertEqual(1, parsed.selection.count)
        XCTAssertEqual([0, 2], parsed.dirtyPages)
        XCTAssertTrue(parsed.layoutPending)
        XCTAssertTrue(parsed.modified)
        XCTAssertTrue(parsed.toolbar.bold)
        XCTAssertFalse(parsed.toolbar.italic)
        XCTAssertEqual(.center, parsed.toolbar.alignment)
        XCTAssertTrue(parsed.toolbar.canUndo)
        XCTAssertNil(parsed.error)
        XCTAssertNil(parsed.sheet)
    }

    func testParsesSpelling() throws {
        let spelling = try XCTUnwrap(state(#", "spelling": {"pending": true, "missing": [1031, 1036], "word": {"word": "wrng", "variants": ["wrong"]}}"#).spelling)
        XCTAssertTrue(spelling.pending)
        XCTAssertEqual([1031, 1036], spelling.missing)
        XCTAssertEqual(Misspelling(word: "wrng", variants: ["wrong"]), spelling.word)
    }

    func testVariantsAreNilWhileSuggestionsAreLookedUp() throws {
        let parsed = try state(#", "spelling": {"pending": false, "missing": [], "word": {"word": "wrng", "variants": null}}"#)
        XCTAssertNil(parsed.spelling?.word?.variants)
        XCTAssertNotNil(parsed.spelling?.word)
    }

    func testParsesTheSearchAndLinks() throws {
        let parsed = try state(#", "search": {"count": 3, "current": 1}, "link": {"url": "https://example.org", "anchor": ""}"#)
        XCTAssertEqual(SearchState(count: 3, current: 1, replaced: -1), parsed.search)
        XCTAssertEqual("https://example.org", parsed.link?.url)
    }

    func testParsesTheCoEditingSession() throws {
        let parsed = try state(#"""
            , "coEditing": {"state": 2, "reconnecting": true, "disconnected": false,
            "participants": [{"id": "u1", "name": "Ann", "color": "#a273e5", "view": false, "me": true},
                             {"id": "u2", "name": "Ben", "color": "#3367d6", "view": false, "me": false},
                             {"id": "u3", "name": "Cy", "color": "#55aa00", "view": true, "me": false}],
            "cursors": [{"user": "u2", "name": "Ben", "color": "#3367d6", "page": 0, "x1": 15, "y1": 36, "x2": 15, "y2": 44}]}
            """#)
        let session = try XCTUnwrap(parsed.coEditing)
        XCTAssertTrue(session.reconnecting)
        XCTAssertFalse(session.disconnected)
        XCTAssertEqual(3, session.participants.count)
        XCTAssertEqual(["Ben"], session.coEditors.map(\.name))
        XCTAssertEqual([ForeignCursor(user: "u2", name: "Ben", color: "#3367d6", page: 0, x1: 15, y1: 36, x2: 15, y2: 44)], session.cursors)
        XCTAssertTrue(session.selections.isEmpty)
    }

    func testParsesOthersSelectionsInSpreadsheets() throws {
        let parsed = try state(#"""
            , "coEditing": {"state": 2, "participants": [], "cursors": [],
            "selections": [{"user": "u2", "name": "Ben", "color": "#3367d6", "editing": true, "ranges": [[1, 2, 3, 4], [5, 5, 5, 5]]}]}
            """#)
        XCTAssertEqual(
            [ForeignSelection(user: "u2", name: "Ben", color: "#3367d6", editing: true,
                              ranges: [CellRange(c1: 1, r1: 2, c2: 3, r2: 4), CellRange(c1: 5, r1: 5, c2: 5, r2: 5)])],
            parsed.coEditing?.selections
        )
    }

    func testParsesThePdfEditorsState() throws {
        let parsed = try state(#", "pdf": {"ink": true, "annotation": {"id": "12", "type": 8}, "textSelected": false}, "navigate": {"page": 3, "y": 120.5}"#)
        XCTAssertEqual(PdfState(ink: true, annotation: 8, textSelected: false), parsed.pdf)
        XCTAssertEqual(Place(page: 3, yMm: 120.5), parsed.navigate)
        let textBox = try state(#", "pdf": {"ink": false, "annotation": null, "textSelected": false, "textBox": true}"#)
        XCTAssertEqual(PdfState(ink: false, annotation: nil, textSelected: false, textBox: true), textBox.pdf)
        let filling = try state(#", "pdf": {"ink": true, "inkEraser": true, "field": {"id": "7", "type": "listBox", "page": 0, "x": 52.9, "y": 102.5, "width": 52.9, "height": 21.2, "options": ["Apple", "Banana"], "selected": [1]}}"#)
        XCTAssertEqual(true, filling.pdf?.inkEraser)
        XCTAssertEqual(.listBox, filling.pdf?.field?.type)
        XCTAssertEqual(["Apple", "Banana"], filling.pdf?.field?.options)
        XCTAssertEqual([1], filling.pdf?.field?.selected)
        XCTAssertEqual(21.2, filling.pdf?.field?.height)
        XCTAssertNil(textBox.pdf?.field)
        let framed = try state(#", "textFrame": {"page": 2, "points": [1, 2, 3, 2, 3, 4, 1, 4]}"#)
        XCTAssertEqual(2, framed.textFrame?.page)
        XCTAssertEqual([1, 2, 3, 2, 3, 4, 1, 4], framed.textFrame?.points)
        XCTAssertNil(textBox.textFrame)
        XCTAssertNil(try state().pdf)
    }

    func testNoSessionWithoutCoEditing() throws {
        XCTAssertNil(try state(#", "coEditing": null"#).coEditing)
    }

    func testParsesParagraphSpacingAndDirection() throws {
        let format = try state(#", "format": {"LineRule": 2, "Line": 8.5, "SpacingBefore": -1, "Rtl": true}"#).format
        XCTAssertEqual(2, format.lineRule)
        XCTAssertEqual(8.5, format.line)
        XCTAssertEqual(-1.0, format.spacingBefore)
        XCTAssertTrue(format.rtl)
        XCTAssertFalse(try state(#", "format": {}"#).format.rtl)
    }

    func testParsesAdvancedParagraphSettings() throws {
        let format = try state(#", "format": {"KeepNext": true, "WidowControl": true, "PageBreakBefore": false, "FirstLine": -6.35}"#).format
        XCTAssertEqual([.keepNext, .widowControl], format.paragraphOptions)
        XCTAssertEqual(-6.35, format.firstLine)
        XCTAssertTrue(try state(#", "format": {}"#).format.paragraphOptions.isEmpty)
        XCTAssertEqual("keepNext", ParagraphOption.keepNext.command)
        XCTAssertEqual("suppressLineNumbers", ParagraphOption.suppressLineNumbers.command)
    }

    func testParsesThemeColorsAndResolvesThem() throws {
        let theme = (0..<60).map { String(format: "%06X", $0) }
        let json = #"{"theme": [\#(theme.map { "\"\($0)\"" }.joined(separator: ", "))], "standard": ["C00000", "FF0000"]}"#
        let colors = try ThemeColors.parse(json)
        XCTAssertEqual(60, colors.theme.count)
        XCTAssertEqual(["C00000", "FF0000"], colors.standard)
        XCTAssertEqual("theme:26", ThemeColors.themeColor(4, shade: 2))
        XCTAssertEqual("00001A", colors.hexOf("theme:26"))
        XCTAssertEqual("123456", colors.hexOf("123456"))
        XCTAssertNil(colors.hexOf(""))
        XCTAssertNil(colors.hexOf(nil))
        XCTAssertNil(try ThemeColors.parse(#"{"theme": [], "standard": []}"#).hexOf("theme:3"))
    }

    func testWritesNoteNumbersInTheirFormats() {
        XCTAssertEqual("12", NoteFormat.decimal.format(12))
        XCTAssertEqual("c", NoteFormat.lowerLetter.format(3))
        XCTAssertEqual("AA", NoteFormat.upperLetter.format(27))
        XCTAssertEqual("xiv", NoteFormat.lowerRoman.format(14))
        XCTAssertEqual("MCMXCIX", NoteFormat.upperRoman.format(1999))
    }

    func testReadsTheParagraphsBackgroundColor() throws {
        XCTAssertEqual("FFCC00", try state(#", "format": {"Shading": "FFCC00"}"#).format.shading)
    }

    func testParsesTheSheet() throws {
        let sheet = try XCTUnwrap(state(#"""
            , "sheet": {"c1": 1, "r1": 2, "c2": 1, "r2": 2, "col": 1, "row": 2, "name": "B3", "text": "=A1",
            "sheets": [{"name": "Sheet1", "hidden": false}], "active": 0, "geometry": {"cols": [0, 20, 45], "rows": [0, 5, 10]},
            "warning": null, "cellFormat": {"numFormat": "0.00", "wrap": true}}
            """#).sheet)
        XCTAssertTrue(sheet.isSingleCell)
        XCTAssertEqual("B3", sheet.name)
        XCTAssertNil(sheet.warning)
        XCTAssertEqual("0.00", sheet.cellFormat.numFormat)
        XCTAssertTrue(sheet.cellFormat.wrap)
        XCTAssertEqual(1, sheet.geometry?.columnAt(30))
        XCTAssertEqual(2, sheet.geometry?.colCount)
        XCTAssertEqual(45, sheet.geometry?.widthMm)
        XCTAssertEqual([], sheet.objects)
    }

    func testFailsForSomethingThatIsntAState() {
        XCTAssertThrowsError(try EditorState.parse("undefined"))
        XCTAssertThrowsError(try EditorState.parse(#"{"cursor": null}"#))
    }
}
