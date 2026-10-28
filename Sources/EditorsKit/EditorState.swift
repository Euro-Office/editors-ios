// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Cursor line on a page, in millimeters (slanted for rotated text).
public struct Cursor: Equatable, Decodable {
    public var page: Int, x1: Double, y1: Double, x2: Double, y2: Double

    public init(page: Int, x1: Double, y1: Double, x2: Double, y2: Double) {
        self.page = page; self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2
    }
}

/// Selected area on a page: four corners (x1, y1 ... x4, y4) in millimeters.
public struct SelectionArea: Equatable, Decodable {
    public var page: Int
    public var points: [Double]
}

/// The paragraph at the cursor for the system's text input: its text and the selection
/// (`start` <= `end`, the cursor if equal) as UTF-16 offsets into it. `id` changes with the paragraph.
public struct TextContext: Equatable, Decodable {
    public var id: String
    public var text: String
    public var start: Int
    public var end: Int
}

/// What a selected drawing is; pictures include OLE objects, shapes connectors, tables are
/// presentations' (in documents the cursor is in them).
public enum DrawingKind: String, Equatable {
    case picture, shape, chart, table, group, smartArt, other
}

/// A selected picture or shape: its frame (four corners, clockwise from the top left, in page
/// millimeters), what it is (nil while it is dragged), where its rotation handle is (nil if it
/// can't rotate) and whether it can be moved and resized. While it is dragged (`tracking`), the
/// frame is where it would go.
public struct DrawingFrame: Equatable, Decodable {
    public var page: Int
    public var kind: DrawingKind?
    public var points: [Double]
    public var rotateHandle: [Double]?
    public var canMove: Bool
    public var canResize: Bool
    public var tracking: Bool

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        page = try json.get("page")
        points = try json.get("points")
        kind = json.opt("kind").map { DrawingKind(rawValue: $0) ?? .other }
        rotateHandle = try json.object("rotate")
        canMove = json.opt("canMove", true)
        canResize = json.opt("canResize", true)
        tracking = json.opt("tracking", false)
    }
}

/// Column and row boundaries of a sheet in millimeters from its top left corner (n + 1 for n columns).
public struct SheetGeometry: Equatable, Decodable {
    public var cols: [Double]
    public var rows: [Double]

    public var colCount: Int { cols.count - 1 }
    public var rowCount: Int { rows.count - 1 }
    public var widthMm: Double { cols.last ?? 0 }
    public var heightMm: Double { rows.last ?? 0 }

    public init(cols: [Double], rows: [Double]) {
        self.cols = cols; self.rows = rows
    }

    public func columnAt(_ xMm: Double) -> Int { Self.indexAt(cols, xMm) }

    public func rowAt(_ yMm: Double) -> Int { Self.indexAt(rows, yMm) }

