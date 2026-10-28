// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit
import UniformTypeIdentifiers

/// Shows a document of the app, as UIDocumentViewController: the title with its menu (rename,
/// duplicate, move, export, print), undo and redo, and on iOS 18 the launch view while no document
/// is open. Edit edits documents, spreadsheets (see SheetEditor), presentations (SlidesController)
/// and PDFs (PdfTools) in formats the engine can write (`writableFormats`), others stay read-only.
/// Present it in a navigation controller.
///
/// The app saves: `onChange` tells it of changes, it writes with `save(to:)` (the document's
/// `writeContents`), and when the user leaves the document `onClose` lets it save a last time and
/// then call `close()`. Without `onClose` the editor closes the document itself. Setting another
/// `document` closes the engine's one and opens the new one.
public final class EditorViewController: UIDocumentViewController {

    /// The document changed (each edit).
    public var onChange: (() -> Void)?
    /// The user leaves the document: save if needed, then call `close()`.
    public var onClose: (() -> Void)?
    /// Opens editable documents in edit mode, as for a new document; set it before the document opens.
    public var startsEditing = false

    private var format = ""
    /// The engine writes the format: Edit, not Read-Only
    private var editable = false
    /// The formats the document can be exported in, by extension
    private var exportFormats: [String] = []
    private var hiddenTitle: String?
    private var engineDocument = EODocument()
    private var session: EditorSession
    private var tempDirectory = URL.temporaryDirectory
    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private var canvas: PageCanvasView?
    private var sheetEditor: SheetEditor?
    private var slides: SlidesController?
    private var pdfTools: PdfTools?
    private lazy var inspector = EditorInspector(editor: self)
    private lazy var backButton = UIBarButtonItem(
        title: String(localized: "Documents"), image: UIImage(systemName: "chevron.backward"),
        primaryAction: UIAction { [weak self] _ in self?.leave() })
    private lazy var undoButton = barButton("editor.undo", String(localized: "Undo"), "arrow.uturn.backward") {
        $0.canvas?.engineUndoManager.undo()
    }
    private lazy var redoButton = barButton("editor.redo", String(localized: "Redo"), "arrow.uturn.forward") {
        $0.canvas?.engineUndoManager.redo()
    }
    private lazy var findButton = barButton("editor.find", String(localized: "Find"), "magnifyingglass") {
        $0.findAndReplace(nil)
    }
    private lazy var readOnlyButton: UIBarButtonItem = {
        let item = UIBarButtonItem(title: String(localized: "Read-Only"), style: .plain, target: nil, action: nil)
        item.isEnabled = false
        item.accessibilityIdentifier = "editor.readOnly"
        return item
    }()
    /// The title's menu while the title is hidden (iPhone, editing): the system's arrow is gone with
    /// an empty title, and next to a title view it opens nothing
    private lazy var titleMenuButton: UIBarButtonItem = {
        let item = UIBarButtonItem(title: String(localized: "Document"), image: UIImage(systemName: "chevron.down.circle"),
                                   menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] in $0(self?.titleMenuElements() ?? []) }]))
        item.accessibilityIdentifier = "editor.titleMenu"
        return item
    }()

    public convenience override init(document: UIDocument? = nil) {
        // UIDocumentViewController's init(document:) calls init(nibName:bundle:)
        self.init(nibName: nil, bundle: nil)
        self.document = document
    }

    public override init(nibName: String?, bundle: Bundle?) {
        session = EditorSession(document: engineDocument)
        super.init(nibName: nibName, bundle: bundle)
        navigationItem.style = .editor
        backButton.accessibilityIdentifier = "editor.back"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { close() }

    /// Writes the document to `url` in its format. Waits for the engine: call it off the main thread.
    public func save(to url: URL) throws {
        let code = EngineThread.shared.sync { [engineDocument, format] in engineDocument.save(to: url.path, extension: format) }
        guard code == 0 else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
    }

    /// Closes the engine's document; it holds only one, so close before the next one opens.
    public func close() {
        EngineThread.shared.async { [engineDocument, tempDirectory] in
            engineDocument.close()
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGray6
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(activityIndicator)
        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (self: Self, _) in
            guard self.canvas != nil else { return }
            self.layOutBar()
            self.layOutTitle()
        }
    }

    public override func documentDidOpen() {
        super.documentDidOpen()
        reset()
        open()
    }

    public override func navigationItemDidUpdate() {
        super.navigationItemDidUpdate()
        // The system's menu is the suggested actions (rename, duplicate, move, export, print of the
        // responder chain); export in other formats is added, and on iPhone the bar's tools
        layOutTitle()
        // The launch view's back would leave without the app saving: the editor's back calls onClose
        navigationItem.backAction = nil
    }

    /// Back to the documents: the app saves and closes (`onClose`)
    private func leave() {
        if let onClose { onClose() } else { close() }
        // Presented over the browser on iOS 17, the window's root with the launch view from iOS 18
        if presentingViewController != nil { dismiss(animated: true) }
    }

    /// Drops the shown document's canvas and bar items, for the next document
    private func reset() {
        canvas?.removeFromSuperview()
        canvas = nil
        sheetEditor?.remove()
        sheetEditor = nil
        slides?.remove()
        slides = nil
        pdfTools?.remove()
        pdfTools = nil
        setEditing(false, animated: false)
        navigationItem.leadingItemGroups = []
        navigationItem.centerItemGroups = []
        navigationItem.trailingItemGroups = []
    }

    public override var document: UIDocument? {
        didSet { if document == nil { reset() } }
    }

    public override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        // Spreadsheets take the keyboard in their formula bar
        canvas?.editing = editing && sheetEditor == nil
        sheetEditor?.setEditing(editing)
        slides?.editing = editing
        pdfTools?.setEditing(editing)
        // Takes Command-F while the canvas doesn't take the keyboard
        if !editing { becomeFirstResponder() }
        undoButton.isHidden = !editing
        redoButton.isHidden = !editing
        titleMenuButton.isHidden = !editing
        editButtonItem.accessibilityIdentifier = editing ? "editor.done" : "editor.edit"
        inspector.setEditing(editing)
        layOutTitle()
    }

    /// Narrow bars have no room for the title next to insert, format and Done while editing, as in
    /// Pages: the title's menu is a button next to undo then, without the system's share, rename and move
    private func layOutTitle() {
        // The system sets the title (also on rename and move): kept while it is hidden
        if isEditing && traitCollection.horizontalSizeClass == .compact {
            if navigationItem.title != "" { hiddenTitle = navigationItem.title }
            navigationItem.title = ""
        } else if let hiddenTitle {
            navigationItem.title = hiddenTitle
            self.hiddenTitle = nil
        }
        navigationItem.titleMenuProvider = { [weak self] suggested in
            UIMenu(children: suggested + (self?.titleMenuElements() ?? []))
        }
    }

    private func open() {
        guard let fileURL = document?.fileURL else { return }
        activityIndicator.startAnimating()
        navigationItem.leadingItemGroups = [.fixedGroup(items: [backButton])]
        format = fileURL.pathExtension.lowercased()
        // The engine holds one document: the last one is closed already, unless the document was replaced
        close()
        engineDocument = EODocument()
        session = EditorSession(document: engineDocument)
        tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        EngineThread.shared.async { [weak self, engineDocument, session, tempDirectory] in
            var code: Int32 = -1
            var pageSizes: [CGSize] = []
            var state: EditorState?
            if EngineRuntime.isReady {
                NSFileCoordinator().coordinate(readingItemAt: fileURL, error: nil) { url in
                    code = engineDocument.open(path: url.path, tempDirectory: tempDirectory.path, password: "",
                                               textEncoding: -1, textDelimiter: -1, language: language)
                }
                if code == 0 {
                    pageSizes = (0..<engineDocument.pageCount).map { engineDocument.pageSize(at: $0) }
                    state = try? session.state()
                }
            }
            DispatchQueue.main.async {
                guard let self, self.engineDocument === engineDocument else { return }
                if let state, !pageSizes.isEmpty {
                    self.show(pageSizes, state)
                } else {
                    self.showError(code)
                }
            }
        }
    }

    private func show(_ pageSizes: [CGSize], _ state: EditorState) {
        activityIndicator.stopAnimating()
        let canvas = PageCanvasView(document: engineDocument, session: session, pageSizes: pageSizes)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(canvas)
        // Down to the keyboard, so that the cursor can be scrolled above it
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        // What a kind adds: the sheet's formula bar, headers and tabs, the slide navigator, the PDF's
        // tools; the navigator or the PDF's thumbnails are at the leading edge
        sheetEditor = state.sheet != nil ? SheetEditor(editor: self, canvas: canvas, model: inspector.model) : nil
        slides = state.currentPage >= 0 ? SlidesController(editor: self, canvas: canvas, model: inspector.model) : nil
        pdfTools = state.pdf != nil ? PdfTools(editor: self) : nil
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: view.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: slides?.canvasLeading ?? pdfTools?.sidebarGuide.trailingAnchor ?? view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: inspector.sidebarGuide.leadingAnchor),
            canvas.bottomAnchor.constraint(equalTo: slides?.canvasBottom ?? view.keyboardLayoutGuide.topAnchor)
        ])
        canvas.onState = { [weak self] state, edited in self?.update(state, edited: edited) }
        self.canvas = canvas
        // The bars' blur follows the canvas, which isn't the root view
        setContentScrollView(canvas)
        canvas.apply(state)
        inspector.attach(canvas)
        pdfTools?.attach(canvas)

        editable = writableFormats.contains(format)
        exportFormats = state.pdf != nil ? [] : state.sheet != nil ? ["pdf", "xlsx", "ods", "csv"]
            : UTType(filenameExtension: format)?.conforms(to: .presentation) == true ? ["pdf", "pptx", "odp"]
            : ["pdf", "docx", "odt", "rtf", "txt"]
        layOutBar()
        if editable {
            setEditing(startsEditing, animated: false)
        } else {
            becomeFirstResponder()
        }
        #if DEBUG
        if editable, sheetEditor == nil { typeForChecks() }
        findForChecks()
        #endif
    }

    /// As in Pages: back, undo and redo at the leading edge, insert, format and Edit or Read-Only at
    /// the trailing one, the tools in the middle on iPad. On iPhone redo and the tools are in the
    /// title's menu: the bar has no room for an overflow menu next to back, undo, the title's menu,
    /// insert, format and Done, and the system then hides whole groups, back and undo or Done.
    private func layOutBar() {
        let compact = traitCollection.horizontalSizeClass == .compact
        navigationItem.leadingItemGroups = [.fixedGroup(items: [backButton]), .fixedGroup(items: compact ? [undoButton, titleMenuButton] : [undoButton, redoButton])]
        navigationItem.customizationIdentifier = "eu.eurooffice.editor"
        navigationItem.centerItemGroups = compact ? [] : [findButton.creatingMovableGroup(customizationIdentifier: "find")]
            + (pdfTools.map { [$0.thumbnailsButton.creatingMovableGroup(customizationIdentifier: "pages")] } ?? [])
        // PDFs are marked up and drawn on, the other kinds get insert and format; presentations also Play
        let tools = pdfTools.map { [$0.markupButton.creatingOptionalGroup(customizationIdentifier: "markup"),
                                    $0.inkButton.creatingOptionalGroup(customizationIdentifier: "ink")] }
            ?? [inspector.insertButton.creatingOptionalGroup(customizationIdentifier: "insert"),
                inspector.formatButton.creatingOptionalGroup(customizationIdentifier: "format")]
        let play = slides.map { [$0.playButton.creatingOptionalGroup(customizationIdentifier: "play")] } ?? []
        // Done in its own group: in narrow bars the system moves the optional groups into the overflow menu before it
        navigationItem.trailingItemGroups = play + (editable
            ? tools + [.fixedGroup(items: [editButtonItem])]
            : [.fixedGroup(items: [readOnlyButton])])
    }

    // MARK: - Title menu: export, print, and on iPhone redo, find and a PDF's pages

    private func titleMenuElements() -> [UIMenuElement] {
        guard canvas != nil else { return [] }
        let compact = traitCollection.horizontalSizeClass == .compact
        let barItems = compact ? [redoButton, findButton] + (pdfTools.map { [$0.thumbnailsButton] } ?? []) : []
        let barActions = barItems.filter { !$0.isHidden }.compactMap { item in
            (item.primaryAction?.copy() as? UIAction).map {
                $0.title = item.title ?? ""
                $0.image = item.image
                $0.attributes = item.isEnabled ? [] : .disabled
                return $0
            }
        }
        let export = exportFormats.map { format in
            UIAction(title: Self.formatNames[format] ?? format.uppercased(), subtitle: ".\(format)") { [weak self] _ in
                self?.export(format)
            }
        }
        let print = UIAction(title: String(localized: "Print"), image: UIImage(systemName: "printer")) { [weak self] _ in
            self?.printContent(nil)
        }
        return [UIMenu(title: String(localized: "Export"), image: UIImage(systemName: "square.and.arrow.up"), children: export),
                UIMenu(options: .displayInline, children: [print]),
                UIMenu(options: .displayInline, children: barActions)]
    }

    private static let formatNames = [
        "pdf": String(localized: "PDF"), "docx": String(localized: "Word"), "xlsx": String(localized: "Excel"),
        "pptx": String(localized: "PowerPoint"), "odt": String(localized: "OpenDocument Text"),
        "ods": String(localized: "OpenDocument Spreadsheet"), "odp": String(localized: "OpenDocument Presentation"),
        "rtf": String(localized: "Rich Text"), "txt": String(localized: "Plain Text"), "csv": String(localized: "CSV")
    ]

    /// Shares a copy in `format`
    private func export(_ format: String) {
        exportCopy(format) { [weak self] url in
            guard let self else { return }
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = view
            share.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.safeAreaInsets.top, width: 1, height: 1)
            present(share, animated: true)
        }
    }

    /// Prints a PDF of the document (Command-P)
    public override func printContent(_ sender: Any?) {
        exportCopy("pdf") { [weak self] url in
            let printer = UIPrintInteractionController.shared
            let info = UIPrintInfo.printInfo()
            info.jobName = self?.document?.localizedName ?? url.lastPathComponent
            printer.printInfo = info
            printer.printingItem = url
            printer.present(animated: true)
        }
    }

    /// A copy next to the document, "<name> 2" (the title menu's Duplicate)
    public override func duplicate(_ sender: Any?) {
        guard let source = document?.fileURL else { return }
        let folder = source.deletingLastPathComponent(), name = source.deletingPathExtension().lastPathComponent
        let copy = (2...).lazy.map { folder.appendingPathComponent("\(name) \($0)").appendingPathExtension(source.pathExtension) }
            .first { !FileManager.default.fileExists(atPath: $0.path) }!
        EngineThread.shared.async { [engineDocument, format] in
            var code: Int32 = -1
            NSFileCoordinator().coordinate(writingItemAt: copy, error: nil) { code = engineDocument.save(to: $0.path, extension: format) }
            DispatchQueue.main.async { [weak self] in
                if code != 0 { self?.showAlert(String(localized: "Can't duplicate “\(name)”")) }
            }
        }
    }

    /// Moves the document to a folder the user chooses (the title menu's Move); UIDocument follows
    /// the coordinated move
    public override func move(_ sender: Any?) {
        guard let document else { return }
        document.save(to: document.fileURL, for: .forOverwriting) { [weak self] _ in
            let picker = UIDocumentPickerViewController(forExporting: [document.fileURL], asCopy: false)
            self?.present(picker, animated: true)
        }
    }

    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if [#selector(printContent(_:)), #selector(duplicate(_:)), #selector(move(_:))].contains(action) { return canvas != nil }
        return super.canPerformAction(action, withSender: sender)
    }

    private func showAlert(_ title: String) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    /// A copy of the document in `format`, named as it is, in the engine's temporary folder
    private func exportCopy(_ format: String, then: @escaping (URL) -> Void) {
        let name = document?.localizedName ?? "Document"
        let url = tempDirectory.appendingPathComponent("Export", isDirectory: true)
            .appendingPathComponent(name).appendingPathExtension(format)
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let item = UIBarButtonItem(customView: spinner)
        navigationItem.trailingItemGroups.append(.fixedGroup(items: [item]))
        EngineThread.shared.async { [engineDocument, format] in
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let code = engineDocument.save(to: url.path, extension: format)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                navigationItem.trailingItemGroups.removeAll { $0.barButtonItems.contains(item) }
                if code == 0 { return then(url) }
                showAlert(String(localized: "Can't export “\(name)”"))
            }
        }
    }

    // MARK: - Find (Command-F, Command-G, the Edit menu)

    public override var canBecomeFirstResponder: Bool { true }

    /// No keyboard while the controller is the first responder (not editing): the title menu brought
    /// it up. UIKit asks the responder chain, so the canvas' keyboard needs nil while editing.
    public override var inputView: UIView? { isEditing ? nil : noKeyboard }
    private let noKeyboard = UIView()

    public override func find(_ sender: Any?) { canvas?.findInteraction.presentFindNavigator(showingReplace: false) }

    public override func findAndReplace(_ sender: Any?) { canvas?.findInteraction.presentFindNavigator(showingReplace: isEditing) }

    public override func findNext(_ sender: Any?) { canvas?.findInteraction.findNext() }

    public override func findPrevious(_ sender: Any?) { canvas?.findInteraction.findPrevious() }

    private func update(_ state: EditorState, edited: Bool) {
        undoButton.isEnabled = state.toolbar.canUndo
        redoButton.isEnabled = state.toolbar.canRedo
        inspector.update(state)
        sheetEditor?.update(state, edited: edited)
        slides?.update(state)
        pdfTools?.update(state)
        if edited && state.modified { onChange?() }
    }

    private func showError(_ code: Int32) {
        activityIndicator.stopAnimating()
        let message = code == EODocumentErrorPassword
            ? String(localized: "The document is protected with a password.")
            : String(localized: "The file is damaged or in a format that can't be opened.")
        let alert = UIAlertController(title: String(localized: "Can't open “\(document?.localizedName ?? "")”"),
                                      message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in
            self?.leave()
        })
        present(alert, animated: true)
    }

    private func barButton(_ identifier: String, _ title: String, _ symbol: String,
                           _ action: @escaping (EditorViewController) -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(title: title, image: UIImage(systemName: symbol),
                                   primaryAction: UIAction { [weak self] _ in self.map(action) })
        item.accessibilityIdentifier = identifier
        return item
    }

    #if DEBUG
    /// -EOTypeText <text> types at the start of the document as the keyboard does, for checks
    /// without touches; with -EOSelectTyped YES it then selects the text and shows the edit menu.
    private func typeForChecks() {
        guard let text = UserDefaults.standard.string(forKey: "EOTypeText"), let canvas else { return }
        setEditing(true, animated: false)
        canvas.key(36, ctrl: true)
        canvas.insertText(text)
        guard UserDefaults.standard.bool(forKey: "EOSelectTyped") else { return }
        for _ in text { canvas.key(37, shift: true) }
        canvas.run({ try $0.state() }, then: { [weak canvas] _ in canvas?.showEditMenuAtSelection() })
    }

    /// -EOFind <text> opens the find bar with the text.
    private func findForChecks() {
        guard let text = UserDefaults.standard.string(forKey: "EOFind"), let canvas else { return }
        canvas.findInteraction.searchText = text
        findAndReplace(nil)
    }
    #endif
}
#endif
