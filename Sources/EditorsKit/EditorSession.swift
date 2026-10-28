// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// A document open in the editor engine (editors-android's `EditorDocument`): its commands run
/// as JavaScript in sdkjs through `execute`, which returns the script's result if it is a string.
///
/// Not thread-safe: sdkjs is single-threaded, so create and call it on the engine's thread only.
///
/// Editing commands return the editor's state afterwards (see engine.js in editors-engine); they
/// throw if the engine's answer isn't a state.
public final class EditorSession {

    public let execute: (String) -> String

    public init(execute: @escaping (String) -> String) {
        self.execute = execute
    }

    public func state() throws -> EditorState { try EditorState.parse(execute("eoEngine.getState()")) }

    /// Touch at page coordinates in millimeters; `clickCount` 2 selects a word. Pictures and shapes
    /// are selected, moved, resized and rotated by touching them and their handles (see
    /// `EditorState.drawings`); `addToSelection` adds one to the selected ones, like Ctrl+click.
    /// `extend` extends the selection to the point, like Shift+click.
    public func touch(
        _ action: TouchAction, page: Int, xMm: Double, yMm: Double, clickCount: Int = 1,
        addToSelection: Bool = false, extend: Bool = false
    ) throws -> EditorState {
        try command("eoEngine.mouse(\(action.rawValue), \(page), \(xMm), \(yMm), \(clickCount), \(addToSelection), \(extend))")
    }

    /// Spreadsheets: touch on pictures, shapes and charts, at sheet millimeters (see `touch`).
    public func touchDrawing(_ action: TouchAction, xMm: Double, yMm: Double, clickCount: Int = 1, addToSelection: Bool = false) throws -> EditorState {
        try command("eoEngine.mouseDrawing(\(action.rawValue), \(xMm), \(yMm), \(clickCount), \(addToSelection))")
    }

    /// Directory that pictures to insert are copied into (see `insertImage`).
    public func imagesDirectory() -> String { execute("eoEngine.getImagesDirectory()") }

    /// Inserts the picture `name` in `imagesDirectory`, `width` x `height` pixels, at the cursor.
    public func insertImage(_ name: String, width: Int, height: Int) throws -> EditorState {
        try command("eoEngine.insertImage(\(JSON.quote(name)), \(width), \(height))")
    }

    /// Inserts a shape by its preset name ("rect", "ellipse", "rightArrow", "line", ...), selected.
    public func insertShape(_ preset: String) throws -> EditorState { try command("eoEngine.insertShape(\(JSON.quote(preset)))") }

    /// A text box with the cursor in it; in presentations centered on (`xMm`, `yMm`) of slide `page`.
    public func insertTextBox(page: Int, xMm: Double, yMm: Double) throws -> EditorState {
        try command("eoEngine.insertTextBox(\(page), \(xMm), \(yMm))")
    }

    /// Fill of the selected shapes, "RRGGBB" or a theme color (see `ThemeColors`); nil for none.
    public func setShapeFill(_ color: String?) throws -> EditorState { try command("eoEngine.setShapeFill(\(JSON.quote(color ?? "")))") }

    /// Outline of the selected shapes, "RRGGBB" or a theme color (see `ThemeColors`; `color` nil for none), `widthMm` wide.
    public func setShapeOutline(_ color: String?, widthMm: Double = 0.75, dash: OutlineDash = .solid) throws -> EditorState {
        try command("eoEngine.setShapeOutline(\(JSON.quote(color ?? "")), \(widthMm), \(dash.rawValue))")
    }

    /// Charts: the part the fill, outline and opacity commands go to (the whole chart at first).
    public func setChartPart(_ part: ChartPart) throws -> EditorState { try command("eoEngine.setChartPart(\(JSON.quote(part.rawValue)))") }

    /// The opacity of the selected drawings' fill, in percent.
    public func setShapeOpacity(_ percent: Int) throws -> EditorState { try command("eoEngine.setShapeOpacity(\(percent))") }

    /// The selected shapes' and pictures' outer shadow (`ShapeShadow.none` removes it).
    public func setShapeShadow(_ shadow: ShapeShadow) throws -> EditorState { try command("eoEngine.setShapeShadow(\(JSON.quote(shadow.rawValue)))") }

    /// The direction of the selected shapes' text.
    public func setTextDirection(_ direction: ShapeTextDirection) throws -> EditorState { try command("eoEngine.setTextVert(\(direction.rawValue))") }

    /// The fill of the selected shapes or the current slide's background.
    public func setFill(_ target: FillTarget, _ fill: ShapeFill) throws -> EditorState {
        try command("eoEngine.setFill(\(JSON.quote(target.rawValue)), \(fill.toJson()))")
    }

    /// The fill of the first selected shape or of the current slide's background; nil without one.
    public func fill(_ target: FillTarget) throws -> ShapeFill? { try ShapeFill.parse(execute("eoEngine.getFill(\(JSON.quote(target.rawValue)))")) }

    public func fillResources() throws -> FillResources { try FillResources.parse(execute("eoEngine.getFillResources()")) }

    /// Z-order of the selected pictures and shapes.
    public func arrange(_ order: DrawingOrder) throws -> EditorState { try command("eoEngine.arrange(\(order.rawValue))") }

    /// Groups the selected pictures and shapes, or ungroups the selected group.
    public func group(_ group: Bool) throws -> EditorState { try command("eoEngine.group(\(group))") }

    /// Selects from the start to the end point, in page millimeters (selection handles).
    public func select(startPage: Int, startXMm: Double, startYMm: Double, endPage: Int, endXMm: Double, endYMm: Double) throws -> EditorState {
        try command("eoEngine.select(\(startPage), \(startXMm), \(startYMm), \(endPage), \(endXMm), \(endYMm))")
    }

    /// Key with its web key code (8 backspace, 13 enter, 37-40 arrows, 46 delete).
    public func keyDown(_ keyCode: Int, shift: Bool = false, ctrl: Bool = false) throws -> EditorState {
        try command("eoEngine.keyDown(\(keyCode), \(shift), \(ctrl))")
    }

    public func enterText(_ text: String) throws -> EditorState { try command("eoEngine.enterText(\(JSON.quote(text)))") }

    /// Text from the keyboard: replaces the text being composed, if any.
    public func commitText(_ text: String) throws -> EditorState { try command("eoEngine.commitText(\(JSON.quote(text)))") }

    /// Text the keyboard is still composing; replaced by the next call until `finishComposingText`.
    public func setComposingText(_ text: String) throws -> EditorState { try command("eoEngine.setComposingText(\(JSON.quote(text)))") }

    public func finishComposingText() throws -> EditorState { try command("eoEngine.finishComposingText()") }

    public func setBold(_ value: Bool) throws -> EditorState { try command("eoEngine.setBold(\(value))") }