    // The column or row whose end is after the position
    private static func indexAt(_ bounds: [Double], _ position: Double) -> Int {
        if bounds.count < 2 { return 0 }
        var low = 0
        var high = bounds.count - 2
        while low < high {
            let middle = (low + high) / 2
            if bounds[middle + 1] <= position { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

public struct Sheet: Equatable, Decodable {
    public var name: String
    public var hidden: Bool
}

/// Format of the active cell. Colors as "RRGGBB"; `verticalAlign` 0 bottom, 1 center, 4 top.
public struct CellFormat: Equatable, Decodable {
    public var numFormat = "General"
    /// Asc.c_oAscNumFormatType: 0 general, 1 number, 4 currency, 5 date, 8 percent, 10 text, ...
    public var numFormatType = 0
    /// The cell style's name ("Normal").
    public var style = ""
    public var fontName = ""
    public var fontSize = 0.0
    public var strikeout = false
    public var color = ""
    public var fill = ""
    public var wrap = false
    public var merged = false
    public var verticalAlign = 0
    public var border = false
    /// The text's angle (see `EditorSession.setTextAngle`).
    public var angle = 0
    /// Right to left.
    public var rtl = false
    /// As the toolbar has them (`ToolbarState`; not in the engine's cell format).
    public var bold = false
    public var italic = false
    public var underline = false
    public var alignment: Alignment?

    public init() {}

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        numFormat = json.opt("numFormat", "General")
        numFormatType = json.opt("numFormatType", 0)
        style = json.opt("style", "")
        fontName = json.opt("fontName", "")
        fontSize = json.opt("fontSize", 0.0)
        strikeout = json.opt("strikeout", false)
        color = json.opt("color", "")
        fill = json.opt("fill", "")
        wrap = json.opt("wrap", false)
        merged = json.opt("merged", false)
        verticalAlign = json.opt("verticalAlign", 0)
        border = json.opt("border", false)
        angle = json.opt("angle", 0)
        rtl = json.opt("rtl", false)
    }
}

/// Spreadsheets: the selection (columns c1...c2, rows r1...r2), the active cell, its content for
/// editing (`text`: value or formula) and the sheets. `geometry` is set when it changed.
public struct SheetState: Equatable, Decodable {
    public var c1: Int, r1: Int, c2: Int, r2: Int
    public var col: Int, row: Int
    /// The active cell's name, like "B2".
    public var name: String
    public var text: String
    public var sheets: [Sheet]
    /// Frames of all pictures, shapes and charts on the sheet (taps on them go to `EditorSession.touchDrawing`).
    public var objects: [[Double]]
    /// Index of the active sheet.
    public var active: Int
    public var geometry: SheetGeometry?
    /// Frozen panes: columns before `frozenCol` and rows before `frozenRow` stay in place (0: none).
    public var frozenCol: Int
    public var frozenRow: Int
    /// sdkjs refused the last command with this error code (e.g. shifting cells of a table), or nil.
    public var warning: Int?
    public var cellFormat: CellFormat

    public var isSingleCell: Bool { c1 == c2 && r1 == r2 }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        c1 = try json.get("c1"); r1 = try json.get("r1"); c2 = try json.get("c2"); r2 = try json.get("r2")
        col = try json.get("col"); row = try json.get("row")
        name = try json.get("name"); text = try json.get("text")
        sheets = try json.get("sheets")
        objects = try json.object("objects") ?? []
        active = try json.get("active")
        geometry = try json.object("geometry")
        frozenCol = json.opt("frozenCol", 0)
        frozenRow = json.opt("frozenRow", 0)
        warning = json.isNull("warning") ? nil : try json.get("warning")
        cellFormat = try json.object("cellFormat") ?? CellFormat()
    }
}

/// Paragraph alignment, with sdkjs' values.
public enum Alignment: Int {
    case right = 0, left = 1, center = 2, justify = 3
}

/// Formatting at the cursor or of the selection, for the formatting panel. Colors as "RRGGBB"
/// ("" for automatic or none); spacing in mm; `list` -1 none, 0 bullets, 1 numbers (documents);
/// `style` the paragraph style (documents).
public struct TextFormat: Equatable, Decodable {
    public var fontName = ""
    public var fontSize = 0.0
    public var strikeout = false
    /// 0 baseline, 1 subscript, 2 superscript.
    public var baseline = 0
    public var color = ""
    public var highlight = ""
    /// 0 at least, 1 multiple, 2 exactly (see `EditorSession.setLineSpacing`).
    public var lineRule = 1
    public var line = 1.0
    public var spacingBefore = 0.0
    public var spacingAfter = 0.0
    public var list = -1
    public var style = ""
    /// The paragraph is right to left.
    public var rtl = false
    /// Text documents: the advanced settings that are on (see `EditorSession.setParagraphOption`).
    public var paragraphOptions: Set<ParagraphOption> = []
    /// Text documents: the first line's indent in mm (negative: hanging).
    public var firstLine = 0.0
    /// Text documents: all caps, small caps.
    public var caps = false
    public var smallCaps = false
    /// Text documents: the paragraph's background color ("RRGGBB", "" for none).
    public var shading = ""
    /// Documents and presentations: the table at the cursor or selected.
    public var table: TableFormat?
    /// As the toolbar has them (`ToolbarState`; not in the engine's format).
    public var bold = false
    public var italic = false
    public var underline = false
    public var alignment: Alignment?

    public init() {}

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        fontName = json.opt("FontName", "")
        fontSize = json.opt("FontSize", 0.0)
        strikeout = json.opt("Strikeout", false)
        baseline = json.opt("VertAlign", 0)
        color = json.opt("Color", "")
        highlight = json.opt("Highlight", "")
        lineRule = json.opt("LineRule", 1)
        line = json.opt("Line", 1.0)
        spacingBefore = json.opt("SpacingBefore", 0.0)
        spacingAfter = json.opt("SpacingAfter", 0.0)
        list = json.opt("List", -1)
        style = json.opt("Style", "")
        rtl = json.opt("Rtl", false)
        paragraphOptions = Set(ParagraphOption.allCases.filter { json.opt($0.rawValue, false) })
        firstLine = json.opt("FirstLine", 0.0)
        caps = json.opt("Caps", false)
        smallCaps = json.opt("SmallCaps", false)
        shading = json.opt("Shading", "")
        table = try json.object("Table")
    }
}

/// The table at the cursor or selected: its style (an id of `EditorSession.previews` "tableStyles",
/// "" for none), the selected cells' fill ("RRGGBB", "" for none, nil when they differ) and borders.
public struct TableFormat: Equatable, Decodable {
    public var style: String
    public var cellFill: String?
    public var borders: [TableBorderSide: TableBorder]

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        style = json.opt("Style", "")
        cellFill = json.opt("CellFill")
        let sides = try json.object("Borders") as [String: TableBorder?]? ?? [:]
        borders = Dictionary(uniqueKeysWithValues: TableBorderSide.allCases.compactMap { side in
            sides[side.rawValue].flatMap { $0 }.map { (side, $0) }
        })
    }
}

/// The table borders of the state; a missing one is none or differs between the cells.
public enum TableBorderSide: String, CaseIterable {
    case left = "Left", top = "Top", right = "Right", bottom = "Bottom", insideH = "InsideH", insideV = "InsideV"
}

