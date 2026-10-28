// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import EditorsEngine
import XCTest

/// Runs the engine with the runtime in EO_RUNTIME_DIR (core's libraries, x2t, sdkjs, fonts) and
/// document-templates' sample, from EO_SAMPLE_DOCX or MobileEditors' checkout; on a device with the
/// runtime and sample that build.sh copied into the tests' resources.
final class EngineDocumentTests: XCTestCase {

    func testOpenEditRenderAndSaveADocument() throws {
        let bundled = Self.resources()
        guard let runtime = ProcessInfo.processInfo.environment["EO_RUNTIME_DIR"] ?? bundled?.appendingPathComponent("runtime").path else {
            throw XCTSkip("EO_RUNTIME_DIR not set")
        }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..")
        let sample = try XCTUnwrap(([ProcessInfo.processInfo.environment["EO_SAMPLE_DOCX"],
                                     bundled?.appendingPathComponent("sample.docx").path] + [
            "../document-templates/sample/sample.docx",  // editors-ios in MobileEditors
            "../MobileEditors/document-templates/sample/sample.docx"
        ].map { repository.appendingPathComponent($0).standardized.path }).compactMap { $0 }
            .first { FileManager.default.fileExists(atPath: $0) }, "no sample.docx, set EO_SAMPLE_DOCX")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        XCTAssertTrue(EOEngine.initialize(runtimeDirectory: runtime))
        let document = EODocument()
        defer { document.close() }
        let started = Date()
        XCTAssertEqual(0, document.open(path: sample, tempDirectory: temp.appendingPathComponent("open").path,
                                        password: "", textEncoding: -1, textDelimiter: -1, language: "en"))
        print("open: \(Int(Date().timeIntervalSince(started) * 1000)) ms, \(document.pageCount) pages")
        XCTAssertGreaterThan(document.pageCount, 0)

        let size = document.pageSize(at: 0)
        XCTAssertEqual(210, size.width, accuracy: 1)
        XCTAssertEqual(297, size.height, accuracy: 1)

        let session = EditorSession(document: document)
        XCTAssertFalse(try session.state().modified)
        _ = try session.touch(.down, page: 0, xMm: 30, yMm: 30)
        _ = try session.touch(.up, page: 0, xMm: 30, yMm: 30)
        let state = try session.enterText("Hello from iOS")
        XCTAssertNil(state.error)
        XCTAssertTrue(state.modified)
        _ = try session.selectAll()
        XCTAssertTrue(try session.copy().text.contains("Hello from iOS"))

        let tile = try XCTUnwrap(document.renderTile(page: 0, pageWidth: 595, pageHeight: 842, x: 0, y: 240, width: 256, height: 128))
        XCTAssertEqual(256, tile.width)
        XCTAssertEqual(128, tile.height)
        let colors = Self.colors(tile)
        XCTAssertGreaterThan(colors.count, 1, "the tile is blank")
        // The sample's blue background at the page's left edge, opaque, in the right channel order
        let blue = Self.pixel(tile, x: 5, y: 5)
        XCTAssertTrue(blue[2] > blue[0] + 40 && blue[3] == 255, "not the background's blue: \(blue)")

        let saved = temp.appendingPathComponent("saved.docx")
        XCTAssertEqual(0, document.save(to: saved.path, extension: "docx"))
        XCTAssertGreaterThan(try FileManager.default.attributesOfItem(atPath: saved.path)[.size] as? Int ?? 0, 0)
    }

    /// The spreadsheet commands the sheet editor uses: selecting, entering a formula, sheets, saving
    func testEditASpreadsheet() throws {
        guard let runtime = ProcessInfo.processInfo.environment["EO_RUNTIME_DIR"] else { throw XCTSkip("EO_RUNTIME_DIR not set") }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..")
        guard let sample = ([ProcessInfo.processInfo.environment["EO_SAMPLE_XLSX"]] + [
            "../document-templates/sample/sample.xlsx", "../MobileEditors/document-templates/sample/sample.xlsx"
        ].map { repository.appendingPathComponent($0).standardized.path }).compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0) })
        else { throw XCTSkip("no sample.xlsx, set EO_SAMPLE_XLSX") }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        XCTAssertTrue(EOEngine.initialize(runtimeDirectory: runtime))
        let document = EODocument()
        defer { document.close() }
        XCTAssertEqual(0, document.open(path: sample, tempDirectory: temp.appendingPathComponent("open").path,
                                        password: "", textEncoding: -1, textDelimiter: -1, language: "en"))
        let session = EditorSession(document: document)
        XCTAssertNotNil(try session.state().sheet?.geometry)
        _ = try session.selectCells(c1: 0, r1: 40, c2: 0, r2: 40, enterText: nil)
        // Entered into the active cell, then the next one is selected, as Return does
        _ = try session.selectCells(c1: 0, r1: 41, c2: 0, r2: 41, enterText: "21")
        var state = try session.selectCells(c1: 0, r1: 42, c2: 0, r2: 42, enterText: "=A41*2")
        XCTAssertNil(state.error)
        XCTAssertEqual("A43", state.sheet?.name)
        state = try session.selectCells(c1: 0, r1: 41, c2: 0, r2: 41)
        XCTAssertEqual("=A41*2", state.sheet?.text)
        state = try session.addSheet("Budget")
        XCTAssertEqual(["Sales report", "Budget"], state.sheet?.sheets.map(\.name))
        state = try session.insertCells(.rows)
        XCTAssertNil(state.error)

        let saved = temp.appendingPathComponent("saved.xlsx")
        XCTAssertEqual(0, document.save(to: saved.path, extension: "xlsx"))
    }

    /// The tests' resources (TestData/ in SwiftPM's resource bundle), if they were copied
    private static func resources() -> URL? {
        let bundles = Bundle.allBundles.flatMap { bundle in
            [bundle.bundleURL] + ((try? FileManager.default.contentsOfDirectory(at: bundle.bundleURL, includingPropertiesForKeys: nil)) ?? [])
        }
        return bundles.map { $0.appendingPathComponent("TestData") }
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("runtime/DoctRenderer.config").path) }
    }

    /// RGBA of a pixel, as Core Graphics reads the tile
    private static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return rgba
    }

    private static func colors(_ image: CGImage) -> Set<UInt32> {
        let data = image.dataProvider!.data! as Data
        return data.withUnsafeBytes { Set($0.bindMemory(to: UInt32.self)) }
    }
}
