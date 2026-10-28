// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// What is selected, for the format inspector's tabs: text (the cursor too), text in a table,
/// a chart, or other pictures and shapes.
public enum SelectionKind: Equatable {
    case text, table, chart, drawing
}

extension EditorState {
    /// Selected drawings come before the table they may be in.
    public var selectionKind: SelectionKind {
        if !drawings.isEmpty { return chart == nil ? .drawing : .chart }
        return structure?.inTable == true ? .table : .text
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
