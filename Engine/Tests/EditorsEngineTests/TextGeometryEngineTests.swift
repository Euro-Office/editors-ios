// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import EditorsEngine
import EditorsKit
import XCTest

/// The cursor lines of a paragraph's offsets find the offsets again, as the engine does
final class TextGeometryEngineTests: XCTestCase {

    func testOffsetsAtTheirCursorLines() throws {
        guard let runtime = ProcessInfo.processInfo.environment["EO_RUNTIME_DIR"] else { throw XCTSkip("EO_RUNTIME_DIR not set") }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..")
        guard let sample = ([ProcessInfo.processInfo.environment["EO_SAMPLE_DOCX"]] + [
            "../document-templates/sample/sample.docx", "../MobileEditors/document-templates/sample/sample.docx"
        ].map { repository.appendingPathComponent($0).standardized.path }).compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0) })
        else { throw XCTSkip("no sample.docx, set EO_SAMPLE_DOCX") }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }

        XCTAssertTrue(EOEngine.initialize(runtimeDirectory: runtime))
        let document = EODocument()
        defer { document.close() }
        XCTAssertEqual(0, document.open(path: sample, tempDirectory: temp.path, password: "", textEncoding: -1, textDelimiter: -1, language: "en"))
        let session = EditorSession(document: document)
        // The body text's first paragraph, over two lines
        _ = try session.touch(.down, page: 0, xMm: 60, yMm: 80)
        _ = try session.touch(.up, page: 0, xMm: 60, yMm: 80)
        let context = try XCTUnwrap(session.textContext())
        let offsets = Array(0...context.text.utf16.count)
        let carets = try XCTUnwrap(session.caretRects(at: offsets))
        XCTAssertEqual(offsets.count, carets.count)
        let geometry = TextGeometry(id: context.id, text: context.text, first: 0, carets: carets)
        XCTAssertGreaterThan(geometry.lineBoxes(from: 0, to: offsets.count - 1).count, 1, "one line")
        for offset in offsets.dropLast() where carets[offset + 1].x1 > carets[offset].x1 + 0.2 {
            let caret = carets[offset], y = (caret.y1 + caret.y2) / 2
            XCTAssertEqual(offset, geometry.offset(page: caret.page, x: caret.x1 + 0.1, y: y))
            XCTAssertEqual(offset, session.textOffset(page: caret.page, xMm: caret.x1 + 0.1, yMm: y))
        }
        XCTAssertEqual(context, try session.textContext(), "the cursor moved")
    }
}
