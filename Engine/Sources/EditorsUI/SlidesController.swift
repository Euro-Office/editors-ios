// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// Presentations, as in Keynote: the canvas shows the current slide alone, the slide navigator
/// shows the slides' thumbnails (a sidebar at the leading edge in regular widths, a strip at the
/// bottom in compact ones). A tap on a thumbnail goes to its slide; while editing, a long press
/// shows its menu (duplicate, skip, delete) and drags it to another place, and "+" adds a slide
/// with a layout. Play shows the slideshow (SlideshowViewController). The presenter notes can
/// show in a pane under the slide (the Slide tab), as in Keynote.
@MainActor
final class SlidesController: NSObject, UITextViewDelegate {

    /// Where the canvas starts and ends next to the navigator, above the notes
    var canvasLeading: NSLayoutXAxisAnchor { regular ? navigator.trailingAnchor : editor.view.leadingAnchor }
    var canvasBottom: NSLayoutYAxisAnchor { notesPane.topAnchor }

    private(set) lazy var playButton: UIBarButtonItem = {
        let item = UIBarButtonItem(title: String(localized: "Play"), image: UIImage(systemName: "play.fill"),
                                   primaryAction: UIAction { [weak self] _ in self?.play() })
        item.accessibilityIdentifier = "slides.play"
        return item
    }()

    var editing = false {
        didSet {
            addButton.isHidden = !editing
            // Narrow bars keep Done next to insert and format, as for documents
            playButton.isHidden = editing && !regular
            navigator.dragInteractionEnabled = editing
            if !editing { notes.resignFirstResponder() }
            notes.isEditable = editing
        }
    }

    private unowned let editor: UIViewController
    private let canvas: PageCanvasView
    private let regular: Bool
    private let navigator: UICollectionView
    private let background = UIView()
    private let addButton = UIButton(configuration: .gray())
    private let model: InspectorModel
    private let notesPane = UIView()
    private let notes = UITextView()
    private lazy var notesHidden = notesPane.heightAnchor.constraint(equalToConstant: 0)
    /// The slide whose notes are edited
    private var notesPage = 0
    private var slides: [SlideInfo] = []
    private var current = 0
    private var thumbnails: [Int: UIImage] = [:]
    /// Pages whose thumbnails are old, drawn again a moment after the last change (not at each key)
    private var stale: Set<Int> = []
    private var rendering: Set<Int> = []
    private var refresh: Timer?
    private var thumbnailSize = CGSize.zero

