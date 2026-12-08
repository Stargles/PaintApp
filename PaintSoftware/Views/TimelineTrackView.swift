import Combine
import SwiftUI
import UIKit

/// The scrollable per-layer cel rows, built in UIKit rather than pure SwiftUI gestures. The ruler above
/// them is `TimelineRulerStripView`, pinned outside the vertical scroll and driven from here.
///
/// SwiftUI's declarative `DragGesture`/`.exclusively`/`.highPriorityGesture` composition proved
/// unreliable here: gestures on small sibling views (the resize handles) sitting directly beside
/// another gesture-bearing sibling (the block body) inside a horizontally scrolling `ScrollView`
/// would begin, then silently stop receiving touch-moved events partway through a drag, with no
/// combination of minimumDistance/exclusivity/highPriorityGesture/scrollDisabled fixing it.
/// Real `UIGestureRecognizer`s don't have that problem — once one begins tracking a touch it
/// reliably keeps receiving updates for the rest of that touch's life, which is exactly what
/// `CanvasView`'s own pan/pinch/rotate handling already relies on. So the interactive parts of
/// the timeline (ruler scrub, block resize/reposition, gap tap-to-create) are implemented the
/// same way: one recognizer per row, deciding *at touch-down* which zone it's acting on and
/// sticking with that decision for the gesture's lifetime, with `require(toFail:)` making sure
/// a touch that starts on a block always wins over the enclosing ScrollView's own pan.
struct TimelineTrackView: UIViewRepresentable {
    @ObservedObject var canvasManager: CanvasManager
    var rowHeight: CGFloat
    /// The ruler pinned above these rows. It scrolls horizontally with them and not vertically, which is
    /// why it is a view of its own and not the top row of this one — see `TimelineRulerStripView`.
    /// Created by `AnimationTimeline` (through `TimelineRulerStripHost`) because SwiftUI places it, and
    /// driven from here because everything it shows — the zoom, the offset, the frame count — is this
    /// track's.
    let rulerStrip: TimelineRulerStripView
    /// Where the graph editor band's legend is kept — the track writes it from the same `Content` it
    /// draws the band out of, and the name column beside it draws it. See `GraphLegend`.
    let graphLegend: GraphLegend
    /// What a tap resolved to: which of the timeline's three menus, and the values needed to build
    /// it, so `AnimationTimeline` never has to re-derive anything from raw indices.
    ///
    /// This used to be three separate callbacks (`onRequestBlockMenu`/`onRequestGapMenu`/
    /// `onRequestLoopMenu`) driving three parallel `@State` triples on `AnimationTimeline` — one
    /// `Bool` + payload + anchor apiece, for what was structurally the same "a menu is open here"
    /// state three times over. That is what the owner meant by "these two menus are coded off of
    /// the same engine... make them into one": one request type in, one popover out.
    ///
    /// **`.block` carries the frame it was raised on, and that is not redundant with the playhead.**
    /// The menu only opens on a *second* tap that landed where the playhead already is
    /// (`handleTapOnCel`), so at that instant the two agree — which is what makes the owner's ruling
    /// hold, that both the playhead and the frame you tapped are right. They can then diverge: nothing
    /// stops `AnimationTimeline`'s playback timer, so a menu raised while the scene is playing watches
    /// `currentFrame` walk away from the block it is anchored over. Capturing the value here fixes the
    /// menu's frame to the one under the artist's finger for as long as it is up.
    ///
    /// **`.graphNode` is the fourth, and it is the same two-stage tap reaching a fourth surface** —
    /// TODO (38)(b). A first tap on a node focuses it and draws its bezier handles; a second tap on
    /// the node already focused raises this, which is where Delete lives now that a single tap no
    /// longer removes. It carries the channel as well as the frame because a band draws several
    /// curves and two of them may key the same frame, so `frame` alone does not name a node.
    enum MenuRequest: Equatable {
        case block(layerIndex: Int, celIndex: Int, frame: Int)
        case gap(layerIndex: Int, frame: Int)
        case loop(frame: Int)
        /// By `KeyframeTarget`, because the band a node sits on is a layer's or, since TODO (21)'s
        /// folder band, a folder's — and `AnimationTimeline`'s menu writes through the target-addressed
        /// funnels either way.
        case graphNode(target: KeyframeTarget, parameterID: String, frame: Int)
        /// A second tap on the picked sound clip (F4b). `frame` is the playhead when it opened, for `.block`'s
        /// reason: the menu's Split stays where the artist saw the playhead.
        case sound(clipID: UUID, frame: Int)
    }
    /// Carries the on-screen rect of the thing that was tapped — the block, the empty slot, the
    /// ruler column — in window coordinates, so `AnimationTimeline` can hang its popover off that
    /// rect instead of off the timeline panel as a whole.
    var onRequestMenu: (MenuRequest, CGRect) -> Void
    /// A vector block was dropped on a raster layer. The drop is *not* applied here — the timeline
    /// hands the request up so `AnimationTimeline` can ask about the rasterization first, and the
    /// answer comes back through `CanvasManager.moveCelToLayer(…, rasterizing: true)`.
    var onRequestRasterizeConfirm: (CanvasManager.CelDropRequest) -> Void

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = TimelineScrollView()
        // How far the track has to reach depends on how big it is — wide, for the endless track;
        // tall, because the content fills the viewport when the rows do not (see `relayout`). On the
        // first `relayout` it has neither, so re-lay-out the moment a size arrives, and again on
        // rotation, a Split View resize or a drag of the panel's own grab handle.
        scrollView.onSizeChange = { [weak coordinator = context.coordinator] in coordinator?.relayout() }
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.isDirectionalLockEnabled = true
        scrollView.delaysContentTouches = false
        scrollView.delegate = context.coordinator
        // **Named for `ActionRecorder`, and that is the only thing a name does here** — nothing in
        // the app reads `UIGestureRecognizer.name`, and `WindowEventTap.rescanRecognizers` discovers
        // recognizers by walking the window for named ones. Naming them is a stored-property write
        // at creation and free when the recorder is off, and without it a capture of the timeline is
        // blind to exactly the gestures the timeline's own bugs are about: TODO (39)(c)'s trace
        // carries `grNames` per touch and not one recogniser transition, because every named
        // recogniser in this app was a `canvas.*` one.
        scrollView.panGestureRecognizer.name = "timeline.scroll"

        let content = UIView()
        scrollView.addSubview(content)