/// A table border: "RRGGBB", its width in mm.
public struct TableBorder: Equatable, Decodable {
    public var color: String, widthMm: Double

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        color = json.opt("Color", ""); widthMm = json.opt("Width", 0.0)
    }
}

/// Text documents' advanced paragraph settings, as web-apps offers them; the raw value is the
/// state's key, `command` the engine's.
public enum ParagraphOption: String, CaseIterable {
    /// No space between paragraphs of the same style.
    case contextualSpacing = "ContextualSpacing"
    case pageBreakBefore = "PageBreakBefore"
    /// Orphan control.
    case widowControl = "WidowControl"
    case keepLines = "KeepLines"
    case keepNext = "KeepNext"
    case suppressLineNumbers = "SuppressLineNumbers"

    public var command: String { rawValue.prefix(1).lowercased() + rawValue.dropFirst() }
}

/// Find and replace: the number of matches, the current one (0-based, -1 for none) and, after replace all, how many were replaced (-1 otherwise).
public struct SearchState: Equatable, Decodable {
    public var count: Int, current: Int, replaced: Int

    public init(count: Int, current: Int, replaced: Int) {
        self.count = count; self.current = current; self.replaced = replaced
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        self.init(count: json.opt("count", 0), current: json.opt("current", -1), replaced: json.opt("replaced", -1))
    }
}

/// The hyperlink at the cursor or in the active cell: a web address (`url`) or a place in the document (`anchor`).
public struct Link: Equatable, Decodable {
    public var url: String, anchor: String

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        url = json.opt("url", "")
        anchor = json.opt("anchor", "")
    }
}

/// A tracked change: `type` is Asc.c_oAscRevisionsChangeType (1 text added, 2 text removed, 3/4 paragraph added/removed, 5+ formatting).
public struct TrackedChange: Equatable, Decodable {
    public var type: Int, user: String, date: String, text: String

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        type = json.opt("type", 0)
        user = json.opt("user", "")
        date = json.opt("date", "")
        text = json.opt("text", "")
    }
}

/// Documents: where the cursor is (table, header or footer, footnote) and track changes.
public struct DocumentStructure: Equatable, Decodable {
    public var inTable = false
    public var inHeaderFooter = false
    public var differentFirst = false
    public var differentOddEven = false
    public var inNote = false
    public var trackChanges = false
    /// The change at the cursor, after going to the next or previous one.
    public var change: TrackedChange?

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        inTable = json.opt("inTable", false)
        inHeaderFooter = json.opt("inHeaderFooter", false)
        differentFirst = json.opt("differentFirst", false)
        differentOddEven = json.opt("differentOddEven", false)
        inNote = json.opt("inNote", false)
        trackChanges = json.opt("trackChanges", false)
        change = try json.object("change")
    }
}

/// Text documents: footnotes' or endnotes' settings, as web-apps' note settings have them.
public struct NoteSettings: Equatable, Decodable {
    public var position: NotePosition
    public var format: NoteFormat
    /// The first note's number.
    public var start: Int
    public var restart: NoteRestart

    public init(position: NotePosition, format: NoteFormat, start: Int, restart: NoteRestart) {
        self.position = position; self.format = format; self.start = start; self.restart = restart
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        position = try json.get("pos")
        format = NoteFormat(rawValue: try json.get("format")) ?? .decimal
        start = json.opt("start", 1)
        restart = NoteRestart(rawValue: try json.get("restart")) ?? .continuous
    }
}

/// Where notes go: footnotes at the page's bottom or below the text, endnotes at a section's or the document's end.
public enum NotePosition: String, Decodable {
    case pageBottom, beneathText, sectionEnd = "sectEnd", documentEnd = "docEnd"

    public static let footnotes: [NotePosition] = [.pageBottom, .beneathText]
    public static let endnotes: [NotePosition] = [.sectionEnd, .documentEnd]
}

/// Notes' numbers: 1, 2, 3; a, b, c; A, B, C; i, ii, iii; I, II, III.
public enum NoteFormat: String {
    case decimal, lowerLetter, upperLetter, lowerRoman, upperRoman

    /// The `number`th (from 1) as this format writes it.
    public func format(_ number: Int) -> String {
        switch self {
        case .decimal: return String(number)
        case .lowerLetter: return Self.letters(number)
        case .upperLetter: return Self.letters(number).uppercased()
        case .lowerRoman: return Self.roman(number).lowercased()
        case .upperRoman: return Self.roman(number)
        }
    }

    // a ... z, then aa ... zz, as Word counts
    private static func letters(_ number: Int) -> String {
        if number < 1 { return String(number) }
        let letter = Character(UnicodeScalar(UInt8(ascii: "a") + UInt8((number - 1) % 26)))
        return String(repeating: letter, count: (number - 1) / 26 + 1)
    }

    private static func roman(_ number: Int) -> String {
        if number < 1 { return String(number) }
        var rest = number
        var result = ""
        for (value, digits) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                                (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")] {
            while rest >= value {
                result += digits
                rest -= value
            }
        }
        return result
    }
}