    public func setItalic(_ value: Bool) throws -> EditorState { try command("eoEngine.setItalic(\(value))") }

    public func setUnderline(_ value: Bool) throws -> EditorState { try command("eoEngine.setUnderline(\(value))") }

    public func setAlignment(_ alignment: Alignment) throws -> EditorState { try command("eoEngine.setAlign(\(alignment.rawValue))") }

    /// The selection as plain text and in sdkjs' internal format (keeps formatting).
    public func copy() throws -> ClipboardContent { try JSON.decode(ClipboardContent.self, execute("eoEngine.copy()")) }

    public func cut() throws -> EditorState { try command("eoEngine.cut()") }

    /// Pastes `internal` if given (from `copy` in this app), `text` otherwise.
    public func paste(_ text: String, internal: String? = nil) throws -> EditorState {
        try command("eoEngine.paste(\(JSON.quote(text)), \(JSON.quote(`internal` ?? "")))")
    }

    public func selectAll() throws -> EditorState { try command("eoEngine.selectAll()") }

    /// Continues work sdkjs left for later, like laying out the pages after the first ones,
    /// for up to `budgetMs`. Commands between ticks run without waiting for the whole layout.
    public func tick(_ budgetMs: Int) throws -> EditorState { try command("eoEngine.tick(\(budgetMs))") }

    /// Presentations: adds a slide after the current one, with its layout, and goes to it.
    public func addSlide() throws -> EditorState { try command("eoEngine.addSlide()") }

    /// Presentations: deletes the current slide.
    public func deleteSlide() throws -> EditorState { try command("eoEngine.deleteSlide()") }

    /// Spreadsheets: selects the cells from (`c1`, `r1`) to (`c2`, `r2`); (`c1`, `r1`) is the
    /// active cell. `enterText` is entered into the active cell first, if given (see `setCellText`).
    public func selectCells(c1: Int, r1: Int, c2: Int, r2: Int, enterText: String? = nil) throws -> EditorState {
        try command("\(enterScript(enterText))eoEngine.selectCells(\(c1), \(r1), \(c2), \(r2))")
    }

    /// Spreadsheets: the active cell's new content (a value or a formula starting with "="); empty clears it.
    public func setCellText(_ text: String) throws -> EditorState { try command(enterScript(text)) }

    /// Spreadsheets: clears the content of the selected cells.
    public func clearCells() throws -> EditorState { try command("eoEngine.clearCells()") }

    /// Spreadsheets: shows another sheet, after entering `enterText` into the active cell, if given.
    public func setActiveSheet(_ index: Int, enterText: String? = nil) throws -> EditorState {
        try command("\(enterScript(enterText))eoEngine.setActiveSheet(\(index))")
    }

    // MARK: - Text and paragraph formatting (state: EditorState.format)

    /// Font names the engine has, sorted.
    public func fonts() -> [String] { JSON.strings(execute("eoEngine.getFonts()")) }

    /// The fonts the document uses, sorted.
    public func documentFonts() -> [String] { JSON.strings(execute("eoEngine.getDocumentFonts()")) }

    /// Text documents: paragraph style names.
    public func styles() -> [String] { JSON.strings(execute("eoEngine.getStyles()")) }

    /// The names the pictures of the paragraph styles (`previews` "paragraphStyles") or of the cell
    /// styles ("cellStyles") show, by style name.
    public func setStyleLabels(_ labels: [String: String]) {
        _ = execute("eoEngine.setStyleLabels(\(JSON.quote(JSON.string(labels))))")
    }

    public func setFontName(_ name: String) throws -> EditorState { try asyncCommand("eoEngine.setFontName(\(JSON.quote(name)))") }

    public func setFontSize(_ points: Double) throws -> EditorState { try command("eoEngine.setFontSize(\(points))") }

    public func setStrikeout(_ value: Bool) throws -> EditorState { try command("eoEngine.setStrikeout(\(value))") }

    /// Text documents: all caps.
    public func setCaps(_ value: Bool) throws -> EditorState { try command("eoEngine.setCaps(\(value))") }

    /// Text documents: small caps.
    public func setSmallCaps(_ value: Bool) throws -> EditorState { try command("eoEngine.setSmallCaps(\(value))") }

    /// 0 baseline, 1 subscript, 2 superscript.
    public func setBaseline(_ value: Int) throws -> EditorState { try command("eoEngine.setBaseline(\(value))") }

    /// Text color, "RRGGBB" or a theme color (see `ThemeColors`); nil for automatic.
    public func setTextColor(_ color: String?) throws -> EditorState { try command("eoEngine.setTextColor(\(JSON.quote(color ?? "")))") }

    /// Highlight as "RRGGBB"; nil for none.
    public func setHighlight(_ color: String?) throws -> EditorState { try command("eoEngine.setHighlight(\(JSON.quote(color ?? "")))") }

    public func clearFormatting() throws -> EditorState { try command("eoEngine.clearFormatting()") }

    /// Text documents: the paragraphs' background color, as "RRGGBB" or "theme:N"; nil for none.
    public func setParagraphShading(_ color: String?) throws -> EditorState {
        try command("eoEngine.setParagraphShading(\(JSON.quote(color ?? "")))")
    }

    /// Lists: `type` 0 bullets, 1 numbers; `subtype` for bullets 1 dot, 2 circle, 3 square; for
    /// numbers 1 "1.", 2 "1)", 3 "I.", 4 "A.", 5 "a)", 6 "a.", 7 "i."; -1 removes the list.
    public func setList(type: Int, subtype: Int) throws -> EditorState { try asyncCommand("eoEngine.setList(\(type), \(subtype))") }

    /// A list preset of `kind` by its index in the previews "list-<kind>" (`previews`); only
    /// documents have `ListKind.multilevel`.
    public func setListPreset(_ kind: ListKind, index: Int) throws -> EditorState {
        try asyncCommand("eoEngine.setListPreset(\(JSON.quote(kind.rawValue)), \(index))")
    }

    /// The list presets of the paragraph at the cursor, by kind: their index, -1 for none of them.
    public func listPresets() throws -> [ListKind: Int] {
        let json = try JSON.decode([String: Int?].self, execute("eoEngine.getListPresets()"))
        return Dictionary(uniqueKeysWithValues: ListKind.allCases.map { ($0, (json[$0.rawValue] ?? nil) ?? -1) })
    }

    /// Text documents: the current list's numbering from 1 again.
    public func restartNumbering() throws -> EditorState { try command("eoEngine.restartNumbering()") }

    /// Text documents: the current list's numbering on from the list before it.
    public func continueNumbering() throws -> EditorState { try command("eoEngine.continueNumbering()") }

    public func indent(_ increase: Bool) throws -> EditorState { try command("eoEngine.indent(\(increase))") }

