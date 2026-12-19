import SwiftUI

struct DrawingView: View {
    @ObservedObject var canvasManager: CanvasManager
    var onOpenGallery: () -> Void = {}

    /// Non-nil while the damaged-save banner is up — see `SaveDamageGate` and `DamagedSaveBanner`.
    /// Owned by `ContentView`, because the thing being decided is what the *save* does and
    /// `ContentView` is where both save call sites live; this view only draws it, and draws it here so
    /// it lands in the same place as the notice pill rather than at a magic top inset of its own.
    var damagedSave: ProjectLoadDamage?
    var onSaveAnyway: () -> Void = {}
    var onCancelDamagedSave: () -> Void = {}

    @State private var activePanel: ActivePanel = .none
    /// Layer whose options menu is open, shown to the left of the layer panel.
    @State private var layerOptionsID: UUID?
    /// Whether the compositor node named by `layerOptionsID` has its grade open — i.e. whether
    /// `EffectSettingsBar` is docked for it. **Nodes only**: an effect *layer's* bar is not raised, it
    /// is on screen whenever that layer is the one the artist is on (`CanvasManager.effectLayerOnBar`,
    /// TODO (118)), so no flag is needed and no tap.
    ///
    /// **It lives here rather than in the options panel because the bar it raises does too.** The
    /// knobs are a bottom bar in this view's ZStack, and the flag had to come with them. The node's
    /// panel still writes it — through a `Binding` — so the row that opens the knobs is still the row
    /// beside the grade. A node has no "selected" state in the rail to derive the bar from: its row
    /// expands and collapses, and its options are a button of their own.
    ///
    /// **Not folded into `layerOptionsID`.** They answer different questions (*which* node's options
    /// are open versus *whether* its grade is being tuned), and keeping them apart is what lets Back
    /// put the rail back with the same options panel still open, rather than dumping the artist at the
    /// bare stack.
    @State private var showingNodeEffectSettings = false
    /// `showingNodeEffectSettings`'s twin, TODO (64): whether the picked transform mode's rows (Rotate's
    /// speed, Parallax's shares, Shake's amplitudes, Repeat's period) are docked at the bottom of the
    /// screen. Kept apart from it rather than folded in — a transform layer carries no effect in
    /// practice, but nothing about either flag's type enforces that, and one flag doing both jobs
    /// would let one bar's open state silently answer for the other's.
    @State private var showingTransformSettings = false
    /// Which stroke tool's brush is open in the **full-screen** editor, or nil — BRUSH.md §2.24.
    ///
    /// **On this view rather than inside `StrokeSettingsPanel`, because the screen it raises is this
    /// view's.** It is the same move `showingNodeEffectSettings` made above and for the identical
    /// reason: the flag has to live where the surface does. It is deliberately *not* folded into
    /// `activePanel` — the editor is raised from the panel and covers it, so "which dropdown is
    /// open" and "is the editor up" are two questions, and `CanvasTouchOwner` is fed the first one
    /// unchanged.
    @State private var brushEditing: StrokeSettingsSpec?
    // Perf HUD: default OFF (see PerfHUD.swift — nothing runs while hidden). Its switch is at the head
    // of the side rail and its numbers sit under the dropdowns; this is just the state both read.
    @StateObject private var perfHUD = PerfHUD()
    /// How much of the canvas area the timeline currently occupies, reported by `AnimationTimeline`
    /// through `TimelineOccupiedHeightKey` — the whole of what makes the bottom dock ride up when
    /// the artist drags the timeline taller (TODO item (49)).
    ///
    /// **Read rather than owned**, which is the point: the panel's height is still decided in one
    /// place, `AnimationTimeline` (the window's default, `TimelinePanelSize`, until the artist drags
    /// it), and this is the rendered result of that decision. The initial value is a first-frame
    /// guess only — the preference arrives on the first layout pass.
    @State private var timelineOccupiedHeight: CGFloat = 250
    /// How tall the docked card is, reported by `bottomDockCard` through `BottomDockCardHeightKey` —
    /// zero while nothing is docked. With the timeline's, what the canvas is told it is covered by.
    @State private var dockedCardHeight: CGFloat = 0
    /// Whether the docked card meets the layer rail, derived from the frames they report through
    /// `BottomDockOverlapKey` — what stands the dock above the rail.
    @State private var dockStandsAboveRail = false
    /// Whether a timeline menu is up (`TimelineMenuOpenKey`): the timeline's column then stands above the
    /// dock, lifted or not.
    @State private var timelineMenuIsOpen = false
    /// How much of the dock column's bottom the software keyboard covers (`keyboardCoveredBottom`), and the part of
    /// it the dock stands over: only the Text card lifts (`keyboardLift`), because it is the one card with a
    /// keyboard over it — the box being typed into is what the keyboard is for, and its Size slider is on the card.
    @State private var keyboardCovered: CGFloat = 0
    private var keyboardLift: CGFloat { activePanel == .text ? keyboardCovered : 0 }

    /// Timed, so that "what a SwiftUI pass costs" is a row of a `PlaybackTrace` report
    /// rather than part of its unattributed remainder — see `PlaybackTrace.Phase.bodyDrawing`.
    /// The split is a wrapper around the unchanged body below it, so nothing about what is
    /// built, or which state it depends on, moves.
    var body: some View {
        PlaybackTrace.span(.bodyDrawing) { bodyContent }
            .allowsHitTesting(!canvasManager.isUpdatingCanvas)
    }

