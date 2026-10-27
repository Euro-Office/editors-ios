// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// Shows a local document; Edit edits documents and presentations in formats the engine can
/// write (`writableFormats`), others stay read-only. Present it in a navigation controller.
///
/// The app saves: `onChange` tells it of changes, it writes with `save(to:)` (as UIDocument's
/// autosave does), and when the editor is dismissed `onClose` lets it save a last time and then
/// call `close()`. Without `onClose` the editor closes the document itself.
public final class EditorViewController: UIViewController {

    /// The document changed (each edit).
    public var onChange: (() -> Void)?
    /// The editor is dismissed: save if needed, then call `close()`.
    public var onClose: (() -> Void)?
    /// Opens editable documents in edit mode, as for a new document; set it before showing the editor.
    public var startsEditing = false

    private let fileURL: URL
    private let document = EODocument()
    private let session: EditorSession
    private let tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private var canvas: PageCanvasView?
    private lazy var undoButton = UIBarButtonItem(
        title: String(localized: "Undo"), image: UIImage(systemName: "arrow.uturn.backward"),
        primaryAction: UIAction { [weak self] _ in self?.canvas?.engineUndoManager.undo() })
    private lazy var redoButton = UIBarButtonItem(
        title: String(localized: "Redo"), image: UIImage(systemName: "arrow.uturn.forward"),
        primaryAction: UIAction { [weak self] _ in self?.canvas?.engineUndoManager.redo() })
    private lazy var findButton = UIBarButtonItem(
        title: String(localized: "Find"), image: UIImage(systemName: "magnifyingglass"),
        primaryAction: UIAction { [weak self] _ in self?.findAndReplace(nil) })

    public init(fileURL: URL) {
        self.fileURL = fileURL
        session = EditorSession(document: document)
        super.init(nibName: nil, bundle: nil)
        navigationItem.style = .editor
        navigationItem.title = fileURL.deletingPathExtension().lastPathComponent
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Documents"), image: UIImage(systemName: "chevron.backward"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { close() }

    /// Writes the document to `url` in its format. Waits for the engine: call it off the main thread.
    public func save(to url: URL) throws {
        let format = fileURL.pathExtension.lowercased()
        let code = EngineThread.shared.sync { [document] in document.save(to: url.path, extension: format) }
        guard code == 0 else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
    }

    /// Closes the engine's document; it holds only one, so close before the next one opens.
    public func close() {
        EngineThread.shared.async { [document, tempDirectory] in
            document.close()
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
        activityIndicator.startAnimating()
        open()
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard navigationController?.isBeingDismissed ?? isBeingDismissed else { return }
        if let onClose { onClose() } else { close() }
    }

    public override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        canvas?.editing = editing
        // Takes Command-F while the canvas doesn't take the keyboard
        if !editing { becomeFirstResponder() }
        undoButton.isHidden = !editing
        redoButton.isHidden = !editing
    }

    private func open() {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        EngineThread.shared.async { [weak self, document, session, fileURL, tempDirectory] in
            var code: Int32 = -1
            var pageSizes: [CGSize] = []
            var state: EditorState?
            if EngineRuntime.isReady {
                NSFileCoordinator().coordinate(readingItemAt: fileURL, error: nil) { url in
                    code = document.open(path: url.path, tempDirectory: tempDirectory.path, password: "",
                                         textEncoding: -1, textDelimiter: -1, language: language)
                }
                if code == 0 {
                    pageSizes = (0..<document.pageCount).map { document.pageSize(at: $0) }
                    state = try? session.state()
                }
            }
            DispatchQueue.main.async {
                if let state, !pageSizes.isEmpty {
                    self?.show(pageSizes, state)
                } else {
                    self?.showError(code)
                }
            }
        }
    }

    private func show(_ pageSizes: [CGSize], _ state: EditorState) {
        activityIndicator.stopAnimating()
        let canvas = PageCanvasView(document: document, session: session, pageSizes: pageSizes)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(canvas)
        // Down to the keyboard, so that the cursor can be scrolled above it
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: view.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])
        canvas.onState = { [weak self] state, edited in self?.update(state, edited: edited) }
        self.canvas = canvas
        // The bars' blur follows the canvas, which isn't the root view
        setContentScrollView(canvas)
        canvas.apply(state)

        // Spreadsheets and PDFs are edited in later versions
        let editable = writableFormats.contains(fileURL.pathExtension.lowercased()) && state.sheet == nil && state.pdf == nil
        if editable {
            setEditing(startsEditing, animated: false)
            navigationItem.rightBarButtonItems = [editButtonItem, redoButton, undoButton, findButton]
        } else {
            let readOnly = UIBarButtonItem(title: String(localized: "Read-Only"), style: .plain, target: nil, action: nil)
            readOnly.isEnabled = false
            navigationItem.rightBarButtonItems = [readOnly, findButton]
            becomeFirstResponder()
        }
        #if DEBUG
        if editable { typeForChecks() }
        findForChecks()
        #endif
    }

    // MARK: - Find (Command-F, Command-G, the Edit menu)

    public override var canBecomeFirstResponder: Bool { true }

    public override func find(_ sender: Any?) { canvas?.findInteraction.presentFindNavigator(showingReplace: false) }

    public override func findAndReplace(_ sender: Any?) { canvas?.findInteraction.presentFindNavigator(showingReplace: isEditing) }

    public override func findNext(_ sender: Any?) { canvas?.findInteraction.findNext() }

    public override func findPrevious(_ sender: Any?) { canvas?.findInteraction.findPrevious() }

    private func update(_ state: EditorState, edited: Bool) {
        undoButton.isEnabled = state.toolbar.canUndo
        redoButton.isEnabled = state.toolbar.canRedo
        if edited && state.modified { onChange?() }
    }

    private func showError(_ code: Int32) {
        activityIndicator.stopAnimating()
        let message = code == EODocumentErrorPassword
            ? String(localized: "The document is protected with a password.")
            : String(localized: "The file is damaged or in a format that can't be opened.")
        let alert = UIAlertController(title: String(localized: "Can't open “\(navigationItem.title ?? "")”"),
                                      message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in
            self?.dismiss(animated: true)
        })
        present(alert, animated: true)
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
