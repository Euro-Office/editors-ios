// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import SwiftUI
import UIKit

/// The editor's format inspector (paintbrush) and insert popover ("+"): the inspector is a sheet
/// with detents in compact widths and a sidebar at the trailing edge in regular ones, as in Pages.
/// The editor's content goes up to `sidebarGuide`.
@MainActor
final class EditorInspector: NSObject, UIAdaptivePresentationControllerDelegate, UIPopoverPresentationControllerDelegate {

    static let sidebarWidth: CGFloat = 320

    let model = InspectorModel()
    /// Where the sidebar is, zero wide while it is hidden
    let sidebarGuide = UILayoutGuide()
    private unowned let editor: UIViewController
    private weak var canvas: PageCanvasView?
    private lazy var sidebarWidth = sidebarGuide.widthAnchor.constraint(equalToConstant: 0)
    private var sidebar: UIViewController?
    private weak var sheet: UIViewController?
    private var loaded = false

    private(set) lazy var formatButton: UIBarButtonItem = {
        let button = UIBarButtonItem(title: String(localized: "Format"), image: UIImage(systemName: "paintbrush"),
                                     primaryAction: UIAction { [weak self] _ in self?.toggle() })
        button.accessibilityIdentifier = "editor.format"
        return button
    }()
    private(set) lazy var insertButton: UIBarButtonItem = {
        let button = UIBarButtonItem(title: String(localized: "Insert"), image: UIImage(systemName: "plus"),
                                     primaryAction: UIAction { [weak self] _ in self?.showInsert() })
        button.accessibilityIdentifier = "editor.insert"
        return button
    }()

    var isShown: Bool { sidebar != nil || sheet != nil }

    init(editor: UIViewController) {
        self.editor = editor
        super.init()
        let view = editor.view!
        view.addLayoutGuide(sidebarGuide)
        NSLayoutConstraint.activate([
            sidebarGuide.topAnchor.constraint(equalTo: view.topAnchor),
            sidebarGuide.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sidebarGuide.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sidebarWidth
        ])
        model.perform = { [weak self] command in
            self?.canvas?.run(edit: true, command)
        }
        model.query = { [weak self] read in
            guard let session = self?.canvas?.session else { return read(nil) }
            EngineThread.shared.async { read(session) }
        }
        model.previews = { [weak self] kind, width, done in
            guard let self, let canvas else { return done([]) }
            let scale = editor.traitCollection.displayScale
            EngineThread.shared.async { [document = canvas.document, session = canvas.session] in
                // The designs are converted once, on the first use
                if kind == "themes" { _ = document.prepareThemes() }
                let previews = (try? session.previews(kind)) ?? []
                // Drawn right after listing them: they are the engine's pages -1, -2, ...
                let items = previews.enumerated().map { index, preview in
                    let aspect = preview.widthMm > 0 && preview.heightMm > 0 ? preview.heightMm / preview.widthMm : 0.75
                    let pixelWidth = Int(width * scale), pixelHeight = Int((width * scale * aspect).rounded())
                    let image = render(document, page: -1 - index, pageWidth: pixelWidth, pageHeight: pixelHeight,
                                       x: 0, y: 0, width: pixelWidth, height: pixelHeight, kind: kind)
                    return PreviewImage(preview: preview, image: image.map { UIImage(cgImage: $0, scale: scale, orientation: .up) })
                }
                DispatchQueue.main.async { done(items) }
            }
        }
    }

    func attach(_ canvas: PageCanvasView) {
        self.canvas = canvas
        // The next document's styles
        loaded = false
        if let state = canvas.state { update(state) }
    }

    func update(_ state: EditorState) {
        model.state = state
        guard isShown else { return }
        if state.drawings.isEmpty {
            model.drawing = nil
        } else {
            onEngine({ try? $0.drawingColors() }) { [weak self] in self?.model.drawing = $0 }
        }
    }

    func setEditing(_ editing: Bool) {
        formatButton.isHidden = !editing
        insertButton.isHidden = !editing
        if !editing { hide() }
    }

    // MARK: - Inspector

    func toggle() {
        if isShown { hide() } else { show() }
    }

