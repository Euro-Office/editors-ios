// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import os
import UIKit

/// Base images: each page is rendered whole in one call, as tiles each pay for sdkjs walking
/// the page's text. Visible pages are rendered at once, as the user waits for them, those
/// ahead in the scroll direction while the engine is idle.
/// Pages far away drop theirs. Tiles only add detail where zooming in needs it.
struct BaseRenders {
    /// Pages whose base images are being rendered or are queued at normal priority
    var rendering: Set<Int> = []
    /// The pages that want base images now
    var near = 0..<0
}

extension PageCanvasView {

    /// Pages ahead in the scroll direction and behind it that get a base image before they show
    private static let ahead = 2, behind = 1
    /// Pages beyond the prefetched ones that keep their base images (about 8 pages, 70 MB on an iPhone)
    private static let kept = 2

    var visiblePages: Range<Int> {
        if let shownPage { return pageViews.indices.contains(shownPage) ? shownPage..<(shownPage + 1) : 0..<0 }
        let visible = convert(bounds, to: contentView)
        let first = pageViews.firstIndex { $0.frame.maxY > visible.minY } ?? pageViews.count
        let end = pageViews[first...].firstIndex { $0.frame.minY >= visible.maxY } ?? pageViews.count
        return first..<end
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let delta = contentOffset.y - lastOffsetY
        // The user's scrolling, not the insets' or the cursor's
        if delta != 0, isDragging || isDecelerating { scrollingDown = delta > 0 }
        lastOffsetY = contentOffset.y
        updatePages()
    }

    /// Shows tiles where the base image lacks detail, renders changed visible pages, queues
    /// the next base images for when the engine is idle and drops those of pages far away.
    func updatePages() {
        let visible = visiblePages
        let near = (visible.lowerBound - (scrollingDown ? Self.behind : Self.ahead))
            ..< (visible.upperBound + (scrollingDown ? Self.ahead : Self.behind))
        let kept = (near.lowerBound - Self.kept)..<(near.upperBound + Self.kept)
        let rendering = baseRenders.withLock {
            $0.near = near
            return $0.rendering
        }
        for (page, pageView) in pageViews.enumerated() {
            pageView.showsTiles = visible.contains(page) && zoomScale * pageView.traitCollection.displayScale > pageView.baseScale * 1.01
            if !kept.contains(page) { pageView.dropBase() }
            // The user waits for a visible page; a changed one keeps its old base image until the new one is there
            if visible.contains(page), pageView.needsBase, !pageView.showsTiles,
               !rendering.contains(page) {
                renderBase(page)
            }
        }
        let ahead = scrollingDown ? Array(visible.upperBound..<near.upperBound) : (near.lowerBound..<visible.lowerBound).reversed()
        let behind = scrollingDown ? (near.lowerBound..<visible.lowerBound).reversed() : Array(visible.upperBound..<near.upperBound)
        // ponytail: two queued at most, so that scrolling on replaces them soon; a page whose job
        // starts just as the queue is replaced may be rendered twice
        let busy = baseRenders.withLock { $0.rendering }
        let next = Array((Array(visible) + ahead + behind).filter {
            pageViews.indices.contains($0) && pageViews[$0].needsBase && !busy.contains($0)
        }.prefix(2))
        EngineThread.shared.whenIdle(next.map { renderBaseJob($0) })
    }

    private func renderBase(_ page: Int) {
        baseRenders.withLock { _ = $0.rendering.insert(page) }
        EngineThread.shared.async(renderBaseJob(page, claimed: true))
    }

    /// Renders a page's base image on the engine's thread unless it is no longer near (scrolled
    /// past); `claimed`: the page is in `rendering` already.
    private func renderBaseJob(_ page: Int, claimed: Bool = false) -> () -> Void {
        let pageView = pageViews[page]
        let version = pageView.version
        let (width, height) = pageView.baseSize
        return { [weak self, document, baseRenders] in
            let start = baseRenders.withLock {
                guard $0.near.contains(page) else {
                    if claimed { $0.rendering.remove(page) }
                    return false
                }
                return claimed || $0.rendering.insert(page).inserted
            }
            guard start else { return }
            let image = render(document, page: page, pageWidth: width, pageHeight: height,
                               x: 0, y: 0, width: width, height: height, kind: "base")
            DispatchQueue.main.async {
                baseRenders.withLock { _ = $0.rendering.remove(page) }
                guard let self, self.pageViews.indices.contains(page), self.pageViews[page] === pageView else { return }
                pageView.setBase(image, version: version)
                self.updatePages()
            }
        }
    }

    /// Keeps only the visible pages' base images
    @objc func dropHiddenBases() {
        let visible = visiblePages
        for (page, pageView) in pageViews.enumerated() where !visible.contains(page) { pageView.dropBase() }
    }

    #if DEBUG
    private static var scrolledForChecks = false

    /// -EOScrollTo <page> scrolls to a page once it is laid out, for checks without touches
    func scrollForChecks() {
        let page = UserDefaults.standard.integer(forKey: "EOScrollTo")
        guard page > 0, pageViews.indices.contains(page), !Self.scrolledForChecks else { return }
        Self.scrolledForChecks = true
        let top = contentView.convert(pageViews[page].frame, to: self).minY - Self.gap
        setContentOffset(CGPoint(x: contentOffset.x, y: min(top, contentSize.height - bounds.height)), animated: true)
    }
    #endif
}
#endif
