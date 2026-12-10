import SwiftUI

struct AnimationTimeline: View {
    @ObservedObject var canvasManager: CanvasManager
    /// **The height the artist chose, in points, or nil while they have not.** Set by dragging the top
    /// bar (and by collapsing it); it does *not* grow on its own when layers are added (the tracks
    /// scroll instead), so the timeline never takes canvas space back without being asked.
    ///
    /// Nil is "the default for this window" (`TimelinePanelSize.defaultHeight`), and the default is
    /// re-derived from `availableHeight` every time it is read — so a timeline the artist never touched
    /// follows the window through a rotation or a Split View resize, and one they dragged stays the
    /// number of points they dragged it to (the rows are a fixed size, so *how many layers I can see*
    /// is what they chose). Not kept between launches, as it never was.
    @State private var artistHeight: CGFloat?
    /// Height at the start of the current resize drag, so the drag tracks its own translation
    /// rather than accumulating rounding from each `onChanged`.
    @State private var resizeStartHeight: CGFloat?

    /// Height available to the timeline's container, supplied by the parent so the maximum size
    /// respects Split View instead of assuming the whole screen.
    var availableHeight: CGFloat = 1024

    /// How tall the panel is right now: what the artist chose, else the default for this window.
    private var timelineHeight: CGFloat {
        get { artistHeight ?? TimelinePanelSize.defaultHeight(in: availableHeight) }
        nonmutating set { artistHeight = newValue }
    }

    private let rowHeight: CGFloat = 34
    /// The pinned ruler strip's height, above the scrolling rows.
    private let rulerHeight: CGFloat = 18
    /// How wide the pinned layer-name column is — which is also how far right the ruler strip starts,
    /// so a frame's number sits above the frame's column.
    private let nameColumnWidth: CGFloat = 110
    private let dragHandleHeight: CGFloat = 12
    private let collapsedBarHeight: CGFloat = 48
    private let miniToolbarHeight: CGFloat = 40
    private let dividerHeight: CGFloat = 1

    private var isCollapsed: Bool {
        timelineHeight <= TimelinePanelSize.collapsedHeight + 2
    }

    // The timeline's three menus (block options / gap "Add Drawing" / ruler loop-range) are a
    // popover hung off the thing that was tapped rather than a confirmation dialog centred on the
    // panel: `menuAnchor` is that thing's rect in window coordinates, reported up by
    // `TimelineTrackView`. A dialog was appearing over the timeline itself, covering the very block
    // or column it was about to act on.
    //
    // They used to be three independent `Bool` + payload + anchor triples (`showBlockMenu`/
    // `menuLayerIndex`/`menuCelIndex`/`blockMenuAnchor`, and the same shape twice more for the gap
    // and loop menus) wired to three separate `TimelineTrackView` callbacks. All three were always
    // the same underlying question — "is a menu open, and if so which one, over what, and where" —
    // asked three times, which is what the owner meant by "these two menus are coded off of the
    // same engine... make them into one": one `TimelineMenu` case answers all three at once, and it
    // is nil exactly when no menu is open, so there is no separate `Bool` to fall out of sync with
    // the payload it's supposed to be describing (the bug behind CHANGE 1's gap-menu gate was
    // exactly that kind of drift, just one state variable's worth instead of three's).
    //
    // `TimelineMenu` is a `typealias` for `TimelineTrackView.MenuRequest` rather than a fresh
    // private enum with the same three cases: `TimelineTrackView`'s own callback already has to
    // name a case for "which menu, with what payload" to fire it (see `onRequestMenu` there), and a
    // second, identically-shaped enum here would only exist to be switched into the first one on
    // every call — the same trap as `CanvasManager.CelDropRequest`, which `onRequestRasterizeConfirm`
    // already stores directly for the same reason.
    private typealias TimelineMenu = TimelineTrackView.MenuRequest
    @State private var timelineMenu: (menu: TimelineMenu, anchor: CGRect)?

    // Interpolate mode's options popover, opened by a second tap on the timeline's interpolate
    // button (the first tap enters the mode).
    @State private var showInterpolateOptions = false

    // Onion skin's panel, opened by a ~0.4s hold on the onion-skin button — TODO (69). Unlike
    // interpolate above, a plain tap on this one always toggles the mode; the hold is a second,
    // independent gesture on the same button rather than a second stage of the same tap.
    @State private var showOnionSkinOptions = false

    /// The frame-rate panel, opened by tapping the fps readout — KEYFRAMES.md §2.7. `@State` rather
    /// than a model flag for `graphChannelList`'s stated reason inverted: this one carries no rule
    /// about outliving its host, because its host is in both bars and never disappears.
    @State private var showFrameRateOptions = false

    /// A vector block dropped on a raster layer, waiting on the artist's answer. Non-nil raises the
    /// rasterize alert; the drop is only applied if they say yes. Held by identity (see
    /// `CanvasManager.CelDropRequest`) because the indices it came from can be renumbered while the
    /// alert is up.
    @State private var pendingRasterizeDrop: CanvasManager.CelDropRequest?

    /// **A block's Convert to Drawings** (AGENTS.md "Words"; VIDEO.md §8 stage 8 for a video, KEYFRAMES.md §6
    /// for keyframes), waiting on the artist's confirmation — KEYFRAMES.md §6's "say so at the bake" cost
    /// disclosure, the same shape `pendingRasterizeDrop` above uses for a different destructive-but-undoable
    /// block edit. `cels` is read at the moment the row was tapped so the alert's count can't drift from
    /// whatever a concurrent edit does to the block before the artist answers.
    @State private var pendingConversion: PendingConversion?

    private struct PendingConversion {
        let layerIndex: Int, celIndex: Int, cels: Int
        /// A video's frames become images (`bakeVideoToCels`, which poses each frame as it goes); an
        /// animated drawing becomes one drawing per run of frames that looks the same (`bakePoseToCels`).
        let fromVideo: Bool
    }

    // Press-and-hold reorder state for the pinned name column.
    /// The animation group whose header in the channel list is a name field, and `@State` for the reason the
    /// popovers just above are: there is no rule about it that the model has to be able to see.
    @State private var renamingAnimationGroupID: UUID?
    @State private var draggingRowID: UUID?
    @State private var dragTranslation: CGFloat = 0
    @State private var dragOffsetRows: Int = 0

    /// Where each of the three button-hung menus should appear, in global coordinates, reported by
    /// the buttons themselves through `AnchoredMenuAnchorKey`. The slot menu is not in here — its
    /// anchor is the tapped block, which arrives with the menu request.
    @State private var menuAnchors: [CanvasPresentation: CGRect] = [:]

    /// The ruler pinned above the rows. Held here because SwiftUI places it (`TimelineRulerStrip`) and
    /// the track drives it (`TimelineTrackView`), and neither can own what the other is handed.
    @StateObject private var rulerStrip = TimelineRulerStripHost()
    /// The graph editor band's legend, written by the track (`TimelineTrackView`) and drawn in this
    /// panel's name column under the layer the band is open on. Owned here for the reason the ruler
    /// strip is: the track is rebuilt whenever the panel collapses and expands again.
    @StateObject private var graphLegend = GraphLegend()

    /// Timed, so that "what a SwiftUI pass costs" is a row of a `PlaybackTrace` report
    /// rather than part of its unattributed remainder — see `PlaybackTrace.Phase.bodyTimeline`.
    /// The split is a wrapper around the unchanged body below it, so nothing about what is
    /// built, or which state it depends on, moves.
    var body: some View {
        PlaybackTrace.span(.bodyTimeline) { bodyContent }
    }

    /// The timeline's body. `TimelineTrackView` and the pinned name column are built here; what the
    /// track then *does* is `timelineTrack`.
    @ViewBuilder private var bodyContent: some View {
        // **What the bottom dock rides on** — TODO item (49). The *rendered* height rather than
        // `timelineHeight`, deliberately: that stays the one place the panel's size is decided
        // (`TimelinePanelSize` and the artist's drag), and this reports what it actually came to.
        timelinePanel.background(GeometryReader { geometry in
            Color.clear.preference(key: TimelineOccupiedHeightKey.self, value: geometry.size.height)
        })
    }

