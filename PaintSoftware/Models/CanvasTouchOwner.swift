import Foundation

// MARK: - Who owns a canvas touch

/// The one place that answers "who owns this canvas touch".
///
/// **Why this type exists.** A single one-finger touch on the canvas was arbitrated by fourteen
/// independent decisions spread over three unrelated UIKit mechanisms — recognizer `isEnabled`, view
/// `isUserInteractionEnabled`, and `hitTest` overrides — each of which spelled its own predicate over
/// the same four inputs (`selectedTool`, `activePanel`, `floatingPiece`, the active layer's state),
/// and a fifth question (what the two-finger gestures waited on) read three of them back out. Four
/// defects trace to that arrangement, three of them inside one week:
///
///  * 2026-08-22 — the pick tool was dead with the Select panel open. The eyedropper's recognizer
///    consulted `activePanel`; the selection overlay's gate never consulted `selectedTool`; **the
///    touch was owned by nobody.** Fixed by one shared property, `isEyedropperArmed`, which is this
///    idea applied exactly once.
///  * 2026-08-22 (`30e38e3`) — dragging a smart shape's outline drew a stroke, because
///    `ShapeOverlayView.hitTest` claimed the handles and declined everything else. A different
///    mechanism, the same class of defect.
///  * 2026-08-17 — the eyedropper picked a colour **and** painted, because `shouldInteract`'s tool
///    clause was a hand-maintained `!= .fill` list. `Tool.paintsOnCanvas` was the fix, and is the
///    shape this file copies.
///
/// **What makes it structural rather than sloppy, and why the function takes a value.**
/// `activePanel` is `@State` on `DrawingView`, while `selectedTool` and `floatingPiece` live on
/// `CanvasManager`. *No single object can see all four inputs*, which is why no single function
/// could be written before this one. So this one reaches for nothing: it takes `CanvasTouchInputs`
/// explicitly, which is what lets `activePanel` stay where it is — `@State` on the view, mirrored to
/// the coordinator, exactly as before — and what makes the whole answer testable headlessly. The
/// decision moved; the state did not. Same argument as `Tool.paintsOnCanvas`, one clause larger.
///
/// **Scope: one finger, and the arbitration only.** Two-finger navigation is deliberately not an owner
/// here: it is never gated by tool, panel, floating piece or layer state, and `CanvasTouchCore` decides
/// it, and whether a touch may draw at all, from the touches.
///
/// **Where the fourteen live now.** Each is one property on `CanvasTouchInputs`, named after its
/// site, and the site is one line that reads it:
///
/// | mechanism | site | property |
/// |---|---|---|
/// | recognizer `isEnabled` | `reconcileLayers` catch-all | `catchAllIsEnabled` |
/// | | `updateActiveLayerAndTool` eyedropper | `eyedropperPressIsEnabled` |
/// | | `updateActiveLayerAndTool` text | `textPressIsEnabled` |
/// | | `updateActiveLayerAndTool` primed object | `placementPressIsEnabled` |
/// | | `updateActiveLayerAndTool` fill | `fillPressIsEnabled` |
/// | | `updateActiveLayerAndTool` Move-box commit | `moveBoxCommitIsEnabled` (added 2026-08-22) |
/// | `isUserInteractionEnabled` | `reconcileLayers`' `shouldInteract` | `activeHostIsInteractive` |
/// | | `updateSelectionOverlay` | `selectionOverlayIsCapturing` |
/// | | `updateFloatingOverlay` | `floatingOverlayIsInteractive` |
/// | | `updateShapeOverlay` | *producer* — `isShapeInAdjustableState`, see below |
/// | | `updateTransformOverlay` | *producer* — `ObjectTransformOverlayView.isActive`, see below |
/// | `hitTest` | all four overlays | *producers* — `claimsTouch(at:)` → `CanvasTouchChrome` |
///
/// **The seven marked *producer* are inputs to this type rather than consumers of it, and saying so
/// is more honest than forcing them.** A `hitTest` override answers two questions at once — *is this
/// touch mine* and *which of my subviews is hit* — and only the first is arbitration; that half is
/// `claimsTouch(at:)`, and `CanvasView.Coordinator.canvasChrome(at:)` asks the four of them to build
/// `chrome`. The two overlay-activation gates depend on state none of the four inputs can see
/// (`shapeGestureActive` and `resolvedShape`; `activeCelIsInBetween` and whether the cel has a
/// vector), which is exactly why `chrome` is handed in rather than derived.
///
/// **`contenders(in:)` is the interesting half, and since 2026-08-22 it is only half the answer.**
/// Two mechanisms can still be *offered* one touch: every container-mounted recognizer carries
/// `cancelsTouchesInView = false`, and a recognizer attached to an ancestor still receives a touch
/// that a descendant's `hitTest` claimed. What changed is that they no longer both *act*. Each of the
/// six container recognizers now asks `owner(in:)` before it does anything and stands down when the
/// answer is not itself — the rule the owner settled on that day: **whatever chrome the artist
/// actually grabbed wins, and the tool underneath does not also fire.** `contenders(in:)` still
/// returns everything the gates offer the touch to, because that is what the fourteen gates say;
/// `actors(in:)` is what actually happens, and it is never more than one.
enum CanvasTouchOwner: String, CaseIterable, Hashable {
    /// The active layer's own `StrokeGestureRecognizer`, inside its `LayerHostView`. The stroke, the
    /// erase, and the smart-shape gesture that grows out of holding one still.
    case activeLayerStroke

