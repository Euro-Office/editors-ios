// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import EditorsEngine
import PDFKit
import XCTest

/// sdkjs' PDF editor on a generated form: marking up, drawing and erasing ink, notes, filling the
/// fields, inserting and turning pages are saved into the PDF (read back with PDFKit). Runs with the runtime in EO_RUNTIME_DIR.
final class PdfEditingTests: XCTestCase {

    func testMarkupInkFormsAndPagesAreSaved() throws {
        guard let runtime = ProcessInfo.processInfo.environment["EO_RUNTIME_DIR"] else { throw XCTSkip("EO_RUNTIME_DIR not set") }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let source = temp.appendingPathComponent("form.pdf")
        try formPdf().write(to: source)

        XCTAssertTrue(EOEngine.initialize(runtimeDirectory: runtime))
        let document = EODocument()
        defer { document.close() }
        XCTAssertEqual(0, document.open(path: source.path, tempDirectory: temp.appendingPathComponent("open").path,
                                        password: "", textEncoding: -1, textDelimiter: -1, language: "en"))
        let session = EditorSession(document: document)
        XCTAssertNotNil(try session.state().pdf)
        // pt from the bottom left to mm from the top left of the A4 page
        func tap(_ x: Double, _ y: Double) throws -> EditorState {
            _ = try session.touch(.down, page: 0, xMm: x * 25.4 / 72, yMm: (842 - y) * 25.4 / 72)
            return try session.touch(.up, page: 0, xMm: x * 25.4 / 72, yMm: (842 - y) * 25.4 / 72)
        }

        XCTAssertNotNil(try tap(160, 702).cursor, "no cursor in the text field")
        _ = try session.enterText("Ada Lovelace")
        _ = try session.keyDown(9)
        _ = try tap(159, 661)
        _ = try tap(209, 621)
        let combo = try XCTUnwrap(tap(290, 580).pdf?.field, "the combo box isn't active")
        XCTAssertEqual(.comboBox, combo.type)
        XCTAssertEqual(["Red", "Green", "Blue"], combo.options)
        XCTAssertEqual([0], combo.selected)
        XCTAssertEqual(150 * 25.4 / 72, combo.x, accuracy: 1)
        XCTAssertEqual((842 - 590) * 25.4 / 72, combo.y, accuracy: 1)
        XCTAssertEqual([2], try session.selectPdfFieldOption(2).pdf?.field?.selected)
        let list = try XCTUnwrap(tap(200, 520).pdf?.field, "the list box isn't active")
        XCTAssertEqual(.listBox, list.type)
        XCTAssertEqual([1], try session.selectPdfFieldOption(1).pdf?.field?.selected)
        XCTAssertNil(try tap(500, 300).pdf?.field)

        _ = try session.select(startPage: 0, startXMm: 25, startYMm: 27, endPage: 0, endXMm: 100, endYMm: 27)
        XCTAssertEqual(true, try session.state().pdf?.textSelected)
        XCTAssertNil(try session.markup(.highlight, color: "FFEB3B").error)

        XCTAssertEqual(true, try session.startInk(color: "FF0000", widthMm: 1, opacity: 1).pdf?.ink)
        for (action, x) in [(TouchAction.down, 100.0), (.move, 120), (.move, 140), (.up, 140)] {
            _ = try session.touch(action, page: 0, xMm: x, yMm: 150 + x / 10)
        }
        _ = try session.stopInk()
        // A second stroke, erased where the eraser touches it
        let inks = "String(Asc.editor.getPDFDoc().annots.filter(function (annot) { return annot.IsInk(); }).length)"
        _ = try session.startInk(color: "0000FF", widthMm: 1, opacity: 1)
        for (action, x) in [(TouchAction.down, 100.0), (.move, 120), (.up, 140)] {
            _ = try session.touch(action, page: 0, xMm: x, yMm: 250)
        }
        XCTAssertEqual(true, try session.startInkEraser().pdf?.inkEraser)
        XCTAssertEqual("2", session.execute(inks))
        for (action, y) in [(TouchAction.down, 248.0), (.move, 250), (.up, 252)] {
            _ = try session.touch(action, page: 0, xMm: 110, yMm: y)
        }
        XCTAssertEqual("1", session.execute(inks), "not erased")
        XCTAssertEqual(false, try session.stopInk().pdf?.inkEraser)

        _ = try session.touch(.down, page: 0, xMm: 170, yMm: 200)
        _ = try session.touch(.up, page: 0, xMm: 170, yMm: 200)
        _ = try session.addComment("A note")
        XCTAssertEqual(["A note"], try session.comments().map(\.text))

        let added = try session.insertPdfPage(at: 1)
        XCTAssertTrue(added.layoutChanged)
        XCTAssertEqual(2, document.pageCount)
        XCTAssertTrue(try session.state().modified)
        let size = document.pageSize(at: 1)
        XCTAssertTrue(try session.rotatePdfPage(1, angle: 90).layoutChanged)
        XCTAssertEqual(size.height, document.pageSize(at: 1).width, accuracy: 0.01)
        XCTAssertTrue(try session.insertPdfPage(at: 2).layoutChanged)
        _ = try session.deletePdfPage(2)
        XCTAssertEqual(2, document.pageCount)

        let saved = temp.appendingPathComponent("saved.pdf")
        XCTAssertEqual(0, document.save(to: saved.path, extension: "pdf"))
        let pdf = try XCTUnwrap(PDFDocument(url: saved))
        XCTAssertEqual(2, pdf.pageCount)
        XCTAssertEqual(90, pdf.page(at: 1)?.rotation)
        let annotations = try XCTUnwrap(pdf.page(at: 0)).annotations
        func widget(_ name: String) -> PDFAnnotation? { annotations.first { $0.fieldName == name } }
        XCTAssertEqual("Ada Lovelace", widget("name")?.widgetStringValue)
        XCTAssertEqual(.onState, widget("agree")?.buttonWidgetState)
        XCTAssertEqual("Blue", widget("color")?.widgetStringValue)
        XCTAssertEqual("Banana", widget("fruit")?.widgetStringValue)
        XCTAssertEqual(.onState, annotations.last { $0.fieldName == "size" }?.buttonWidgetState)
        let types = Set(annotations.compactMap(\.type))
        XCTAssertTrue(types.isSuperset(of: ["Highlight", "Ink", "Text"]), "annotations: \(types)")
        XCTAssertEqual(1, annotations.filter { $0.type == "Ink" }.count, "the erased ink is saved")
        XCTAssertEqual("A note", annotations.first { $0.type == "Text" }?.contents)
    }
}