        context.coordinator.scrollView = scrollView
        context.coordinator.contentView = content

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleZoomPan(_:)))
        pinch.name = "timeline.pinch"
        pinch.delegate = context.coordinator
        content.addGestureRecognizer(pinch)
        context.coordinator.pinchRecognizer = pinch

        context.coordinator.relayout()
        return scrollView
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        context.coordinator.canvasManager = canvasManager
        context.coordinator.rowHeight = rowHeight
        context.coordinator.onRequestMenu = onRequestMenu
        context.coordinator.onRequestRasterizeConfirm = onRequestRasterizeConfirm
        // **The second `UIViewRepresentable` a canvas pass drives, and the first one nobody had
        // ever timed.** `CanvasView.updateUIView` has been a named row since `PlaybackTrace`
        // existed; this one runs in the same SwiftUI pass, off the same `@Published` writes, and
        // was inside the report's unattributed remainder in every measurement taken so far.
        PlaybackTrace.span(.timelineTrack) { context.coordinator.relayout() }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(canvasManager: canvasManager, rulerStrip: rulerStrip, graphLegend: graphLegend)
    }

    @MainActor
    final class Coordinator: NSObject {
        /// **Reassigned on every `updateUIView`, which is why the `didSet` is here.** A new document
        /// is a new `CanvasManager` object, and the thumbnail subscription below is the coordinator's
        /// only way of hearing that a tile changed — left pointed at the old manager it would go
        /// quiet for the life of the new document, and nothing would say so, because the track would
        /// keep laying itself out correctly in every other respect.
        var canvasManager: CanvasManager {
            didSet {
                guard canvasManager !== oldValue else { return }
                observeThumbnailInstalls()
                declareGraphDrag()
            }
        }
        var rowHeight: CGFloat = 34
        var onRequestMenu: ((MenuRequest, CGRect) -> Void)?
        var onRequestRasterizeConfirm: ((CanvasManager.CelDropRequest) -> Void)?

        weak var scrollView: UIScrollView?
        weak var contentView: UIView?
        /// The track's pinch, kept so a gesture's end can ask whether *every* zoom recognizer —
        /// this one and the strip's — has finished (`endZoomGestureIfAllEnded`).
        weak var pinchRecognizer: UIPinchGestureRecognizer?

        /// **The zoom and its limits: `TimelineZoomGesture` holds the zoom inside
        /// `TimelineKeyMarkers.pixelsPerFrameRange`, and the range lives there, not here.** The
        /// key-marker collapse threshold is a *relationship* to the floor of that range, and this file
        /// is not compiled into `PaintSoftwareUITests`, so a test asserting the relationship against
        /// a `10.5` re-typed on the test's side would be green forever.
        private(set) var pixelsPerFrame: CGFloat = TimelineKeyMarkers.basePixelsPerFrame

        /// The ruler pinned above the rows. Driven from `relayout`, `movePlayhead`,
        /// `refreshBakeIndication` and `scrollViewDidScroll`, which are the four places this track's
        /// zoom, extent, playhead, bake state and scroll offset change.
        private let rulerStrip: TimelineRulerStripView
        /// TODO (38)(a)'s frame gridlines. `contentView`'s first subview — see its own doc for why
        /// that ordering is the point.
        private let gridlinesView = TimelineGridlinesView()
        private var rowViews: [TimelineRowView] = []
        private var folderRowViews: [TimelineFolderRowView] = []
        /// The shot's sound rows (F4b), below the layer rows — a pool like the other two kinds of row.
        private var soundRowViews: [TimelineSoundRowView] = []
        private let playheadView = TimelinePlayheadView()
        /// The graph editor band. One, not a pool: the owner ruled exactly one is open at a time.
        private let graphBandView = TimelineGraphBandView()

        /// Which `layers` index each laid-out track row belongs to, the strip a drop on it counts as
        /// landing in, and how tall the row itself is — recorded on every `relayout` so a drag can
        /// turn a finger's y into a target layer and hang its ghost at that row's size. Folder rows
        /// are absent by construction: a folder is a summary of its children and has no track of its
        /// own to drop a block onto.
        /// Per layer row: the strip a drop on it resolves from (`minY`/`maxY`, `dropBand`), and where
        /// the block it would land on actually is (`blockTop`/`height`). **Two things, since D2** —
        /// they were one while every row was its blocks and nothing else, and the graph editor band
        /// is the first row content that no cel can be dropped onto. Deriving the second from the
        /// first is what put the drag ghost up to 96 pt away from the finger holding it.
        private var layerRowGeometry: [(layerIndex: Int, minY: CGFloat, maxY: CGFloat,
                                        blockTop: CGFloat, height: CGFloat)] = []

        /// The block currently picked up, if any. See `BlockDrag`.
        private var blockDrag: BlockDrag?
        private let dragGhostView = CelBlockView()
        private let dropIndicatorView = TimelineDropIndicatorView()

        private let graphLegend: GraphLegend

        init(canvasManager: CanvasManager, rulerStrip: TimelineRulerStripView, graphLegend: GraphLegend) {
            self.canvasManager = canvasManager
            self.rulerStrip = rulerStrip
            self.graphLegend = graphLegend
            super.init()
            observeThumbnailInstalls()
            declareGraphDrag()
            // The strip outlives this coordinator (it belongs to `AnimationTimeline`, which rebuilds the
            // track whenever the panel is collapsed and expanded again), so every closure is assigned
            // afresh here rather than added to: a second coordinator replaces the first's wiring.
            rulerStrip.onScrub = { [weak self] frame in self?.canvasManager.goToFrame(frame) }
            rulerStrip.onNumberTap = { [weak self] frame, columnRect in
                self?.onRequestMenu?(.loop(frame: frame), columnRect)
            }
            rulerStrip.zoomHandler = { [weak self] recognizer in self?.handleZoomPan(recognizer) }
        }

        /// **A node or handle drag is a drag a held finger qualifies** (`ModifierHold`): live from its
        /// touch-down until that touch lifts.
        private func declareGraphDrag() {
            canvasManager.modifierHold.register(self) { [weak self] _ in
                guard let self, let touch = self.graphBandTouch, self.graphBandDrag?.takesAxisLock == true else {
                    return false
                }
                return touch.phase != .ended && touch.phase != .cancelled
            }
        }

        /// Holds the `thumbnailInstalled` subscription. One, replaced rather than added to, so a
        /// coordinator that outlives several documents does not accumulate sinks pointed at managers
        /// nobody is looking at.
        private var thumbnailSubscription: AnyCancellable?

        /// **The tile's route to the screen now that it does not travel by SwiftUI pass.**
        ///
        /// PERFORMANCE.md §18.6: installing a thumbnail writes a `ThumbnailTile` reference cell
        /// rather than `@Published layers`, so nothing republishes, `updateUIView` does not run, and
        /// `relayout()` is never called. This is what runs instead, and it is deliberately the
        /// smallest thing that can be correct — one `UIImageView.image` on the block that owns the
        /// cel.
        private func observeThumbnailInstalls() {
            thumbnailSubscription = canvasManager.thumbnailInstalled
                .sink { [weak self] location in self?.applyInstalledThumbnail(location) }
        }

        /// Repaints the one block whose tile changed, reading the tile **from the document** rather
        /// than from anything carried in the notification — so what lands on screen is what
        /// `CanvasManager.layers` says it is, and a signal that arrives after a second install cannot
        /// paint the older of the two pictures.
        ///
        /// Silent when the cel has no block view: the row may not be laid out yet, or the layer may be
        /// inside a collapsed folder. That is not a hole, because the rebuild branch of `relayout()`
        /// paints every block it creates from `cel.thumbnail` — a block that misses this call is
        /// current the moment it exists.
        private func applyInstalledThumbnail(_ location: CanvasManager.CelLocation) {
            guard let layerIndex = canvasManager.layers.firstIndex(where: { $0.id == location.layerID }),
                  let cel = canvasManager.layers[layerIndex].cels
                      .first(where: { $0.id == location.celID }),
                  let row = rowViews.first(where: { $0.layerID == location.layerID })
            else { return }
            PlaybackTrace.span(.timelineTilePaint) {
                row.setThumbnail(cel.thumbnail, forCel: location.celID)
            }
        }

        // MARK: - Two-finger zoom and pan

        /// Non-nil from the first of this gesture's recognizers beginning until the last has ended: the
        /// frame that was under the fingers when they landed, and the zoom they landed at. Held for the
        /// gesture's life so it is *one* gesture however many recognizers speak for it.
        private var zoomGesture: TimelineZoomGesture?
        /// The pinch's scale since the fingers landed; 1 while only a pan is speaking.
        private var zoomScale: CGFloat = 1

        /// **Every recognizer that zooms or pans the track — this track's pinch, and the pinch and
        /// two-finger pan on the ruler strip — comes through here**, and what it does is the canvas's own
        /// rule (`ViewportAnchor`): the frame under the fingers when they landed stays under their
        /// *centroid* as it travels and as they spread, so a pinch that also moves sideways zooms and
        /// pans at once. The arithmetic is `TimelineZoomGesture`'s; this is the recognizers and the
        /// scroll view.
        ///
        /// **The track's scroll view stands down while a gesture is live**, because two writers of one
        /// scroll offset is a fight: its own pan sets the offset from where *it* began, this sets it
        /// from the frame under the fingers, and whichever ran last in an event would win. The pinch
        /// recognises alongside the scroll view's pan (`shouldRecognizeSimultaneouslyWith` below) so a
        /// pinch that begins after the fingers have already started scrolling is not refused, and is
        /// the only writer from then on.
        @objc func handleZoomPan(_ recognizer: UIGestureRecognizer) {
            guard let scrollView else { return }
            switch recognizer.state {
            case .began:
                if zoomGesture == nil {
                    zoomGesture = TimelineZoomGesture(fingersInViewportX: fingersInViewportX(recognizer, in: scrollView),
                                                      contentOffsetX: scrollView.contentOffset.x,
                                                      pixelsPerFrame: pixelsPerFrame)
                    updateScrollEnabled()
                }
            case .changed:
                // A lifting finger can still produce one more `.changed` as the recogniser collapses
                // from two touches to one, and that frame is not an intentional move.
                guard recognizer.numberOfTouches >= 2, let gesture = zoomGesture else { return }
                // Read before anything moves: `location(in:)` on the scroll view answers in its own
                // bounds, which are the offset we are about to change.
                let fingers = fingersInViewportX(recognizer, in: scrollView)
                if let pinch = recognizer as? UIPinchGestureRecognizer { zoomScale = pinch.scale }
                let zoom = gesture.pixelsPerFrame(scale: zoomScale)
                if zoom != pixelsPerFrame {
                    pixelsPerFrame = zoom
                    relayout()
                }
                scrollView.contentOffset.x = gesture.contentOffsetX(
                    pixelsPerFrame: zoom,
                    fingersInViewportX: fingers,
                    contentWidth: scrollView.contentSize.width,
                    viewportWidth: scrollView.bounds.width)
            case .ended, .cancelled:
                endZoomGestureIfAllEnded()
            default:
                break
            }
        }

        /// Where the fingers are measured from the track's visible left edge — the space
        /// `TimelineZoomGesture` works in. `location(in:)` answers in the scroll view's own coordinates
        /// whichever view the recogniser is on (the ruler strip's included), and a scroll view's origin
        /// *is* its content offset, so the offset comes off.
        private func fingersInViewportX(_ recognizer: UIGestureRecognizer, in scrollView: UIScrollView) -> CGFloat {
            recognizer.location(in: scrollView).x - scrollView.contentOffset.x
        }

        /// The gesture is over when no zoom recognizer is mid-gesture: fingers rarely lift in step, and
        /// the pan and the pinch each end on their own event.
        private func endZoomGestureIfAllEnded() {
            let recognizers: [UIGestureRecognizer] = [pinchRecognizer].compactMap { $0 } + rulerStrip.zoomRecognizers
            guard !recognizers.contains(where: { $0.state == .began || $0.state == .changed }) else { return }
            zoomGesture = nil
            zoomScale = 1
            updateScrollEnabled()
        }

        /// **The one place the scroll view is switched on and off**, so a pinch ending cannot re-enable
        /// scrolling under a block the artist still has in hand, nor a block drag ending under a pinch.
        private func updateScrollEnabled() {
            scrollView?.isScrollEnabled = blockDrag == nil && zoomGesture == nil
        }

        /// **How many frames the track lays out, which is deliberately more than the scene holds**: at
        /// least the scene's own length, and always two further screenfuls past the right edge of
        /// whatever is currently scrolled into view. The timeline therefore has no end to run into —
        /// scroll right and empty slots keep arriving, so a drawing can be added out beyond the last
        /// one and the scene grows to meet it (`addCel`, and `contentEndFrame` follows the cels).
        ///
        /// **The rule itself is `TimelineTrackExtent.displayedFrameCount`, and it is there rather than
        /// here so the fast tier can read it.** It is what answers the obvious objection to TODO (50)
        /// deleting the stored scene length: the scene is only a floor, and the look-ahead is what is
        /// normally binding, so a short document still has empty track to drop a block into.
        private func displayedFrameCount(for scrollView: UIScrollView) -> Int {
            TimelineTrackExtent.displayedFrameCount(contentEndFrame: canvasManager.contentEndFrame,
                                                    contentOffsetX: scrollView.contentOffset.x,
                                                    viewportWidth: scrollView.bounds.width,
                                                    pixelsPerFrame: pixelsPerFrame)
        }

        /// The frame count the current subview layout was built for, so scrolling only re-lays-out
        /// when the track actually has to grow rather than on every delegate callback.
        private var laidOutFrameCount = 0

        /// What the laid-out track was built from.
        ///
        /// **It used to be held alongside the thumbnails its addresses named, and is not any more.**
        /// The tile left the key in PERFORMANCE.md §18.6, taking the ABA hazard — and the
        /// retain-until-the-key-is-dropped idiom that closed it — with it.
        private var laidOutKey: TimelineLayoutKey?

        /// Re-lays-out the track, or does nothing if nothing it draws has moved.
        ///
        /// **The gate is the point.** This runs on every `updateUIView`, which is every SwiftUI pass,
        /// and `CanvasManager` republishes on far more than a timeline edit — so most calls used to
        /// redo work whose result was identical to what was already on screen. `TimelineLayoutKey`
        /// carries the argument; `SandwichKey` and `InterpolationPreviewKey` are the same idiom, and
        /// this is its third use.
        ///
        /// **`currentFrame` is deliberately not in the key**, and gets `movePlayhead()` instead. A
        /// scrub moves the playhead and nothing else on the track — no block changes size, position
        /// or picture — so keying on it would make the key move on every tick of the one gesture that
        /// drives this function hardest (`onScrub` fires on every `.changed` sample, unthrottled).
        /// The fast path assigns two frames and no view is redrawn.
        func relayout() {
            guard let scrollView, let contentView else { return }

            let laidOutCount = displayedFrameCount(for: scrollView)
            let totalWidth = max(CGFloat(laidOutCount) * pixelsPerFrame, scrollView.bounds.width)
            let layers = canvasManager.layers
            // Same row order the layer panel and the pinned name column use — folder headers
            // included, collapsed folders' children omitted — then the shot's sound rows below them
            // (`timelineRows`, FILM_AND_SOUND.md §3.3), which the layer panel never lists.
            let stackRows = canvasManager.timelineRows
            // The graph editor band is part of its row's *height* rather than a view laid out beside
            // the rows, which is what stops the pinned name column and this track disagreeing about
            // where the row below it starts — `TimelineRowLayout.make`'s whole reason, and
            // KEYFRAMES.md §11.2's seam. Both halves ask `CanvasManager.graphBandExpansion`.
            let layout = TimelineRowLayout.make(rows: stackRows,
                                                rowHeight: rowHeight,
                                                expansion: canvasManager.graphBandExpansion)
            // **The content fills the viewport when the rows do not reach the bottom of it**, and
            // that one line is both halves of the reported dead area. The scroll view's own subview
            // is what a touch below the last row lands on, so sizing it to `contentHeight` left the
            // panel's lower strip outside the track entirely — no horizontal scroll, no pinch — and
            // `gridlinesView`, which takes this same extent, stopped ruling at the same edge. The
            // *rows* keep their natural positions either way: they are placed from `layout`, which
            // knows nothing about this.
            let totalHeight = layout.contentHeight(filling: scrollView.bounds.height)

            // Timed: it is O(layers x cels). It used to read every cel's thumbnail address too,
            // which is what made installing one tile raise a whole-track rebuild; §18.6 took the tile
            // out of the key and gave it `applyInstalledThumbnail` instead.
            let built = PlaybackTrace.span(.timelineKey) {
                TimelineLayoutKey.make(
                    canvasManager: canvasManager,
                    stackRows: stackRows,
                    pixelsPerFrame: pixelsPerFrame,
                    displayedFrameCount: laidOutCount,
                    contentWidth: totalWidth,
                    contentHeight: totalHeight,
                    rowHeight: rowHeight,
                    drag: blockDrag.map {
                        TimelineLayoutKey.DragKey(celID: $0.celID,
                                                  sourceLayerIndex: $0.sourceLayerIndex,
                                                  targetLayerIndex: $0.targetLayerIndex,
                                                  targetStartFrame: $0.targetStartFrame,
                                                  frameCount: $0.frameCount)
                    })
            }
            // Nothing the track draws has moved. Take the playhead's cheap path and leave every view,
            // every accessibility identifier and the ruler's CoreText exactly as they are.
            if built == laidOutKey {
                movePlayhead(totalHeight: totalHeight)
                // The band's window is not in the key (see `updateGraphBandViewport`), so it is
                // refreshed on this path as well as from `scrollViewDidScroll`. Both are needed and
                // neither subsumes the other: a plain scroll raises no SwiftUI pass, and the first
                // pass after the scroll view has a width raises no scroll event.
                updateGraphBandViewport()
                updateSoundRowsViewport()
                // **Which frames are baked is not in the key either, and deliberately so** — see
                // `refreshBakeIndication`. This is the path a stroke's own pass takes, since a dab
                // moves no cel id, start or length: the artist's frame goes unbaked here, in the same
                // pass that dirtied it.
                refreshBakeIndication()
                return
            }
            // **Everything past the key check, as one row.** This is the branch the cheap path
            // above exists to avoid — every row view, every block, the ruler's CoreText. Installing a
            // thumbnail used to raise it, because a tile's address was in the key; §18.6 moved that
            // to `applyInstalledThumbnail`, which touches one `UIImageView`.
            PlaybackTrace.span(.timelineRebuild, value: stackRows.count) {
                laidOutKey = built
                laidOutFrameCount = laidOutCount
                // The name column's legend names what this pass draws, so it is told here — in the one
                // branch where the band's content can have changed — and not asked for again by a view.
                graphLegend.show(built.graphBand)

                contentView.frame = CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight)
                if scrollView.contentSize != contentView.frame.size {
                    scrollView.contentSize = contentView.frame.size
                }

                // **Inserted at index 0, ahead of every other subview added below**, so it is the one
                // thing every one of them — every row, the graph band — is drawn over rather than
                // under. The ruler strip rules its own copy at its own height.
                if gridlinesView.superview == nil {
                    contentView.insertSubview(gridlinesView, at: 0)
                }
                gridlinesView.frame = CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight)
                gridlinesView.frameCount = laidOutCount
                gridlinesView.pixelsPerFrame = pixelsPerFrame
                gridlinesView.setNeedsDisplay()

                // The ruler is the strip pinned above these rows, and it is drawn from the same key: it
                // changes exactly when the zoom, the extent, the loop range or the frame rate does.
                rulerStrip.layout(contentWidth: totalWidth, frameCount: laidOutCount,
                                  pixelsPerFrame: pixelsPerFrame, framesPerSecond: built.framesPerSecond,
                                  loopRange: built.loopRange)
                rulerStrip.setContentOffsetX(scrollView.contentOffset.x)

                // Split the presented rows into the two kinds of track, each drawn from its own pool.
                let layerEntries = stackRows.enumerated().compactMap { position, row in
                    row.layerIndex.map { (position: position, layerIndex: $0) }
                }
                let folderEntries = stackRows.enumerated().compactMap { position, row in
                    row.folderID.map { (position: position, folderID: $0) }
                }

                while rowViews.count < layerEntries.count {
                    let row = TimelineRowView()
                    row.coordinator = self
                    // **By pool slot, not by layer**, and deliberately: the pool slot is the one thing
                    // about a row view that never moves, so a capture can say *which view* a touch
                    // reached and whether the same view is still there a minute later. Which layer that
                    // slot is currently showing changes on every reorder, and naming it that would make
                    // two lines in a trace incomparable. See `makeUIView` for what a name buys.
                    row.nameRecognizers(poolSlot: rowViews.count)
                    contentView.addSubview(row)
                    // **This is called once per row view ever created and UIKit has no un-require API,
                    // and it still does not accumulate.** Two investigations of TODO (39)(c) reached
                    // the opposite conclusion from the same two facts, so the measurement is written
                    // down rather than left to be re-derived: `_failureRequirements` is a **weak** set
                    // that deduplicates, and `UIGestureRecognizer` does not retain its action target,
                    // so a row that leaves the pool below takes its recogniser and its entry with it.
                    // `TimelineGestureArbitrationLogicTests` pins that through public API — it goes red
                    // if a future UIKit starts retaining, which is the day this *would* become a leak.
                    scrollView.panGestureRecognizer.require(toFail: row.panRecognizer)
                    rowViews.append(row)
                }
                while rowViews.count > layerEntries.count {
                    rowViews.removeLast().removeFromSuperview()
                }

                layerRowGeometry = []
                for (slot, entry) in layerEntries.enumerated() {
                    let row = rowViews[slot]
                    // **The row view gets the block half of its height, not the whole row.** A cel
                    // block's rect and the key-marker band's origin are both measured from this view's
                    // own `bounds.height` (`TimelineRowView.update`), so handing it the expanded height
                    // would stretch every thumbnail down across the curves and slide the key diamonds to
                    // the bottom of the band instead of onto the blocks they annotate. The band is a
                    // sibling in `contentView`, hung directly under this frame.
                    let height = layout.blockHeight(ofRow: entry.position)
                    row.frame = CGRect(x: 0, y: layout.y(ofRow: entry.position), width: totalWidth, height: height)
                    row.layerIndex = entry.layerIndex
                    row.layerID = layers[entry.layerIndex].id
                    row.pixelsPerFrame = pixelsPerFrame
                    row.isCurrentLayer = (entry.layerIndex == canvasManager.currentLayerIndex)
                    // Set before `update`, which is what applies it: the block being dragged is drawn by
                    // the ghost following the finger, so the copy still sitting in the row is hidden
                    // rather than reading as two copies of the same drawing.
                    row.hiddenCelID = (blockDrag?.sourceLayerIndex == entry.layerIndex) ? blockDrag?.celID : nil
                    // Also set before `update`: only the row the ghost is currently over previews making
                    // room for it (see `TimelineRowView.dragDisplacements`). A row the drag has since
                    // moved off simply gets nil here and its blocks ease back on their own, the same way
                    // they eased aside — no separate "undo the preview" path needed.
                    row.dragPreview = (blockDrag?.targetLayerIndex == entry.layerIndex) ? blockDrag : nil
                    // **Taken from the key rather than re-read off the layer, and that is the point.**
                    // §10's standing hazard here is a marker whose input is not in `TimelineLayoutKey`:
                    // the gate above early-returns whenever the key is unchanged, so such a marker would
                    // draw once and never move again — silently, which is the family
                    // `InterpolationPreviewKey` has been bitten by four times. Reading the value *out of*
                    // the key makes "drawn from" and "keyed on" the same array by construction instead of
                    // by two people remembering to keep them in step. `trackMarkers` is built parallel
                    // to `tracks`, over the same filtered enumeration of `stackRows`, so the slot lines up.
                    row.update(cels: layers[entry.layerIndex].cels,
                               displayedFrameCount: laidOutCount,
                               markers: built.trackMarkers.indices.contains(slot)
                                   ? built.trackMarkers[slot] : .none,
                               // Out of the key, for the markers' reason: a ghost drawn from a
                               // value the key does not carry would draw once and never move.
                               ghosts: built.trackGhosts.indices.contains(slot)
                                   ? built.trackGhosts[slot] : [])
                    // **Where a drop resolves and where its ghost is drawn are recorded separately, and
                    // that is the fix rather than an accident of naming.** `layoutDragChrome` used to
                    // place the ghost at `minY + gap/2`, i.e. derived from the strip — true only while a
                    // row was its blocks and nothing else. `dropBand` now stops with the blocks and
                    // splits a graph editor band with the row below (see its doc), so the strip's top is
                    // no longer the block's top and reading one off the other puts the ghost half a band
                    // out. `blockTop` is the row view's own frame origin, which is where a dropped cel
                    // will actually appear.
                    let strip = layout.dropBand(ofRow: entry.position)
                    layerRowGeometry.append((layerIndex: entry.layerIndex,
                                             minY: strip.minY,
                                             maxY: strip.maxY,
                                             blockTop: layout.y(ofRow: entry.position),
                                             height: height))
                }

                while folderRowViews.count < folderEntries.count {
                    let row = TimelineFolderRowView()
                    contentView.addSubview(row)
                    folderRowViews.append(row)
                }
                while folderRowViews.count > folderEntries.count {
                    folderRowViews.removeLast().removeFromSuperview()
                }

                for (slot, entry) in folderEntries.enumerated() {
                    let row = folderRowViews[slot]
                    // **The block half, for the layer rows' reason above**: the folder's summary bar
                    // and its marker band are both measured from this view's own `bounds.height`,
                    // and since TODO (21)'s folder band a folder row can be the expanded one — the
                    // full height would stretch the yellow bar down across the curves and slide the
                    // diamonds to the bottom of the band.
                    row.frame = CGRect(x: 0, y: layout.y(ofRow: entry.position), width: totalWidth,
                                       height: layout.blockHeight(ofRow: entry.position))
                    let childIndices = canvasManager.descendantLayerIndices(ofFolder: entry.folderID)
                    let cels = childIndices.flatMap { layers[$0].cels }
                    let span: ClosedRange<Int>? = cels.isEmpty
                        ? nil
                        : (cels.map(\.startFrame).min() ?? 0)...(cels.map(\.endFrame).max() ?? 0)
                    let folder = canvasManager.folders.first(where: { $0.id == entry.folderID })
                    row.update(span: span,
                               pixelsPerFrame: pixelsPerFrame,
                               isVisible: folder?.isVisible ?? true,
                               identifier: "timeline.folderTrack.\(folder?.name ?? entry.folderID.uuidString)",
                               // Out of the key, for the layer rows' reason above.
                               markers: built.folders.indices.contains(slot)
                                   ? built.folders[slot].markers : .none)
                }

                layoutGraphBand(content: built.graphBand, layout: layout, stackRows: stackRows,
                                totalWidth: totalWidth)

                layoutSoundRows(built.sound, stackRows: stackRows, layout: layout)

                movePlayhead(totalHeight: totalHeight)
                refreshBakeIndication()
            }
        }

        // MARK: - The baked-frame indication (RENDER.md §3.7)

        /// The baker this coordinator is listening to. `CanvasView.Coordinator.observedFrameBaker`'s
        /// twin, held weakly and compared by identity for its reason: `syncFrameBake` *replaces* the
        /// baker when the store's root moves — a different project, or the Render Resolution knob —
        /// and an observation installed once would be left on the discarded one, so the bar would
        /// freeze the moment the knob was touched.
        private weak var observedFrameBaker: FrameBaker?

        /// See `TimelineBakeBar.RefreshThrottle`.
        private var bakeRefreshThrottle = TimelineBakeBar.RefreshThrottle()

        /// **Recomputes the bar from the baker and hands it to the view.**
        ///
        /// ## Why this is not a `TimelineLayoutKey` field
        ///
        /// It is the obvious place — the key is where every other input the layout evaluates goes,
        /// and its doc says so in those words. It is also wrong here, for the reason that doc gives
        /// for leaving `currentFrame` out: *"nothing that moves faster than the layout does."* A
        /// per-frame baked set moves once per baked frame, which during a bake of a long document is
        /// hundreds of times a second, and the key is compared on **every** SwiftUI pass. Putting it
        /// in would make the gate that exists to stop the timeline re-laying-out itself the thing
        /// that guarantees it does — a full relayout per bake, one `NSAttributedString` per visible
        /// frame each time, which is the exact cost `TimelineLayoutKey` was introduced to remove.
        ///
        /// So this is `movePlayhead`'s treatment: its own path, called from both sides of the gate,
        /// touching one view. The difference from `movePlayhead` is that a bake finishing raises no
        /// SwiftUI pass at all, so it also needs `observeFrameFinished` below.
        ///
        /// **Metadata only on both paths.** `FrameBaker.isBaked` checks the dirty set, recorded key
        /// and shared store inventory under a short metadata lock. It performs no recipe mint,
        /// filesystem poll or decode while this O(scene length) walk paints the ruler. Actual
        /// read demand detects external cache loss; owned eviction updates the inventory at once.
        private func refreshBakeIndication() {
            guard contentView != nil else { return }
            syncBakeObservation()
            let baker = canvasManager.frameBaker
            let spans = TimelineBakeBar.unbakedSpans(frameCount: canvasManager.contentEndFrame) {
                baker.isBaked(atFrame: $0)
            }
            rulerStrip.updateBake(spans: spans, pixelsPerFrame: pixelsPerFrame)
        }

        /// Adopts whichever baker the manager currently holds.
        ///
        /// **Reading `canvasManager.frameBaker` is what instantiates it**, and that is safe from
        /// here for the same reason it is safe from `CanvasView`: the property is lazy so a bake
        /// directory is not created for every `CanvasManager` a logic-test run makes, and this is
        /// only reached once the track has a `contentView`, which is a document on screen.
        private func syncBakeObservation() {
            let baker = canvasManager.frameBaker
            guard observedFrameBaker !== baker else { return }
            observedFrameBaker = baker
            // The frame number is not used: a bake landing anywhere changes the bar, and the bar is
            // recomputed whole. What the callback carries that matters is *when* — and only a bake,
            // since a frame becoming resident in the ring changes nothing the bar draws.
            baker.observeFrameFinished(self) { [weak self] _, readiness in
                guard readiness == .baked else { return }
                self?.setNeedsBakeIndication()
            }
        }

        /// A frame landed. Refresh the bar, but no more than ten times a second.
        ///
        /// **Only the clearing half is throttled, and that asymmetry is the design rather than a
        /// consequence.** A frame going *unbaked* happens inside `syncDirty`, which runs in a
        /// SwiftUI pass, so `relayout` draws it in the same turn with no delay — the artist's stroke
        /// marks its frame at once. A frame going *baked* arrives here, on a callback that can fire
        /// hundreds of times a second while a long bake deduplicates. Alarm is immediate;
        /// reassurance settles in over a tenth of a second, which is the right way round.
        private func setNeedsBakeIndication() {
            guard bakeRefreshThrottle.request() else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + TimelineBakeBar.refreshInterval) {
                [weak self] in
                guard let self else { return }
                self.bakeRefreshThrottle.fired()
                self.refreshBakeIndication()
            }
        }

        /// **Hangs the graph editor band under the row it belongs to** — KEYFRAMES.md §11.3.
        ///
        /// **A sibling of the rows rather than a subview of one**, for two reasons that both bite.
        /// `TimelineRowView` measures its blocks and its key-marker band from its own
        /// `bounds.height`, so a band inside it would have to be subtracted back out at three call
        /// sites; and that row carries a pan, a tap and a 0.5 s long press which decide their zone
        /// from the touch's *x* alone, so a touch anywhere in the band would resolve to a cel body
        /// or a gap and drag a block the artist cannot see they are holding.
        ///
        /// **The `require(toFail:)` lives in the one-time block below, and that is the site because it
        /// is the one that runs exactly once.** Any drag inside the scroll content is eaten without it
        /// — §11.3's third silent failure. The two existing calls are also inside `relayout()` rather
        /// than in `makeUIView` (the ruler's behind its own `superview == nil` guard, a row's inside
        /// the pool-growth loop), and this one is the same shape: the band is added to `contentView`
        /// once per coordinator and is *hidden* rather than removed when the editor closes, so
        /// `graphBandView.superview == nil` is true exactly once. The recognizer's target is added in
        /// the same block for the same reason — a second `addTarget` would fire the handler twice per
        /// touch and open two undo brackets for one drag.
        ///
        /// **Drawn from `TimelineLayoutKey`'s copy, never re-read off the model**, which is
        /// `trackMarkers`' rule one screen up: `relayout()` early-returns on an unchanged key, so a
        /// curve fetched here instead of taken from the key would draw once and freeze.
        private func layoutGraphBand(content: TimelineGraphBand.Content?,
                                     layout: TimelineRowLayout,
                                     stackRows: [LayerStackRow],
                                     totalWidth: CGFloat) {
            guard let contentView else { return }
            guard let content,
                  let position = stackRows.firstIndex(where: { $0.keyframeTarget == content.target }),
                  layout.expansion(ofRow: position) > 0
            else {
                graphBandView.isHidden = true
                // A closed band holds no selection: it is view state that means nothing without the
                // surface it is drawn on, and a stale ref would come back naming a frame the artist
                // has since moved a key off. The focus goes the same way and for the same reason —
                // it is the selection's twin, and a band that reopened already focused would answer
                // the artist's *first* tap on that node with a menu.
                endGraphBandDrag(cancelled: true)
                graphBandSelection = []
                graphBandView.setSelection([])
                graphBandFocus = nil
                graphBandView.setFocus(nil)
                return
            }
            if graphBandView.superview == nil {
                contentView.addSubview(graphBandView)
                graphBandView.panRecognizer.name = "timeline.graphBand"
                graphBandView.panRecognizer.delegate = self
                graphBandView.panRecognizer.addTarget(self, action: #selector(handleGraphBandTouch(_:)))
                graphBandView.tapRecognizer.name = "timeline.graphBand.tap"
                graphBandView.tapRecognizer.addTarget(self, action: #selector(handleGraphBandTap(_:)))
                scrollView?.panGestureRecognizer.require(toFail: graphBandView.panRecognizer)
            }
            graphBandView.isHidden = false
            graphBandView.frame = CGRect(x: 0,
                                         y: layout.y(ofRow: position) + layout.blockHeight(ofRow: position),
                                         width: totalWidth,
                                         height: layout.expansion(ofRow: position))
            // The selection belongs to one row's channels, so it does not survive the band moving
            // to another — the ids would collide (two Blur layers both key `blur.radius`) and the
            // rings would land on a curve the artist never picked.
            if graphBandSelectionTarget != content.target {
                graphBandSelectionTarget = content.target
                graphBandSelection = []
                graphBandFocus = nil
            }
            // **The focus is pruned against what the band actually draws** — the held curves of a
            // drag in flight included, whose focus has followed its node off the document's frame.
            // Undo, a neighbour's drag and the node menu's own Delete can all take the focused node out
            // from under it, and a focus naming a frame no channel keys draws no handles while still
            // answering the next tap on that spot with a menu — the two-stage tap's first stage,
            // silently skipped.
            let shown = shownGraphBand(content)
            if let focus = graphBandFocus,
               shown.channels.first(where: { $0.parameterID == focus.parameterID })?
                   .curve.key(atFrame: focus.frame) == nil {
                graphBandFocus = nil
            }
            graphBandView.setSelection(graphBandSelection)
            graphBandView.setFocus(graphBandFocus)
            graphBandView.update(content: shown, pixelsPerFrame: pixelsPerFrame, visibleX: visibleBandX)
        }

        /// **The band's x window, in the track's own coordinates.**
        ///
        /// The band's frame starts at x 0 of `contentView`, and `contentView` sits at the origin of
        /// the scroll view's content, so a content x and a band x are the same number and the window
        /// is `contentOffset.x` plus a screenful. Only x: the band is 96 pt tall and its cost is
        /// entirely horizontal, so clipping it vertically would buy nothing and could only go wrong.
        ///
        /// Nil-safe by way of a zero-width range rather than an optional, because "no scroll view"
        /// is a state this view cannot draw in anyway — it is a subview of the scroll view's content.
        private var visibleBandX: ClosedRange<CGFloat> {
            guard let scrollView, scrollView.bounds.width > 0 else { return 0...0 }
            let minX = scrollView.contentOffset.x
            return minX ... (minX + scrollView.bounds.width)
        }

        /// **The band's scroll fast path**, and the second half of the clip that
        /// `TimelineGraphBand.sampling` is the first half of.
        ///
        /// Clipping the band to the viewport without redrawing it when the viewport moves would
        /// trade a slow band for a **blank** one, which is strictly worse. It is a redraw and
        /// nothing else — deliberately not a `relayout()`, and the viewport is deliberately not a
        /// field of `TimelineLayoutKey`: `scrollViewDidScroll` fires on every frame of a scroll and
        /// of a pinch's `contentOffset` correction, so keying on it would put a full re-layout of
        /// every row, every accessibility identifier and the ruler's scene-length CoreText loop on
        /// each of those ticks. That is `currentFrame`'s argument for `movePlayhead`, reached from
        /// the other axis, and the key's own doc states the rule it follows: nothing that moves
        /// faster than the layout goes in it.
        private func updateGraphBandViewport() {
            guard !graphBandView.isHidden, graphBandView.superview != nil else { return }
            graphBandView.setVisibleX(visibleBandX)
        }

        // MARK: - The graph editor's gestures — KEYFRAMES.md §11.4, stage D3

        /// One touch on the band, from touch-down to lift.
        ///
        /// **The channels are captured at `.began` and every tick resolves against *those*.** A live
        /// drag rewrites the same keys on every `.changed`, so composing this tick's translation onto
        /// last tick's document would make the key accelerate away from the finger — the same reason
        /// `BlockDrag` records where its block started rather than where it currently is.
        private struct GraphBandDrag {
            /// The row the band was on at touch-down — what every write of this drag is addressed
            /// to, a layer or a folder.
            let target: KeyframeTarget
            let start: CGPoint
            let channels: [TimelineGraphBand.Channel]
            /// Where the curves stop, captured with them — `Content.frameCount`. A tap past it adds
            /// nothing, because out there there is no drawn line to have aimed at.
            let frameCount: Int
            let bandHeight: CGFloat
            /// The keys being carried. Empty means the touch began on nothing, which is a marquee.
            let carried: Set<TimelineGraphBand.KeyRef>
            /// **The node the finger actually took**, as opposed to the set it carries. Nil for a
            /// marquee and for a handle drag.
            ///
            /// It exists for (38)(d): a group of nine dragged together has nine values changing and
            /// nine readouts would be noise, so the number is drawn for the one node under the
            /// finger. That is also the only one whose position the artist is steering.
            let grabbed: TimelineGraphBand.KeyRef?
            /// **The handle this drag is shaping**, or nil when it is moving nodes — (38)(b). A touch
            /// resolves to one or the other at touch-down (`TimelineGraphBand.grab`) and never
            /// changes its mind, which is this file's rule for every recogniser it owns.
            let handle: TimelineGraphBand.HandleRef?
            /// The captured selection/focus and current presentation, shared with logic controls.
            var progress: TimelineGraphBand.DragProgress
            /// **What a second finger held on the glass does to this drag** — TODO (166), keeping a node
            /// or a handle to one axis (`AxisLock`). Taken at touch-down, with the touch count that
            /// includes the dragging finger; a marquee never reads it, because a rubber band held to
            /// an axis would be a line.
            var axisLock: AxisLock
            /// Whether any write actually changed the document, so a drag that resolved to the frame
            /// and value it started on cancels its bracket instead of recording an empty undo step.
            /// Only a drag that writes as it goes sets it — a held drag holds its curves.
            var didWrite = false
            /// **What this drag holds off the document until the lift**, or nil for one that writes as it
            /// goes (a mix of kinds of channel). Decided at touch-down.
            var holding: GraphBandHold?
            /// Whether a finger held beside this drag means anything to it: a node or a handle is kept to
            /// one axis, a marquee is not (`axisLock`).
            var takesAxisLock: Bool { handle != nil || !carried.isEmpty }
        }
        /// **What a graph-band drag holds**, by the kind of channel it carries — TODO (154), (179). Each
        /// holds its curves off the document, so a tick redraws the band and the canvas and nothing else,
        /// and its lift writes them once, one step.
        private enum GraphBandHold {
            /// One subject's pose (`CanvasManager.graphBandEdit`): a live transform edit, the canvas
            /// re-posing its bands (`holdLivePose`).
            case pose
            /// A grade's own channels (`graphBandHoldsGrade`): the whole frame composited from them
            /// (`holdEffectCurves`).
            case grade
            /// Target channels — Opacity, Rotate's speed, Shake, a Parallax share
            /// (`graphBandHoldsChannels`, `holdChannelCurves`).
            case channels
            /// An animation group's pose channels (`graphBandHoldsGroupPose`, `holdGroupPose`): the cel's
            /// host draws it, or the whole frame where the compositor draws the canvas.
            case groupPose
        }
        private var graphBandDrag: GraphBandDrag?
        /// The touch the band accepted at touch-down (`shouldReceive`), so the drag's touch-count
        /// baseline can include it before the window's counter has heard of it —
        /// `ModifierHold.touchesDown(including:)`.
        private weak var graphBandTouch: UITouch?
        /// The marquee's standing selection, surviving between gestures so a set picked up by one
        /// drag can be moved by the next.
        private var graphBandSelection: Set<TimelineGraphBand.KeyRef> = []
        private var graphBandSelectionTarget: KeyframeTarget?

        /// **The node whose bezier handles are drawn, and therefore the node whose next tap opens a
        /// menu rather than focusing it** — TODO (38)(b), the state that makes the tap two-stage.
        ///
        /// Coordinator state rather than a field on `CanvasManager`, which is the opposite call from
        /// `isGraphChannelListOpen` and made on that property's own stated test: it lives on the
        /// model because it has a *rule* (a popover may not outlive the button it hangs off) that has
        /// to be pinnable. This has no such rule. It changes no pixel of the document, it is read by
        /// exactly one recogniser and one `draw(_:)` in this file, and it is cleared by the same two
        /// events that already clear `graphBandSelection` beside it — the band closing and the band
        /// changing layer. Every *decision* it takes part in is `TimelineGraphBand.grab` and
        /// `TimelineGraphBand.tap`, both of which take it as a parameter and are pinned in the fast
        /// tier.
        ///
        /// **It is also pruned against what the band draws**, in `layoutGraphBand`: an undo, a
        /// neighbour's drag or the menu's own Delete can take the node out from under it, and a focus
        /// naming a frame no channel keys would draw no handles while still eating the next tap's
        /// first stage.
        private var graphBandFocus: TimelineGraphBand.KeyRef?

        /// **The whole of D3's gesture, in `CurveEditor`'s grammar** — KEYFRAMES.md §11.4, which
        /// nominates that grammar and rules that what travels is the rules and the constants rather
        /// than the widget.
        ///
        /// - The key to grab is chosen once, at touch-down, from `startLocation` — so a drag that
        ///   passes near another key does not swap handles under the finger.
        /// - A **tap** is `!didMove && travel <= tapSlop` — *both*, and neither alone. `didMove` alone
        ///   is what `CurveEditor` warns against and is wrong for the same reason there and here: a
        ///   touch that began on empty band and travelled an inch never grabbed anything, so `didMove`
        ///   stays false there and treating that as a tap drops a key wherever the finger stopped.
        ///   The *translation* alone is wrong here and is not wrong in `CurveEditor`, because there
        ///   `didMove` is set only after a handle was grabbed while here it is set for the marquee
        ///   too: a drag that changes its mind and brings the finger back inside `tapSlop` resolves as
        ///   a tap **on the key it started from**, which removes it — a destructive edit made by a
        ///   gesture that was cancelled, and (the bracket being open by then) with no undo step.
        /// - The undo bracket opens on the first real movement, not on touch-down.
        ///
        /// **Arbitration, in full.** The scroll view's pan `require(toFail:)`s this recogniser (see
        /// `layoutGraphBand`), so a touch the band claims belongs to the band — and `shouldReceive`
        /// below claims only a touch that lands on a node or a handle or may rubber-band, so any
        /// other is never offered to it and the scroll view pans from it (TODO (167)); the band is a
        /// sibling of the row pool and never a subview of a row, so a row's pan, tap and 0.5 s long
        /// press — which pick their zone from x alone and would read the band as a cel body — are on
        /// views this touch never reaches; the pinch is a two-touch recogniser on `contentView` and
        /// this is `numberOfTouchesRequired = 1`, the same coexistence `TimelineRulerView` already
        /// relies on; and the playhead, which lies *over* the band by §11.3's z-order ruling, is
        /// `isUserInteractionEnabled = false`, so a key hidden under 120 pt of blue is still grabbable.
        @objc func handleGraphBandTouch(_ gr: UILongPressGestureRecognizer) {
            let point = gr.location(in: graphBandView)
            switch gr.state {
            case .began:
                beginGraphBandTouch(at: point)
            case .changed:
                updateGraphBandTouch(at: point)
            case .ended:
                finishGraphBandTouch(at: point)
            case .cancelled, .failed:
                endGraphBandDrag(cancelled: true)
                // The restore inside is a document write like every other one in this file, so it
                // needs the same redraw. It is here rather than inside `endGraphBandDrag` because
                // `layoutGraphBand` — which `relayout()` calls — is itself one of that function's
                // callers, and a `relayout()` in there would re-enter the layout it is running under.
                relayout()
            default:
                break
            }
        }

        /// **What a touch at `point` on the band takes hold of** — the one arbitration, at touch-down,
        /// that `TimelineGraphBand.grab` carries, including the rule that a handle only beats the key it
        /// belongs to when it is strictly nearer, which is what stops a short handle at a pinched-out
        /// zoom making its own node ungrabbable. Asked by `shouldReceive`, to decide whether the band
        /// takes the touch, and again by `beginGraphBandTouch`, to decide what it takes.
        private func graphBandGrab(at point: CGPoint) -> TimelineGraphBand.Grab {
            guard let content = laidOutKey?.graphBand else { return .nothing }
            return TimelineGraphBand.grab(at: point, focused: graphBandFocus, channels: content.channels,
                                          pixelsPerFrame: pixelsPerFrame,
                                          bandHeight: graphBandView.bounds.height)
        }

        private func beginGraphBandTouch(at point: CGPoint) {
            guard let content = laidOutKey?.graphBand else { return }
            let height = graphBandView.bounds.height
            let grab = graphBandGrab(at: point)
            let hit: TimelineGraphBand.KeyRef?
            let handle: TimelineGraphBand.HandleRef?
            switch grab {
            case .handle(let ref): hit = nil; handle = ref
            case .key(let ref): hit = ref; handle = nil
            case .nothing: hit = nil; handle = nil
            }
            // Grabbing a member of the standing selection carries the whole of it, which is what makes
            // ask 6's *"select the keyframe nodes and move them"* two gestures rather than one
            // compound one. Grabbing anything else replaces the selection with just that key.
            let carried: Set<TimelineGraphBand.KeyRef>
            if let hit {
                carried = graphBandSelection.contains(hit) ? graphBandSelection : [hit]
            } else {
                carried = []
            }
            if let hit, carried == [hit] {
                graphBandSelection = [hit]
                graphBandView.setSelection(graphBandSelection)
            }
            // **The axes are frozen for the life of the drag** — see `TimelineGraphBandView.frozenAxes`.
            // Taken from the same `content.channels` the drag itself captures, so the axis the value
            // is computed through and the axis the dot is drawn through are one array.
            // `uniquingKeysWith` rather than `uniqueKeysWithValues`: the ids are distinct by
            // construction and a trap here would be a crash in a fingertip's path if they ever were
            // not.
            graphBandView.setFrozenAxes(Dictionary(content.channels.map { ($0.parameterID, $0.axis) },
                                                   uniquingKeysWith: { first, _ in first }))
            graphBandDrag = GraphBandDrag(target: content.target, start: point,
                                          channels: content.channels,
                                          frameCount: content.frameCount, bandHeight: height,
                                          carried: carried,
                                          grabbed: hit, handle: handle,
                                          progress: .init(selection: graphBandSelection, focus: graphBandFocus),
                                          axisLock: AxisLock(touchesDown: canvasManager.modifierHold.touchesDown(
                                              including: graphBandTouch)))
            // **A finger on a pose node is a live transform edit** (TODO (140)): the canvas re-poses
            // what the channel moves instead of re-rendering it per tick, and the baker waits for the
            // finger. At touch-down rather than at the first movement, so the bands are minted while
            // the finger settles and the drag's first tick already has them. Every other kind of
            // channel is held too (TODO (179)) — a grade's, a target's scalars, an animation group's —
            // and keeps the live pair.
            let grabbedIDs = Set(carried.map(\.parameterID) + [handle?.key.parameterID].compactMap { $0 })
            if let edit = canvasManager.graphBandEdit(target: content.target, parameterIDs: grabbedIDs) {
                canvasManager.beginLiveTransformEdit(edit)
                graphBandDrag?.holding = .pose
            } else if canvasManager.graphBandHoldsGrade(target: content.target, parameterIDs: grabbedIDs) {
                graphBandDrag?.holding = .grade
            } else if canvasManager.graphBandHoldsChannels(parameterIDs: grabbedIDs) {
                graphBandDrag?.holding = .channels
            } else if canvasManager.graphBandHoldsGroupPose(target: content.target, parameterIDs: grabbedIDs) {
                graphBandDrag?.holding = .groupPose
            }
        }

        /// - Parameter releasing: the finger is lifting, so the axis lock keeps what the last tick showed
        ///   (`AxisLock.releasing`) rather than re-reading a count the lift itself is changing.
        private func updateGraphBandTouch(at point: CGPoint, releasing: Bool = false) {
            guard var drag = graphBandDrag else { return }
            let raw = CGSize(width: point.x - drag.start.x, height: point.y - drag.start.y)
            let hadMoved = drag.progress.didMove
            guard drag.progress.advance(translation: raw) else { return }
            // **A finger held down anywhere keeps a node or a handle to one axis** (TODO (166)). The
            // lock sits in front of everything below, which reads `translation` and nothing else, so
            // neither the moves nor the handle shaping know it is there. A marquee is not held: a
            // rubber band kept to an axis is a line.
            let translation: CGSize
            if !drag.takesAxisLock {
                translation = raw
            } else if releasing {
                translation = drag.axisLock.releasing(raw)
            } else {
                translation = drag.axisLock.translation(
                    for: raw, touchesDown: canvasManager.modifierHold.touchesDown(including: graphBandTouch))
            }

            if !hadMoved {
                // One bracket for the whole drag, opened here rather than at touch-down: this is the
                // moment the gesture stops being a candidate tap. `writeGraphNodeCurve`'s stores record
                // nothing while a gesture snapshot is open, so the N writes below — one per channel
                // per tick — collapse into the single step `commitStructureGesture` records. A held drag
                // needs none: it writes once, at the lift, as one step of its own.
                if drag.holding == nil, !drag.carried.isEmpty || drag.handle != nil {
                    guard canvasManager.beginStructureGesture() else { return }
                }
            }
            graphBandDrag = drag

            // **A handle drag shapes one curve and moves no node** — (38)(b). It writes through the
            // same funnel, takes the same bracket, and touches neither the selection nor the readout:
            // the value the node holds has not changed, so a number that appeared here would be
            // answering a question (38)(d) did not ask.
            if let handle = drag.handle {
                let curves = drag.progress.shapeHandle(handle, in: drag.channels, translation: translation,
                                                      pixelsPerFrame: pixelsPerFrame, bandHeight: drag.bandHeight)
                graphBandDrag = drag
                showGraphBandProgress(drag.progress)
                carry(curves, of: drag)
                redrawGraphBand(after: drag)
                return
            }

            guard !drag.carried.isEmpty else {
                // **The box select is the touch's that may draw** (TODO (59)) — settled at
                // touch-down, by `shouldReceive` declining the rest, so a drag that reaches this
                // line is entitled to the rubber band.
                let rect = CGRect(x: drag.start.x, y: drag.start.y,
                                  width: translation.width, height: translation.height)
                graphBandView.setMarquee(rect)
                drag.progress.select(TimelineGraphBand.keys(in: rect, channels: drag.channels,
                                                           pixelsPerFrame: pixelsPerFrame,
                                                           bandHeight: drag.bandHeight))
                graphBandDrag = drag
                showGraphBandProgress(drag.progress)
                return
            }

            let curves = drag.progress.moveNodes(drag.carried, grabbed: drag.grabbed, in: drag.channels,
                                                translation: translation, pixelsPerFrame: pixelsPerFrame,
                                                bandHeight: drag.bandHeight)
            graphBandDrag = drag
            showGraphBandProgress(drag.progress)
            carry(curves, of: drag)
            redrawGraphBand(after: drag)
        }

        /// One complete presentation, including nil, replaces the preceding tick's chrome.
        private func showGraphBandProgress(_ progress: TimelineGraphBand.DragProgress) {
            graphBandSelection = progress.selection
            graphBandFocus = progress.focus
            graphBandView.setSelection(progress.selection)
            graphBandView.setFocus(progress.focus)
            graphBandView.setReadout(progress.readout)
        }

        /// **Hands one tick's curves on.** A held drag holds them off the document (`GraphBandHold`): a
        /// pose's re-poses the canvas's bands on the spot (`CanvasManager.holdLivePose`, TODO (154)), a
        /// grade's composites the whole frame from them (`holdEffectCurves`), a target's scalars move a
        /// host's alpha or the whole frame (`holdChannelCurves`), an animation group's is drawn by the
        /// cel's host (`holdGroupPose`) — and nothing else in the editor runs. Only a drag mixing kinds of
        /// channel writes as it goes, a SwiftUI pass over the editor a tick.
        private func carry(_ curves: [String: AnimationCurve], of drag: GraphBandDrag) {
            switch drag.holding {
            case .pose: canvasManager.holdLivePose(curves, of: drag.target)
            case .grade: canvasManager.holdEffectCurves(drag.target, curves)
            case .channels: canvasManager.holdChannelCurves(drag.target, curves)
            case .groupPose: canvasManager.holdGroupPose(curves, of: drag.target)
            case nil:
                let before = canvasManager.keyframeState(of: drag.target).marks
                if writeGraphBandCurves(curves, target: drag.target) { graphBandDrag?.didWrite = true }
                graphBandDrag?.progress.recordWrite(from: before, to: canvasManager.keyframeState(of: drag.target).marks)
            }
        }

        /// **Redraws the band for the tick just carried** — last, after the rings, the readout and the
        /// focus have followed the keys, so `layoutGraphBand`'s prune never sees a focus a frame
        /// behind its node. A held drag redraws the band alone; a written one takes the layout pass the
        /// document moved.
        private func redrawGraphBand(after drag: GraphBandDrag) {
            if drag.holding != nil {
                redrawHeldGraphBand()
            } else {
                relayout()
            }
        }

        /// Redraws the band alone, from the laid-out content and what a drag holds over it.
        private func redrawHeldGraphBand() {
            guard let content = laidOutKey?.graphBand else { return }
            graphBandView.update(content: shownGraphBand(content), pixelsPerFrame: pixelsPerFrame,
                                 visibleX: visibleBandX)
        }

        /// **What the band shows of `content`**: the held curves in place of the document's while a drag
        /// holds them (`CanvasManager.livePose`, TODO (154); `HeldGrade.curves`, `HeldChannelCurves`, a
        /// held group pose, TODO (179)), and `content` otherwise. Asked by every path that hands the band
        /// its content, so a layout pass that lands mid-drag — something else in the editor publishing —
        /// draws the finger's curves and not the document's.
        private func shownGraphBand(_ content: TimelineGraphBand.Content) -> TimelineGraphBand.Content {
            let held = canvasManager.liveEdit
            let curves: [String: AnimationCurve]?
            if let pose = held?.pose ?? held?.groupPose, content.target == .layer(id: pose.layerID) {
                curves = pose.curves
            } else if let grade = held?.grade, content.target == grade.target, !grade.curves.isEmpty {
                curves = grade.curves
            } else if let channels = held?.channelCurves, content.target == channels.target {
                curves = channels.curves
            } else {
                curves = nil
            }
            guard let curves else { return content }
            return content.holding(curves, contentEndFrame: canvasManager.contentEndFrame)
        }

        private func finishGraphBandTouch(at point: CGPoint) {
            updateGraphBandTouch(at: point, releasing: true)
            guard let drag = graphBandDrag else { return }
            let translation = CGSize(width: point.x - drag.start.x, height: point.y - drag.start.y)
            // **Closed here rather than in a `defer`, and that ordering is load-bearing.** A tap
            // writes through `setEffectParameterTrack`, which records **nothing** while a gesture
            // snapshot is open (`CanvasManager.setEffectParameterTrack`) — so a write that happened
            // before the bracket was dropped would land in the document with no undo step at all.
            // The predicate below now makes that state unreachable, since a tap implies no bracket
            // was ever opened; this makes it unreachable *twice*, which is what it is worth for an
            // edit whose failure mode is a silently unrecoverable deletion.
            endGraphBandDrag(cancelled: false)

            // Both halves, and neither alone — `TimelineGraphBand.isTap` carries the argument, and
            // is there rather than here so the fast tier can read it: this file is not compiled into
            // `PaintSoftwareUITests`, and the rule it used to spell inline was wrong for a year of
            // reading because it had been copied from a file where the flag means something else.
            guard TimelineGraphBand.isTap(didMove: drag.progress.didMove, translation: translation)
            else { return }

            resolveGraphBandTap(at: point, target: drag.target, channels: drag.channels,
                                frameCount: drag.frameCount, bandHeight: drag.bandHeight)
        }

        /// **A tap by a touch the drag recogniser was never offered** — TODO (167). In pencil-only mode
        /// a finger on empty band is declined at touch-down so the scroll view can pan from it, which
        /// takes with it the began/ended pair a tap used to be; this is the tap, resolved by the same
        /// function against the content as it is laid out now.
        @objc func handleGraphBandTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended, let content = laidOutKey?.graphBand else { return }
            resolveGraphBandTap(at: gr.location(in: graphBandView), target: content.target,
                                channels: content.channels, frameCount: content.frameCount,
                                bandHeight: graphBandView.bounds.height)
        }

        /// **What a tap at `point` does**, whichever recogniser it came from: focus a node, raise its
        /// menu, add a key to the curve it aimed at, or drop the selection.
        private func resolveGraphBandTap(at point: CGPoint, target: KeyframeTarget,
                                         channels: [TimelineGraphBand.Channel], frameCount: Int,
                                         bandHeight: CGFloat) {
            switch TimelineGraphBand.tap(at: point, channels: channels,
                                         focused: graphBandFocus,
                                         frameCount: frameCount,
                                         pixelsPerFrame: pixelsPerFrame, bandHeight: bandHeight) {
            case .focus(let ref):
                // **The first of the two stages, and what a single tap does instead of deleting** —
                // (38)(b). It writes nothing to the document: it puts the node's two bezier handles
                // on the band, which is what the artist adjusts the curve with, and it is the state
                // the *second* tap on the same node then reads to raise the menu.
                graphBandFocus = ref
                graphBandView.setFocus(ref)
            case .menu(let ref):
                // The second stage — `handleTapOnCel`'s contract exactly, on a fourth surface. The
                // popover is `AnimationTimeline`'s, anchored on the node's own column.
                onRequestMenu?(.graphNode(target: target,
                                          parameterID: ref.parameterID, frame: ref.frame),
                               graphBandView.nodeRectInWindow(ref, pixelsPerFrame: pixelsPerFrame))
            case .add(let parameterID, let frame, let value):
                guard var curve = channels.first(where: { $0.parameterID == parameterID })?.curve
                else { return }
                curve.setKey(AnimationCurve.Key(frame: frame, value: value))
                _ = writeGraphBandCurves([parameterID: curve], target: target)
                relayout()
            case .nothing:
                // A tap on genuinely empty band drops the selection, which is the only gesture that
                // can: a marquee that catches nothing does the same thing by the same route. It
                // drops the focus with it, because the handles are the focus made visible and
                // leaving them drawn over an empty selection would show a node still in hand.
                graphBandSelection = []
                graphBandView.setSelection([])
                graphBandFocus = nil
                graphBandView.setFocus(nil)
            }
        }

        /// Clears the live drag, and closes whatever it opened.
        ///
        /// **A cancelled drag that wrote as it went restores the curves it started from before
        /// dropping the bracket.** `cancelStructureGesture` throws the baseline away without
        /// recording, so leaving the model mid-drag would strand an edit the artist cannot undo — the
        /// one place where "record nothing" and "change nothing" have to be arranged separately. A
        /// pose drag held its curves instead, so its cancel lets them go and the document never moved.
        ///
        /// **And it restores the selection, which is the same restore and not a second one.** A drag
        /// rewrites the rings on every tick as well as the curves — deliberately, so a set dragged
        /// four frames right is still drawn around itself — so putting the curves back while leaving
        /// the rings on the moved frames leaves refs naming keys that no longer exist. The rings then
        /// draw nowhere, grabbing a member stops carrying the group, and nothing after this repairs
        /// it: `layoutGraphBand` clears the selection when the band changes layer, and never
        /// recomputes it. This is reachable with two fingers — a second touch cancels the recogniser
        /// mid-drag — so it is a state an artist can reach without meaning to.
        private func endGraphBandDrag(cancelled: Bool) {
            graphBandView.setMarquee(nil)
            // The readout is the drag's own chrome and belongs to nothing else — (38)(d). Cleared
            // here rather than in each of the three exits, so a cancelled drag cannot leave a number
            // hanging over a node that has gone back where it came from.
            // Thawed with the readout and for the same reason: both are the drag's own chrome, and a
            // frozen axis outliving its drag would leave the band drawn against a window the document
            // no longer justifies.
            graphBandView.setFrozenAxes([:])
            guard var drag = graphBandDrag else { return }
            graphBandDrag = nil
            drag.progress.end(cancelled: cancelled)
            showGraphBandProgress(drag.progress)
            // **The drag's live transform edit ends with the drag, however it ends.** A pose drag wrote
            // nothing while the finger was down (TODO (154)), so the lift is its one write — a single
            // undo step, or none for a drag that came back to where it began — committed before the
            // edit ends, so the bake the end releases is of the result. A cancel has nothing to put
            // back but the band, which was drawing the held curves. Only a drag that began one:
            // `layoutGraphBand` reaches here on every timeline layout while the band is shut, which a
            // Move-box drag's touch-down raises, and that edit is not this drag's to end.
            switch drag.holding {
            case .pose:
                if !cancelled { canvasManager.commitLivePose() }
                canvasManager.endLiveTransformEdit()
                if cancelled { redrawHeldGraphBand() }
            // Every other held drag the same way: the lift writes what it held as one step, a cancel
            // lets it go.
            case .grade:
                if cancelled {
                    canvasManager.revertHeldGrade()
                    redrawHeldGraphBand()
                } else {
                    canvasManager.commitHeldGrade()
                }
            case .channels, .groupPose:
                if cancelled {
                    canvasManager.revertHeldCurves()
                    redrawHeldGraphBand()
                } else {
                    canvasManager.commitHeldCurves()
                }
            case nil:
                break
            }
            guard drag.progress.didMove else { return }
            guard drag.holding == nil, !drag.carried.isEmpty || drag.handle != nil else { return }
            if cancelled {
                var restored: [String: AnimationCurve] = [:]
                for channel in drag.channels where drag.carried.contains(where: {
                    $0.parameterID == channel.parameterID
                }) || drag.handle?.key.parameterID == channel.parameterID {
                    restored[channel.parameterID] = channel.curve
                }
                _ = writeGraphBandCurves(restored, target: drag.target)
            }
            canvasManager.restoreUnkeyedMarks(drag.progress.consumedMarks, to: drag.target)
            if !cancelled && drag.didWrite && drag.progress.hasChanges {
                canvasManager.commitStructureGesture(label: .effectKeys)
            } else {
                // `recordStructureChange` records unconditionally, so a bracket that spanned no write
                // would put an undo step on the stack that undoes nothing.
                canvasManager.cancelStructureGesture()
            }
        }

        /// Writes a set of whole-curve replacements onto the band's row — a layer or, since TODO
        /// (21)'s folder band, a folder — each through the store its kind of channel lives in
        /// (`CanvasManager.writeGraphNodeCurve`, the node menu's own write).
        ///
        /// Each store records **nothing** while a gesture snapshot is open, which is what turns N
        /// channels × M ticks of a grade's marquee move into the one step `commitStructureGesture`
        /// writes.
        ///
        /// - Returns: whether anything changed, which is the input to that commit-or-cancel decision.
        @discardableResult
        private func writeGraphBandCurves(_ curves: [String: AnimationCurve],
                                          target: KeyframeTarget) -> Bool {
            var changed = false
            for (parameterID, curve) in curves
            where canvasManager.writeGraphNodeCurve(target: target, parameterID: parameterID, to: curve) {
                changed = true
            }
            return changed
        }

        /// The scrub fast path: everything a `currentFrame` change actually moves.
        ///
        /// Two view frames and one scalar. The ruler is **not** invalidated — it draws its labels and
        /// the loop band, neither of which depends on the playhead, and its `currentFrame` exists only
        /// so a tap can recognise "the number I tapped was already selected". A `setNeedsDisplay()`
        /// here would put the scene-length CoreText loop back on every scrub sample, which is most of
        /// what the gate was added to remove.
        private func movePlayhead(totalHeight: CGFloat) {
            guard let contentView else { return }
            if playheadView.superview == nil {
                playheadView.isUserInteractionEnabled = false
                contentView.addSubview(playheadView)
            }
            rulerStrip.setCurrentFrame(canvasManager.currentFrame)
            playheadView.frame = CGRect(
                x: TimelineKeyMarkers.columnX(frame: canvasManager.currentFrame, pixelsPerFrame: pixelsPerFrame),
                y: 0,
                width: pixelsPerFrame,
                height: totalHeight - 8
            )
            contentView.bringSubviewToFront(playheadView)
            // **And the graph band goes above the playhead, which reverses §11.3's z-order ruling
            // without giving up what that ruling was protecting.** D2 put the playhead in front
            // having looked at it, and recorded that a saturated 1.8 pt curve reads through 35 %
            // `systemBlue` perfectly well. **Screenshotted on 2026-08-30 with green (145°) and
            // orange (28°) drawn side by side under the column: the green survives and the orange is
            // a grey stub.** The judgement was made on one hue and generalised, and the two hues the
            // same compositing arithmetic puts next in line are red (8°) and violet (262°), the
            // second of which lands on the playhead's own colour rather than on grey.
            //
            // The objection to fronting the band was that it would cut the playhead column in two
            // with a gap where the curves are. That is not what happens, because the band is not a
            // panel: its background is white at `backgroundAlpha` **0.06**, so the column reads
            // through it essentially unchanged and only the 1.8 pt strokes and the key dots — a few
            // percent of the band's area — sit above the wash. That was screenshotted too: the
            // column runs unbroken from the ruler through the band to the row below. No hue can be
            // lost now because nothing is composited over a curve at all, which is what option 2
            // (redrawing the curves above the playhead inside its x range) would have bought for the
            // price of a second view kept in register with this one.
            if !graphBandView.isHidden, graphBandView.superview != nil {
                contentView.bringSubviewToFront(graphBandView)
            }
            // A block in hand stays on top of everything, including the playhead — a re-layout in
            // the middle of a drag (any `@Published` change triggers one) would otherwise bury it.
            if blockDrag != nil {
                contentView.bringSubviewToFront(dropIndicatorView)
                contentView.bringSubviewToFront(dragGhostView)
            }
        }

        // MARK: - Actions relayed from rows

        func resizeLeft(layerIndex: Int, celIndex: Int, newStartFrame: Int) {
            canvasManager.resizeCelLeftEdge(layerIndex: layerIndex, celIndex: celIndex, newStartFrame: newStartFrame)
        }

        func resizeRight(layerIndex: Int, celIndex: Int, newEndFrame: Int) {
            canvasManager.resizeCelRightEdge(layerIndex: layerIndex, celIndex: celIndex, newEndFrame: newEndFrame)
        }

        // MARK: - Picking a block up

        /// A block in flight: what was picked up, and where it would land if the finger lifted now.
        ///
        /// The block is addressed by id rather than by index for the same reason the drop request
        /// is: a drag survives across `relayout` calls, and any of them may renumber `cels` (its own
        /// commit sorts them) or `layers`.
        struct BlockDrag {
            let celID: UUID
            let sourceLayerIndex: Int
            let sourceLayerID: UUID
            let frameCount: Int
            /// How far into the block the finger grabbed it, in frames — so the block hangs off the
            /// finger where it was picked up rather than snapping its leading edge under it.
            let grabOffsetFrames: Int
            let originStartFrame: Int
            var targetLayerIndex: Int
            var targetStartFrame: Int
            var verdict: CanvasManager.CelDropVerdict
        }

        func beginBlockDrag(layerIndex: Int, celIndex: Int, at point: CGPoint) {
            guard let contentView,
                  canvasManager.layers.indices.contains(layerIndex),
                  canvasManager.layers[layerIndex].cels.indices.contains(celIndex) else { return }
            let cel = canvasManager.layers[layerIndex].cels[celIndex]
            let grabbedFrame = Int(point.x / pixelsPerFrame)

            blockDrag = BlockDrag(
                celID: cel.id,
                sourceLayerIndex: layerIndex,
                sourceLayerID: canvasManager.layers[layerIndex].id,
                frameCount: cel.frameCount,
                grabOffsetFrames: min(max(grabbedFrame - cel.startFrame, 0), max(cel.frameCount - 1, 0)),
                originStartFrame: cel.startFrame,
                targetLayerIndex: layerIndex,
                targetStartFrame: cel.startFrame,
                verdict: .allowed
            )
            // **Before the selection moves, and that ordering is the whole fix.** The write below
            // is what makes the grabbed layer active, which is right; what is not right is that the
            // graph editor band is part of a row's *height*, so it would follow that write and
            // reflow the track by 96 pt inside a touch that has already begun. `pinGraphBand` holds
            // the band on the row it is on now until `endBlockDrag` lets it go — see its doc for
            // what the reflow costs, which is not only a detached ghost.
            canvasManager.pinGraphBand()
            canvasManager.selectLayer(layerIndex)

            if dragGhostView.superview == nil { contentView.addSubview(dragGhostView) }
            if dropIndicatorView.superview == nil { contentView.addSubview(dropIndicatorView) }
            dragGhostView.isUserInteractionEnabled = false
            dragGhostView.configure(isCurrent: true, thumbnail: cel.thumbnail)
            dragGhostView.setLifted(true)
            dragGhostView.isHidden = false
            dropIndicatorView.isHidden = false
            // A block in hand owns the gesture outright. The long press has no `require(toFail:)`
            // relationship with the scroll view's pan (only the row's resize pan does), so without
            // this a drag that drifts sideways scrolls the track out from under itself.
            updateScrollEnabled()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()

            // No separate `relayout()` call here: `updateBlockDrag` now issues one itself (see its
            // comment) before it positions the ghost, which is exactly the ordering this needs —
            // `layerRowGeometry` populated before `layoutDragChrome` reads it — so a second call
            // immediately beforehand would only lay the same frame out twice for nothing.
            updateBlockDrag(at: point)
        }

        func updateBlockDrag(at point: CGPoint) {
            guard var drag = blockDrag else { return }

            let resolved = layerIndex(atY: point.y) ?? drag.sourceLayerIndex
            drag.targetLayerIndex = canvasManager.layers.indices.contains(resolved) ? resolved : drag.sourceLayerIndex
            let leadingFrame = Int((point.x / pixelsPerFrame).rounded(.down)) - drag.grabOffsetFrames
            drag.targetStartFrame = max(leadingFrame, 0)
            drag.verdict = drag.targetLayerIndex == drag.sourceLayerIndex
                ? .allowed
                : canvasManager.celDropVerdict(
                    celID: drag.celID,
                    fromLayer: drag.sourceLayerID,
                    toLayer: canvasManager.layers[drag.targetLayerIndex].id)
            blockDrag = drag

            // `relayout()` is what re-derives the "other blocks slide out of the way" preview (see
            // `TimelineRowView.dragDisplacements`), since that preview is read straight from
            // `blockDrag` inside the same per-row loop that already runs there — there's no separate
            // update path for it, on purpose, per the file's note about re-deriving from a relayout
            // rather than animating a one-shot delta. It does not, on its own, move the ghost or the
            // drop indicator (it only reorders their z-position), which is why `layoutDragChrome`
            // still runs right after it, same as before this call existed. Calling `relayout()` on
            // every `.changed` event isn't a new cost class for this view: `handleZoomPan`'s `.changed`
            // case already does exactly this, unconditionally, for the same reason — a live gesture
            // whose visual result depends on values that change every touch-move has nowhere cheaper
            // to recompute them from. (`scrollViewDidScroll`'s call is the odd one out, gated behind
            // "did the track actually need to grow" — that guard exists because scrolling has no
            // per-event value of its own to re-derive; a drag and a pinch do.)
            relayout()
            layoutDragChrome(for: drag)
        }

        /// Puts the block down. `cancelled` covers a gesture that failed rather than ended — the
        /// block goes back exactly where it came from either way, since nothing has been committed
        /// to the model during the drag itself.
        func endBlockDrag(cancelled: Bool) {
            // Unconditional and first: the finger is off the track, so the band is free to go to the
            // layer the drag selected, and a pin that outlived its gesture would freeze the band for
            // the rest of the session. Cheap when nothing is pinned.
            canvasManager.releaseGraphBand()
            guard let drag = blockDrag else { return }
            blockDrag = nil
            dragGhostView.setLifted(false)
            dragGhostView.isHidden = true
            dropIndicatorView.isHidden = true
            updateScrollEnabled()

            defer { relayout() }
            guard !cancelled else { return }

            if drag.targetLayerIndex == drag.sourceLayerIndex {
                commitSameLayerDrop(drag)
                return
            }

            guard canvasManager.layers.indices.contains(drag.targetLayerIndex) else { return }
            let targetLayerID = canvasManager.layers[drag.targetLayerIndex].id
            switch drag.verdict {
            case .rejected:
                // Refused drops just spring back. The ghost already showed this was going nowhere
                // (see `TimelineDropIndicatorView`), so an alert here would only nag about a
                // decision the artist can see they made.
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            case .allowed:
                canvasManager.moveCelToLayer(celID: drag.celID, fromLayer: drag.sourceLayerID,
                                             toLayer: targetLayerID, startFrame: drag.targetStartFrame)
            case .needsRasterization:
                // Not applied here: the artist is asked first, and the answer comes back through
                // `AnimationTimeline`.
                onRequestRasterizeConfirm?(.init(celID: drag.celID,
                                                 sourceLayerID: drag.sourceLayerID,
                                                 targetLayerID: targetLayerID,
                                                 startFrame: drag.targetStartFrame))
            }
        }

        /// A drop on the layer the block came from: either a re-time or a shuffle.
        ///
        /// Which one is decided by whether the block's *position in the running order* changed. A
        /// nudge that leaves it the third block of five is a re-time and stays clamped between its
        /// neighbours, exactly as it always has; dragging it past the middle of a neighbour changes
        /// the order and repacks the run instead (see `shuffleCel`). Keeping both is what lets one
        /// gesture serve both without a mode: small motions retime, large ones reorder.
        private func commitSameLayerDrop(_ drag: BlockDrag) {
            let layerIndex = drag.sourceLayerIndex
            guard canvasManager.layers.indices.contains(layerIndex),
                  let celIndex = canvasManager.layers[layerIndex].cels.firstIndex(where: { $0.id == drag.celID }),
                  let currentOrder = canvasManager.celOrderIndex(layerIndex: layerIndex, celIndex: celIndex) else { return }

            let targetOrder = canvasManager.celInsertionIndex(layerIndex: layerIndex, celIndex: celIndex,
                                                              startFrame: drag.targetStartFrame)
            if targetOrder != currentOrder {
                canvasManager.shuffleCel(layerIndex: layerIndex, celIndex: celIndex, toOrderIndex: targetOrder)
                return
            }
            guard drag.targetStartFrame != drag.originStartFrame else { return }
            guard canvasManager.beginStructureGesture() else { return }
            canvasManager.moveCel(layerIndex: layerIndex, celIndex: celIndex, newStartFrame: drag.targetStartFrame)
            canvasManager.commitStructureGesture(label: .moveFrame)
        }

        /// Which track row a y coordinate falls on, or nil above the first/below the last.
        private func layerIndex(atY y: CGFloat) -> Int? {
            if let hit = layerRowGeometry.first(where: { y >= $0.minY && y <= $0.maxY }) { return hit.layerIndex }
            // Past either end of the stack, stick to the nearest row rather than losing the drag:
            // the finger is often slightly outside the rows while crossing between them.
            guard let first = layerRowGeometry.first, let last = layerRowGeometry.last else { return nil }
            if y < first.minY { return first.layerIndex }
            if y > last.maxY { return last.layerIndex }
            return layerRowGeometry.min { abs(y - $0.minY) < abs(y - $1.minY) }?.layerIndex
        }

        /// Positions the ghost under the finger and the indicator over the frames the block would
        /// occupy, tinted by whether the drop would be accepted.
        private func layoutDragChrome(for drag: BlockDrag) {
            guard let contentView else { return }
            guard let row = layerRowGeometry.first(where: { $0.layerIndex == drag.targetLayerIndex }) else { return }

            // `blockTop`, not `minY + gap/2`: the drop strip and the blocks stopped being the same
            // rectangle when the graph editor band arrived — see `layerRowGeometry`.
            let rect = CGRect(x: CGFloat(drag.targetStartFrame) * pixelsPerFrame,
                              y: row.blockTop,
                              width: CGFloat(drag.frameCount) * pixelsPerFrame,
                              height: row.height).insetBy(dx: 2, dy: 2)
            dragGhostView.setUntransformedFrame(rect)
            dragGhostView.updateHandlePositions(handleWidth: 0)
            dragGhostView.setDropVerdict(drag.verdict)
            dropIndicatorView.frame = rect
            dropIndicatorView.setVerdict(drag.verdict)

            contentView.bringSubviewToFront(dropIndicatorView)
            contentView.bringSubviewToFront(dragGhostView)
        }

        /// Tapping a frame that's already the current playhead position opens the block's options
        /// menu (ToonSquid-style: first tap moves the cursor there, a second tap opens it).
        func handleTapOnCel(layerIndex: Int, celIndex: Int, tappedFrame: Int, anchor: CGRect) {
            guard canvasManager.layers.indices.contains(layerIndex),
                  canvasManager.layers[layerIndex].cels.indices.contains(celIndex) else { return }
            let cel = canvasManager.layers[layerIndex].cels[celIndex]
            let clamped = max(cel.startFrame, min(tappedFrame, cel.endFrame - 1))
            if layerIndex == canvasManager.currentLayerIndex, clamped == canvasManager.currentFrame {
                // `clamped` and `currentFrame` are equal on this branch by the guard just made, so
                // the menu's frame is the playhead *and* the frame that was tapped — the owner's
                // ruling, made true by the two-stage tap rather than assumed. It is carried in the
                // request rather than re-read later; see `MenuRequest`.
                onRequestMenu?(.block(layerIndex: layerIndex, celIndex: celIndex, frame: clamped), anchor)
            } else {
                canvasManager.selectLayer(layerIndex)
                canvasManager.goToFrame(clamped)
            }
        }

        /// Tapping an empty slot no longer creates a cel directly (it used to extend all the way to
        /// the end of the gap, which was never what a single tap meant) — it opens a small menu
        /// ("Add Drawing" / "Paste") at the tapped frame instead, same as tapping an existing block
        /// opens its options menu.
        ///
        /// Same two-stage contract as `handleTapOnCel`: a tap only *selects* the layer and frame it
        /// landed on; the menu opens on a second tap that lands on the spot already selected. Before
        /// this gate the menu opened on every tap, which is what the owner reported as "the add
        /// drawing menu... shows up just when I click on an empty cel" — a single tap was enough,
        /// with no chance to point at a slot without a menu popping up over it.
        func handleTapOnGap(layerIndex: Int, start: Int, length: Int, tappedFrame: Int, anchor: CGRect) {
            let clamped = max(start, min(tappedFrame, start + length - 1))
            if layerIndex == canvasManager.currentLayerIndex, clamped == canvasManager.currentFrame {
                onRequestMenu?(.gap(layerIndex: layerIndex, frame: clamped), anchor)
            } else {
                canvasManager.selectLayer(layerIndex)
                // No ceiling to guard against any more: `goToFrame` accepts wherever it's sent (see
                // its own doc comment) rather than the caller having to keep a frame in bounds before
                // calling it. The old `if clamped < sceneFrameCount`
                // guard here predated that and was very likely the "only happens sometimes" the owner
                // reported — a tap past the scene's current end skipped `goToFrame` entirely, so
                // `currentFrame` never became the tapped frame, and the *next* tap on that same slot
                // compared against a stale `currentFrame` and satisfied the gate on the first tap
                // instead of the second.
                canvasManager.goToFrame(clamped)
            }
        }
    }
}