    /// `SelectionOverlayView`, capturing a new selection because the Select panel is open.
    case selectionOverlay

    /// `SelectionOverlayView` again, but borrowed by the fill tool's lasso mode. A different action
    /// from the same view, so a different owner: one ends in a `Selection`, the other in a fill.
    case lassoFill

    /// The fill tool's `fillTapRecognizer` — flood mode only; lasso mode is `.lassoFill`.
    case fillPress

    /// The eyedropper's `eyedropperTapRecognizer`.
    case eyedropper

    /// The text tool's `textTapRecognizer`, which places a new box.
    case textPress

    /// The placement tool's `placementPressRecognizer`: the press that starts a primed object and
    /// the drag that sizes it (TODO (149)).
    case placementPress

    /// `FloatingPieceOverlayView`. **A total claim**: it is pinned to the whole container, has no
    /// `hitTest` override, and goes interactive the moment a piece is floating, so every touch
    /// inside the canvas is its — including the tap-outside that commits the piece.
    case floatingPiece

    /// `ShapeOverlayView`, on a touch that landed on a pending shape's handle or its outline.
    case shapeOverlay

    /// `TextOverlayView`, on a touch that landed in a live text box or on its move band.
    case textOverlay

    /// `TextTransformOverlayView`, on a touch that landed on one of a live text box's grips.
    case textTransformOverlay

    /// `ObjectTransformOverlayView`, on a touch that landed on the Move box's grips or its interior
    /// — a vector layer mid-transform, or a lassoed vector piece floating.
    case objectTransformOverlay

    /// `PuppetOverlayView`, on a touch that landed on a pin or inside the piece while Puppet is the Move's
    /// mode (TODO 12): it drops, drags or removes a pin. **Pins first, then §5.12's tap-away** — the box's
    /// grips are down in Puppet (no rotate handle, no corners), so the touch inside the piece is the pins'
    /// and the touch outside it is still `.moveBoxCommit`'s — or, over a raster piece (P3), the floating
    /// overlay's own tap-away (`.floatingPiece`), the pins being raised above it.
    case puppetPins

    /// **The 3D view** (FIGURE_3D.md §5.6, §5.8): with the Move tool's session live on a 3D layer, a tap picks another
    /// object (on empty paper it lets a tapped joint go and never leaves) and a one-finger drag orbits the free view
    /// (`Scene3DTouchView`). The Pencil acts as a finger here.
    case scene3DView

    /// **A handle of the selected 3D object** (FIGURE_3D.md §5.3, §5.8; owner Q5, Q16): a joint dot (a drag poses, a
    /// tap selects the joint), a tapped joint's ring (turns that angle) or the gizmo's arrows, rings and centre (move
    /// and turn the object) — the same view as `.scene3DView` (`Scene3DTouchView`), a different action, so a different
    /// owner, as `.lassoFill` is from `.selectionOverlay`. Reached through `CanvasTouchChrome.scene3DHandle`.
    case scene3DHandle

    /// The tap **away** from that same Move box, which settles it — `moveBoxCommitRecognizer` on the
    /// container.
    ///
    /// **A different action from the same feature, so a different owner**, exactly as `.lassoFill` is
    /// a different owner from `.selectionOverlay`: one drags the box, the other puts it down. They are
    /// two *mechanisms* as well as two actions — `ObjectTransformOverlayView` claims only its own
    /// grips (that is what keeps two-finger pan alive while the box is up), so the tap that lands
    /// anywhere else cannot reach it and rides a container recognizer instead.
    ///
    /// **It exists because a vector float had no tap-away commit at all**, which is the asymmetry the
    /// owner settled on 2026-08-22: `FloatingPieceOverlayView` covers the whole container and commits
    /// a *raster* piece the moment you tap outside it, while the 122 reachable input combinations that
    /// reach this state on a vector layer were owned by nobody — the touch did nothing and said nothing.
    ///
    /// **Last in the precedence**, which is the deliberate difference from the raster piece: it takes
    /// the touches that used to do nothing, and leaves every gesture that already worked alone. The
    /// argument is written out where the append is.
    case moveBoxCommit

    /// `catchAllTapRecognizer` — the touch the canvas cannot act on, which exists to *say so*
    /// ("no layers", "this layer is hidden", "a value layer holds no pixels") rather than swallow it.
    case catchAllNotice

    /// Nobody claims this touch, and nothing tells the artist why. **This is exactly the state the
    /// 2026-08-22 pick-tool bug was in**, which is why it is a named case a test can assert on
    /// rather than a fallthrough.
    ///
    /// **No reachable state produces it any more**, and the case is kept precisely so a test can say
    /// that: `CanvasTouchOwnerLogicTests.testNoReachableTouchIsOwnedByNobody` walks the whole space
    /// and asserts the empty set. Deleting it would turn "the canvas went silent" back into a
    /// fallthrough nothing can assert on.
    case nobody
}

// MARK: - The inputs, stated

