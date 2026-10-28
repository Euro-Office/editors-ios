// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import os
import UIKit

/// A page: its base image, the whole page at the screen's resolution in one render, and over it
/// the tiles (`TilesView`) where zooming in needs more detail than the base has. PageCanvasView
/// renders the base images (see PageCanvasView+Pages).
final class PageView: UIView {

    /// The longest side of a base image in pixels, about 22 MB at a page's aspect ratio: large
    /// pages (spreadsheets) get a blurrier base and their tiles at once
    private static let maximumBaseSide: CGFloat = 3000

    let document: EODocument
    let page: Int
    /// Increases with each change of the page, to tell a current base image from an old one
    private(set) var version = 0
    private var renderedVersion = -1
    private(set) var tiles: TilesView?
    /// Pictures of the tiles before the page was drawn again, below them: CATiledLayer drops its
    /// tiles at once, so these show where the new ones aren't drawn yet (the last two, as the
    /// latest may have been taken before all tiles were drawn)
    private var staleTiles: [UIView] = []

    init(document: EODocument, page: Int) {
        self.document = document
        self.page = page
        super.init(frame: .zero)
        backgroundColor = .white
        accessibilityIdentifier = "editor.page.\(page)"
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Pixels per point of the base image
    var baseScale: CGFloat {
        min(traitCollection.displayScale, Self.maximumBaseSide / max(bounds.width, bounds.height, 1))
    }

    var baseSize: (width: Int, height: Int) {
        (Int((bounds.width * baseScale).rounded()), Int((bounds.height * baseScale).rounded()))
    }

    /// No base image, or one of an older version of the page (once it is laid out)
    var needsBase: Bool { !bounds.isEmpty && (layer.contents == nil || renderedVersion != version) }

    func setBase(_ image: CGImage?, version: Int) {
        guard let image else { return }
        layer.contents = image
        renderedVersion = version
    }

    func dropBase() {
        layer.contents = nil
    }

    /// The page changed: its base image is old (it stays until the new one is there) and its tiles are drawn again.
    func redraw() {
        version += 1
        guard let tiles else { return }
        if let snapshot = tiles.snapshotView(afterScreenUpdates: false) {
            snapshot.isUserInteractionEnabled = false
            insertSubview(snapshot, belowSubview: tiles)
            staleTiles.append(snapshot)
            if staleTiles.count > 2 { staleTiles.removeFirst().removeFromSuperview() }
        }
        tiles.setNeedsDisplay()
    }

    /// The page has a new size: its base image is drawn again, its tiles are dropped.
    func resized() {
        version += 1
        showsTiles = false
    }

    /// Shows the tiles over the base image; without them, they are dropped with their memory.
    var showsTiles: Bool {
        get { tiles != nil }
        set {
            guard newValue != showsTiles else { return }
            if newValue {
                let tiles = TilesView(document: document, page: Int32(page), frame: bounds)
                addSubview(tiles)
                self.tiles = tiles
            } else {
                tiles?.removeFromSuperview()
                tiles = nil
                staleTiles.forEach { $0.removeFromSuperview() }
                staleTiles = []
            }
        }
    }
}

/// Draws its tiles without fading them in, so that redrawn pages don't flicker.
private final class TiledLayer: CATiledLayer {
    override class func fadeDuration() -> CFTimeInterval { 0 }
}

/// A page's tiles, rendered by the engine when they come into view, at the zoom's level of
/// detail. CATiledLayer keeps showing the coarser tiles until the sharper ones are drawn.
final class TilesView: UIView {

    override class var layerClass: AnyClass { TiledLayer.self }

    private let document: EODocument
    private let page: Int32
    /// The page's size in points, for the tiles drawn on CATiledLayer's threads
    private let size: CGSize

    init(document: EODocument, page: Int32, frame: CGRect) {
        self.document = document
        self.page = page
        size = frame.size
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        let tiledLayer = layer as! CATiledLayer
        tiledLayer.tileSize = CGSize(width: 512, height: 512)
        // Levels: half, full, 2x and 4x the screen's resolution
        tiledLayer.levelsOfDetail = 4
        tiledLayer.levelsOfDetailBias = 2
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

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
            render(document, page: Int(page), pageWidth: pageWidth, pageHeight: pageHeight,
                   x: x, y: y, width: width, height: height, kind: "tile")
        }
        guard let tile else { return }
        UIImage(cgImage: tile).draw(in: CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale,
                                               width: CGFloat(width) / scale, height: CGFloat(height) / scale))
    }
}

private let renderLog = Logger(subsystem: "eu.eurooffice.editors", category: "render")
private let signposter = OSSignposter(logger: renderLog)

/// Renders a part of a page on the engine's thread, timed in a signpost interval and the log
/// (`kind`: base or tile), for Instruments and the device's console.
func render(_ document: EODocument, page: Int, pageWidth: Int, pageHeight: Int,
            x: Int, y: Int, width: Int, height: Int, kind: String) -> CGImage? {
    let interval = signposter.beginInterval("render", "\(kind, privacy: .public) page \(page) \(width)x\(height)")
    let started = ContinuousClock.now
    let image = document.renderTile(page: Int32(page), pageWidth: Int32(pageWidth), pageHeight: Int32(pageHeight),
                                    x: Int32(x), y: Int32(y), width: Int32(width), height: Int32(height))
    signposter.endInterval("render", interval)
    let ms = (ContinuousClock.now - started) / .milliseconds(1)
    renderLog.info("\(kind, privacy: .public) page \(page) \(width)x\(height) at \(x),\(y): \(Int(ms)) ms")
    return image
}
#endif
