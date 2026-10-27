// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class ShapeFillTests: XCTestCase {

    func testParsesTheEnginesFills() throws {
        XCTAssertNil(try ShapeFill.parse("null"))
        XCTAssertEqual(ShapeFill.none, try ShapeFill.parse(#"{"type": "none"}"#))
        XCTAssertEqual(.solid(color: "FF0000"), try ShapeFill.parse(#"{"type": "solid", "color": "FF0000"}"#))
        XCTAssertEqual(
            .gradient(stops: [GradientStop(color: "FF0000", position: 0), GradientStop(color: "0000FF", position: 100)], angle: 90),
            try ShapeFill.parse(#"{"type": "gradient", "radial": false, "angle": 90.00001, "stops": [{"color": "FF0000", "position": 0}, {"color": "0000FF", "position": 100}]}"#)
        )
        XCTAssertEqual(.pattern(pattern: 6, foreground: "0000FF", background: "FFFF00"),
                       try ShapeFill.parse(#"{"type": "pattern", "pattern": 6, "foreground": "0000FF", "background": "FFFF00"}"#))
        XCTAssertEqual(.texture(texture: 3), try ShapeFill.parse(#"{"type": "texture", "texture": 3}"#))
        XCTAssertEqual(.picture(tile: true), try ShapeFill.parse(#"{"type": "picture", "tile": true}"#))
    }

    func testWritesTheEnginesJson() {
        XCTAssertEqual(
            #"{"type":"gradient","angle":0,"radial":true,"stops":[{"color":"theme:24","position":0},{"color":"FFFFFF","position":100}]}"#,
            ShapeFill.gradient(stops: [GradientStop(color: "theme:24", position: 0), GradientStop(color: "FFFFFF", position: 100)], radial: true).toJson()
        )
        XCTAssertEqual(
            #"{"type":"picture","picture":"image1.png","width":640,"height":480,"tile":false}"#,
            ShapeFill.picture(name: "image1.png", width: 640, height: 480, tile: false).toJson()
        )
        XCTAssertEqual(#"{"type":"none"}"#, ShapeFill.none.toJson())
    }

    func testParsesFillResources() throws {
        let resources = try FillResources.parse(#"{"patterns": ["\#(String(repeating: "0", count: 64))"], "textures": ["data:image/png;base64,AA=="]}"#)
        XCTAssertEqual(1, resources.patterns.count)
        XCTAssertEqual("data:image/png;base64,AA==", resources.textures[0])
    }
}