    /// `rule` 0 at least, 1 multiple (`value` e.g. 1.15), 2 exactly (`value` in mm).
    public func setLineSpacing(rule: Int, value: Double) throws -> EditorState { try command("eoEngine.setLineSpacing(\(rule), \(value))") }

    /// Space before and after paragraphs in mm.
    public func setParagraphSpacing(beforeMm: Double, afterMm: Double) throws -> EditorState {
        try command("eoEngine.setParagraphSpacing(\(beforeMm), \(afterMm))")
    }

    /// The paragraphs' (spreadsheets: the cells') direction: right to left or left to right.
    public func setRtl(_ rtl: Bool) throws -> EditorState { try command("eoEngine.setRtl(\(rtl))") }

    /// Text documents: turns an advanced paragraph setting on or off.
    public func setParagraphOption(_ option: ParagraphOption, on: Bool) throws -> EditorState {
        try command("eoEngine.setParagraphOption(\(JSON.quote(option.command)), \(on))")
    }

    /// Text documents: the first line's indent in mm (negative: hanging).
    public func setFirstLineIndent(_ mm: Double) throws -> EditorState { try command("eoEngine.setFirstLineIndent(\(mm))") }

    /// Text documents: applies a paragraph style by name (see `styles`).
    public func setStyle(_ name: String) throws -> EditorState { try asyncCommand("eoEngine.setStyle(\(JSON.quote(name)))") }

    // MARK: - Spreadsheets: cell formats, rows and columns, sheets (state: EditorState.sheet)

    /// A cell fill, "RRGGBB" or a theme color (see `ThemeColors`); nil for none.
    public func setCellFill(_ color: String?) throws -> EditorState { try command("eoEngine.setCellFill(\(JSON.quote(color ?? "")))") }

    /// The cells' text angle in degrees: 0 horizontal, 45 and -45 tilted up and down, 90 rotated
    /// up, -90 rotated down, `verticalTextAngle` stacked letters.
    public func setTextAngle(_ angle: Int) throws -> EditorState { try command("eoEngine.setTextAngle(\(angle))") }

    /// A number format code: "General", "0.00", "0.00%", "#,##0.00 €", "dd.mm.yyyy", "@" (text).
    public func setNumberFormat(_ format: String) throws -> EditorState { try command("eoEngine.setNumberFormat(\(JSON.quote(format)))") }

    /// A number format by type, for the document's locale: 0 general, 1 number, 4 currency, 5 date, 7 time, 8 percent, 10 text.
    public func setNumberFormatType(_ type: Int) throws -> EditorState { try command("eoEngine.setNumberFormatType(\(type))") }

    public func changeDecimals(more: Bool) throws -> EditorState { try command("eoEngine.changeDecimals(\(more))") }

    /// Cell style names, the document's own first (their pictures: `previews` "cellStyles").
    public func cellStyles() -> [String] { JSON.strings(execute("eoEngine.getCellStyles()")) }

    /// Applies a cell style by name (see `cellStyles`).
    public func setCellStyle(_ name: String) throws -> EditorState { try command("eoEngine.setCellStyle(\(JSON.quote(name)))") }

    /// Borders of the selected cells: "all", "outer", "bottom" or "none".
    public func setBorders(_ kind: String) throws -> EditorState { try command("eoEngine.setBorders(\(JSON.quote(kind)))") }

    public func setWrap(_ value: Bool) throws -> EditorState { try command("eoEngine.setWrap(\(value))") }

    public func setMerge(_ value: Bool) throws -> EditorState { try command("eoEngine.setMerge(\(value))") }

    /// 0 bottom, 1 center, 4 top.
    public func setVerticalAlign(_ value: Int) throws -> EditorState { try command("eoEngine.setVerticalAlign(\(value))") }

    public func selectRows(r1: Int, r2: Int, enterText: String? = nil) throws -> EditorState {
        try command("\(enterScript(enterText))eoEngine.selectRows(\(r1), \(r2))")
    }

    public func selectColumns(c1: Int, c2: Int, enterText: String? = nil) throws -> EditorState {
        try command("\(enterScript(enterText))eoEngine.selectColumns(\(c1), \(c2))")
    }

    /// Inserts at the selection: 1 cells shifted right, 2 cells shifted down, 3 columns, 4 rows.
    public func insertCells(_ option: Int) throws -> EditorState { try command("eoEngine.insertCells(\(option))") }

    /// Deletes the selection: 1 cells shifted left, 2 cells shifted up, 3 columns, 4 rows.
    public func deleteCells(_ option: Int) throws -> EditorState { try command("eoEngine.deleteCells(\(option))") }

    public func hideRows(_ hide: Bool) throws -> EditorState { try command("eoEngine.hideRows(\(hide))") }

    public func hideColumns(_ hide: Bool) throws -> EditorState { try command("eoEngine.hideColumns(\(hide))") }

    public func autoFitColumns() throws -> EditorState { try command("eoEngine.autoFitColumns()") }

    public func setColumnWidth(_ mm: Double) throws -> EditorState { try command("eoEngine.setColumnWidth(\(mm))") }

    public func setRowHeight(_ mm: Double) throws -> EditorState { try command("eoEngine.setRowHeight(\(mm))") }

    /// Freezes the columns before `col` and the rows before `row`; 0, 0 unfreezes.
    public func freezePanes(col: Int, row: Int) throws -> EditorState { try command("eoEngine.freezePanes(\(col), \(row))") }

    /// Fills the selection from its filled cells, as dragging Excel's fill handle does.
    public func fillSelection() throws -> EditorState { try command("eoEngine.fillSelection()") }

    public func addSheet(_ name: String) throws -> EditorState { try command("eoEngine.addSheet(\(JSON.quote(name)))") }

    public func renameSheet(_ name: String) throws -> EditorState { try command("eoEngine.renameSheet(\(JSON.quote(name)))") }

    public func deleteSheet() throws -> EditorState { try command("eoEngine.deleteSheet()") }

    /// Moves the active sheet to before the sheet at `index`.
    public func moveSheet(_ index: Int) throws -> EditorState { try command("eoEngine.moveSheet(\(index))") }

    public func hideSheet() throws -> EditorState { try command("eoEngine.hideSheet()") }

    public func showSheet(_ index: Int) throws -> EditorState { try command("eoEngine.showSheet(\(index))") }

    /// Spreadsheet function names, for autocomplete.
    public func functions() -> [String] { JSON.strings(execute("eoEngine.getFunctions()")) }

    // MARK: - Find and replace, links (all editors)

    /// Selects the next (or previous) match of `text` from the cursor; spreadsheets search all
    /// sheets, and `wholeWords` means whole cells there. The state's search has the matches.
    public func find(_ text: String, matchCase: Bool, wholeWords: Bool, forward: Bool = true) throws -> EditorState {
        try command("eoEngine.find(\(JSON.quote(text)), \(matchCase), \(wholeWords), \(forward))")
    }