/// What the active layer is, as far as owning a touch is concerned.
///
/// **Kind only — whether it is on screen is a separate input.** Three distinctions and no more,
/// because these are the three the fourteen gates make of a layer's *kind*. Visibility is
/// `CanvasTouchInputs.activeLayerIsOnScreen`, and the two axes are deliberately not folded together:
/// `reconcileLayers` decides `host.isHidden` from visibility and `host.isUserInteractionEnabled`
/// from `shouldInteract`, which never consults visibility, so a hidden `.value` layer and a hidden
/// `.vector` layer answer the gates differently from a hidden `.raster` one. A single enum with a
/// `.hidden` case cannot say which kind is hidden, and both ways of resolving that lose a state the
/// app can actually be in: fold a hidden value layer into `.hidden` and `shouldInteract` wrongly
/// goes true for a host nothing can reach; fold it into `.noDrawingSurface` and the catch-all stops
/// raising "this layer is hidden". Two axes cost one `Bool` and lose neither.
enum CanvasActiveLayer: String, CaseIterable, Hashable {
    /// No layers at all, or `currentLayerIndex` parked out of range — `deleteLayer` leaves it at -1
    /// when the last layer goes, so this is a real running state and not only an empty document.
    case none

    /// A `.value` layer: `Layer.hasNoDrawingSurface`. Neither of its modes holds pixels for a stroke
    /// to land in.
    case noDrawingSurface

    /// A 3D layer (`LayerKind.scene3D`): no drawing surface, like `noDrawingSurface`. Move can open
    /// a live 3D view here (§5.8).
    case scene3D

    case vector
    case raster

    /// The touch-relevant kind of the layer a `LayerKind?` describes; `nil` means "no layers, or
    /// `currentLayerIndex` parked out of range", which is `.none`.
    ///
    /// **Here rather than inline in `CanvasView.Coordinator.canvasTouchInputs()`, where it was
    /// written, because it is a correspondence between two model enums and a `View` file is the one
    /// place it cannot be checked.** `canvasTouchInputs()` is the function that *gathers* the shared
    /// answer's inputs, and it lives in a `View` file, so nothing in the fast tier can link it — the
    /// failure that would follow from gathering one of these wrongly (a gate reads the shared value,
    /// the value is wrong, the canvas goes dead) is precisely what this type exists to prevent, and
    /// it is the half of the arrangement a logic test cannot reach. This mapping was the only part
    /// of that gathering with a decision in it; moving it leaves eight one-line field reads that a
    /// reader can check by eye, and puts the exhaustive `switch` — the one that makes a fourth
    /// `LayerKind` answer at compile time — where the enum it answers for lives.
    init(kind: LayerKind?) {
        switch kind {
        case nil:
            self = .none
        case .value, .transform:
            // `Layer.hasNoDrawingSurface` is `!kind.holdsPixels`; switching on the kind rather than
            // asking the property is what made the fourth `LayerKind` answer here at compile time,
            // and will make a fifth.
            self = .noDrawingSurface
        case .scene3D:
            self = .scene3D
        case .vector:
            self = .vector
        case .raster:
            self = .raster
        }
    }

    var exists: Bool {
        switch self {
        case .none: return false
        case .noDrawingSurface, .scene3D, .vector, .raster: return true
        }
    }

    /// `Layer.hasNoDrawingSurface`, restated over the states this enum keeps apart.
    var hasNoDrawingSurface: Bool {
        switch self {
        case .noDrawingSurface, .scene3D: return true
        case .none, .vector, .raster: return false
        }
    }
}

/// Which live overlay chrome the touch landed on, or `.none` for plain canvas.
///
/// **This is the position-dependent half of the arbitration, made explicit.** Five `hitTest`
/// overrides each claim a small target and decline everything else; whether they claim *this* touch
/// is a question about where the finger is, which no amount of state can answer. So the caller
/// answers it — by asking the overlays, exactly as `handleTextPress` already does — and hands the
/// answer in. `30e38e3` was a defect in precisely this half: the shape overlay claimed the handles,
/// declined the outline, and the outline drag became a stroke.
enum CanvasTouchChrome: String, CaseIterable, Hashable {
    /// Plain canvas: no overlay's `hitTest` claimed this point.
    case none
    /// `ShapeOverlayView.target(at:)` answered — a handle, or the pending shape's outline.
    case shapeHandleOrOutline
    /// `TextOverlayView.hitTest` answered — inside a live text box, or on its move band.
    case textBoxOrBand
    /// `TextTransformOverlayView.handle(at:)` answered — one of the box's grips.
    case textHandle
    /// `ObjectTransformOverlayView.target(at:)` answered — a Move grip, or the box's interior.
    case transformBoxOrHandle
    /// `PuppetOverlayView.claimsTouch(at:)` answered — a pin, or the inside of the piece in Puppet.
    case puppetPinOrPiece
    /// `Scene3DTouchView.claimsTouch(at:)` answered — a joint dot, a joint's ring or a gizmo handle of the selected 3D
    /// object (FIGURE_3D.md §5.3, §5.8). They are drawn only while the session is live and the view takes touches.
    case scene3DHandle

