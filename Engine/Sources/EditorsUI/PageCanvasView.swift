// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// A document's pages below each other, white on any background, with pinch zoom. The pages fit
/// the view's width (spreadsheets, one large page, are shown at a readable scale instead). Each
/// page draws its tiles on demand through the engine.
///
/// While `editing`, it takes the keyboard and taps place the cursor (see PageCanvasView+Editing
/// and +TextInput); it draws the cursor and the selection over the pages. Otherwise a double tap zooms.
final class PageCanvasView: UIScrollView, UIScrollViewDelegate {

    private static let gap: CGFloat = 16
    /// Points per millimeter below which a page is too small to read without zooming
    private static let minimumScale: CGFloat = 1

    let session: EditorSession
    private let document: EODocument
    let contentView = UIView()
    private var pageViews: [PageView] = []
    private var pageSizes: [CGSize]
    private var laidOutWidth: CGFloat = 0
    private var laidOutHeight: CGFloat = 0
    /// Points per millimeter at zoom 1
    private var scale: CGFloat = 1

    /// Called with each state the engine returns; `edited` if the command changed the document.
    var onState: ((_ state: EditorState, _ edited: Bool) -> Void)?
    private(set) var state: EditorState?
    var editing = false {
        didSet {
            if editing { becomeFirstResponder() } else { resignFirstResponder() }
            updateUndo()
            updateOverlays()
            spellCheck(editing)
        }
    }
    let engineUndoManager = EngineUndoManager()
    private(set) lazy var editMenu = UIEditMenuInteraction(delegate: self)
    private(set) lazy var findInteraction = UIFindInteraction(sessionDelegate: self)
    // See PageCanvasView+Spelling
    var spellChecker: SpellChecker?
    var checkingSpelling = false
    private var layingOut = false

    private let caretLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private let drawingsLayer = CAShapeLayer()

    // The keyboard's marked text (see PageCanvasView+TextInput)
    var markedText = ""
    var markedSelection = NSRange(location: 0, length: 0)
    var composing = false
    weak var inputDelegate: UITextInputDelegate?
    lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    var markedTextStyle: [NSAttributedString.Key: Any]?
    // ponytail: the keyboard doesn't see the document's text, so it can't correct, capitalize or
    // predict; turn these on with a text model (the text around the cursor from the engine)
    var autocorrectionType = UITextAutocorrectionType.no
    var autocapitalizationType = UITextAutocapitalizationType.none
    var spellCheckingType = UITextSpellCheckingType.no
    var smartQuotesType = UITextSmartQuotesType.no
    var smartDashesType = UITextSmartDashesType.no
    var smartInsertDeleteType = UITextSmartInsertDeleteType.no
    var inlinePredictionType = UITextInlinePredictionType.no