    /// Replaces the current match and selects the next one, or replaces all matches (`all`).
    public func replace(_ text: String, with replacement: String, matchCase: Bool, wholeWords: Bool, all: Bool) throws -> EditorState {
        try command("eoEngine.replace(\(JSON.quote(text)), \(JSON.quote(replacement)), \(matchCase), \(wholeWords), \(all))")
    }

    public func endFind() throws -> EditorState { try command("eoEngine.endFind()") }

    // MARK: - Forms (documents with form fields)

    public func forms() throws -> [FormField] { try JSON.decode([FormField].self, execute("eoEngine.getForms()")) }

    /// Filling: only the fields of `role` ("" for the form's first role) take input.
    public func setFillMode(_ fill: Bool, role: String = "") throws -> EditorState {
        try command("eoEngine.setFillMode(\(fill), \(JSON.quote(role)))")
    }

    /// The value of a field: text, checked, a list item's value or a date (yyyy-MM-dd).
    public func setFormValue(_ field: FormField, _ value: Any) throws -> EditorState {
        let json: String
        if let value = value as? Bool {
            json = String(value)
        } else {
            json = JSON.quote(field.type == "date" ? "\(value)T00:00:00Z" : "\(value)")
        }
        // Lists and text are applied once their fonts are checked (a promise)
        return try asyncCommand("eoEngine.setFormValue(\(JSON.quote(field.id)), \(JSON.quote(field.type)), \(json))")
    }

    /// A picture field gets a picture from the images directory (see `imagesDirectory`).
    public func setFormPicture(_ field: FormField, name: String, width: Int, height: Int) throws -> EditorState {
        let picture: JSON.Object = ["name": name, "width": width, "height": height]
        return try asyncCommand("eoEngine.setFormValue(\(JSON.quote(field.id)), \(JSON.quote(field.type)), \(JSON.string(picture)))")
    }

    /// next, previous, nextRequired or clear (all fields).
    public func formAction(_ action: String) throws -> EditorState { try command("eoEngine.formAction(\(JSON.quote(action)))") }

    public func formRoles() throws -> [FormRole] { try JSON.decode([FormRole].self, execute("eoEngine.getFormRoles()")) }

    // MARK: - Comments (all editors)

    /// The author of new comments and replies.
    public func setCommentUser(id: String, name: String) {
        _ = execute("eoEngine.setCommentUser(\(JSON.quote(id)), \(JSON.quote(name)))")
    }

    public func comments() throws -> [Comment] { try JSON.decode([Comment].self, execute("eoEngine.getComments()")) }

    /// On the selection (documents: or the word at the cursor; spreadsheets: the active cell; presentations: the slide).
    public func addComment(_ text: String) throws -> EditorState { try command("eoEngine.addComment(\(JSON.quote(text)))") }

    public func replyComment(id: String, text: String) throws -> EditorState {
        try command("eoEngine.replyComment(\(JSON.quote(id)), \(JSON.quote(text)))")
    }

    public func resolveComment(id: String, solved: Bool) throws -> EditorState { try command("eoEngine.resolveComment(\(JSON.quote(id)), \(solved))") }

    public func deleteComment(id: String) throws -> EditorState { try command("eoEngine.deleteComment(\(JSON.quote(id)))") }

    /// Shows the comment: selects its text, cell or slide.
    public func gotoComment(id: String) throws -> EditorState { try command("eoEngine.gotoComment(\(JSON.quote(id)))") }

    /// How a txt or csv file was read (guessed or chosen); nil for other files.
    public var textOptions: TextOptions? { TextOptions.parse(execute("JSON.stringify(eoEngine.textOptions || null)")) }

    // MARK: - PDFs: sdkjs' PDF editor (pdf.js in editors-engine), for PDFs other than forms of the document editor

    /// The engine opened the file in sdkjs' PDF editor: the commands below apply.
    public var isPdf: Bool { execute("String(eoEngine.kind === 'pdf')") == "true" }

    public func fileOutline() throws -> [PageOutlineItem] {
        if !isPdf { return [] }
        return try JSON.decode([PageOutlineItem].self, execute("eoEngine.getFileOutline()"))
    }

    /// The page the app shows: searching starts there, text boxes go there.
    public func setCurrentPage(_ page: Int) {
        _ = execute("eoEngine.setCurrentPage(\(page))")
    }

    /// Marks up the selected text, in the color as "RRGGBB".
    public func markup(_ kind: PdfMarkupKind, color: String) throws -> EditorState {
        try command("eoEngine.markup(\(JSON.quote(kind.rawValue)), \(JSON.quote(color)))")
    }

    /// Freehand drawing (touches draw) with a pen of the color as "RRGGBB", the width and the
    /// opacity (0-1, a marker below 1), until `stopInk`.
    public func startInk(color: String, widthMm: Double, opacity: Double = 1) throws -> EditorState {
        try command("eoEngine.startInk(\(JSON.quote(color)), \(widthMm), \(opacity))")
    }

    public func stopInk() throws -> EditorState { try command("eoEngine.stopInk()") }

    /// A text box (free text annotation) centered on (`xMm`, `yMm`) of `page`, with the cursor in it.
    public func addFreeText(page: Int, xMm: Double, yMm: Double) throws -> EditorState { try command("eoEngine.addFreeText(\(page), \(xMm), \(yMm))") }

    /// Whether the text of `page` can be made editable (`editPage`): not if it is already, or the page was added.
    public func canEditPage(_ page: Int) -> Bool { execute("String(eoEngine.canEditPage(\(page)))") == "true" }

    /// Makes the text, shapes and pictures of `page` editable, as text boxes, shapes and pictures
    /// (the web PDF editor's "Edit text"), in one undo step. Their text is formatted as in
    /// presentations (`PdfState.textBox`).
    public func editPage(_ page: Int) throws -> EditorState { try command("eoEngine.editPage(\(page))") }

    /// While co-editing, `editPage` waits for the page's pictures to be uploaded: their names in
    /// `imagesDirectory` (empty if none wait). `finishImageUploads` goes on with the names the
    /// Document Server gave them, in the same order.
    public func imageUploads() -> [String] { JSON.strings(execute("eoEngine.imageUploads()")) }

    public func finishImageUploads(_ names: [String]) throws -> EditorState {
        try command("eoEngine.finishImageUploads(\(JSON.quote(JSON.string(names))))")
    }

    /// Removes the selected annotations, pictures and shapes.
    public func deleteSelection() throws -> EditorState { try command("eoEngine.deleteSelection()") }