/// When notes' numbers start again: never, in each section, on each page (footnotes).
public enum NoteRestart: String {
    case continuous, eachSection = "eachSect", eachPage
}

/// Footnotes to endnotes, endnotes to footnotes, or both swapped.
public enum NoteConversion: String {
    case toEndnotes, toFootnotes, swap
}

/// Page size, orientation and margins of the current section, in mm, and its columns.
public struct PageSetup: Equatable, Decodable {
    public var width: Double, height: Double, landscape: Bool
    public var left: Double, top: Double, right: Double, bottom: Double
    public var columns: Int

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        width = try json.get("width"); height = try json.get("height"); landscape = try json.get("landscape")
        left = try json.get("left"); top = try json.get("top"); right = try json.get("right"); bottom = try json.get("bottom")
        columns = json.opt("columns", 1)
    }
}

/// A heading of the document outline, at `level` (0 for the top).
public struct OutlineItem: Equatable, Decodable {
    public var index: Int, text: String, level: Int
}

/// A color scheme: its name and colors ("RRGGBB": dark 1, light 1, dark 2, light 2, accents 1 to 6, links).
public struct ColorScheme: Equatable, Decodable {
    public var name: String, colors: [String]
}

/// The color schemes to choose from and the current one's index, -1 for none of them.
public struct ColorSchemes: Equatable, Decodable {
    public var schemes: [ColorScheme], current: Int
}

/// The colors of the palettes, "RRGGBB". `theme` has 6 for each of the theme's 10 colors
/// (background 1, text 1, background 2, text 2, accents 1 to 6): the color, then lighter and
/// darker ones; empty without a theme (PDFs). The commands take the Nth as `themeColor` N, which
/// follows the document's color scheme, and others as "RRGGBB".
public struct ThemeColors: Equatable, Decodable {
    public var theme: [String], standard: [String]

    public static let themeColumns = 10
    public static let themeShades = 6
    private static let themePrefix = "theme:"

    public init(theme: [String], standard: [String]) {
        self.theme = theme; self.standard = standard
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        self.init(theme: json.opt("theme", []), standard: json.opt("standard", []))
    }

    /// The "RRGGBB" of a color of the commands; nil for none or a theme color not in `theme`.
    public func hexOf(_ color: String?) -> String? {
        guard let color, !color.isEmpty else { return nil }
        guard color.hasPrefix(Self.themePrefix) else { return color }
        guard let index = Int(color.dropFirst(Self.themePrefix.count)), theme.indices.contains(index) else { return nil }
        return theme[index]
    }

    /// The theme's color `column` (see `theme`) in `shade` 0 to 5, as the commands take it.
    public static func themeColor(_ column: Int, shade: Int = 0) -> String { "\(themePrefix)\(column * themeShades + shade)" }

    public static func parse(_ json: String) throws -> ThemeColors { try JSON.decode(ThemeColors.self, json) }
}

/// Spreadsheets: the active sheet's `gridlines`, its pages' orientation and size (mm).
public struct SheetSetup: Equatable, Decodable {
    public var gridlines: Bool, landscape: Bool, width: Double, height: Double
}

public struct Statistics: Equatable, Decodable {
    public var pages: Int, words: Int, paragraphs: Int, symbols: Int, symbolsWithSpaces: Int
}

/// How a slide appears in a slideshow: `type` is Asc.c_oAscSlideTransitionTypes (0 none, 1 fade,
/// 2 push, 3 wipe, 4 split, 5 uncover, 6 cover, 7 clock, 8 zoom, 9 morph), `option` its
/// Asc.c_oAscSlideTransitionParams (direction and so on); the next slide comes on a tap
/// (`onClick`) and/or after `afterMs` (`advanceAfter`).
public struct SlideTransition: Equatable, Decodable {
    public var type: Int, option: Int, durationMs: Int
    public var onClick: Bool, advanceAfter: Bool, afterMs: Int

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        type = json.opt("type", 0); option = json.opt("option", 0); durationMs = json.opt("duration", 0)
        onClick = json.opt("onClick", true); advanceAfter = json.opt("after", false); afterMs = json.opt("afterDuration", 0)
    }
}

public struct SlideInfo: Equatable, Decodable {
    public var hidden: Bool, layout: String, transition: SlideTransition?, notes: String

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        hidden = json.opt("hidden", false)
        layout = json.opt("layout", "")
        transition = try json.object("transition")
        notes = json.opt("notes", "")
    }
}

/// A slide layout; `index` is for `EditorSession.addSlide(layoutIndex:)` and `EditorSession.setLayout`.
public struct SlideLayout: Equatable, Decodable {
    public var index: Int, name: String
}

