// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

@_exported import EOEngine
@_exported import EditorsKit

extension EditorSession {
    /// The commands of a document open in the engine; call them on the document's thread.
    public convenience init(document: EODocument) {
        self.init(execute: document.execute)
    }
}
