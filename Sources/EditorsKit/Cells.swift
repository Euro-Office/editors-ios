// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Spreadsheets: names of columns and cells as formulas write them.
public enum CellNames {
    /// The last column and row of a sheet (whole rows and columns end there).
    public static let maxColumn = 16383, maxRow = 1048575

    /// "A", "Z", "AA", ...
    public static func column(_ index: Int) -> String {
        var name = "", index = index + 1
        while index > 0 {
            let letter = (index - 1) % 26
            name = String(UnicodeScalar(UInt8(65 + letter))) + name
            index = (index - 1) / 26
        }
        return name
    }

    /// "B2", "B2:C5", whole columns "A:C", whole rows "2:4".
    public static func reference(c1: Int, r1: Int, c2: Int, r2: Int) -> String {
        if r1 == 0 && r2 >= maxRow { return "\(column(c1)):\(column(c2))" }
        if c1 == 0 && c2 >= maxColumn { return "\(r1 + 1):\(r2 + 1)" }
        let first = "\(column(c1))\(r1 + 1)"
        return c1 == c2 && r1 == r2 ? first : "\(first):\(column(c2))\(r2 + 1)"
    }
}

extension SheetState {
    /// Whole columns are selected (rows 1 to the last).
    public var isWholeColumns: Bool { r1 == 0 && r2 >= CellNames.maxRow }
    /// Whole rows are selected (columns A to the last).
    public var isWholeRows: Bool { c1 == 0 && c2 >= CellNames.maxColumn }
}

/// What `EditorSession.insertCells` and `deleteCells` insert or delete: whole columns or rows
/// at the selection (Asc.c_oAscInsertOptions and c_oAscDeleteOptions).
public enum CellBlock: Int {
    case columns = 3, rows = 4
}

/// Number formats by kind (Asc.c_oAscNumFormatType), as sdkjs builds them for the document's locale.
public enum NumberFormatType: Int, CaseIterable {
    case general = 0, number, scientific, accounting, currency, date, longDate, time, percent, fraction, text
}

/// Borders of the selected cells (see `EditorSession.setBorders`).
public enum CellBorders: String, CaseIterable {
    case all, outer, inner, left, top, right, bottom, none
}

/// Vertical alignment in cells (Asc.c_oAscVAlign).
public enum CellVerticalAlignment: Int, CaseIterable {
    case bottom = 0, center = 1, top = 4
}

extension TextFormat {
    /// The text part of a cell's format, for the text inspector.
    public init(cell: CellFormat) {
        self.init()
        fontName = cell.fontName
        fontSize = cell.fontSize
        strikeout = cell.strikeout
        color = cell.color
    }
}

extension EditorSession {
    public func insertCells(_ block: CellBlock) throws -> EditorState { try insertCells(block.rawValue) }

    public func deleteCells(_ block: CellBlock) throws -> EditorState { try deleteCells(block.rawValue) }

    public func setNumberFormatType(_ type: NumberFormatType) throws -> EditorState { try setNumberFormatType(type.rawValue) }

    public func setBorders(_ borders: CellBorders) throws -> EditorState { try setBorders(borders.rawValue) }

    public func setVerticalAlign(_ alignment: CellVerticalAlignment) throws -> EditorState { try setVerticalAlign(alignment.rawValue) }

    /// A copy of the active sheet before it ("Sheet1 (2)"), which becomes the active one.
    public func duplicateSheet() throws -> EditorState { try command("eoEngine.duplicateSheet()") }
}

/// Why sdkjs refused a change of the cells (`SheetState.warning`, Asc.c_oAscError.ID).
public enum CellWarning {
    /// A readable message for the common ones, nil for the others.
    public static func message(_ code: Int) -> String? {
        switch code {
        case -300, -308: String(localized: "The formula has a parenthesis too many or too few.")
        case -301: String(localized: "The formula has an operator in the wrong place.")
        case -302, -303: String(localized: "A function in the formula has too many or too few arguments.")
        case -304: String(localized: "The formula uses a function that doesn't exist.")
        case -307: String(localized: "The formula is missing a value or reference.")
        case -72, -309, -310: String(localized: "The formula refers to a cell or name that doesn't exist.")
        case -73, -305, -306: String(localized: "The formula has an error.")
        case -297: String(localized: "The formula has too many references.")
        case -298: String(localized: "The formula is too long.")
        case -299: String(localized: "A text in the formula is too long.")
        case -320: String(localized: "The formula refers to its own cell.")
        case -64: String(localized: "The copied cells and the selected ones aren't the same size.")
        case -65: String(localized: "Merged cells can't be changed in part.")
        case -66, -69: String(localized: "This doesn't work with several selected areas.")
        case -74: String(localized: "The cells can't be moved there.")
        case -81: String(localized: "The cells can't be filled this way.")
        case -450, -451: String(localized: "A part of an array formula can't be changed.")
        case -50: String(localized: "Select cells with data first.")
        case -51, -52, -56, -57: String(localized: "The cells of a table can't be changed this way.")
        case -58: String(localized: "Filtered cells can't be changed this way.")
        case -312, -319: String(localized: "A pivot table can't be changed this way.")
        case -45: String(localized: "The value isn't allowed in this cell.")
        case -54: String(localized: "Someone else is editing these cells.")
        case -55: String(localized: "Someone else is renaming this sheet.")
        case 1030, 1032, 1033, 1034: String(localized: "The sheet is protected.")
        case 1081: String(localized: "These cells are protected.")
        default: nil
        }
    }
}