    /// Puts a picture of the images directory (`name`, `width` x `height` pixels) on `page`, at
    /// (`xMm`, `yMm`) with the size `widthMm` x `heightMm`: a drawn signature. It is selected.
    public func placeImage(
        _ name: String, width: Int, height: Int, page: Int, xMm: Double, yMm: Double, widthMm: Double, heightMm: Double
    ) throws -> EditorState {
        try command("eoEngine.placeImage(\(JSON.quote(name)), \(width), \(height), \(page), \(xMm), \(yMm), \(widthMm), \(heightMm))")
    }

    // MARK: - PDFs: sdkjs' API directly, until pdf.js has these commands (move them there)

    /// Fields are filled, not designed: sdkjs' PDF editor edits the fields themselves (and draws
    /// their names) while it can edit (`canEdit`). Annotations can still be added.
    public func setPdfFormFilling() throws -> EditorState {
        try command("Asc.editor.asc_setRestriction(Asc.c_oAscRestrictionType.OnlyForms); Asc.editor.DocumentRenderer.onUpdatePages()")
    }

    /// The combo box being filled (its options to choose from), nil if none is.
    public func pdfChoiceField() -> PdfChoiceField? {
        try? JSON.decode(PdfChoiceField.self, execute("""
            (function () {
                var field = Asc.editor.getPDFDoc().activeForm;
                if (!field || field.GetType() !== AscPDF.FIELD_TYPES.combobox || field.IsReadOnly()) return "null";
                var rect = field.GetRect(), mm = 25.4 / 72;
                return JSON.stringify({ "id": String(field.GetId()), "page": field.GetPage(), "options": field.GetOptions().map(function (option) {
                    return Array.isArray(option) ? String(option[0]) : String(option);
                }), "rect": [rect[0] * mm, rect[1] * mm, rect[2] * mm, rect[3] * mm] });
            })()
            """))
    }

    /// Chooses the option at `index` in the combo box being filled.
    public func selectPdfChoice(_ index: Int) throws -> EditorState {
        try command("Asc.editor.asc_SelectPDFFormListItem(\"\(index)\"); Asc.editor.DocumentRenderer.onUpdatePages()")
    }

    /// Inserts a blank page at `index` (its size the one before's).
    public func insertPdfPage(at index: Int) throws -> EditorState { try command("Asc.editor.asc_AddPage(\(index))") }

    public func deletePdfPage(_ index: Int) throws -> EditorState { try command("Asc.editor.asc_RemovePage([\(index)])") }

    // MARK: - Charts (all editors)

    /// A chart of the type (Asc.c_oAscChartTypeSettings): with sample data, or in spreadsheets from the selected cells.
    public func insertChart(_ type: Int) throws -> EditorState { try command("eoEngine.insertChart(\(type))") }

    public func setChartType(_ type: Int) throws -> EditorState { try command("eoEngine.setChartType(\(type))") }

    /// SmartArt of the type (Asc.c_oAscSmartArtTypes) from the definition `fileName` (without .bin)
    /// the engine has in sdkjs/common/SmartArts/SmartArtData.
    public func insertSmartArt(_ type: Int, fileName: String) throws -> EditorState {
        try asyncCommand("eoEngine.insertSmartArt(\(type), \(JSON.quote(fileName)))")
    }

    /// The selected chart's title, legend position (Asc.c_oAscChartLegendShowSettings), value labels and gridlines.
    public func setChartElements(title: Bool, legend: Int, labels: Bool, gridlines: Bool) throws -> EditorState {
        try command("eoEngine.setChartElements(\(title), \(legend), \(labels), \(gridlines))")
    }

    /// The texts of the selected chart's title and its axes' titles; "" removes one.
    public func setChartTitles(title: String, horizontal: String, vertical: String) throws -> EditorState {
        try command("eoEngine.setChartTitles(\(JSON.quote(title)), \(JSON.quote(horizontal)), \(JSON.quote(vertical)))")
    }

    /// Spreadsheets: the cells the selected chart shows ("Sheet1!$A$1:$C$5"). `onError` gets the
    /// error (Asc.c_oAscError.ID: an invalid range, too much data) if it isn't taken, on the
    /// engine's thread.
    public func setChartRange(_ range: String, onError: (Int) -> Void) throws -> EditorState {
        let error = Int(execute("try { String(eoEngine.setChartRange(\(JSON.quote(range)))); } catch (e) { eoEngine.reportError(e); '0'; }")) ?? 0
        if error != 0 { onError(error) }
        return try state()
    }

    /// Spreadsheets: the selected chart's series from rows instead of columns, or the other way round.
    public func switchChartRowCol() throws -> EditorState { try command("eoEngine.switchChartRowCol()") }

    /// Spreadsheets: choosing the selected chart's cells on the sheet. `startChartRange` remembers the
    /// chart while cells are selected; `endChartRange` selects it again and, with `apply`, gives it
    /// the selected cells (see `setChartRange`).
    public func startChartRange() throws -> EditorState { try command("eoEngine.startChartRange()") }

    public func endChartRange(apply: Bool, onError: (Int) -> Void) throws -> EditorState {
        let error = Int(execute("try { String(eoEngine.endChartRange(\(apply))); } catch (e) { eoEngine.reportError(e); '0'; }")) ?? 0
        if error != 0 { onError(error) }
        return try state()
    }

    /// The selected chart's style, 1 to `ChartState.styles`.
    public func setChartStyle(_ style: Int) throws -> EditorState { try command("eoEngine.setChartStyle(\(style))") }

    /// Settings of the selected chart's layout to change: names and values as in `ChartLayout`.
    public func setChartLayout(_ values: [String: Int]) throws -> EditorState { try command("eoEngine.setChartLayout(\(JSON.string(values)))") }

    /// Settings of the selected chart's value or category axis (`value`) to change: names and
    /// values as in `ChartAxis`, nil for automatic minimum and maximum.
    public func setChartAxis(value: Bool, _ values: [String: Any?]) throws -> EditorState {
        try command("eoEngine.setChartAxis(\(JSON.quote(value ? "value" : "category")), \(JSON.string(values)))")
    }

    /// Pictures of choices: `kind` chartStyles (the selected chart's type in its styles),
    /// tableStyles, layouts (presentations). The native binding draws those listed last.
    public func previews(_ kind: String) throws -> [Preview] { try JSON.decode([Preview].self, execute("eoEngine.previews(\(JSON.quote(kind)))")) }

    /// The fill and outline of the selected picture, shape or chart, or nil.
    public func drawingColors() throws -> DrawingColors? {
        let json = execute("eoEngine.drawingColors()")
        if json == "null" { return nil }
        return try JSON.decode(DrawingColors.self, json)
    }

    /// The selected chart's data (documents and presentations), or nil.
    public func chartData() throws -> ChartData? {
        let json = execute("eoEngine.getChartData()")
        if json == "null" { return nil }
        return try JSON.decode(ChartData.self, json)
    }