/// The selected chart: `type` is Asc.c_oAscChartTypeSettings, `legend` Asc.c_oAscChartLegendShowSettings
/// (0 none, 1 left, 2 top, 3 right, 4 bottom). The titles' texts: `titleText`, and with `axes`
/// `horizontalTitle` and `verticalTitle`. In spreadsheets the data is in cells (`dataInCells`), `range`
/// ("Sheet1!$A$1:$C$5").
public struct ChartState: Equatable, Decodable {
    public var type: Int, title: Bool, legend: Int, labels: Bool, gridlines: Bool, dataInCells: Bool
    public var titleText: String, axes: Bool, horizontalTitle: String, verticalTitle: String
    public var range: String
    /// Its style, 1 to `styles` (the type's count), nil if none of them.
    public var style: Int?, styles: Int
    public var layout: ChartLayout?
    /// The value and the category axis; nil without (pies).
    public var valueAxis: ChartAxis?, categoryAxis: ChartAxis?

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        type = json.opt("type", 0); title = json.opt("title", false); legend = json.opt("legend", 0); labels = json.opt("labels", false)
        gridlines = json.opt("gridlines", false); dataInCells = json.opt("dataInCells", false)
        titleText = json.opt("titleText", ""); axes = json.opt("axes", false); horizontalTitle = json.opt("horizontalTitle", "")
        verticalTitle = json.opt("verticalTitle", ""); range = json.opt("range", "")
        style = json.opt("style"); styles = json.opt("styles", 0)
        layout = try json.object("layout")
        valueAxis = try json.object("valueAxis"); categoryAxis = try json.object("categoryAxis")
    }
}

/// A chart's layout, with sdkjs' values: `title` Asc.c_oAscChartTitleShowSettings, `legend`
/// c_oAscChartLegendShowSettings, `horizontalTitle` c_oAscChartHorAxisLabelShowSettings,
/// `verticalTitle` c_oAscChartVertAxisLabelShowSettings, gridlines c_oAscGridLinesSettings,
/// `dataLabels` c_oAscChartDataLabelsPos; nil without the axis.
public struct ChartLayout: Equatable, Decodable {
    public var title: Int, legend: Int, horizontalTitle: Int?, verticalTitle: Int?
    public var horizontalGridlines: Int?, verticalGridlines: Int?, dataLabels: Int

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        title = json.opt("title", 0); legend = json.opt("legend", 0)
        horizontalTitle = json.opt("horizontalTitle"); verticalTitle = json.opt("verticalTitle")
        horizontalGridlines = json.opt("horizontalGridlines"); verticalGridlines = json.opt("verticalGridlines")
        dataLabels = json.opt("dataLabels", 0)
    }
}

/// A chart axis, with sdkjs' values: `min` and `max` nil for automatic, `units`
/// Asc.c_oAscValAxUnits, `crosses` c_oAscCrossesRule (at `crossesValue`), ticks c_oAscTickMark,
/// `labels` c_oAscTickLabelsPos. Value axes have `min`, `max` and `units`, category axes
/// `position` (c_oAscLabelsPosition).
public struct ChartAxis: Equatable, Decodable {
    public var min: Double?, max: Double?, units: Int?, crosses: Int, crossesValue: Double?
    public var majorTicks: Int, minorTicks: Int, labels: Int, reverse: Bool, position: Int?

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        min = json.opt("min"); max = json.opt("max"); units = json.opt("units"); crosses = json.opt("crosses", 0)
        crossesValue = json.opt("crossesValue"); majorTicks = json.opt("majorTicks", 0); minorTicks = json.opt("minorTicks", 0)
        labels = json.opt("labels", 0); reverse = json.opt("reverse", false); position = json.opt("position")
    }
}

/// A picture of a choice (`EditorSession.previews`): `id` applies it; its size in mm.
public struct Preview: Equatable, Decodable {
    public var id: String, name: String, widthMm: Double, heightMm: Double

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        id = json.opt("id", ""); name = json.opt("name", "")
        widthMm = json.opt("width", .nan); heightMm = json.opt("height", .nan)
    }
}

/// The fill and outline of a selected drawing as "RRGGBB": "" for none, nil for other fills (pictures, gradients).
public struct DrawingColors: Equatable, Decodable {
    public var fill: String?
    public var outline: String?
    /// The direction of a shape's text; nil for drawings without text (pictures, charts).
    public var textDirection: ShapeTextDirection?
    /// The outline's width in mm (nil: not given) and dash.
    public var outlineWidthMm: Double?
    public var outlineDash: OutlineDash
    /// The fill's opacity in percent.
    public var opacity: Int
    /// The outer shadow; nil for drawings without shadows (charts).
    public var shadow: ShapeShadow?
    /// Charts: the part fills and outlines go to (`EditorSession.setChartPart`); nil for other drawings.
    public var chartPart: ChartPart?

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        func color(_ name: String) -> String? { json.isNull(name) ? nil : json.optString(name) }
        fill = color("fill")
        outline = color("outline")
        textDirection = json.opt("vert").flatMap(ShapeTextDirection.init(rawValue:))
        outlineWidthMm = json.isNull("outlineWidth") ? nil : json.opt("outlineWidth", .nan)
        outlineDash = OutlineDash(rawValue: json.opt("outlineDash", OutlineDash.solid.rawValue)) ?? .solid
        opacity = json.opt("opacity", 100)
        shadow = json.isNull("shadow") ? nil : ShapeShadow(rawValue: json.optString("shadow")) ?? .custom
        chartPart = json.isNull("chartPart") ? nil : ChartPart(rawValue: json.optString("chartPart"))
    }
}