    /// pageSizes in millimeters
    init(document: EODocument, session: EditorSession, pageSizes: [CGSize]) {
        self.document = document
        self.session = session
        self.pageSizes = pageSizes
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .systemGray6
        contentInsetAdjustmentBehavior = .always
        maximumZoomScale = 4
        addSubview(contentView)
        addPageViews()
        caretLayer.lineCap = .round
        selectionLayer.opacity = 0.25
        drawingsLayer.fillColor = nil
        for layer in [selectionLayer, drawingsLayer, caretLayer] {
            layer.zPosition = 1
            contentView.layer.addSublayer(layer)
        }
        addGestures()
        addInteraction(editMenu)
        addInteraction(findInteraction)
        engineUndoManager.perform = { [weak self] undo in
            self?.run(edit: true, reveal: true) { undo ? try $0.undo() : try $0.redo() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width - safeAreaInsets.left - safeAreaInsets.right
        if width > 0, width != laidOutWidth {
            laidOutWidth = width
            // ponytail: a new width (rotation, split view) resets the zoom, keep the position when it bothers
            zoomScale = 1
            let widestMm = pageSizes.map(\.width).max() ?? 1
            scale = max((width - 2 * Self.gap) / widestMm, Self.minimumScale)
            layoutPages()
        }
        // The keyboard came up: keep the cursor above it
        if bounds.height < laidOutHeight, isFirstResponder { revealCaret() }
        laidOutHeight = bounds.height
    }

    private func layoutPages() {
        let widestMm = pageSizes.map(\.width).max() ?? 1
        let contentWidth = max(laidOutWidth, widestMm * scale + 2 * Self.gap)
        var top = Self.gap
        for (pageView, size) in zip(pageViews, pageSizes) {
            let pageSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            let frame = CGRect(origin: CGPoint(x: ((contentWidth - pageSize.width) / 2).rounded(), y: top), size: pageSize)
            if pageView.frame != frame {
                pageView.frame = frame
                pageView.layer.shadowPath = UIBezierPath(rect: pageView.bounds).cgPath
                pageView.removeStaleTiles()
                pageView.setNeedsDisplay()
            }
            top += pageSize.height + Self.gap
        }
        // Bounds and center, as the content view may be zoomed
        contentView.bounds = CGRect(x: 0, y: 0, width: contentWidth, height: top)
        contentView.center = CGPoint(x: contentWidth * zoomScale / 2, y: top * zoomScale / 2)
        contentSize = CGSize(width: contentWidth * zoomScale, height: top * zoomScale)
        updateOverlays()
    }

    private func addPageViews() {
        while pageViews.count < pageSizes.count {
            let pageView = PageView(document: document, page: pageViews.count)
            contentView.addSubview(pageView)
            pageViews.append(pageView)
        }
        while pageViews.count > pageSizes.count {
            let pageView = pageViews.removeLast()
            pageView.removeStaleTiles()
            pageView.removeFromSuperview()
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { updateOverlays() }

    func zoom(at point: CGPoint) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
        } else {
            let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }

    // MARK: - Engine

    /// Runs a command on the engine's thread, then shows the state it returns and calls `then`.
    /// `edit`: the command changes the document; `reveal`: scroll the cursor into view.
    func run(edit: Bool = false, reveal: Bool = false, _ command: @escaping (EditorSession) throws -> EditorState,
             then: ((EditorState) -> Void)? = nil) {
        EngineThread.shared.async { [weak self, session, document] in
            guard let state = try? command(session) else { return }
            let pageSizes = state.layoutChanged ? (0..<document.pageCount).map { document.pageSize(at: $0) } : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.apply(state, pageSizes: pageSizes, edited: edit)
                if reveal { self.revealCaret() }
                then?(state)
            }
        }
    }

    /// Shows a state: draws its dirty pages again (the old tiles stay until the new ones are
    /// drawn), the cursor and the selection, and lays out the pages left while some are pending.
    func apply(_ state: EditorState, pageSizes: [CGSize]? = nil, edited: Bool = false) {
        if let pageSizes, pageSizes != self.pageSizes {
            self.pageSizes = pageSizes
            addPageViews()
            layoutPages()
        }
        for page in state.dirtyPages where pageViews.indices.contains(page) { pageViews[page].redraw() }
        self.state = state
        updateUndo()
        updateOverlays()
        if state.layoutPending { layOutMore() }
        checkSpelling(state)
        onState?(state, edited)
    }

    /// Lays out the rest of the document in steps, so that commands can run between them
    private func layOutMore() {
        guard !layingOut else { return }
        layingOut = true
        run({ try $0.tick(50) }, then: { [weak self] state in
            self?.layingOut = false
            if state.layoutPending { self?.layOutMore() }
        })
    }

    private func updateUndo() {
        engineUndoManager.canUndoNow = editing && state?.toolbar.canUndo == true
        engineUndoManager.canRedoNow = editing && state?.toolbar.canRedo == true
    }

    // MARK: - Page coordinates

    /// The page under a point of the content view (the nearest one between pages) and the point on it in millimeters.
    func target(at point: CGPoint) -> (page: Int, xMm: Double, yMm: Double)? {
        guard let page = pageViews.firstIndex(where: { point.y < $0.frame.maxY + Self.gap / 2 }) ?? pageViews.indices.last
        else { return nil }
        let frame = pageViews[page].frame
        return (page, Double((point.x - frame.minX) / scale), Double((point.y - frame.minY) / scale))
    }

    private func contentPoint(page: Int, _ xMm: Double, _ yMm: Double) -> CGPoint? {
        guard pageViews.indices.contains(page) else { return nil }
        let frame = pageViews[page].frame
        return CGPoint(x: frame.minX + CGFloat(xMm) * scale, y: frame.minY + CGFloat(yMm) * scale)
    }

    // MARK: - Cursor and selection

    /// The cursor's ends in the content view, while it is shown (editing, nothing selected)
    private var caretLine: (CGPoint, CGPoint)? {
        guard editing, let cursor = state?.cursor, state?.selection.isEmpty == true,
              let top = contentPoint(page: cursor.page, cursor.x1, cursor.y1),
              let bottom = contentPoint(page: cursor.page, cursor.x2, cursor.y2) else { return nil }
        return (top, bottom)
    }

    /// The cursor's rectangle in the content view
    var caretFrame: CGRect? {
        guard let (top, bottom) = caretLine else { return nil }
        return CGRect(x: min(top.x, bottom.x), y: min(top.y, bottom.y), width: abs(bottom.x - top.x), height: abs(bottom.y - top.y))
    }

    /// The selection's bounding box in the content view, else the cursor's
    var selectionFrame: CGRect? {
        let box = polygons((state?.selection ?? []).map { ($0.page, $0.points) }).boundingBoxOfPath
        return box.isNull ? caretFrame : box
    }

    func revealCaret() {
        guard let caret = caretFrame else { return }
        scrollRectToVisible(contentView.convert(caret, to: self).insetBy(dx: -24, dy: -32), animated: false)
    }

    private func updateOverlays() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tint = tintColor.cgColor
        let lineWidth = 2 / zoomScale
        caretLayer.strokeColor = tint
        caretLayer.lineWidth = lineWidth
        selectionLayer.fillColor = tint
        drawingsLayer.strokeColor = tint
        drawingsLayer.lineWidth = lineWidth / 2

        let caret = CGMutablePath()
        if let (top, bottom) = caretLine {
            caret.move(to: top)
            caret.addLine(to: bottom)
        }
        if caretLayer.path != caret {
            caretLayer.path = caret
            blink()
        }
        // Find selects its matches, also while viewing
        selectionLayer.path = polygons(editing || state?.search != nil ? (state?.selection ?? []).map { ($0.page, $0.points) } : [])
        drawingsLayer.path = polygons(editing ? (state?.drawings ?? []).map { ($0.page, $0.points) } : [])
        CATransaction.commit()
    }

    /// The cursor blinks as the system's does: it stays while typing and blinks once it rests.
    private func blink() {
        caretLayer.removeAllAnimations()
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [1, 1, 0, 0]
        animation.keyTimes = [0, 0.5, 0.55, 0.95]
        animation.duration = 1
        animation.repeatCount = .infinity
        animation.beginTime = CACurrentMediaTime() + 0.5
        caretLayer.add(animation, forKey: "blink")
    }

    private func polygons(_ areas: [(page: Int, points: [Double])]) -> CGPath {
        let path = CGMutablePath()
        for area in areas {
            let corners = stride(from: 0, to: area.points.count - 1, by: 2).compactMap {
                contentPoint(page: area.page, area.points[$0], area.points[$0 + 1])
            }
            if corners.count > 2 { path.addLines(between: corners + [corners[0]]) }
        }
        return path
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateOverlays()
    }
}

/// The engine's undo history, for the window's undo: shake, three-finger swipes and Command-Z
/// undo in the engine, which has the history.
final class EngineUndoManager: UndoManager {
    var canUndoNow = false
    var canRedoNow = false
    /// Called with true to undo, false to redo
    var perform: ((Bool) -> Void)?