// MARK: - Sound rows (FILM_AND_SOUND.md §3.3, F4b)

extension TimelineTrackView.Coordinator {

    /// **Lays out the shot's sound rows**, one view per row below the layers, from the key's own copy of the
    /// clips (`TimelineLayoutKey.SoundKey`) so what is drawn is what is keyed.
    fileprivate func layoutSoundRows(_ sound: TimelineLayoutKey.SoundKey, stackRows: [LayerStackRow],
                                     layout: TimelineRowLayout) {
        guard let contentView else { return }
        let entries = stackRows.enumerated().compactMap { position, row in
            row.soundTrackID.map { (position: position, trackID: $0) }
        }
        while soundRowViews.count < entries.count {
            let row = TimelineSoundRowView()
            row.coordinator = self
            row.nameRecognizers(poolSlot: soundRowViews.count)
            contentView.addSubview(row)
            // A crop's drag on a clip's edge is the row's, not the scroll's — the cel rows' arrangement.
            scrollView?.panGestureRecognizer.require(toFail: row.panRecognizer)
            soundRowViews.append(row)
        }
        while soundRowViews.count > entries.count {
            soundRowViews.removeLast().removeFromSuperview()
        }
        for (slot, entry) in entries.enumerated() {
            guard let trackIndex = sound.tracks.firstIndex(where: { $0.id == entry.trackID }) else { continue }
            soundRowViews[slot].configure(track: sound.tracks[trackIndex], trackIndex: trackIndex,
                                          top: layout.y(ofRow: entry.position),
                                          height: layout.blockHeight(ofRow: entry.position),
                                          fps: canvasManager.fps, pixelsPerFrame: pixelsPerFrame,
                                          waveforms: canvasManager.soundWaveforms,
                                          selectedClip: sound.selectedClip)
        }
        updateSoundRowsViewport()
    }