    func show() {
        loadLists()
        if let state = canvas?.state { model.state = state }
        let view = FormatInspectorView(model: model) { [weak self] in self?.hide() }
        if editor.traitCollection.horizontalSizeClass == .regular {
            // ponytail: stays a sidebar when the width becomes compact (split view), hide and show it again
            let sidebar = UIHostingController(rootView: view.overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 0.5).ignoresSafeArea() })
            editor.addChild(sidebar)
            sidebar.view.translatesAutoresizingMaskIntoConstraints = false
            editor.view.addSubview(sidebar.view)
            NSLayoutConstraint.activate([
                sidebar.view.topAnchor.constraint(equalTo: editor.view.topAnchor),
                sidebar.view.bottomAnchor.constraint(equalTo: editor.view.bottomAnchor),
                sidebar.view.leadingAnchor.constraint(equalTo: sidebarGuide.leadingAnchor),
                sidebar.view.widthAnchor.constraint(equalToConstant: Self.sidebarWidth)
            ])
            sidebar.didMove(toParent: editor)
            self.sidebar = sidebar
            setSidebarWidth(Self.sidebarWidth)
        } else {
            let sheet = UIHostingController(rootView: view)
            sheet.presentationController?.delegate = self
            if let controller = sheet.sheetPresentationController {
                controller.detents = [.medium(), .large()]
                controller.largestUndimmedDetentIdentifier = .medium
                controller.prefersGrabberVisible = true
                controller.prefersScrollingExpandsWhenScrolledToEdge = false
            }
            // The keyboard would cover the sheet; it comes back when the sheet goes
            editor.view.endEditing(true)
            editor.present(sheet, animated: true)
            self.sheet = sheet
        }
        if let state = model.state { update(state) }
    }

    func hide() {
        if let sidebar {
            self.sidebar = nil
            sidebar.willMove(toParent: nil)
            setSidebarWidth(0) {
                sidebar.view.removeFromSuperview()
                sidebar.removeFromParent()
            }
        }
        if let sheet {
            sheet.dismiss(animated: true)
            sheetDismissed()
        }
    }

    private func setSidebarWidth(_ width: CGFloat, completion: (() -> Void)? = nil) {
        editor.view.layoutIfNeeded()
        sidebarWidth.constant = width
        UIView.animate(withDuration: 0.3, animations: { self.editor.view.layoutIfNeeded() }) { _ in completion?() }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        sheetDismissed()
    }

    private func sheetDismissed() {
        sheet = nil
        if editor.isEditing { canvas?.becomeFirstResponder() }
    }

    // MARK: - Insert

    func showInsert() {
        loadLists()
        weak var popover: UIViewController?
        let view = InsertView(model: model, insertPicture: { [weak self] in self?.insertPicture($0) }) {
            popover?.dismiss(animated: true)
        }
        let controller = UIHostingController(rootView: view)
        popover = controller
        controller.modalPresentationStyle = .popover
        controller.preferredContentSize = CGSize(width: 360, height: 380)
        controller.popoverPresentationController?.sourceItem = insertButton
        if let sheet = controller.popoverPresentationController?.adaptiveSheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        // A sheet of the inspector would be in the way
        if sheet != nil { hide() }
        editor.present(controller, animated: true)
    }

    /// Into the engine's images directory as PNG (with transparency) or JPEG: the engine can't read all of Photos' formats (HEIC)
    private func insertPicture(_ data: Data) {
        guard let photo = UIImage(data: data), let cgImage = photo.cgImage else { return }
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(cgImage.alphaInfo)
        // Drawn upright: the engine doesn't read the photo's orientation
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        let size = CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in photo.draw(in: CGRect(origin: .zero, size: size)) }
        guard let encoded = opaque ? image.jpegData(compressionQuality: 0.9) : image.pngData() else { return }
        let name = "\(UUID().uuidString).\(opaque ? "jpg" : "png")"
        let width = Int(size.width), height = Int(size.height)
        model.run { session in
            try encoded.write(to: URL(fileURLWithPath: session.imagesDirectory()).appendingPathComponent(name))
            return try session.insertImage(name, width: width, height: height)
        }
    }

    // MARK: - Engine

    /// Fonts, styles and colors, once
    private func loadLists() {
        guard !loaded else { return }
        loaded = true
        onEngine({ session in (session.fonts(), session.styles(), (try? session.themeColors().standard) ?? []) }) { [weak self] in
            self?.model.fonts = $0.0
            self?.model.styles = $0.1
            self?.model.colors = $0.2
        }
    }

    private func onEngine<T>(_ read: @escaping (EditorSession) -> T, then: @escaping (T) -> Void) {
        guard let session = canvas?.session else { return }
        EngineThread.shared.async {
            let result = read(session)
            DispatchQueue.main.async { then(result) }
        }
    }
}
#endif