/// The part of a chart its fill, outline and opacity go to.
public enum ChartPart: String {
    case chart, plotArea
}

/// Outer shadows as web-apps offers them, by where they fall; the raw value is sdkjs' preset (the
/// shadow's alignment, so the opposite corner), `custom` one of none of them.
public enum ShapeShadow: String {
    case none = "", topLeft = "br", top = "b", topRight = "bl", left = "r", center = "ctr", right = "l"
    case bottomLeft = "tr", bottom = "t", bottomRight = "tl", custom
}

/// Outlines' dashes as web-apps offers them; the raw value is Asc.c_oDashType.
public enum OutlineDash: Int {
    case solid = 6, sysDot = 10, sysDash = 7, dash = 0, dashDot = 1, longDash = 3, longDashDot = 4, longDashDotDot = 5
}

/// A chart's data: a value per category (`categories`) for each series (`series`); nil for none.
public struct ChartData: Equatable, Decodable {
    public var series: [String], categories: [String], values: [[Double?]]

    public init(series: [String], categories: [String], values: [[Double?]]) {
        self.series = series; self.categories = categories; self.values = values
    }
}

public struct CommentReply: Equatable, Decodable {
    public var text: String, user: String, time: Int

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        text = json.opt("text", ""); user = json.opt("user", ""); time = Int(json.optString("time")) ?? 0
    }
}

/// A comment with its replies. Where it is: `page` and `x`, `y` (mm) in documents and
/// presentations (page -1: on the whole presentation), `sheet`, `col`, `row` in spreadsheets.
/// `quote` is the commented text (the cell's name in spreadsheets).
public struct Comment: Equatable, Decodable {
    public var id: String, text: String, user: String, time: Int, quote: String, solved: Bool
    public var replies: [CommentReply]
    public var page: Int, x: Double, y: Double
    public var sheet: Int, col: Int, row: Int

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        id = try json.get("id"); text = json.opt("text", ""); user = json.opt("user", "")
        time = Int(json.optString("time")) ?? 0; quote = json.opt("quote", ""); solved = json.opt("solved", false)
        replies = try json.object("replies") ?? []
        page = json.opt("page", -1); x = json.opt("x", 0.0); y = json.opt("y", 0.0)
        sheet = json.opt("sheet", -1); col = json.opt("col", -1); row = json.opt("row", -1)
    }
}

public struct FormListItem: Equatable, Decodable {
    public var text: String, value: String

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        text = json.opt("text", ""); value = json.opt("value", "")
    }
}

/// A form field: `type` text, complex, checkBox, radio, comboBox, dropDownList, picture,
/// signature or date; `text` its content ("" while it shows its `placeholder`); where it is on
/// `page` (mm).
public struct FormField: Equatable, Decodable {
    public var id: String, key: String, type: String, placeholder: String, required: Bool
    public var empty: Bool, text: String, role: String, help: String
    public var checked: Bool, items: [FormListItem], dateFormat: String
    public var page: Int, x: Double, y: Double, width: Double, height: Double

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        id = try json.get("id"); key = json.opt("key", ""); type = json.opt("type", ""); placeholder = json.opt("placeholder", "")
        required = json.opt("required", false); empty = json.opt("empty", false); text = json.opt("text", ""); role = json.opt("role", "")
        help = json.opt("help", ""); checked = json.opt("checked", false)
        items = try json.object("items") ?? []
        dateFormat = json.opt("dateFormat", ""); page = json.opt("page", -1)
        x = json.opt("x", 0.0); y = json.opt("y", 0.0); width = json.opt("width", 0.0); height = json.opt("height", 0.0)
    }
}

/// Documents with form fields: the one at the cursor, whether only fields take input and whether the required ones are filled.
public struct FormsState: Equatable, Decodable {
    public var current: FormField?, filling: Bool, allRequiredFilled: Bool

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        current = try json.object("current")
        filling = json.opt("filling", false)
        allRequiredFilled = json.opt("allRequiredFilled", false)
    }
}

/// Spell checking: `pending` requests for `EditorSession.checkSpelling`, languages (LCIDs) without
/// a dictionary, and the misspelled word at the cursor.
public struct SpellingState: Equatable, Decodable {
    public var pending: Bool, missing: [Int], word: Misspelling?

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        pending = json.opt("pending", false)
        missing = try json.object("missing") ?? []
        word = try json.object("word")
    }
}

/// A misspelled word; `variants` is nil while suggestions are looked up.
public struct Misspelling: Equatable, Decodable {
    public var word: String, variants: [String]?

    public init(word: String, variants: [String]?) {
        self.word = word; self.variants = variants
    }
}

/// A role of a form with roles (oform): who fills which fields. `color` as "RRGGBB".
public struct FormRole: Equatable, Decodable {
    public var name: String, color: String, fieldCount: Int

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        name = json.opt("name", ""); color = json.opt("color", ""); fieldCount = json.opt("fieldCount", 0)
    }
}