    init(editor: UIViewController, canvas: PageCanvasView, model: InspectorModel) {
        self.editor = editor
        self.canvas = canvas
        self.model = model
        regular = editor.traitCollection.horizontalSizeClass == .regular
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = regular ? .vertical : .horizontal
        layout.minimumLineSpacing = regular ? 16 : 10
        layout.sectionInset = regular ? UIEdgeInsets(top: 16, left: 4, bottom: 80, right: 12) : UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 72)
        navigator = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init()
        let size = canvas.document.pageSize(at: 0)
        let aspect = size.width > 0 ? size.height / size.width : 0.5625
        thumbnailSize = regular ? CGSize(width: 128, height: (128 * aspect).rounded()) : CGSize(width: (60 / aspect).rounded(), height: 60)
        layout.itemSize = CGSize(width: thumbnailSize.width + (regular ? SlideThumbnailCell.numberWidth : 0), height: thumbnailSize.height)
        navigator.backgroundColor = .clear
        navigator.showsHorizontalScrollIndicator = false
        navigator.dataSource = self
        navigator.delegate = self
        navigator.dragDelegate = self
        navigator.dropDelegate = self
        navigator.dragInteractionEnabled = false
        navigator.register(SlideThumbnailCell.self, forCellWithReuseIdentifier: "slide")
        navigator.accessibilityIdentifier = "slides.navigator"
        addButton.configuration?.image = UIImage(systemName: "plus")
        addButton.configuration?.cornerStyle = .capsule
        addButton.configuration?.background.backgroundColor = .systemGray5
        addButton.accessibilityLabel = String(localized: "Add Slide")
        addButton.accessibilityIdentifier = "slides.add"
        addButton.showsMenuAsPrimaryAction = true
        addButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in self?.layoutMenu(completion) }])
        addButton.isHidden = true
        layOut()
        layOutNotes()
        model.notesShown = false
        model.showNotes = { [weak self] in self?.showNotes($0) }
    }

    /// For the next document
    func remove() {
        refresh?.invalidate()
        notes.resignFirstResponder()
        model.showNotes = nil
        [background, navigator, addButton, notesPane].forEach { $0.removeFromSuperview() }
    }

    private func layOut() {
        let view = editor.view!
        background.backgroundColor = .secondarySystemBackground
        for subview in [background, navigator, addButton] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        if regular {
            NSLayoutConstraint.activate([
                navigator.topAnchor.constraint(equalTo: view.topAnchor),
                navigator.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                navigator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                navigator.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: thumbnailSize.width + 44),
                addButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 30),
                addButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16)
            ])
        } else {
            // Above the keyboard, else above the home indicator
            let aboveKeyboard = navigator.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
            aboveKeyboard.priority = .defaultLow
            NSLayoutConstraint.activate([
                navigator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                navigator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                navigator.heightAnchor.constraint(equalToConstant: thumbnailSize.height + 16),
                navigator.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor),
                navigator.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor),
                aboveKeyboard,
                addButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
                addButton.centerYAnchor.constraint(equalTo: navigator.centerYAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: regular ? view.topAnchor : navigator.topAnchor),
            background.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: regular ? navigator.trailingAnchor : view.trailingAnchor),
            addButton.widthAnchor.constraint(equalToConstant: 44),
            addButton.heightAnchor.constraint(equalToConstant: 44)
        ])
        // A line between the navigator and the slide
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(line)
        NSLayoutConstraint.activate(regular ? [
            line.topAnchor.constraint(equalTo: background.topAnchor), line.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            line.trailingAnchor.constraint(equalTo: background.trailingAnchor), line.widthAnchor.constraint(equalToConstant: 0.5)
        ] : [
            line.topAnchor.constraint(equalTo: background.topAnchor), line.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: background.trailingAnchor), line.heightAnchor.constraint(equalToConstant: 0.5)
        ])
    }

    // MARK: - Notes

    /// Between the slide and the strip or the keyboard, as wide as the slide's space
    private func layOutNotes() {
        let view = editor.view!
        notesPane.backgroundColor = .systemBackground
        notesPane.clipsToBounds = true
        notesPane.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(notesPane)
        notes.delegate = self
        notes.font = .preferredFont(forTextStyle: .body)
        notes.adjustsFontForContentSizeCategory = true
        notes.backgroundColor = .clear
        notes.isEditable = false
        notes.accessibilityIdentifier = "slides.notes"
        notes.accessibilityLabel = String(localized: "Presenter Notes")
        let line = UIView()
        line.backgroundColor = .separator
        for subview in [line, notes] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            notesPane.addSubview(subview)
        }
        // A quarter of the height, enough for some lines in landscape too
        let height = notesPane.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.25)
        height.priority = .defaultHigh
        notesHidden.isActive = true
        NSLayoutConstraint.activate([
            height,
            notesPane.bottomAnchor.constraint(equalTo: regular ? view.keyboardLayoutGuide.topAnchor : background.topAnchor),
            notesPane.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            notesPane.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            line.topAnchor.constraint(equalTo: notesPane.topAnchor),
            line.leadingAnchor.constraint(equalTo: notesPane.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: notesPane.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 0.5),
            notes.topAnchor.constraint(equalTo: line.bottomAnchor),
            notes.bottomAnchor.constraint(equalTo: notesPane.bottomAnchor),
            notes.leadingAnchor.constraint(equalTo: notesPane.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            notes.trailingAnchor.constraint(equalTo: notesPane.safeAreaLayoutGuide.trailingAnchor, constant: -8)
        ])
    }

    private func showNotes(_ shown: Bool) {
        model.notesShown = shown
        if !shown { notes.resignFirstResponder() }
        showNotesText()
        editor.view.layoutIfNeeded()
        notesHidden.isActive = !shown
        UIView.animate(withDuration: 0.3) { self.editor.view.layoutIfNeeded() }
    }

    /// The current slide's notes, unless they are being edited
    private func showNotesText() {
        guard !notes.isFirstResponder, slides.indices.contains(current) else { return }
        notesPage = current
        if notes.text != slides[current].notes { notes.text = slides[current].notes }
    }

    /// Each change goes to the engine, so that the document has it when it is saved
    func textViewDidChange(_ textView: UITextView) {
        let text = notes.text ?? "", page = notesPage
        guard slides.indices.contains(page), text != slides[page].notes else { return }
        slides[page].notes = text
        run(on: page) { try $0.setNotes(text) }
    }

    // MARK: - State

    /// Each state of the engine: the canvas shows the current slide, changed slides get new thumbnails.
    func update(_ state: EditorState) {
        let page = max(state.currentPage, 0)
        canvas.shownPage = page
        let pageCount = canvas.pageViews.count
        if state.layoutChanged || pageCount != slides.count {
            stale = []
            thumbnails = [:]
            loadSlides()
        } else if !state.dirtyPages.isEmpty {
            stale.formUnion(state.dirtyPages)
            refresh?.invalidate()
            refresh = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshThumbnails() }
            }
        }
        if page != current {
            let old = current
            current = page
            navigator.reconfigureItems(at: [old, page].filter { $0 < slides.count }.map { IndexPath(item: $0, section: 0) })
            if page < slides.count { revealCurrent(animated: true) }
            showNotesText()
        }
    }

    private func revealCurrent(animated: Bool) {
        navigator.scrollToItem(at: IndexPath(item: current, section: 0), at: regular ? .centeredVertically : .centeredHorizontally, animated: animated)
    }

    /// The slides' settings (hidden, notes, transitions)
    private func loadSlides() {
        let session = canvas.session
        EngineThread.shared.async {
            let slides = (try? session.slides()) ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.slides = slides
                navigator.reloadData()
                if current < slides.count { revealCurrent(animated: false) }
                showNotesText()
            }
        }
    }

    private func refreshThumbnails() {
        for page in stale { thumbnails[page] = nil }
        let pages = stale
        stale = []
        // Hidden and skipped ones may have changed too
        loadSlidesKeepingThumbnails(pages)
    }

    private func loadSlidesKeepingThumbnails(_ changed: Set<Int>) {
        let session = canvas.session
        EngineThread.shared.async {
            let slides = (try? session.slides()) ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let reload = slides.count != self.slides.count
                self.slides = slides
                showNotesText()
                if reload { return navigator.reloadData() }
                navigator.reconfigureItems(at: changed.filter { $0 < slides.count }.map { IndexPath(item: $0, section: 0) })
            }
        }
    }

    /// The thumbnail of a page, rendered on the engine's thread when it isn't there yet
    private func thumbnail(_ page: Int) -> UIImage? {
        if let image = thumbnails[page] { return image }
        guard !rendering.contains(page) else { return nil }
        rendering.insert(page)
        let scale = editor.traitCollection.displayScale
        let width = Int(thumbnailSize.width * scale), height = Int(thumbnailSize.height * scale)
        EngineThread.shared.async { [document = canvas.document] in
            let image = page < document.pageCount
                ? render(document, page: page, pageWidth: width, pageHeight: height, x: 0, y: 0, width: width, height: height, kind: "thumbnail")
                : nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                rendering.remove(page)
                guard let image, !stale.contains(page) else { return }
                thumbnails[page] = UIImage(cgImage: image, scale: scale, orientation: .up)
                if page < slides.count { navigator.reconfigureItems(at: [IndexPath(item: page, section: 0)]) }
            }
        }
        return nil
    }

    // MARK: - Commands

    /// Runs a command on slide `page` (it becomes the current one)
    private func run(on page: Int, _ command: @escaping (EditorSession) throws -> EditorState) {
        canvas.run(edit: true) { session in
            _ = try session.gotoSlide(page)
            return try command(session)
        }
    }

    /// The layouts of the current slide's master with their pictures, for "+"
    private func layoutMenu(_ completion: @escaping ([UIMenuElement]) -> Void) {
        let scale = editor.traitCollection.displayScale
        let width = Int(96 * scale), height = Int(96 * scale * thumbnailSize.height / thumbnailSize.width)
        EngineThread.shared.async { [session = canvas.session, document = canvas.document] in
            let layouts = (try? session.layouts()) ?? []
            let previews = (try? session.previews("layouts")) ?? []
            let images = Dictionary(previews.enumerated().map { index, preview in
                (preview.id, render(document, page: -1 - index, pageWidth: width, pageHeight: height, x: 0, y: 0, width: width, height: height, kind: "layout"))
            }, uniquingKeysWith: { first, _ in first })
            DispatchQueue.main.async { [weak self] in
                completion(layouts.map { layout in
                    let image = images[String(layout.index)] ?? nil
                    let action = UIAction(title: layout.name.isEmpty ? String(localized: "Slide") : layout.name,
                                          image: image.map { UIImage(cgImage: $0, scale: scale, orientation: .up) }) { _ in
                        self?.canvas.run(edit: true) { try $0.addSlide(layoutIndex: layout.index) }
                    }
                    action.accessibilityIdentifier = "slides.layout.\(layout.index)"
                    return action
                })
            }
        }
    }

    private func menu(for page: Int) -> UIMenu {
        let hidden = slides.indices.contains(page) && slides[page].hidden
        return UIMenu(children: [
            UIAction(title: String(localized: "Duplicate"), image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in
                self?.run(on: page) { try $0.duplicateSlide() }
            },
            UIAction(title: hidden ? String(localized: "Don't Skip Slide") : String(localized: "Skip Slide"),
                     image: UIImage(systemName: hidden ? "eye" : "eye.slash")) { [weak self] _ in
                self?.run(on: page) { try $0.hideSlide(!hidden) }
            },
            UIAction(title: String(localized: "Delete"), image: UIImage(systemName: "trash"),
                     attributes: slides.count > 1 ? .destructive : [.destructive, .disabled]) { [weak self] _ in
                self?.run(on: page) { try $0.deleteSlide() }
            }
        ])
    }

    private func play() {
        let session = canvas.session
        let start = current
        notes.resignFirstResponder()
        // Phones turn for the slideshow and back after it
        let orientation = editor.view.window?.windowScene?.interfaceOrientation
        EngineThread.shared.async { [document = canvas.document] in
            let slides = (try? session.slides()) ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self, !slides.isEmpty else { return }
                let show = SlideshowViewController(document: document, slides: slides, start: start,
                                                   slideSize: document.pageSize(at: 0))
                show.onEnd = { [weak self] in self?.restore(orientation) }
                editor.present(show, animated: true)
            }
        }
    }
}