    /// The overlay that owns a touch on this chrome. Exhaustive, no `default:`: a sixth overlay that
    /// learns to claim a target has to say who that makes the owner.
    var owner: CanvasTouchOwner? {
        switch self {
        case .none: return nil
        case .shapeHandleOrOutline: return .shapeOverlay
        case .textBoxOrBand: return .textOverlay
        case .textHandle: return .textTransformOverlay
        case .transformBoxOrHandle: return .objectTransformOverlay
        case .puppetPinOrPiece: return .puppetPins
        case .scene3DHandle: return .scene3DHandle
        }
    }
}

/// Everything the fourteen gates read, in one value.
///
/// Taken as a struct rather than read off `CanvasManager` because **no object can see all of it**:
/// `panel` is `@State` on `DrawingView` and the rest is on the manager. That is the whole reason
/// this is a value type and the function is `static`.
///
/// **The gathering is not covered by the fast tier, and saying so is more honest than a test that
/// pretends otherwise.** Everything below this line is exhaustively tested headlessly; the function
/// that *fills it in* — `CanvasView.Coordinator.canvasTouchInputs(chrome:)` — is in a `View` file,
/// and View files are not compiled into the UI-test target (the reason `ActivePanel` had to move out
/// of `TopToolbar.swift` for this type to exist at all). So a field gathered from the wrong property
/// would answer every test in `CanvasTouchOwnerLogicTests` correctly and still take the canvas out.
/// Three things stand in for the test that cannot be written, and none of them is a substitute for
/// reading those eight lines when one is added:
///
///  * the only part of the gathering with a decision in it is `CanvasActiveLayer.init(kind:)`, which
///    is here and is tested (`testALayersKindMapsToTheKindTheGatesMakeOfIt`);
///  * three of the eight fields are exercised end-to-end by named XCUITests —
///    `SelectionAndMoveUITests.testTheEyedropperPicksWhileTheSelectPanelIsOpenAndHandsTheLassoBack`
///    covers `tool` and `panel` through the gates that read them, and
///    `testEnteringTextModeClosesTheSelectPanelSoTextsOwnGuardCannotBite` covers `panel` against
///    `textPressIsEnabled`;
///  * the remaining four (`fillMode`, `hasFloatingPiece`, `hasVectorFloat`, `activeLayerIsOnScreen`)
///    are covered only by whatever XCUITest happens to exercise the feature they belong to. **That is
///    the live gap.** Closing it properly means the gathering moving somewhere the test target can
///    link, which is a change to where `activePanel` lives and is not this refactor.
struct CanvasTouchInputs: Hashable {
    var tool: Tool
    var fillMode: FillMode
    var panel: ActivePanel
    /// `CanvasManager.floatingPiece != nil` — a raster Move/Duplicate piece.
    var hasFloatingPiece: Bool
    /// `CanvasManager.vectorFloat != nil` — a lassoed vector region floating (LASSO_MOVE.md).
    /// **A different input from `hasFloatingPiece`, and the asymmetry between them is a live
    /// defect** — see `CanvasTouchOwnerLogicTests`' conflict table.
    var hasVectorFloat: Bool
    var activeLayer: CanvasActiveLayer
    /// `isLayerEffectivelyVisible(currentLayerIndex)` — the layer's own switch *and* every enclosing
    /// folder's (§4.1). `reconcileLayers` sets `host.isHidden = !this`, and UIKit delivers no touch
    /// to a hidden view, so this is a gate in its own right — one that `shouldInteract` never
    /// mentions because it is applied through a different property one line above it.
    ///
    /// **Kept apart from `activeLayer` on purpose.** The host can be `isUserInteractionEnabled` and
    /// invisible at the same time, and that combination is what `transformDependencyIsUnresolvable`
    /// is about. See `CanvasActiveLayer`'s own comment for why one enum cannot carry both.
    var activeLayerIsOnScreen: Bool
    var chrome: CanvasTouchChrome
    /// **A 3D object is selected** (FIGURE_3D.md §5.6): a live `Scene3DSession`. The one input two fingers are
    /// arbitrated by (`navigationTarget`). Normalised: only a visible 3D layer has one.
    var scene3DSelected: Bool

    init(tool: Tool,
         fillMode: FillMode = .flood,
         panel: ActivePanel = .none,
         hasFloatingPiece: Bool = false,
         hasVectorFloat: Bool = false,
         activeLayer: CanvasActiveLayer = .raster,
         activeLayerIsOnScreen: Bool = true,
         chrome: CanvasTouchChrome = .none,
         scene3DSelected: Bool = false) {
        self.tool = tool
        self.fillMode = fillMode
        self.panel = panel
        self.hasFloatingPiece = hasFloatingPiece
        self.hasVectorFloat = hasVectorFloat
        self.activeLayer = activeLayer
        // Normalised rather than stored as given: a layer that does not exist is not on
        // screen, and letting the value type hold that pair would be the same class of
        // mistake as the collapsed enum this axis replaced.
        self.activeLayerIsOnScreen = activeLayer.exists && activeLayerIsOnScreen
        self.chrome = chrome
        // Whatever panel is open: the session is the Move tool's (FIGURE_3D.md §5.8), and a panel opened over it
        // does not put the figure down.
        self.scene3DSelected = scene3DSelected && activeLayer == .scene3D && self.activeLayerIsOnScreen
    }
}

// MARK: - The fourteen gates, each restated once