    /// **The sound rows' scroll fast path**: each row's view covers only what is on screen, so its backing store
    /// is the viewport's size however long the recording, and a scroll moves and redraws it — the graph band's
    /// `setVisibleX` shape.
    fileprivate func updateSoundRowsViewport() {
        let window = visibleBandX
        for row in soundRowViews { row.setWindow(window) }
    }
}

extension TimelineTrackView.Coordinator: UIScrollViewDelegate {
    /// Carries the ruler strip along, grows the laid-out track as the user scrolls toward its right
    /// edge — which is what makes the timeline read as endless rather than stopping at the last
    /// drawing — and redraws the graph editor band, which samples only what is on screen and would
    /// otherwise be left blank past the window it was last drawn for.
    ///
    /// The strip and the band are **before** the growth gate and outside it: the gate is "the track
    /// has to get longer", which is false on the overwhelming majority of scroll ticks and has nothing
    /// to do with what the strip has to shift or the band has to redraw. Ordering them the other way
    /// would leave the ruler showing wherever the artist last stopped.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        rulerStrip.setContentOffsetX(scrollView.contentOffset.x)
        updateGraphBandViewport()
        updateSoundRowsViewport()
        guard displayedFrameCount(for: scrollView) > laidOutFrameCount else { return }
        relayout()
    }
}