    private var timelinePanel: some View {
        VStack(spacing: 0) {
            // The whole top bar resizes the timeline, not just the grab handle: a drag anywhere on
            // it (including across the buttons — `simultaneousGesture` with a minimum distance lets
            // taps through untouched) raises or lowers the panel.
            VStack(spacing: 0) {
                dragHandle
                if isCollapsed { collapsedBar } else { miniToolbar }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(resizeGesture)

            if !isCollapsed {
                Rectangle().fill(Color.white.opacity(0.15)).frame(height: dividerHeight)
                // **The ruler is above the vertical scroll, not in it** — TODO (122): with many layers the
                // frame row has to stay on top while the rows scroll under where it would have been. The
                // corner above the name column is empty so the strip's first column sits over the
                // track's.
                HStack(spacing: 0) {
                    Color.clear.frame(width: nameColumnWidth)
                    TimelineRulerStrip(host: rulerStrip)
                }
                .frame(height: rulerHeight)
                ScrollView(.vertical, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        layerNameColumn
                        TimelineTrackView(
                            canvasManager: canvasManager,
                            rowHeight: rowHeight,
                            rulerStrip: rulerStrip.view,
                            graphLegend: graphLegend,
                            onRequestMenu: { request, anchor in
                                timelineMenu = (request, anchor)
                            },
                            onRequestRasterizeConfirm: { request in
                                ActionRecorder.ifRecording { $0.rasterizePrompt("asked", request) }
                                pendingRasterizeDrop = request
                            }
                        )
                    }
                    // **The host fills the viewport when the rows fall short of it, and the track's
                    // own content keeps its natural height inside that.** Sized to `contentHeight`
                    // alone, the UIKit track simply did not exist below the last row: the strip
                    // between it and the bottom of the panel took no touch, so there was no
                    // horizontal scroll and no pinch there, and the gridlines stopped at the same
                    // edge. `max` keeps the other direction untouched — a stack taller than the
                    // panel still scrolls vertically, which is what this `ScrollView` is for.
                    .frame(height: rowLayout.contentHeight(filling: trackViewportHeight))
                }
                .frame(height: trackViewportHeight)
            }
        }
        .frame(height: panelHeight)
        .background(Color.black)
        .background(panelFrameProbe)
        // Collected from the controls themselves rather than computed here, so a menu cannot end up
        // hanging off a position layout no longer agrees with.
        .onPreferenceChange(AnchoredMenuAnchorKey.self) { menuAnchors = $0 }
        // The slot menu's registration. Attached to the panel because the panel is its host: the
        // menu may not outlive the timeline, and `.onDisappear` in the registration is what says so.
        .canvasPresentationRegistration(.timelineSlotMenu, isPresented: isTimelineMenuPresented,
                                        canvasManager: canvasManager)
        .overlay(alignment: .bottom) { anchoredMenuLayer }
        .preference(key: TimelineMenuOpenKey.self, value: openAnchoredMenu != nil)
        .alert("Rasterize this block?",
               isPresented: Binding(get: { pendingRasterizeDrop != nil },
                                    set: { if !$0 { pendingRasterizeDrop = nil } })) {
            Button("Cancel", role: .cancel) {
                if let drop = pendingRasterizeDrop { ActionRecorder.ifRecording { $0.rasterizePrompt("cancelled", drop) } }
                pendingRasterizeDrop = nil
            }
            Button("Rasterize & Move") {
                if let drop = pendingRasterizeDrop {
                    ActionRecorder.ifRecording { $0.rasterizePrompt("rasterized", drop) }
                    canvasManager.moveCelToLayer(celID: drop.celID,
                                                 fromLayer: drop.sourceLayerID,
                                                 toLayer: drop.targetLayerID,
                                                 startFrame: drop.startFrame,
                                                 rasterizing: true)
                }
                pendingRasterizeDrop = nil
            }
        } message: {
            Text("Moving a vector block onto a raster layer flattens its strokes to pixels. They can still be erased and painted over, but they can no longer be reshaped as vectors. This can be undone.")
        }
        // VIDEO.md §8 stage 8 and KEYFRAMES.md §6's "two costs to disclose, not hide" — a conversion
        // spends ink on N cels where there was one, and that cost is spent on every future save for the
        // life of the document, so the artist is told the count and the measured rate before either is
        // spent, not after. The sentences are built on `CanvasManager` so the fast tier reads the words
        // the artist reads. A refusal is the `CanvasNotice` every other refusal in this app surfaces as
        // (`.noDrawingSurface`'s doc calls the modal alert it replaced "three interruptions to deliver
        // one sentence").
        .alert("Convert to Drawings?",
               isPresented: Binding(get: { pendingConversion != nil },
                                    set: { if !$0 { pendingConversion = nil } })) {
            Button("Cancel", role: .cancel) { pendingConversion = nil }
            Button("Convert") {
                if let request = pendingConversion {
                    if request.fromVideo {
                        canvasManager.bakeVideoToCels(layerIndex: request.layerIndex,
                                                       celIndex: request.celIndex) { outcome in
                            if case .refused(let reason) = outcome { canvasManager.raise(.videoBakeRefused(reason)) }
                        }
                    } else if case .refused(let reason) = canvasManager.bakePoseToCels(layerIndex: request.layerIndex,
                                                                                       celIndex: request.celIndex) {
                        canvasManager.raise(.poseBakeRefused(reason))
                    }
                }
                pendingConversion = nil
            }
        } message: {
            Text(pendingConversion.map {
                $0.fromVideo ? CanvasManager.videoBakeConfirmationMessage(cels: $0.cels)
                             : CanvasManager.poseBakeConfirmationMessage(cels: $0.cels)
            } ?? "")
        }
        // **There is deliberately no `.onReceive(canvasManager.interactionBegan)` here.** The menus
        // below close through `AnchoredMenuRouter`, like every presentation over the canvas.
        .onDisappear { canvasManager.stopPlayback() }
    }

    /// Height of the grab handle plus whichever bar is showing — the fixed chrome above the tracks.
    private var topBarHeight: CGFloat {
        dragHandleHeight + (isCollapsed ? collapsedBarHeight : miniToolbarHeight)
    }

    /// The row geometry both halves of the timeline lay out from — this column and the UIKit track,
    /// which builds its own from the same `TimelineRowLayout.make`, so the two cannot disagree about
    /// where a row starts or how tall it is.
    private var rowLayout: TimelineRowLayout {
        TimelineRowLayout.make(rows: canvasManager.timelineRows,
                               rowHeight: rowHeight,
                               // The graph editor band grows the row it opens under, so this column
                               // has to take the same growth or every name below it would label the
                               // track above the one it belongs to. Both halves read the one
                               // derivation on `CanvasManager` — KEYFRAMES.md §11.2's seam.
                               expansion: canvasManager.graphBandExpansion)
    }

    /// How tall the panel is drawn: `timelineHeight`, and never taller than the canvas can spare. The
    /// window can shrink under a panel the artist already dragged tall, so the bound is applied where
    /// the height is *used* and not only while a drag is in flight (`clampedHeight`).
    private var panelHeight: CGFloat {
        isCollapsed ? timelineHeight : min(timelineHeight, maxTimelineHeight)
    }