extension CanvasTouchInputs {
    /// `activePanel == .select`. **The only distinction any gate makes over `ActivePanel`** — every
    /// one of the fourteen spells `== .select` or `!= .select` and ignores the other nine cases.
    /// Named so that the enumeration in the tests proves that rather than assuming it.
    var selectPanelIsOpen: Bool { panel == .select }

    /// Whether an armed eyedropper — rather than the Select overlay — owns the canvas's single
    /// touch. **The Select panel is deliberately absent from this**, and that absence is the
    /// owner's bug of 2026-08-22 ("the pick tool does not work when the lasso select tool is
    /// selected").
    ///
    /// There is no `.select` case in `Tool`: Select is a *panel*, so opening it leaves
    /// `selectedTool` at whatever it was, and arming the eyedropper does not close it. The two
    /// sites that read this used to disagree about who that left in charge —
    /// `updateActiveLayerAndTool` suppressed the eyedropper's recognizer on `activePanel != .select`
    /// while `updateSelectionOverlay` never consulted `selectedTool` at all — so with the panel up
    /// the recognizer was off *and* the overlay was still eating the touch, and the pick was dead
    /// with nothing left to re-enable it.
    ///
    /// `Tool.eyedropper` is why the eyedropper wins rather than the overlay: it is momentary, and
    /// the artist "reaches for this one in the middle of doing something else", which is exactly
    /// what picking a colour mid-lasso is. It hands back the instant the pick resolves —
    /// `leaveEyedropper` restores the previous tool, this goes false, and the overlay resumes
    /// capturing with the Select panel still open, so the lasso carries on in the new colour.
    ///
    /// **Both sites read this one property**, so they cannot end up both live (two recognizers
    /// racing for the tap) or both dead (the bug). The `floatingPiece` clause is kept for the
    /// same reason: false here hands the touch to the floating overlay, which is what the
    /// `selectionOverlayIsCapturing` term already does — the alternative spellings each leave
    /// one of the two combinations unowned. Reaching that state needs a door the app does not
    /// currently have (`SideToolbar.eyedropperButton` bakes a floating piece via
    /// `commitAllInteractiveState()` *before* `selectEyedropper()`, and it is the only caller),
    /// which is why this is a guard rather than a behaviour —
    /// `testArmingTheEyedropperBakesAFloatingPieceRatherThanRacingIt` is what pins the bake.
    ///
    /// **This comment moved here from `CanvasView.Coordinator` when the gates were converted**, for
    /// the rule the conversion followed: a comment that explains a decision lives where the decision
    /// is, and the decision is now made once, here.
    var isEyedropperArmed: Bool { tool == .eyedropper && !hasFloatingPiece }

    /// Move can open a 3D session over any previously selected tool. Until the session closes
    /// its handles and free view take those touches, just as Select takes them for its loop.
    private var toolGestureIsSuspended: Bool { selectPanelIsOpen || scene3DSelected || hasFloatingPiece }

    /// Whether the fill tool's lasso mode currently owns the selection overlay's lasso gesture.
    ///
    /// The Select panel wins the tie: it is the overlay's own tool, and a selection drag begun there
    /// must not turn into a fill because the fill tool happens to be the last one picked in the
    /// toolbar. A floating piece takes priority over both, exactly as it does for the plain
    /// selection — the same guard `fillPressIsEnabled` uses.
    var isLassoFilling: Bool {
        tool == .fill && fillMode == .lasso && !toolGestureIsSuspended
    }

    /// `reconcileLayers`' `shouldInteract`, verbatim — the layer host's and its stroke view's
    /// `isUserInteractionEnabled`.
    ///
    /// **It does not consult visibility, and that is not an oversight in the restatement — it is
    /// what the code says.** Visibility is applied one line up as `host.isHidden`, a different
    /// mechanism, which is why `activeHostReceivesTouches` exists below and why the two differ.
    var activeHostIsInteractive: Bool {
        activeLayer.exists
            && tool.paintsOnCanvas
            && !selectPanelIsOpen
            && !hasFloatingPiece
            && !hasVectorFloat
            && !activeLayer.hasNoDrawingSurface
    }

    /// Whether a touch can actually reach the active layer's stroke recognizer: interactive *and*
    /// on screen. The two halves come from two different mechanisms and disagree whenever the active
    /// layer is hidden with a paint tool selected.
    var activeHostReceivesTouches: Bool { activeHostIsInteractive && activeLayerIsOnScreen }

    /// `updateSelectionOverlay`'s `overlay.isCapturingGestures`, verbatim.
    /// Select has its ordinary loop until Move takes the layer live.
    var selectionOverlayIsCapturing: Bool {
        isLassoFilling
            || (selectPanelIsOpen && !hasFloatingPiece && !hasVectorFloat && !isEyedropperArmed
                && !scene3DSelected)
    }

    /// **`Scene3DTouchView` takes the touch** (FIGURE_3D.md §5.6, §5.8): a 3D session live on the active layer (the
    /// Move tool's door), nothing floating and the pick not armed.
    var scene3DViewIsCapturing: Bool {
        scene3DSelected && !hasFloatingPiece && !hasVectorFloat && !isEyedropperArmed
    }

    /// **Where two fingers' pan and pinch go** (FIGURE_3D.md §5.6, the one change to `CanvasTouchCore`'s promise):
    /// the selected figure's free view, or the canvas. Chosen from one input, never from the tool or the panel.
    var navigationTarget: CanvasTouchCore.NavigationTarget { scene3DSelected ? .scene3DView : .canvas }