extension TimelineTrackView.Coordinator: UIGestureRecognizerDelegate {
    /// **Whether the graph band's recognisers are offered a touch at all, decided at touch-down** —
    /// TODO (167) and (166). A touch the band does not want is not refused later, by a recogniser that
    /// has already begun and so already failed the scroll view's pan: it is never offered, so the pan
    /// proceeds from the first point of travel, exactly as it does over a row's gap
    /// (`TimelineRowView`'s `shouldReceive`).
    ///
    ///  * **A touch is the band's if it lands on a node or a handle, or may rubber-band**
    ///    (`TimelineGraphBand.claims`), and the touch it keeps is remembered, so the drag's touch-count
    ///    baseline can include it before the window's counter has heard of it.
    ///  * **While one is tracked, no other is offered to either recogniser.** A second finger beside a
    ///    node or handle drag is a hold (`ModifierHold`, `AxisLock`) and never reaches the band at all;
    ///    this is the same refusal for a rubber band, which takes no hold. The drag's recogniser carries
    ///    one touch's drag: offered a second, it could hand the drag to it when the first lifts, and
    ///    `endGraphBandDrag` records a second touch cancelling it outright. The tap recogniser, offered
    ///    it, would add a key or drop the selection when it lifted.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === graphBandView.panRecognizer
                || gestureRecognizer === graphBandView.tapRecognizer else { return true }
        if let tracked = graphBandTouch, tracked.phase != .ended, tracked.phase != .cancelled {
            return false
        }
        guard gestureRecognizer === graphBandView.panRecognizer else { return true }
        let grab = graphBandGrab(at: touch.location(in: graphBandView))
        let mayBoxSelect = pencilOnlyDrawingAllows(touch.type, pencilOnly: canvasManager.pencilOnlyDrawing)
        guard TimelineGraphBand.claims(grab, mayBoxSelect: mayBoxSelect) else { return false }
        graphBandTouch = touch
        return true
    }

    /// **The track's pinch recognises alongside the scroll view's own pan**, so a pinch that begins
    /// after the fingers have already started scrolling is not refused — which is what zooming while
    /// panning sideways is, since the pan reaches its threshold first. `handleZoomPan` then makes the
    /// pinch the only writer of the scroll offset.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === pinchRecognizer && other === scrollView?.panGestureRecognizer
    }
}

/// A scroll view that reports when its size changes, which is what the endless track's extent and
/// the height its content fills are both computed from.
private final class TimelineScrollView: UIScrollView {
    var onSizeChange: (() -> Void)?
    private var lastSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        onSizeChange?()
    }
}

/// A folder's summary track: one band spanning the frames covered by any cel in the folder, so a
/// collapsed folder still shows where its content lives. Non-interactive — cels are edited on the
/// child layers' own rows.
private final class TimelineFolderRowView: UIView {
    private let band = UIView()
    /// §2.21: a folder's grade animates exactly as a layer's, so a folder row gets the same marker
    /// band a layer row does. Its own keys only — the folder is a `KeyframeTarget` in its own right,
    /// and aggregating its descendants' would draw a marker with no target to attribute it to.
    private let keyMarkers = TimelineKeyMarkerBand()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false

        band.backgroundColor = UIColor.systemYellow.withAlphaComponent(0.22)
        band.layer.cornerRadius = 4
        band.layer.borderWidth = 1
        band.layer.borderColor = UIColor.systemYellow.withAlphaComponent(0.5).cgColor
        addSubview(band)
        addSubview(keyMarkers)

        isAccessibilityElement = true
        accessibilityTraits = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(span: ClosedRange<Int>?, pixelsPerFrame: CGFloat, isVisible: Bool, identifier: String,
                markers: PlacedKeys) {
        accessibilityIdentifier = identifier
        keyMarkers.frame = CGRect(x: 0, y: bounds.height - TimelineKeyMarkers.bandHeight,
                                  width: bounds.width, height: TimelineKeyMarkers.bandHeight)
        keyMarkers.update(markers: markers, pixelsPerFrame: pixelsPerFrame,
                          identifier: identifier + ".keys")
        bringSubviewToFront(keyMarkers)
        guard let span, span.upperBound > span.lowerBound else {
            band.isHidden = true
            accessibilityValue = "empty"
            return
        }
        band.isHidden = false
        band.alpha = isVisible ? 1 : 0.4
        band.frame = CGRect(x: CGFloat(span.lowerBound) * pixelsPerFrame,
                            y: 0,
                            width: CGFloat(span.upperBound - span.lowerBound) * pixelsPerFrame,
                            height: bounds.height).insetBy(dx: 2, dy: 7)
        accessibilityValue = "\(span.lowerBound),\(span.upperBound - span.lowerBound)"
    }
}

/// The outline showing where a picked-up block would land, and whether it would be accepted.
///
/// Drawn *under* the dragged block's ghost rather than instead of it: the ghost says what is in
/// hand, the outline says what the timeline will do with it. Colour carries the verdict — blue for
/// an ordinary drop, amber for one that will rasterize, red for one that will be refused — so the
/// answer is visible before the finger lifts rather than being reported afterwards.
private final class TimelineDropIndicatorView: UIView {

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.cornerRadius = 4
        layer.borderWidth = 2
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setVerdict(_ verdict: CanvasManager.CelDropVerdict) {
        let tint: UIColor
        switch verdict {
        case .allowed: tint = .systemBlue
        case .needsRasterization: tint = .systemOrange
        case .rejected: tint = .systemRed
        }
        layer.borderColor = tint.cgColor
        backgroundColor = tint.withAlphaComponent(0.15)
    }
}