    /// The panel's own frame, for a test to read — `BottomDock`'s `bottomDock.card` device, for its
    /// reason: a container identifier would report the union of its children's frames and stamp itself
    /// onto them, so this is a separate, empty, untouchable element the panel's own size.
    private var panelFrameProbe: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityIdentifier("timeline.panel")
    }

    /// How much of the panel is left for the rows once the chrome above them — the grab handle, the
    /// toolbar, the pinned ruler — has taken its share.
    private var trackViewportHeight: CGFloat {
        max(0, panelHeight - topBarHeight - dividerHeight - rulerHeight)
    }

    // MARK: - Menus

    /// **All four of this panel's menus, drawn inside the app's own hierarchy — TODO (39).**
    ///
    /// They were four `.popover`s until 2026-09-06, and a `.popover` presents behind a
    /// screen-covering `_UIPassthroughGateGestureRecognizer`: `hitTest` still returned the timeline
    /// row, but `touchesBegan` never fired, so **every drag on the timeline was swallowed whole**
    /// while a menu was up. The track did not scroll, the ruler did not scrub, and the popover did
    /// not even go away — only a tap dismissed it. MEASURED at the time: menu up, a drag moved the
    /// cel block 0.0 pt; menu gone, the same drag moved it 369 pt.
    ///
    /// The owner ruled against the smaller fix (`UIPopoverPresentationController.passthroughViews`)
    /// on 2026-09-06: passthrough lets the drag through but leaves the menu standing while the track
    /// scrolls out from under it, and a cel menu names a *specific block*. So the menus stop being
    /// presentations. `AnchoredMenu` captures exactly what it covers, and its window observer closes
    /// this **without** consuming the gesture that closed it — one drag dismisses the menu and
    /// scrolls the track.
    ///
    /// **One layer for four menus rather than a modifier at each of the four sites**, because the
    /// menus have to be drawn over the canvas above this panel, and an overlay sized to the whole
    /// screen once is clearer than four views each escaping their own container. Each site keeps its
    /// own binding and its own `canvasPresentationRegistration`, so every rule those carry — the
    /// router's dismissal, `onDismiss` on host deletion, the `ActionRecorder` capture — is the same as
    /// for a presentation `View.canvasPresentationHost` draws. Only who draws the thing differs.
    @ViewBuilder
    private var anchoredMenuLayer: some View {
        if let open = openAnchoredMenu {
            AnchoredMenu(presentation: open.presentation,
                         anchor: open.anchor,
                         toggleControl: open.toggleControl,
                         identifier: "timeline.anchoredMenu.\(open.presentation.rawValue)",
                         onDismiss: { closeAnchoredMenu(open.presentation) }) {
                anchoredMenuContent(open.presentation)
            }
            // As tall as the screen and bottom-aligned to this panel, so a menu can be drawn above
            // the timeline over the canvas and still be **inside its own container** — which is what
            // makes it hit-testable there. `availableHeight` is the parent `GeometryReader`'s, which
            // is the whole editor.
            .frame(maxWidth: .infinity)
            .frame(height: availableHeight, alignment: .bottom)
        }
    }

    /// Which menu is up, where it hangs from, and which control (if any) governs its openness.
    ///
    /// **Only one is rendered even if two flags are somehow true**, and in practice they cannot be:
    /// opening any of these touches somewhere the open one does not cover, which closes it on the
    /// way. The order below is therefore a tiebreak nobody should reach rather than a policy —
    /// stated so it is deterministic instead of dependent on which `if` a future edit puts first.
    private var openAnchoredMenu: (presentation: CanvasPresentation, anchor: CGRect, toggleControl: CGRect?)? {
        // The slot menu's anchor is the tapped block, which is **not** a control that toggles it —
        // so no exemption, and a drag that starts on the block dismisses like any other.
        if let menu = timelineMenu { return (.timelineSlotMenu, menu.anchor, nil) }
        // The other three hang off buttons that toggle them. The button is passed as the toggle
        // control so the observer leaves it alone; without that, its touch-down dismissal and the
        // button's touch-up `toggle()` would compose into a menu that can never be closed from the
        // button that opened it. See `AnchoredMenuDismissal.shouldDismiss`.
        if showOnionSkinOptions, let rect = menuAnchors[.onionSkinOptions] {
            return (.onionSkinOptions, rect, rect)
        }
        if showInterpolateOptions, let rect = menuAnchors[.interpolateOptions] {
            return (.interpolateOptions, rect, rect)
        }
        if canvasManager.isGraphChannelListOpen, let rect = menuAnchors[.graphChannelList] {
            return (.graphChannelList, rect, rect)
        }
        if showFrameRateOptions, let rect = menuAnchors[.frameRateOptions] {
            return (.frameRateOptions, rect, rect)
        }
        return nil
    }

    /// The content of whichever menu is up. `default` is unreachable — `openAnchoredMenu` only ever
    /// returns these four — and returns `EmptyView` rather than trapping because a menu that fails
    /// to draw is a better failure than a crash in front of the artist.
    @ViewBuilder
    private func anchoredMenuContent(_ presentation: CanvasPresentation) -> some View {
        switch presentation {
        case .timelineSlotMenu:
            timelineMenuContent
        case .onionSkinOptions:
            // 312.5 pt wide — TODO (107), the owner: *"Make it around 0.25x more wider"*, 1.25x the
            // original 250 (TODO (70)'s own spec) — a compact dark panel, not the wide popover the
            // old layout needed. `OnionSkinPanel`'s own doc comments carry the fit arithmetic
            // re-derived at this width; it still scrolls internally if a resolution caution's second
            // line pushes the content past this, so a bad height estimate here clips nothing silently.
            OnionSkinPanel(canvasManager: canvasManager).frame(width: 312.5, height: 500)
        case .interpolateOptions:
            InterpolatePanel(canvasManager: canvasManager).frame(width: 260)
        case .graphChannelList:
            graphChannelList.frame(width: 250)
        case .frameRateOptions:
            frameRatePanel.frame(width: 250)
        default:
            EmptyView()
        }
    }

    /// Writes the site's own binding, which is what the registration observes.
    private func closeAnchoredMenu(_ presentation: CanvasPresentation) {
        switch presentation {
        case .timelineSlotMenu:   timelineMenu = nil
        case .onionSkinOptions:   showOnionSkinOptions = false
        case .interpolateOptions: showInterpolateOptions = false
        case .graphChannelList:   canvasManager.isGraphChannelListOpen = false
        case .frameRateOptions:   showFrameRateOptions = false
        default:                  break
        }
    }

    /// `canvasPresentationRegistration` wants a `Bool`, but `timelineMenu` is the one piece of state
    /// that answers both "is a menu open" and "which one" — this derives the former from the latter.
    /// The setter is what makes a dismissal that comes from anywhere else — the central canvas-touch
    /// rule, `AnchoredMenu`'s observer — clear `timelineMenu` too, rather than leaving a stale
    /// payload behind a `Bool` that had already gone false.
    private var isTimelineMenuPresented: Binding<Bool> {
        Binding(get: { timelineMenu != nil }, set: { if !$0 { timelineMenu = nil } })
    }

    /// The one menu's content, resolved from whichever case `timelineMenu` currently holds.
    ///
    /// The `.block` branch keeps the same `canvasManager.layers.indices.contains(layerIndex)` guard
    /// the old `blockMenu` had: a block can be deleted (by undo, by another gesture) while its menu
    /// is up, and the popover must not survive that — showing stale actions for a cel that no longer
    /// exists, or worse, crashing on the array access those actions perform. `.gap` and `.loop` carry
    /// no such stale reference — a frame number, and a layer index nothing here subscripts: the two
    /// accessors the gap arm's keyframe section asks, `keyframeTarget(layerIndex:)` and
    /// `gapFrameRange(layerIndex:containing:)`, each bounds-check and answer nil, which is what lets
    /// that arm keep going without a guard of its own.
    @ViewBuilder
    private var timelineMenuContent: some View {
        switch timelineMenu?.menu {
        case .block(let layerIndex, let celIndex, let frame):
            if canvasManager.layers.indices.contains(layerIndex) {
                MenuList {
                    // Copy only snapshots the block's content onto the clipboard — it doesn't touch
                    // the timeline. Pasting it somewhere else happens from the target empty slot's
                    // own menu.
                    menuButton("Copy", icon: "doc.on.doc") {
                        canvasManager.copyCel(layerIndex: layerIndex, celIndex: celIndex)
                    }
                    menuButton("Select Multiple", icon: "square.on.square.dashed") { }
                        .disabled(true)
                    menuButton("Extend to End", icon: "arrow.right.to.line") {
                        canvasManager.extendCelToEnd(layerIndex: layerIndex, celIndex: celIndex)
                    }
                    // VIDEO.md §8 stage 1. Always shown, never hidden — the only reason the row is
                    // ever unavailable is a cut at the edge (a one-frame cel included, which has no
                    // interior frame at all), so a disabled row always means the same thing. A
                    // keyframe-animated cel is not excluded — `canSplitCel`'s own doc names the proof
                    // that rests on. `canSplitCel` is the one place the rule is written; nothing here
                    // re-derives it.
                    menuButton("Split Drawing", icon: "square.split.2x1") {
                        canvasManager.splitCel(layerIndex: layerIndex, celIndex: celIndex, atFrame: frame)
                    }
                    .disabled(!canvasManager.canSplitCel(layerIndex: layerIndex, celIndex: celIndex, atFrame: frame))
                    videoSpeedItems(layerIndex: layerIndex, celIndex: celIndex)
                    // **Convert to Drawings** (AGENTS.md "Words"; VIDEO.md §8 stage 8 / §2.9, KEYFRAMES.md
                    // §6 / §2.9). Shown only on a block that holds a video or carries keyframe animation:
                    // on an ordinary drawing there is nothing live to convert, so the row would be a
                    // permanently disabled promise. **One row for both**: a video's conversion poses each
                    // frame as it goes, so a block with both is one conversion.
                    if canvasManager.celHoldsVideo(layerIndex: layerIndex, celIndex: celIndex)
                        || canvasManager.celHasPoseAnimation(layerIndex: layerIndex, celIndex: celIndex) {
                        menuButton("Convert to Drawings", icon: "square.stack.3d.down.right") {
                            let fromVideo = canvasManager.celHoldsVideo(layerIndex: layerIndex, celIndex: celIndex)
                            let cels = fromVideo
                                ? canvasManager.layers[layerIndex].cels[celIndex].frameCount
                                : canvasManager.poseBakeCelCount(layerIndex: layerIndex, celIndex: celIndex)
                            pendingConversion = PendingConversion(layerIndex: layerIndex, celIndex: celIndex,
                                                                  cels: cels, fromVideo: fromVideo)
                        }
                    }
                    menuButton("Clear", icon: "eraser") {
                        canvasManager.clearCel(layerIndex: layerIndex, celIndex: celIndex)
                    }
                    keyframeItems(layerIndex: layerIndex, frame: frame,
                                  clearing: canvasManager.celFrameRange(layerIndex: layerIndex,
                                                                        celIndex: celIndex))
                    if canvasManager.layers[layerIndex].cels.count > 1 {
                        menuButton("Delete", icon: "trash", role: .destructive) {
                            canvasManager.deleteCel(layerIndex: layerIndex, celIndex: celIndex)
                        }
                    }
                }
            }

        case .gap(let layerIndex, let frame):
            MenuList {
                menuButton("Add Drawing", icon: "plus.square") {
                    canvasManager.selectLayer(layerIndex)
                    canvasManager.addCel(layerIndex: layerIndex, startFrame: frame, frameCount: 1)
                    canvasManager.goToFrame(frame)
                }
                if canvasManager.copiedCel != nil {
                    menuButton("Paste", icon: "doc.on.clipboard") {
                        canvasManager.selectLayer(layerIndex)
                        canvasManager.pasteCel(layerIndex: layerIndex, startFrame: frame)
                        canvasManager.goToFrame(frame)
                    }
                }
                // **A gap gets the keyframe section too, and leaving it out lost a region of the
                // model outright.** D2 repurposed §2.22's keyframe button into the graph editor
                // toggle on the reasoning that Add / Remove / Clear had moved to the cel menu — true,
                // and incomplete: §2.4 and §2.26 put marks on the *layer* in absolute document
                // frames, and `TimelineKeyMarkers` says in as many words that they "exist perfectly
                // well at frames the layer has no cel at". With the items only on the `.block` arm,
                // a layer whose one cel covers frames 0–9 could not be given a bare mark at frame 20
                // by any gesture in the app.
                keyframeItems(layerIndex: layerIndex, frame: frame,
                              clearing: canvasManager.gapFrameRange(layerIndex: layerIndex,
                                                                    containing: frame))
            }

        case .loop(let frame):
            MenuList {
                menuButton("Set Loop Start", icon: "arrow.right.to.line") { canvasManager.setLoopStart(frame) }
                menuButton("Set Loop End", icon: "arrow.left.to.line") { canvasManager.setLoopEnd(frame) }
                if canvasManager.hasLoopBoundary {
                    menuButton("Clear Loop Range", icon: "xmark", role: .destructive) {
                        canvasManager.clearLoopRange()
                    }
                }
            }

        // **The graph editor node's own menu** — TODO (38)(b), and the fourth arm of the one engine.
        //
        // > *"Clicking on a node twice just like clicking on a cel twice brings up the menu and the
        // > option to delete it."*
        //
        // **This is where Delete lives now.** Until 2026-09-03 a single tap on a node removed it,
        // which is a destructive default on a surface where a fingertip is 22 pt across; the first
        // tap focuses the node and draws its bezier handles, and this is the second. It is the
        // `.block` arm's contract in every respect that matters — a second tap on the thing already
        // selected, a popover hung off that thing's own column, and one press of Undo behind whatever
        // it does.
        //
        // **Both actions go through `CanvasManager`, not through a curve edit written here**, because
        // this file is not compiled into `PaintSoftwareUITests` and a rule spelled here is pinned by
        // nothing — `TimelineGraphBand`'s doc gives that argument at length. Each funnels to its
        // kind's whole-curve writer — a grade's, a target scalar's or, since TODO (139), a pose
        // component's — which is the one writer that drops a mark the node was standing on, so a node
        // deleted from here takes its key indicator with it exactly as one dragged off its frame does.
        // **A sound clip's menu — F4b** (FILM_AND_SOUND.md §3.3): a second tap on the picked clip. Split cuts at
        // the playhead as it was when the menu opened (VIDEO §2.7's verb); Delete leaves the gap, a sound
        // track's rule (§3.2). Volume and fades are on the clip's card, already docked by the first tap.
        case .sound(let clipID, let frame):
            if SoundEdit.locate(clipID, in: canvasManager.soundTracks) != nil {
                MenuList {
                    menuButton("Split at Playhead", icon: "square.split.2x1") {
                        canvasManager.splitSoundClip(clipID, atFrame: frame)
                    }
                    .disabled(!canvasManager.canSplitSoundClip(clipID, atFrame: frame))
                    menuButton("Delete", icon: "trash", role: .destructive) {
                        canvasManager.deleteSoundClip(clipID)
                    }
                }
            }

        case .graphNode(let target, let parameterID, let frame):
            MenuList {
                // Offered only where there is something to reset — an authored tangent rather than a
                // derived one — which is `Clear Loop Range`'s rule on the arm above. It is also the
                // only way back out of `.free` once a handle has been dragged, so its absence on an
                // untouched node is the honest signal that the node is already on the default.
                if canvasManager.graphNodeKeyIsAuthored(target: target,
                                                        parameterID: parameterID, frame: frame) {
                    menuButton("Reset Curve", icon: "arrow.uturn.backward") {
                        canvasManager.resetGraphNodeKeyCurve(target: target,
                                                             parameterID: parameterID, frame: frame)
                    }
                }
                menuButton("Delete Key", icon: "trash", role: .destructive) {
                    canvasManager.removeGraphNodeKey(target: target,
                                                     parameterID: parameterID, frame: frame)
                }
            }

        case nil:
            EmptyView()
        }
    }

    /// **The timeline menu's keyframe section** — §2.26, where a keyframe is placed and taken back.
    /// **On both arms**: a block and an empty slot, because §2.28's union covers the whole track and
    /// not only the part of it with drawings on.
    ///
    /// **Which target.** The layer the tapped block or slot belongs to, by id, through the one
    /// conversion `KeyframeTarget` exposes. §2.4 puts keys and marks on the layer rather than on the
    /// cel, so there is nothing about the block itself in the address; the tap only says *which
    /// layer* and *which frame*.
    ///
    /// **Which frame.** The one carried in the request, which `handleTapOnCel` / `handleTapOnGap` set
    /// to the playhead at the instant the menu opened — the owner's ruling that the two are the same
    /// thing here, held by the two-stage tap. Reading `currentFrame` now instead would key wherever a
    /// running playback timer had since carried it.
    ///
    /// **What Clear is scoped to, which is the caller's knowledge and not this function's.** For a
    /// block it is the frames that block covers (`celFrameRange`); for an empty slot it is the run of
    /// empty frames the artist tapped (`gapFrameRange`). A range query either way, not a container
    /// lookup: an effect key lives on the layer in absolute document frames, so neither a cel nor a
    /// gap has a list of keyframes to empty and this is the only sense in which either has any. The
    /// owner's *"clear all keyframes in that cel"* generalises to *the stretch of track you tapped*,
    /// and it has to generalise to something, because a mark can be placed anywhere on the track and
    /// a Clear that only existed over cels would leave a gap full of marks removable one at a time.
    ///
    /// **`nil` is a legal answer and means no Clear item** — a block that has been undone out from
    /// under its own menu, or a frame that turned out to be inside a cel after all.
    ///
    /// Both conditional items follow the Delete item's precedent a few lines up — offered only when
    /// they would do something, rather than shown greyed. Neither is `.destructive`: red is this
    /// menu's mark for losing a whole drawing, and Clear, which empties the cel's ink, is not red
    /// either.
    @ViewBuilder
    private func keyframeItems(layerIndex: Int, frame: Int, clearing scope: Range<Int>?) -> some View {
        if let target = canvasManager.keyframeTarget(layerIndex: layerIndex) {
            menuButton("Add Keys", icon: "plus.diamond") {
                canvasManager.addKeys(target, atFrame: frame)
            }
            if canvasManager.hasKeyframe(target, atFrame: frame) {
                menuButton("Remove Keys", icon: "minus.diamond") {
                    canvasManager.removeKeys(target, atFrame: frame)
                }
            }
            if let scope, canvasManager.hasKeyframe(target, inFrames: scope) {
                menuButton("Clear Keys", icon: "xmark.diamond") {
                    canvasManager.clearKeys(target, inFrames: scope)
                }
            }
        }
    }

    /// **VIDEO.md §2.5's Adjust Speed**, shown only on a block that holds a video — so an ordinary
    /// block's menu is exactly the menu it was.
    ///
    /// **Flat rows rather than a nested menu**, a deliberate refusal rather than a simplification:
    /// every menu in this app is a list of rows (`MenuList`) and the current choice is ticked, so a
    /// submenu would be a shape nothing else uses.
    ///
    /// **The list and the arithmetic both live on `CanvasManager`** for that same reason:
    /// `videoSpeedChoices` is a static there and `frameForFrameVideoSpeed` computes §2.3's setting
    /// per clip, so what this file holds is a row per value and no rule at all. `TimelineGraphBand`'s
    /// doc gives the argument at length.
    ///
    /// Frame for Frame is offered only when the clip says what rate it runs at — a legal thing for a
    /// file not to say — and it is the one row whose number depends on the footage rather than on a
    /// list.
    @ViewBuilder
    private func videoSpeedItems(layerIndex: Int, celIndex: Int) -> some View {
        if let current = canvasManager.videoSpeed(layerIndex: layerIndex, celIndex: celIndex) {
            Text("Adjust Speed")
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 2)
            ForEach(CanvasManager.videoSpeedChoices, id: \.self) { choice in
                menuButton(Self.speedTitle(choice), icon: "speedometer",
                           isSelected: Self.isSameSpeed(current, choice)) {
                    canvasManager.setVideoSpeed(layerIndex: layerIndex, celIndex: celIndex, to: choice)
                }
            }
            if let frameForFrame = canvasManager.frameForFrameVideoSpeed(layerIndex: layerIndex,
                                                                        celIndex: celIndex) {
                menuButton("Frame for Frame", icon: "film.stack",
                           isSelected: Self.isSameSpeed(current, frameForFrame)) {
                    canvasManager.setVideoSpeed(layerIndex: layerIndex, celIndex: celIndex,
                                                to: frameForFrame)
                }
            }
        }
    }

    /// "1× (real time)" for the default and "0.5×" for the rest — the multiplier is the number the
    /// artist is choosing, and only one of them needs saying out loud.
    private static func speedTitle(_ speed: Double) -> String {
        let number = speed == speed.rounded() ? String(Int(speed)) : String(speed)
        return speed == 1 ? "1× (real time)" : "\(number)×"
    }

    /// Speeds are `Double`s an artist picked off a list or a clip's own rate produced, so they are
    /// compared with a tolerance rather than by `==`: 24/30 is not 0.8 in binary and a checkmark that
    /// depended on that would simply never appear.
    private static func isSameSpeed(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    /// A row of the timeline's menus, named `timeline.menu.<title>` for the suite.
    private func menuButton(_ title: String, icon: String, role: ButtonRole? = nil, isSelected: Bool = false,
                            action: @escaping () -> Void) -> some View {
        MenuItem(title, systemImage: icon, isSelected: isSelected, role: role,
                 identifier: "timeline.menu.\(title)", action: action)
    }

    // MARK: - Resizing

    private var dragHandle: some View {
        Capsule()
            .fill(Color.white.opacity(0.35))
            .frame(width: 32, height: 4)
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            .frame(height: dragHandleHeight)
    }

    /// Drag up to grow the timeline, down to shrink it — continuous all the way into the collapsed
    /// bar, so hiding it is the bottom of the same motion rather than a separate mode. This is also
    /// why the collapsed bar carries no "expand" chevron: the same swipe that shrank the panel is
    /// what brings it back, from anywhere on the bar.
    private var resizeGesture: some Gesture {
        // `.global` coordinate space, not the default `.local`: the drag handle's own view moves
        // upward as the panel grows, so measuring translation in its local frame creates a feedback
        // loop where the handle keeps "running away" from the finger — global coordinates are fixed
        // to the screen and don't have that problem.
        // A minimum distance at all, because this is a `simultaneousGesture` over the *whole* top bar
        // and the buttons in it have to keep working: 6 pt is far enough that a tap never starts a
        // resize and near enough that a deliberate drag feels immediate.
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                let proposed = resizeStartHeight ?? timelineHeight
                if resizeStartHeight == nil { resizeStartHeight = timelineHeight }
                timelineHeight = clampedHeight(proposed - value.translation.height)
            }
            .onEnded { _ in
                resizeStartHeight = nil
                // Anything below the halfway point of the first real row settles as collapsed, so a
                // drag can't leave the timeline stuck at an unusable in-between height.
                if timelineHeight < TimelinePanelSize.minExpandedHeight { timelineHeight = TimelinePanelSize.collapsedHeight }
            }
    }

    /// Heights the timeline is allowed to take: collapsed at the bottom, and never so tall that it
    /// crowds out the canvas. `availableHeight` comes from the parent rather than the screen, so
    /// this stays correct in Split View and Slide Over.
    private func clampedHeight(_ proposed: CGFloat) -> CGFloat {
        min(max(proposed, TimelinePanelSize.collapsedHeight), maxTimelineHeight)
    }

    private var maxTimelineHeight: CGFloat { TimelinePanelSize.maxHeight(in: availableHeight) }

    // MARK: - Transport

    /// Play / step / jump, as one group. Both bars centre this group in the panel rather than
    /// stacking it against the leading edge, so the controls sit under the thumb of a hand holding
    /// the iPad rather than off in a corner.
    private var transportControls: some View {
        HStack(spacing: 20) {
            Button(action: { canvasManager.goToFrame(0) }) {
                Image(systemName: "backward.end.fill")
            }
            .accessibilityIdentifier("timeline.toStartButton")

            Button(action: { canvasManager.stepFrame(by: -1) }) {
                Image(systemName: "backward.frame.fill")
            }
            .accessibilityIdentifier("timeline.stepBackButton")

            Button(action: canvasManager.togglePlayback) {
                Image(systemName: canvasManager.isPlaying ? "pause.fill" : "play.fill")
            }
            .accessibilityIdentifier("timeline.playButton")
            // The sound device's presented samples while sound plays (FILM_AND_SOUND.md §6, F4a): what a UI
            // test reads to see sound advance. Re-read on every frame play publishes.
            // A plain `String`, never a localized key: a key formats the count by locale ("816,667").
            .accessibilityValue(canvasManager.soundPresentedSamples.map { "sound " + String($0) } ?? "silent")

            Button(action: { canvasManager.stepFrame(by: 1) }) {
                Image(systemName: "forward.frame.fill")
            }
            .accessibilityIdentifier("timeline.stepForwardButton")

            // The end of the *animation*, not of the laid-out track — jumping to frame 11 of a
            // two-frame scene parked the playhead on empty space (see `contentEndFrame`).
            Button(action: { canvasManager.goToFrame(max(canvasManager.contentEndFrame - 1, 0)) }) {
                Image(systemName: "forward.end.fill")
            }
            .accessibilityIdentifier("timeline.toEndButton")
        }
    }

    /// **Tap toggles, hold opens the menu** — TODO (69), the owner's own words: *"tapping the onion
    /// skin icon toggles it, and the menu is opened by holding the icon for a short time."* That
    /// replaced the old two-stage tap (`interpolateButton` still uses it, unchanged) once the owner
    /// singled onion skin out; a plain quick tap now flips `isOnionSkinEnabled` whatever state it is
    /// in, and a ~0.4 s hold opens `OnionSkinPanel` whatever state it is in — the two are independent,
    /// so the panel is reachable to configure the feature before ever turning it on. That is also why
    /// the panel carries no on/off switch of its own (`OnionSkinPanel`'s header comment): the tap
    /// already is the switch, on or off, with the panel open or closed.
    ///
    /// **No existing long-press-on-a-toolbar-button precedent to reuse.** `LayerStackListView`'s and
    /// `TimelineTrackView`'s `UILongPressGestureRecognizer`s all start a *drag* (reorder, block move),
    /// not a tap/hold fork on a single control, and nothing else in the app forks a SwiftUI toolbar
    /// button's gesture this way — so this is `LongPressGesture(minimumDuration:).exclusively(before:
    /// TapGesture())`, the stock SwiftUI idiom, on a plain `Image` rather than a `Button`: a `Button`
    /// recognizes its own tap ahead of an attached gesture, which would fire the toggle underneath a
    /// long press exactly like the old two-stage design did not want. `.accessibilityAddTraits(.isButton)`
    /// is what keeps `app.buttons["timeline.onionSkinToggle"]` finding it, since only a real `Button`
    /// gets that trait for free.
    ///
    /// The panel is a popover here rather than an `ActivePanel` case in the top toolbar because
    /// onion skin's subject is the timeline, which is the same argument `interpolateButton` records
    /// from the owner (2026-08-01).
    private var onionSkinButton: some View {
        Image(systemName: canvasManager.isOnionSkinEnabled
              ? "square.stack.3d.forward.dottedline.fill"
              : "square.stack.3d.forward.dottedline")
        .foregroundColor(canvasManager.isOnionSkinEnabled ? .blue : .white)
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("timeline.onionSkinToggle")
        // `loopToggle` and `linkOpacityToggle` in `OnionSkinPanel` expose their state the same way —
        // this is what lets a cold-start XCUITest tell "toggled" from "opened the menu" without a
        // pixel probe.
        .accessibilityValue(canvasManager.isOnionSkinEnabled ? "on" : "off")
        // The panel itself is drawn by `anchoredMenuLayer`, over the canvas above this bar; this
        // button contributes the anchor it hangs from and the registration that keeps every rule a
        // `.popover` here used to carry. **The near-black card `AnchoredMenu` draws is what replaces
        // this site's old `.presentationBackground(Color.black.opacity(0.96))`** — every label in
        // this panel is white, and on a popover's default light material it rendered white-on-white.
        .anchoredMenuAnchor(.onionSkinOptions)
        .canvasPresentationRegistration(.onionSkinOptions, isPresented: $showOnionSkinOptions,
                                        canvasManager: canvasManager)
        // A quick tap while the panel is up can turn onion skin off — the panel then describes
        // something that is no longer drawing, so it closes with it.
        .onChange(of: canvasManager.isOnionSkinEnabled) { _, on in
            if !on { showOnionSkinOptions = false }
        }
        .gesture(
            LongPressGesture(minimumDuration: 0.4)
                .onEnded { _ in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showOnionSkinOptions = true
                }
                .exclusively(before: TapGesture().onEnded {
                    canvasManager.isOnionSkinEnabled.toggle()
                })
        )
    }

    private var loopButton: some View {
        Button(action: { canvasManager.isLoopEnabled.toggle() }) {
            Image(systemName: "repeat")
        }
        .foregroundColor(canvasManager.isLoopEnabled ? .blue : .white)
        .accessibilityIdentifier("timeline.loopButton")
    }

    /// **Arm and disarm a live take** — KEYFRAMES.md §5, stage 7, rebuilt to the owner's 2026-09-09
    /// ruling.
    ///
    /// **A control of the graph editor, beside its own button, shown while the band is open** — the
    /// owner rejected its old home outright: *"Right now I dont like where the record button is…
    /// You open up graph editor and it displays the record button option."* It sat in
    /// `transportControls` on the argument that recording is a transport state; the ruling is that it
    /// is a graph-editor state, and the artist's own reading is the one that decides. The `if` is
    /// duplicated in both bars for the same reason `graphChannelsButton`'s is (§2.22): a control
    /// added to only one is invisible in the other.
    ///
    /// **Three states, drawn and exposed.** White and hollow when idle; **blue** and filled when
    /// armed, which is the owner's own word for it; red and filled while a take runs. The
    /// `accessibilityValue` says the same three things, so a test can pin the *state* rather than
    /// the glyph — and it fails if this control stops being drawn while the model stays right, which
    /// is the assertion this repo's three unusable features were missing.
    ///
    /// **Pressing it moves nothing.** That is the whole of the ruling: arming and starting are two
    /// acts, and the second one is the pencil landing on a slider — see
    /// `CanvasManager.beginArmedTake`. Pressing it *again* disarms; pressing it during a take stops
    /// the take. All three branches are `CanvasManager.toggleRecording`, in the model, because this
    /// file is not compiled into `PaintSoftwareUITests`.
    private var recordButton: some View {
        Button(action: canvasManager.toggleRecording) {
            Image(systemName: canvasManager.isRecording || canvasManager.isRecordingArmed
                  ? "record.circle.fill"
                  : "record.circle")
        }
        .foregroundColor(canvasManager.isRecording
                         ? .red
                         : (canvasManager.isRecordingArmed ? .blue : .white))
        .accessibilityIdentifier("timeline.recordButton")
        .accessibilityValue(canvasManager.isRecording
                            ? "recording"
                            : (canvasManager.isRecordingArmed ? "armed" : "idle"))
    }

    /// **The document's frame rate, and the way in to changing it** — KEYFRAMES.md §2.7, *"an
    /// editable fps control ships with this feature, so the artist can take the document below 24."*
    ///
    /// **The readout is the button**, which is why there is no separate icon: this text has sat in
    /// the expanded bar since the timeline was written, so an artist who wants to change the rate
    /// already knows where the number is and the only thing that was missing was that it did nothing
    /// when pressed. A new icon somewhere else would have to be found first.
    ///
    /// **Rendered from both `collapsedBar` and `miniToolbar`** — §2.22's standing trap, and this
    /// control is the one it would have caught: the number was in `miniToolbar` alone, so an artist
    /// who dragged the timeline shut could not see the rate at all, let alone set it.
    ///
    /// **Tinted while playing** rather than carrying a separate indicator: the rate is live during
    /// playback (`PlaybackClock` takes `fps` per tick), so this is the one moment when pressing it
    /// changes what is on screen *right now*, and the tint is what says so.
    private var frameRateButton: some View {
        Button(action: { showFrameRateOptions.toggle() }) {
            Text("\(canvasManager.fps) fps")
                .font(.caption)
                .monospacedDigit()
        }
        .foregroundColor(canvasManager.isPlaying ? .blue : .gray)
        .accessibilityIdentifier("timeline.frameRateButton")
        .anchoredMenuAnchor(.frameRateOptions)
        .canvasPresentationRegistration(.frameRateOptions, isPresented: $showFrameRateOptions,
                                        canvasManager: canvasManager)
    }

    /// The frame-rate panel: a stepper, the number, and one tap for each of the common rates.
    ///
    /// **The arrows disable at the ends of `CanvasManager.fpsRange` and that is the refusal.** A
    /// control that silently clamps is this repo's own filed defect wearing a new hat — a `Bool`
    /// returned and discarded, a refusal with no notice — and the cheapest honest answer for a
    /// bounded number is a button the artist can see has nowhere to go. `stepFPS(by:)` refuses the
    /// same edit for the same reason, so the rule is stated in the model as well, where the fast tier
    /// can see it.
    ///
    /// **No undo step**, following `projectName` and `canvasBackgroundColor`: see `CanvasManager.fps`.
    private var frameRatePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Frame Rate")
                .font(.headline)
                .foregroundColor(.white)

            HStack(spacing: 16) {
                // **The tint is per-arrow and comes from the same answer that disables it.** It was
                // one `.foregroundColor(.blue)` on this `HStack` and the drive is what caught that:
                // at 60 fps the plus reported `isEnabled == false` to XCUITest and was still drawn
                // full blue, so the test was green and the artist saw a live-looking button that did
                // nothing. A container tint beats a disabled control's own dimming, which is the
                // same shape as this file's rule about an identifier on a container beating its
                // descendants'. `isEnabled` is *exposed*, not *drawn*; this is the drawn half.
                Button(action: { canvasManager.stepFPS(by: -1) }) {
                    Image(systemName: "minus.circle.fill").font(.title2)
                        .foregroundColor(canvasManager.canDecreaseFPS ? .blue : .white.opacity(0.25))
                }
                .disabled(!canvasManager.canDecreaseFPS)
                .accessibilityIdentifier("frameRate.decrement")

                Text("\(canvasManager.fps)")
                    .font(.system(size: 28, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .frame(minWidth: 56)
                    // The number, not the "N fps" label beside the arrows — a test asserting a step
                    // landed reads this rather than parsing a string that carries a unit.
                    .accessibilityIdentifier("frameRate.value")
                    .accessibilityValue("\(canvasManager.fps)")

                Button(action: { canvasManager.stepFPS(by: 1) }) {
                    Image(systemName: "plus.circle.fill").font(.title2)
                        .foregroundColor(canvasManager.canIncreaseFPS ? .blue : .white.opacity(0.25))
                }
                .disabled(!canvasManager.canIncreaseFPS)
                .accessibilityIdentifier("frameRate.increment")

                Spacer(minLength: 0)
            }

            // **The caption is where the mid-take hold explains itself.** Greying the controls says
            // the panel has nowhere to go; only this says why, and a refusal that names no reason is
            // the defect this repo has filed three times.
            Text(canvasManager.isRecording
                 ? "Held while recording — a take is timed at one rate."
                 : "frames per second")
                .font(.caption)
                .foregroundColor(.gray)
                .accessibilityIdentifier("frameRate.caption")

            Divider().overlay(Color.white.opacity(0.2))

            // Presets, one tap each. The current rate is filled so the panel says where the document
            // is even when that is not one of them.
            HStack(spacing: 8) {
                ForEach(CanvasManager.fpsPresets, id: \.self) { rate in
                    let isCurrent = canvasManager.fps == rate
                    Button(action: { canvasManager.fps = rate }) {
                        Text("\(rate)")
                            .font(.caption)
                            .monospacedDigit()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(isCurrent ? Color.blue : Color.white.opacity(0.12))
                            // Dimmed from the same answer that disables it, for the reason the
                            // arrows above carry: a container tint beats a disabled control's own
                            // dimming, so `isEnabled` alone is exposed but not drawn.
                            .foregroundColor(canvasManager.isRecording ? .white.opacity(0.3) : .white)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    // A preset writes `fps` directly rather than through `stepFPS`, so the range
                    // never disables it — but the mid-take hold reaches every writer, and this is
                    // that hold's drawn half on this control.
                    .disabled(canvasManager.isRecording)
                    .accessibilityIdentifier("frameRate.preset.\(rate)")
                }
            }
        }
        .padding(14)
    }

    /// **Opens the graph editor on the selected layer** — KEYFRAMES.md §11.3, and ask 3's own tail:
    /// *"When tapping the keyframe button it brings up the list of things being animated and graph
    /// editor instead of placing a keyframe (icon and its name also may have to be changed to graph
    /// editor)."*
    ///
    /// **The keyframe it used to place is not lost, it moved.** Add / Remove / Clear Keys are in
    /// the cel menu (`keyframeItems`), which is the workflow §2.26 describes and where the artist is
    /// already standing when they want one — beside the block, at the frame they tapped, rather than
    /// at wherever a playback timer has since carried the playhead.
    ///
    /// **`chart.xyaxis.line`**: a plotted line against a drawn pair of axes, which is what a graph
    /// editor *is* and what distinguishes it from the neighbouring
    /// `point.topleft.down.to.point.bottomright.curvepath` on the interpolate button — that one is a
    /// bare curve between two points, which is in-betweening, and §2.8 is the standing rule that the
    /// two kinds of "keyframe" must never read as one thing.
    ///
    /// **Tinted like `interpolateButton` rather than always white.** The band opens inside the
    /// timeline's scroll content, so with enough layers it can be open and scrolled out of sight; a
    /// button that looks the same either way leaves the artist with no way to tell a closed editor
    /// from one that is simply below the fold.
    ///
    /// **Rendered from both `collapsedBar` and `miniToolbar`, like every other button in this group.**
    /// A control added to only one is invisible in the other state, and the collapsed bar is exactly
    /// where an artist who dragged the timeline down will look for it. It is also where the tint earns
    /// the most: collapsed, the band is not on screen at all.
    ///
    /// The channel list ask 3 also wants is **not** on this button — §11.5 makes it a control of the
    /// graph editor's own (`graphChannelsButton`, which appears beside this one while the band is
    /// open), because hanging a second popover here would give one control two jobs and one of them
    /// would have to win the second tap.
    private var graphEditorButton: some View {
        Button(action: { canvasManager.isGraphEditorOpen.toggle() }) {
            Image(systemName: "chart.xyaxis.line")
        }
        .foregroundColor(canvasManager.isGraphEditorOpen ? .blue : .white)
        .accessibilityIdentifier("timeline.graphEditorButton")
    }

    /// **The graph editor's channel list** — KEYFRAMES.md §11.5, stage D4. The owner: *"just a button
    /// option in the graph editor which brings up a scrollable popup menu, which is basically an
    /// include or exclude checkmark box for each animation."*
    ///
    /// **Beside the graph editor button rather than on it, and rendered only while the band is
    /// open.** A toggle that also raises a menu has no good gesture — the second tap has to mean one
    /// of the two — so ask 3's "the button brings up the list as well" is answered by a second
    /// button that exists exactly when there is an editor for it to be an option of.
    ///
    /// **Tinted blue while anything is switched off**, `graphEditorButton`'s reason: a filter with no
    /// visible sign of itself is a band that looks broken. It matters most in the state that has no
    /// other signal — every channel hidden, so the band is correctly blank and only this says why.
    private var graphChannelsButton: some View {
        Button(action: { canvasManager.isGraphChannelListOpen.toggle() }) {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .foregroundColor(canvasManager.graphBandHasHiddenChannels ? .blue : .white)
        .accessibilityIdentifier("timeline.graphChannelsButton")
        // **`isPresented` is on the model, unlike every other popover in this file.** The list is a
        // control *of* the editor and may not outlive it — closing the band deletes this very button,
        // and a popover whose host is destroyed while it is up re-presents itself when the host
        // returns. That rule belongs where it can be pinned: `CanvasManager.isGraphChannelListOpen`,
        // cleared by `isGraphEditorOpen`'s `didSet` beside the filter it is the twin of. The other
        // popovers here are `@State` because they have no such rule.
        .anchoredMenuAnchor(.graphChannelList)
        .canvasPresentationRegistration(.graphChannelList,
                                        isPresented: $canvasManager.isGraphChannelListOpen,
                                        canvasManager: canvasManager)
    }

    /// The popup itself: one section per group, each a whole-group box over its channels' boxes.
    ///
    /// **Scrollable, because the owner asked for it and because thirteen effects' worth of channels
    /// will not fit** — and capped in height so a short list is a short popover rather than a tall
    /// one with air in it.
    ///
    /// **A group's rows fold now, and its header's body raises the Move box** — KEYFRAMES.md §11.7,
    /// which is where the two rulings this surface carries are recorded.
    ///
    /// §11.5 deferred the fold because *"a band is one layer, a layer is one grade and a grade is one
    /// id prefix, so every band today has exactly one group"*, and a chevron over one group folds the
    /// only thing in the list. The transform channel is the second channel source that premise was
    /// waiting for: a band can now show a grade beside one or more Move channels, so a fold has
    /// something to fold, and `TimelineGraphChannelList.Fold` scopes it to the band it was made on —
    /// which answers §11.5's other objection rather than waiving it.
    private var graphChannelList: some View {
        let groups = canvasManager.graphChannelGroups ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if groups.isEmpty {
                    // The same answer the band gives, in words: a surface that came up holding
                    // nothing says so rather than being blank (LASSO_MOVE §5.24, read across).
                    Text(canvasManager.graphBandExpansion?.target.isFolder == true
                         ? "This group animates nothing" : "This layer animates nothing")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .accessibilityIdentifier("timeline.graphChannels.empty")
                }
                ForEach(groups) { group in
                    graphChannelGroupRow(group)
                    if !group.isCollapsed {
                        ForEach(group.rows, id: \.parameterID) { row in
                            graphChannelRow(row)
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .frame(maxHeight: 300)
    }

    /// The group's header: a chevron that folds, a box that takes every channel under it, and a body
    /// that raises the Move box for the drawing the group names.
    ///
    /// **Three targets in one row, and they are three `Button`s rather than one with a `switch` on
    /// where the finger landed.** SwiftUI resolves that for us and the split is then legible from the
    /// layout; the alternative — one button plus a `simultaneousGesture` reading the location — is
    /// how a control comes to have a rule nobody can find. The chevron is present on every group,
    /// including a lone one, because a list whose rows appear and disappear with the *number* of
    /// groups is worse than one that always has the same furniture.
    private func graphChannelGroupRow(_ group: TimelineGraphChannelList.Group) -> some View {
        HStack(spacing: 8) {
            Button(action: {
                canvasManager.setGraphGroupCollapsed(group.id, collapsed: !group.isCollapsed)
            }) {
                Image(systemName: group.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.caption2)
                    .frame(width: 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline.graphChannels.fold.\(group.id)")
            .accessibilityValue(group.isCollapsed ? "collapsed" : "expanded")
            Button(action: {
                canvasManager.setGraphChannels(group.rows.map(\.parameterID),
                                               visible: group.visibilityAfterToggle)
            }) {
                // Three states, because a group can be half off: checked, dashed, empty. The
                // dash is what stops "some are hidden" reading as "none are".
                Image(systemName: group.isMixed ? "minus.square"
                      : (group.isFullyVisible ? "checkmark.square.fill" : "square"))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline.graphChannels.group.\(group.id)")
            .accessibilityValue(group.isMixed ? "mixed" : (group.isFullyVisible ? "on" : "off"))
            let animationGroup = canvasManager.animationGroup(named: group.navigation)
            if let animationGroup, animationGroup.id == renamingAnimationGroupID {
                // **Its name is the field while the artist types**, with none of the row's gestures around
                // it: a tap in the field is a caret, not a reveal that raises the Move box and closes
                // the list. The writer, never `displayName`, is where the empty name is refused and the
                // one undo step is recorded.
                HStack(spacing: 6) {
                    tagDot(of: animationGroup)
                    InlineNameFieldView(name: animationGroup.displayName,
                                        placement: .row(style: .caption1, weight: .semibold),
                                        onCommit: { canvasManager.renameAnimationGroup(animationGroup.id, to: $0) },
                                        onEndEditing: { renamingAnimationGroupID = nil })
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("timeline.graphChannels.nameField")
                }
            } else {
                // **Not a `Button`**, because this row is also pressed and held (below), and a `Button` runs
                // its action when the finger lifts however long it was held — a rename would have
                // raised the Move box and closed the list under it.
                HStack(spacing: 6) {
                    tagDot(of: animationGroup)
                    Text(group.name).font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture { revealGraphChannel(group.navigation) }
                .opacity(group.navigation == nil ? 0.4 : 1)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("timeline.graphChannels.reveal.\(group.id)")
                // **Rename lives behind a long press rather than on the row**, for the reason the row's
                // three buttons are three buttons: the row already means fold / filter / reveal, and a
                // fourth target would leave no space that means "reveal" any more. A group whose name is
                // generated is the only thing here worth renaming — a grade's header is named by the
                // effect the artist picked, and the whole cel's Move is named by what it is.
                .canvasContextMenu(.graphGroupMenu, canvasManager: canvasManager,
                                   isEnabled: animationGroup != nil) {
                    if let animationGroup {
                        MenuItem("Rename Group", systemImage: "pencil",
                                 identifier: "timeline.graphChannels.rename.\(group.id)") {
                            renamingAnimationGroupID = animationGroup.id
                        }
                    }
                }
            }
        }
        .foregroundColor(group.isFullyVisible || group.isMixed ? .primary : .secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    /// **An animation group's tag colour, shown for the first time.** §3.4 calls it *"the swatch this group
    /// is drawn in when the timeline or a channel list names it"*, and until now nothing drew it — the
    /// swatch on a *channel* row is the band's curve colour, which is a different thing keyed on a
    /// different input. A generated colour nothing shows is a field that cannot be checked; a group with
    /// no tag (the whole cel's Move, a grade) draws none rather than a grey stand-in.
    @ViewBuilder
    private func tagDot(of animationGroup: AnimationGroup?) -> some View {
        if let tag = animationGroup?.tagColor {
            Circle()
                .fill(Color(red: tag.red, green: tag.green, blue: tag.blue).opacity(tag.alpha))
                .frame(width: 8, height: 8)
        }
    }

    /// **The click that raises the Move box** — §11.7's second ruling, wired here and decided in
    /// `CanvasManager.revealPoseChannel(_:)`. The popup goes down with it: the artist asked for the
    /// box, and leaving a list over the canvas they are about to drag on would cover the thing they
    /// came for.
    private func revealGraphChannel(_ channel: PoseChannelID?) {
        guard let channel else { return }
        canvasManager.isGraphChannelListOpen = false
        canvasManager.revealPoseChannel(channel)
    }

    /// One channel's row.
    ///
    /// **A row for a channel that is not an animation looks different, and that is §11.4's ruling of
    /// 2026-08-30 reaching this surface.** The band draws such a channel as a dashed, dimmed flat line
    /// (`TimelineGraphBand.Channel.isAnimated`), and the list is where the artist reads what the band
    /// is showing them — so the swatch is drawn **hollow**, matching the hollow key dots, and the name
    /// carries the word the picture cannot. Without it the list would say "Brightness, checked" about
    /// a line that is visibly not an animation, which is the same "no way to tell them apart" the dash
    /// exists to answer.
    private func graphChannelRow(_ row: TimelineGraphChannelList.Row) -> some View {
        // The swatch is the band's colour for this curve, taken from the **descriptor** index the
        // row carries — the same input the band draws with, so hiding a channel repaints nothing.
        let colour = TimelineGraphBand.colour(forDescriptorIndex: row.descriptorIndex)
        // **The box and the body are two buttons, §11.7's gesture split.** The box is the filter it
        // always was; the body raises the Move box for the channel the row names, and is disabled on
        // a grade's row because a Brightness curve has no subject to raise. The identifier stays on
        // the *box*, so every existing assertion about a row's on/off state still names the control
        // that carries it.
        return HStack(spacing: 8) {
            Button(action: {
                canvasManager.setGraphChannels([row.parameterID], visible: !row.isVisible)
            }) {
                Image(systemName: row.isVisible ? "checkmark.square.fill" : "square")
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline.graphChannels.\(row.parameterID)")
            // Two facts on one value, comma-separated, because a row has two independent states and
            // XCUITest gives an element exactly one string to carry them in.
            .accessibilityValue((row.isVisible ? "on" : "off") + (row.isAnimated ? "" : ",flat"))
            Button(action: { revealGraphChannel(row.navigation) }) {
                HStack(spacing: 8) {
                    GraphChannelSwatch(colour: colour, isAnimated: row.isAnimated)
                        .opacity(row.isVisible ? 1 : 0.3)
                    Text(row.name).font(.caption)
                    if !row.isAnimated {
                        Text("not animated").font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(row.navigation == nil)
            .accessibilityIdentifier("timeline.graphChannels.reveal.\(row.parameterID)")
        }
        .foregroundColor(row.isVisible ? .primary : .secondary)
        .padding(.leading, 28)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
    }

    /// Interpolate mode's entry point, next to onion skin and loop rather than in the canvas's top
    /// toolbar — the mode's whole subject is the timeline. Its commands are `InterpolateBar`, on the
    /// bottom dock riding the timeline's top edge (TODO 191). Product owner, 2026-08-01.
    ///
    /// Two-stage like the paint tools: the first tap turns the mode on, and a tap once it is already
    /// on opens the options popover. That is why there is no mode switch inside the popover — the
    /// button *is* the switch, and the popover is only reachable from the on state.
    private var interpolateButton: some View {
        Button(action: {
            if canvasManager.isInterpolateMode {
                showInterpolateOptions.toggle()
            } else {
                canvasManager.enterInterpolateMode()
            }
        }) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
        }
        .foregroundColor(canvasManager.isInterpolateMode ? .blue : .white)
        .accessibilityIdentifier("timeline.interpolateButton")
        .anchoredMenuAnchor(.interpolateOptions)
        .canvasPresentationRegistration(.interpolateOptions, isPresented: $showInterpolateOptions,
                                        canvasManager: canvasManager)
        // Exit Interpolate Mode is inside the popover, so the popover has to close itself when the
        // mode goes off — otherwise it stays up over a bar that is no longer there.
        .onChange(of: canvasManager.isInterpolateMode) { _, on in
            if !on { showInterpolateOptions = false }
        }
    }

    /// The denominator widens to admit the playhead **for display only** — the scene's own end is
    /// `contentEndFrame`, derived from the cels, and parking the playhead somewhere is not drawing
    /// there (see `goToFrame`, where authoring the document from a scrub shipped a real bug). Parking
    /// out past the end therefore reads "Frame 40/40" rather than the impossible "Frame 40/12"; the
    /// counter stops describing the scene's length out there, which is honest, because out there the
    /// playhead is not in the scene.
    private var frameLabel: some View {
        let shown = canvasManager.displayedSceneLength
        return Text("Frame \(canvasManager.currentFrame + 1)/\(shown)")
            .font(.caption)
            .foregroundColor(.gray)
            .accessibilityIdentifier("timeline.frameLabel")
    }

    // MARK: - Collapsed

    private var collapsedBar: some View {
        ZStack {
            HStack(spacing: 16) {
                onionSkinButton
                loopButton
                interpolateButton
                graphEditorButton
                if canvasManager.isGraphEditorOpen {
                    graphChannelsButton
                    // The recorder belongs to the graph editor since the owner's 2026-09-09 ruling,
                    // so it appears and disappears with the band — in both bars, §2.22.
                    recordButton
                }
                Spacer()
                frameLabel
                // Rendered from both bars, like every other control in this group (§2.22). The rate
                // was expanded-only until stage 7, which is exactly the asymmetry that rule names.
                frameRateButton
            }
            transportControls
        }
        .foregroundColor(.white)
        .font(.title3)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Expanded mini toolbar

    private var miniToolbar: some View {
        ZStack {
            HStack(spacing: 14) {
                onionSkinButton
                loopButton
                interpolateButton
                graphEditorButton
                // Rendered from both bars, like every other button in this group: a control added to
                // only one is invisible in the other state.
                if canvasManager.isGraphEditorOpen {
                    graphChannelsButton
                    recordButton
                }

                Spacer()

                frameLabel

                frameRateButton

                Button(action: { withAnimation(.easeOut(duration: 0.2)) { timelineHeight = TimelinePanelSize.collapsedHeight } }) {
                    Image(systemName: "chevron.down")
                }
                .accessibilityIdentifier("timeline.collapseButton")
            }
            transportControls
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Layer names (pinned, non-scrolling column)

    /// Mirrors the layer panel's row order exactly — same folder headers, same nesting, same
    /// collapse state — so the names line up with the track rows `TimelineTrackView` lays out from
    /// the same source. Rows reorder here too: press and hold one, then drag it up or down.
    private var layerNameColumn: some View {
        // Rows, layout and the lifted row's slot are resolved once for the whole column rather than
        // per row: each of the three used to re-read `layerStackRows`, which walks the layer tree. The
        // shot's sound rows follow the layers (`timelineRows`, FILM_AND_SOUND.md §3.3).
        let rows = canvasManager.timelineRows
        let layout = rowLayout
        let liftedFrom = draggingRowID.flatMap { id in rows.firstIndex { $0.id == id } }
        return VStack(alignment: .leading, spacing: TimelineRowLayout.gap) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { position, row in
                let isLifted = draggingRowID == row.id
                nameRow(row)
                    // **Two frames, and the inner one is what keeps this honest.** The name is
                    // centred in the *block* half of the row — which is the whole row for every row
                    // that has no graph editor band, so nothing moved — and that block is then
                    // pinned to the **top** of the full row. Centring the name in the full height
                    // instead would float it down beside the middle of the band, labelling the
                    // curves rather than the cel blocks it is the name of.
                    .frame(height: layout.blockHeight(ofRow: position), alignment: .leading)
                    .frame(height: layout.height(ofRow: position), alignment: .top)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottomLeading) { graphLegendSlot(ofRow: position, in: layout) }
                    .background(liftedBackground(isLifted: isLifted))
                    .contentShape(Rectangle())
                    // **A tap on a name picks its row** — TODO (21)'s folder band. A layer's row
                    // was already pickable from its cels and from the layer panel; a folder's row
                    // was pickable from nowhere, and a band cannot open under a row that cannot be
                    // named. Both kinds take the tap so the column reads one way: the name is the
                    // row, and tapping it is choosing it. The chevron's own tap (expand/collapse)
                    // is inside this one and wins where they overlap; the reorder is a long press
                    // and is unaffected by a tap that ends before it begins.
                    .onTapGesture { pickRow(row) }
                    .scaleEffect(isLifted ? 1.06 : 1, anchor: .leading)
                    .shadow(color: .black.opacity(isLifted ? 0.6 : 0), radius: 6, y: 3)
                    .offset(y: rowOffset(at: position, liftedFrom: liftedFrom, in: layout))
                    .zIndex(isLifted ? 1 : 0)
                    // The rows opening the gap ease into place; the lifted one must not, or it lags
                    // behind the finger by the animation's duration.
                    .animation(isLifted ? nil : .easeOut(duration: 0.18), value: dragOffsetRows)
                    // A sound row does not reorder with the layers: it is not in the stack.
                    .gesture(reorderGesture(for: row, at: position, in: layout),
                             including: row.soundTrackID == nil ? .all : .subviews)
            }
        }
        .frame(width: nameColumnWidth)
        .padding(.vertical, TimelineRowLayout.verticalInset)
    }

    /// **The legend of the graph editor band, in the strip under the layer's name** — the strip the band
    /// itself is laid beside, which the name column leaves blank. It names the curves the band draws,
    /// each in the colour it is drawn in (`GraphLegendView`), and only for the row the band is open on
    /// *and* the band the legend was last told about: the track writes the legend a turn after it lays the
    /// band out, and a legend for the band that was open before must not be drawn under the one that is.
    @ViewBuilder
    private func graphLegendSlot(ofRow position: Int, in layout: TimelineRowLayout) -> some View {
        let strip = layout.expansion(ofRow: position)
        if strip > 0, graphLegend.listing.target == canvasManager.graphBandTarget {
            GraphLegendView(lines: TimelineGraphBand.legendLines(of: graphLegend.listing.entries))
                .frame(height: strip, alignment: .top)
        }
    }

    /// The picked-up row gets a card of its own — dark fill, blue rim — so it reads as detached from
    /// the column and floating over it, the same lift the layer panel's drag snapshot has.
    @ViewBuilder
    private func liftedBackground(isLifted: Bool) -> some View {
        if isLifted {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.black.opacity(0.9))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.blue, lineWidth: 1))
                .padding(.trailing, 4)
        }
    }

    /// Where a row sits while a drag is in progress: the lifted one follows the finger, and the rows
    /// it is passing over slide one slot the other way to open the gap it would drop into.
    private func rowOffset(at position: Int, liftedFrom: Int?, in layout: TimelineRowLayout) -> CGFloat {
        guard let liftedFrom else { return 0 }
        if position == liftedFrom { return dragTranslation }
        return layout.reorderOffset(ofRow: position, liftedFrom: liftedFrom, movedBy: dragOffsetRows)
    }

    /// **What a tap on a name-column row does**: a layer's row becomes the current layer, exactly
    /// as a tap on one of its cels does; a folder's row becomes the graph editor band's row
    /// (`CanvasManager.selectFolderRow`), which is the only selection a folder has. Neither moves
    /// the playhead — the column is names, not frames.
    private func pickRow(_ row: LayerStackRow) {
        switch row {
        case .folder(let folderID, _, _):
            canvasManager.selectFolderRow(folderID)
        case .layer(_, let index, _):
            canvasManager.selectLayer(index)
        case .sound:
            // A sound row's clips are picked on the track; its name picks nothing.
            break
        }
    }

    @ViewBuilder
    private func nameRow(_ row: LayerStackRow) -> some View {
        switch row {
        case .folder(let folderID, let depth, let kind):
            if let folder = canvasManager.folders.first(where: { $0.id == folderID }) {
                // Blue when it is the picked row, which is the layer name's own signal one case
                // down — the folder is then the row the graph editor band is on, and the artist
                // needs to see which row that is when the band is closed as well as when it is
                // open. Exposed as the `selected` trait for the same reason the colour is drawn.
                let isPicked = canvasManager.selectedFolderID == folderID
                HStack(spacing: 3) {
                    Image(systemName: folder.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9))
                        .foregroundColor(.gray)
                        .onTapGesture { canvasManager.toggleFolderExpanded(folderID) }
                    // Same three glyphs the layer panel's rows use (`LayerStackCell.configure`), so
                    // a node reads as a node in both columns rather than as a folder in one of them.
                    Image(systemName: folderIcon(kind))
                        .font(.system(size: 9))
                        .foregroundColor(kind == .group ? .yellow : .teal)
                    Text(folder.name)
                        .font(.caption)
                        .foregroundColor(isPicked ? .blue : (folder.isVisible ? .white : .gray))
                        .lineLimit(1)
                        .accessibilityIdentifier("timeline.folderName.\(folder.name)")
                        .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
                .padding(.leading, 6 + CGFloat(depth) * 10)
            }

        case .layer(_, let index, let depth) where canvasManager.layers.indices.contains(index):
            Text(canvasManager.layers[index].name)
                .font(.caption)
                .foregroundColor(index == canvasManager.currentLayerIndex ? .blue : .white)
                .lineLimit(1)
                .padding(.leading, 8 + CGFloat(depth) * 10)
                .accessibilityIdentifier("timeline.layerName.\(index)")

        case .sound(let trackID):
            // Below the layers, never in the Layers panel (FILM_AND_SOUND.md §3.3).
            if let track = canvasManager.soundTracks.first(where: { $0.id == trackID }) {
                HStack(spacing: 3) {
                    Image(systemName: "waveform")
                        .font(.system(size: 9))
                        .foregroundColor(.teal)
                    Text(track.name)
                        .font(.caption)
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .accessibilityIdentifier("timeline.soundName.\(track.name)")
                }
                .padding(.leading, 8)
            }

        default:
            EmptyView()
        }
    }

    private func folderIcon(_ kind: LayerStackRow.FolderKind) -> String {
        switch kind {
        case .group:          return "folder.fill"
        case .compositorNode: return "camera.filters"
        }
    }

    /// Press and hold for half a second, then drag: the same reorder gesture the layer panel uses,
    /// resolved here by counting the rows the finger travelled over — a walk of their pitches rather
    /// than a division, so a row that is taller than its neighbours still counts as one row.
    private func reorderGesture(for row: LayerStackRow, at position: Int,
                                in layout: TimelineRowLayout) -> some Gesture {
        LongPressGesture(minimumDuration: 0.5)
            .onEnded { _ in
                // Every row lifts. The one refusal that used to live here — an input slot, whose
                // position among its siblings *was* its stored index — went with the slots (§4.3);
                // a node's operands are ordinary children and reordering them is the point.
                draggingRowID = row.id
                dragTranslation = 0
                dragOffsetRows = 0
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard case .second(_, let drag?) = value, draggingRowID == row.id else { return }
                dragTranslation = drag.translation.height
                dragOffsetRows = layout.rowsCrossed(from: position, by: drag.translation.height)
            }
            .onEnded { _ in
                let delta = dragOffsetRows
                let wasDragging = draggingRowID == row.id
                // Settle the lift before the restack so the card visibly drops into the gap the
                // other rows opened, rather than blinking out and reappearing somewhere new.
                withAnimation(.easeOut(duration: 0.15)) {
                    draggingRowID = nil
                    dragTranslation = 0
                    dragOffsetRows = 0
                }
                guard wasDragging, delta != 0 else { return }
                commitReorder(of: row, byRows: delta)
            }
    }

    /// Applies a drag of `delta` rows (positive = downward on screen = lower in the stack) by
    /// resolving what the moved row would come to rest between, then handing that to the same
    /// restack calls the layer panel uses.
    private func commitReorder(of row: LayerStackRow, byRows delta: Int) {
        let rows = canvasManager.layerStackRows
        guard let from = rows.firstIndex(where: { $0.id == row.id }) else { return }
        var reordered = rows
        let moved = reordered.remove(at: from)
        let target = min(max(from + delta, 0), reordered.count)
        reordered.insert(moved, at: target)
        guard let newIndex = reordered.firstIndex(where: { $0.id == moved.id }) else { return }

        var parentFolderID: UUID?
        if newIndex > 0 {
            let above = reordered[newIndex - 1]
            parentFolderID = above.isFolder ? above.id : canvasManager.layers.first { $0.id == above.id }?.parentFolderID
        }

        func anchor(_ below: LayerStackRow?) -> CanvasManager.StackAnchor {
            guard let below else { return .bottom }
            return below.isFolder ? .folder(below.id) : .layer(below.id)
        }

        if moved.isFolder {
            var contents = canvasManager.folderSubtree(moved.id)
            for index in canvasManager.descendantLayerIndices(ofFolder: moved.id) {
                contents.insert(canvasManager.layers[index].id)
            }
            let below = reordered[(newIndex + 1)...].first { !contents.contains($0.id) }
            canvasManager.restackFolder(moved.id, above: anchor(below), parentFolderID: parentFolderID)
        } else {
            let below = reordered.indices.contains(newIndex + 1) ? reordered[newIndex + 1] : nil
            canvasManager.restackLayer(moved.id, above: anchor(below), parentFolderID: parentFolderID)
        }
    }
}