    /// `FloatingPieceOverlayView.update` — `isUserInteractionEnabled = newPiece != nil`, on a view
    /// pinned to the whole container with no `hitTest` override.
    var floatingOverlayIsInteractive: Bool { hasFloatingPiece }

    /// The fill tool's flood press. Not per-layer, so it does not live behind the tool-settings
    /// cache in `updateActiveLayerAndTool` and stays in sync every call. Suspended while Select is
    /// engaged or a piece is floating, so the fill tool's press cannot race the Selection/Move
    /// overlays' own gestures — and suspended in lasso mode too, where the selection overlay's pan
    /// is the gesture that matters and this recognizer would otherwise apply a flood fill at the
    /// point the loop started.
    ///
    /// **The assignment used to sit below a `guard` this predicate does not restate, and that was a
    /// defect rather than a simplification.** The eyedropper's and the text tool's gates were
    /// written *above* `guard canvasManager.layers.indices.contains(...)`; the fill's was written
    /// below it, along with `guard let host`. So with no layers — or on a pass where the active
    /// layer's host had not been built yet — the fill recognizer was never re-evaluated and kept
    /// whatever value it last held, which is why Fill on a fresh document with no layers was
    /// completely silent. This property states the answer the gate *means*, and the conversion moved
    /// the assignment up beside the other two.
    var fillPressIsEnabled: Bool {
        tool == .fill && fillMode == .flood && !toolGestureIsSuspended
    }

    /// `eyedropperTapRecognizer.isEnabled`. **Above the active-layer guard, unlike the fill's
    /// twin**: the eyedropper reads the composite rather than writing a layer, and with no layers at
    /// all the composite is still a picture — the paper — so a pick there is meaningful where a fill
    /// would have nowhere to land.
    var eyedropperPressIsEnabled: Bool { isEyedropperArmed }

    /// The text tool's placement tap. It needs no active-layer check — `beginTextSession` asks
    /// `Tool.textUnavailableReason` about the layer's kind, which is the one place that question is
    /// answered — but it is suspended while Select is engaged or a piece is floating for the fill's
    /// reason: those overlays own the canvas's single-touch gestures while they are up.
    ///
    /// **This is not the eyedropper's 2026-08-22 bug wearing a different hat, and the reason is a
    /// call order two files away.** `AddMenu.addTextRow` — the only door into text mode —
    /// follows `enterTextMode()` with `$activePanel.toggleSettingsPanel(.text)`, so arriving in the
    /// tool is itself what closes the Select panel, and the two clauses of this guard cannot both be
    /// true through it. The asymmetry with the eyedropper is real rather than an oversight: the
    /// eyedropper is armed *while* Select is already open, so arming it is the artist's most recent
    /// word; text is a mode you enter and then choose to open Select on top of, and there Select is
    /// theirs. `SelectionAndMoveUITests.testEnteringTextModeClosesTheSelectPanelSoTextsOwnGuardCannotBite`
    /// pins the order.
    var textPressIsEnabled: Bool { tool == .text && !toolGestureIsSuspended }

    /// The primed object's press-and-drag. Suspended while Select is engaged or a piece is floating,
    /// for the fill's and the text tool's reason — those overlays own the canvas's single-touch
    /// gestures while they are up — **and while the vector Move box is up, which the fill's and the
    /// text tool's are not and which is the difference that matters here**: Move is entered *after*
    /// priming (it is a toggle, not a tool, so `selectedTool` stays `.place`), and the tap away from its
    /// box has to settle the box before a placement lands on a cel the float has lifted ink out of.
    /// The object stays primed through it, so the next pen-down places it.
    var placementPressIsEnabled: Bool {
        tool == .place && !toolGestureIsSuspended && !hasVectorFloat
    }

    /// `reconcileLayers`' `needsCatch`, verbatim: no layers, the active layer not effectively
    /// visible, or the active layer holding no pixels — **except a 3D layer on screen while the 3D view
    /// takes the touch** (FIGURE_3D.md §5.6). There the touch did something, and the catch-all's
    /// `canvasInteractionBegan` closes every open panel: a tap on the figure should only select it. A hidden 3D layer keeps the
    /// notice, as a hidden layer does behind the loop.
    var catchAllIsEnabled: Bool {
        (!activeLayer.exists || !activeLayerIsOnScreen || activeLayer.hasNoDrawingSurface)
            && !(scene3DViewIsCapturing && activeLayerIsOnScreen)
    }

    /// Whether the catch-all would actually *say* anything. `handleCatchAllTap` asks
    /// `Tool.paintsOnCanvas` before raising a notice — the path exists to explain why a touch that
    /// would have drawn did not, and the fill and the eyedropper are not owed an explanation.
    var catchAllRaisesNotice: Bool { catchAllIsEnabled && tool.paintsOnCanvas }