/// **One row's animation-key markers** — KEYFRAMES.md stage 3b. A strip along the bottom of a track
/// showing which frames that layer or folder carries a key on, and a collapsed form for the runs that
/// are too dense to draw one at a time. Every decision it makes is `TimelineKeyMarkers`'; this class
/// is the CoreGraphics half and nothing else, because the file it lives in is not compiled into the
/// test target.
///
/// **Why the markers are here, on the row, and not on a strip of their own.** A key has a *target* —
/// `KeyframeTarget` is `.layer(id:)` or `.folder(id:)` — and the timeline's rows are exactly those
/// targets, one apiece, in the same order as the layer panel. A shared strip under the ruler would put
/// every target's keys on one line and lose the one fact the artist most needs, which is *whose* key
/// it is; and §2.1's channel panel opens on a target, so a marker you cannot attribute is a marker you
/// cannot act on. It also costs nothing structurally: no new row height, so `contentHeight` and
/// `totalHeight` stay as they are, and §10's three height traps are simply not entered.
///
/// **Hidden outright when the row has no keys and nothing primed**, which is almost every row of
/// almost every document — so an un-animated timeline looks exactly as it did, and the band is also
/// absent from the accessibility tree, making *"this layer has keys"* a queryable fact rather than a
/// value to parse.
///
/// **A key is filled white, a primed frame is a hollow white outline** — TODO (139). Blue is the
/// playhead and the current layer; yellow is an interpolation reference, and §2.8 exists precisely so
/// the in-between feature's keyframe drawings are never confused with these — so neither may be
/// yellow. Both carry a dark outline, so they read on a pale thumbnail and on a dark one, which is the
/// only requirement a marker drawn over arbitrary artwork actually has.
private final class TimelineKeyMarkerBand: UIView {
    private var runs: [TimelineKeyMarkers.Run] = []
    private var primed: [Int] = []
    private var pixelsPerFrame: CGFloat = TimelineKeyMarkers.basePixelsPerFrame

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// - Parameter markers: `CanvasManager.placedKeys(of:)`' output, carried here through
    ///   `TimelineLayoutKey` so what is drawn and what the layout gate compares are the same value.
    func update(markers: PlacedKeys, pixelsPerFrame: CGFloat, identifier: String) {
        let runs = TimelineKeyMarkers.runs(frames: markers.frames, pixelsPerFrame: pixelsPerFrame)
        // A pinch changes `pixelsPerFrame` without changing a single key, and it changes what
        // collapses — so both halves gate the redraw. `relayout` is already gated by the layout key;
        // this is the second gate, for the same reason `appliedDisplacementFrames` is.
        let changed = runs != self.runs || markers.primed != primed || pixelsPerFrame != self.pixelsPerFrame
        self.runs = runs
        primed = markers.primed
        self.pixelsPerFrame = pixelsPerFrame
        isHidden = runs.isEmpty
        accessibilityIdentifier = identifier
        accessibilityValue = TimelineKeyMarkers.encode(runs, primed: markers.primed)
        if changed { setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
        // Timed because `PlaybackTrace` measured a stall that runs entirely in the runloop's
        // source half, *after* the last `updateUIView` returns — which is where `CALayer`
        // display happens, and this is the only `draw(_:)` on the editing path.
        PlaybackTrace.span(.viewDraw) { drawNow(rect) }
    }

    private func drawNow(_ rect: CGRect) {
        guard pixelsPerFrame > 0 else { return }
        let midY = bounds.midY
        let half = TimelineKeyMarkers.markerWidth / 2

        for run in runs {
            let runRect = TimelineKeyMarkers.rect(for: run,
                                                  pixelsPerFrame: pixelsPerFrame,
                                                  bandHeight: bounds.height)
            guard runRect.intersects(rect) else { continue }

            // The collapsed form: the run's two end keys, still drawn as keys, joined by a thin bar.
            // What that keeps is where the animation starts and stops — the one thing a dope sheet
            // must not lose to a redraw — and what it gives up is which interior frames carry keys,
            // which is what zooming in is for. Drawn first so the end diamonds cap it.
            if run.isCollapsed {
                let bar = CGRect(x: runRect.minX + half,
                                 y: midY - TimelineKeyMarkers.runBarHeight / 2,
                                 width: max(runRect.width - TimelineKeyMarkers.markerWidth, 0),
                                 height: TimelineKeyMarkers.runBarHeight)
                paint(UIBezierPath(roundedRect: bar,
                                   cornerRadius: TimelineKeyMarkers.runBarHeight / 2))
            }

            let capped = run.isCollapsed ? [run.firstFrame, run.lastFrame] : [run.firstFrame]
            for frame in capped {
                let centerX = TimelineKeyMarkers.centerX(frame: frame, pixelsPerFrame: pixelsPerFrame)
                let diamond = UIBezierPath()
                diamond.move(to: CGPoint(x: centerX, y: midY - half))
                diamond.addLine(to: CGPoint(x: centerX + half, y: midY))
                diamond.addLine(to: CGPoint(x: centerX, y: midY + half))
                diamond.addLine(to: CGPoint(x: centerX - half, y: midY))
                diamond.close()
                if primed.contains(frame) { paintPrimed(diamond) } else { paint(diamond) }
            }
        }
    }

    /// **A key**: white over a dark hairline, so it reads on a pale cel thumbnail and on a dark one.
    /// The owner's rule of 2026-09-03 holds for this form exactly: a node in the graph editor and a
    /// filled diamond on the row are the same thing in both directions.
    private func paint(_ path: UIBezierPath) {
        UIColor.white.setFill()
        path.fill()
        UIColor.black.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    /// **A primed frame** — Add Keys pressed and nothing changed yet, so no node exists for it: the
    /// same diamond, hollow. A dark ring under a white one keeps it legible over any artwork, and the
    /// empty middle is the difference the artist reads — *"something will key here"* rather than
    /// *"something is keyed here"*. The run bar between collapsed markers stays solid: it is drawn
    /// for the run, not for any one frame.
    private func paintPrimed(_ path: UIBezierPath) {
        UIColor.black.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 3
        path.stroke()
        UIColor.white.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}

/// **TRANSFORM_LAYER.md §5.5's ghost blocks** — the frames of one row a Repeat layer above it is
/// showing as an earlier frame, each run of one source drawing drawn as a dashed outline over a
/// dark wash, so the artist can see which frames are a loop and where each repeated drawing starts
/// and stops. The cheapest honest drawing of *"the timeline shows the repeated span as ghost
/// blocks"*: a run of frames showing drawing 5 again is one dashed block the width of that run,
/// and a real block sitting under the wash is visibly not what is on screen there. Ruling 13's
/// consequence — drawing on those frames draws on the frame they repeat — is what the ghosting is
/// for.
///
/// `TimelineKeyMarkerBand`'s shape: one view per row, gated on its own inputs, one accessibility
/// element whose value (`start,length|…`) is what a test reads.
private final class TimelineRepeatGhostBand: UIView {
    private var ghosts: [CanvasManager.RepeatGhost] = []
    private var pixelsPerFrame: CGFloat = TimelineKeyMarkers.basePixelsPerFrame

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(ghosts: [CanvasManager.RepeatGhost], pixelsPerFrame: CGFloat, identifier: String) {
        let changed = ghosts != self.ghosts || pixelsPerFrame != self.pixelsPerFrame
        self.ghosts = ghosts
        self.pixelsPerFrame = pixelsPerFrame
        isHidden = ghosts.isEmpty
        accessibilityIdentifier = identifier
        accessibilityValue = ghosts.map { "\($0.start),\($0.length)" }.joined(separator: "|")
        if changed { setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
        PlaybackTrace.span(.viewDraw) { drawNow(rect) }
    }

    private func drawNow(_ rect: CGRect) {
        guard pixelsPerFrame > 0 else { return }
        for ghost in ghosts {
            let x = TimelineKeyMarkers.columnX(frame: ghost.start, pixelsPerFrame: pixelsPerFrame)
            let block = CGRect(x: x, y: 0, width: CGFloat(ghost.length) * pixelsPerFrame, height: bounds.height)
                .insetBy(dx: 2, dy: 2)
            guard block.intersects(rect) else { continue }
            let path = UIBezierPath(roundedRect: block, cornerRadius: 4)
            UIColor.black.withAlphaComponent(0.45).setFill()
            path.fill()
            UIColor.white.withAlphaComponent(0.7).setStroke()
            path.lineWidth = 1
            path.setLineDash([4, 3], count: 2, phase: 0)
            path.stroke()
        }
    }
}

/// **The graph editor band** — one layer's animated effect parameters drawn as curves against the
/// timeline's own frame axis (KEYFRAMES.md §11.3, stage D2).
///
/// **Every decision this class makes is `TimelineGraphBand`'s**, for that type's stated reason: this
/// file is not compiled into `PaintSoftwareUITests`, so anything decided here is decided where no
/// fast-tier test can see it. What is left here is `UIBezierPath` and `UIColor`.
///
/// **Editable since D3, and every decision about *what* a touch means is still `TimelineGraphBand`'s.**
/// This class owns one `UILongPressGestureRecognizer` with `minimumPressDuration = 0` — which is
/// `TimelineRulerView.panRecognizer`'s configuration exactly, and this file's UIKit spelling of
/// `CurveEditor`'s `DragGesture(minimumDistance: 0)`: it begins on touch-down, so a *tap* arrives as
/// a began/ended pair with no travel and tap-to-add can fire at all, and it keeps the touch for its
/// whole life, which a `UIPanGestureRecognizer` would not do until ~10 pt of movement — three times
/// `tapSlop`.
///
/// **The band claims a touch at touch-down, and only one that means something to it** — TODO (167).
/// A touch on a node or a handle is the band's, and so is one that may rubber-band: §11.4 rules the
/// marquee to be the band's own drag-in-empty-space, and it is the pen's (or any touch's, while
/// fingers draw). A finger on empty band in pencil-only mode has nothing to do here, so the
/// coordinator's `shouldReceive` declines it before the recogniser is offered it — a row's pan
/// declines a gap touch the same way — and the enclosing scroll view pans from it, as it does
/// everywhere else on the timeline. Its tap, which the recogniser would have carried, is
/// `tapRecognizer`'s.
///
/// **This view goes above the playhead, and the sentence here used to say the opposite.** D2 ruled
/// the playhead in front — it is a *column* the width of a frame, not a hairline, so at full zoom
/// 120 pt of 35 % blue lies over the band, and where the playhead crosses a curve is one of the two
/// things an artist reads a graph editor for. The objection to fronting the band was that it would
/// cut that column in two with a gap where the curves are.
///
/// That objection assumed a panel. This view is not one: its background is white at
/// `backgroundAlpha` 0.06, so fronting it leaves the column whole — 6 % lighter across 96 pt, which
/// is not a gap — and lifts only the 1.8 pt strokes and the key dots clear of the wash. The ruling
/// it reverses was made by looking at one hue and generalising: screenshotted with green (145°) and
/// orange (28°) crossing the column together, the green reads and the orange is a grey stub. Red (8°)
/// and violet (262°) are the next two the same arithmetic reaches, violet by vanishing into the
/// playhead's own colour rather than into grey. `movePlayhead` does the fronting, right after the
/// playhead's own, so the two orderings live in one place.
private final class TimelineGraphBandView: UIView {
    private var content: TimelineGraphBand.Content?
    private var pixelsPerFrame: CGFloat = TimelineKeyMarkers.basePixelsPerFrame

    /// **What part of the band is actually on screen**, in the band's own x — which is the track's,
    /// since the band's frame starts at x 0 of `contentView`. Set by the coordinator, never derived
    /// here: `pixelsPerFrame` is `private(set)` on it and `contentOffset` is published nowhere, so
    /// §11.1's coordinate-ownership rule applies to this the way it applies to everything else the
    /// band draws.
    ///
    /// It exists because the dirty rect is **not** a clip on this view (see
    /// `TimelineGraphBand.sampling`), and it comes with an obligation: a redraw on scroll. Clipping
    /// without invalidating trades a slow band for a blank one, which is strictly worse.
    private var visibleX: ClosedRange<CGFloat> = 0...0

    /// The keys the marquee is holding, drawn as a ring. View state, not document state — it means
    /// nothing with the band closed, exactly as §11.5 says of channel visibility.
    private var selection: Set<TimelineGraphBand.KeyRef> = []

    /// **The node whose bezier handles are drawn** — TODO (38)(b). Owned by the coordinator, which is
    /// where the two-stage tap that sets it lives; this view only draws what it is told.
    private var focus: TimelineGraphBand.KeyRef?

    /// **What a dragged node is reading** — TODO (38)(d). The node is named rather than positioned,
    /// so the label follows the dot through the same two mappings the dot itself is drawn with and
    /// the two cannot come apart at a zoom.
    private var readout: TimelineGraphBand.Readout?

    /// **The axes a live drag is drawing against, by parameter id** — empty except between touch-down
    /// and lift, and the second half of 2026-09-03's *"the nodes just stay still"*.
    ///
    /// `TimelineGraphBand.moves(of:in:…)` reads the axis captured in `GraphBandDrag.channels` at
    /// touch-down, so the value it writes is `startY + translation` read back through *that* axis.
    /// The redraw derives the axis afresh from the document, and where the two differ the node is
    /// drawn somewhere other than under the finger that is holding it. `anchoredRange` makes them
    /// agree for every drag inside one doubling, which is most of them; this makes them agree for the
    /// rest, and for the eight grade parameters whose axis is still the key extent and therefore
    /// still rescales on every tick — §11.6's *"a key would move under the finger that is not
    /// dragging it"*, which was the reason that ruling preferred a declared range in the first place.
    ///
    /// Cleared on lift rather than on the next layout, so the settle an artist sees when the window
    /// doubles happens once, at the end, instead of mid-gesture.
    private var frozenAxes: [String: ClosedRange<Double>] = [:]

    /// **The content's channels as this view is drawing them**, each carrying the axis a live drag
    /// froze where there is one — see `frozenAxes`.
    ///
    /// The substitution is made on the `Channel` rather than at each of the three places a y is
    /// computed, because one of them is `TimelineGraphBand.handles(of:in:…)`, which places the handle
    /// dots off the channel it is handed. One mapped array is what keeps every mark on the band on
    /// one axis.
    private func drawnChannels(_ channels: [TimelineGraphBand.Channel]) -> [TimelineGraphBand.Channel] {
        guard !frozenAxes.isEmpty else { return channels }
        return channels.map { channel in
            guard let frozen = frozenAxes[channel.parameterID] else { return channel }
            return TimelineGraphBand.Channel(parameterID: channel.parameterID, name: channel.name,
                                             curve: channel.curve, uiRange: frozen,
                                             modelDomain: channel.modelDomain, format: channel.format,
                                             descriptorIndex: channel.descriptorIndex,
                                             isAnimated: channel.isAnimated,
                                             frameWindows: channel.frameWindows)
        }
    }

    /// Freezes every drawn channel's axis for the life of one drag, or thaws them all. Whole-content
    /// rather than per-channel: one marquee can hold keys from several channels at once, and a
    /// selection half of whose nodes track the finger would be worse than none of them doing so.
    func setFrozenAxes(_ axes: [String: ClosedRange<Double>]) {
        guard axes != frozenAxes else { return }
        frozenAxes = axes
        setNeedsDisplay()
    }

    /// The rubber band itself. A sibling `UIView` rather than a shape inside `draw(_:)`, because this
    /// view is `draw(_:)`-backed over the whole track's width and re-rasterising all of it on every
    /// `.changed` tick of a marquee is precisely the cost `TimelineGraphBand.sampling`'s clip exists
    /// to remove.
    private let marqueeView = UIView()

    /// **The band's own touch, and the reason it is a long press with no minimum duration.** See the
    /// class doc: it is `TimelineRulerView.panRecognizer`'s configuration, which is this file's UIKit
    /// answer to `DragGesture(minimumDistance: 0)`. The coordinator adds itself as the target and the
    /// delegate (which decides at touch-down whether the band takes the touch at all) and makes the
    /// scroll view's own pan `require(toFail:)` this — all exactly once, in `layoutGraphBand`.
    let panRecognizer: UILongPressGestureRecognizer = {
        let gr = UILongPressGestureRecognizer()
        gr.minimumPressDuration = 0
        gr.numberOfTouchesRequired = 1
        return gr
    }()

    /// **A tap on empty band that `panRecognizer` declined to be offered** — a finger in pencil-only
    /// mode, whose drag there scrolls (TODO (167)). A tap in empty space still adds a key to the curve
    /// it aimed at or drops the selection, exactly as `panRecognizer`'s began/ended pair does for the
    /// touches it claims; the coordinator resolves both through one function.
    ///
    /// It never competes with `panRecognizer`: that one recognises at touch-down, which fails this
    /// one, and a touch that one declined is only ever this one's.
    let tapRecognizer = UITapGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: TimelineGraphBand.backgroundWhite,
                                  alpha: TimelineGraphBand.backgroundAlpha)
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .none
        accessibilityIdentifier = "timeline.graphBand"
        accessibilityLabel = TimelineGraphBand.encodeGesture(focus: nil, readout: nil,
                                                            selectedCount: 0)

        marqueeView.isUserInteractionEnabled = false
        marqueeView.isHidden = true
        marqueeView.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.12)
        marqueeView.layer.borderColor = UIColor.systemBlue.cgColor
        marqueeView.layer.borderWidth = 1
        addSubview(marqueeView)

        addGestureRecognizer(panRecognizer)
        addGestureRecognizer(tapRecognizer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// - Parameter content: taken out of `TimelineLayoutKey`, never re-read off the model — see
    ///   `Coordinator.layoutGraphBand`. It carries `frameCount`, the bound the curves stop at, which
    ///   is deliberately not a parameter of its own: the number is an input to the drawing and so has
    ///   to be inside the key, and a second copy travelling beside it is a second thing to keep in
    ///   step.
    func update(content: TimelineGraphBand.Content, pixelsPerFrame: CGFloat,
                visibleX: ClosedRange<CGFloat>) {
        // A pinch changes `pixelsPerFrame` without changing a curve, and it changes every x on the
        // band — so both halves gate the redraw, exactly as `TimelineKeyMarkerBand.update` does.
        let changed = content != self.content
            || pixelsPerFrame != self.pixelsPerFrame
            || visibleX != self.visibleX
        self.content = content
        self.pixelsPerFrame = pixelsPerFrame
        self.visibleX = visibleX
        accessibilityValue = TimelineGraphBand.encode(content)
        if changed { setNeedsDisplay() }
    }

    /// **The scroll fast path.** A horizontal scroll changes nothing the layout key carries and
    /// everything this view draws, so it arrives here rather than through `relayout()` — the shape
    /// `movePlayhead` has for `currentFrame`, and for the same reason: the alternative is a full
    /// re-layout on every delegate callback of the gesture that fires most often.
    func setVisibleX(_ range: ClosedRange<CGFloat>) {
        guard range != visibleX else { return }
        visibleX = range
        setNeedsDisplay()
    }

    /// The keys drawn with a ring. Gated on inequality for `update`'s reason — a marquee's `.changed`
    /// fires many times a second and most ticks select nothing new.
    func setSelection(_ keys: Set<TimelineGraphBand.KeyRef>) {
        guard keys != selection else { return }
        selection = keys
        // **The ringed count reaches accessibility** — TODO (59). It is the same `selection` the
        // rings are drawn from, so a test reading it is reading what is on screen rather than a
        // parallel counter; and the marquee is the only thing that fills this set with more than one,
        // which is what makes "a finger drew no rubber band" observable at all.
        refreshGestureAccessibility()
        setNeedsDisplay()
    }

    /// The node whose handles are drawn. Gated on inequality for `setSelection`'s reason.
    func setFocus(_ key: TimelineGraphBand.KeyRef?) {
        guard key != focus else { return }
        focus = key
        refreshGestureAccessibility()
        setNeedsDisplay()
    }

    /// The dragged node's number, or nil for no drag. Gated the same way — a drag's `.changed` fires
    /// many times a second and most ticks leave the printed string identical, since the readout is
    /// rounded to the parameter's own precision.
    func setReadout(_ value: TimelineGraphBand.Readout?) {
        guard value != readout else { return }
        readout = value
        refreshGestureAccessibility()
        setNeedsDisplay()
    }

    /// The band's second accessibility slot — see `TimelineGraphBand.encodeGesture`, which is where
    /// the choice to use the label rather than widen the value is argued.
    private func refreshGestureAccessibility() {
        accessibilityLabel = TimelineGraphBand.encodeGesture(focus: focus, readout: readout?.text,
                                                            selectedCount: selection.count)
    }

    /// **A node's column, in window coordinates — what the node menu's popover anchors to.**
    ///
    /// A column rather than a dot, matching `TimelineRowView.rectInWindow(fromFrame:toFrame:)`: a
    /// popover pointing at a 5 pt circle has nothing to point at, and the frame's column is the same
    /// rect the cel menu one row up would hang off at that frame. Full band height for the same
    /// reason — the arrow then meets the band's edge rather than crossing the curves.
    func nodeRectInWindow(_ ref: TimelineGraphBand.KeyRef, pixelsPerFrame: CGFloat) -> CGRect {
        let rect = CGRect(x: TimelineKeyMarkers.columnX(frame: ref.frame,
                                                        pixelsPerFrame: pixelsPerFrame),
                          y: 0, width: max(pixelsPerFrame, 1), height: bounds.height)
        return convert(rect, to: nil)
    }

    /// The rubber band, in this view's own coordinates. Nil hides it.
    func setMarquee(_ rect: CGRect?) {
        guard let rect else { marqueeView.isHidden = true; return }
        marqueeView.isHidden = false
        marqueeView.frame = rect.standardized
        bringSubviewToFront(marqueeView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The band's height is fixed but its *view* is as wide as the track, which grows as the
        // artist scrolls right (`displayedFrameCount`). The curves stop at the document's own length
        // (`Content.frameCount`) and so do not follow that growth, but the backing store does: a
        // resize discards it, and a resize with no key change would otherwise leave the band blank
        // until something else happened to invalidate it.
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        // Timed because `PlaybackTrace` measured a stall that runs entirely in the runloop's
        // source half, *after* the last `updateUIView` returns — which is where `CALayer`
        // display happens, and this is the only `draw(_:)` on the editing path.
        PlaybackTrace.span(.viewDraw) { drawNow(rect) }
    }

    private func drawNow(_ rect: CGRect) {
        guard let content,
              let sampling = TimelineGraphBand.sampling(in: rect,
                                                        visibleX: visibleX,
                                                        pixelsPerFrame: pixelsPerFrame,
                                                        frameCount: content.frameCount)
        else { return }

        // TODO (38)(a): "Same with the graph editor." The identical line at the identical x
        // (`TimelineKeyMarkers.columnX`, `TimelineGridlinesView.lineColor`), drawn here rather than
        // relying on `TimelineGridlinesView` showing through from behind — this view paints its own
        // near-opaque backdrop (`TimelineGraphBand.backgroundWhite`) over that view in `contentView`'s
        // z-order, which would wash a line drawn only there out to nothing. Drawn first, so it sits
        // behind every curve below. Spans the full row width the backdrop already covers rather than
        // stopping at the document's `content.frameCount` — `sampling` stops there because a curve has
        // nothing to say past the document's end, but the ruled panel underneath continues exactly as
        // far as `TimelineGridlinesView` does on the rows beside it.
        let displayedFrameCount = max(content.frameCount, Int((bounds.width / pixelsPerFrame).rounded(.up)))
        TimelineGridlinesView.lineColor.setFill()
        for frame in TimelineRulerClip.frames(in: rect, pixelsPerFrame: pixelsPerFrame,
                                              frameCount: displayedFrameCount) {
            let x = TimelineKeyMarkers.columnX(frame: frame, pixelsPerFrame: pixelsPerFrame)
            UIRectFill(CGRect(x: x, y: 0, width: TimelineKeyMarkers.gridlineWidth, height: bounds.height))
        }

        let channels = drawnChannels(content.channels)
        for channel in channels {
            let range = channel.axis
            let colour = TimelineGraphBand.colour(forDescriptorIndex: channel.descriptorIndex)
            // **A channel that is not an animation is dashed and dimmed, and keeps its hue** —
            // `TimelineGraphBand.Channel.isAnimated`. The hue is what says *which* channel and must
            // not move; what the dash says is that this line is flat because there is nothing to
            // animate, rather than because the artist authored a hold.
            let stroke = colour.uiColor(alpha: channel.isAnimated ? 1 : TimelineGraphBand.flatAlpha)

            // One sample per point of width — `CurveEditor.curvePath`'s density, which is what makes
            // a bezier read as a curve rather than as a chain of chords. The overshoot a bezier can
            // take outside `uiRange` is drawn at its true y and cut by this view's own context;
            // clamping it would draw a flat run along the rim that the curve does not have.
            let path = UIBezierPath()
            for index in 0..<sampling.count {
                let x = sampling.x(at: index)
                let time = TimelineGraphBand.time(atX: x, pixelsPerFrame: pixelsPerFrame)
                let y = TimelineGraphBand.y(ofValue: channel.curve.evaluate(at: time),
                                            in: range,
                                            bandHeight: bounds.height)
                let point = CGPoint(x: x, y: y)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            stroke.setStroke()
            path.lineWidth = TimelineGraphBand.lineWidth
            path.lineJoinStyle = .round
            if !channel.isAnimated {
                path.setLineDash(TimelineGraphBand.flatDash, count: TimelineGraphBand.flatDash.count,
                                 phase: 0)
            }
            path.stroke()

            // A dot per key, so the frames the artist authored are legible against the frames the
            // evaluator filled in. Filled in the curve's own colour with a dark rim, which is the
            // key-marker band's answer to the same problem one row up: a single colour disappears
            // against half the backgrounds it can land on.
            //
            // **The dot is the key's own value, and it is deliberately not always on the line.**
            // `AnimationCurve.step` quantises time *down* onto a multiple of the step, anchored at
            // frame 0 of the curve's time base — so at `step > 1` a key on an off-parity frame holds
            // a value the animation never outputs: the polyline at that x is the value the curve had
            // at the step boundary below it. Two truths, and both are wanted. The line is what the
            // animation **does**, which is the whole reason to read a graph editor; the dot is where
            // the key **is**, which is what D3 will hand the artist to drag — moving the dot onto
            // the line would make that handle report a value no key holds. What the two must not do
            // is look like a mistake, so where they differ the divergence is drawn: a hairline stem
            // from the key down to the line it belongs to.
            let slack = TimelineGraphBand.keyRadius
            let keyWindow = (sampling.minX - slack)...(sampling.maxX + slack)
            for key in channel.curve.keys {
                let x = TimelineGraphBand.x(ofFrame: key.frame, pixelsPerFrame: pixelsPerFrame)
                guard keyWindow.contains(x) else { continue }
                let y = TimelineGraphBand.y(ofValue: key.value, in: range, bandHeight: bounds.height)

                if let onCurve = TimelineGraphBand.stem(forKeyAt: key.frame, in: channel.curve) {
                    let stem = UIBezierPath()
                    stem.move(to: CGPoint(x: x, y: y))
                    stem.addLine(to: CGPoint(x: x,
                                             y: TimelineGraphBand.y(ofValue: onCurve, in: range,
                                                                    bandHeight: bounds.height)))
                    stem.lineWidth = TimelineGraphBand.stemWidth
                    stroke.withAlphaComponent(TimelineGraphBand.stemAlpha).setStroke()
                    stem.stroke()
                }

                let dot = UIBezierPath(ovalIn: CGRect(x: x - TimelineGraphBand.keyRadius,
                                                      y: y - TimelineGraphBand.keyRadius,
                                                      width: TimelineGraphBand.keyRadius * 2,
                                                      height: TimelineGraphBand.keyRadius * 2))
                dot.lineWidth = 1
                if channel.isAnimated {
                    stroke.setFill()
                    UIColor.black.withAlphaComponent(0.6).setStroke()
                    dot.fill()
                    dot.stroke()
                } else {
                    // **Hollow, in the channel's own colour.** A flat channel's keys still have to be
                    // findable — they are what a tap removes, and removing the last of them is the
                    // only way to be rid of the track — but a filled dot on a dashed line reads as an
                    // animation whose curve has been drawn wrong.
                    stroke.setStroke()
                    dot.stroke()
                }

                // A ring rather than a bigger or differently coloured dot: the dot's own size says
                // "a key is here" and its colour says which channel, and a selection that changed
                // either would look like the key had moved or changed channel.
                guard selection.contains(TimelineGraphBand.KeyRef(parameterID: channel.parameterID,
                                                                  frame: key.frame)) else { continue }
                let ring = UIBezierPath(ovalIn: CGRect(x: x - TimelineGraphBand.selectedKeyRadius,
                                                       y: y - TimelineGraphBand.selectedKeyRadius,
                                                       width: TimelineGraphBand.selectedKeyRadius * 2,
                                                       height: TimelineGraphBand.selectedKeyRadius * 2))
                UIColor.white.setStroke()
                ring.lineWidth = 1.5
                ring.stroke()
            }
        }

        drawHandles(in: channels)
        drawReadout(in: channels)
    }

    /// **The focused node's two bezier handles — the owner's *"line and two nodes"*** (38)(b).
    ///
    /// Drawn after every curve, so the control the finger is aiming at is never underneath one; and
    /// in white rather than in the channel's own hue, because the hue means *which channel* (§11.3's
    /// palette ruling) and a second white object on one curve cannot be mistaken for a ninth channel.
    /// The dots are joined **through the key**, which is what makes the pair read as one straight
    /// line pivoting on the node rather than as two unrelated marks.
    private func drawHandles(in channels: [TimelineGraphBand.Channel]) {
        guard let focus,
              let channel = channels.first(where: { $0.parameterID == focus.parameterID }),
              let key = channel.curve.key(atFrame: focus.frame)
        else { return }
        let handles = TimelineGraphBand.handles(of: focus, in: channels,
                                                pixelsPerFrame: pixelsPerFrame, bandHeight: bounds.height)
        guard !handles.isEmpty else { return }
        let origin = CGPoint(x: TimelineGraphBand.x(ofFrame: key.frame, pixelsPerFrame: pixelsPerFrame),
                             y: TimelineGraphBand.y(ofValue: key.value, in: channel.axis,
                                                    bandHeight: bounds.height))
        let line = UIBezierPath()
        for handle in handles {
            line.move(to: origin)
            line.addLine(to: handle.point)
        }
        UIColor.white.withAlphaComponent(0.8).setStroke()
        line.lineWidth = TimelineGraphBand.handleLineWidth
        line.stroke()
        for handle in handles {
            let dot = UIBezierPath(ovalIn: CGRect(x: handle.point.x - TimelineGraphBand.handleRadius,
                                                  y: handle.point.y - TimelineGraphBand.handleRadius,
                                                  width: TimelineGraphBand.handleRadius * 2,
                                                  height: TimelineGraphBand.handleRadius * 2))
            UIColor.white.setFill()
            UIColor.black.withAlphaComponent(0.6).setStroke()
            dot.lineWidth = 1
            dot.fill()
            dot.stroke()
        }
    }

    /// **The dragged node's value, in the parameter's own units** (38)(d).
    ///
    /// The text and where it goes are both `TimelineGraphBand`'s — this is the `NSAttributedString`
    /// and the rounded rect behind it, which is all a `draw(_:)` is allowed to own on this surface.
    /// The plate is what makes a number legible over a curve it happens to land on; without it the
    /// readout is unreadable exactly where the artist is looking.
    private func drawReadout(in channels: [TimelineGraphBand.Channel]) {
        guard let readout,
              let channel = channels.first(where: { $0.parameterID == readout.node.parameterID }),
              let key = channel.curve.key(atFrame: readout.node.frame)
        else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: UIColor.white
        ]
        let text = NSAttributedString(string: readout.text, attributes: attributes)
        let inset = CGSize(width: 5, height: 2)
        let size = CGSize(width: text.size().width + inset.width * 2,
                          height: text.size().height + inset.height * 2)
        let node = CGPoint(x: TimelineGraphBand.x(ofFrame: key.frame, pixelsPerFrame: pixelsPerFrame),
                           y: TimelineGraphBand.reachableY(ofValue: key.value, in: channel.axis,
                                                           bandHeight: bounds.height))
        let origin = TimelineGraphBand.readoutOrigin(node: node, size: size,
                                                     bandHeight: bounds.height, visibleX: visibleX)
        let plate = UIBezierPath(roundedRect: CGRect(origin: origin, size: size), cornerRadius: 3)
        UIColor.black.withAlphaComponent(0.75).setFill()
        plate.fill()
        text.draw(at: CGPoint(x: origin.x + inset.width, y: origin.y + inset.height))
    }
}

/// One layer's row of cel blocks. Owns a single pan + tap recognizer for the whole row rather
/// than one per block/handle: which zone (left-handle / body / right-handle / gap) a drag acts
/// on is decided once, from the touch's starting point, at `shouldReceive touch:` time — before
/// the pan recognizer even begins — and held for that gesture's lifetime. That sidesteps the
/// SwiftUI failure mode entirely (no hand-off between sibling views mid-drag, because there's
/// only ever one recognizer involved) and lets a gap-touch simply decline to be received at all,
/// so the enclosing ScrollView is free to scroll instead.
private final class TimelineRowView: UIView {
    weak var coordinator: TimelineTrackView.Coordinator?
    var layerIndex: Int = 0
    /// The layer's identity as well as its slot, because a `CelRef` addresses a cel by id — and
    /// `layerIndex` is a position that a layer reorder moves out from under it.
    var layerID: UUID = UUID()
    var pixelsPerFrame: CGFloat = 30
    var isCurrentLayer: Bool = false

    private struct Segment {
        enum Kind {
            case cel(Cel, arrayIndex: Int)
            case gap(start: Int, length: Int)
        }
        let kind: Kind
        let start: Int
        let length: Int
    }

    private enum Zone {
        case leftHandle(celIndex: Int, baselineStart: Int, baselineEnd: Int)
        case rightHandle(celIndex: Int, baselineStart: Int, baselineEnd: Int)
        case body(celIndex: Int, baselineStart: Int)
        case gap(start: Int, length: Int)
    }

    private var segments: [Segment] = []
    private var celViews: [UUID: CelBlockView] = [:]
    /// This layer's animation keys, drawn over the bottom edge of the blocks rather than beside them.
    /// Added in `init` and re-fronted in `update`, because the cel views are created lazily there and
    /// would otherwise land on top of it.
    private let keyMarkers = TimelineKeyMarkerBand()
    /// TRANSFORM_LAYER.md §5.5's ghost blocks — the frames of this row a Repeat above it is showing
    /// as an earlier frame — drawn *over* the blocks and under the key markers, for the same
    /// re-fronting reason: a block sitting on a repeated frame is not what is on screen there, and
    /// a wash over it is what says so.
    private let repeatGhosts = TimelineRepeatGhostBand()
    private var pendingZone: Zone?
    private var activeZone: Zone?

    /// A block that is currently picked up, drawn by the coordinator's ghost instead of by this row.
    /// Set on every `relayout` while a drag is in flight — including on the rows the block is
    /// merely passing over, which is why it is keyed by id rather than by a flag on one view.
    var hiddenCelID: UUID?

    /// The drag this row should preview making room for, if the block in hand is currently hovering
    /// over *this* layer — nil on every other row, including the source row once the finger has
    /// moved to a different layer. Set alongside `hiddenCelID` on every `relayout`; see
    /// `dragDisplacements(cels:)` for the math and for why only the target row moves.
    var dragPreview: TimelineTrackView.Coordinator.BlockDrag?

    /// What `dragDisplacements` computed for each cel the last time `update` ran, so the eased
    /// animation only fires when the preview actually *changes*. `update` re-runs on every relayout,
    /// and a live drag re-lays-out on every `.changed` event (`updateBlockDrag` calls `relayout()`
    /// precisely so this preview tracks the finger) — without this cache, a block that isn't moving
    /// would have `UIView.animate` restarted against it dozens of times a second and never visibly
    /// settle into place.
    private var appliedDisplacementFrames: [UUID: Int] = [:]

    lazy var panRecognizer: UIPanGestureRecognizer = {
        let gr = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        gr.maximumNumberOfTouches = 1
        gr.delegate = self
        return gr
    }()

    /// **No delegate, unlike the other two**, and that is the difference between them: the pan and
    /// the long press are only offered a touch that landed in the zone they act on, and the tap is
    /// offered every touch on the row and decides in `handleTap` instead.
    lazy var tapRecognizer: UITapGestureRecognizer = {
        let gr = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        return gr
    }()

    lazy var longPressRecognizer: UILongPressGestureRecognizer = {
        let gr = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        gr.minimumPressDuration = 0.5
        gr.numberOfTouchesRequired = 1
        gr.allowableMovement = 20
        gr.delegate = self
        return gr
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        addSubview(repeatGhosts)
        addSubview(keyMarkers)
        addGestureRecognizer(panRecognizer)
        addGestureRecognizer(tapRecognizer)
        addGestureRecognizer(longPressRecognizer)
        tapRecognizer.require(toFail: panRecognizer)
        tapRecognizer.require(toFail: longPressRecognizer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Names this row's three recognizers so `ActionRecorder` can see them. Free when the recorder
    /// is off — see `TimelineTrackView.makeUIView` for what a name is and is not.
    func nameRecognizers(poolSlot: Int) {
        panRecognizer.name = "timeline.row\(poolSlot).resize"
        tapRecognizer.name = "timeline.row\(poolSlot).tap"
        longPressRecognizer.name = "timeline.row\(poolSlot).press"
    }

    /// **`displayedFrameCount` is the *track's* laid-out length, not the scene's** — the trailing
    /// gap this draws runs to the right-hand edge of what is laid out, which is two screenfuls past
    /// wherever the artist has scrolled, so there is always empty slot to tap on. See
    /// `TimelineTrackView.Coordinator.displayedFrameCount(contentEndFrame:contentOffsetX:viewportWidth:pixelsPerFrame:)`.
    func update(cels: [Cel], displayedFrameCount: Int, markers: PlacedKeys,
                ghosts: [CanvasManager.RepeatGhost] = []) {
        var result: [Segment] = []
        var cursor = 0
        let ordered = cels.enumerated().sorted { $0.element.startFrame < $1.element.startFrame }
        for (arrayIndex, cel) in ordered {
            if cel.startFrame > cursor {
                result.append(Segment(kind: .gap(start: cursor, length: cel.startFrame - cursor), start: cursor, length: cel.startFrame - cursor))
            }
            result.append(Segment(kind: .cel(cel, arrayIndex: arrayIndex), start: cel.startFrame, length: cel.frameCount))
            cursor = max(cursor, cel.endFrame)
        }
        if cursor < displayedFrameCount {
            result.append(Segment(kind: .gap(start: cursor, length: displayedFrameCount - cursor), start: cursor, length: displayedFrameCount - cursor))
        }
        segments = result

        let currentIDs = Set(cels.map(\.id))
        for (id, view) in celViews where !currentIDs.contains(id) {
            view.removeFromSuperview()
            celViews.removeValue(forKey: id)
        }
        appliedDisplacementFrames = appliedDisplacementFrames.filter { currentIDs.contains($0.key) }

        let displacements = dragDisplacements(cels: cels)

        for segment in segments {
            guard case .cel(let cel, let arrayIndex) = segment.kind else { continue }
            let view = celViews[cel.id] ?? {
                let v = CelBlockView()
                addSubview(v)
                celViews[cel.id] = v
                return v
            }()
            let displacedFrames = displacements[cel.id] ?? 0
            let slotX = TimelineKeyMarkers.columnX(frame: segment.start + displacedFrames, pixelsPerFrame: pixelsPerFrame)
            let slotWidth = CGFloat(segment.length) * pixelsPerFrame
            let isReference = coordinator.map {
                $0.canvasManager.isInterpolateMode
                    && $0.canvasManager.isInterpolationReference(celID: cel.id, inLayer: layerID)
            } ?? false
            let targetRect = CGRect(x: slotX, y: 0, width: slotWidth, height: bounds.height).insetBy(dx: 2, dy: 2)
            if (appliedDisplacementFrames[cel.id] ?? 0) != displacedFrames {
                // Only a *change* in the preview re-triggers the ease — see this row's
                // `appliedDisplacementFrames` doc comment for why re-arming it on every relayout
                // would never let a block visibly settle. `.beginFromCurrentState` matters here
                // specifically: the finger can reverse direction mid-ease (drag past a block, then
                // back before it's finished sliding out), and without it the second animation would
                // jump to the first one's declared end value instead of easing from wherever the
                // layer actually was.
                appliedDisplacementFrames[cel.id] = displacedFrames
                UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    view.setUntransformedFrame(targetRect)
                }
            } else {
                view.setUntransformedFrame(targetRect)
            }
            view.configure(isCurrent: isCurrentLayer, thumbnail: cel.thumbnail, isReference: isReference)
            view.setAccessibilityIdentifiers(base: "timeline.cel.\(layerIndex).\(arrayIndex)")
            // The `,ref` suffix is how a UI test reads the highlight: a border colour is not
            // reachable from XCUITest, and the whole point of the yellow is that the artist can see
            // which blocks are in play.
            view.accessibilityValue = "\(cel.startFrame),\(cel.frameCount)" + (isReference ? ",ref" : "")
            view.updateHandlePositions(handleWidth: Self.handleWidth(for: view.bounds.width))
            // Only the ghost draws a picked-up block. The row keeps the view around (and keeps its
            // accessibility identifier queryable) so nothing has to be rebuilt when it comes back.
            view.alpha = (cel.id == hiddenCelID) ? 0 : 1
        }

        // Marks and keys alike run in absolute document frames (§2.4, §2.26) and are a property of
        // the *layer*, so the band spans the whole track — including the frames this layer has no cel
        // on, where a keyframe is perfectly legal and is exactly the state the artist needs to see.
        // §5.5's ghosts span the whole row like the markers do, over the blocks: a repeated frame
        // may well hold a block of its own, and the wash is what says that block is not on screen.
        repeatGhosts.frame = bounds
        repeatGhosts.update(ghosts: ghosts, pixelsPerFrame: pixelsPerFrame,
                            identifier: "timeline.repeatGhosts.\(layerIndex)")
        bringSubviewToFront(repeatGhosts)
        keyMarkers.frame = CGRect(x: 0, y: bounds.height - TimelineKeyMarkers.bandHeight,
                                  width: bounds.width, height: TimelineKeyMarkers.bandHeight)
        keyMarkers.update(markers: markers, pixelsPerFrame: pixelsPerFrame,
                          identifier: "timeline.keyMarkers.\(layerIndex)")
        bringSubviewToFront(keyMarkers)
    }

    /// Repaints one block's picture and touches nothing else about it.
    ///
    /// **The narrow counterpart to `update(cels:displayedFrameCount:markers:)`**, and the reason it
    /// is narrow is PERFORMANCE.md §18.6: a tile arriving 400 ms after every edit used to rebuild
    /// every row of the track, and before that a whole SwiftUI pass over the editor. Nothing here
    /// moves a frame, mints a string or invalidates a `draw(_:)`.
    ///
    /// No-op for a cel this row has no view for — the row may not have been laid out yet, and
    /// `update` paints from `cel.thumbnail` when it is.
    func setThumbnail(_ image: UIImage?, forCel celID: UUID) {
        celViews[celID]?.setThumbnail(image)
    }

    /// How far (in frames) each of this row's blocks should slide to open the gap the dragged block
    /// would land in, keyed by cel id — the timeline's answer to `AnimationTimeline.rowOffset`, which
    /// does the layer panel's version of the same thing (a picked-up row's neighbours slide one slot
    /// the other way to open the drop). "One slot" there is a fixed row height; blocks here don't
    /// share a common width, so it's redefined as the dragged block's own length instead — the
    /// distance its departure actually opens up, or its arrival actually needs.
    ///
    /// This is a *preview*, not a rehearsal of what committing the drop will do. `shuffleCel` (same-
    /// layer reorder) and `pushOverlappingCels` (cross-layer landing) both preserve whatever gaps
    /// already sit between the *other* blocks; this doesn't attempt to, because doing so would mean
    /// re-deriving position-indexed gap bookkeeping live on every touch-move for a number that's
    /// discarded the instant the finger lifts and the real commit runs from the actual model instead.
    /// Every block that's normally contiguous with its neighbours (the common case — `addCel` and
    /// `resizeCel*Edge` both leave things touching) previews in exactly the position the commit will
    /// put it in; a deliberately gapped layer can preview a few frames off from where `shuffleCel`
    /// ultimately lands it, which is a cosmetic mismatch during the drag, not a wrong result once it
    /// ends.
    private func dragDisplacements(cels: [Cel]) -> [UUID: Int] {
        guard let dragPreview else { return [:] }
        let others = cels.filter { $0.id != dragPreview.celID }.sorted { $0.startFrame < $1.startFrame }
        guard !others.isEmpty else { return [:] }

        // Same formula `celInsertionIndex` uses in `CanvasManager+BlockDrag.swift`: how many of this
        // row's other blocks the dragged one would land after, measured against each one's midpoint
        // rather than its start so a small nudge near a boundary doesn't flip the order.
        let targetOrder = others.filter {
            CGFloat($0.startFrame) + CGFloat($0.frameCount) / 2 <= CGFloat(dragPreview.targetStartFrame)
        }.count

        var result: [UUID: Int] = [:]
        if dragPreview.sourceLayerIndex == layerIndex {
            // Same-layer drag: the block already holds one of these slots — hidden by `hiddenCelID`,
            // not removed from `cels` — so this is a reshuffle. Blocks strictly between its old slot
            // and its new one close the gap it's leaving and open the one it's landing in.
            let sourceOrder = others.filter { $0.startFrame < dragPreview.originStartFrame }.count
            guard sourceOrder != targetOrder else { return [:] }
            let direction = targetOrder > sourceOrder ? -1 : 1
            let lo = min(sourceOrder, targetOrder), hi = max(sourceOrder, targetOrder)
            for (index, other) in others.enumerated() where index >= lo && index < hi {
                result[other.id] = direction * dragPreview.frameCount
            }
        } else {
            // Cross-layer drag: there is no old slot in this row to close, only a new one to open —
            // everything from the landing point on makes room by moving later. Nothing before it
            // moves, since (unlike the same-layer case) it was never displaced from there.
            for (index, other) in others.enumerated() where index >= targetOrder {
                result[other.id] = dragPreview.frameCount
            }
        }
        return result
    }

    /// Fixed handle width rather than a fraction of the block: at high zoom a wide block would
    /// otherwise grow an oversized resize hitbox that eats most of the body, making a plain swipe
    /// (meant to scroll/move) register as an edge resize instead.
    private static func handleWidth(for width: CGFloat) -> CGFloat {
        let preferred: CGFloat = 14
        return min(preferred, max(width / 2 - 2, 4))
    }

    private func zone(at point: CGPoint) -> Zone? {
        for segment in segments {
            let segStartX = CGFloat(segment.start) * pixelsPerFrame
            let segEndX = CGFloat(segment.start + segment.length) * pixelsPerFrame
            guard point.x >= segStartX, point.x < segEndX else { continue }
            switch segment.kind {
            case .gap(let start, let length):
                return .gap(start: start, length: length)
            case .cel(let cel, let arrayIndex):
                let width = segEndX - segStartX
                let hw = Self.handleWidth(for: width)
                let localX = point.x - segStartX
                if localX < hw {
                    return .leftHandle(celIndex: arrayIndex, baselineStart: cel.startFrame, baselineEnd: cel.endFrame)
                }
                if localX > width - hw {
                    return .rightHandle(celIndex: arrayIndex, baselineStart: cel.startFrame, baselineEnd: cel.endFrame)
                }
                return .body(celIndex: arrayIndex, baselineStart: cel.startFrame)
            }
        }
        return nil
    }

    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        guard let coordinator else { return }
        switch gr.state {
        case .began:
            activeZone = pendingZone
            switch activeZone {
            case .leftHandle, .rightHandle:
                guard coordinator.canvasManager.beginStructureGesture() else { activeZone = nil; return }
            case .body, .gap, .none:
                break
            }
        case .changed:
            guard let zone = activeZone else { return }
            let frameDelta = Int((gr.translation(in: self).x / pixelsPerFrame).rounded())
            switch zone {
            case .leftHandle(let celIndex, let baselineStart, _):
                coordinator.resizeLeft(layerIndex: layerIndex, celIndex: celIndex, newStartFrame: baselineStart + frameDelta)
            case .rightHandle(let celIndex, _, let baselineEnd):
                coordinator.resizeRight(layerIndex: layerIndex, celIndex: celIndex, newEndFrame: baselineEnd + frameDelta)
            case .body, .gap:
                break
            }
        case .ended, .cancelled, .failed:
            switch activeZone {
            case .leftHandle, .rightHandle:
                // Cancelling mid-resize leaves the block where it currently sits, so there's still
                // a real change to record; only an outright failure before `.changed` has nothing.
                if gr.state == .failed {
                    coordinator.canvasManager.cancelStructureGesture()
                } else {
                    coordinator.canvasManager.commitStructureGesture(label: .resizeFrame)
                }
            case .body, .gap, .none:
                break
            }
            activeZone = nil
            pendingZone = nil
        default:
            break
        }
    }

    /// Press and hold a block for half a second to pick it up, then move it anywhere in the
    /// timeline — along its own row to re-time or reorder it, or up and down onto another layer.
    /// The pan recognizer deliberately declines body touches (see `shouldReceive`) so a plain swipe
    /// there scrolls the timeline instead of dragging blocks.
    ///
    /// This means drag-reorder in every mode, interpolate included. Setting a block as an
    /// interpolation reference is `InterpolateBar`'s button, not a gesture here — overloading this
    /// recognizer by mode would take re-timing away exactly while the artist is working on timing.
    ///
    /// The whole drag is reported in the *content view's* coordinates, not this row's. A recognizer
    /// keeps receiving its touch wherever it travels, so a press that began here still reports
    /// positions once the finger is over another layer's row — which is exactly what makes one
    /// gesture able to cross rows. Resolving those positions against the row that happened to start
    /// the drag would put every cross-layer drop back on the source layer.
    ///
    /// Nothing is committed to the model until the finger lifts (`endBlockDrag`). The drag used to
    /// call `moveCel` on every `.changed`, which cannot express a drop that might be *refused* — a
    /// raster block over a vector layer has to be able to spring back untouched — and could not
    /// preview a cross-layer landing without actually performing it first.
    @objc private func handleLongPress(_ gr: UILongPressGestureRecognizer) {
        guard let coordinator, let contentView = superview else { return }
        switch gr.state {
        case .began:
            let point = gr.location(in: self)
            guard let z = zone(at: point), case .body(let celIndex, _) = z,
                  coordinator.canvasManager.layers.indices.contains(layerIndex),
                  coordinator.canvasManager.layers[layerIndex].cels.indices.contains(celIndex) else {
                gr.isEnabled = false; gr.isEnabled = true
                return
            }
            coordinator.beginBlockDrag(layerIndex: layerIndex, celIndex: celIndex,
                                       at: gr.location(in: contentView))
        case .changed:
            coordinator.updateBlockDrag(at: gr.location(in: contentView))
        case .ended:
            coordinator.endBlockDrag(cancelled: false)
        case .cancelled, .failed:
            coordinator.endBlockDrag(cancelled: true)
        default:
            break
        }
    }

    @objc private func handleTap(_ gr: UITapGestureRecognizer) {
        guard let coordinator else { return }
        let point = gr.location(in: self)
        guard let z = zone(at: point) else { return }
        let tappedFrame = Int(point.x / pixelsPerFrame)
        switch z {
        case .leftHandle(let celIndex, let start, let end), .rightHandle(let celIndex, let start, let end):
            coordinator.handleTapOnCel(layerIndex: layerIndex, celIndex: celIndex, tappedFrame: tappedFrame,
                                       anchor: rectInWindow(fromFrame: start, toFrame: end))
        case .body(let celIndex, let start):
            let end = coordinator.canvasManager.layers.indices.contains(layerIndex)
                && coordinator.canvasManager.layers[layerIndex].cels.indices.contains(celIndex)
                ? coordinator.canvasManager.layers[layerIndex].cels[celIndex].endFrame
                : start + 1
            coordinator.handleTapOnCel(layerIndex: layerIndex, celIndex: celIndex, tappedFrame: tappedFrame,
                                       anchor: rectInWindow(fromFrame: start, toFrame: end))
        case .gap(let start, let length):
            // Anchored to the single tapped slot, not the whole run of empty frames — a gap can be
            // hundreds of frames wide, and a popover centred on all of it would point nowhere near
            // the finger.
            let slot = max(start, min(tappedFrame, start + length - 1))
            coordinator.handleTapOnGap(layerIndex: layerIndex, start: start, length: length,
                                       tappedFrame: tappedFrame,
                                       anchor: rectInWindow(fromFrame: slot, toFrame: slot + 1))
        }
    }

    /// A frame span of this row, in window coordinates — what a menu popover anchors to.
    private func rectInWindow(fromFrame start: Int, toFrame end: Int) -> CGRect {
        let x = CGFloat(start) * pixelsPerFrame
        let width = max(CGFloat(end - start) * pixelsPerFrame, 1)
        return convert(CGRect(x: x, y: 0, width: width, height: bounds.height), to: nil)
    }
}

extension TimelineRowView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        guard let z = zone(at: point) else { return false }

        if gestureRecognizer === panRecognizer {
            switch z {
            case .leftHandle, .rightHandle:
                pendingZone = z
                return true
            case .body, .gap:
                pendingZone = nil
                return false
            }
        }

        if gestureRecognizer === longPressRecognizer {
            switch z {
            case .body:
                return true
            case .leftHandle, .rightHandle, .gap:
                return false
            }
        }

        return true
    }
}

/// Visual presentation of one cel block: thumbnail, border, and the two thin edge-handle bars.
/// Purely visual — all hit-testing/gesture logic lives on the owning `TimelineRowView`. The two
/// invisible marker views exist only so UI tests can locate a handle's on-screen position via
/// its own accessibility frame; they don't participate in touch handling.
private final class CelBlockView: UIView {
    private let thumbnailView = UIImageView()
    private let leftHandleBar = UIView()
    private let rightHandleBar = UIView()
    private let leftHandleMarker = UIView()
    private let rightHandleMarker = UIView()
    private let shadowView = UIView()
    private let referenceWash = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 4
        layer.masksToBounds = true
        layer.borderWidth = 1.5
        backgroundColor = UIColor.gray.withAlphaComponent(0.4)

        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        addSubview(thumbnailView)

        referenceWash.backgroundColor = UIColor.systemYellow.withAlphaComponent(0.28)
        referenceWash.isHidden = true
        addSubview(referenceWash)

        for bar in [leftHandleBar, rightHandleBar] {
            bar.backgroundColor = UIColor.white.withAlphaComponent(0.5)
            bar.layer.cornerRadius = 1.5
            addSubview(bar)
        }

        for marker in [leftHandleMarker, rightHandleMarker] {
            marker.backgroundColor = .clear
            addSubview(marker)
        }

        shadowView.backgroundColor = .black
        shadowView.alpha = 0
        insertSubview(shadowView, at: 0)

        isAccessibilityElement = true
        accessibilityTraits = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `isReference` wins over `isCurrent` for the border, and adds a wash over the thumbnail.
    ///
    /// Yellow is the brief's colour (step 2). It beats the current-layer blue because the two answer
    /// different questions and only one of them is scarce: which layer is current is visible from the
    /// playhead and the layer panel, whereas which blocks are feeding this interpolation is visible
    /// nowhere else. The wash is what makes it readable at a glance across a row of thumbnails —
    /// a border alone reads as "selected", which is the state it must not be confused with.
    func configure(isCurrent: Bool, thumbnail: UIImage?, isReference: Bool = false) {
        let border: UIColor = isReference
            ? .systemYellow
            : (isCurrent ? .systemBlue : UIColor.white.withAlphaComponent(0.15))
        layer.borderColor = border.cgColor
        layer.borderWidth = isReference ? 3 : 1.5
        referenceWash.isHidden = !isReference
        setThumbnail(thumbnail)
    }

    /// The picture half of `configure`, on its own.
    ///
    /// **Called through `TimelineRowView.setThumbnail` when a tile lands outside a relayout** —
    /// PERFORMANCE.md §18.6 — and by `configure` itself, so the two paths cannot come to disagree
    /// about what showing a tile means. `isHidden` is the half that would be missed by a hand-written
    /// second copy: a nil tile has to leave the block empty rather than showing the last one.
    func setThumbnail(_ image: UIImage?) {
        thumbnailView.image = image
        thumbnailView.isHidden = image == nil
        // **"1" when this block is carrying a picture, "0" when it is blank** —
        // `layerPanel.row.N.hasBaked`'s idiom, and it is written out rather than left to `isHidden`
        // because `isHidden` is not readable from XCUITest: a hidden `UIImageView` that has been made
        // an accessibility element still resolves and still reports `exists`. An earlier version of
        // the test below pinned the tile's arrival on that existence and **passed with the whole
        // install deleted**, which is why the state is a string rather than an inference.
        thumbnailView.accessibilityValue = image == nil ? "0" : "1"
    }

    /// Tints a dragged block's ghost by what would happen if it were dropped where it is — matching
    /// `TimelineDropIndicatorView`, so the block in hand and the slot under it agree.
    ///
    /// A refused drop fades the ghost as well as reddening it: "this is not going to land" reads
    /// faster as the block visibly losing substance than as a colour the artist has to interpret.
    func setDropVerdict(_ verdict: CanvasManager.CelDropVerdict) {
        switch verdict {
        case .allowed:
            layer.borderColor = UIColor.systemBlue.cgColor
            alpha = 1
        case .needsRasterization:
            layer.borderColor = UIColor.systemOrange.cgColor
            alpha = 1
        case .rejected:
            layer.borderColor = UIColor.systemRed.cgColor
            alpha = 0.45
        }
        layer.borderWidth = 2
    }

    private(set) var isLifted = false

    /// Scales the block up with a drop shadow while it's being dragged along the timeline, so the
    /// user can see which block the long press picked up.
    func setLifted(_ lifted: Bool) {
        guard isLifted != lifted else { return }
        isLifted = lifted
        if lifted {
            layoutShadow()
            shadowView.alpha = 0.35
            layer.masksToBounds = false
            transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
        } else {
            UIView.animate(withDuration: 0.15) {
                self.shadowView.alpha = 0
                self.transform = .identity
            } completion: { _ in
                if !self.isLifted { self.layer.masksToBounds = true }
            }
        }
    }

    private func layoutShadow() {
        shadowView.frame = bounds.insetBy(dx: -4, dy: -4)
        shadowView.layer.cornerRadius = layer.cornerRadius + 2
    }

    /// Positions the block without touching `frame`, whose behaviour is undefined while a
    /// non-identity `transform` is applied — which is exactly the case for a lifted block, and it is
    /// re-laid-out on every frame of the drag that lifted it. `bounds` + `center` are the
    /// transform-independent pair, so the block keeps its true size while scaled up.
    func setUntransformedFrame(_ rect: CGRect) {
        bounds = CGRect(origin: .zero, size: rect.size)
        center = CGPoint(x: rect.midX, y: rect.midY)
        if isLifted { layoutShadow() }
    }

    func setAccessibilityIdentifiers(base: String) {
        accessibilityIdentifier = base
        leftHandleMarker.accessibilityIdentifier = base + ".leftHandle"
        leftHandleMarker.isAccessibilityElement = true
        rightHandleMarker.accessibilityIdentifier = base + ".rightHandle"
        rightHandleMarker.isAccessibilityElement = true
        // **The picture, made queryable — the one thing on this block a test could not otherwise
        // see.** `setThumbnail` writes "1" or "0" into this element's `accessibilityValue`, so
        // "does this block carry a picture" is a string read rather than a pixel read.
        //
        // It is here because PERFORMANCE.md §18.6 took the tile out of `TimelineLayoutKey`: a
        // landed thumbnail now reaches the screen through `Coordinator.applyInstalledThumbnail`
        // alone, which is view code no logic test can reach. `layerPanel.row.N.hasBaked` is the same
        // idiom — an identified, otherwise-invisible element whose value stands for a state the
        // artist can see and a test could not.
        thumbnailView.accessibilityIdentifier = base + ".tile"
        thumbnailView.isAccessibilityElement = true
    }

    func updateHandlePositions(handleWidth: CGFloat) {
        thumbnailView.frame = bounds
        referenceWash.frame = bounds
        leftHandleBar.frame = CGRect(x: 4, y: 6, width: 3, height: max(bounds.height - 12, 0))
        rightHandleBar.frame = CGRect(x: bounds.width - 7, y: 6, width: 3, height: max(bounds.height - 12, 0))
        leftHandleMarker.frame = CGRect(x: 0, y: 0, width: handleWidth, height: bounds.height)
        rightHandleMarker.frame = CGRect(x: bounds.width - handleWidth, y: 0, width: handleWidth, height: bounds.height)
    }
}

/// **One of the shot's sound rows** — FILM_AND_SOUND.md §3.3, step F4b: its clips as blocks with their
/// waveforms, touched with the cel rows' own idioms. Drag a clip's edge to crop it; press and hold its body,
/// then drag, to move it; tap it to pick it (its volume and fades dock, `SoundClipBar`), and tap it again for
/// its menu (Split at Playhead, Delete). Every edit is `CanvasManager`'s sound verbs, one undo step a gesture.
///
/// **The view covers only the visible window** (`setWindow`), never the whole track: a recording minutes long
/// is tens of thousands of points wide at the timeline's zoom, and a backing store that wide would be tens of
/// megabytes a row. It draws the clips that cross the window, offset by `originX`.
private final class TimelineSoundRowView: UIView, UIGestureRecognizerDelegate {
    weak var coordinator: TimelineTrackView.Coordinator?

    private var track = SoundTrack(name: "")
    private var trackIndex = 0
    private var fps = 24
    private var pixelsPerFrame: CGFloat = 30
    private var waveforms: [SoundAssetID: SoundWaveform] = [:]
    private var selectedClip: UUID?
    private var top: CGFloat = 0
    private var rowHeight: CGFloat = 0
    /// The track x the view's left edge stands on.
    private var originX: CGFloat = 0

    /// What a touch is on: an edge of a clip, its body, or the row between clips.
    private enum Zone {
        case head(UUID, startFrame: Int)
        case tail(UUID, endFrame: Int)
        case body(UUID, startFrame: Int)
    }
    private var pendingZone: Zone?
    private var activeZone: Zone?

    lazy var panRecognizer: UIPanGestureRecognizer = {
        let gr = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        gr.maximumNumberOfTouches = 1
        gr.delegate = self
        return gr
    }()
    private lazy var pressRecognizer: UILongPressGestureRecognizer = {
        let gr = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
        gr.minimumPressDuration = 0.3
        gr.allowableMovement = 20
        gr.delegate = self
        return gr
    }()
    private lazy var tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        addGestureRecognizer(panRecognizer)
        addGestureRecognizer(pressRecognizer)
        addGestureRecognizer(tapRecognizer)
        tapRecognizer.require(toFail: panRecognizer)
        tapRecognizer.require(toFail: pressRecognizer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Named for `ActionRecorder`, by pool slot — `TimelineRowView.nameRecognizers`'s reason.
    func nameRecognizers(poolSlot: Int) {
        panRecognizer.name = "timeline.sound\(poolSlot).crop"
        pressRecognizer.name = "timeline.sound\(poolSlot).press"
        tapRecognizer.name = "timeline.sound\(poolSlot).tap"
    }

    func configure(track: SoundTrack, trackIndex: Int, top: CGFloat, height: CGFloat, fps: Int,
                   pixelsPerFrame: CGFloat, waveforms: [SoundAssetID: SoundWaveform], selectedClip: UUID?) {
        self.track = track
        self.trackIndex = trackIndex
        self.top = top
        self.rowHeight = height
        self.fps = max(fps, 1)
        self.pixelsPerFrame = pixelsPerFrame
        self.waveforms = waveforms
        self.selectedClip = selectedClip
        frame = CGRect(x: originX, y: top, width: frame.width, height: height)
        refreshAccessibility()
        setNeedsDisplay()
    }

    /// Moves the view over the visible part of the track and redraws it there.
    func setWindow(_ window: ClosedRange<CGFloat>) {
        let next = CGRect(x: window.lowerBound, y: top, width: window.upperBound - window.lowerBound, height: rowHeight)
        guard next != frame else { return }
        originX = window.lowerBound
        frame = next
        refreshAccessibility()
        setNeedsDisplay()
    }

    // MARK: - Geometry

    private func startFrame(_ clip: SoundClip) -> Double { clip.start.seconds }
    private func endFrame(_ clip: SoundClip) -> Double { startFrame(clip) + SoundEdit.frameLength(of: clip, fps: fps) }

    /// The clip's rect in this view's coordinates (it may run past either side).
    private func rect(of clip: SoundClip) -> CGRect {
        let minX = CGFloat(startFrame(clip)) * pixelsPerFrame - originX
        let maxX = CGFloat(endFrame(clip)) * pixelsPerFrame - originX
        return CGRect(x: minX, y: 1, width: max(maxX - minX, 1), height: max(bounds.height - 2, 1))
    }

    private func zone(at point: CGPoint) -> Zone? {
        for clip in track.clips {
            let r = rect(of: clip)
            guard point.x >= r.minX, point.x < r.maxX else { continue }
            let handle = min(14, max(r.width / 2 - 2, 4))
            if point.x < r.minX + handle { return .head(clip.id, startFrame: Int(startFrame(clip).rounded())) }
            if point.x > r.maxX - handle { return .tail(clip.id, endFrame: Int(endFrame(clip).rounded())) }
            return .body(clip.id, startFrame: Int(startFrame(clip).rounded()))
        }
        return nil
    }

    // MARK: - Gestures

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let z = zone(at: touch.location(in: self))
        if gestureRecognizer === panRecognizer {
            switch z {
            case .head, .tail: pendingZone = z; return true
            case .body, .none: return false
            }
        }
        if gestureRecognizer === pressRecognizer {
            if case .body = z { return true }
            return false
        }
        return true
    }

    /// A crop: the edge follows the finger in whole frames, one undo step from touch-down to lift.
    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        guard let manager = coordinator?.canvasManager else { return }
        switch gr.state {
        case .began:
            activeZone = pendingZone
            if activeZone != nil, !manager.beginSoundGesture() { activeZone = nil }
        case .changed:
            let delta = Int((gr.translation(in: self).x / pixelsPerFrame).rounded())
            switch activeZone {
            case .head(let id, let start): manager.cropSoundClipHead(id, toStartFrame: start + delta)
            case .tail(let id, let end): manager.cropSoundClipTail(id, toEndFrame: end + delta)
            case .body, .none: break
            }
        case .ended, .cancelled, .failed:
            if activeZone != nil { manager.endSoundGesture(.cropSound, cancelled: gr.state != .ended) }
            activeZone = nil
            pendingZone = nil
        default:
            break
        }
    }

    private var pressOrigin: CGFloat = 0

    /// A move: press and hold the body, then drag; the clip follows in whole frames, one undo step.
    @objc private func handlePress(_ gr: UILongPressGestureRecognizer) {
        guard let manager = coordinator?.canvasManager, let contentView = superview else { return }
        switch gr.state {
        case .began:
            guard case .body = zone(at: gr.location(in: self)), manager.beginSoundGesture() else {
                gr.isEnabled = false; gr.isEnabled = true
                return
            }
            activeZone = zone(at: gr.location(in: self))
            pressOrigin = gr.location(in: contentView).x
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .changed:
            guard case .body(let id, let start) = activeZone else { return }
            let delta = Int(((gr.location(in: contentView).x - pressOrigin) / pixelsPerFrame).rounded())
            manager.moveSoundClip(id, toStartFrame: start + delta)
        case .ended, .cancelled, .failed:
            if case .body = activeZone { manager.endSoundGesture(.moveSound, cancelled: gr.state != .ended) }
            activeZone = nil
        default:
            break
        }
    }

    /// A tap picks the clip (its card docks); a tap on the picked clip opens its menu; a tap between clips puts
    /// the card away.
    @objc private func handleTap(_ gr: UITapGestureRecognizer) {
        guard let coordinator else { return }
        let manager = coordinator.canvasManager
        let point = gr.location(in: self)
        guard let z = zone(at: point) else { return manager.selectSoundClip(nil) }
        let id: UUID
        switch z {
        case .head(let clipID, _), .tail(let clipID, _), .body(let clipID, _): id = clipID
        }
        guard manager.selectedSoundClipID == id, let clip = track.clips.first(where: { $0.id == id }) else {
            return manager.selectSoundClip(id)
        }
        coordinator.onRequestMenu?(.sound(clipID: id, frame: manager.currentFrame),
                                   convert(rect(of: clip).intersection(bounds), to: nil))
    }

    // MARK: - Drawing

    override func draw(_ dirty: CGRect) {
        PlaybackTrace.span(.viewDraw) { drawNow(dirty) }
    }

    private func drawNow(_ dirty: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        for clip in track.clips {
            let r = rect(of: clip)
            let shown = r.intersection(bounds).intersection(dirty)
            guard !shown.isNull, shown.width > 0 else { continue }
            let picked = clip.id == selectedClip
            let body = UIBezierPath(roundedRect: r, cornerRadius: 4)
            UIColor.systemTeal.withAlphaComponent(picked ? 0.5 : 0.3).setFill()
            body.fill()
            context.saveGState()
            body.addClip()
            drawWaveform(of: clip, in: r, columns: shown)
            drawFades(of: clip, in: r)
            context.restoreGState()
            (picked ? UIColor.white : UIColor.systemTeal).setStroke()
            body.lineWidth = picked ? 2 : 1
            body.stroke()
            if picked {
                UIColor.white.setFill()
                UIRectFill(CGRect(x: r.minX + 2, y: r.midY - 8, width: 3, height: 16))
                UIRectFill(CGRect(x: r.maxX - 5, y: r.midY - 8, width: 3, height: 16))
            }
        }
    }

    /// One line a point across: the loudest the file is under that column, scaled by the clip's volume.
    private func drawWaveform(of clip: SoundClip, in r: CGRect, columns: CGRect) {
        guard let waveform = waveforms[clip.asset] else { return }
        let gain = CGFloat(min(SoundLevel.linear(dB: clip.gain), 2))
        let half = (r.height - 4) / 2
        let secondsPerPoint = 1 / (Double(pixelsPerFrame) * Double(fps))
        let sourceIn = clip.sourceIn.seconds
        UIColor.white.withAlphaComponent(0.75).setFill()
        var x = columns.minX.rounded(.down)
        while x < columns.maxX {
            let at = sourceIn + Double(x - r.minX) * secondsPerPoint
            if let peak = waveform.peak(fromSecond: at, toSecond: at + secondsPerPoint) {
                let high = min(CGFloat(peak.high) * gain, 1) * half
                let low = max(CGFloat(peak.low) * gain, -1) * half
                UIRectFill(CGRect(x: x, y: r.midY - high, width: 1, height: max(high - low, 1)))
            }
            x += 1
        }
    }

    /// The fades as ramps across the clip's corners — the shape a video editor draws.
    private func drawFades(of clip: SoundClip, in r: CGRect) {
        let pointsPerSecond = pixelsPerFrame * CGFloat(fps)
        let ramp = UIBezierPath()
        let fadeIn = CGFloat(clip.fadeIn.seconds) * pointsPerSecond
        let fadeOut = CGFloat(clip.fadeOut.seconds) * pointsPerSecond
        if fadeIn > 0 {
            ramp.move(to: CGPoint(x: r.minX, y: r.maxY))
            ramp.addLine(to: CGPoint(x: r.minX + fadeIn, y: r.minY))
            ramp.addLine(to: CGPoint(x: r.minX, y: r.minY))
            ramp.close()
        }
        if fadeOut > 0 {
            ramp.move(to: CGPoint(x: r.maxX, y: r.maxY))
            ramp.addLine(to: CGPoint(x: r.maxX - fadeOut, y: r.minY))
            ramp.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            ramp.close()
        }
        UIColor.black.withAlphaComponent(0.45).setFill()
        ramp.fill()
    }

    // MARK: - Accessibility

    /// **Each clip on screen is an element**, `timeline.soundClip.<row>.<clip>`, its value its frames and
    /// whether its waveform has arrived — what a UI test reads to see a crop land and a waveform drawn.
    private func refreshAccessibility() {
        accessibilityElements = track.clips.enumerated().compactMap { index, clip -> UIAccessibilityElement? in
            let shown = rect(of: clip).intersection(bounds)
            guard !shown.isNull, shown.width > 0 else { return nil }
            let element = UIAccessibilityElement(accessibilityContainer: self)
            element.accessibilityFrameInContainerSpace = shown
            element.accessibilityIdentifier = "timeline.soundClip.\(trackIndex).\(index)"
            element.accessibilityLabel = track.name
            element.accessibilityValue = String(format: "start %.2f end %.2f%@", startFrame(clip), endFrame(clip),
                                                waveforms[clip.asset] == nil ? "" : " waveform")
            element.accessibilityTraits = clip.id == selectedClip ? [.button, .selected] : .button
            return element
        }
    }
}