extension SlidesController {
    private func restore(_ orientation: UIInterfaceOrientation?) {
        guard let orientation, orientation != .unknown, let scene = editor.view.window?.windowScene,
              scene.interfaceOrientation != orientation else { return }
        let mask: UIInterfaceOrientationMask = switch orientation {
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: .portrait
        }
        editor.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
    }
}

// MARK: - Navigator

extension SlidesController: UICollectionViewDataSource, UICollectionViewDelegate,
    UICollectionViewDragDelegate, UICollectionViewDropDelegate {

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { slides.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "slide", for: indexPath) as! SlideThumbnailCell
        let page = indexPath.item
        cell.show(number: page + 1, image: thumbnail(page), current: page == current,
                  hidden: slides[page].hidden, numbered: regular)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        let page = indexPath.item
        guard page != current else { return }
        canvas.run { try $0.gotoSlide(page) }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard editing, let page = indexPaths.first?.item else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.menu(for: page) })
    }

    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession,
                        at indexPath: IndexPath) -> [UIDragItem] {
        guard editing else { return [] }
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = indexPath.item
        return [item]
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        session.localDragSession == nil ? UICollectionViewDropProposal(operation: .forbidden)
            : UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        guard let item = coordinator.items.first, let source = item.sourceIndexPath?.item,
              let destination = coordinator.destinationIndexPath?.item, source != destination else { return }
        let target = min(destination, slides.count - 1)
        let moved = slides.remove(at: source)
        slides.insert(moved, at: target)
        thumbnails = [:]
        collectionView.performBatchUpdates {
            collectionView.moveItem(at: IndexPath(item: source, section: 0), to: IndexPath(item: target, section: 0))
        }
        coordinator.drop(item.dragItem, toItemAt: IndexPath(item: target, section: 0))
        run(on: source) { try $0.moveSlide(target) }
    }
}

/// A slide's thumbnail, with its number in the sidebar; the current slide's is outlined, skipped ones are dimmed.
private final class SlideThumbnailCell: UICollectionViewCell {

    static let numberWidth: CGFloat = 28

    private let imageView = UIImageView()
    private let number = UILabel()
    private let skipped = UIImageView(image: UIImage(systemName: "eye.slash.circle.fill"))
    private lazy var imageLeading = imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.backgroundColor = .white
        imageView.layer.cornerRadius = 4
        imageView.layer.masksToBounds = true
        number.font = .preferredFont(forTextStyle: .caption1)
        number.textColor = .secondaryLabel
        number.textAlignment = .center
        skipped.tintColor = .secondaryLabel
        skipped.backgroundColor = .systemBackground
        skipped.layer.cornerRadius = 9
        for view in [imageView, number, skipped] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageLeading,
            number.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            number.trailingAnchor.constraint(equalTo: imageView.leadingAnchor),
            number.bottomAnchor.constraint(equalTo: imageView.bottomAnchor),
            skipped.trailingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: -3),
            skipped.bottomAnchor.constraint(equalTo: imageView.bottomAnchor, constant: -3),
            skipped.widthAnchor.constraint(equalToConstant: 18),
            skipped.heightAnchor.constraint(equalToConstant: 18)
        ])
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(number page: Int, image: UIImage?, current: Bool, hidden: Bool, numbered: Bool) {
        imageView.image = image
        number.text = numbered ? "\(page)" : nil
        imageLeading.constant = numbered ? Self.numberWidth : 0
        imageView.layer.borderColor = current ? tintColor.cgColor : UIColor.separator.cgColor
        imageView.layer.borderWidth = current ? 3 : 0.5
        imageView.alpha = hidden ? 0.5 : 1
        skipped.isHidden = !hidden
        accessibilityIdentifier = "slides.thumbnail.\(page - 1)"
        accessibilityLabel = String(localized: "Slide \(page)")
        accessibilityValue = hidden ? String(localized: "Skipped") : nil
        accessibilityTraits = current ? [.button, .selected] : .button
    }
}
#endif