    public func setChartData(_ data: ChartData) throws -> EditorState {
        let json: JSON.Object = [
            "series": data.series, "categories": data.categories,
            "values": data.values.map { row in row.map { $0 as Any? } }
        ]
        return try command("eoEngine.setChartData(\(JSON.string(json)))")
    }

    // MARK: - Presentations: slides (the commands act on the current slide)

    public func slides() throws -> [SlideInfo] { try JSON.decode([SlideInfo].self, execute("eoEngine.getSlides()")) }

    public func gotoSlide(_ index: Int) throws -> EditorState { try command("eoEngine.gotoSlide(\(index))") }

    public func duplicateSlide() throws -> EditorState { try command("eoEngine.duplicateSlide()") }

    /// The selected pictures and shapes, dragged off the current slide, go to `slide`, whose top
    /// is `offsetMm` below the current slide's top as the slides are laid out.
    public func moveToSlide(_ slide: Int, offsetMm: Double) throws -> EditorState { try command("eoEngine.moveToSlide(\(slide), \(offsetMm))") }

    /// Moves the current slide to `position`.
    public func moveSlide(_ position: Int) throws -> EditorState { try command("eoEngine.moveSlide(\(position))") }

    /// Hidden slides are left out of slideshows.
    public func hideSlide(_ hide: Bool) throws -> EditorState { try command("eoEngine.hideSlide(\(hide))") }

    public func layouts() throws -> [SlideLayout] { try JSON.decode([SlideLayout].self, execute("eoEngine.getLayouts()")) }

    /// A slide with the layout after the current one.
    public func addSlide(layoutIndex: Int) throws -> EditorState { try command("eoEngine.addSlideWithLayout(\(layoutIndex))") }

    public func setLayout(_ layoutIndex: Int) throws -> EditorState { try command("eoEngine.setLayout(\(layoutIndex))") }

    /// The design of all slides (`previews` "themes" after the binding's prepareThemes).
    public func setTheme(_ index: Int) throws -> EditorState { try command("eoEngine.setTheme(\(index))") }

    /// The current slide's background color, "RRGGBB" or a theme color (see `ThemeColors`).
    public func setSlideBackground(_ hex: String) throws -> EditorState { try command("eoEngine.setSlideBackground(\(JSON.quote(hex)))") }

    /// The current slide's background color "RRGGBB", or nil for other backgrounds (pictures, from its layout).
    public func slideBackground() -> String? { JSON.stringValue(execute("eoEngine.getSlideBackground()")) }

    /// Replaces the speaker notes of the current slide (lines separated by \n).
    public func setNotes(_ text: String) throws -> EditorState { try command("eoEngine.setNotes(\(JSON.quote(text)))") }

    /// The transition of the current slide, or of all slides (`all`); see `SlideTransition`.
    public func setTransition(type: Int, option: Int, durationMs: Int, all: Bool) throws -> EditorState {
        try command("eoEngine.setTransition(\(type), \(option), \(durationMs), \(all))")
    }

    /// How the current slide (or `all`) goes on in a slideshow: on a tap, and after `afterMs` if `after`.
    public func setSlideAdvance(onClick: Bool, after: Bool, afterMs: Int, all: Bool) throws -> EditorState {
        try command("eoEngine.setSlideAdvance(\(onClick), \(after), \(afterMs), \(all))")
    }

    // MARK: - Document structure (documents)

    /// A table of `styleId` (see `previews` "tableStyles"), or the document's default style.
    public func insertTable(cols: Int, rows: Int, styleId: String? = nil) throws -> EditorState {
        try command("eoEngine.insertTable(\(cols), \(rows), \(styleId.map(JSON.quote) ?? "null"))")
    }

    /// The style of the table at the cursor (see `previews` "tableStyles").
    public func setTableStyle(_ styleId: String) throws -> EditorState { try command("eoEngine.setTableStyle(\(JSON.quote(styleId)))") }

    /// On the table at the cursor: rowAbove, rowBelow, columnLeft, columnRight, deleteRow, deleteColumn, deleteTable, merge, split, select.
    public func tableAction(_ action: String) throws -> EditorState { try command("eoEngine.tableAction(\(JSON.quote(action)))") }

    /// page, column, line, sectionNextPage or sectionContinuous.
    public func insertBreak(_ kind: String) throws -> EditorState { try command("eoEngine.insertBreak(\(JSON.quote(kind)))") }

    /// Edits the header (or footer) of `page`.
    public func editHeaderFooter(page: Int, footer: Bool) throws -> EditorState { try command("eoEngine.editHeaderFooter(\(page), \(footer))") }

    /// Back to the text from a header or footer.
    public func endHeaderFooter() throws -> EditorState { try command("eoEngine.endHeaderFooter()") }

    /// While editing a header or footer: differentFirst or differentOddEven.
    public func setHeaderFooterOption(_ option: String, value: Bool) throws -> EditorState {
        try command("eoEngine.setHeaderFooterOption(\(JSON.quote(option)), \(value))")
    }

    /// A page number in the header (`where` 1), footer (2) or at the cursor (-1); `align` 0 right, 1 left, 2 center.
    public func insertPageNumber(where: Int, align: Int) throws -> EditorState { try command("eoEngine.insertPageNumber(\(`where`), \(align))") }

    public func pageSetup() throws -> PageSetup { try JSON.decode(PageSetup.self, execute("eoEngine.getPageSetup()")) }

    /// Changes the given parts: the size as portrait (width < height), orientation, margins (all four: left, top, right, bottom) and columns.
    public func setPageSetup(
        width: Double? = nil, height: Double? = nil, landscape: Bool? = nil, margins: [Double]? = nil, columns: Int? = nil
    ) throws -> EditorState {
        var setup = JSON.Object()
        if let width, let height { setup.put("width", width); setup.put("height", height) }
        if let landscape { setup.put("landscape", landscape) }
        if let margins { setup.put("left", margins[0]); setup.put("top", margins[1]); setup.put("right", margins[2]); setup.put("bottom", margins[3]) }
        if let columns { setup.put("columns", columns) }
        return try command("eoEngine.setPageSetup(\(JSON.string(setup)))")
    }

    /// A footnote (or endnote) at the cursor; editing goes on in it.
    public func addNote(endnote: Bool) throws -> EditorState { try command(endnote ? "eoEngine.addEndnote()" : "eoEngine.addFootnote()") }

    /// Documents: mobile view (`on`), the text laid out on pages of `widthMm` by `heightMm` (the
    /// screen's), its letters scaled by `scale`, without headers and footers; or the document's
    /// pages. PDFs and printing always have the document's pages. The text at `page`, `xMm`,
    /// `yMm` (before) is where `EditorState.navigate` says afterwards.
    public func setMobileView(
        _ on: Bool, widthMm: Double = 0.0, heightMm: Double = 0.0, scale: Double = 1.0, page: Int = -1, xMm: Double = 0.0, yMm: Double = 0.0
    ) throws -> EditorState {
        try command("eoEngine.setMobileView(\(on), \(widthMm), \(heightMm), \(scale), \(page), \(xMm), \(yMm))")
    }

