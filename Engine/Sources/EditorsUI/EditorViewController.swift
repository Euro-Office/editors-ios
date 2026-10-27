// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// Shows a local document read-only. Present it in a navigation controller; it closes the
/// document when it goes away.
public final class EditorViewController: UIViewController {

    private let fileURL: URL
    private let document = EODocument()
    private let tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let activityIndicator = UIActivityIndicatorView(style: .large)

    public init(fileURL: URL) {
        self.fileURL = fileURL
        super.init(nibName: nil, bundle: nil)
        navigationItem.style = .editor
        navigationItem.title = fileURL.deletingPathExtension().lastPathComponent
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Documents"), image: UIImage(systemName: "chevron.backward"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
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

    private func open() {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        EngineThread.shared.async { [weak self, document, fileURL, tempDirectory] in
            var code: Int32 = -1
            var pageSizes: [CGSize] = []
            if EngineRuntime.isReady {
                code = document.open(path: fileURL.path, tempDirectory: tempDirectory.path, password: "",
                                     textEncoding: -1, textDelimiter: -1, language: language)
                if code == 0 { pageSizes = (0..<document.pageCount).map { document.pageSize(at: $0) } }
            }
            DispatchQueue.main.async {
                if code == 0 && !pageSizes.isEmpty {
                    self?.show(pageSizes)
                } else {
                    self?.showError(code)
                }
            }
        }
    }

    private func show(_ pageSizes: [CGSize]) {
        activityIndicator.stopAnimating()
        let canvas = PageCanvasView(document: document, pageSizes: pageSizes)
        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(canvas)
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
}
#endif