/// A one-page A4 PDF with a line of text and a form: a text field "name", a check box "agree",
/// radio buttons "size" (S, L), a combo box "color" and a list box "fruit"
private func formPdf() -> Data {
    func field(_ rect: String, _ rest: String) -> String { "<< /Type /Annot /Subtype /Widget /P 3 0 R /Rect [\(rect)] /F 4 /MK << /BC [0 0 0] /BG [0.9 0.95 1] >> \(rest) >>" }
    func stream(_ content: String) -> String { "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream" }
    func appearance(_ content: String) -> String { "<< /Type /XObject /Subtype /Form /BBox [0 0 18 18] /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream" }
    let checkOn = "<< /N << /Yes 12 0 R /Off 13 0 R >> >>"
    let text = "BT /F1 18 Tf 72 760 Td (Highlight this line of text) Tj ET BT /F1 12 Tf 72 700 Td (Name) Tj 0 -40 Td (Agree) Tj 0 -40 Td (Size) Tj 0 -40 Td (Color) Tj 0 -40 Td (Fruit) Tj ET"
    let objects = [
        "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R 6 0 R 7 0 R 10 0 R 11 0 R] /DA (/Helv 12 Tf 0 g) /DR << /Font << /Helv 14 0 R >> >> /NeedAppearances true >> >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 14 0 R >> >> /Contents 4 0 R /Annots [5 0 R 6 0 R 8 0 R 9 0 R 10 0 R 11 0 R] >>",
        stream(text),
        field("150 690 400 714", "/FT /Tx /T (name) /DA (/Helv 12 Tf 0 g)"),
        field("150 652 168 670", "/FT /Btn /T (agree) /V /Off /AS /Off /AP \(checkOn)"),
        "<< /FT /Btn /Ff 49152 /T (size) /V /Off /Kids [8 0 R 9 0 R] >>",
        field("150 612 168 630", "/Parent 7 0 R /AS /Off /AP << /N << /S 12 0 R /Off 13 0 R >> >>"),
        field("200 612 218 630", "/Parent 7 0 R /AS /Off /AP << /N << /L 12 0 R /Off 13 0 R >> >>"),
        field("150 570 300 590", "/FT /Ch /Ff 131072 /T (color) /Opt [(Red) (Green) (Blue)] /V (Red) /DA (/Helv 12 Tf 0 g)"),
        field("150 490 300 550", "/FT /Ch /T (fruit) /Opt [(Apple) (Banana) (Cherry)] /DA (/Helv 12 Tf 0 g)"),
        appearance("0 g 4 4 10 10 re f"),
        appearance(""),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
    ]
    var pdf = "%PDF-1.7\n", offsets: [Int] = []
    for (index, object) in objects.enumerated() {
        offsets.append(pdf.utf8.count)
        pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
    }
    let xref = pdf.utf8.count
    pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
    pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    return Data(pdf.utf8)
}