    /// Text documents: footnotes' or (`endnote`) endnotes' settings.
    public func noteSettings(endnote: Bool) throws -> NoteSettings { try JSON.decode(NoteSettings.self, execute("eoEngine.getNoteSettings(\(endnote))")) }

    /// Sets footnotes' or (`endnote`) endnotes' settings, for the whole document.
    public func setNoteSettings(endnote: Bool, _ settings: NoteSettings) throws -> EditorState {
        let json: JSON.Object = [
            "pos": settings.position.rawValue, "format": settings.format.rawValue,
            "start": settings.start, "restart": settings.restart.rawValue
        ]
        return try command("eoEngine.setNoteSettings(\(endnote), \(JSON.string(json)))")
    }

    /// Converts all footnotes, all endnotes, or both.
    public func convertNotes(_ conversion: NoteConversion) throws -> EditorState { try command("eoEngine.convertNotes(\"\(conversion.rawValue)\")") }

    /// Removes all footnotes, all endnotes, or both.
    public func removeNotes(footnotes: Bool, endnotes: Bool) throws -> EditorState { try command("eoEngine.removeNotes(\(footnotes), \(endnotes))") }

    /// Back to the text from a footnote or endnote.
    public func endNoteEditing() throws -> EditorState { try command("eoEngine.endNoteEditing()") }

    public func addTableOfContents() throws -> EditorState { try command("eoEngine.addTableOfContents()") }

    public func updateTableOfContents() throws -> EditorState { try command("eoEngine.updateTableOfContents()") }

    public func outline() throws -> [OutlineItem] { try JSON.decode([OutlineItem].self, execute("eoEngine.getOutline()")) }

    /// Moves the cursor to the heading (its `OutlineItem.index`).
    public func gotoOutline(_ index: Int) throws -> EditorState { try command("eoEngine.gotoOutline(\(index))") }

    public func statistics() throws -> Statistics { try JSON.decode(Statistics.self, execute("eoEngine.getStatistics()")) }

    /// The theme's color schemes (built-in and the document's) and the current one.
    public func colorSchemes() throws -> ColorSchemes { try JSON.decode(ColorSchemes.self, execute("eoEngine.getColorSchemes()")) }

    public func setColorScheme(_ index: Int) throws -> EditorState { try command("eoEngine.setColorScheme(\(index))") }

    /// The colors to choose from: the theme's (with the current color scheme) and the standard ones.
    public func themeColors() throws -> ThemeColors { try ThemeColors.parse(execute("eoEngine.getThemeColors()")) }

    /// Presentations: the slides' size.
    public func slideSize() throws -> PageSize { try JSON.decode(PageSize.self, execute("eoEngine.getSlideSize()")) }

    /// Presentations: 16:9 (`wide`) or 4:3 slides.
    public func setSlideSize(wide: Bool) throws -> EditorState { try command("eoEngine.setSlideSize(\(wide))") }

    /// Spreadsheets: the active sheet's gridlines and its pages' orientation and size.
    public func sheetSetup() throws -> SheetSetup { try JSON.decode(SheetSetup.self, execute("eoEngine.getSheetSetup()")) }

    public func setGridlines(_ show: Bool) throws -> EditorState { try command("eoEngine.setGridlines(\(show))") }

    /// Spreadsheets: the active sheet's pages' orientation, or size (as portrait, mm).
    public func setSheetPage(landscape: Bool? = nil, width: Double? = nil, height: Double? = nil) throws -> EditorState {
        var setup = JSON.Object()
        if let landscape { setup.put("landscape", landscape) }
        if let width, let height { setup.put("width", width); setup.put("height", height) }
        return try command("eoEngine.setSheetPage(\(JSON.string(setup)))")
    }

    public func setTrackChanges(_ value: Bool) throws -> EditorState { try command("eoEngine.setTrackChanges(\(value))") }

    /// next, previous, accept, reject (the change at the cursor, then the next one), acceptAll, rejectAll.
    public func reviewAction(_ action: String) throws -> EditorState { try command("eoEngine.reviewAction(\(JSON.quote(action)))") }

    /// How tracked changes are shown: 0 marked up, 1 final, 2 original.
    public func setReviewMode(_ mode: Int) throws -> EditorState { try command("eoEngine.setReviewMode(\(mode))") }

    /// Follows the link at the cursor (the state's link): places in the document are shown
    /// here; a web address comes back as the state's openUrl.
    public func followLink() throws -> EditorState { try command("eoEngine.followLink()") }

    public func undo() throws -> EditorState { try command("eoEngine.undo()") }

    public func redo() throws -> EditorState { try command("eoEngine.redo()") }

    // One command, so that the state reports the change of the entered cell too
    private func enterScript(_ text: String?) -> String {
        guard let text else { return "" }
        return text.isEmpty ? "eoEngine.clearCells(); " : "eoEngine.setCellText(\(JSON.quote(text))); "
    }

    public func textBlocks(page: Int) throws -> [TextBlock] {
        let json = execute("eoEngine.textBlocks(\(page))")
        return try JSON.decode([TextBlock].self, json.isEmpty ? "[]" : json)
    }

    // MARK: - System text input (UITextInput): offsets are UTF-16 units in `textContext().text`

    /// The paragraph at the cursor (documents, text in presentations' shapes), nil without a text
    /// cursor and in PDFs. Not called where it is missing: a script that throws breaks the engine's
    /// later scripts (JavaScriptCore).
    public func textContext() throws -> TextContext? {
        let json = execute("eoEngine.getTextContext ? eoEngine.getTextContext() : 'null'")
        return json == "null" ? nil : try JSON.decode(TextContext.self, json)
    }

    /// The cursor line before the character at `offset`, as `EditorState.cursor`.
    public func caretRect(at offset: Int) throws -> Cursor? {
        let json = execute("eoEngine.getCaretRect(\(offset))")
        return json == "null" ? nil : try JSON.decode(Cursor.self, json)
    }

    /// The areas of the text from `start` to `end`, as `EditorState.selection`; it isn't selected.
    public func selectionRects(start: Int, end: Int) throws -> [SelectionArea] {
        try JSON.decode([SelectionArea].self, execute("eoEngine.getSelectionRects(\(start), \(end))"))
    }

    /// Places the cursor (`start` == `end`) or selects the text from `start` to `end`.
    public func setTextSelection(start: Int, end: Int) throws -> EditorState {
        try command("eoEngine.setTextSelection(\(start), \(end))")
    }

    /// Replaces the text from `start` to `end` as typing over it does (autocorrection).
    public func replaceText(start: Int, end: Int, with text: String) throws -> EditorState {
        try command("eoEngine.replaceText(\(start), \(end), \(JSON.quote(text)))")
    }