    /// Whether the vector Move box is on screen — **the fifteenth gate, and the one (j) needed.**
    ///
    /// `updateTransformOverlay`'s one remaining arm, restated: a lassoed or whole-cel piece floating.
    /// It had a second, `isVectorTransforming && activeLayer == .vector && activeLayerIsOnScreen`,
    /// and the asymmetry between the two — the float's arm never consulted visibility, the
    /// whole-layer arm did — used to be documented here as deliberate. The whole-layer arm is gone
    /// with the transform it drove (TODO item (12) stage 2); what its visibility term asked is not.
    ///
    /// **Ruled: a Move box may be up on a hidden layer, and it is the float's arm that is right.**
    /// A float is a *lift* — `beginVectorLassoMove`/`beginVectorWholeCelMove` suppress the moved ids
    /// out of the layer's own render and hold the only copy of them in `VectorFloat` — so the box is
    /// not decoration over content the artist cannot see, it is the handle on content that is
    /// currently out of the document. Adding the visibility term would make a hidden layer's grips
    /// stop claiming touches (`chrome == .transformBoxOrHandle` reaches
    /// `.objectTransformOverlay` only while the box is up), which is a *lift the artist can no longer
    /// grab*: the same shape `rasterizeLayer`'s float-settle line calls "silent artwork loss", one
    /// affordance further out. The whole-layer arm could afford the check precisely because it lifted
    /// nothing — the flag going false left the cel whole — so its rule does not transfer.
    ///
    /// The tap *away* is not affected either way: `.catchAllNotice` precedes `.moveBoxCommit` in
    /// `contenders(in:)`, so on a hidden layer a touch off the box already says "this layer is
    /// hidden" rather than settling silently, which is the better of the two answers and is what the
    /// float's arm has always done.
    /// `CanvasTouchOwnerLogicTests.testAMoveBoxStaysUpOnAHiddenLayerBecauseTheLiftIsStillOutOfTheDocument`
    /// pins it, and `isReachable` no longer has an asymmetry to cite.
    var moveBoxIsUp: Bool { hasVectorFloat }

    /// `moveBoxCommitRecognizer.isEnabled` — the state-only half, which is all a recognizer gate can
    /// read.
    var moveBoxCommitIsEnabled: Bool { moveBoxIsUp }

    /// Whether *this* touch is the tap-away that settles the box: the box is up, and the finger did
    /// not land on it. A touch on the box is a drag, and `.objectTransformOverlay` already owns it.
    var moveBoxCommitsThisTouch: Bool {
        moveBoxCommitIsEnabled && chrome != .transformBoxOrHandle && chrome != .puppetPinOrPiece
    }
}

// MARK: - The answer

extension CanvasTouchOwner {
    /// Every mechanism this touch is offered to, most specific first. **The first of them acts and
    /// the rest stand down** — see `actors(in:)`, which is the shorter answer.
    ///
    /// The list has exactly two tiers, and the split is a fact about UIKit rather than a taste:
    ///
    ///  * **Views.** UIKit hands a touch to exactly *one* view, so the moment an overlay's `hitTest`
    ///    claims the point every other view is out — the layer host underneath (`30e38e3`), and the
    ///    two container-sized ones, `SelectionOverlayView` and `FloatingPieceOverlayView`. That is
    ///    why they sit inside the `chrome == .none` arm. It is true only because the claiming overlay
    ///    is *above* those two in the view stack, which is not automatic: `CanvasView.updateUIView`
    ///    orders its `update…` passes so that it is, and says so where they are ordered.
    ///  * **Container-mounted recognizers.** Each sets `cancelsTouchesInView = false` and is attached
    ///    to an ancestor of every overlay, so a claim above them takes nothing away — they are
    ///    offered the touch as well, and each one's handler asks `owner(in:)` and returns when the
    ///    answer is not itself. Before 2026-08-22 only `handleTextPress` did, and the other four
    ///    firing under a grabbed grip is the whole of defect (i).
    static func contenders(in i: CanvasTouchInputs) -> [CanvasTouchOwner] {
        var result: [CanvasTouchOwner] = []

        if let chromeOwner = i.chrome.owner { result.append(chromeOwner) }

        if i.chrome == .none {
            // A total claim over the container: pinned to the whole thing, no `hitTest` override.
            if i.floatingOverlayIsInteractive { result.append(.floatingPiece) }

            if i.scene3DViewIsCapturing { result.append(.scene3DView) }

            if i.selectionOverlayIsCapturing {
                result.append(i.isLassoFilling ? .lassoFill : .selectionOverlay)
            }

            if i.activeHostReceivesTouches { result.append(.activeLayerStroke) }
        }

        if i.eyedropperPressIsEnabled { result.append(.eyedropper) }
        if i.fillPressIsEnabled { result.append(.fillPress) }
        // `handleTextPress`' own guard, kept as a `contenders` exemption rather than folded into the
        // precedence: on the two text chromes the placement tap is not merely outranked, it is
        // *wrong* — tapping into your own text would commit it and open a fresh box — and the
        // difference shows up the moment something else is the owner.
        if i.textPressIsEnabled, i.chrome != .textBoxOrBand, i.chrome != .textHandle {
            result.append(.textPress)
        }
        if i.placementPressIsEnabled { result.append(.placementPress) }
        if i.catchAllRaisesNotice { result.append(.catchAllNotice) }

        // **Last, deliberately — it takes the touch nobody else wanted.**
        //
        // A raster float outranks every tool because `!hasFloatingPiece` is written into
        // `fillPressIsEnabled`, `isEyedropperArmed`, `textPressIsEnabled` and
        // `selectionOverlayIsCapturing`, and the obvious way to make a vector float "behave like a
        // raster one" is to put this at the front and let the same four stand down. That would settle
        // rows the owner did not rule on and would take away gestures that work today — a lasso fill
        // while a piece floats, a lasso *selection* drawn while a whole-layer Move is engaged, which
        // is how the artist gets from Move to a lasso move. The ruling (j) is about touches that
        // currently do **nothing and say nothing**, and putting this last claims exactly those: the
        // 122 combinations `testNoReachableTouchIsOwnedByNobody` used to list, and not one more.
        if i.moveBoxCommitsThisTouch { result.append(.moveBoxCommit) }

        return result
    }

