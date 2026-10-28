// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// What is selected, for the format inspector's tabs: text (the cursor too), a table or text in
/// one, a chart, pictures, or shapes (also groups, SmartArt and mixed selections).
public enum SelectionKind: Equatable {
    case text, table, chart, picture, shape
}

extension EditorState {
    /// Selected drawings come before the table they may be in; a presentation's table is a drawing.
    public var selectionKind: SelectionKind {
        if drawings.isEmpty { return structure?.inTable == true || format.table != nil ? .table : .text }
        let kinds = Set(drawings.compactMap(\.kind))
        if kinds == [.table] { return .table }
        if chart != nil || kinds == [.chart] { return .chart }
        return kinds == [.picture] ? .picture : .shape
    }
}

/// What `EditorSession.tableAction` does on the table at the cursor.
public enum TableAction: String, CaseIterable {
    case rowAbove, rowBelow, columnLeft, columnRight, deleteRow, deleteColumn, deleteTable, merge, split, select
}

/// The charts to insert, Asc.c_oAscChartTypeSettings of their plain kind.
public enum ChartType: Int, CaseIterable {
    case bar = 0, line = 7, pie = 14, horizontalBar = 16, area = 22, doughnut = 25, scatter = 27
}

extension EditorSession {
    public func tableAction(_ action: TableAction) throws -> EditorState { try tableAction(action.rawValue) }

    public func insertChart(_ type: ChartType) throws -> EditorState { try insertChart(type.rawValue) }
}