    /// The editor's whole body — every toolbar, the timeline and the layer rail are constructed here
    /// on every `objectWillChange` the manager sends.
    @ViewBuilder private var bodyContent: some View {
        HStack(spacing: 0) {
            SideToolbar(canvasManager: canvasManager)
                .frame(width: SideToolbar.railWidth)
                // The perf HUD's switch, in the rail's empty head — see `PerfHUDToggle` for why it is not
                // over the canvas.
                .overlay(alignment: .top) { PerfHUDToggle(hud: perfHUD).padding(.top, 8) }
                .cornerRadius(16)
                .padding(.vertical, 12)
                .padding(.leading, 12)

            ZStack {
                CanvasView(canvasManager: canvasManager, activePanel: activePanel,
                           onEditorOpened: { activePanel = $0.panel },
                           coveredBottom: BottomDock.coveredBottom(timeline: timelineOccupiedHeight,
                                                                   card: dockedCardHeight,
                                                                   keyboard: keyboardLift))

                // **The dock is drawn above the canvas and below everything else that stands over it**,
                // which is why it comes before the timeline's column and the rail and dropdowns after it. A
                // card stands above the timeline panel and never overlaps it, but the timeline's menus are
                // drawn *from* the panel, upward over the canvas (`AnimationTimeline.anchoredMenuLayer`), and
                // a dock card drawn later covered them: on the owner's 1080 pt window the Select card hid
                // the right half of the graph editor's channel list.
                //
                // **Except where its card meets the layer rail** (`BottomDock.standsAbove`): a card that cannot
                // narrow into the room beside the rail — the Move bar, whose Done sits at its right end, or an
                // effect's bar on a window too narrow for it and the rail's options — runs on over the rail, and
                // beneath the rail a control of its takes no touch (`GraphEditorGestureUITests`, a Move raised
                // from a transformation layer's options with the rail open). A card beside the rail keeps the
                // order above.
                //
                // The card's width is a function of the canvas area (`BottomDock.width(in:)`), so
                // the dock needs that area's width — and it is not the screen's: the side toolbar
                // and Split View both take from it. The `GeometryReader` is filled explicitly
                // because it is otherwise top-leading and the column below relies on being the
                // full height.
                GeometryReader { proxy in
                    let room = max(0, proxy.size.width - dockClearance(canvasWidth: proxy.size.width))
                    let card = BottomDock.width(in: room)
                    bottomDock(width: card)
                        .frame(width: card, height: proxy.size.height)
                        .keyboardCoveredBottom($keyboardCovered)
                        .padding(.leading, BottomDock.leadingInset(cardWidth: card, in: room))
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                }
                .zIndex(dockStandsAboveRail ? 1 : 0)

                // GeometryReader to tell the timeline how much room it may claim when the user drags
                // it taller, and the notice below how much of the width the layer rail has taken —
                // using the screen instead would over-report both in Split View.
                GeometryReader { proxy in
                    VStack(spacing: 0) {
                        TopToolbar(canvasManager: canvasManager, activePanel: $activePanel, onOpenGallery: onOpenGallery)

                        // The transient notice (§the banner). It lives *inside* the toolbar's own
                        // VStack rather than floating as its own overlay, so "just below the top
                        // toolbar" is a layout fact instead of a magic top inset that goes wrong the
                        // day the toolbar changes height. Nothing below it moves: the `Spacer` takes
                        // the difference.
                        //
                        // The trailing inset is the load-bearing part. Two of the three notices are
                        // telling the artist to go and use the layer rail — "add a layer", "show this
                        // one" — so a message that sits on top of the rail is a message covering its
                        // own answer. Padding asymmetrically leaves the pill centred in the canvas
                        // area that remains, which is where the eye already is.
                        //
                        // (A tool dropdown other than the rail *can* still overlap it, since those
                        // render later in the ZStack. In practice they cannot coexist: the touch that
                        // raises a notice also sends `interactionBegan`, which closes the dropdown in
                        // the same frame.)
                        if let notice = canvasManager.notice {
                            CanvasNoticeBanner(
                                notice: notice,
                                onAction: { performNoticeAction(notice) },
                                onDismiss: { canvasManager.notice = nil }
                            )
                            .padding(.top, 8)
                            .padding(.leading, 12)
                            .padding(.trailing, 12 + layerRailClearance(canvasWidth: proxy.size.width))
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        // The damaged-save question, in the same slot and with the same insets as the
                        // notice above it. The two cannot sensibly be up at once — this one is raised
                        // by a tap on the gallery button, which is not a gesture that raises a notice
                        // — and if they ever were, they stack rather than overlap.
                        if let damagedSave {
                            DamagedSaveBanner(damage: damagedSave,
                                              onSaveAnyway: onSaveAnyway,
                                              onCancel: onCancelDamagedSave)
                                .padding(.top, 8)
                                .padding(.leading, 12)
                                .padding(.trailing, 12 + layerRailClearance(canvasWidth: proxy.size.width))
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        Spacer()

                        AnimationTimeline(canvasManager: canvasManager, availableHeight: proxy.size.height)
                    }
                }
                // **Above the dock and the rail while one of its menus is up** — the dock's lift over the rail
                // (`dockStandsAboveRail`) must not cover a menu that hangs from the timeline over the canvas;
                // the menu is the topmost thing there is, and closes on the touch that would reach what it
                // covers. Otherwise the order above holds (the rail over the timeline's right end).
                .zIndex(timelineMenuIsOpen ? 2 : 0)

                // The perf HUD's numbers (see PerfHUD.swift) — below the top toolbar on the leading side,
                // **under the layer rail and the dropdowns that follow**, so a leading dropdown covers them
                // and never the other way round. They take no touch; the switch is in the side rail.
                PerfHUDReadout(hud: perfHUD, canvasManager: canvasManager)
                    .padding(.top, 72)
                    .padding(.leading, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)

                // The layer panel is its own thing: a tall translucent rail down the trailing edge,
                // wide enough to show nesting and thumbnails, with the per-layer options menu
                // hanging off its left edge.
                //
                // **It stands down while a bar raised from it is up** (a node's grade, a transform
                // mode's rows), which is the Select-panel rule one
                // surface over and the larger half of the owner's 2026-08-27 complaint: the rail and
                // the options panel hanging off it are ~700 of the ~1,280 points of canvas width, and
                // moving only the 240pt knob panel to the bottom would have left the artist looking at
                // a grade through the thing that raised it. Same mechanism as Select's, deliberately:
                // the *presentation* is suppressed and `activePanel` is left at `.layers`, so Back
                // returns the artist to the rail with the same node's options still open — and
                // `CanvasTouchInputs.panel` is fed the value it always was, so `CanvasTouchOwner`'s
                // answer is bit-for-bit unchanged in every one of these states. (`.layers` is not a
                // term in any of the fourteen gates anyway — `ActivePanel`'s doc records that only
                // `.select` is load-bearing to that question — so this could not have moved it even by
                // accident.)
                if railIsOnScreen {
                    layerPanelRail
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else if activePanel != .none && activePanel != .layers {
                    // Other tool menus drop down directly under the toolbar, aligned to the side
                    // their icon sits on (leading tools on the left, brush/fill/color on the right)
                    // rather than sliding in as a full-height rail from the screen edge.
                    panelView
                        .frame(width: 300)
                        .frame(maxHeight: panelMaxHeight)
                        .background(Color.black.opacity(0.95))
                        .cornerRadius(12)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.12), lineWidth: 1))
                        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
                        .padding(.top, 60)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panelAlignment)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                // "You are being recorded", and "the last 90 s were saved" (see
                // ActionRecorderControls.swift). Renders nothing at all unless one of those is true,
                // and never hit-tests. On the leading side, under where the perf HUD's numbers sit,
                // rather than trailing: the trailing edge is where the layer rail and every dropdown
                // live, and a badge sitting on top of the panel the artist is trying to photograph for
                // a bug report is worse than useless.
                ActionRecorderIndicator()
                    .padding(.top, 104)
                    .padding(.leading, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                // How many times the real-size stamp preview has been raised — see
                // `CanvasManager.sizePreviewRaiseCount`. Invisible, and here rather than on the
                // slider itself because the fact has to *outlive* the gesture: the preview is on
                // screen only while a finger is down, and XCUITest cannot query the tree in the
                // middle of its own press.
                Text("\(canvasManager.sizePreviewRaiseCount)")
                    .font(.system(size: 8))
                    .foregroundColor(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("sizePreview.raiseCount")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .allowsHitTesting(false)
            }
            .coordinateSpace(name: BottomDock.areaSpace)
        }
        // The dock's anchor. It arrives from `AnimationTimeline`, two ZStack layers away, which is
        // why it travels as a preference rather than as a binding: the timeline is a sibling of the
        // dock, not its parent, and neither owns the other.
        .onPreferenceChange(TimelineOccupiedHeightKey.self) { height in
            timelineOccupiedHeight = height
        }
        .onPreferenceChange(BottomDockCardHeightKey.self) { height in
            dockedCardHeight = height
        }
        .onPreferenceChange(TimelineMenuOpenKey.self) { timelineMenuIsOpen = $0 }
        .onPreferenceChange(BottomDockOverlapKey.self) { frames in
            dockStandsAboveRail = BottomDock.standsAbove(frames)
        }
        .background(Color.black)
        // **Above everything, including the side toolbar** — which is why it is an overlay on the
        // `HStack` rather than another layer of the canvas `ZStack`. See below for what it is for.
        .overlay { canvasResizeBusyOverlay }
        // **BRUSH.md §2.24's editor: "it should cover the entire screen".**
        //
        // An overlay on the `HStack` for the same reason the busy overlay above is one — the canvas
        // `ZStack` is the *second* child of that stack, so a layer inside it leaves the 64-point side
        // toolbar showing beside it, which is not what "the entire screen" means. MEASURED that way
        // first, on the simulator, and it is visibly a panel-with-a-rail rather than a screen.
        //
        // **Not a `.fullScreenCover`**, and that is the constraint the push it replaced was solving:
        // the real-size stamp preview is the `overlayPreferenceValue` applied on the very next line,
        // and a modal presentation is a separate window above it — so the window a held Size slider
        // raises would be drawn behind the sheet and the control would look inert. An overlay is part
        // of this view's own tree, so the anchor preference still reaches the line below and the
        // window still lands beside the slider.
        .overlay { brushEditorLayer }
        // Applied here, above both surfaces that carry a size slider: the left rail is clipped by its
        // own `cornerRadius(16)` and the settings panel by its `cornerRadius(12)`, so a window
        // overlaid inside either one would be cut off at that container's edge.
        .sizePreviewOverlay(canvasManager: canvasManager)
        // Every picker and menu raised over the canvas is drawn here, and closed by the one router
        // this installs — never as a UIKit `.popover` (`CanvasPresentation`'s header says why).
        .canvasPresentationHost()
        // The window's one touch counter and the shield a held finger lands on (`ModifierHold`).
        .background(ModifierHoldHost(hold: canvasManager.modifierHold))
        .animation(.easeInOut(duration: 0.2), value: activePanel)
        // One flag drives both docked bars now — the Move menu arriving and the Select menu standing
        // down are the same transition, so they have to be keyed on the same value or they cross.
        .animation(.easeInOut(duration: 0.2), value: canvasManager.isAnyPieceFloating)
        // Same argument again for the effect bar: the rail sliding out and the bar sliding up are one
        // transition, so they are keyed on the one value that drives both.
        .animation(.easeInOut(duration: 0.2), value: effectBarTarget)
        // TODO (64)'s twin of the line above, for the transform settings bar.
        .animation(.easeInOut(duration: 0.2), value: showingTransformSettings)
        .animation(.easeInOut(duration: 0.2), value: brushEditing?.idPrefix)
        // Keyed on the whole notice, not on `notice != nil`: re-raising while one is already up
        // swaps the value rather than crossing nil, and only the full value is different enough for
        // SwiftUI to re-run the transition.
        .animation(.easeInOut(duration: 0.22), value: canvasManager.notice)
        // The flight recorder: always on from here, writing nothing until the canvas wedges or the
        // owner asks (`ActionRecorder`). Re-called on every appearance so a dump names this project.
        .onAppear {
            ActionRecorder.shared.startFlight(canvasSize: canvasManager.canvasSize,
                                              projectName: canvasManager.projectName)
            ActionRecorder.shared.toolSettingsProvider = { [weak canvasManager] in
                canvasManager?.recorderToolSettings() ?? []
            }
            ActionRecorder.shared.watchScene(of: canvasManager)
        }
        // Continuing to draw or fill dismisses whatever top-bar dropdown is open instead of the first
        // touch being swallowed by a tap-to-dismiss catcher — see CanvasManager.interactionBegan.
        //
        // **The armed eyedropper is the one exception, and it exists because the pick is momentary.**
        // The Select panel used to be immune to this rule by accident: while it is open the selection
        // overlay owns every canvas touch and no canvas handler ever fires, so nothing sent
        // `interactionBegan` in the first place. Letting the eyedropper through that overlay
        // (`CanvasTouchInputs.isEyedropperArmed`, the owner's 2026-08-22 bug) makes the picking
        // tap the first canvas touch to reach a handler with Select open — and the rule would then
        // close the panel out from under an artist whose colour was taken precisely *so that* they
        // could carry on lassoing. `Tool.eyedropper` is the same sentence from the tool's side: it
        // hands back to what you were doing, and the panel is half of what you were doing.
        //
        // Scoped to Select rather than to every panel: a brush or fill dropdown genuinely is a
        // top-bar dropdown over live canvas, and closing that on a pick is the existing behaviour
        // this rule is for.
        //
        // **And to a pick made *for* an open panel** — the recolour bar's eyedropper (TODO (60)).
        // That pick's whole reason is to fill a swatch in the panel the artist is looking at, and
        // the panel is the layer options behind `activePanel == .layers`; closing it here would drop
        // `layerOptionsID` and with it the effect bar, so every pair would cost a trip back in. The
        // owner: *"assigning four pairs must not cost four trips back into the panel."*
        // `EyedropperDestination.picksIntoAnOpenPanel` is the model's word on which picks these are.
        //
        // **And a panel standing down behind a floating piece is not on screen, so there is nothing
        // for the touch to close** — see `openPanelIsStandingDown`.
        //
        // **And the text tool's own panel, whose controls the touch is about to put to work** — see
        // `ActivePanel.survivesACanvasTouch(withTool:)`.
        .onReceive(canvasManager.interactionBegan) {
            if canvasManager.selectedTool == .eyedropper
                && (activePanel == .select || canvasManager.eyedropperDestination.picksIntoAnOpenPanel) {
                return
            }
            if openPanelIsStandingDown || activePanel.survivesACanvasTouch(withTool: canvasManager.selectedTool) { return }
            if activePanel != .none { activePanel = .none }
        }
        // The layer options menu belongs to the layer panel — it can't outlive it.
        .onChange(of: activePanel) { _, panel in
            if panel != .layers { layerOptionsID = nil }
            // The one door into a 3D session, and closing it one of its leave triggers (FIGURE_3D.md §4.1).
            canvasManager.selectPanelChanged(isOpen: panel == .select)
            // `activePanel` is view `@State`, not manager state, so this is the only place it can be
            // observed from. Which panel is open decides what a canvas touch even means (see
            // `Coordinator.gestureRecognizer(_:shouldRecognizeSimultaneouslyWith:)` and the select
            // overlay's `isCapturingGestures`), so a recording without it can't explain itself.
            ActionRecorder.ifRecording { $0.model("activePanel", String(describing: panel)) }
        }
        // §6.5's mask-edit session *is* the open options menu, so it is driven from the one piece of
        // state that says which menu that is. Every way the menu can close — its own X, a structural
        // action, selecting another layer, leaving the panel — writes this binding, so hanging the
        // session off it means there is no fifth path to forget. The mode itself stays on
        // `CanvasManager`, where the rows and the canvas dim both read it.
        .onChange(of: layerOptionsID) { _, id in
            canvasManager.syncMaskEditSession(toOptionsTarget: id)
            // The knobs belong to the node whose row was tapped, so opening layer A's grade, going
            // Back, and then opening layer B must not land straight in B's — `LayerOptionsPanel`'s own
            // rule, moved here with the flag. This is the one place that sees the id change whether
            // the options panel is on screen or standing down behind the bar; the panel's
            // `.onChange(of: layerID)` cannot see it while the panel is not being rendered.
            if showingNodeEffectSettings { showingNodeEffectSettings = false }
            // TODO (64)'s twin of the line above, for the transform settings bar.
            if showingTransformSettings { showingTransformSettings = false }
        }
        // Safety locks immediately. Progress is presentation: cancel this deadline on completion
        // or replacement, then verify the captured operation ID before announcing it.
        .task(id: canvasManager.canvasUpdatePhase.operationID) {
            guard case .preparing(let id) = canvasManager.canvasUpdatePhase else { return }
            try? await Task.sleep(nanoseconds: UInt64(CanvasResizeAudit.announceAboveSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            canvasManager.announceCanvasUpdate(id)
        }
        // **The dismissal timer, and why it is the view's.**
        //
        // `CanvasManager.raise` mints a notice and stops; nothing on the model ever clears one. A
        // model that clears its own state on a wall-clock timer is a model that cannot be reasoned
        // about from a test without sleeping, and the deadline is a presentation decision anyway —
        // `CanvasNotice.duration` is advice, and this is the only reader of it.
        //
        // `.task(id:)` rather than a hand-rolled `Timer`/`asyncAfter`: SwiftUI cancels and restarts
        // the task whenever the id changes, which is exactly the behaviour wanted and exactly the
        // behaviour that is easy to get wrong by hand. The id is the notice's, not its kind, and
        // `raise` mints a fresh one every call — so re-raising the *same* message restarts the clock
        // instead of leaving a timer from the first raise to dismiss the second one early. When the
        // notice is cleared (by tap, by action, or by this task) the id goes nil, the task restarts,
        // finds nothing, and returns, so no stale deadline survives.
        .task(id: canvasManager.notice?.id) {
            guard let notice = canvasManager.notice else { return }
            // `UITestSeeds.noticeDurationOverride` is nil in every shipped build; a UI test that
            // has to *read* this banner asks for a longer one, because a self-dismissing view is a
            // race no `waitForExistence` timeout can win. See that property for the measurement.
            let seconds = UITestSeeds.noticeDurationOverride ?? notice.duration
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            // `Task.sleep` throws on cancellation and `try?` swallows it, so the flag is the only
            // thing that distinguishes "the wait finished" from "a newer notice replaced this one".
            guard !Task.isCancelled else { return }
            canvasManager.notice = nil
        }
        // The banner's twin, for the picture that goes with it (LASSO_FILL.md §7.2/§7.4). Same
        // argument, same shape: the model raises and stops, the presenter decides how long.
        //
        // This does *not* drive the fade — `SelectionOverlayView` runs that in Core Animation, which
        // is where a fade belongs. All this does is drop the manager's reference to a canvas-sized
        // image once it can no longer be seen, on the same deadline the overlay is already using, so
        // the two agree by construction rather than by a second constant.
        .task(id: canvasManager.lassoFillDiagnostic?.id) {
            guard canvasManager.lassoFillDiagnostic != nil else { return }
            try? await Task.sleep(nanoseconds: UInt64(LassoFillDiagnostic.duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            canvasManager.lassoFillDiagnostic = nil
        }
    }

    // MARK: - The bottom dock

    /// Everything that docks above the timeline, in one column.
    ///
    /// **One column rather than four independent overlays**, which is what this was until 2026-08-27:
    /// each docked bar was its own `VStack { Spacer(); bar.padding(.bottom, 100) }` in the ZStack, so
    /// any two that were up at once landed on exactly the same 100pt-from-the-bottom line and drew on
    /// top of each other. Select and Move already had an explicit rule making them exclusive (below);
    /// the effect bar and the text bar have no such rule and need none, because a column stacks what a
    /// pile of overlays would have hidden. A lassoed piece floating while a grade is being tuned is a
    /// reachable state, and it now reads as two bars rather than one bar with another underneath it.
    ///
    /// Ordered least-transient first, so the bar the artist is actively dragging a slider in is the one
    /// nearest their hand and the one that does not move when another arrives above it.
    /// The announced operation's indeterminate progress. Input is already blocked on the entire
    /// editor while preparing, independently of this scrim. No transition delays known blocking
    /// geometry work or leaves a partial fade frozen during the atomic landing.
    @ViewBuilder
    private var canvasResizeBusyOverlay: some View {
        if canvasManager.canvasUpdatePhase.isAnnounced {
            ZStack {
                Color.black.opacity(0.6)
                VStack(spacing: 14) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(1.3)
                    Text("Updating canvas…")
                        .font(.callout)
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 34)
                .padding(.vertical, 28)
                .background(Color.black.opacity(0.85))
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.12), lineWidth: 1))
            }
            .ignoresSafeArea()
            .accessibilityIdentifier("resizeCanvas.busyOverlay")
        }
    }

    @ViewBuilder
    private func bottomDock(width: CGFloat) -> some View {
        VStack(spacing: 10) {
            Spacer()

            // The effect knobs (`EffectSettingsBar`) — the owner's 2026-08-27 ask. **On screen whenever
            // the layer the artist is on is an effect layer** (TODO (118), the owner: *"Just have it be
            // there automatically when the effect layer is currently selected."*), and raised from a
            // compositor node's options menu for a node, which has no selected state to derive it
            // from; while a node's is up the layer rail that raised it stands down — see the rail's
            // own comment above.
            //
            // Keyed on the *resolved* grade, so the bar and the rail's suppression cannot disagree.
            // That matters: an undo of the pick that created the grade — or, on a node, choosing a
            // blend mode, which `setMixBlendMode` clears the effect for — takes the effect away while
            // the bar is open. The old rail version fell back to its own edit rows in that state; here,
            // a flag-driven bar would leave the rail suppressed with nothing on screen to bring it back.
            // **And it stands down while a piece is floating** — the Select panel's rule, for the
            // Duplicate Offset's Adjust Box (TODO (61) stage 6): the row raises the Move box over the
            // effect's copy, the box and its bar dock here, and the artist has to see the canvas to
            // drag on it. The presentation is suppressed and nothing else moves, so Done on the box
            // puts this bar straight back with the same grade's rows.
            if let editing = effectBeingEdited, !canvasManager.isAnyPieceFloating,
               !effectBarYieldsToToolPanel(editing) {
                EffectSettingsBar(
                    effect: editing.effect,
                    canvasManager: canvasManager,
                    liveEdit: canvasManager.liveEditState,
                    onChange: editing.onChange,
                    // **A tick is held, not written** (TODO (179)): the canvas redraws the whole frame
                    // from the held grade as fast as the device can, the slider shows it, and nothing
                    // else hears of it. The routing and every arm's write live in the model, not here
                    // (§2.26's five arms, `CanvasManager.commitHeldGrade`), and run once, at the lift.
                    // This file is not compiled into `PaintSoftwareUITests`, so a `switch` written in
                    // the view would be a decision the fast tier cannot see.
                    onParameterChange: { parameter, newValue in
                        canvasManager.holdEffectParameter(editing.target, parameter: parameter, value: newValue)
                    },
                    animatedChannelIDs: editing.animatedChannelIDs,
                    // The lift: what the gesture held is written once, as one step named for what it
                    // wrote (`commitHeldGrade`) — nothing before it wrote anything to bracket.
                    onEditEnded: { canvasManager.commitHeldGrade() },
                    // **The slider is §5's first recordable surface, and this line is all of what it
                    // implements** — KEYFRAMES.md §5 and the owner's 2026-09-09 ruling. The pencil
                    // landing is the trigger; whether that becomes a take is entirely the model's
                    // answer (`beginArmedTake`), including the refusal it says out loud when the
                    // control is a stepped field no curve can drive. This file is not compiled into
                    // `PaintSoftwareUITests`, so nothing here decides anything.
                    onSliderTouchDown: { parameter in
                        canvasManager.beginArmedTake(on: editing.target,
                                                     isRecordable: parameter.isScalarAnimatable)
                    },
                    // The recolour's eyedroppers arm the tool for *this* node's pairs (TODO (60)).
                    pickTarget: editing.target,
                    // The Duplicate Offset's box, over *this* node's copy (TODO (61) stage 6). The
                    // model decides whether one comes up and says so if not.
                    onAdjustBox: { canvasManager.beginEffectBoxMove(for: editing.target) },
                    // **A node's bar is a sub-menu of the options that raised it, so it can go Back to
                    // them or close them; an effect layer's is not a sub-menu of anything** — it is
                    // there because the layer is, and goes when the artist selects another.
                    onBack: editing.raisedFromRail ? { showingNodeEffectSettings = false } : nil,
                    onClose: editing.raisedFromRail ? { layerOptionsID = nil } : nil)
                .bottomDockCard(width: width)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // **The transform mode's knobs — TODO (64), the owner's ask read against the block just
            // above.** Duplicate Offset is a transform *effect* and its knobs already dock here; this
            // is the four transform *modes*' rows (Rotate, Parallax, Shake, Repeat) joining it, raised
            // by the "<Mode> Settings ▸" row `LayerOptionsPanel`/`FolderOptionsPanel` now show instead
            // of rendering the rows inline. Same stand-down while a piece floats, and for the identical
            // reason: the Move row above `transformModeSection` in the rail raises the authored pose's
            // own box through this exact mechanism (`beginContainerPoseMove` sets `floatingPiece`), so
            // without this guard the two bars would stack once an artist tapped Move with the settings
            // bar still open.
            if let editing = transformBeingEdited, !canvasManager.isAnyPieceFloating {
                TransformSettingsBar(
                    mode: editing.mode,
                    canvasManager: canvasManager,
                    target: editing.target,
                    onBack: { showingTransformSettings = false },
                    onClose: { layerOptionsID = nil })
                .bottomDockCard(width: width)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Add Text's settings, the second half of the same ask — *"Same for the add text menu, make
            // it the same type of menu."* It is still `activePanel == .text` and still opened from the
            // Actions menu's Add Text row; only the slot changed, from a 300pt dropdown under the top
            // toolbar to this. Nothing about touch arbitration moves with it: `CanvasTouchInputs.panel`
            // is handed the same `.text` it always was, and `ActivePanel`'s doc records that only
            // `.select` is a term in any of the fourteen gates.
            if activePanel == .text {
                TextSettingsPanel(canvasManager: canvasManager)
                    .frame(maxHeight: BottomDock.maxScrollHeight)
                    .bottomDockCard(width: width)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // **The gradient's settings — TODO (128)** — keyed on the model's own answer
            // (`gradientEdit`: a gradient is open for editing) and not on an `ActivePanel` case, the
            // stream bar's arrangement and for its reason: `canvasInteractionBegan`'s
            // `activePanel = .none` cannot close it on a two-finger pan, and touch arbitration is
            // untouched. The next canvas edit, tool change or undo settles the session, which is what
            // takes the card away. The Move bar wins while a piece floats, the Select panel's rule.
            if canvasManager.gradientEdit != nil, !canvasManager.isAnyPieceFloating {
                GradientSettingsPanel(canvasManager: canvasManager)
                    .bottomDockCard(width: width)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // **Interpolate mode's bar — TODO 191** (owner, Dec 5: *"the same type of menu that appears in the
            // move or select"*). On the dock while the mode is on, as one card: a tool panel the artist opens
            // over it (Select, Add Text, a gradient, a bar raised from the layer options) or a floating piece's
            // Move bar takes the dock and gives it back when it closes — the Select panel's rule — and a bar
            // that is there only because of the layer under the playhead (an effect layer's, a stream's)
            // gives the dock to it (`interpolateBarHasTheDock`).
            // **The picked sound clip's card — F4b** (FILM_AND_SOUND.md §3.3): volume and fades, keyed on the
            // model's own answer (`selectedSoundClipID`) like the gradient's. The artist picked the clip, so a
            // bar that is merely there (interpolate mode's, an effect layer's, a stream's) gives it the dock;
            // a tool panel opened since and a floating piece's Move bar take it (`soundCardHasTheDock`).
            if soundCardHasTheDock, let clipID = canvasManager.selectedSoundClipID {
                SoundClipBar(canvasManager: canvasManager, clipID: clipID)
                    .bottomDockCard(width: width)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if interpolateBarHasTheDock {
                InterpolateBar(canvasManager: canvasManager)
                    .bottomDockCard(width: width)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // The Move menu, keyed off whether anything is actually floating rather than off which
            // panel is open — tapping the canvas to commit, or Duplicate from the Select panel, both
            // surface it.
            //
            // **`isAnyPieceFloating`, not `floatingPiece != nil`.** Until 2026-08-22 this read the
            // raster piece alone, so a lassoed *vector* region — which is what Move does on the
            // default layer kind — came up with a transform box, six grips and no menu at all.
            if canvasManager.isAnyPieceFloating {
                MoveTransformBottomBar(canvasManager: canvasManager)
                    .bottomDockCard(width: width)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // **The stream bar — STREAM.md §5.7, and the first bar that appears because of what
            // layer the artist is standing on.** Keyed on the model's own answer
            // (`activeStreamCel`: the active layer's cel at the current frame holds a stream) and
            // not on an `ActivePanel` case, so `canvasInteractionBegan`'s `activePanel = .none` —
            // TODO (67)'s defect, which would otherwise close it on a two-finger pan — cannot reach
            // it. The Move bar wins while a piece floats, the Select panel's own rule.
            if let streamCel = canvasManager.activeStreamCel, !canvasManager.isAnyPieceFloating,
               !interpolateBarHasTheDock, !soundCardHasTheDock {
                StreamBar(canvasManager: canvasManager,
                          coordinator: canvasManager.streamCoordinator,
                          layerIndex: streamCel.layerIndex, celIndex: streamCel.celIndex,
                          element: streamCel.element)
                    .bottomDockCard(width: width)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // The Select tool's menu (Procreate reference) instead of a dropdown from the top toolbar,
            // so it never covers the upper canvas while lassoing.
            //
            // **It stands down while anything is floating** — owner, 2026-08-22: "when moving,
            // there should be an option menu on the bottom instead of still keeping the select
            // menu". The two dock at the same place and used to be able to be up at once.
            //
            // **Suppressing the presentation, not clearing `activePanel`**, and the difference is
            // the artist's place in their own tools: Select is still their open panel, so when the
            // piece bakes the menu comes back by itself rather than leaving them on a bare canvas
            // wondering which button they were last in. It also keeps this change out of the
            // touch-arbitration entirely — `CanvasTouchInputs.panel` is fed the same
            // `activePanel` it always was, so `CanvasTouchOwner`'s answer for every one of these
            // states is bit-for-bit what it was before (and the overlay was already not capturing:
            // `selectionOverlayIsCapturing` has required `!hasFloatingPiece && !hasVectorFloat`
            // since it was written).
            //
            // **A selected 3D figure takes the Select panel's place with the 3D bar** (FIGURE_3D.md §5.6): the
            // `editObjectTabs` hand-off, without the loop. `activePanel` stays `.select`, so closing it is still
            // one of the session's leave triggers.
            switch BottomDock.selectPlace(selectPanelOpen: activePanel == .select,
                                          pieceFloating: canvasManager.isAnyPieceFloating,
                                          scene3DSelected: canvasManager.scene3DSelection != nil) {
            case .selectPanel?:
                SelectPanel(canvasManager: canvasManager, activePanel: $activePanel)
                    .bottomDockCard(width: width)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            case .scene3DBar?:
                if let selection = canvasManager.scene3DSelection {
                    Scene3DBar(canvasManager: canvasManager, selection: selection)
                        .bottomDockCard(width: width)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            case nil:
                EmptyView()
            }
        }
        // A one-point marker on the dock's own bottom edge, **before** the padding below it so it
        // lands on the column rather than on the screen. SwiftUI containers are not accessibility
        // elements, so the column's frame is not otherwise queryable, and "the dock sits above the
        // timeline" is the whole feature — `OptionsPanelUITests` reads this against
        // `timeline.collapseButton`. Same device as `sizePreview.raiseCount` in the body above, and
        // for the same reason. It never takes a touch.
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.clear)
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("bottomDock.floor")
                .allowsHitTesting(false)
        }
        // **The timeline's top edge, not a constant** — TODO item (49), and the constant it replaces
        // was 100 against a timeline whose default is 250, so the dock started 150 points *inside*
        // the timeline and every drag of the grab handle buried it further. `timelineOccupiedHeight`
        // is what the timeline actually rendered at, and the Move menu is precisely the one an artist
        // has open while editing a Move's keyframes in the graph band underneath it.
        .padding(.bottom, BottomDock.dockInset(clearing: timelineOccupiedHeight, keyboardCovers: keyboardLift))
    }

    /// Which grade's bar is docked, and why — nil whenever the effect bar should not be on screen at
    /// all.
    ///
    /// **Two sources, and the rail is a different thing to each.** A node's grade is *raised* from the
    /// rail's options (`showingNodeEffectSettings`), so the rail stands down for it and Back puts it
    /// back. An effect layer's is *selected* (`CanvasManager.effectLayerOnBar`): the bar is there
    /// because the layer is current, which is why it needs no tap, no flag and no exit — and why the
    /// rail, which is how the artist picks another layer, must stay. A node the artist explicitly
    /// opened wins over the layer they happen to be on.
    private var effectBarTarget: KeyframeTarget? {
        if showingNodeEffectSettings, let id = layerOptionsID,
           canvasManager.folders.contains(where: { $0.id == id }) {
            return .folder(id: id)
        }
        return canvasManager.effectLayerOnBar
    }

    /// **An effect layer's bar gives the dock to a tool panel the artist opens over it** — Select,
    /// Add Text or an open gradient — or to interpolate mode's bar, and is back when that closes. Its bar is there because the layer is current,
    /// so unlike a node's it has no flow that closes it before another menu opens, and stacking it
    /// under a 150-point Select panel would put most of the canvas behind two cards. The two are
    /// exclusive in the dock, as the Move bar already makes them for a floating piece.
    private func effectBarYieldsToToolPanel(_ editing: EffectEditing) -> Bool {
        !editing.raisedFromRail
            && (toolPanelHasTheDock || interpolateBarHasTheDock || soundCardHasTheDock)
    }

    /// **Whether the picked sound clip's card is on the dock** (F4b): a clip is picked and neither a tool panel
    /// nor a floating piece has the dock.
    private var soundCardHasTheDock: Bool {
        canvasManager.selectedSoundClipID != nil && !canvasManager.isAnyPieceFloating && !toolPanelHasTheDock
    }

    /// Select, Add Text or an open gradient: a panel the artist opened, which a bar that is merely
    /// there — an effect layer's, interpolate mode's — gives the dock to.
    private var toolPanelHasTheDock: Bool {
        activePanel == .select || activePanel == .text || canvasManager.gradientEdit != nil
    }

    /// **Whether interpolate mode's bar is the card on the dock** (TODO 191): the mode is on and nothing
    /// the artist opened since has the dock — a tool panel, a bar raised from the layer options
    /// (`railStandsDown`) or a floating piece's Move bar.
    private var interpolateBarHasTheDock: Bool {
        canvasManager.isInterpolateMode && !canvasManager.isAnyPieceFloating && !toolPanelHasTheDock
            && !railStandsDown && !soundCardHasTheDock
    }

    /// The grade whose knobs are docked, and where an edit to it goes — nil whenever the effect bar
    /// should not be on screen at all.
    ///
    /// **`effectBarTarget` names the grade home and this resolves it**, with a guard that is
    /// load-bearing and was so before this moved: `storedEffect(of:)` is the layer's `layerEffect` —
    /// nil unless the layer carries one — so an undo that takes the grade away closes the bar rather
    /// than leaving knobs over a layer that no longer has one. A folder's reads `effect` directly,
    /// because §4.4 puts the grade straight on `LayerFolder`.
    private var effectBeingEdited: EffectEditing? {
        guard let target = effectBarTarget else { return nil }
        let frame = canvasManager.currentFrame

        guard canvasManager.storedEffect(of: target) != nil,
              let resolved = canvasManager.resolvedEffect(of: target, atFrame: frame) else { return nil }

        return EffectEditing(
            effect: resolved, target: target,
            // The **loose** predicate, deliberately: the marker means "a curve drives this slider", and
            // a curve whose keys happen to hold equal values still does. The strict one —
            // `listedAnimationChannelIDs` — is what the channel list uses, and the two are documented
            // apart on `AnimationCurve.isAnimated`.
            animatedChannelIDs: Set(canvasManager.curvedEffectChannelIDs(of: target)),
            raisedFromRail: target.isFolder,
            // Held like a slider's tick, and stored at the lift by `setStoredEffect`, which resolves
            // which of the two grade homes it goes to at write time — so a restack while the bar is
            // open cannot send the write to a neighbour, and the view holds no copy of that switch.
            onChange: { canvasManager.holdStoredEffect(target, $0) })
    }

    /// **The grade whose knobs are docked, at the playhead.**
    ///
    /// Showing the value at the playhead is KEYFRAMES stage 3a's first repair and it is not cosmetic.
    /// Until it, the bar read `layers[index].layerEffect` with **no frame**, so it showed the *stored*
    /// grade while the canvas rendered the *resolved-at-playhead* one and the two disagreed at every
    /// frame except where they happened to coincide. "A change at the playhead writes a key on the
    /// channel touched" is not implementable on top of a control that is not showing the value at the
    /// playhead.
    ///
    /// **The stored grade a slider write lands on is not carried here**, because slider writes do not
    /// go through this struct at all: `CanvasManager.applyEffectParameterEdit` re-reads it at write
    /// time, which is fresher than a copy taken when SwiftUI last evaluated a body and is on the side
    /// of the target boundary a logic test can reach.
    ///
    /// **The non-slider rows — colour, toggle, picker — still write a whole `Effect` through
    /// `onChange`, and that is knowingly a partial answer.** Such a write carries the resolved values
    /// of any animated channel into the stored base along with the field the artist actually changed.
    /// It is benign rather than merely tolerated: a channel's stored base is unobservable for as long
    /// as its curve exists, because `Effect.resolved` overwrites it at every frame. What it costs is
    /// that deleting a curve later falls back to a value from whichever frame a swatch was last
    /// touched, instead of to the number originally typed. Fixing it properly means a per-field write
    /// for the compound rows too, which is `EffectParameter.compound`'s identity-`write` problem and
    /// belongs with the colour channels §9 question 3 already owes an answer for.
    ///
    /// **`target` is what makes the two grade homes one path.** §2.21 rules that a folder's effect
    /// animates exactly as a layer's does, and stage 2b gave the folder its `effectTracks`, so the
    /// only thing that still differs between them is which setter a *value* write goes through. This
    /// carried an `Int?` layer index while that storage was being built, and the nil case meant "a
    /// folder cannot key" — the silent refusal §2.21 exists to prevent. It is gone.
    private struct EffectEditing {
        let effect: Effect
        let target: KeyframeTarget
        let animatedChannelIDs: Set<String>
        /// Whether this bar is a sub-menu of the rail's options, and so has a Back and a close.
        let raisedFromRail: Bool
        let onChange: (Effect) -> Void
    }

    /// **The mode whose knobs are docked, and where they act** — `effectBeingEdited`'s twin, TODO
    /// (64), one guard shorter: a transform mode has no "the grade was undone out from under the
    /// bar" case to cover, since `setTransformLayerMode` never clears a pose out from under a mode
    /// that was showing rows — only picking a *different* mode does, and that is this property
    /// re-evaluating against the new one, not a case to special-case. So this only has to ask whether
    /// the target has a pose at all, and whether that pose's mode is one with rows to show.
    private var transformBeingEdited: TransformEditing? {
        guard showingTransformSettings, let id = layerOptionsID else { return nil }
        // A layer, always: a folder poses nothing (TODO (71)) and its panel has no mode row.
        let target = KeyframeTarget.layer(id: id)
        guard let mode = canvasManager.transformLayerMode(of: target), mode != .move else { return nil }
        return TransformEditing(target: target, mode: mode)
    }

    private struct TransformEditing {
        let target: KeyframeTarget
        let mode: TransformLayerMode
    }

    /// **Whether the open panel is off screen only because a piece is floating** — the Select menu,
    /// or the effect or transform bar the layer options raised. Each stands down while the Move bar
    /// has the dock (`bottomDock`'s `isAnyPieceFloating` gates) and comes back by itself when
    /// the piece bakes, because `activePanel` — and with it `layerOptionsID` — was left alone
    /// (`SelectionAndMoveUITests.testTheMoveMenuReplacesTheSelectMenuWhileAPieceFloatsAndGivesItBack`,
    /// and `DuplicateOffsetUITests` for the effect bar's Adjust Box).
    ///
    /// A canvas touch must leave such a panel alone, and every touch on the Move box is one:
    /// `Coordinator.moveBoxTouchDown` sends `canvasInteractionBegan` so that a grip closes a
    /// top-bar dropdown still standing over the box (`c8b93c9`). Clearing `activePanel` there as well
    /// closed a panel the artist could not see, so the first drag of a lassoed piece silently cost
    /// them the Select menu they were in. What stays on screen during a float — a top-bar dropdown,
    /// the layer rail, the Text panel — still closes.
    private var openPanelIsStandingDown: Bool {
        guard canvasManager.isAnyPieceFloating else { return false }
        switch activePanel {
        case .select: return true
        case .layers: return railStandsDown
        default: return false
        }
    }

    /// Runs a notice's one-tap fix. These are the actions the modal alerts carried, kept verbatim:
    /// the banner buys back the interruption the alerts cost, and it would be a poor trade if it also
    /// took away the button that fixed the problem.
    private func performNoticeAction(_ notice: CanvasNotice) {
        switch notice.kind {
        case .noLayers:
            // A vector layer specifically, as the alert's "Add Vector Layer" did. The banner's label
            // is the shorter "Add Layer" because it sits inline in a sentence rather than in a button
            // row, but the layer it makes is the same one — this is the empty-document case, and a
            // vector layer is the one the rest of the app's defaults assume.
            canvasManager.addVectorLayer()
        case .hiddenLayer:
            let index = canvasManager.currentLayerIndex
            guard canvasManager.layers.indices.contains(index) else { break }
            // Flip only whichever switch(es) are actually off. Unconditionally toggling the layer's
            // own flag (the pre-§4.1 behavior) would do nothing when a group is what's hiding it —
            // worse, if the layer's own eye was already on it would switch it off, leaving the layer
            // just as invisible with one more thing now wrong.
            if !canvasManager.layers[index].isVisible {
                canvasManager.toggleLayerVisibility(layerIndex: index)
            }
            for folder in canvasManager.ancestorFolders(ofLayer: index) where !folder.isVisible {
                canvasManager.toggleFolderVisibility(folder.id)
            }
        case .noDrawingSurface, .scene3DNotDrawable, .nodeInputLimit, .historyUndo, .historyRedo, .nothingToPick, .nothingPaintedThere, .nothingEnclosed,
             .nothingWhollyInside, .nothingToSubtractFrom, .nothingTappedToSubtractFrom, .cannotMoveDerivedFrame, .cannotLiquifyDerivedFrame, .cannotEditDerivedSelection, .editShownOnRelease,
             .onlyPartOfAnAnimationGroup,
             .animationGroupNotAlone, .saveFailed, .resizeRefused, .flipRefused, .resizeResampled,
             .mergedAsPixels, .fillNeedsMoreMemory, .liquifyNeedsMemory, .fillsMended, .noFillGapsToMend,
             .fillMendingExceedsBudget, .drawingSourceUnavailable, .rasterStorageFull, .soundUnavailable, .videoBakeRefused, .videoTimingRefused, .repeatPeriodRefused, .streamBakeRefused,
             .poseBakeRefused, .bakeRefused, .bakedWithLeftovers, .mergeNeedsADrawingBelow,
             .recordingRefused,
             .recordingArmed, .animationGroupMembershipChanged, .animationGroupEditRefused,
             .keyframesCropped, .moveOutsideTransformBlock, .effectBoxOutsideBlock:
            // No action, and `CanvasNotice.actionTitle` returns nil for all of these, so the banner
            // never offers a button that would land here. Every case is spelled out rather than
            // defaulted so that adding a new kind is a compile error here, not a silent no-op.
            break
        }
        canvasManager.notice = nil
    }

    /// Whether a bar raised from the rail's options is up — a node's grade, or a transform mode's
    /// rows — so the rail stands down for it (`bottomDock`'s two `raisedFromRail` bars). An effect
    /// layer's bar is not one of these: it is there because the layer is selected, and the rail is how
    /// the artist selects another.
    private var railStandsDown: Bool {
        effectBeingEdited?.raisedFromRail == true || transformBeingEdited != nil
    }

    /// Whether the layer rail is on screen — what `activePanel` says, less the bars it stands down
    /// for. The expression has to mirror what is actually drawn, not what `activePanel` says.
    private var railIsOnScreen: Bool {
        activePanel == .layers && !railStandsDown
    }

    /// How much of the canvas's width the layer rail is occupying, so the notice can be centred in
    /// what is left instead of behind it; zero when the rail is closed, which is most of the time.
    ///
    /// The per-layer options menu that can open to the rail's left is deliberately *not* counted
    /// here: it is transient, it is only ever open while the artist is already looking at the panel,
    /// and reserving room for it would shove the notice well off-centre in the common case where it
    /// is shut. `dockClearance` counts it, because the dock is the thing that would cover it.
    private func layerRailClearance(canvasWidth: CGFloat) -> CGFloat {
        railIsOnScreen ? LayerRail.width(in: canvasWidth) : 0
    }

    /// **How much of the canvas's width the bottom dock must keep clear of** — the rail and, while
    /// one is open, the options panel hanging off its leading edge. Since TODO (118) an effect
    /// layer's bar is on screen *with* the rail rather than instead of it, and a 760-point card
    /// centred on the canvas would sit over the options panel's lower rows (Duplicate, Delete) and
    /// the rail's own — so the dock narrows and keeps to the rail's left instead.
    ///
    /// **Not while a piece floats.** Every other bar in the dock stands down for the Move bar
    /// (`bottomDock`'s `isAnyPieceFloating` gates), so it is the only card up, and it cannot narrow: its
    /// first row is 650-odd points of fixed controls. Squeezed to the room beside the rail it clips at
    /// both ends and Done — the control at the right end — is off the card, where a tap lands on the
    /// rail instead (`GraphEditorGestureUITests`, a Move raised from a transformation layer's options
    /// with the rail open). A bar that cannot narrow takes its width and overlaps the rail, as it did
    /// before the dock kept clear of it.
    private func dockClearance(canvasWidth: CGFloat) -> CGFloat {
        guard !canvasManager.isAnyPieceFloating else { return 0 }
        let rail = layerRailClearance(canvasWidth: canvasWidth)
        guard rail > 0, layerOptionsID != nil else { return rail }
        return rail + LayerRail.optionsSpacing + LayerRail.optionsWidth
    }

    /// The layer stack rail: just under half the screen wide, running the full height below the top
    /// toolbar, translucent so the artwork stays readable behind it. It stops short of the toolbar
    /// deliberately — covering it would put the panel on top of its own open/close button and the
    /// other tool buttons, leaving no way to dismiss it. The options menu for the tapped layer sits
    /// to its left.
    private var layerPanelRail: some View {
        GeometryReader { geometry in
            HStack(alignment: .top, spacing: LayerRail.optionsSpacing) {
                Spacer(minLength: 0)

                // `layerOptionsID` names either a layer or a folder — which options panel it opens
                // is resolved here rather than carried alongside the id, since only one is ever
                // shown at a time and both close the same way.
                if let layerOptionsID {
                    if canvasManager.folders.contains(where: { $0.id == layerOptionsID }) {
                        FolderOptionsPanel(canvasManager: canvasManager, folderID: layerOptionsID,
                                           showingEffectSettings: $showingNodeEffectSettings) {
                            self.layerOptionsID = nil
                        }
                        .underBottomDockCards()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    } else {
                        LayerOptionsPanel(canvasManager: canvasManager, layerID: layerOptionsID,
                                          showingTransformSettings: $showingTransformSettings) {
                            self.layerOptionsID = nil
                        }
                        .underBottomDockCards()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }

                LayerPanel(canvasManager: canvasManager, optionsLayerID: $layerOptionsID)
                    .frame(width: LayerRail.width(in: geometry.size.width))
                    .frame(maxHeight: .infinity)
                    .underBottomDockCards()
                    .background(Color.black.opacity(0.62))
                    .overlay(Rectangle().frame(width: 1).foregroundColor(Color.white.opacity(0.12)), alignment: .leading)
            }
            .padding(.top, Self.topToolbarClearance)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .ignoresSafeArea(edges: .bottom)
        .animation(.easeInOut(duration: 0.18), value: layerOptionsID)
    }

    /// Height reserved for the top toolbar so the rail never sits on top of it.
    private static let topToolbarClearance: CGFloat = 56

    /// How tall a dropdown may grow, by what it holds.
    ///
    /// A number rather than "fill the space", and that is the structural limit worth stating: this
    /// card is positioned inside a `ZStack` with a 60-point top inset and the timeline claims the
    /// bottom of the same stack, so a panel told to fill would run under it. The stack's own height
    /// is not available here — the `GeometryReader` that has it wraps the toolbar/timeline column,
    /// not this branch — so making the menu grow to *exactly* the room available would mean moving
    /// the panel inside that reader, which changes the layout of every other dropdown. The tallest
    /// clears the timeline at its default height on every iPad this runs on.
    private enum DropdownHeight {
        /// Every menu without a long list: about six rows of the brushes menu.
        static let menu: CGFloat = 420
        /// **The brushes menu gets more, and the owner asked for it**: *"The select brush menu could be
        /// a bit bigger … or at least extended downwards so I can see more brushes."* About eleven
        /// rows, which is what their reference has on screen at once.
        static let brushes: CGFloat = 640
        /// The colour picker's own measure of how much it needs.
        static let colour = ColorPickerPanel.dropdownHeight
    }

    private var panelMaxHeight: CGFloat {
        switch activePanel {
        case .brush, .eraser, .liquify: return DropdownHeight.brushes
        case .color: return DropdownHeight.colour
        default: return DropdownHeight.menu
        }
    }

    /// Which side of the toolbar the open menu's icon lives on, so the dropdown lands under it. The
    /// gallery/actions icons are leading; brush/fill/layers/color are trailing.
    private var panelAlignment: Alignment {
        switch activePanel {
        // Actions/Add/Settings' icons are on the leading side, next to Gallery/Select/Move;
        // brush/fill/layers/colour are trailing.
        case .actions, .add, .settings:
            return .topLeading
        default:
            return .topTrailing
        }
    }

    @ViewBuilder
    private var brushEditorLayer: some View {
        if let editing = brushEditing {
            BrushEditorScreen(canvasManager: canvasManager,
                              library: canvasManager.brushLibrary,
                              spec: editing,
                              onClose: { brushEditing = nil })
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var panelView: some View {
        switch activePanel {
        case .none:
            EmptyView()
        case .actions:
            ActionsMenu(canvasManager: canvasManager)
        case .add:
            AddMenu(canvasManager: canvasManager, activePanel: $activePanel)
        case .settings:
            SettingsMenu(canvasManager: canvasManager)
        case .select:
            EmptyView() // Select's UI is the bottom bar, shown whenever the tool is engaged — see above.
        case .move:
            EmptyView() // Move's UI is the floating bottom bar, shown whenever a piece is active — see above.
        case .layers:
            EmptyView() // Rendered by `layerPanelRail`, which needs the full-height layout.
        case .brush:
            BrushSettingsPanel(canvasManager: canvasManager,
                               onEditBrush: { brushEditing = BrushSettingsPanel.spec })
        case .eraser:
            EraserSettingsPanel(canvasManager: canvasManager,
                                onEditBrush: { brushEditing = EraserSettingsPanel.spec })
        case .liquify:
            LiquifySettingsPanel(canvasManager: canvasManager,
                                 onEditBrush: { brushEditing = LiquifySettingsPanel.spec })
        case .color:
            ActiveColourPicker(canvasManager: canvasManager, brush: canvasManager.brushColorState,
                               text: canvasManager.textSettings)
        case .fill:
            FillSettingsPanel(canvasManager: canvasManager)
        case .text:
            EmptyView() // Add Text's settings are a bottom bar as of 2026-08-27 — see `bottomDock`.
        // Interpolate has no case here: its options are a popover on the timeline's own interpolate
        // button (`AnimationTimeline.interpolateButton`), not a top-toolbar dropdown.
        }
    }
}

/// **The top toolbar's colour panel** — the picker over `CanvasManager.activeEditColor`: `activeEditColor`,
/// not `brushColor`, because while a text session is live this panel is that session's colour picker, which
/// is what makes `TopToolbar.toggle`'s no-bake conditional mean anything.
///
/// A host of its own so it can observe the two colours (`BrushColorState`, `TextSettings`, TODO (179)): the
/// panel follows the colour when something else moves it — the eyedropper picking off the canvas while it is
/// open (`ColorPickerPanel`'s `onChange`) — and a tick of the picker re-evaluates this panel, not the editor.
private struct ActiveColourPicker: View {
    @ObservedObject var canvasManager: CanvasManager
    @ObservedObject var brush: BrushColorState
    @ObservedObject var text: TextSettings

    var body: some View {
        ColorPickerPanel(color: $canvasManager.activeEditColor,
                         eyedropperMode: $canvasManager.eyedropperMode,
                         canvasManager: canvasManager)
    }
}