    /// Whether this mechanism stands down when `owner(in:)` names somebody else.
    ///
    /// True for the six recognizers mounted on the container, each of which now opens its handler
    /// with that question. False for every *view*, and not because a view is privileged: a view is
    /// only ever offered a touch UIKit already decided was its, so it is always the owner when it is
    /// a contender at all — `testEveryContenderAfterTheFirstStandsDown` is what holds that
    /// to be true rather than assumed.
    ///
    /// **The one thing this cannot express is a touch on the *raster* Move box**, because that box
    /// has no `CanvasTouchChrome` case of its own — `.floatingPiece` is a single total claim covering
    /// the box and the tap-away alike. Its tap-away commit does ask the owner; its box drags do not,
    /// and do not need to, since nothing else is offered a touch on the box. Giving the raster box a
    /// chrome case would let this model say so at point granularity, and is the obvious next
    /// tidying — it is not needed for either rule settled here.
    var yieldsToTheOwner: Bool {
        switch self {
        case .eyedropper, .fillPress, .textPress, .placementPress, .catchAllNotice, .moveBoxCommit:
            return true
        case .activeLayerStroke, .selectionOverlay, .lassoFill, .floatingPiece,
             .shapeOverlay, .textOverlay, .textTransformOverlay, .objectTransformOverlay, .puppetPins, .scene3DView,
             .scene3DHandle, .nobody:
            return false
        }
    }

    /// **What actually happens to this touch.** One mechanism, or none.
    ///
    /// The owner acts; every contender behind it that `yieldsToTheOwner` stands down. Anything left
    /// beside the owner is a second thing acting on one touch — defect (i) — and
    /// `CanvasTouchOwnerLogicTests.testNoReachableTouchHasMoreThanOneActor` walks the whole space
    /// asserting there is none.
    static func actors(in i: CanvasTouchInputs) -> [CanvasTouchOwner] {
        let offered = contenders(in: i)
        guard let owner = offered.first else { return [] }
        return offered.filter { $0 == owner || !$0.yieldsToTheOwner }
    }

    /// The single mechanism entitled to act on this touch.
    ///
    /// **Six handlers read this, and that is the settling of the conflict rows.** This function and
    /// the precedence in `contenders(in:)` used to be deliberately ahead of their callers — written
    /// as the proposal for how the rows should be settled, with a note to delete them if they were
    /// settled some other way. On 2026-08-22 the owner settled them exactly this way: *whatever
    /// chrome the artist actually grabbed wins, and the tool underneath does not also fire.* So
    /// `handleFillPress`, `handleEyedropperPress`, `handleTextPress`, `handlePlacementPress`,
    /// `handleCatchAllTap` and `handleMoveBoxCommit` each open with `owner(in:) == <its own case>`,
    /// which is one line apiece and is why the settling was one line apiece.
    ///
    /// **A bespoke guard per site is the shape that produced the defect**, so the precedence is the
    /// one place the answer is chosen. Reading down `contenders(in:)`'s appends is reading the
    /// ruling: chrome first; then the container-sized views; then each tool's own recognizer; then
    /// the catch-all notice, which explains a touch nobody took and so must not speak over one
    /// somebody did; and last the Move box's tap-away, which takes what is left.
    static func owner(in i: CanvasTouchInputs) -> CanvasTouchOwner {
        contenders(in: i).first ?? .nobody
    }
}

// MARK: - What each tool brings of its own

extension Tool {
    /// The container-mounted recognizer this tool owns, or nil when its canvas touch goes to the
    /// active layer's stroke view instead.
    ///
    /// **Exhaustive, with no `default:`, for the reason `Tool.paintsOnCanvas` is** — that property
    /// replaced a hand-maintained `!= .fill` exclusion list that adding `.eyedropper` to the enum did
    /// not grow, and the owner reported the result on 2026-08-17. A tool added after this cannot
    /// repeat it: it will not compile until it names its recognizer or says it has none.
    ///
    /// The two answers are complementary by construction — a tool with a recognizer here is a tool
    /// `paintsOnCanvas` returns false for, and `CanvasTouchOwnerLogicTests` asserts that rather than
    /// trusting it.
    func canvasRecognizerOwner(fillMode: FillMode) -> CanvasTouchOwner? {
        switch self {
        case .pen, .pencil, .eraser, .liquify:
            return nil
        case .fill:
            switch fillMode {
            case .flood: return .fillPress
            case .lasso: return .lassoFill
            }
        case .eyedropper:
            return .eyedropper
        case .text:
            return .textPress
        case .place:
            return .placementPress
        }
    }
}