    override var canUndo: Bool { canUndoNow }
    override var canRedo: Bool { canRedoNow }
    override func undo() { if canUndoNow { perform?(true) } }
    override func redo() { if canRedoNow { perform?(false) } }
}

/// Draws its tiles without fading them in, so that redrawn pages don't flicker.
private final class TiledLayer: CATiledLayer {
    override class func fadeDuration() -> CFTimeInterval { 0 }
}

/// A page whose tiles the engine renders when they come into view, at the zoom's level of detail.
/// CATiledLayer keeps showing the coarser tiles until the sharper ones are drawn.
private final class PageView: UIView {

    /// Pictures of the page before it was drawn again, below it: CATiledLayer drops its tiles
    /// at once, so these show where the new ones aren't drawn yet (the last two, as the latest
    /// may have been taken before all tiles were drawn)
    private var staleTiles: [UIView] = []

    override class var layerClass: AnyClass { TiledLayer.self }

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

    /// Draws the page again, showing its old tiles until the new ones are drawn.
    func redraw() {
        if let snapshot = snapshotView(afterScreenUpdates: false) {
            snapshot.frame = frame
            snapshot.isUserInteractionEnabled = false
            superview?.insertSubview(snapshot, belowSubview: self)
            staleTiles.append(snapshot)
            if staleTiles.count > 2 { staleTiles.removeFirst().removeFromSuperview() }
            backgroundColor = .clear
        }
        setNeedsDisplay()
    }

    func removeStaleTiles() {
        staleTiles.forEach { $0.removeFromSuperview() }
        staleTiles = []
        backgroundColor = .white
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