    // MARK: - Co-editing through a Document Server (see CoEditingSession)

    /// Joins the session of an editor configuration (JSON: document, editorConfig, token, ...).
    public func coOpen(_ config: String) throws -> EditorState { try command("eoEngine.coOpen(\(JSON.quote(config)))") }

    /// What sdkjs sends: [{type: "connect", options} | {type: "emit", name, data} | {type: "disconnect"} |
    /// {type: "auth", auth: {token, session}} | {type: "reconnection", name, value} | {type: "fetch", url, name}].
    public func coTakeOutbox() -> String {
        let outbox = execute("eoEngine.coTakeOutbox()")
        return outbox.isEmpty ? "[]" : outbox
    }

    /// An event of the socket (connect, message, disconnect, connect_error), its arguments as a JSON array.
    public func coReceive(_ name: String, args: String) throws -> EditorState {
        try command("eoEngine.coReceive(\(JSON.quote(name)), \(JSON.quote(args)))")
    }

    /// A file the server converted, downloaded for its URL (the document's Editor.bin).
    public func coSetFile(url: String, path: String) {
        _ = execute("eoEngine.coSetFile(\(JSON.quote(url)), \(JSON.quote(path)))")
    }

    /// sdkjs' timers while co-editing: layout, sending changes, applying the others'.
    public func coTick(_ budgetMs: Int) throws -> EditorState { try command("eoEngine.tick(\(budgetMs)); eoEngine.coTick()") }

    /// Before leaving the session: sends the changes not sent yet (they go out with the outbox,
    /// see `coTakeOutbox`). True while some still wait for the server's answer.
    public func coFlush() -> Bool { execute("String(eoEngine.coFlush())") == "true" }

    /// A picture of the document (a fetch of `coTakeOutbox`) was downloaded into `imagesDirectory`.
    public func coImageLoaded(_ name: String) throws -> EditorState { try command("eoEngine.coImageLoaded(\(JSON.quote(name)))") }

    /// Where to upload a picture to insert: the document's id on the server and the session's token.
    public func coUploadInfo() throws -> (documentId: String, token: String) {
        let json = try JSON.decode([String: String?].self, execute("eoEngine.coUploadInfo()"))
        return ((json["documentId"] ?? nil) ?? "", (json["token"] ?? nil) ?? "")
    }

    /// Names and URLs of uploaded pictures, as the server answers an upload ({"media/name.png": url}).
    public func coAddUrls(_ urls: String) {
        _ = execute("eoEngine.coAddUrls(\(JSON.quote(urls)))")
    }

    /// Whether the engine started again on the server's version of the document since the last
    /// call: pages, languages and translations are to be set again.
    public func coTakeReloaded() -> Bool { execute("String(eoEngine.coTakeReloaded())") == "true" }

    /// Texts sdkjs puts into documents (table of contents, headers, ...), by their English text.
    public func setTranslations(_ translations: [String: String]) {
        _ = execute("eoEngine.setTranslations(\(JSON.string(translations)))")
    }

    // MARK: - Spell checking (documents and presentations)

    /// The languages (LCIDs) there are dictionaries for; checking starts again with them.
    public func setSpellLanguages(_ languages: [Int]) throws -> EditorState {
        try command("eoEngine.setSpellLanguages(\(JSON.string(languages)))")
    }

    /// Answers sdkjs' spelling requests with `checker`, for at most `budgetMs` while more come
    /// (sdkjs checks a few paragraphs at a time). `SpellingState.pending` of the state tells
    /// whether to call this again.
    public func checkSpelling(_ checker: SpellChecker, budgetMs: Int) throws -> EditorState {
        let clock = ContinuousClock()
        let end = clock.now + .milliseconds(budgetMs)
        repeat {
            let requests = execute("eoEngine.takeSpellRequests()")
            if requests.isEmpty || requests == "[]" { break }
            let results = checker.answer(requests)
            _ = execute("try { eoEngine.spellResults(\(JSON.quote(results))); } catch (e) { eoEngine.reportError(e); }")
        } while clock.now < end
        return try state()
    }

    /// Spell checking on or off (the red underlines).
    public func setSpellCheck(_ on: Bool) throws -> EditorState { try command("eoEngine.setSpellCheck(\(on))") }

    /// Replaces the misspelled word at the cursor (`SpellingState.word`) with `variant`.
    public func replaceMisspelled(_ variant: String) throws -> EditorState { try command("eoEngine.replaceMisspelled(\(JSON.quote(variant)))") }

    /// The misspelled word at the cursor isn't marked any more: here, or `all` in the document.
    public func ignoreMisspelled(all: Bool) throws -> EditorState { try command("eoEngine.ignoreMisspelled(\(all))") }

    // Commands sdkjs finishes in a promise (lists, styles, loading fonts): the state is read
    // in a second script, after the JavaScript engine has run the promise
    private func asyncCommand(_ script: String) throws -> EditorState {
        _ = execute("try { \(script); } catch (e) { eoEngine.reportError(e); }")
        return try state()
    }

    private func command(_ script: String) throws -> EditorState {
        try EditorState.parse(execute("try { \(script); } catch (e) { eoEngine.reportError(e); } eoEngine.getState()"))
    }
}

/// Answers sdkjs' spelling requests (see `EditorSession.checkSpelling`).
public protocol SpellChecker {
    /// The requests ([{type, usrWords, usrLang, ...}]) with usrCorrect or usrSuggest added, as JSON.
    func answer(_ requests: String) -> String
}

/// Copied content: `internal` is empty when the selection can't be copied in sdkjs' format.
public struct ClipboardContent: Equatable, Decodable {
    public var text: String, `internal`: String
}

/// Formats documents can be saved in, by extension; others (doc, ...) can only be opened.
public let writableFormats: Set<String> = [
    "docx", "docm", "dotx", "dotm", "docxf", "oform", "odt", "ott", "rtf", "txt", "html", "epub", "fb2",
    "pptx", "pptm", "ppsx", "ppsm", "potx", "potm", "odp", "otp",
    "xlsx", "xlsm", "xltx", "xltm", "ods", "ots", "csv",
    "pdf"
]

/// Z-order changes, with sdkjs' values (c_oAscDrawingLayerType).
public enum DrawingOrder: Int { case toFront = 0, forward = 1, toBack = 2, backward = 3 }

/// The direction of a shape's text (AscFormat.nVertTT*).
public enum ShapeTextDirection: Int { case horizontal = 1, rotatedDown = 3, rotatedUp = 4 }

/// `EditorSession.setTextAngle`'s angle for letters stacked from top to bottom.
public let verticalTextAngle = 255

public enum TouchAction: Int { case down = 0, move = 1, up = 2 }
