// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// A document's pages below each other, white on any background, with pinch and double-tap zoom.
/// The pages fit the view's width (spreadsheets, one large page, are shown at a readable scale
/// instead). Each page draws its tiles on demand through the engine.
final class PageCanvasView: UIScrollView, UIScrollViewDelegate {

    private static let gap: CGFloat = 16
    /// Points per millimeter below which a page is too small to read without zooming
    private static let minimumScale: CGFloat = 1

    private let contentView = UIView()
    private let pageViews: [PageView]
    private let pageSizes: [CGSize]
    private var laidOutWidth: CGFloat = 0

    /// pageSizes in millimeters
    init(document: EODocument, pageSizes: [CGSize]) {
        self.pageSizes = pageSizes
        pageViews = pageSizes.indices.map { PageView(document: document, page: $0) }
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .systemGray6
        contentInsetAdjustmentBehavior = .always
        maximumZoomScale = 4
        addSubview(contentView)
        pageViews.forEach(contentView.addSubview)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width - safeAreaInsets.left - safeAreaInsets.right
        guard width > 0, width != laidOutWidth else { return }
        laidOutWidth = width
        // ponytail: a new width (rotation, split view) resets the zoom, keep the position when it bothers
        zoomScale = 1
        let widestMm = pageSizes.map(\.width).max() ?? 1
        let scale = max((width - 2 * Self.gap) / widestMm, Self.minimumScale)
        let contentWidth = max(width, widestMm * scale + 2 * Self.gap)
        var top = Self.gap
        for (pageView, size) in zip(pageViews, pageSizes) {
            let pageSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            pageView.frame = CGRect(origin: CGPoint(x: ((contentWidth - pageSize.width) / 2).rounded(), y: top), size: pageSize)
            pageView.layer.shadowPath = UIBezierPath(rect: pageView.bounds).cgPath
            pageView.setNeedsDisplay()
            top += pageSize.height + Self.gap
        }
        contentView.frame = CGRect(x: 0, y: 0, width: contentWidth, height: top)
        contentSize = contentView.frame.size
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
        } else {
            let point = recognizer.location(in: contentView)
            let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}

/// A page whose tiles the engine renders when they come into view, at the zoom's level of detail.
/// CATiledLayer keeps showing the coarser tiles until the sharper ones are drawn.
private final class PageView: UIView {

    override class var layerClass: AnyClass { CATiledLayer.self }

    private let document: EODocument
    private let page: Int32
    /// The page's size in points, for the tiles drawn on CATiledLayer's threads
    private var size = CGSize.zero

    init(document: EODocument, page: Int) {
        self.document = document
        self.page = Int32(page)
        super.init(frame: .zero)
        backgroundColor = .white
        let tiledLayer = layer as! CATiledLayer
        tiledLayer.tileSize = CGSize(width: 512, height: 512)
        // Levels: half, full, 2x and 4x the screen's resolution
        tiledLayer.levelsOfDetail = 4
        tiledLayer.levelsOfDetailBias = 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var frame: CGRect {
        didSet { size = bounds.size }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        // Pixels per point at this tile's level of detail
        let scale = context.ctm.a
        let pageWidth = Int((size.width * scale).rounded()), pageHeight = Int((size.height * scale).rounded())
        let x = Int((rect.minX * scale).rounded()), y = Int((rect.minY * scale).rounded())
        let width = min(Int((rect.width * scale).rounded()), pageWidth - x)
        let height = min(Int((rect.height * scale).rounded()), pageHeight - y)
        guard width > 0, height > 0 else { return }
        let tile = EngineThread.shared.sync { [document, page] in
            document.renderTile(page: page, pageWidth: Int32(pageWidth), pageHeight: Int32(pageHeight),
                                x: Int32(x), y: Int32(y), width: Int32(width), height: Int32(height))
        }
        guard let tile else { return }
        UIImage(cgImage: tile).draw(in: CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale,
                                               width: CGFloat(width) / scale, height: CGFloat(height) / scale))
    }
}
#endif
