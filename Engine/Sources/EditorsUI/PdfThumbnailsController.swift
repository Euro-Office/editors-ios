// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// A PDF's pages as thumbnails: a tap shows the page, its context menu inserts a blank page after
/// it, turns it or deletes it (while editing). Rendered by the engine; drawn again with the pages.
final class PdfThumbnailsController: UICollectionViewController, UICollectionViewDelegateFlowLayout,
                                     UIAdaptivePresentationControllerDelegate {

    private static let width: CGFloat = 96
    private weak var canvas: PageCanvasView?
    private let onSelect: () -> Void
    private var images: [Int: UIImage] = [:]
    private var rendering: Set<Int> = []
    var onDismiss: (() -> Void)?

    init(canvas: PageCanvasView, onSelect: @escaping () -> Void) {
        self.canvas = canvas
        self.onSelect = onSelect
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 12
        layout.sectionInset = UIEdgeInsets(top: 16, left: 8, bottom: 16, right: 8)
        super.init(collectionViewLayout: layout)
        title = String(localized: "Pages")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .secondarySystemBackground
        collectionView.accessibilityIdentifier = "pdf.pages"
        collectionView.register(Cell.self, forCellWithReuseIdentifier: "page")
    }

    /// Pages changed in the engine: their thumbnails are rendered again
    func redraw(_ pages: Set<Int>, layoutChanged: Bool) {
        guard isViewLoaded else { return }
        if layoutChanged {
            images = [:]
            collectionView.reloadData()
        } else if !pages.isEmpty {
            pages.forEach { images[$0] = nil }
            collectionView.reloadItems(at: pages.filter { $0 < pageCount }.map { IndexPath(item: $0, section: 0) })
        }
    }

    private var pageCount: Int { canvas?.pageViews.count ?? 0 }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { pageCount }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "page", for: indexPath) as! Cell
        let page = indexPath.item
        cell.imageView.image = images[page]
        cell.label.text = "\(page + 1)"
        cell.accessibilityLabel = String(localized: "Page \(page + 1)")
        cell.accessibilityIdentifier = "pdf.page.\(page)"
        if images[page] == nil { render(page) }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        CGSize(width: Self.width, height: Self.width * aspect(indexPath.item) + 20)
    }

    private func aspect(_ page: Int) -> CGFloat {
        guard let size = canvas?.pageViews[safe: page]?.bounds.size, size.width > 0 else { return 1.414 }
        return size.height / size.width
    }

    private func render(_ page: Int) {
        guard let canvas, !rendering.contains(page) else { return }
        rendering.insert(page)
        let scale = traitCollection.displayScale
        let width = Int(Self.width * scale), height = Int(Self.width * aspect(page) * scale)
        EngineThread.shared.async { [weak self, document = canvas.document] in
            let image = EditorsUI.render(document, page: page, pageWidth: width, pageHeight: height, x: 0, y: 0,
                                         width: width, height: height, kind: "thumbnail")
            DispatchQueue.main.async {
                guard let self else { return }
                self.rendering.remove(page)
                guard let image, page < self.pageCount else { return }
                self.images[page] = UIImage(cgImage: image, scale: scale, orientation: .up)
                self.collectionView.reloadItems(at: [IndexPath(item: page, section: 0)])
            }
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let canvas, let pageView = canvas.pageViews[safe: indexPath.item] else { return }
        let top = canvas.contentView.convert(pageView.frame, to: canvas).minY - PageCanvasView.gap - canvas.adjustedContentInset.top
        let bottom = canvas.contentSize.height - canvas.bounds.height + canvas.adjustedContentInset.bottom
        canvas.setContentOffset(CGPoint(x: canvas.contentOffset.x, y: max(-canvas.adjustedContentInset.top, min(top, bottom))), animated: true)
        onSelect()
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let page = indexPaths.first?.item, let canvas, canvas.editing else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in
            let insert = UIAction(title: String(localized: "Insert Blank Page"), image: UIImage(systemName: "doc.badge.plus")) { [weak canvas] _ in
                canvas?.run(edit: true) { try $0.insertPdfPage(at: page + 1) }
            }
            insert.accessibilityIdentifier = "pdf.insertPage"
            let delete = UIAction(title: String(localized: "Delete Page"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak canvas] _ in
                canvas?.run(edit: true) { try $0.deletePdfPage(page) }
            }
            delete.accessibilityIdentifier = "pdf.deletePage"
            if canvas.pageViews.count < 2 { delete.attributes.insert(.disabled) }
            let rotate = [("pdf.rotateLeft", String(localized: "Rotate Left"), "rotate.left", 270),
                          ("pdf.rotateRight", String(localized: "Rotate Right"), "rotate.right", 90)].map { identifier, title, symbol, angle in
                let action = UIAction(title: title, image: UIImage(systemName: symbol)) { [weak canvas] _ in
                    canvas?.run(edit: true) { try $0.rotatePdfPage(page, angle: angle) }
                }
                action.accessibilityIdentifier = identifier
                return action
            }
            return UIMenu(children: [insert, UIMenu(options: .displayInline, children: rotate), delete])
        })
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { onDismiss?() }

    private final class Cell: UICollectionViewCell {
        let imageView = UIImageView()
        let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            imageView.backgroundColor = .white
            imageView.contentMode = .scaleAspectFit
            imageView.layer.borderColor = UIColor.separator.cgColor
            imageView.layer.borderWidth = 0.5
            label.font = .preferredFont(forTextStyle: .caption1)
            label.textAlignment = .center
            label.textColor = .secondaryLabel
            let stack = UIStackView(arrangedSubviews: [imageView, label])
            stack.axis = .vertical
            stack.spacing = 4
            stack.frame = contentView.bounds
            stack.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(stack)
            label.heightAnchor.constraint(equalToConstant: 16).isActive = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override var isSelected: Bool {
            didSet { imageView.layer.borderColor = (isSelected ? tintColor : UIColor.separator).cgColor; imageView.layer.borderWidth = isSelected ? 2 : 0.5 }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif
