# editors-ios

Native document, spreadsheet, presentation and PDF editors for the Euro-Office iOS app (in progress).

The editors share their engine with the Android app: [editors-engine](https://github.com/Euro-Office/editors-engine) runs current sdkjs in core's doctrenderer and draws pages with core's graphics engine. This repository will hold what is iOS's own:

- the engine's Objective-C++ binding, which adds its sources to editors-engine's `eoengine` CMake target, as editors-android's JNI binding does;
- the editor UI (Swift);
- iOS resources and translations.

Both are submodules of [MobileEditors](https://github.com/Euro-Office/MobileEditors), which pins editors-engine, core and sdkjs.

## Engine

`Engine/` holds the engine's Objective-C++ binding (`EOEngine.h`, usable from Swift) and the Swift package `EditorsEngine`, which connects `EditorSession` to it. `Engine/build.sh` builds editors-engine with the binding into `Engine/build/EOEngine.xcframework`, one slice per platform whose core libraries are given:

```sh
EDITORS_ENGINE_DIR=../editors-engine CORE_SOURCE_DIR=../core CORE_LIBS_MAC=<core for macOS> Engine/build.sh
cd Engine && EO_RUNTIME_DIR=<runtime> swift test
```

The runtime directory holds core's libraries, x2t, `DoctRenderer.config`, sdkjs and the fonts. On macOS the framework finds core's libraries at `CORE_LIBS_MAC` (its rpath); an app embeds them instead.

`EditorsUI` (iOS) is the editor's UI: `EditorViewController(document:)`, a `UIDocumentViewController`, shows a `UIDocument` of the app, its pages in a `UIScrollView`, each a base image rendered whole at the screen's resolution (the visible pages at once, 2 ahead and 1 behind while the engine is idle) with `CATiledLayer` tiles over it only where zooming in needs more detail (512 px tiles, up to 4x zoom); after an edit only the engine's `dirtyPages` are drawn again, the old base image and tiles stay until the new ones are there. Edit edits text in documents and presentations: a tap places the cursor, a double tap selects a word, a long press shows the loupe, the selection has the system's handles (`UITextInteraction`); the keyboard goes through `UITextInput` with the paragraph at the cursor as its text (the engine's `getTextContext`, so it corrects, capitalizes and predicts; marked text as the engine's composing text), keys through `UIKeyCommand`, cut/copy/paste through `UIEditMenuInteraction` and the pasteboard (plain text and sdkjs' own format), undo through the responder's `UndoManager` (the engine's history). The app saves: `onChange`, `save(to:)`, `onClose` and `close()` fit `UIDocument`.

The bar is Pages': back (`onClose`), undo and redo while editing, the document's title with its menu (hidden while editing on iPhone, its menu is then a button next to undo, `editor.titleMenu`, without the system's items; the system's share and rename; Duplicate, a copy next to the document; Move, the document picker; Export in the formats the engine writes; Print, a PDF the engine writes, also Command-P), while editing "+" (insert) and the paintbrush (format), Edit or Read-Only, and the tools in `centerItemGroups`. On iPhone redo and the tools are in the title's menu: with an overflow menu the bar has no room for all, and the system hides whole groups (back and undo, or Done). The bar is laid out again when the width's size class changes. Setting another `document` closes the engine's one and opens it; from iOS 18 the app keeps one editor as the window's root and its `launchOptions` show while no document is open. The controls' accessibility identifiers are `editor.back`, `editor.undo`, `editor.redo`, `editor.find`, `editor.insert`, `editor.format`, `editor.edit`, `editor.done` and `editor.readOnly`.

Find and replace use the system's find bar (`UIFindInteraction`: the magnifying glass, Command-F and Command-G, the Edit menu); the engine searches and selects the current match, replacing works while editing. Spelling is checked while editing documents and presentations: `UITextChecker` answers the engine's spelling requests on the engine's thread, 30 ms at a time (`WordSpellChecker` in EditorsKit gives sdkjs' languages, LCIDs, the system's spelling languages; there are no dictionaries to download), and the engine underlines the misspelled words. A tap on one shows its suggestions, Learn Spelling and Ignore Spelling in the edit menu.

Formatting while editing, as in Pages: the paintbrush opens the format inspector (SwiftUI, `FormatInspector.swift`), a sheet with detents in compact widths and a sidebar at the trailing edge in regular ones. Its tabs follow `EditorState.selectionKind`: text (paragraph style, font, size, bold, italic, underline, strikethrough, color, highlight) and paragraph (alignment, lists, indent, line and paragraph spacing), and first the table's (style, rows, columns, merge, split, delete; the cells' fill and borders are shown only, the engine has no commands to set them), the shape's (fill, border, order, delete), the chart's (type) or, alone, the picture's when the selection is in one, by the kind the engine gives the selected drawings (`DrawingFrame.kind`); tables on slides get the table's tab too. The "+" inserts a table, a shape, a picture from Photos (PHPicker, as JPEG or PNG into the engine's images directory) or a chart (`InsertView.swift`).

Presentations are edited as in Keynote (`SlidesController.swift`): the canvas shows the current slide alone, in the middle of the space left, and the slide navigator its thumbnails, a sidebar at the leading edge in regular widths and a strip at the bottom in compact ones (`slides.navigator`, `slides.thumbnail.<index>` with "Skipped" as value for skipped slides). A tap goes to a slide; while editing, "+" (`slides.add`) adds one with a layout of the current master, a long press shows a slide's menu (Duplicate, Skip Slide, Delete) or drags it to another place. The format inspector's Slide tab (first while nothing is selected, `SlideInspector.swift`) has the layout, the theme of all slides (sdkjs' designs, which the engine converts on first use in the runtime's copy of `sdkjs/slide/themes`), skipping, the background color, the transition with its direction and duration, how the slideshow goes on (on a tap, after a time), the slides' size and the presenter notes, also in a pane under the slide (`slides.notes`, Notes Below Slide). The slide fits the space left in either orientation. Play (`slides.play`) shows the slideshow (`SlideshowViewController.swift`): full screen, iPhones turn to landscape and back to the editor's orientation after it, a tap or a swipe to the left goes on, at the left edge or to the right back, a swipe down or `slides.show.close` ends it; Core Animation's nearest transitions (push, cover, uncover, else fade), slides that go on by themselves do. The presenter view (`slides.show.presenter`) adds the time, the next slide and the notes; with an external display (the app gives the role `.windowExternalDisplayNonInteractive` to `SlideshowSceneDelegate`) the slides show there and the device shows the presenter view. Not yet: animations of objects, moving shapes to another slide by dragging them onto its thumbnail (`moveToSlide`), the current theme (the engine doesn't say which design the slides have), and formatted notes.

The main thread never waits for the engine, so the keyboard's edits change the paragraph at once and the engine's replaces it after them; the loupe, the handles and the keyboard's candidates find the paragraph's offsets by their cursor lines (the engine's `getCaretRects` for the offsets around the selection, fetched once the keyboard rests), outside the paragraph the loupe and the handles give points, where the engine places the cursor or selects (`touch`, `select`). A selected picture or shape without a cursor in its text takes no text and hides the keyboard and its suggestions and shortcuts bar: sdkjs would drop the first character and put the next ones beside it. Not yet: inline predictions (the predicted text would be the engine's composing text, drawn as typed text and in the undo history), handles that follow the finger beyond the paragraph. All engine calls run on one thread with a 16 MB stack (`EngineThread`). The app bundles the runtime as `Runtime/` (DoctRenderer.config, sdkjs, empty, fonts).

Spreadsheets, as in Numbers (`SheetEditor.swift`, `SheetViews.swift`): the canvas shows the sheet as one page at about Numbers' cell size (3.5 points per millimeter), with column and row headers at its edges, frozen rows and columns staying below and beside them (panes over the page with its base image and their own tiles), and the sheet tabs below (switch; while editing "+" adds one, the active tab's menu renames, duplicates, moves, hides, unhides and deletes). While editing, a tap selects a cell, a tap on the selection shows its menu (cut, copy, paste, delete, edit, fill), its handles or a long press and drag extend it, a tap on a header selects the column or row and a second one shows its menu (add before or after, delete, hide, unhide, fit width, freeze or unfreeze up to it); dragging a selected column's or row's edge in the header resizes it (the header and a line follow), a double tap on a selected column's edge fits it. A double tap, typing on a hardware keyboard or the edit menu edits the active cell in the formula bar above the sheet: Return and Tab enter the text and go on in the next cell, the checkmark enters it, the cross and Escape drop it; while a formula is typed a tap on cells or headers inserts their reference; f(x) lists the engine's functions. Arrows, Tab and Return move the selection, Delete clears it. Pictures, shapes and charts are selected by a tap and moved and resized by a long press and drag; a tap into a selected shape's text edits it with the keyboard (no autocorrection or marked text: the engine has no text context for sheets). The inspector has a Cell tab (data format, decimals, fill, borders, merge) and in the Text tab the cells' alignment and wrapping; "+" inserts rows, columns, a function, shapes, pictures and charts. The controls' identifiers start with `cells.` (`cells.formula`, `cells.name`, `cells.tab.<index>`, `cells.addSheet`, `cells.columnHeaders`, ...). sdkjs' common warnings (formula errors, merged cells, tables, protected sheets) show as readable messages. Not yet: fitting a row's height (the engine has no command), selected drawings' frames in frozen panes.

PDFs (other than forms of the document editor) open in sdkjs' PDF editor and are marked up as in Preview (`PdfTools.swift`): selected text is highlighted, underlined or struck through (the markup menu, `pdf.markup`, and the edit menu), notes and text boxes are added; the pen (`pdf.ink`) draws ink annotations with the system's tool picker (`PKToolPicker`: its pens and marker with their color and width, the eraser deletes the ink it touches); Apple Pencil always draws while editing, a finger only while the pen is on (two fingers scroll then), the Pencil's double tap switches to the eraser or the previous tool. Form fields are filled, not designed: taps fill check boxes, radio buttons and list boxes, text fields take the keyboard with Previous and Next above it (Tab), combo boxes show their options. The pages' thumbnails (`pdf.thumbnails`) are a sidebar on iPad and a sheet on iPhone; their context menu inserts a blank page or deletes one. All of it is saved into the PDF by the engine. Form filling, combo boxes and pages call sdkjs' API directly (`EditorSession.setPdfFormFilling` and others) until editors-engine's pdf.js has commands for them. Not yet: shapes, rotating pages, signatures.

## Co-editing

`CoEditingSession` (EditorsKit) joins a Document Server's session as editors-android's `startCoEditing` does: sdkjs' co-authoring client in the engine talks through `SocketIOClient`, a socket.io v4 client on `URLSessionWebSocketTask` (websocket transport only, no dependency). The server's events go to the engine in their order (`coReceive`), sdkjs' timers run every 100 ms (`coTick`) and what sdkjs sends goes out after each command (`coTakeOutbox`). The Document Server saves the document into the integration, so the editor saves nothing.

```swift
let coEditing = CoEditingSession(config: json, session: session, engine: EngineThread.shared.async,
                                 directory: caches) { state, reloaded in /* on the engine's thread */ }
coEditing?.start()
coEditing?.sendOutbox()   // optional, on the engine's thread after the editor's own commands
await coEditing?.leave()  // sends the changes not sent yet (5 s at most), then closes
```

The connection, participants and others' cursors are in `EditorState.coEditing`; `reloaded` means the engine started again on the server's version (read the pages and set translations and languages again).

The protocol, as sdkjs and the Document Server use it:
- socket: `<documentServerUrl>/doc/<document.key>/c/?<sdkjs' query>&EIO=4&transport=websocket`; the socket.io connect packet carries sdkjs' `{token, session}` (the configuration's JWT, later the session's token), at each reconnection too
- events: `message` both ways, nothing else; no acks, no binary
- the server's `documentOpen` message has the converted document's URL (`Editor.bin`, PDFs `origin.pdf`): it is downloaded before the message goes to the engine (`coSetFile`); pictures sdkjs asks for (`fetch`) go into the engine's images directory
- reconnecting with sdkjs' settings (15 attempts, 0.5 to 10 s); a refused connect (`44` with data, e.g. an expired token) isn't retried and sdkjs ends the session; after `reconnect_failed` sdkjs only lets one view

Not yet: uploading pictures to insert (`coUploadInfo`, `POST <documentServerUrl>/upload/<documentId>` with `Authorization: Bearer <token>`, `coAddUrls`), and EditorsUI using the session.

To try it against a real server (Nextcloud with the eurooffice app and a Document Server):
- the file id: PROPFIND `oc:fileid` of the file
- the editor configuration: `GET <nextcloud>/ocs/v2.php/apps/eurooffice/api/v1/config/<fileId>?format=json` with `OCS-APIRequest: true`, `Accept: application/json` and the user's app password (basic auth); `ocs.data` is the JSON for `CoEditingSession(config:)` (documentServerUrl, document with key and url, editorConfig, token signed with the Document Server's JWT secret)
- the engine opens a local copy of the file first (docbuilder needs a file of its type); `coOpen` then loads the session's version
- check: the participants in `EditorState.coEditing`, and edits going both ways with the web editor open on the same file. editors-engine's `tools/coedit/check.mjs` does the same with the engine on a host.

## Runtime on the device

The app bundle is read-only, so the app makes a runtime folder in its container: links to the bundle's `DoctRenderer.config`, `sdkjs` and `empty` (with a copy of `sdkjs/slide/themes`, which the engine writes the converted designs into), and the font index, which `EOEngine.generateFontIndex(fontDirectories:into:)` writes from the bundled fonts and the system's. The index holds absolute paths, so it can't be prebuilt, and it is made again when the app's location changes (each install and update). The simulator can read the Mac's files and hides such path bugs: check on a device.

## Performance

JavaScriptCore runs without JIT in apps. Measured on an iPhone 13 (iOS 27.2) with document-templates' `sample.docx` (2026-10):

| Step | Time |
|---|---|
| font index (15 MB of fonts, once) | 0.9 s |
| open: x2t, sdkjs and the document, layout | 1.2-1.7 s (x2t 0.08, sdkjs 0.8-1.2, layout 0.3-0.4) |
| tap, typing a character | 10-15 ms, 1 ms |
| tile 256x256, the whole page at 1190x1684 | 300 ms, 250-280 ms (before the fixes below) |
| save docx | 0.6-0.9 s |

The simulator is much slower and erratic (17-46 s to open): don't measure there.

Done:
- core's doctrenderer converted a metafile texture (EMF, WMF, SVG) to a PNG file on each draw, about 250 ms per tile; it converts it once now
- tiles pass their area to sdkjs (`graphics.updatedRect`), so drawings outside it are skipped
- pages: a base image per page in one render (a page costs about as much as 4 tiles, not 15), prefetched in the scroll direction when the engine is idle; tiles only when zoomed in. Renders are logged and in signposts (subsystem `eu.eurooffice.editors`, category `render`): `xcrun devicectl device process launch --console --environment-variables '{"OS_ACTIVITY_DT_MODE":"1"}'` or Instruments

Tiles took 300 ms on macOS before, 20-30 ms after (a page of 256 px tiles matches the whole page as before).

Next:
- opening: load sdkjs while the document browser shows, and have the next editor's sdkjs ready after a document opens; show a cached picture of the first page until it is laid out; check whether a smaller sdkjs bundle parses faster
- saving: only sdkjs' export has to run on the engine thread, x2t's conversion could run on another one
- launch: make the font index once per app version in the background; merge core's frameworks (mergeable libraries) for fewer to load
- memory: measure JavaScriptCore's heap and the base images (up to 22 MB each, about 8 kept) and tiles, iOS ends apps that use too much
- not V8: without JIT both engines only interpret, and V8's code cache would save at most part of sdkjs' 0.8-1.2 s