/// Co-editing: the connection (sdkjs blocks editing while it is `reconnecting`; after it is
/// `disconnected` the document is only viewed), who is in the session and the others' cursors
/// (spreadsheets: `selections`).
public struct CoEditingState: Equatable, Decodable {
    public var reconnecting: Bool
    public var disconnected: Bool
    public var participants: [Participant]
    public var cursors: [ForeignCursor]
    public var selections: [ForeignSelection]

    /// The others editing the document (without oneself and viewers).
    public var coEditors: [Participant] { participants.filter { !$0.me && !$0.view } }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        reconnecting = json.opt("reconnecting", false)
        disconnected = json.opt("disconnected", false)
        participants = try json.object("participants") ?? []
        cursors = try json.object("cursors") ?? []
        selections = try json.object("selections") ?? []
    }
}

/// Someone in a co-editing session; `color` as "#RRGGBB". Each window of a person is a participant.
public struct Participant: Equatable, Decodable {
    public var id: String, name: String, color: String, view: Bool, me: Bool

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        id = json.opt("id", ""); name = json.opt("name", ""); color = json.opt("color", "")
        view = json.opt("view", false); me = json.opt("me", false)
    }
}

/// Someone else's cursor, a line on a page (millimeters).
public struct ForeignCursor: Equatable, Decodable {
    public var user: String, name: String, color: String
    public var page: Int, x1: Double, y1: Double, x2: Double, y2: Double

    public init(user: String, name: String, color: String, page: Int, x1: Double, y1: Double, x2: Double, y2: Double) {
        self.user = user; self.name = name; self.color = color
        self.page = page; self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        self.init(
            user: json.opt("user", ""), name: json.opt("name", ""), color: json.opt("color", ""), page: try json.get("page"),
            x1: try json.get("x1"), y1: try json.get("y1"), x2: try json.get("x2"), y2: try json.get("y2")
        )
    }
}

/// Spreadsheets: the cells someone else selected on the active sheet, `editing` one of them.
public struct ForeignSelection: Equatable, Decodable {
    public var user: String, name: String, color: String, editing: Bool, ranges: [CellRange]

    public init(user: String, name: String, color: String, editing: Bool, ranges: [CellRange]) {
        self.user = user; self.name = name; self.color = color; self.editing = editing; self.ranges = ranges
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        self.init(
            user: json.opt("user", ""), name: json.opt("name", ""), color: json.opt("color", ""),
            editing: json.opt("editing", false), ranges: try json.object("ranges") ?? []
        )
    }
}

/// Cells from column `c1`, row `r1` to column `c2`, row `r2` (indexes), as [c1, r1, c2, r2].
public struct CellRange: Equatable, Decodable {
    public var c1: Int, r1: Int, c2: Int, r2: Int

    public init(c1: Int, r1: Int, c2: Int, r2: Int) {
        self.c1 = c1; self.r1 = r1; self.c2 = c2; self.r2 = r2
    }

    public init(from decoder: Decoder) throws {
        var range = try decoder.unkeyedContainer()
        self.init(c1: try range.decode(Int.self), r1: try range.decode(Int.self), c2: try range.decode(Int.self), r2: try range.decode(Int.self))
    }
}

/// Marking up text of a PDF.
public enum PdfMarkupKind: String {
    case highlight, underline, strikeout
}

/// The PDF editor's state: freehand drawing is on (`ink`), erasing ink (`inkEraser`); the
/// selected annotation (`annotation` its sdkjs type, nil for none); text of the page is selected
/// (`textSelected`, to mark it up); a text box or text in it is (`textBox`, formatted as in
/// presentations); the text of the current page can be made editable (`canEditPage`,
/// `EditorSession.editPage`); pictures, shapes or text boxes are selected (`drawing`: filled,
/// outlined and arranged as in the other editors); the combo box or list box being filled (`field`).
public struct PdfState: Equatable, Decodable {
    public var ink: Bool
    public var inkEraser = false
    public var annotation: Int?
    public var textSelected: Bool
    public var textBox = false
    public var canEditPage = false
    public var drawing = false
    public var field: PdfChoiceField?

    public init(ink: Bool, inkEraser: Bool = false, annotation: Int?, textSelected: Bool, textBox: Bool = false, canEditPage: Bool = false,
                drawing: Bool = false, field: PdfChoiceField? = nil) {
        self.ink = ink; self.inkEraser = inkEraser; self.annotation = annotation; self.textSelected = textSelected
        self.textBox = textBox; self.canEditPage = canEditPage; self.drawing = drawing; self.field = field
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        let annotation = try? json.nestedContainer(keyedBy: JSONKey.self, forKey: JSONKey("annotation"))
        self.init(
            ink: json.opt("ink", false), inkEraser: json.opt("inkEraser", false), annotation: annotation.map { $0.opt("type", 0) },
            textSelected: json.opt("textSelected", false), textBox: json.opt("textBox", false), canEditPage: json.opt("canEditPage", false),
            drawing: json.opt("drawing", false), field: try json.object("field")
        )
    }
}

/// sdkjs' types of PDF annotations (AscPDF.ANNOTATIONS_TYPES), as in `PdfState.annotation`.
public enum PdfAnnotationType {
    public static let note = 0, freeText = 2, highlight = 8, ink = 14
}

/// A combo box or list box being filled (`PdfState.field`): its options and those chosen
/// (`EditorSession.selectPdfFieldOption`), its rectangle on `page` in mm from the top left.
public struct PdfChoiceField: Equatable, Decodable {
    public enum Kind: String, Decodable { case comboBox, listBox }

    public var id: String, type: Kind, page: Int
    public var x: Double, y: Double, width: Double, height: Double
    public var options: [String], selected: [Int]
}

/// A place in the document to show: a link or an entry of the contents was followed.
public struct Place: Equatable, Decodable {
    public var page: Int, yMm: Double

    public init(page: Int, yMm: Double) {
        self.page = page; self.yMm = yMm
    }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        self.init(page: json.opt("page", 0), yMm: json.opt("y", .nan))
    }
}

public struct ToolbarState: Equatable, Decodable {
    public var bold = false
    public var italic = false
    public var underline = false
    public var alignment: Alignment?
    public var canUndo = false
    public var canRedo = false

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        bold = json.opt("Bold", false)
        italic = json.opt("Italic", false)
        underline = json.opt("Underline", false)
        alignment = json.opt("PrAlign").flatMap(Alignment.init(rawValue:))
        canUndo = json.opt("CanUndo", false)
        canRedo = json.opt("CanRedo", false)
    }
}

/// The editor's view state after a command: where to draw the cursor and selection,
/// which pages to draw again and the toolbar state.
public struct EditorState: Equatable, Decodable {
    public var cursor: Cursor?
    public var selection: [SelectionArea]
    /// Selected pictures and shapes.
    public var drawings: [DrawingFrame]
    public var dirtyPages: Set<Int>
    public var layoutChanged: Bool
    /// Pages are still to be laid out: call `EditorSession.tick` until this is false.
    public var layoutPending: Bool
    /// Presentations: the current slide (-1 for documents).
    public var currentPage: Int
    /// Changed since opening or the last save.
    public var modified: Bool
    public var toolbar: ToolbarState
    /// The exception sdkjs threw in the command, if any (the state is still valid).
    public var error: String?
    /// Spreadsheets: selection, active cell and sheets.
    public var sheet: SheetState?
    public var format: TextFormat
    /// The search, while find and replace is open.
    public var search: SearchState?
    public var link: Link?
    /// A web address to open, after following a link (reported once).
    public var openUrl: String?
    /// Documents only.
    public var structure: DocumentStructure?
    public var chart: ChartState?
    /// Documents with form fields.
    public var forms: FormsState?
    /// Documents and presentations.
    public var spelling: SpellingState?
    /// While co-editing.
    public var coEditing: CoEditingState?
    /// PDFs in sdkjs' PDF editor.
    public var pdf: PdfState?
    /// A place to show, after following a link or an entry of the contents (reported once).
    public var navigate: Place?
    /// The comments sdkjs shows: of the commented text tapped, of the selected PDF annotation.
    public var shownComments: [String]
    /// Documents: laid out for the screen (`EditorSession.setMobileView`).
    public var mobileView: Bool
    /// PDFs: the frame of the text box whose text is edited (outlined, without handles).
    public var textFrame: SelectionArea?

    /// Throws if `json` isn't a state (the engine failed).
    public static func parse(_ json: String) throws -> EditorState { try JSON.decode(EditorState.self, json) }

    public init(from decoder: Decoder) throws {
        let json = try decoder.object()
        func text(_ name: String) -> String? { json.opt(name).flatMap { (it: String) in it.isEmpty || it == "null" ? nil : it } }
        cursor = try json.object("cursor")
        selection = try json.get("selection")
        drawings = try json.get("drawings")
        dirtyPages = Set(try json.nestedContainer(keyedBy: JSONKey.self, forKey: JSONKey("dirtyPages")).allKeys.compactMap { Int($0.stringValue) })
        layoutChanged = try json.get("layoutChanged")
        layoutPending = try json.get("layoutPending")
        currentPage = try json.get("currentPage")
        modified = try json.get("modified")
        toolbar = try json.get("interface")
        error = text("error")
        sheet = try json.object("sheet")
        format = try json.object("format") ?? TextFormat()
        search = try json.object("search")
        link = try json.object("link")
        openUrl = text("openUrl")
        structure = try json.object("structure")
        chart = try json.object("chart")
        forms = try json.object("forms")
        spelling = try json.object("spelling")
        coEditing = try json.object("coEditing")
        pdf = try json.object("pdf")
        navigate = try json.object("navigate")
        shownComments = try json.object("shownComments") ?? []
        mobileView = json.opt("mobileView", false)
        textFrame = try json.object("textFrame")
    }
}
