import SwiftUI
import Combine
import UIKit
import os

// CanvasManager is decomposed across `CanvasManager+*.swift` files, each an `extension
// CanvasManager` holding one subsystem's methods. Deliberately NOT split into separate service
// objects: every view binds straight to the `@Published` properties below, and re-homing them
// behind child objects would mean rewriting all of those bindings or hand-maintaining forwarding
// plus manual `objectWillChange` re-publishing for dozens of properties.
//
// So: **all stored state stays declared here**, on the class — extensions cannot declare stored
// properties, so the extension files hold only functions.
//
// One mechanical consequence: `private` in Swift is scoped to the *file*, not the type, so a
// member an extension file calls cannot be `private` here — such members are `internal` (no
// keyword) instead, which does not widen anything past module scope.
final class CanvasManager: ObservableObject {
    /// The full working canvas size, *including* any padding margin — everything downstream
    /// (buffers, container bounds, fill, thumbnails, fit-to-screen, persistence) keys off this. The
    /// artwork rect is derived as this inset by `canvasPadding` on every side.
    @Published var canvasSize: CGSize? {
        didSet { if canvasSize != oldValue { Self.sizeTheMemoryManager(for: canvasSize) } }
    }

    /// What the memory manager holds back for this canvas (SCHEDULER_DESIGN.md §3): the answers' reserve
    /// — one picture, a layer's render — and the ring's
    /// floor, one half-level frame, so a bake can never take the last frame a step would show.
    private static func sizeTheMemoryManager(for size: CGSize?) {
        let picture = size.map { CompositorBudget.textureBytes(for: $0) } ?? 0
        MemoryBudget.shared.reserveForAnswers(pictureBytes: picture)
        MemoryBudget.shared.setFloor(picture / 4, for: DecodedFrameRing.defaultBudgetName)
    }

    /// Light-grey drawable margin (in canvas pixels) around the artwork, adjustable from the Actions
    /// menu (default 0). Folded into `canvasSize` — real drawable canvas, not a visual-only border —
    /// so the artwork rect is `canvasSize` inset by this amount. Changed only via
    /// `setCanvasPadding`, which resizes every buffer to keep existing content centred.
    @Published var canvasPadding: CGFloat = 0

    /// TODO (133) — whether the padding is drawn **over** the artwork's ink (the default) or under it.
    /// On, the margin covers anything drawn into it, so the artwork's edge is always the edge of the
    /// grey and a stroke across it cannot hide it; off, ink drawn into the margin shows over the grey.
    /// Display only: nothing in a render or an export reads it — the export's own "Include Padding"
    /// decides what a file carries. A property of the document beside `canvasPadding`, saved with it.
    @Published var isPaddingOnTop: Bool = true

    /// The largest coordinate a canvas dimension may reach — **memory-bound, not format-bound.**
    /// TODO.md item (8)'s signed 16-bit quarter-pixel sample coordinate addresses
    /// -8192.0...+8191.75 (a span of 16383.75 pt, not 16384), so the *format* can still carry a
    /// canvas up to `formatExtentCeiling` (16383) without clamping a quarter-pixel inside the
    /// artwork on two edges. That is not this bound's value on any device seen so far: a 16383²
    /// canvas crashed on a single brushstroke on the owner's own iPad (9th generation, `iPad12,1`,
    /// 3 GB) — TODO.md item (31) — which is what first pinned this at a memory-derived number.
    ///
    /// **TODO.md item (86): a function of the running device, not a literal.** The owner: *"No part
    /// of this program should be specifically tuned for this ipad only... running the paint app on a
    /// better ipad or another device should not necessarily limit the canvas size to 6k, only
    /// whatever is best."* `6000` was real for the one iPad item (31) measured (PERFORMANCE.md §15),
    /// but it was still a literal — this reads the *running* device's own memory instead, the same
    /// way `CompositorBudget.textureBudgetBytes` already does for the GPU scratch pool and
    /// `UndoHistory.maxCostBytes` already does for undo.
    ///
    /// **The cost model — PERFORMANCE.md §22.2's `PlaybackProbe` measurement**, the worst ordinary
    /// case this bound has to leave room for: a *graded* document (a blend mode, so the sandwich
    /// engages — `SandwichRecipe.compositeHalves`'s three canvas-sized buffers) mid-stroke,
    /// `phys_footprint` peak above an at-rest baseline. Three points, all MEASURED:
    ///
    /// | extent | graded working set |
    /// |---|---|
    /// | 6000² | 1089 MiB |
    /// | 7000² | 1811 MiB |
    /// | 8192² | 2363 MiB |
    ///
    /// `gradedWorkingSetBytes(atExtent:)` is the least-squares line through those three in
    /// canvas-*pixel-count* (not extent — the cost is areal): **≈42.25 bytes/px − 288.6 MiB.** The
    /// negative intercept is not a rounding error to fold away: the decoded-frame ring was
    /// off above ~4900² when these were taken, and all three measured points already sit past that
    /// line, so the fit is pricing the *post-ring* regime, which grows a little slower than a strict
    /// `bytes/px` line because a smaller working set's own share of the (now-absent) ring is not
    /// there to add back in. `CanvasGeometryLogicTests` pins the fit against these three rows
    /// directly, so the two cannot drift apart.
    ///
    /// **The margin.** `gradedWorkingSetBudgetFraction` (0.63) is how much of the device's own memory
    /// budget the fit may predict before the bound backs off — the same shape of decision §15.5 made
    /// (leave the majority of the ceiling free for whatever the fit does not price: the document's
    /// other layers, undo history, UIKit, the OS) sized against this fit directly rather than against
    /// an *un*-graded number with the sandwich bolted on afterward, which is what made the old
    /// literal's own derivation (PERFORMANCE.md §15.3) 2.7× too pessimistic for a bare document — see
    /// §15.6. Solved for the extent whose fitted cost is exactly that fraction of the budget, then
    /// rounded down to `maxCanvasExtentRoundingStep` (250 px) so the number reads like a decision
    /// rather than a computation, and clamped to `formatExtentCeiling` at the top (no amount of
    /// memory buys past the coordinate format) and `minimumCanvasExtent` at the bottom (a device
    /// reporting an implausible budget still gets a canvas that opens).
    ///
    /// **On the reference iPad's own MEASURED 1850 MiB ceiling (PERFORMANCE.md §15.5) this reproduces
    /// 6000 exactly** — the number item (31)/(86) already shipped, not a new one — and a device with
    /// twice the budget gets 8000, not 12000: the fit's own fixed term means the relationship is not
    /// linear in the budget. `CanvasGeometryLogicTests` pins both.
    ///
    /// **Where the live number comes from** — `deviceMemoryBudgetBytes`, below: `os_proc_available_memory()`
    /// on a real device (the same call `CompositorBudget.hasHeadroom` already reads), falling back to
    /// the reference iPad's own 1850 MiB when that reads 0 — the simulator and the fast test tier,
    /// where the concept does not apply at all (`CompositorBudget`'s own doc comment says why), so a
    /// document opened there sizes exactly as it does on that iPad rather than on whatever Mac
    /// happens to be hosting the run. That fallback is *not* "tuned for this iPad" in the sense the
    /// owner ruled against: on every real device it is never read, because `os_proc_available_memory()`
    /// never answers 0 there.
    ///
    /// Still nearly 3x the owner's own working canvas in each dimension (2048x1024,
    /// PERFORMANCE.md §1) on the reference iPad, so nothing they actually do is bound by it, and only
    /// more room opens up on anything better.
    ///
    /// **The single named home for this bound** — TODO.md item (13) asked for one, and this is still
    /// it. `canvasPaddingRange` below and `CanvasSizePickerView.maxDimension` both read this rather
    /// than spelling a number a second time.
    static var maxCanvasExtent: CGFloat { maxCanvasExtent(deviceMemoryBudgetBytes: deviceMemoryBudgetBytes) }

    /// The rule above **as a function of its argument, so a test can ask what a device with any given
    /// budget would get while running on a Mac** — `CompositorBudget.textureBudgetBytes(physicalMemory:)`'s
    /// split, applied here. `maxCanvasExtent` is this rule applied to the machine it is running on.
    /// **Non-positive is a floor, not "no signal"** — that substitution belongs to
    /// `deviceMemoryBudgetBytes` below, which is the one place a real 0 (the simulator's
    /// `os_proc_available_memory()`) means "ask the reference device instead" rather than "this
    /// device has no room." A pure function that quietly swapped in a whole other device's number for
    /// a bogus argument would make its own floor unreachable by construction.
    static func maxCanvasExtent(deviceMemoryBudgetBytes: Double) -> CGFloat {
        guard deviceMemoryBudgetBytes > 0 else { return minimumCanvasExtent }
        let allowance = gradedWorkingSetBudgetFraction * deviceMemoryBudgetBytes
        let pixelsSquared = (allowance - gradedWorkingSetFixedBytes) / gradedWorkingSetBytesPerPixel
        guard pixelsSquared > 0 else { return minimumCanvasExtent }
        let raw = CGFloat(pixelsSquared.squareRoot())
        let stepped = (raw / maxCanvasExtentRoundingStep).rounded(.down) * maxCanvasExtentRoundingStep
        return min(formatExtentCeiling, max(minimumCanvasExtent, stepped))
    }

    /// The per-pixel term of `gradedWorkingSetBytes(atExtent:)`'s fit — see `maxCanvasExtent`'s own
    /// doc comment for the three measured points and why the intercept below is negative.
    static let gradedWorkingSetBytesPerPixel: Double = 42.2487950095
    /// The fixed term of the same fit, in bytes (≈ −288.6 MiB).
    static let gradedWorkingSetFixedBytes: Double = -302_586_909
    /// PERFORMANCE.md §22.2's graded-document `phys_footprint` fit, at `extent²` canvas pixels.
    static func gradedWorkingSetBytes(atExtent extent: Double) -> Double {
        gradedWorkingSetBytesPerPixel * extent * extent + gradedWorkingSetFixedBytes
    }
    /// How much of the device's own memory budget the fit above may predict before the bound backs
    /// off — see `maxCanvasExtent`'s own doc comment.
    static let gradedWorkingSetBudgetFraction: Double = 0.63
    /// `maxCanvasExtent` rounds down to this so the number reads like a decision.
    static let maxCanvasExtentRoundingStep: CGFloat = 250
    /// A device reporting an implausible (or overridden-to-zero) budget still gets a canvas this big.
    static let minimumCanvasExtent: CGFloat = 1024
    /// TODO.md item (8)'s own format ceiling — see `maxCanvasExtent`'s own doc comment.
    static let formatExtentCeiling: CGFloat = 16383
    /// PERFORMANCE.md §15.5's own MEASURED number for the reference iPad — the fallback used only
    /// where the running process has no real signal at all (see `deviceMemoryBudgetBytes` below).
    static let referenceDeviceMemoryBudgetBytes: Double = 1850 * 1024 * 1024

    /// Forces `deviceMemoryBudgetBytes` to a fixed value, for a test. `nil` (the default) reads the
    /// process's own signal. A dedicated seam rather than reusing
    /// `MemoryBudget.shared.availableOverrideBytes`: that one is a live valve, read mid-composite
    /// and meant to model memory pressure changing *during* a session; this is the device's overall
    /// ceiling, read once per canvas decision, and a test arming one must not silently perturb the
    /// other. Restored to `nil` in `tearDown`, exactly as suites already do for `Compositor.backend`.
    static var deviceMemoryBudgetOverrideBytes: Double?

    /// `os_proc_available_memory()` — the same call `CompositorBudget.hasHeadroom` already reads —
    /// or the reference iPad's own measured ceiling where that answers 0: the simulator and the fast
    /// test tier, where the concept does not apply at all.
    static var deviceMemoryBudgetBytes: Double {
        if let deviceMemoryBudgetOverrideBytes { return deviceMemoryBudgetOverrideBytes }
        let available = os_proc_available_memory()
        return available > 0 ? Double(available) : referenceDeviceMemoryBudgetBytes
    }

    /// Base upper bound for `canvasPadding` on an ordinary canvas — 1024 pt per side, raised from 512
    /// by TODO.md item (13).
    static let canvasPaddingBaseUpperBound: CGFloat = 1024

    /// Clamp range for `canvasPadding`; the Actions-menu slider mirrors it.
    ///
    /// **Not `static` any more** — the bound depends on the *live* canvas, shrinking as it approaches
    /// `maxCanvasExtent` so `canvasSize` (which already includes padding, see that property's doc
    /// comment) can never exceed it: `min(canvasPaddingBaseUpperBound, (maxCanvasExtent -
    /// artworkExtent) / 2)`. `k = 2` because `setCanvasPadding` adds `2 * delta` to each dimension —
    /// padding is per side. `artworkExtent` is `canvasSize` inset by the padding *already applied*
    /// (`canvasSize` minus twice the current `canvasPadding`), not `canvasSize` itself, or the padding
    /// already on the canvas would be subtracted from the budget twice. Uses the larger of width/height
    /// so a non-square canvas (the owner's own 2048x1024 baseline) is bounded by whichever dimension is
    /// closer to the limit — `setCanvasPadding` grows both dimensions by the same `delta`.
    var canvasPaddingRange: ClosedRange<CGFloat> {
        guard let canvasSize else { return 0...Self.canvasPaddingBaseUpperBound }
        let artworkExtent = max(canvasSize.width, canvasSize.height) - 2 * canvasPadding
        let budgetBound = (Self.maxCanvasExtent - artworkExtent) / 2
        let upper = max(0, min(Self.canvasPaddingBaseUpperBound, budgetBound))
        return 0...upper
    }

    @Published var projectName: String = "Untitled"
    var projectID: UUID = UUID()
    var projectURL: URL?
    /// What this document's own saves have put in the package at `projectURL`, per cel — the store's
    /// memo for cloning unchanged cel payloads. Reopened pixel sources already own compressed
    /// backings, so even their first save avoids raster/baked reencoding. Only `ProjectStore` reads
    /// or writes this ledger, on its own queue.
    let packageLedger = ProjectStore.PackageLedger()

    /// What the load of this document could not read, or empty for the ordinary case — a new project,
    /// or one that opened whole. Set once by `ProjectStore.assemble` and never mutated after.
    ///
    /// Not `@Published`: nothing observes it. The banner is raised by `ContentView` at the moment a
    /// save is attempted rather than by a view watching this, because the artist should be asked when
    /// there is a decision to make, not the instant a damaged project appears on screen — at which
    /// point there is nothing to decide and nothing at risk.
    var loadDamage = ProjectLoadDamage()

    /// Whether the artist has already answered the damaged-save banner for this document.
    ///
    /// **In memory, for the life of this `CanvasManager`, and deliberately not persisted.** Save
    /// Anyway rewrites the package without the unreadable entries, so the *next* load of this project
    /// reports clean and there is nothing left to ask — the document heals itself and a stored flag
    /// would have nothing to do. Cancel leaves the damage on disk, and asking again next time is
    /// correct, because the artist declined to decide. See `SaveDamageGate`.
    var damagedSaveAnswered = false

    @Published var layers: [Layer] = [] { didSet { noteStructureWrite() } }
    @Published var folders: [LayerFolder] = [] { didSet { noteStructureWrite() } }
    @Published var viewPresets: [ViewPreset] = [] { didSet { noteStructureWrite() } }
    /// -1 means no view preset is active (all layers visible in their natural state).
    @Published var activeViewPresetIndex: Int = -1 { didSet { noteStructureWrite() } }

    /// Every animation group in the document, in creation order — KEYFRAMES.md §2.11 and §3.4.
    /// Elements reference these by id (`VectorElement.animationGroupID`); a cel's `transformTracks`
    /// hold the geometry, keyed by `TransformChannelID`.
    ///
    /// Document-level so a group can span layers, and empty until the artist keyframes a Move, so it
    /// costs a project that never animates nothing.
    @Published var animationGroups: [AnimationGroup] = [] { didSet { noteStructureWrite() } }

    /// **Every interpolation guide in the document** (INTERPOLATION_V2 §12 R4), each keyed by the span it
    /// shapes. Document-level because a guide belongs to the span — every in-between between its two keys
    /// follows it — not to one in-between's recipe. Empty until the artist draws one.
    @Published var interpolationGuides: [InterpolationGuide] = [] { didSet { noteStructureWrite() } }

    /// **One entry behind `selectionAnimationGroup`** — see that accessor for the three gates in front
    /// of it and why it needs a memo at all. Here rather than in `AnimationGroupMembership.swift`
    /// because a Swift extension cannot declare stored properties, which is the same reason
    /// `structureUndoDepth` lives in this file.
    ///
    /// **Deliberately not `@Published`.** It is derived from published state and it is written from a
    /// getter a SwiftUI body calls, so publishing it would invalidate the view that is mid-evaluation.
    var selectionAnimationGroupMemo: SelectionAnimationGroupMemo?

    /// The memo behind `selectionStyle` (`CanvasManager+SelectionEdit.swift`) — TODO (42). Here for
    /// `selectionAnimationGroupMemo`'s two reasons, one line up: a Swift extension cannot declare a
    /// stored property, and publishing a value a SwiftUI body writes would invalidate the view that is
    /// mid-evaluation.
    var selectionStyleMemo: SelectionStyleMemo?

    /// The selection edit in progress — one drag of the Select panel's Colour, Size or Opacity, from
    /// `beginSelectionEdit` to its commit or cancel (`CanvasManager+SelectionEdit.swift`). Nil between
    /// drags. Not `@Published`: every tick already publishes through `celContentChangedOutsideStroke`,
    /// and the readout reads this on the pass that publish causes.
    var selectionEdit: SelectionEditSession?

    /// The gradient panel's session — from Edit Gradient (or Add → Linear Gradient) to the next canvas
    /// edit, tool change or undo (`CanvasManager+FillObjects.swift`). Nil when no gradient is being
    /// edited. **`@Published`, unlike `selectionEdit`**, because the dock's gradient card is keyed on
    /// it: the card is there because a gradient is open, not because of an `ActivePanel` case.
    @Published var gradientEdit: GradientEditSession?

    /// Whether the artist is in interpolate mode — the mode the whole interpolation workflow lives
    /// inside.
    ///
    /// A mode on the manager rather than a `Tool` case, same precedent as `vectorEraserMode`:
    /// interpolating is not a thing you *draw with*, it is a state the timeline and canvas are in
    /// while using whatever tool you had. Making it a tool would evict the brush on every reference.
    ///
    /// Leaving the mode clears `interpolationReferences` (see `exitInterpolateMode`) but never
    /// touches a recipe already attached to a cel — the recipe is document content, the selection is
    /// a transient.
    @Published var isInterpolateMode: Bool = false

    /// Path borrows the current stroke tool. On a frame without a span the tool gets its
    /// strokes and its highlight back, even while the artist steps between in-betweens.
    @Published var pathSelected = false
    var isDrawingGuide: Bool { pathSelected && guideSpanAtPlayhead != nil }

    /// **Whether the graph editor band is open** — KEYFRAMES.md §11.3, opened and closed by the
    /// timeline's `timeline.graphEditorButton`.
    ///
    /// One `Bool` and not a set, because the owner ruled on 2026-08-29 that exactly one band is open
    /// at a time and it follows the selection: the row it expands is `currentLayerIndex`, so
    /// selecting another layer moves the band rather than opening a second one.
    ///
    /// **Transient view state, deliberately not persisted.** It changes no pixel of the document and
    /// has no meaning with the timeline closed, so putting it in the manifest would be a field that
    /// only ever says which panel was up last — §11.5 makes the same call about the channel list's
    /// visibility for the same reason.
    ///
    /// **Closing the band drops the channel filter with it, and takes the channel list down**, which
    /// is D4's scoping rule stated in the one place that cannot be bypassed: §11.5 makes the filter
    /// transient *because* it has no meaning with the editor closed, so a filter that outlived the
    /// band would be exactly the state the ruling refuses. The other half of the same rule is
    /// `Filter.hidden(on:)`, which answers `[]` for any band but the one it was authored on.
    /// **Closing the band also disarms the recorder**, for a stricter version of the same reason.
    /// The record button is a control *of* the graph editor since the owner's 2026-09-09 ruling, so
    /// closing the band takes the only thing on screen that says the recorder is armed — and an
    /// invisible armed mode is the trap §2.1 was withdrawn over (*"a mode reached by a hold has to
    /// be advertised or it is undiscoverable"*), reached from the other side: here the mode would be
    /// advertised, and then the advertisement would be deleted while the mode stayed. The next
    /// slider the artist touched would start a take they had forgotten arming.
    @Published var isGraphEditorOpen: Bool = false {
        didSet {
            if !isGraphEditorOpen {
                graphChannelFilter = .none
                graphChannelFold = .none
                isGraphChannelListOpen = false
                isRecordingArmed = false
            }
        }
    }

    /// **Whether the graph editor's channel list is up** — the `.popover`'s `isPresented`, held here
    /// rather than as `@State` in `AnimationTimeline` for one reason: it has a *rule*, and the rule
    /// has to be pinnable.
    ///
    /// The rule is the line above. The list is a control **of** the editor, so it cannot outlive it,
    /// and closing the band deletes the very button the popover hangs off —
    /// `CanvasPresentationModifier` clears the registry from `.onDisappear` but deliberately never
    /// the site's own flag, so a popover whose host is destroyed while it is up comes back by itself
    /// when the host returns. D4 is the first control in the app rendered conditionally with a
    /// presentation on it, so D4 is where that became reachable.
    ///
    /// **Written as a `didSet` on the model and not as an `onChange` on a view**, because
    /// `Views/AnimationTimeline.swift` is not compiled into `PaintSoftwareUITests` — a guard written
    /// there is pinned by nothing, and this one cannot be pinned from the UI tier either: a tap that
    /// lands on the graph editor's toggle while the popover is up is spent dismissing the popover and
    /// never reaches the button (measured 2026-08-29 on the simulator, which is why
    /// `testTheChannelListButtonExistsOnlyWhileTheBandIsOpen` taps the canvas first). Here it is one
    /// line and `testClosingTheEditorTakesTheChannelListDownWithIt`.
    ///
    /// Transient, like everything else on this surface: nothing here reaches a manifest.
    @Published var isGraphChannelListOpen: Bool = false

    /// **Which of the open band's channels the artist has switched off** — KEYFRAMES.md §11.5,
    /// set from `timeline.graphChannelsButton`'s popup.
    ///
    /// Transient view state for `isGraphEditorOpen`'s reason and one of its own: it can only ever
    /// *subtract* from what the band would draw, so it changes no pixel of the document and there is
    /// nothing in it a reopened project would be worse for having forgotten. Deliberately absent from
    /// `LayerManifest`, `FolderManifest` and every codec.
    @Published var graphChannelFilter: TimelineGraphChannelList.Filter = .none

    /// **Which of the open band's groups the artist has folded shut** — KEYFRAMES.md §11.7, the
    /// control §11.5 deferred until there was a second channel source to fold.
    ///
    /// **A disclosure, not a filter, and the two live side by side because the owner's own analogy
    /// puts them there**: *"This is basically like the hide/show layers and layer groups."* A layer
    /// folder has a chevron that shows or hides its rows **in the panel** and an eye that shows or
    /// hides its contents **on the canvas**; this is the chevron and `graphChannelFilter` is the eye.
    /// Folding a group therefore changes nothing the band draws — pinned by
    /// `testFoldingAGroupDrawsTheSameBand`.
    ///
    /// Transient and scoped to one band exactly as the filter is, and §11.5's objection to a fold is
    /// answered by that scoping rather than waived: collapse state keyed by effect case *"would
    /// follow the artist to a layer they never folded it on"*, and `Fold` carries the
    /// `KeyframeTarget` it was authored against so it cannot.
    @Published var graphChannelFold: TimelineGraphChannelList.Fold = .none

    /// **The row the band is held under while a timeline gesture owns the track**, or nil when it
    /// is free to follow the selection — KEYFRAMES.md §11.3. Written only through
    /// `pinGraphBand()` / `releaseGraphBand()`, which is where the reasoning lives.
    ///
    /// A target rather than a whole `Expansion` because that is the only part of the band a
    /// gesture must not be allowed to move: opening and closing it is the artist pressing a button,
    /// which is never a thing that happens under a finger already on the track.
    ///
    /// Transient like `isGraphEditorOpen`, and shorter lived than it — one gesture.
    @Published var graphBandPinnedTarget: KeyframeTarget?

    /// **The folder row the artist picked in the timeline**, or nil when the picked row is a layer
    /// (`currentLayerIndex`) — TODO (21)'s folder band, KEYFRAMES.md §11.7.
    ///
    /// The timeline's selection was a layer index alone, and a folder's channels — its opacity, its
    /// grade, its rotate speed, parallax share and shake rows, its own pose — could be keyed from
    /// `FolderOptionsPanel` and drawn as diamonds on the folder's row, and could not be opened into
    /// the graph editor band because nothing could name the folder as the row the band was on. This
    /// is that name. `graphBandTarget` reads it ahead of `currentLayerIndex`, so a picked folder is
    /// the band's row until a layer is picked.
    ///
    /// **Scoped to the timeline and the band, deliberately.** The brush still draws on
    /// `currentLayerIndex`, the layer panel still highlights the current layer, and a tap on a
    /// folder row in the *panel* still means expand/collapse: a folder is where a band's curves
    /// live, not where ink lands, so this is a second row selection rather than a rival to the
    /// first. Written through `selectFolderRow(_:)` and cleared by `selectLayer(_:)` — the two
    /// spellings of "the artist picked this row" — and by any change of `currentLayerIndex`, since
    /// a layer that becomes current by any route (a new layer, an undo that restores another) is
    /// the row the band follows by the owner's ruling of 2026-08-29.
    ///
    /// Transient view state like `isGraphEditorOpen`, for its reason: it changes no pixel and means
    /// nothing with the timeline closed. It is **not** dropped when the band closes — a picked
    /// folder is a selection, and the band opening on the picked row is the whole point of picking.
    @Published var selectedFolderID: UUID?

    /// The cels the artist has flagged as keyframes, in the order they were flagged — which is time
    /// order only because the artist picks them that way. Highlighted yellow on the timeline.
    ///
    /// Several cels on *different layers* may be flagged for one keyframe (lineart and flats
    /// interpolate together). `interpolationKeyframes` groups them back into
    /// `InterpolationReference`s, by frame.
    @Published var interpolationReferences: [CelRef] = []

    /// True while Generate's spans are being built off the main thread (`inbetweens`), for the UI to
    /// show that something is happening rather than to gate anything.
    @Published var isRegisteringInterpolation: Bool = false

    /// **The in-between spans, built off the main thread** — Generate's cache (TODO 40 step 3,
    /// INTERPOLATION_V2 §4.4). Never document state: keyed by the keys' content versions.
    lazy var inbetweens: InbetweenCache = {
        let cache = InbetweenCache()
        cache.onLanded = { [weak self] in
            guard let self else { return }
            self.inbetweenGeneration &+= 1
            self.isRegisteringInterpolation = self.inbetweens.isBuilding
        }
        return cache
    }()

    /// **The 3D layers' pictures** (FIGURE_3D.md §2 ruling 3, `Scene3DPictures`): the table every 3D leaf reads,
    /// spilled under this document's bake directory. Runtime and disk state, never document state.
    lazy var scene3DPictures: Scene3DPictures = {
        let directory = Scene3DPictures.folder(in: FrameBakeStore.bakesRootDirectory
            .appendingPathComponent(projectID.uuidString, isDirectory: true)
            .appendingPathComponent("scene3D", isDirectory: true))
        // The disk is read, not assumed (machine-independent): the one limit the bakes count in too (TODO 9 (d)).
        return Scene3DPictures(files: DirectoryTileFiles(directory: directory), diskLimit: {
            BakeDiskLimit.sharedLimit(at: directory) ?? 0
        }, ledger: .shared)
    }()

    /// Moves each time a span lands, so every in-between that was showing its stand-in is re-resolved
    /// (the canvas, and the bake's dirty sweep: `FrameBaker.CelStamp`).
    @Published private(set) var inbetweenGeneration = 0

    /// Commits on their way (`commitInterpolation`'s job, not yet landed) — what a test waits for.
    var pendingInterpolationCommits = 0

    /// One operation owns both the safety lock and its presentation. Preparing blocks edits and
    /// saves immediately; only announced draws progress. Each operation has its own deadline ID.
    enum CanvasUpdatePhase: Equatable {
        case idle
        case preparing(UUID)
        case announced(UUID)

        var operationID: UUID? {
            switch self {
            case .idle: return nil
            case .preparing(let id), .announced(let id): return id
            }
        }

        var isAnnounced: Bool {
            if case .announced = self { return true }
            return false
        }
    }

    @Published var canvasUpdatePhase: CanvasUpdatePhase = .idle
    var isUpdatingCanvas: Bool { canvasUpdatePhase.operationID != nil }

    /// The presenter may announce only the operation whose deadline it actually waited for.
    func announceCanvasUpdate(_ id: UUID) {
        guard canvasUpdatePhase == .preparing(id) else { return }
        canvasUpdatePhase = .announced(id)
    }

    var canvasPreparations: LatestWins?

    @Published var currentLayerIndex: Int = 0 {
        didSet {
            noteStructureWrite()
            if oldValue != currentLayerIndex {
                // A layer that became current by any route is the row the band follows — the
                // folder pick yields to it. Only on a *change*: an undo's snapshot restore writes
                // this back to the value it already holds, and a folder band's own drag is undone
                // through exactly that restore, so an unconditional clear here would move the band
                // off the folder on the first press of Undo.
                guard handleActiveContextChanged() else { currentLayerIndex = oldValue; return }
                if selectedFolderID != nil { selectedFolderID = nil }
                // The action recorder (see `ActionRecorder.ifRecording`). The *value*, not
                // just the fact of a change — "which layer was active" is what decides where a stroke
                // landed and which stroke recognizer the transform gestures were waiting on.
                ActionRecorder.ifRecording { $0.model("currentLayerIndex", String(currentLayerIndex)) }
                // Choosing another layer puts a selected figure down (FIGURE_3D.md §4.1).
                if let session = scene3DSession, layers.indices.contains(currentLayerIndex),
                   layers[currentLayerIndex].id != session.layerID {
                    leaveScene3D(.otherLayer)
                }
            }
        }
    }

    /// The node whose mask is being edited (§6.5), or nil outside mask-edit mode.
    ///
    /// **Modal state on the manager rather than view `@State`**, specifically so `CanvasView` can
    /// read it too and dim every layer that isn't a legal source while it's on — a view-local flag
    /// on `LayerPanel` would be invisible from there. A `MaskSource` names both the target and its
    /// kind uniformly with the rest of §6.2, so nothing that reads this needs a separate "is it a
    /// folder" flag.
    ///
    /// Same precedent as `isInterpolateMode`: a mode the layer panel enters and
    /// leaves explicitly (§6.5 wants an explicit exit, not "tap away"), not a `Tool` case.
    @Published var maskEditTarget: MaskSource?

    /// Whether the active layer is a vector layer with a live vector canvas on the current frame.
    var activeLayerIsVector: Bool {
        guard layers.indices.contains(currentLayerIndex),
              layers[currentLayerIndex].kind == .vector,
              let celIdx = displayedCelIndex(inLayer: currentLayerIndex, atFrame: currentFrame) else { return false }
        return layers[currentLayerIndex].cels[celIdx].vector != nil
    }

    /// The active layer's `LayerKind`, or nil when `currentLayerIndex` points at nothing — which it
    /// legitimately does mid-edit, e.g. `deleteLayer` parks it at -1 while removing the active layer.
    /// Views deciding what to show for the active layer should ask this rather than indexing
    /// `layers` themselves, so the bounds check lives in one place.
    ///
    /// Deliberately weaker than `activeLayerIsVector` above: reports only what *kind* of layer is
    /// selected, nothing about whether a `VectorCanvas` exists on the current frame. That's what UI
    /// affordances want — `EraserSettingsPanel`'s mode picker should show on a vector layer whose
    /// current frame is still empty. Operations needing geometry to actually be there still want
    /// `activeLayerIsVector`.
    var activeLayerKind: LayerKind? {
        guard layers.indices.contains(currentLayerIndex) else { return nil }
        return layers[currentLayerIndex].kind
    }

    /// **A picture, laid on a vector layer exactly where the artist dragged it out** — Add → Insert
    /// Photo's placement (TODO (149)): centred on `centre`, `width` canvas points across, upright. No
    /// cascade and no Move box, which are the centred import's own answers to "the artist did not say
    /// where". A layer that cannot take it gets a fresh vector layer first
    /// (`drawingSurfaceForNewObject`), a separate preceding undo step, as `insertImage` does.
    ///
    /// - Returns: whether the picture landed.
    @discardableResult
    func placeImage(_ image: UIImage, centre: CGPoint, width: CGFloat) -> Bool {
        guard image.size.width > 0, image.size.height > 0,
              let surface = drawingSurfaceForNewObject(vectorOnly: true) else { return false }
        return addedImageElement(image, centre: centre, fit: width / image.size.width,
                                 cascading: false, onCelAt: surface) != nil
    }

    /// Canvas points between a freshly-imported picture and the one before it — see
    /// `addedImageElement`.
    private static let importCascadeStep: CGFloat = 24

    /// The shared body of the two verbs above and below: the picture is made in canvas points, carried
    /// into the layer's own space (`placedInLayerSpace` — so under a pose it is *shown* where it was
    /// put, as a primed rectangle is), and added to the vector cel `surface` names, with the one undo
    /// step that takes it back and the refresh. Nil when that cel holds no vector canvas.
    ///
    /// **A centred import cascades**, `importCascadeStep` canvas points per picture already on the cel,
    /// so a second import does not land exactly on top of the first. Without it two images centred on
    /// the same canvas at the same `fit` (same aspect ratio) are bit-identical `CGPoint`s:
    /// `splitForLassoMove` selects by an element's stored centre alone, so no lasso loop could ever
    /// contain one without the other, and Move only carries the whole cel — there is no way to separate
    /// them after the fact. Counting this cel's own images (not a running counter kept elsewhere) is
    /// what makes undo → redo re-place the same element at the same offset instead of drifting on a
    /// later import. A picture the artist dragged out has already been told apart from its neighbours
    /// by being put there.
    private func addedImageElement(_ image: UIImage, centre: CGPoint, fit: CGFloat, cascading: Bool,
                                   onCelAt surface: (layerIndex: Int, celIndex: Int)) -> VectorImageElement? {
        guard let vector = layers[surface.layerIndex].cels[surface.celIndex].vector else { return nil }
        let elementsBefore = vector.elements
        let cascade = cascading ? CGFloat(vector.images.count) * Self.importCascadeStep : 0
        guard case .success(let source) = RasterSource.capturePlaced(image, using: layers[surface.layerIndex].cels[surface.celIndex].raster.residency) else { raise(.drawingSourceUnavailable); return nil }
        let drawn = VectorImageElement(source: source,
                                       transform: LayerTransform(position: CGPoint(x: centre.x + cascade,
                                                                                   y: centre.y + cascade),
                                                                 scale: fit, rotation: 0))
        let shown = placedInLayerSpace(.image(drawn), onLayerAt: surface.layerIndex).image ?? drawn
        let element = vector.addImage(shown)
        scheduleThumbnailRegen(layerIndex: surface.layerIndex, celIndex: surface.celIndex)
        // VectorCanvas is a reference type; nudge SwiftUI so the canvas view reconciles + re-renders.
        objectWillChange.send()
        let layerID = layers[surface.layerIndex].id
        let celID = layers[surface.layerIndex].cels[surface.celIndex].id
        registerVectorElementsUndo(vectorCanvas: vector,
                                   oldElements: elementsBefore, newElements: vector.elements,
                                   layerID: layerID, celID: celID, label: .insertImage,
                                   swap: .addsAndRemoves(ink: nil))
        return element
    }

    /// Inserts a picture from the pasteboard as a movable vector element — images are always vector
    /// content (resolution-independent, move/rotate/scale with the rest of that layer's transform),
    /// never raster pixels. Adds to the active layer if it's already a vector layer; otherwise creates
    /// a fresh vector layer first (a separate, preceding undo step — see `addVectorLayer`), scaled to
    /// fit 80% of the canvas and cascaded off whatever the cel already holds.
    ///
    /// Add → Insert Photo does not come through here: the artist says where and how big by dragging it
    /// out (`placeImage`, TODO (149)). A paste has no gesture to read a place from, which is why it is
    /// centred and held in the Move box.
    ///
    /// **The picture arrives already held** — TODO item (34), the owner's *"when you import images
    /// they appear in the center of the canvas with no move box. Make them have the move box."* The
    /// import centres the image on the canvas, which is almost never where the artist wants it. The box
    /// is Move's own — `beginVectorMove(ofElementIDs:)` is `beginVectorChannelMove`'s lift with the set
    /// named directly — so every nudge, knob, mirror and commit after this is the path a lassoed piece
    /// already takes, and the import records its own undo step before the lift the way any edit before
    /// a Move does. The lift belongs to this verb and not to `addedImageElement`, which `placeImage`
    /// shares and which a future drop path may want to call several times: a lift per call would settle
    /// the previous one at each step.
    ///
    /// **Silent on an in-between**, which is the one frame where Move refuses. `beginVectorMove`
    /// routes through `activeVectorMoveTarget()`, which raises `.cannotMoveDerivedFrame` when it
    /// declines — the right banner for a Move the artist asked for, and the wrong one for an import
    /// that succeeded. So the lift is only attempted where it can succeed; the image still lands.
    @discardableResult
    func insertImage(_ image: UIImage) -> Bool {
        guard let canvasSize, image.size.width > 0, image.size.height > 0,
              let surface = drawingSurfaceForNewObject(vectorOnly: true) else { return false }
        let fit = min(canvasSize.width / image.size.width, canvasSize.height / image.size.height) * 0.8
        guard let element = addedImageElement(image,
                                              centre: CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2),
                                              fit: fit, cascading: true, onCelAt: surface) else { return false }
        if !activeCelIsInBetween { beginVectorMove(ofElementIDs: [element.id]) }
        return true
    }

    /// **Imports a video** — VIDEO.md stage 4, and the two rulings it has to obey are §2.1 and §2.4.
    ///
    /// **§2.1: its own new vector layer, always.** Unlike `insertImage`, which adds to the active
    /// vector layer when there is one, this never joins an existing layer: *"lets have it be
    /// imported inside of its own vector layer for simplicity"*, and the crop verbs (§2.2) are edge
    /// drags on the layer's own block, which only means "crop the video" if the block holds nothing
    /// else. The layer is a separate, preceding undo step, exactly as `insertImage`'s fallback is.
    ///
    /// **§2.4: the block arrives clipped to the scene and crops outward.** The cel is
    /// `min(clip, scene)` frames long and `sourceEnd` is written to match, so dragging the right
    /// edge outward (stage 5) reveals more up to the full duration. **Import never changes the shape
    /// of the timeline** — the block is clipped to the scene rather than lengthening it, so a
    /// clip longer than the document arrives with its tail cropped and `contentEndFrame` does not move.
    ///
    /// **The picked file is copied into `VideoImportStore` first**, because a video's payload is a
    /// file and the picker's own is deleted the moment the transfer ends. `assetFileName` names it
    /// inside the project package; `assetURL` names it here until a save copies it across.
    ///
    /// **The track's `preferredTransform` becomes the placement's rotation and mirror rather than a
    /// resample.** A phone-shot portrait clip decodes landscape with a quarter turn stored beside it;
    /// folding that into `LayerTransform.rotation` stands it up with no pixel touched, which is what
    /// `naturalSize` being the *decoded* size and `placement` being a general affine already buy. The
    /// fit is measured against the **displayed** size for the same reason — a quarter-turned clip's
    /// bounding box has its axes swapped.
    ///
    /// False when the file will not open as a video, holds no frames, or cannot be staged.
    /// - Parameter consumingSource: true when the caller owns `pickedURL` and it may be *moved*
    ///   into the staging directory rather than copied — see `VideoImportStore.stage`.
    /// - Parameter placement: where the clip's frame goes and how wide it is, in canvas points —
    ///   what Add → Insert Video's drag measures (TODO (149)). Nil is the import's own default, for
    ///   a caller with no gesture to read it from (a saved stream, a seeded document): centred, and
    ///   fitted to 80% of the canvas.
    @discardableResult
    func insertVideo(at pickedURL: URL, consumingSource: Bool = false,
                     placement: (centre: CGPoint, width: CGFloat)? = nil) -> Bool {
        guard let canvasSize, canvasSize.width > 0, canvasSize.height > 0,
              let info = videoFrames.info(for: pickedURL),
              info.decodedSize.width > 0, info.decodedSize.height > 0,
              info.displaySize.width > 0, info.displaySize.height > 0,
              info.duration.seconds > 0 else { return false }

        // Apply the import's existing scene crop before narrowing a potentially enormous inverse.
        guard let blockLength = VideoFrameMap.frameCount(sourceStart: .zero, sourceEnd: info.duration,
                speed: 1, documentFPS: fps, limit: max(contentEndFrame, 1)),
              let sourceEnd = VideoFrameMap.advancedSourceTime(sourceStart: .zero,
                elapsedDocumentFrames: blockLength, speed: 1, documentFPS: fps, maximum: info.duration),
              (try? VideoFrameMap.validate(sourceStart: .zero, sourceEnd: sourceEnd,
                speed: 1, documentFPS: fps)) != nil else {
            raise(.videoTimingRefused)
            return false
        }

        // Earlier edits own their pixels and history before a failed stage can roll back the new layer.
        guard commitAllInteractiveState() else { return false }

        let id = UUID()
        let suffix = pickedURL.pathExtension.isEmpty ? "mov" : pickedURL.pathExtension
        let assetFileName = "\(id.uuidString)_video.\(suffix)"
        // Layer/context settlement and actual destination admission precede the move of an owned
        // picked copy. A stage refusal rolls back only this provisional structure, through its
        // existing owner; successful layer creation remains separate from the video-element undo.
        var imported: (assetURL: URL, layerIndex: Int, celIndex: Int, vector: VectorCanvas)?
        guard withStructureTransaction(label: .addVectorLayer, {
            let previousID = layers.indices.contains(currentLayerIndex) ? layers[currentLayerIndex].id : nil
            guard addVectorLayer(), layers.indices.contains(currentLayerIndex),
                  layers[currentLayerIndex].id != previousID,
                  let celIndex = activeCelIndex(inLayer: currentLayerIndex, atFrame: 0),
                  let vector = layers[currentLayerIndex].cels[celIndex].vector else { return false }
            guard let assetURL = VideoImportStore.stage(pickedURL, as: assetFileName,
                                                        consumingSource: consumingSource) else { return false }
            imported = (assetURL, currentLayerIndex, celIndex, vector)
            return true
        }) else { return false }
        guard let imported else { preconditionFailure("A successful video import has its staged destination") }
        let assetURL = imported.assetURL
        let celIndex = imported.celIndex
        let vector = imported.vector

        let transform = info.preferredTransform
        let centre = placement?.centre ?? CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let fit = placement.map { $0.width / info.displaySize.width }
            ?? min(canvasSize.width / info.displaySize.width,
                   canvasSize.height / info.displaySize.height) * 0.8
        let drawn = VectorVideoElement(
            id: id,
            assetURL: assetURL,
            assetFileName: assetFileName,
            naturalSize: info.decodedSize,
            sourceStart: .zero,
            sourceEnd: sourceEnd,
            speed: 1,
            transform: LayerTransform(position: centre, scale: fit, rotation: info.rotation),
            mirrored: transform.a * transform.d - transform.b * transform.c < 0,
            // TODO (105): frozen at insertion, so a later fps change plays this clip slower or
            // faster instead of always at real wall-clock speed — see the field's own doc comment.
            mappedFrameRate: fps)

        let layerIndex = imported.layerIndex
        // Made in canvas points, so under a pose it is carried into the layer's own space and shown
        // where it was put (`placedInLayerSpace`).
        let element = placedInLayerSpace(.video(drawn), onLayerAt: layerIndex).video ?? drawn
        let before = vector.elements
        layers[layerIndex].cels[celIndex].frameCount = blockLength
        vector.elements = before + [.video(element)]
        vector.bumpVersion()
        scheduleThumbnailRegen(layerIndex: layerIndex, celIndex: celIndex)
        objectWillChange.send()

        let layerID = layers[layerIndex].id
        let celID = layers[layerIndex].cels[celIndex].id
        // **`cost: 0`, and that is not an oversight.** `UndoHistory`'s budget is about pixels this
        // process is holding; a video element holds a file name, and the bytes are on disk whether
        // or not this step is on the stack.
        recordUndo(label: .insertVideo, cost: 0, undo: { [weak self] in
            vector.elements = before
            vector.bumpVersion()
            self?.celContentChangedOutsideStroke(layerID: layerID, celID: celID)
        }, redo: { [weak self] in
            vector.elements = before + [.video(element)]
            vector.bumpVersion()
            self?.celContentChangedOutsideStroke(layerID: layerID, celID: celID)
        })
        return true
    }

    /// **Places a live screen stream** — STREAM.md §5.7, and the shape is `insertVideo`'s with one
    /// span rule of its own.
    ///
    /// **Its own new vector layer, always** (§2.2, as VIDEO.md §2.1 rules for a video). **The cel
    /// runs from the current frame to the end of the scene** — STREAM.md §6's default: a video is
    /// clipped to its own length and a stream has none, so it takes the scene from where the
    /// playhead stands. "End of the scene" is `contentEndFrame` *before* the layer is added, which
    /// is the `N` the transport's "Frame n/N" shows; a playhead parked past it gets a one-frame cel
    /// at the playhead, which is the only way to give the artist a stream on the frame they are
    /// looking at without inventing a scene length. (`insertVideo`'s cel starts at frame 0, not at
    /// the playhead — `VideoImportLogicTests` pins `startFrame == 0` — so the two verbs differ here
    /// on purpose.)
    ///
    /// **Fitted as a video is**: the laptop's aspect from `status`, letterboxed to 80% of the canvas,
    /// centred. **Then lifted into the Move box exactly as `insertImage` does**, so the first thing
    /// the artist can do with the picture is put it where they want it.
    ///
    /// `status` is handed in rather than fetched, so the verb needs no socket: the sheet connects
    /// through `ScreenStreamCoordinator.connect(to:)` and calls this with what the laptop answered.
    /// Nil when the status carries no usable size or the document has no canvas.
    @MainActor
    @discardableResult
    func insertStream(host: String, port: UInt16, status: StreamStatus) -> VectorStreamElement? {
        guard let canvasSize, canvasSize.width > 0, canvasSize.height > 0,
              status.width > 0, status.height > 0 else { return nil }
        let naturalSize = CGSize(width: status.width, height: status.height)
        let sceneEnd = contentEndFrame
        let start = max(currentFrame, 0)
        let blockLength = max(sceneEnd - start, 1)
        guard Cel.checkedEndFrame(startFrame: start, frameCount: blockLength) != nil else { return nil }

        // §2.2. Its own undo step, for `insertVideo`'s reason: the element below is registered
        // against the layer it lands on.
        guard addVectorLayer() else { return nil }
        guard layers.indices.contains(currentLayerIndex),
              layers[currentLayerIndex].cels.count == 1,
              let vector = layers[currentLayerIndex].cels[0].vector else { return nil }

        let fit = min(canvasSize.width / naturalSize.width,
                      canvasSize.height / naturalSize.height) * 0.8
        let drawn = VectorStreamElement(
            naturalSize: naturalSize,
            host: host, port: port,
            sourceLabel: status.sourceLabel,
            transform: LayerTransform(position: CGPoint(x: canvasSize.width / 2,
                                                        y: canvasSize.height / 2),
                                      scale: fit, rotation: 0))

        let layerIndex = currentLayerIndex
        // Centred in canvas points, so under a pose it is carried into the layer's own space and
        // shown centred (`placedInLayerSpace`).
        let element = placedInLayerSpace(.stream(drawn), onLayerAt: layerIndex).stream ?? drawn
        let before = vector.elements
        var cel = layers[layerIndex].cels[0]
        cel.startFrame = start
        cel.frameCount = blockLength
        layers[layerIndex].cels[0] = cel
        vector.elements = before + [.stream(element)]
        vector.bumpVersion()
        scheduleThumbnailRegen(layerIndex: layerIndex, celIndex: 0)
        objectWillChange.send()

        let layerID = layers[layerIndex].id
        let celID = layers[layerIndex].cels[0].id
        // `cost: 0` for `insertVideo`'s reason: an address and a label hold no pixels.
        recordUndo(label: .insertStream, cost: 0, undo: { [weak self] in
            vector.elements = before
            vector.bumpVersion()
            self?.celContentChangedOutsideStroke(layerID: layerID, celID: celID)
        }, redo: { [weak self] in
            vector.elements = before + [.stream(element)]
            vector.bumpVersion()
            self?.celContentChangedOutsideStroke(layerID: layerID, celID: celID)
        })
        // The coordinator learns of the new element on the next canvas pass through `sync()`; the
        // sheet's own connect already started the client, so nothing waits on that pass.
        streamCoordinator.sync()
        if !activeCelIsInBetween { beginVectorMove(ofElementIDs: [element.id]) }
        return element
    }

    /// Converts a vector layer to raster in place: each cel's full content is folded into `raster`
    /// (not `bakedImage` — a raster-layer cel must hold its content in exactly one tier at rest, or
    /// the eraser can never reach it), `vector` is cleared, `kind` becomes `.raster`. No-op if the
    /// layer isn't currently `.vector`. `mergeLayers` also calls this on both layers being merged
    /// before flattening, so a vector layer never comes out of a merge still labeled `.vector` with
    /// stale geometry. The nested `withStructureUndo` below coalesces into whichever scope is
    /// already open, so calling this from inside `mergeLayers`'s own scope adds no extra step.
    @discardableResult
    func rasterizeLayer(layerIndex: Int) -> Bool {
        guard layers.indices.contains(layerIndex), let canvasSize else { return false }
        guard layers[layerIndex].kind == .vector else { return true }
        // An in-between whose spans are still being built shows a stand-in; flattening that would store
        // it. Refused until they land (they are asked for as an answer here).
        guard !layers[layerIndex].cels.contains(where: {
            derivedCelContent(for: $0, atFrame: $0.startFrame)?.isProvisional == true
        }) else {
            for cel in layers[layerIndex].cels { if let recipe = cel.interpolation { _ = inbetweenSpans(of: recipe, jobClass: .answer) } }
            return false
        }
        // **The float's settle must stay above `withStructureUndo`, and it is silent artwork loss
        // without it.** A
        // float suppresses its ids out of the layer's own render; the suppression setter invalidates,
        // so `PixelOps.RasterizeKey` misses and `rasterizeUncached` flattens through
        // `cel.vector?.render(quality:)` *honouring* the suppression — and then the loop below sets
        // `vector = nil`, so the geometry that produced the missing ink is gone too. With a lasso
        // float that costs the lassoed subset; with a whole-cel float (`beginVectorWholeCelMove`,
        // where every id is suppressed) it flattens the entire cel to blank, in the saved document,
        // recoverable only by relaunch. Above `withStructureUndo` for that line's own reason: the
        // settle must be part of the state the snapshot is taken *of*, not of the step it records.
        commitVectorFloatIfLifted(fromLayer: layers[layerIndex].id)
        return withStructureTransaction(label: .rasterize) {
            // **Every derivation is resolved before the first cel is mutated, and the ordering is a
            // correctness requirement rather than tidiness.** An in-between's references are usually
            // other cels *in this same layer*, and the loop below clears `vector` as it goes — so
            // resolving cel 5's recipe after cel 2 had been flattened would read an emptied keyframe
            // and bake a blank in-between. `DerivedCelContent`'s closures capture the display lists
            // they resolved, so a batch taken here stays valid across the whole loop.
            let derived = layers[layerIndex].cels.map { derivedCelContent(for: $0, atFrame: $0.startFrame) }
            for celIndex in layers[layerIndex].cels.indices {
                let cel = layers[layerIndex].cels[celIndex]
                // **Through the seam, and a derived cel is why this is not cosmetic.** An in-between
                // stores no display list, so flattening it without a provider baked a blank frame
                // and then `vector = nil` and `kind = .raster` took away every way back — the same
                // "silent artwork loss" the float-settle above guards against, arriving by another
                // door. Item 18's own filing names rasterize as the chokepoint every consumer shares.
                guard let flattened = PixelOps.rasterize(cel: cel, canvasSize: canvasSize,
                        derived: derived[celIndex]),
                      let raster = preparedRasterTexture(image: flattened, likeExisting: cel.raster) else { return false }
                layers[layerIndex].cels[celIndex].raster = raster
                layers[layerIndex].cels[celIndex].bakedImage = nil
                layers[layerIndex].cels[celIndex].vector = nil
                // The recipe has to go with the geometry, and **both** modes, not just `.reproject`.
                // The frame is now stored pixels; leaving the recipe would evaluate it a second time
                // over the bake on every draw, and it has nothing left to read anyway — a `.generate`
                // recipe on a `.raster` cel is not a state any other code path expects.
                layers[layerIndex].cels[celIndex].interpolation = nil
            }
            layers[layerIndex].kind = .raster
            return true
        }
    }

    // MARK: - Select & Move tool state (see SelectionModels.swift for the operations)
    @Published var selectionMode: SelectionMode = .lasso {
        // An open lasso is Freehand's own state: another mode has nothing to close it with.
        didSet { if oldValue != selectionMode { settleOpenLasso() } }
    }
    /// **The Freehand lasso the artist has begun and not closed** — TODO (184). Nil when none is
    /// open, which is every moment but the stretch between a stroke or tap that left it open and the
    /// one that closes it. See `OpenLasso`.
    @Published var openLasso: OpenLasso? {
        didSet {
            ActionRecorder.ifRecording { $0.model("openLasso", openLasso.map { String($0.points.count) } ?? "nil") }
            // Undo takes back its last corner while it is open, so the affordance follows it.
            if (oldValue == nil) != (openLasso == nil) { refreshUndoRedoState() }
        }
    }
    /// **The selection as it stood when the open lasso began** — the region the lasso's implicitly closed
    /// loop is added to or taken from, every time the lasso changes. Nil exactly when no lasso is open;
    /// the wrapper is what tells "no lasso" from "a lasso begun over no selection". See `OpenLassoBase`.
    var openLassoBase: OpenLassoBase?
    @Published var transformMode: TransformMode = .uniform
    /// **TODO (135) — which cels a folder's Move carries**, the picker on the Move bar while a folder's
    /// box is up. `.thisCel` is the shipped behaviour and the default.
    ///
    /// Not saved across launches: it is about the move in front of the artist. **Written through
    /// `setFolderMoveScope(_:)`, never assigned from a view** — a folder float lifted under one scope
    /// has to be lifted again under the other, so the value and the float cannot disagree.
    @Published var folderMoveScope: FolderMoveScope = .thisCel
    /// **TODO item (23) — "What the loop catches", in the Select panel.** Which of the three
    /// membership rules a lasso answers with: `Enclosed`, `Cut` (the default and the shipped
    /// behaviour), `Touching`.
    ///
    /// **It belongs to the selection, not to the Move tool**, which is the whole of item (23) and is
    /// why this is `selectionMembership` rather than the `lassoMoveMembership` it was named until
    /// 2026-09-02. The owner, 2026-08-29: *"Right now the enclosed/cut/touching option for the select
    /// move is in move, but i feel like it would be better in select menu because i want it to affect
    /// recolour."* One property, one picker (`SelectPanel`), and every tool that consumes a lasso
    /// reads it — `beginVectorLassoMove` and `recolorSelection` today — instead of each growing its
    /// own copy.
    ///
    /// **Not saved across launches, and that is the ruling rather than an omission** — it is
    /// per-drawing intent; storing it would make *last used* the default, which is not what the owner
    /// asked for.
    ///
    /// Written through `setSelectionMembership(_:)`, never assigned directly from a view: a float
    /// lifted under the old rule has to be re-lifted under the new one, and the order that re-lift
    /// happens in is load-bearing (see `CanvasManager+LassoMove.swift`).
    @Published var selectionMembership: LassoMembership = .cutting
    /// **How the next tap in Select → Tap meets the objects already selected** — the picker that stands
    /// where the membership picker does while Tap is the mode. Read in one place,
    /// `selectObject(at:)`. Not saved across launches, for `selectionMembership`'s reason one line up.
    @Published var tapComposition: TapComposition = .single
    @Published var magicWandTolerance: Double = 0.15

    // The Select panel's and the Move bar's switches. **Not saved: each resets with every launch** — the
    // owner's ruling for TODO (176). Each change is handed to the action recorder (`recordSwitch`).

    /// **Paint Outside Selection** — whether painting, erasing and filling may touch pixels outside the
    /// active selection. Off by default (deny), matching Procreate-style selections; only meaningful
    /// while `selection` is non-nil.
    @Published var allowsPaintingOutsideSelection = false {
        didSet { recordSwitch("allowsPaintingOutsideSelection", from: oldValue, to: allowsPaintingOutsideSelection) }
    }

    /// **TODO (95) — "Add / Subtract", in the Select panel's rule row.** Off, a new loop is added to the
    /// selection already up; on, it is taken from it. Read through `selectionComposition` in one place,
    /// `finishSelection`, so a freehand loop, a rectangle and the wand all compose the same way.
    ///
    /// A subtract drawn with nothing selected raises `CanvasNotice.nothingToSubtractFrom` rather than
    /// selecting, so a switch that was left on shows itself the first time it is used.
    @Published var subtractsSelection = false {
        didSet { recordSwitch("subtractsSelection", from: oldValue, to: subtractsSelection) }
    }

    /// How the next selection loop meets the one already up — `subtractsSelection` as the operation
    /// `Selection.composed(with:by:)` takes.
    var selectionComposition: SelectionComposition {
        subtractsSelection ? .subtract : .add
    }

    /// **TODO (15) — "This layer / All visible layers", in the Select panel's rule row.** Which layers a
    /// selection acts on: the active one (as always), or every visible drawing layer under it —
    /// `selectionTargets(actedOnBy:in:)` is the one answer every action asks. Plain model state that
    /// resets to This layer at each launch, like the panel's other switches (owner, Dec 2; TODO 176).
    @Published var selectionLayerScope: SelectionLayerScope = .thisLayer {
        didSet {
            recordSwitch("selectionTakesAllVisibleLayers", from: oldValue == .allVisibleLayers,
                         to: selectionLayerScope == .allVisibleLayers)
        }
    }

    /// The actions an open `withCompoundUndo` scope has collected, recorded as one step when it closes.
    var compoundUndoActions: [UndoHistory.Action] = []
    /// How many `withCompoundUndo` scopes are open; only the outermost records.
    var compoundUndoDepth = 0

    /// **A spanning Move's raster lift, off main** (TODO 15). One R1 job per Move tap: it cuts every
    /// raster target's piece and hole, and its landing builds the one float (`beginSpanningMove`).
    lazy var spanningLifts: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("spanningMove.lift", ObjectIdentifier(self)),
                   name: "spanning move lift")
    }
    /// **A spanning Copy, Cut, Duplicate or To New Layer, off main** (TODO 15): one R1 job per tap
    /// (`CanvasManager+SpanningSelection`), refused while another is in flight.
    lazy var spanningActions: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("spanningSelection.action", ObjectIdentifier(self)),
                   name: "spanning selection action")
    }
    /// One latest-wins lane per raster cel a spanning Move carries: the cel's picture at the box's
    /// newest place, composited off main (`requestRasterMoveLanding`).
    var rasterMoveLanes: [UUID: LatestWins] = [:]
    /// Raster cels whose landing has been asked for and not yet written, with the place it lands at.
    /// The canvas keeps showing hole + piece for these until the landing is whole (SCHEDULER.md §3.10).
    var rasterMoveLandingsPending: [UUID: (part: RasterFloatPart, map: Homography)] = [:]

    /// **TODO item (14) — "Keep full precision" on the Move bar.** While this is on, every stroke a
    /// committed vector Move writes is marked `VectorStroke.precise`, so its samples are *stored* as
    /// float32 instead of on the quarter-pixel grid.
    ///
    /// Off by default, and that is the ruling rather than caution: the packed form is the compaction
    /// feature item (8) shipped, and the precise one costs ~1.7x the bytes a sample. It buys exactly
    /// one thing — a stroke the artist shrinks, saves, reopens and grows again comes back where it
    /// was — and only a Move can shrink one, so only a Move turns it on.
    @Published var preserveMovePrecision = false {
        didSet { recordSwitch("preserveMovePrecision", from: oldValue, to: preserveMovePrecision) }
    }

    /// **TODO (75) — "Keep Stroke Width" on the Move bar.** The owner: *"there should be a toggle
    /// where there is the option that the brushstroke size is constant. Right now I believe it scales
    /// with the move."* It does, by ruling — LASSO_MOVE.md §5.17's `sqrt(|det|)` — and that stays the
    /// default. While this is on, a scaled Move leaves every stroke's `VectorStroke.size` exactly what
    /// it was at the lift; `applyToVectorFloat` is the one place a Move writes geometry and the one
    /// place this is read.
    ///
    /// **A keystoned stroke is outside it, and that is the shape of the thing rather than a gap.** Under
    /// Distort a stroke's width is not one number: each dab takes its radius from the map's local scale
    /// where it lands (`StrokePlacement`, KEYFRAMES.md §8), so "unchanged" has no single width to name.
    /// The switch governs the two affine arms, which is every Move, scale, turn, Freeform and Mirror.
    @Published var keepsStrokeWidthOnMove = false {
        didSet { recordSwitch("keepsStrokeWidthOnMove", from: oldValue, to: keepsStrokeWidthOnMove) }
    }

    /// Hands a switch's change to the action recorder by name — a recording that shows a tool behaving
    /// unexpectedly is often explained entirely by one of these being flipped above it.
    func recordSwitch(_ name: String, from old: Bool, to new: Bool) {
        guard old != new else { return }
        ActionRecorder.ifRecording { $0.model(name, new ? "true" : "false") }
    }
    @Published var selection: Selection? {
        didSet {
            // **A selection cleared or replaced mid-drag cancels the drag** (TODO (42)): the session
            // rewrites what *this* loop caught, and with the loop gone there is nothing for the drag
            // to be about, so the pre-drag list goes back and no step is recorded. Reached by
            // `deselect()`, by `handleActiveContextChanged` when a tapped set's cel is no longer shown,
            // and by a new loop drawn while a slider is still held. Cheap when no session is open, which
            // is every assignment but that one.
            guard selectionEdit != nil else { return }
            if let selection, let old = oldValue, old.path === selection.path { return }
            cancelSelectionEdit()
        }
    }
    @Published var floatingPiece: FloatingPiece? {
        didSet {
            // Only the transitions in and out are recorded, not every transform tick: a floating
            // piece is the state that makes the Move bottom bar appear and makes the select overlay
            // stop capturing gestures (`DrawingView`, `CanvasView.updateSelectionOverlay`), and
            // "there is one now" / "there isn't any more" is the whole of what a reader needs.
            guard (oldValue == nil) != (floatingPiece == nil) else { return }
            // A raster Puppet session never outlives the piece it bends.
            if floatingPiece == nil, puppet?.bendsRaster == true { cancelPuppet() }
            ActionRecorder.ifRecording { $0.model("floatingPiece", floatingPiece == nil ? "nil" : "active") }
        }
    }
    /// The vector layers' answer to `floatingPiece`: a lassoed region split out of the display list
    /// and moving under the artist's finger. See `CanvasManager+LassoMove.swift`.
    @Published var vectorFloat: VectorFloat? {
        didSet {
            guard (oldValue == nil) != (vectorFloat == nil) else { return }
            // A Puppet session never outlives the float it bends: whatever took the float down — an undo
            // past the lift, a cancel, a layer gone — takes the pins and the held windows with it.
            if vectorFloat == nil, puppet != nil { cancelPuppet() }
            ActionRecorder.ifRecording { $0.model("vectorFloat", vectorFloat == nil ? "nil" : "active") }
        }
    }
    /// **A transform being edited right now, finger down** — TODO (125), (136) and (140): a Move-box
    /// drag, a take recorded through the box, or a pose node dragged in the graph editor. Nil between
    /// gestures. See `LiveTransformEdit` for what the canvas and the baker do while it is set.
    @Published private(set) var liveTransformEdit: LiveTransformEdit?

    /// A finger landed on the transform being edited. Idempotent, so a second surface reporting the
    /// same gesture — every grip of the box hears its touch-down — changes nothing.
    ///
    /// **An adjustable fill or an open gradient panel is settled first** (`beginCanvasEdit`): the
    /// gesture is about to hold a pose in the one held slot (`liveEdit`), and those two holds outlive a
    /// finger. The pose's own write settled them at the lift before; settling them at the touch-down
    /// lands the same steps in the same order.
    func beginLiveTransformEdit(_ edit: LiveTransformEdit) {
        guard beginCanvasEdit() else { return }
        if liveTransformEdit != edit { liveTransformEdit = edit }
    }

    /// The finger lifted, or the gesture was cancelled. A pose still held is dropped with it — a lift
    /// commits first (`commitLivePose`, `settleBoxNudge`), so what is dropped here is a gesture that
    /// wrote nothing.
    func endLiveTransformEdit() {
        takeLivePose()
        if liveTransformEdit != nil { liveTransformEdit = nil }
    }

    /// **A touch landed on a Move box** — either overlay's `onBoxTouchDown`, a grip, the knob or the
    /// body alike. A touch on the box is a touch on the canvas, so it does what every other canvas
    /// touch does first, with `mayContinueTake` because the box is KEYFRAMES.md §5's second recordable
    /// surface; then the take, which may start one, after the canvas-touch rule because what that rule
    /// closes may record a step that has to land before the take's bracket opens; then the live edit,
    /// after the take so its bracket is the outer one (§5.1), which puts the drag on the canvas's
    /// bands and holds the baker until the finger lifts (TODO (125)).
    func moveBoxTouched() {
        canvasInteractionBegan(mayContinueTake: true, mayBeATransform: true)
        beginMoveBoxTake()
        moveBoxIsTouched = true
        if let edit = moveBoxEdit { beginLiveTransformEdit(edit) }
    }

    /// **The finger on the Move box lifted** — either overlay's `onBoxTouchUp`. A transformation
    /// layer's or a Duplicate Offset's box lands the drag here, as one undo step, and stays up holding
    /// nothing (`settleBoxNudge`); the end of the live edit then lets the baker bake it.
    ///
    /// **Not while a take owns the box**: the take is playback and outlives the finger, so its gesture,
    /// the pose that gesture holds and the bands showing it stay up until the take ends
    /// (`releaseMoveBoxAfterTake`) — let go here, the drawing would jump back to where the take found
    /// it for the rest of the take.
    func moveBoxLifted() {
        releaseMoveBox(landing: true)
    }

    /// **The fingers on the Move box were a canvas gesture** — either overlay's `onBoxGaveWay`: a second
    /// finger came down together with the drag's own (LASSO_MOVE.md §5.34, `PrecisionDrag.landsTogether`).
    /// The box goes back where the drag found it and the gesture is dropped, not landed, so no step is
    /// made (`withdrawBoxNudge`); the live edit ends as at a lift.
    func moveBoxGaveWay() {
        releaseMoveBox(landing: false)
    }

    private func releaseMoveBox(landing: Bool) {
        moveBoxIsTouched = false
        guard !recordingOwnsMoveBox else { return }
        landing ? settleBoxNudge() : withdrawBoxNudge()
        endLiveTransformEdit()
        // The vector overlay has delivered its nudge before this lift. A same-cel scrub that
        // arrived under the pointer can now land its accepted edit and prepare the incoming box.
        if let float = vectorFloat, float.folder == nil { _ = handleActiveContextChanged() }
    }

    /// **A take that owned the Move box ended** — what `moveBoxLifted` left up for it, released unless a
    /// finger is still on the box, whose lift then releases it. A take that wrote its curve has already
    /// taken the box down (`dismissRecordedMoveBox`); one that captured nothing leaves the ordinary Move
    /// the artist made, which lands here.
    func releaseMoveBoxAfterTake() {
        guard !moveBoxIsTouched else { return }
        settleBoxNudge()
        endLiveTransformEdit()
    }

    /// **What the finger holds that the document does not hold yet, one gesture at a time** — TODO
    /// (179), and `HeldEdit` lists what that can be. Written only through the verbs in
    /// CanvasManager+LiveEdit.swift; nil between gestures.
    ///
    /// Two gestures hold a pose here for their length (TODO (154), (164)): a graph-band drag of a pose
    /// node (`holdLivePose(_:of:)`, whose lift writes its curves once through `commitLivePose`), and a
    /// drag of a transformation layer's Move box (`boxNudge`, whose lift routes the box's travel once
    /// through `commitContainerPose`). The canvas re-poses its bands from it, the graph band draws its
    /// curves, and each lift is one undo step. The adjustable fill's picture (TODO (157)) and a live
    /// element edit's window (TODO (173)) are held here too.
    ///
    /// **Not `@Published`, and that is the fix.** Every one of these used to write `layers` on every
    /// tick, and every `ObservedObject` in the editor watches this object, so each tick was a SwiftUI
    /// pass over the whole editor — six `objectWillChange`s, the canvas's `reconcileLayers`, a full
    /// timeline rebuild — for a picture only the canvas draws. MEASURED in PERFORMANCE.md §24.3,
    /// §24.4, §28 and §29. The vector float's live pose is the same rule
    /// (`CanvasView.Coordinator.liveVectorFloatPose`).
    /// A Liquify stroke's live ticks (LIQUIFY.md §5): one in flight, the newest wins, and a tick takes every dab
    /// offered since the last.
    lazy var liquifyPictures: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("liquify", ObjectIdentifier(self)), name: "liquify picture")
    }
    /// The Puppet bend on the vector float, while Puppet is open (TODO 12) — pins and the held bend.
    /// Not published: a pin drag writes it every frame. What SwiftUI and the canvas need to redraw on is
    /// `puppetPinIDs`, which moves only when a pin comes or goes.
    var puppet: PuppetSession? {
        didSet {
            if puppet == nil, oldValue != nil { runPuppetEndWaiters() }
            let ids = puppet?.pins.map(\.id)
            if ids != puppetPinIDs { puppetPinIDs = ids }
            if (oldValue == nil) != (puppet == nil) || oldValue?.undone.isEmpty != puppet?.undone.isEmpty
                || oldValue?.committing != puppet?.committing {
                refreshUndoRedoState()
            }
        }
    }
    /// **The marching ants as the Puppet bend carries them** (PUPPET_WARP.md §5), or nil when they show
    /// the selection as written. Made on the lane with each bend; not published — a pin drag lands one a
    /// frame — so the canvas takes it through `onPuppetAnts`, two layer paths and no SwiftUI pass.
    var puppetAnts: CGPath? {
        didSet { if puppetAnts !== oldValue { onPuppetAnts?(puppetAnts) } }
    }
    var onPuppetAnts: ((CGPath?) -> Void)?
    /// **A raster piece's bend as the lane last drew it** (PUPPET_WARP.md §3.5) — a picture made off main at
    /// the screen's resolution and the shown rectangle it covers — or nil when the piece shows unbent. Not
    /// published: the floating overlay takes it through `onPuppetPicture`, one layer's contents a frame.
    var puppetPicture: (image: CGImage, frame: CGRect)? {
        didSet { if puppetPicture?.image !== oldValue?.image { onPuppetPicture?(puppetPicture) } }
    }
    var onPuppetPicture: (((image: CGImage, frame: CGRect)?) -> Void)?
    /// The screen pixels a canvas point covers now (zoom × screen scale), pushed by the canvas — the
    /// resolution a raster piece's live bend is drawn at, capped at the canvas's own.
    var puppetPicturePixelsPerPoint: CGFloat = 1
    /// The open Puppet session's pins, by id, or nil when none is open — the pin overlay's and the Move
    /// bar's cue to redraw.
    @Published private(set) var puppetPinIDs: [PuppetRig.PinID]?
    /// The Stiffness slider (owner, Dec 4, Q4: *"replace the left sliders with the single slider, default as
    /// rigid as possible"*): 1 as rigid as possible, 0 rubbery (`ARAPSolve.localTarget`). Not saved, like
    /// the Move bar's other settings; it starts rigid every launch.
    @Published var puppetStiffness: CGFloat = 1
    /// **The live 3D engine** (FIGURE_3D.md §4.1): nil unless a figure is selected; at most one. Made and ended only
    /// in `CanvasManager+Scene3DSession.swift`.
    var scene3DSession: Scene3DSession?
    /// What the dock and the badge read of it (`Scene3DSelection`), assigned only when it changes.
    @Published var scene3DSelection: Scene3DSelection?
    /// The free view at display resolution on the 3D layer's host — the session's, and after leaving the one that
    /// stays until the new shot's own picture lands (rule 10). Not published: the host is told by
    /// `onScene3DPictureMoved`, so an orbit's frames cost no SwiftUI pass.
    var scene3DShown: Scene3DLivePicture?
    var onScene3DPictureMoved: (() -> Void)?
    /// The canvas window on screen and its pixels per canvas point — set by the canvas view each pass; the live
    /// picture is rendered for exactly this (§4.2: it scales with the screen, never the canvas). Nil: the whole canvas.
    var scene3DViewport: Scene3DViewport?
    /// A Move on a 3D layer is waking a session (FIGURE_3D.md §5.8): a second Move before it lands cancels it.
    var scene3DWakeWanted = false
    /// The object last selected on each 3D layer, so Move comes back to it (Q17). Editor state, never saved.
    var scene3DLastObject: [UUID: Engine3D.NodeID] = [:]
    /// `s3tap:` on `canvas.host`: taps the 3D view sent and what the last one came to (none, invisible, nogrant,
    /// miss, closed, moved, live) — so a tap that selects nothing says which step dropped it.
    @Published var scene3DTapTrail = Scene3DTapTrail()
    /// The budget the session's grant and its renders are admitted from; a test hands one of its own.
    var scene3DBudget: MemoryBudget = .shared
    /// The Select tap's pick, before a session exists (it wakes the engine: §4.3's last trigger).
    lazy var scene3DPickLane: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("scene3D pick", ObjectIdentifier(self)), name: "3D pick")
    }
    /// The shot's picture left behind on leaving (§4.1 step 2), at R1.
    lazy var scene3DLeaveLane: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("scene3D leave", ObjectIdentifier(self)), name: "3D leave")
    }
    /// Puppet's lane: the rig lives in its jobs, one at a time, newest request wins.
    lazy var puppetPictures: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("puppet", ObjectIdentifier(self)), name: "puppet bend")
    }
    /// A Liquify stroke's lift: the full-resolution replay and the new cel picture, off main (R1).
    lazy var liquifyLift: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("liquify lift", ObjectIdentifier(self)), name: "liquify lift")
    }
    /// The raster Move's lift — the piece and the hole it leaves, cut off main (R1; `beginMove`).
    lazy var moveLiftLane: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("move lift", ObjectIdentifier(self)), name: "move lift")
    }
    /// The raster Move's set-down — the piece drawn into its cel off main (R1; `commitFloatingPieceIfNeeded`).
    lazy var moveSetDownLane: LatestWins = MainActor.assumeIsolated {
        LatestWins(scheduler: .shared, key: JobKey("move set-down", ObjectIdentifier(self)), name: "move set-down")
    }
    /// A raster Move lift computing on its lane, or nil (`beginMove`).
    var moveLift: MoveLift?
    /// A raster piece being set down on its lane, or nil (`commitFloatingPieceIfNeeded`).
    var moveSetDown: MoveSetDown?
    /// What waits for the held Liquify stroke to end (`whenLiquifyEnds`), run by `endLiveEdit`.
    var liquifyEndWaiters: [() -> Void] = []
    /// What waits for a bent raster Puppet piece to be set down (`whenRasterPuppetLands`), run when the session ends.
    var puppetEndWaiters: [() -> Void] = []
    /// How many strokes drawn while the Liquify lift computes are waiting to land after it (`landAfterLiquify`).
    var landingsBehindLiquify = 0
    /// Liquify strokes started while another's lift computes, by gesture, until they take their source from the cel
    /// that lift wrote (`CanvasManager.bindWaitingLiquify`).
    var waitingLiquifies: [UUID: WaitingLiquify] = [:]
    var liveEdit: HeldEdit?

    /// The held grade as the docked controls show it — observed by those controls and by nothing
    /// else, so a slider tick redraws the slider and not the editor (`LiveEditState`, TODO (179)).
    let liveEditState = LiveEditState()

    /// **The gesture open on a Move box, or nil between gestures** — a drag of a lifted bitmap's, a
    /// transformation layer's or a Duplicate Offset's box, or one press of Mirror, Rotate or Reset.
    /// `BoxNudge` carries what it holds and why it never outlives one gesture.
    ///
    /// **Not on the `@Published` piece**, for `livePose`'s reason: the box's travel under the finger is
    /// written here on every tick and reaches the piece once, when the gesture settles. The overlay
    /// draws the box from `shownFloatingPiece`, which reads it.
    var boxNudge: BoxNudge?

    /// **Whether a finger is on a Move box** — between `moveBoxTouched` and `moveBoxLifted`. Asked by
    /// the end of a take that owned the box, which leaves a gesture still under the finger to its lift.
    private(set) var moveBoxIsTouched = false

    /// **Called synchronously when a picture the canvas shows but the document does not hold yet
    /// moves** — whatever `liveEdit` holds, a pending smart shape, a lifted bitmap's box — so the canvas
    /// re-shows it on the tick rather than on a SwiftUI pass nothing raises any more. A closure for
    /// `onTimingStrokeFrameAdvanced`'s reason; installed by `CanvasView.Coordinator`, nil headless.
    var onHeldPictureMoved: (() -> Void)?

    /// A live picture is transferred immediately before its existing display owner is released.
    /// The receiver retains the already-shown representation until an installed base covers it.
    enum LivePictureLanding {
        case fill(layerID: UUID, celID: UUID, preview: FillPreview, render: FillRenderResult, clip: CGPath?)
        case liquify(LiveCelContentEdit)
        case vectorFloat(VectorFloat)
    }
    var onLivePictureWillLand: ((LivePictureLanding) -> Void)?

    /// **Holds `curves` — whole-curve replacements of `target`'s pose components — as the pose under
    /// the finger**: shown by the canvas and the band, written nowhere. Each call replaces the last,
    /// since a drag hands over everything it has moved since touch-down. Curves that change nothing —
    /// the finger back where it began — hold nothing, and the canvas shows the document.
    ///
    /// Only inside a live edit the canvas draws as bands, which is what shows the pose and what drops
    /// it (`endLiveTransformEdit`). Raises no SwiftUI pass: `onHeldPictureMoved` tells the canvas.
    func holdLivePose(_ curves: [String: AnimationCurve], of target: KeyframeTarget) {
        guard liveTransformEdit?.movesBands == true, case .layer(let layerID) = target else { return }
        holdLivePose(poseDelta(replacing: curves, of: target).map {
            LivePose(layerID: layerID, curves: curves, pose: $0.poses)
        })
    }

    /// **Holds `held` as the pose under the finger, or nothing, and tells the canvas** — the one write
    /// of the held pose a tick makes, from a graph-node drag (above) or a Move-box drag
    /// (`holdContainerBoxPose`). Raises no SwiftUI pass. Nothing — the finger back where it began —
    /// lets a held pose go and leaves a hold of any other kind alone.
    func holdLivePose(_ held: LivePose?) {
        if let held {
            holdLiveEdit(.pose(held))
        } else {
            takeLivePose()
            onHeldPictureMoved?()
        }
    }

    /// **Writes the pose under the finger into the document — the lift** — through
    /// `setPoseChannelTracks`, as one undo step, and lets it go.
    ///
    /// The curves are folded afresh against the document as it is now rather than written as the pose
    /// held, so whatever else reached the document while the finger was down is not overwritten with
    /// the state the drag began from.
    ///
    /// - Returns: whether the document changed; false for a drag that held nothing.
    @discardableResult
    func commitLivePose() -> Bool {
        guard let held = takeLivePose() else { return false }
        return setPoseChannelTracks(.layer(id: held.layerID), curves: held.curves.mapValues { $0 })
    }

    /// Single-slot clipboard for the timeline's Copy/Paste block menu — holds a cel's content (not
    /// its position), set by `copyCel` and consumed non-destructively by `pasteCel`.
    @Published var copiedCel: CopiedCel?

    /// **What each stroke tool draws with** — the brush's and the eraser's preset, size and opacity,
    /// one `ToolProfile` per `StrokeTool`. Sizes are in canvas points (`Brush.size`'s unit); the side
    /// toolbar's sliders read and write them as a percentage of the canvas's shorter side — TODO (79),
    /// `CanvasManager+BrushSize.swift` — which is presentation only, so a document opened at a
    /// different canvas size draws the same point size and reads as a different percentage.
    @Published var toolProfiles = ToolProfiles()
    @Published var liquifyMode: LiquifyMode = .push
    /// The brush's colour — observed by the swatches that show it and by the canvas, and by nothing else,
    /// so a tick of its picker is not a pass over the editor (TODO (179); see `BrushColorState`).
    let brushColorState = BrushColorState()
    /// The colour the brush paints with — `brushColorState.color`.
    var brushColor: Color {
        get { brushColorState.color }
        set { brushColorState.color = newValue }
    }
    /// **This property's `didSet` used to be the fifth closer of an engaged whole-layer vector Move**
    /// — a real tool switch cleared `isVectorTransforming`, which the six writers of this property
    /// (`TopToolbar`'s brush/eraser/fill buttons, `selectEyedropper`, `leaveEyedropper`,
    /// `enterTextMode`) therefore did by construction rather than one door at a time. TODO item (12)
    /// stage 2 deleted the flag, and with it the reason: Move with no selection is a `vectorFloat`
    /// now, and a float is settled by `commitAllInteractiveState()`, which `TopToolbar` already calls
    /// *before* it writes this property.
    /// `LassoMoveLogicTests.testAWholeCelMoveIsSettledByCommitAllInteractiveStateAndHandsTheCanvasBack`
    /// is where that is pinned; the tool-switch doors that do **not** route through that chokepoint
    /// are TODO item (16), and they were never this `didSet`'s business.
    @Published var selectedTool: Tool = .pen {
        didSet {
            // Picking the tool beneath Path is a switch even when the tool itself hasn't changed.
            if pathSelected { pathSelected = false }
            guard oldValue != selectedTool else { return }
            ActionRecorder.ifRecording { $0.model("selectedTool", String(describing: selectedTool)) }
            // **A tool picked by any other door than a momentary tool's own entry and exit ends the
            // path back** (`ToolReturnPath`), and with it the priming: **a primed object lives exactly
            // as long as `.place` is current or on the path** — the eyedropper armed straight from it
            // hands back to it (`Tool.place`). So no door that switches tools has to remember to.
            if !selectedTool.isMomentary { toolReturnPath.abandon() }
            if selectedTool != .place, !toolReturnPath.passesThrough(.place) { primedObject = nil }
            // Picking a drawing tool puts a selected figure down (FIGURE_3D.md §4.1); the eyedropper's one
            // tap is not a pick of a tool.
            if !selectedTool.isMomentary { leaveScene3D(.drawingTool) }
        }
    }
    /// The tools the momentary ones — the eyedropper's one tap, a primed object's one placement — hand
    /// back to. Not `@Published`: nothing renders it, and republishing on a field the artist cannot
    /// see would invalidate every observer of this object for nothing.
    var toolReturnPath = ToolReturnPath()

    /// Selects `tool`, a momentary one (`Tool.isMomentary`), remembering the tool it interrupts.
    func enterMomentaryTool(_ tool: Tool) {
        toolReturnPath.enter(tool, from: selectedTool)
        selectedTool = tool
    }

    /// Hands the canvas back to the tool beneath the momentary one — the pen if nothing was recorded.
    func leaveMomentaryTool() {
        selectedTool = toolReturnPath.leave()
    }

    /// **The object the Add menu primed for the next pen-down** — `Tool.place`'s payload, TODO (149).
    /// Nil whenever the tool is not `.place` (see `selectedTool`'s `didSet`), and `@Published` because
    /// the Add icon, the Add rows and the left rail's gradient Width slider all render it. Written
    /// through `primeObject` and cleared through `leavePlacement`; the file that does both is
    /// `CanvasManager+Placement.swift`.
    ///
    /// **It owns a primed clip's picked file**: a clip that is replaced or dropped without being
    /// placed is deleted here, so no door out of priming has to remember to.
    @Published var primedObject: PrimedObject? {
        didSet {
            guard oldValue != primedObject else { return }
            ActionRecorder.ifRecording { $0.model("primedObject", primedObject?.name ?? "none") }
            if case .media(let old)? = oldValue, case .video(let url) = old.source,
               primedObject?.mediaFileURL != url {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
    /// The press and the pen of the placement in progress — nil between touches. Not `@Published`:
    /// the pen moves at the hardware's rate and the preview is pushed to its overlay directly
    /// (`CanvasView.Coordinator.handlePlacementPress`), so a SwiftUI pass per sample would buy nothing.
    var placementDrag: PlacementDrag?
    /// **How wide a dragged-out gradient is, as a fraction of the artwork's longer side** — the left
    /// rail's Width slider while a gradient is primed. Held here rather than on the slider so it
    /// outlives the priming: the next gradient starts as wide as the last one ended.
    @Published var gradientWidthFraction: Double = 1
    /// **Where the next pick lands** — the brush swatch, or one end of a recolour pair (TODO (60)).
    /// `@Published`, unlike the field above, because the recolour panel *does* render it: the
    /// eyedropper button beside the swatch that is armed is highlighted so the artist can see which
    /// swatch their next canvas tap will fill. See `CanvasManager+Eyedropper.swift`.
    @Published var eyedropperDestination: EyedropperDestination = .brushColor
    /// **What a brush-colour pick reads** — this layer's own pixels or the finished composite. Saved
    /// with the document (`EditorStateManifest`) and switched from the colour panel's top right
    /// (`ColorPickerPanel.eyedropperMode`). `@Published` because that switch renders it.
    @Published var eyedropperMode: Eyedropper.Mode = .layer
    /// **Whether only the Apple Pencil draws** — the inverse of Settings → Fingers Can Paint. About the
    /// artist's hardware, not any one drawing, so it is app-wide (`AppSettings`) and handed to each
    /// document by `AppSettingsKeeper`; off on a manager nothing has handed it to.
    ///
    /// Recorded by the action recorder, because it is the gate that decides whether a `.direct` touch
    /// draws at all — a recording showing finger touches that produce no stroke is explained entirely
    /// by this being `true` somewhere above them.
    @Published var pencilOnlyDrawing = false {
        didSet { recordSwitch("pencilOnlyDrawing", from: oldValue, to: pencilOnlyDrawing) }
    }

    /// Whether a save keeps this scene's baked frames for the next launch (`KeptBakes`). App-wide
    /// (`AppSettings`), handed to each document by `AppSettingsKeeper`; off on a manager nothing has
    /// handed it to.
    @Published var keepsBakedFrames = false

    /// The token of the package this document was opened from (`KeptBakes.token`), until the first baker
    /// of the session takes it: the one moment the document is known to be what the package holds, so
    /// the only moment a kept bake may stand for a frame. Nil for a new scene, and for every baker
    /// after the first.
    var packageBakeToken: String?

    /// How large the live canvas's composites are rendered — see `RenderResolution`, which carries
    /// what it does and does not reach. App-wide (`AppSettings`), handed to each document by
    /// `AppSettingsKeeper`; `.full` on a manager nothing has handed it to.
    @Published var renderResolution: RenderResolution = .full {
        didSet {
            guard oldValue != renderResolution else { return }
            // Recorded for the reason `pencilOnlyDrawing` is: a recording whose canvas looks soft, or
            // whose composites are unexpectedly cheap, is explained entirely by this line.
            ActionRecorder.ifRecording { $0.model("renderResolution", renderResolution.rawValue) }
        }
    }

    /// User-imported custom brushes **this document must carry tip files for** — BRUSH.md §8.1's
    /// second half, read by `ProjectStore.importedTextureFileNames` so a saved package is
    /// self-contained. Persisted per project via `ProjectManifest`.
    ///
    /// **Not the palette any more, and the distinction is §8.1's.** It used to be both: the picker
    /// showed `BrushLibrary.defaults + customBrushes`, so the artist's own brushes lived in whichever
    /// project happened to be open and a brush imported in one document was unpickable in the next.
    /// The palette is the *library* now — app-level, `BrushLibraryStore` — and this is what stays,
    /// unchanged, so the texture copy keeps working. `adoptRestoredBrushesIntoLibrary` is the one
    /// crossing: a project made on another device restores brushes this library has never seen, and
    /// they are taken in rather than left drawable-but-unpickable.
    @Published var customBrushes: [Brush] = []

    /// **The artist's brush library** — BRUSH.md §8.1's app-level collection, persisted across
    /// documents in `Documents/Brushes/library.json`.
    ///
    /// Computed rather than a stored `= .shared`, so merely constructing a `CanvasManager` — which
    /// every logic test does — does not force the shared store into existence and touch the file
    /// system. A test that wants its own library sets `brushLibraryOverride`.
    var brushLibrary: BrushLibraryStore { brushLibraryOverride ?? .shared }
    /// Tests only; see `brushLibrary`.
    var brushLibraryOverride: BrushLibraryStore?

    /// Every brush offered in the menu — the whole library, in group order.
    var availableBrushes: [Brush] { brushLibrary.allBrushes }

    /// **Makes `preset` the one `tool` draws with**, at the preset's own size and opacity — picking a
    /// preset from a menu re-baselines both. The brush's pick also retargets `selectedTool` at the
    /// preset's tool (`.pencil` for the Pencil preset, `.pen` otherwise), but only while the active tool
    /// is one that *has* a paint-brush preset; the eraser's pick never touches the tool, because
    /// picking an eraser shape only makes sense while already erasing.
    ///
    /// **The condition is `Tool.followsBrushPresetSelection`, not a list written here.** It was
    /// `selectedTool != .eraser && selectedTool != .fill`, and `.eyedropper` and `.text` were both
    /// added to `Tool` after that line without being added to it. See that property for what the
    /// `.text` case in particular was capable of stranding.
    func selectPreset(_ preset: Brush, for tool: StrokeTool) {
        toolProfiles[tool] = ToolProfile(preset: preset)
        switch tool {
        case .brush:
            guard selectedTool.followsBrushPresetSelection else { return }
            // `brush.shape == .pencil` until BRUSH.md §12 stage 5, which is a question `BrushTip`
            // deliberately cannot answer: a pencil and a pen are both a `.round` tip and differ only
            // in hardness, spacing and dynamics. Which *preset* this is belongs to the library —
            // see `BrushLibrary.isPencilPreset` for why it is not a field on `Brush`.
            selectedTool = BrushLibrary.isPencilPreset(preset) ? .pencil : .pen
        case .eraser, .liquify:
            break
        }
    }

    /// **Takes the library's current value for every tool's selected preset** — BRUSH.md §7's
    /// *"edits currently apply to a live copy and are lost when the preset changes"*, at the one
    /// place that half of it could not reach.
    ///
    /// A scene carries each tool's preset whole (`SceneTools.profiles`), and a new scene starts from
    /// the **literals** `BrushLibrary.roundSoft` / `.roundHard` — right on a device with no library,
    /// and wrong the moment the preset has been edited, here or in another scene: MEASURED as a red UI
    /// test where an edit survived closing the editor and did not survive a relaunch, with the library
    /// file holding the edit the whole time and the menu row beside the editor drawing it. A preset's
    /// parameters are app-wide (the owner's ruling for TODO (176), row A8), so the library's version is
    /// the one the next stroke uses; the ids are written down, so the library can be asked.
    ///
    /// **Only the preset moves.** The size and opacity are the scene's own (rows A3 and A4) and are
    /// what the artist left them at; the tool is not retargeted — this is not a selection, it is the
    /// same selection catching up. The ink already in the scene keeps the brushes it was drawn with
    /// (its brush table), so an edit reaches only new strokes, as the owner asked.
    func adoptLibrarySelections() {
        for tool in StrokeTool.allCases {
            if let stored = brushLibrary.brush(withID: toolProfiles[tool].preset.id), stored != toolProfiles[tool].preset {
                toolProfiles[tool].preset = stored
            }
        }
    }

    /// Adds a freshly-imported custom brush to the library and makes it the active brush.
    ///
    /// It lands in **the group the menu is showing** where the caller names one, else in the library's
    /// last group, so what the artist just imported is on screen when the picker closes rather than
    /// somewhere they have to go and find. It is also recorded in `customBrushes`, which is what makes
    /// the project package carry its tip PNG.
    func addCustomBrush(_ brush: Brush, toGroup groupID: UUID? = nil) {
        customBrushes.append(brush)
        brushLibrary.add(brush, toGroup: groupID)
        selectPreset(brush, for: .brush)
    }

    /// The name of the group a restored project's own brushes are taken into — see
    /// `adoptRestoredBrushesIntoLibrary`.
    static let importedBrushGroupName = "Imported"

    /// **Takes a just-opened project's imported brushes into the library** so they are pickable and
    /// not merely drawable.
    ///
    /// `ProjectStore` restores `customBrushes` from the manifest and copies the project's own tip PNGs
    /// back into the brush library (`BrushStorage`); on a device whose library has never held them
    /// — the file came from another iPad — nothing else would ever list them. Additive and id-keyed,
    /// so opening the same project twice adds nothing the second time.
    func adoptRestoredBrushesIntoLibrary() {
        guard !customBrushes.isEmpty else { return }
        brushLibrary.adopt(customBrushes, intoGroupNamed: Self.importedBrushGroupName)
    }

    /// **The artist's brush import, end to end** — BRUSH.md §12 stage 5. Turns a picked image into a
    /// tip, mints a brush that stamps it, adds it to the palette and selects it, so the next stroke
    /// is drawn with what was just imported and there is no second step to find.
    ///
    /// `BrushSettingsPanel` supplies the image and renders whatever this throws
    /// (`BrushTipImport.Failure`), and holds no other part of the rule. That split is the point:
    /// three features reached the owner's iPad unusable behind a green model-level suite, and the
    /// one thing none of those suites could reach was the path an artist actually walks. All of it
    /// but the photo picker is on this side of the line now.
    /// Loads the selected photo through the picker-provided transfer, then uses the existing
    /// image import. The current-selection closure belongs to that view's task lifetime.
    @MainActor
    @discardableResult
    func importCustomBrush(loadingData loadData: () async throws -> Data?,
                           whileCurrent isCurrent: () -> Bool) async throws -> Brush {
        func requireCurrent() throws {
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }
        }
        try requireCurrent()
        let data: Data?
        do { data = try await loadData() }
        catch {
            try requireCurrent()
            throw BrushTipImport.Failure.couldNotLoadImage
        }
        try requireCurrent()
        guard let data, let image = UIImage(data: data) else { throw BrushTipImport.Failure.couldNotLoadImage }
        return try importCustomBrush(from: image)
    }

    @discardableResult
    func importCustomBrush(from image: UIImage) throws -> Brush {
        let brush = Brush(name: DefaultName.next(stem: "Custom", among: customBrushes.map(\.name)),
                          tip: try BrushTipImport.importTip(from: image),
                          size: 24, dab: BrushDabSettings(spacing: 0.12))
        addCustomBrush(brush)
        return brush
    }

    // MARK: - Eraser (functions like the brush tool — same shape/dynamics/spacing — but
    // `BrushStamper` composites its stamps with `.destinationOut` instead of painting `brushColor`.
    // Its preset, size and opacity are `toolProfiles.eraser`.)

    /// Which of the vector-eraser behaviours (see `VectorEraserMode` in Tool.swift) the eraser
    /// uses. Only consulted while the active layer is `.vector`: on a raster layer the eraser is a
    /// plain `.destinationOut` brush, so `EraserSettingsPanel` hides its picker there entirely.
    ///
    /// Lives beside the eraser's profile rather than inside its preset because it is not a property
    /// of the *stamp* — the same eraser preset cuts or shaves depending on
    /// this, and switching presets (which re-baselines size/opacity) must not silently change which
    /// mode you're erasing in. Also what `VectorEraserMode.isStabilized` reads, so
    /// `StrokeCanvasView` can decide per-mode whether to smooth the input path.
    ///
    /// A new document starts on `VectorEraserMode.default`.
    @Published var vectorEraserMode: VectorEraserMode = .default

    /// **The universal eraser** — TODO (82). On, an eraser gesture on a vector layer is committed to
    /// *every* visible vector layer's shown cel that it erases something on, as one undo step
    /// (`commitUniversalErase`); off, it reaches the active layer alone. A cel it touches no ink of
    /// gets nothing, which is (81)'s rule applied per layer rather than a second one.
    ///
    /// Beside `vectorEraserMode` for the same reason that is here and not on the brush: it is how the
    /// eraser is *aimed*, not what its stamp is, and it persists with the mode in the manifest.
    @Published var universalEraser = false

    // MARK: - Real-size stamp preview

    /// Which size slider, if any, currently has a finger on it — the whole visibility rule for the
    /// real-size stamp preview. See `SizePreview.swift`; raised on touch-down and lowered on lift by
    /// `View.sizePreviewSlider`, drawn by `DrawingView`'s overlay.
    @Published var sizePreview = SizePreviewVisibility() {
        didSet {
            guard sizePreview.isVisible != oldValue.isVisible else { return }
            if sizePreview.isVisible {
                sizePreviewRaiseCount += 1
                canvasDisplayScale.beginPublishing()
            } else {
                canvasDisplayScale.endPublishing()
            }
        }
    }

    /// How many times a preview has been raised this launch.
    ///
    /// **Observability, and nothing in the app reads it.** The preview exists only while a finger is
    /// down on the slider, and XCUITest cannot query the tree in the middle of its own gesture, so
    /// "did touch-*down* raise it?" — the owner's actual requirement, as distinct from "did dragging
    /// raise it" — is unanswerable from outside unless the fact outlives the lift. Same job
    /// `CanvasView.Coordinator.midStrokeEntryCount` does for the sandwich, and surfaced the same way:
    /// a marker in `DrawingView` that a test can read.
    @Published private(set) var sizePreviewRaiseCount: Int = 0

    /// Screen points per canvas point, live. Written by `CanvasView.Coordinator.publishCanvasState`,
    /// read by the stamp preview so its dab is the size the mark will actually land as rather than
    /// the size the slider says. Its own object rather than a property here — see
    /// `CanvasDisplayScale`, which explains why republishing this manager on every pinch frame is not
    /// an option.
    let canvasDisplayScale = CanvasDisplayScale()

    /// The fill tool's settings — observed by the views that show them and by nothing else, so a
    /// slider tick is not a pass over the editor (TODO (157); see `FillSettings`).
    let fillSettings = FillSettings()

    /// The colour panel's picker type, Recent colours and selected palette in this scene — observed by
    /// the panel and nothing else, for `fillSettings`' reason (see `ColorPanelState`).
    let colorPanel = ColorPanelState()

    /// Which kind of fill the fill tool performs — a type option under the one tool, not a second
    /// tool. `.lasso` takes its gesture from `SelectionOverlayView` instead of the fill press
    /// recognizer; see `CanvasView.Coordinator.updateSelectionOverlay`.
    @Published var fillMode: FillMode = .flood


    @Published var canvasBackgroundColor: Color = .white
    @Published var isCanvasBackgroundVisible: Bool = true

    /// **The rates the document may be set to** — KEYFRAMES.md §2.7, *"an editable fps control ships
    /// with this feature, so the artist can take the document below 24."*
    ///
    /// **A range rather than a list of blessed rates**, because the ask is about working *slower* and
    /// an artist roughing timing at 7 fps is doing the thing the ruling is for. `fpsPresets` below is
    /// the list; it is a set of shortcuts within this range and not a constraint on it.
    ///
    /// The floor is 1 and not 0 for a reason the app is already full of: `fps` is a divisor on four
    /// paths — `PlaybackClock.framesDue`, `VideoFrameMap.frameForFrameSpeed`, `FrameExport.init` and
    /// `ExportSheet`'s duration — and every one of them carries its own `max(fps, 1)` because nothing
    /// upstream ever promised anything. `fps`'s `didSet` is that promise now.
    static let fpsRange: ClosedRange<Int> = 1...60

    /// The rates the fps panel offers as one tap each. 24 is where a document starts; 12 and 8 are
    /// twos and threes of it, which is the working rate the ruling was asked for.
    static let fpsPresets: [Int] = [8, 12, 24, 30, 60]

    /// The document's frame rate, in frames per second.
    ///
    /// **Live during playback.** `PlaybackClock` takes `fps` as an argument to `framesDue` rather than
    /// capturing `1/fps` at play time, so a change here is obeyed on the next tick — see
    /// `rebasePlaybackClock` and `PlaybackClock`'s own third bullet.
    ///
    /// **Not undoable, and that is the shipped precedent rather than an omission.** `projectName`,
    /// `canvasBackgroundColor` and `isCanvasBackgroundVisible` are the other document-level settings
    /// and none of them registers a step either; they are properties of the document rather than
    /// edits to the drawing, and an undo stack that interleaves "un-name the scene" with "un-draw
    /// that line" is not the stack the artist pressed the button for.
    /// **Computed over a private `@Published`, and that is not a style choice.** A `didSet` clamp
    /// looks equivalent and is not: `@Published` emits from `willSet`, so the raw value reaches every
    /// observer *before* the clamp runs and the corrected one arrives behind it. MEASURED — a sink on
    /// the projected publisher read `[999, 60]` where the invariant says it may only ever read `[60]`.
    /// Clamping on the way in is what makes the range a promise rather than a repair.
    var fps: Int {
        get { clampedFPS }
        set {
            // **The only place that can promise the range.** It catches two things the stepper
            // cannot: a manifest written by a build that had no range (TODO's standing "no document
            // has to survive" permission cuts the other way here — a legacy `fps: 0` divides by zero
            // rather than merely looking wrong), and any future writer.
            let clamped = min(max(newValue, Self.fpsRange.lowerBound), Self.fpsRange.upperBound)
            // **Held for the length of a live take**, because the rate is one of the take's two
            // arithmetics rather than a setting beside it. `ValueRecording.resampled` maps its i-th
            // stop to `startFrame + i` *because* the playhead advanced at `fps` from the same
            // instant; `PlaybackClock` takes the rate per tick, so a change here would move the
            // playhead at the new rate while the resample divided the whole take by it, and the
            // keys would land on frames the artist never watched. The panel greys its arrows and
            // its presets from `canDecreaseFPS`/`canIncreaseFPS` below, so this is the second line
            // of a visible refusal rather than a silent clamp.
            guard !isRecording else { return }
            guard clamped != clampedFPS else { return }
            clampedFPS = clamped
            // Playback derives the playhead from elapsed time at the *current* rate, so a change
            // here is live. Re-basing is what keeps it from being retroactive: without it the whole
            // elapsed span would be re-divided by the new rate and the playhead would jump.
            rebasePlaybackClock()
        }
    }

    /// `fps`'s storage. Private, so the clamp above cannot be gone around; `@Published` so that
    /// `objectWillChange` still fires and the timeline's readout still redraws.
    @Published private var clampedFPS: Int = 24

    /// **Whether a live take is armed** — KEYFRAMES.md §5, stage 7. Observable for the same reason
    /// `isPlaying` is: the record button and anything else that behaves differently mid-take reads
    /// it, and a flag on one view is a flag nothing else can see.
    ///
    /// **`startRecording` and `stopRecording` are its only writers** — it is not `private(set)` only
    /// because they live in `CanvasManager+Recording.swift` and `private(set)` is file-scoped.
    /// `RecordingLogicTests` pins that it never disagrees with `recordingTake`.
    @Published var isRecording: Bool = false

    /// **Whether the recorder is armed and waiting for a pencil** — the owner's 2026-09-09 ruling,
    /// which split arming from starting: *"You press the record button and it turns blue, but
    /// nothing happens. Then, you go and put your pencil on a slider or move box, and playback
    /// automatically starts."*
    ///
    /// **Armed is not recording, and the two are never both true.** Arming moves nothing — no
    /// playback, no take, no undo step, no snapshot — and the whole of what it does is make the next
    /// landing on a recordable surface start a take. `beginArmedTake` is the one transition between
    /// them and it clears this flag as it sets `isRecording`.
    ///
    /// **An arm ends in exactly three ways**, and they are worth stating together because a mode
    /// that leaks into a later gesture is a trap and a mode that vanishes unannounced is another:
    /// a take begins, the record button is pressed again, or the graph editor closes (see
    /// `isGraphEditorOpen`, which is where the button lives). Nothing else drops it — an artist may
    /// arm, scrub, pick another tool, undo, and then land on a slider, and the take they get is the
    /// one they asked for, with the button blue the whole time to say so.
    @Published var isRecordingArmed: Bool = false

    /// The armed take, and the reason it is **not** `@Published`: every recorded sample writes it, at
    /// the control's own rate, and publishing that would redraw the timeline once per sample of a
    /// take — the same cost `onionSkin` was made one value to avoid. `isRecording` above is the
    /// observable half, and it changes twice a take.
    var recordingTake: RecordingTake?

    /// **Whether a timing stroke is under the pen right now** — KEYFRAMES.md §7, stage 10: the
    /// artist is drawing on the canvas while a take runs, and the ink is being shared out among the
    /// cels the playhead crosses.
    ///
    /// Not `@Published`, and that is deliberate rather than an oversight: it changes at pen-down and
    /// pen-up, and both of those already raise a SwiftUI pass through the prepared stroke begin action or `onStrokeEnded`
    /// (`CanvasView` calls `applySandwichPresentationNow` on each). Publishing it would add a second
    /// pass for a value the first one already carries. `isSandwichStrokeLive` on the coordinator is
    /// the shipped precedent for exactly this shape, and this flag is here rather than beside it
    /// because two things in the *model* read it — the admitted playhead change, and
    /// `canvasInteractionBegan`.
    var timingStrokeIsLive = false

    /// **Called synchronously when the playhead moves while a timing stroke is live**, so the cel the
    /// gesture is writing into changes on the tick rather than on the SwiftUI pass that follows it.
    ///
    /// A closure rather than an `@Published` the canvas observes, for one measured reason: the cut
    /// has to happen between the tick and the next touch sample, and a SwiftUI pass is neither
    /// synchronous with the tick nor guaranteed to run before the pen moves again. Samples that
    /// arrived in that window would be attributed to the cel the playhead has already left — sub-frame
    /// jitter on an ordinary edit, but this feature's entire content is *which frame a mark was made
    /// on*. `wallClock` is the shipped precedent for a closure on this class.
    ///
    /// Installed by `CanvasView.Coordinator`; nil in every headless test that does not need it.
    var onTimingStrokeFrameAdvanced: (() -> Void)?

    /// Whether `stepFPS(by:)` has anywhere to go in each direction.
    ///
    /// **The controls read these and disable themselves**, which is what makes the refusal visible:
    /// an artist at 1 fps sees a greyed minus rather than pressing a live-looking button that does
    /// nothing. A silently clamped write is the shape of defect this repo has already filed twice —
    /// a `Bool` returned and discarded, and a `beginContainerPoseMove` that refused in silence.
    ///
    /// **Both answer false for the length of a take**, which is what makes the setter's hold above
    /// visible: the arrows and the presets grey together, so an artist mid-take sees a panel that
    /// has nowhere to go rather than pressing a live-looking control that does nothing.
    var canDecreaseFPS: Bool { !isRecording && fps > Self.fpsRange.lowerBound }
    var canIncreaseFPS: Bool { !isRecording && fps < Self.fpsRange.upperBound }

    /// Nudge the frame rate by `delta`, refusing rather than clamping when that would leave the range.
    ///
    /// **Refuses rather than clamps** so that the two answers are distinguishable: an artist at 2 fps
    /// pressing minus twice should land on 1 and then be told no, not land on 1 twice and wonder
    /// whether the button works. The view disables the button at the same boundary, so this is the
    /// second line of the same rule rather than the only one.
    ///
    /// - Returns: whether the rate changed.
    @discardableResult
    func stepFPS(by delta: Int) -> Bool {
        let wanted = fps + delta
        guard Self.fpsRange.contains(wanted) else { return false }
        // **Answered by reading the property back, not by predicting it.** The range is not the only
        // thing that can refuse a write — a live take holds the rate too — and a `Bool` that says
        // "changed" when nothing did is this repo's own filed defect. Observing the write means any
        // future hold is reported here without this method being told about it.
        let before = fps
        fps = wanted
        return fps != before
    }
    /// The accepted document frame. Admission runs against a proposed value before publishing it;
    /// outgoing edits still see their accepted time while the shared transition prepares incoming ink.
    var currentFrame: Int {
        get { acceptedFrame }
        set {
            let previousFrame = acceptedFrame
            if newValue != previousFrame {
                guard handleActiveContextChanged(proposingFrame: newValue) else { return }
            }
            acceptedFrame = newValue
            guard previousFrame != newValue else { return }
            if !isPlaying, soundStorage != nil || !soundTracks.isEmpty { parkSound() }
            // The outgoing edit has settled. Publish the accepted frame before timing cuts the
            // live stroke, then record the action.
            if timingStrokeIsLive { onTimingStrokeFrameAdvanced?() }
            // A live 3D session shows the figure at the frame it is on (FIGURE_3D.md §4.5's frame step while Live).
            scene3DShotMayHaveChanged()
            ActionRecorder.ifRecording { $0.model("currentFrame", String(currentFrame)) }
        }
    }
    @Published private var acceptedFrame: Int = 0
    @Published var isOnionSkinEnabled: Bool = true

    /// **Whether a ghost should be on screen at this instant** — the artist's toggle, and the one
    /// rule that is about *when* rather than about what.
    ///
    /// The owner, 2026-09-09, asked what the onion skin should do while the animation plays:
    /// *"Hide it during playback"*. Ghosts go when play is pressed and come back when it stops.
    ///
    /// **Not merely cosmetic, and the cost is on a background core rather than this one.** §17 gave
    /// the ghost its own queue, so it costs the main thread nothing now; what it still costs is
    /// MEASURED at 37.6 ms of `onionComposite` and 31.0 ms of `onionInk` per operation on the
    /// owner's iPad 9 at 2048² — real work on a two-big-core A13 that is already running the baker,
    /// and during playback it is spent drawing neighbouring drawings *over the animation the artist
    /// is watching*. Hiding it also lets `updateOnionSkin`'s `blank()` drop the skin-sized images,
    /// which is memory handed back at exactly the moment the frame ring wants it.
    ///
    /// Checked by `OnionSkinSettingsSource.visibleGhosts(for:)` before gathering neighbours.
    var showsOnionSkin: Bool { isOnionSkinEnabled && !isPlaying }

    /// Onion settings have their own publisher: opacity ticks must update the panel and canvas without
    /// sending `objectWillChange` through the whole editor (TODO 189). The Codable value remains the
    /// boundary used by scene persistence.
    let onionSkinState = OnionSkinState()
    var onionSkin: OnionSkinSettings {
        get { onionSkinState.settings }
        set { onionSkinState.settings = newValue }
    }
    @Published var isLoopEnabled: Bool = true
    /// The frame range playback loops within, set via the ruler's frame-number tap menu. Nil means
    /// "the whole scene"; highlighted blue across its span once set, independent of `isLoopEnabled`.
    @Published var loopStartFrame: Int?
    @Published var loopEndFrame: Int?

    /// Where the artist left the canvas — zoom, rotation, pan — written by `CanvasView.Coordinator`
    /// when a navigation gesture commits and read by it once, when the canvas first gets its bounds.
    /// Saved with the document (`EditorStateManifest`) so the round trip through the gallery comes
    /// back to the same view. **Not `@Published`, deliberately**: a pan must raise no SwiftUI pass
    /// (see `applyTransform`), and nothing draws from this field — the coordinator owns the live
    /// transform and this is its record.
    var viewTransform: CanvasViewTransform?

    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    /// The single global undo/redo stack for every mutating action in the document — strokes,
    /// fills, layer/folder structure, and animation-timeline edits alike. See `UndoHistory`.
    let history: UndoHistory

    /// Records one undoable action against the global `history` and refreshes `canUndo`/`canRedo`.
    /// The shared entry point every call site (content edits and structural edits alike) funnels
    /// through, so undo/redo bookkeeping lives in exactly one place.
    ///
    /// `cost` is what the closures hold outright; `spillables` are the picture versions they keep alive,
    /// which the history lets the memory manager write to disk (`UndoHistory`).
    func recordUndo(label: HistoryActionLabel, cost: Int = 0, spillables: [any UndoSpillable] = [],
                    soundAssets: Set<SoundAssetID> = [],
                    prepareUndo: @escaping () -> Bool = { true }, prepareRedo: @escaping () -> Bool = { true },
                    undo: @escaping () -> Void, redo: @escaping () -> Void) {
        let action = UndoHistory.Action(label: label, cost: cost, spillables: spillables, soundAssets: soundAssets,
                                        prepareUndo: prepareUndo, prepareRedo: prepareRedo,
                                        undo: undo, redo: redo)
        // Inside `withCompoundUndo` the step is held and recorded with its siblings as one.
        if compoundUndoDepth > 0 {
            compoundUndoActions.append(action)
            return
        }
        history.record(action)
        noteStructureWrite()
        refreshUndoRedoState()
        documentEdited.send()
    }

    /// **The document changed, in the sense the undo history means it** — TODO (76)'s edit signal.
    /// Sent from `recordUndo`, which every mutating action funnels through, and from undo, redo and
    /// the one `extendLast` site, so the autosave's definition of an edit is the app's own rather
    /// than a second list of mutation sites. A `PassthroughSubject` for `thumbnailInstalled`'s
    /// reason: `ContentView` alone listens, and a `@Published` would wake every observer.
    let documentEdited = PassthroughSubject<Void, Never>()

    /// **A stroke is under the pen right now** — set by `CanvasView.Coordinator` from the stroke
    /// view's began/ended/cancelled callbacks, the same three that latch its `isSandwichStrokeLive`.
    /// The autosave reads it and waits: a snapshot taken mid-stroke would share the cel's bitmap
    /// copy-on-write and hand the next dab a canvas-sized copy to pay for. Not `@Published`, for the
    /// reason a dab publishes nothing (RENDER.md §5.2).
    var strokeIsLive = false

    /// Fires whenever a real drawing/fill interaction begins on the canvas — `DrawingView` uses this
    /// to auto-dismiss whatever top-bar dropdown is open, so the first touch both closes the menu
    /// and performs the stroke/fill, rather than being swallowed by a dismiss tap first.
    ///
    /// **Do not send this directly; call `canvasInteractionBegan()`**, which is the one place that
    /// decides what a canvas touch closes. The presentations over the canvas are not among them: they
    /// close themselves on any outside touch (`AnchoredMenuRouter`).
    let interactionBegan = PassthroughSubject<Void, Never>()

    /// **A finger held down beside a drag, and what it does** — see `ModifierHold`. Here because the
    /// canvas's handle drags and smart shape, and the timeline's graph drags, both declare themselves
    /// to it, and this is the one object they share.
    let modifierHold = ModifierHold()

    /// The lone finger `canvasInteractionBegan` is waiting on, if there is one — see
    /// `CanvasTouchSettle`.
    private var touchSettle = CanvasTouchSettle()

    /// Cancels the timer that will end the watch, or nil when none is running.
    private var cancelSettleWindow: (() -> Void)?

    /// Starts the watch window's timer and returns the way to cancel it. A seam so a logic test can
    /// settle a finger by hand instead of by sleeping; the default is the main queue.
    var scheduleSettleWindow: (TimeInterval, @escaping () -> Void) -> () -> Void = { delay, work in
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    // MARK: - Open presentations

    /// Which of the editor's presentations are on screen right now.
    ///
    /// Maintained by `View.canvasPresentation(_:isPresented:)` and its drawing-less twin, which are
    /// the only ways a `CanvasPresentation` is declared. Nothing in the app reads this to decide
    /// layout — it is what a device capture reads to say which presentation was up when the canvas
    /// stopped, and what a logic test reads to drive the registration with no simulator.
    @Published private(set) var openPresentations: Set<CanvasPresentation> = []

    func presentationDidAppear(_ presentation: CanvasPresentation) {
        guard openPresentations.insert(presentation).inserted else { return }
        ActionRecorder.ifRecording { $0.model("presentation.shown", presentation.rawValue) }
    }

    func presentationDidDisappear(_ presentation: CanvasPresentation) {
        guard openPresentations.remove(presentation) != nil else { return }
        ActionRecorder.ifRecording { $0.model("presentation.dismissed", presentation.rawValue) }
    }

    /// **The one place a canvas touch becomes an interaction**, and the only place that decides what
    /// it closes and stops: playback ends (unless a take may carry on through it), and the
    /// `activePanel` subscribers close the top-bar dropdowns and the layer rail. Called from every
    /// canvas-touch site in `CanvasView` — `strokeRecognizer.onSingleTouchBegan`, `handleMoveBoxCommit`,
    /// `moveBoxTouchDown`, `handleTextPress`, `handleCatchAllTap`, `handleFillPress` and
    /// `handleEyedropperPress` — rather than a `.send()` at each of them.
    ///
    /// **A finger is not an interaction until it has been watched** (`CanvasTouchSettle`), which is
    /// what keeps a two-finger pan or pinch from closing a panel or stopping the playhead (TODO (117)
    /// and (130)). A hand lands the two fingers of a pan 10–20 ms apart, so the first reaches the
    /// canvas alone and looks exactly like the tap or stroke it is not; acting on it would close the
    /// effect settings bar and the text panel and stop playback before the second arrives. The rule is
    /// about *when the touch counts*, not about which menu it reaches, so no panel needs a defence of
    /// its own against it.
    ///
    /// - Parameters:
    ///   - mayContinueTake: whether this touch is on a surface a live take can keep recording from —
    ///     the drawing canvas (§7), or the Move box (§5). A take ends when playback does, so a
    ///     touch that is part of one must not be what stops it.
    ///   - mayBeATransform: whether this touch might be the first finger of a two-finger transform.
    ///     True for a finger; false for the pencil, which cannot be half of one and so acts at once,
    ///     and for a tap that has already lifted. It is false by default because acting at once is
    ///     what a caller that has not thought about it expects, and what every logic test written
    ///     before this parameter asserts.
    func canvasInteractionBegan(mayContinueTake: Bool = false, mayBeATransform: Bool = false) {
        // Any touch on the canvas ends a step's settle at once — a finger that turns out to draw must
        // land on a host that is drawing itself, and one that pans is not stepping either.
        endFrameStepSettle()
        guard mayBeATransform else {
            touchSettle.supersede()
            endSettleWindow()
            settleInteraction(mayContinueTake: mayContinueTake)
            return
        }
        apply(touchSettle.fingerLanded(mayContinueTake: mayContinueTake))
    }

    /// `CanvasTouchCore` says how many touches are on the canvas, which is what
    /// tells a watched finger it is no longer alone (`CanvasTouchSettle.touchCountChanged`).
    func canvasTouchCountChanged(_ total: Int) {
        apply(touchSettle.touchCountChanged(to: total))
    }

    private func apply(_ verdict: CanvasTouchSettle.Verdict) {
        switch verdict {
        case .nothing:
            break
        case .watch:
            holdPlayback()
            cancelSettleWindow = scheduleSettleWindow(CanvasTouchSettle.window) { [weak self] in
                guard let self else { return }
                self.cancelSettleWindow = nil
                self.apply(self.touchSettle.windowElapsed())
            }
        case .settled(let landing):
            endSettleWindow()
            settleInteraction(mayContinueTake: landing.mayContinueTake)
        case .transform:
            endSettleWindow()
            releasePlaybackHold()
        }
    }

    private func endSettleWindow() {
        cancelSettleWindow?()
        cancelSettleWindow = nil
    }

    /// A canvas touch that is an edit, a tap or a stroke, and not half of a transform: what it
    /// stops and what it closes.
    private func settleInteraction(mayContinueTake: Bool) {
        // A touch that is about to become an edit ends playback. The playhead moving under the
        // artist's hand is the whole hazard: a tick lands mid-gesture, `currentFrame`'s `didSet`
        // commits the float and clears the selection through `handleActiveContextChanged`, and the
        // gesture finishes against a different cel than it started on.
        //
        // Here rather than in `beginCanvasEdit`, which would be the tempting chokepoint and is a
        // recursion: `handleActiveContextChanged` calls `beginCanvasEdit`, and it runs on every
        // playback tick, so playback would stop itself on its first frame.
        //
        // **The exception is KEYFRAMES.md §7's timing recorder, and it is the narrowest one that
        // works.** Stage 10 makes the canvas a recordable surface, so "the gesture finishes against
        // a different cel than it started on" stops being the hazard and becomes the feature — but
        // only for a stroke, and only while a take is actually running. Every other way into this
        // method still stops playback, which is why this is a parameter rather than a bare
        // `isRecording` test: a fill tap or an eyedropper press during a take has no cel-crossing
        // story and would land against a moving playhead.
        //
        // **§5's Move box is the second caller that passes true, and it was a *defect* that it did
        // not.** `handleCatchAllTap` fires on every touch on a layer with no drawing surface — which
        // a transformation layer is by definition — so on that one layer kind the touch that starts
        // a Move-box take arrived here and ended it, and the artist was told "Nothing was recorded"
        // for a drag they had just made. `CanvasManager.recordingOwnsMoveBox` is the predicate that
        // splits the two. Found by driving the feature, invisible to every model-level test.
        //
        // **Arming needs no exception.** Arming starts nothing, so playback is not running when the
        // first pen lands; this stops nothing, and `startRecording` calls `play()` a moment later.
        // It is the *second* stroke of a take that would otherwise end it here, and `stopPlayback`
        // ends a take outright (see its own comment).
        if mayContinueTake && isRecording {
            releasePlaybackHold()
        } else {
            stopPlayback()
        }
        interactionBegan.send()
    }

    // MARK: - Canvas-edit chokepoint

    /// Reentrancy depth for `beginCanvasEdit`. The commits it performs are themselves canvas edits
    /// (they register undo steps and, for a structural edit, run inside `withStructureUndo`), so
    /// without this the first call would recurse back into itself through its own bookkeeping.
    private var canvasEditDepth = 0

    /// Bakes any transient, not-yet-committed content into the document. **Every operation that
    /// changes what the canvas looks like calls this before it does anything else** — a stroke, an
    /// erase, a fill, making or acting on a selection, Move/Duplicate, any layer/folder/timeline
    /// edit, a canvas flip or resize, and saving.
    ///
    /// A transient smart shape or fill lives in this manager's private gesture state until baked. An
    /// edit that runs while one is pending would read layer content that doesn't include it, and the
    /// transient would then bake *later* at whatever geometry it holds by then, landing out of order
    /// on the undo stack — the root cause behind shape/fill "teleports back"/"duplicates"/
    /// "disappears then reappears" bugs. Hence a single chokepoint invoked from inside the mutating
    /// operations themselves, not a rule each view call site has to remember.
    ///
    /// Fill commits before shape: a shape stroke is drawn over the fill in the same cel, so this
    /// order preserves what the user was looking at. Both self-guard when nothing is pending.
    ///
    /// A floating Move/Duplicate piece is deliberately *not* settled here — Move stays engaged
    /// across its own nudges and mode changes, which are canvas edits in their own right. Use
    /// `commitAllInteractiveState()` where the tool itself is changing out from under the user.
    @discardableResult
    func beginCanvasEdit() -> Bool {
        guard let prepared = prepareCanvasEdit() else { return false }
        return prepared.commit()
    }

    /// Affected cels only, in the existing settlement order. The staged values are local inputs
    /// for the next tool and for stroke/mask admission; they are never another document model.
    ///
    /// `strokeBehindLift`: the caller is a stroke — raster, vector or Liquify — which may start while a Liquify lift
    /// computes and lands after it (`landAfterLiquify`, `WaitingLiquify`; owner, Dec 6 and Dec 7).
    func prepareCanvasEdit(cancellingFingerDrafts: Bool = false,
                           strokeBehindLift: Bool = false, settlingOnly: Bool = false) -> (commit: () -> Bool, cels: [UUID: Cel])? {
        guard canvasEditDepth == 0 else { return ({ true }, [:]) }
        // Leave Save and history available. A new raster gesture, including one behind a lift,
        // must not change the document while an older edit cannot spill its only copy.
        if !settlingOnly, !cancellingFingerDrafts, activeLayerKind == .raster {
            let owner = displayedCelIndex(inLayer: currentLayerIndex, atFrame: currentFrame)
                .map { layers[currentLayerIndex].cels[$0].raster.residency } ?? .shared
            guard owner.admitTileEdit() else { raise(.rasterStorageFull); return nil }
        }
        // A Move lift still computing wrote nothing: an edit started now means the artist moved on (rule 4).
        cancelMoveLift()
        var cels: [UUID: Cel] = [:]
        var actions: [() -> Void] = []
        // **A Liquify stroke held — live or its lift computing — is never resolved here** (SCHEDULER.md rules 1–2: its
        // lift runs on its own lane). A stroke started during the lift — raster, vector or another Liquify — is followed
        // at once and lands after it (owner, Dec 6 and Dec 7); the Liquify began with `beginCanvasEdit`, so nothing else
        // is pending to settle. Any other edit is refused, out loud, until it lands; Undo takes the stroke back before it
        // reaches here (`takeBackLiquify`). LIQUIFY.md §8.2–8.4.
        if let held = heldLiquify {
            if strokeBehindLift, held.lifting { return ({ true }, [:]) }
            raise(.drawingSourceUnavailable); return nil
        }
        // **A raster piece being set down is never resolved here either** — its set-down draws the piece into its cel on
        // its own lane (`MoveSetDown`), under the Liquify lift's rules: a raster stroke is drawn at once and lands after,
        // any other edit is refused out loud until it lands.
        if moveSetDown != nil {
            if strokeBehindLift { return ({ true }, [:]) }
            raise(.drawingSourceUnavailable); return nil
        }
        // **A bent raster Puppet piece goes down with its canvas-resolution picture**, made on the lane
        // (PUPPET_WARP.md §3.5), never with the screen-resolution one the pins show: the edit starts the set-down
        // and is refused out loud until it lands — Liquify's rule.
        if rasterPuppetHoldsBend { setDownRasterPuppet(); raise(.drawingSourceUnavailable); return nil }
        let fill: (() -> Void)?
        if cancellingFingerDrafts && fillFingerDown { fill = { [weak self] in self?.cancelInteractiveFill() } }
        else { fill = prepareInteractiveFill(staging: &cels) }
        guard let fill else { return nil }
        let shape: (() -> Void)?
        if cancellingFingerDrafts && shapeFingerDown { shape = { [weak self] in self?.cancelInteractiveShape() } }
        else { shape = prepareInteractiveShape(staging: &cels) }
        guard let shape else { return nil }
        let text: (() -> Void)?
        if cancellingFingerDrafts && textFingerDown { text = { [weak self] in self?.cancelInteractiveText() } }
        else { text = prepareInteractiveText(staging: &cels) }
        guard let text else { return nil }
        actions.append(contentsOf: [fill, shape, text])
        let project = projectID
        let fillState = (fillGestureActive, fillGeneration)
        let shapeState = (shapeGestureActive, shapeGestureLayerID, shapeGestureCelID)
        let textState = (textGestureActive, textGestureLayerID, textGestureCelID)
        let identities = Dictionary(uniqueKeysWithValues: cels.keys.compactMap { id in
            layers.lazy.flatMap(\.cels).first(where: { $0.id == id }).map { (id, CelContentIdentity($0)) }
        })
        let commit: () -> Bool = { [weak self] in
            guard let self, self.projectID == project, self.heldLiquify == nil, self.moveSetDown == nil,
                  self.fillGestureActive == fillState.0, self.fillGeneration == fillState.1,
                  self.shapeGestureActive == shapeState.0, self.shapeGestureLayerID == shapeState.1,
                  self.shapeGestureCelID == shapeState.2,
                  self.textGestureActive == textState.0, self.textGestureLayerID == textState.1,
                  self.textGestureCelID == textState.2,
                  identities.allSatisfy({ id, identity in
                      self.layers.lazy.flatMap(\.cels).first(where: { $0.id == id }).map(CelContentIdentity.init) == identity
                  }) else { return false }
            self.canvasEditDepth += 1
            defer { self.canvasEditDepth -= 1 }
            actions.forEach { $0() }
            self.commitGradientEdit()
            return true
        }
        return (commit, cels)
    }

    /// Whether `settleInteractiveState()` would settle anything. The autosave's hold — TODO (76):
    /// a save nobody asked for must never bake the fill, shape, text, selection edit or floating
    /// piece the artist is still adjusting, so it waits for them instead of committing them.
    ///
    /// **A Move box between gestures is not among them** (`floatingPieceHoldsUnsettledEdit`): every
    /// drag on it has already landed, so there is nothing to wait for. A box raised from the graph
    /// editor's channel list stays up through a whole keying session, and an autosave held for as long
    /// as it was up would leave that session's keys out of every saved version.
    var hasInteractiveStatePending: Bool {
        heldLiquify != nil || fillGestureActive || shapeGestureActive || textGestureActive || selectionEdit != nil
            || gradientEdit != nil || floatingPieceHoldsUnsettledEdit || vectorFloat != nil || drawingPuppetIsUp
    }

    /// **Lands every edit still in flight, and leaves a Move box between gestures up** — what a save
    /// does before it snapshots. A save is not a tool switch: a box that holds nothing the document
    /// lacks is left where the artist put it, so an autosave does not take it away from under them.
    @discardableResult
    func settleInteractiveState() -> Bool {
        guard let pending = prepareCanvasEdit(settlingOnly: true), pending.commit() else { return false }
        // A selection edit still open when the tool changes out from under the artist is committed
        // as the one step it was going to be (TODO (42)) — the lifted-but-adjustable fill's rule. A
        // drag with nothing applied yet commits to nothing and records nothing.
        commitSelectionEdit()
        if floatingPieceHoldsUnsettledEdit, !commitFloatingPieceIfNeeded() { return false }
        // A piece on its way down is not in the document yet: a save waits for it (`whenHeldEditsLand`).
        guard moveSetDown == nil else { return false }
        // A lasso move's float joins the raster piece at the same chokepoint, and that one line is
        // what covers tool switch, panel switch, save and backgrounding. Missing one of those is how
        // a float gets stranded — suppressed artwork in the saved document, rendering nowhere.
        commitVectorFloatIfNeeded()
        return true
    }

    /// `settleInteractiveState()` plus taking down a Move box — for the points where the active tool
    /// is being replaced (tool switch, layer/frame change, an edit that needs the canvas to itself),
    /// at which a piece left floating would otherwise be stranded or silently discarded.
    @discardableResult
    func commitAllInteractiveState() -> Bool {
        // **A Liquify lift computing is nothing a tool switch lands or waits for**: it lands on its own lane, and the
        // tool picked now draws behind it (owner, Dec 6: a stroke started during the lift is drawn at once and lands
        // after). Nothing else can be pending meanwhile — the Liquify began with `beginCanvasEdit`.
        if heldLiquify?.lifting == true { return true }
        // Nor is a raster piece being set down, for the same reason (`MoveSetDown`). A lift still computing is dropped.
        cancelMoveLift()
        if moveSetDown != nil {
            putDownAfterStamp()
            return true
        }
        guard commitEditsInFlight() else { return false }
        // The tool is being replaced, and an open lasso is the Select tool's own unfinished work —
        // unlike a save (`settleInteractiveState`), which must not take it from under the artist's pen.
        // It lands as the closed loop it already acts as (LASSO_MOVE.md §5.29).
        settleOpenLasso()
        return true
    }

    /// **Lands every edit in flight and takes a Move box down, and replaces nothing** — the half of
    /// `commitAllInteractiveState` that a *momentary* tool needs. The eyedropper reads the canvas and
    /// hands it straight back (`enterMomentaryTool`), so it needs a still-adjustable fill or a floating
    /// piece to be content the pick can see, but it is an interruption of the tool beneath it and not a
    /// replacement of it: the Select tool's open lasso is still there when the pick is done
    /// (TODO (187)).
    @discardableResult
    func commitEditsInFlight() -> Bool {
        // A raster piece on its way down — already, or started by the settle below — lands on its own lane: what
        // interrupts or replaces the tool passes meanwhile (Liquify's rule, LIQUIFY.md §8.3); an edit that needs the
        // canvas is refused by its own `beginCanvasEdit`, and a save waits (`whenHeldEditsLand`).
        if moveSetDown != nil {
            putDownAfterStamp()
            return true
        }
        guard settleInteractiveState() || moveSetDown != nil else { return false }
        return floatingPiece == nil || commitFloatingPieceIfNeeded()
    }

    /// Enters the text tool — the Actions menu's "Add Text" row, and the only way in.
    ///
    /// **The missing `commitAllInteractiveState()` above is the entire method**, which is why it is a
    /// method at all rather than `selectedTool = .text` written into a SwiftUI button. `Tool.text`'s
    /// panel is a settings panel: it routes through `TopToolbar`'s `toggleSettingsPanel` rule, which
    /// deliberately bakes nothing, because a panel whose sliders exist to re-run the still-adjustable
    /// thing in front of you turns into a panel of no-ops the moment opening it freezes that thing
    /// (that comment is written out at `Binding<ActivePanel>.toggleSettingsPanel`, and the fill is
    /// where it was learned). Text inherits the rule with its own version of the stake: from
    /// `ADD_TEXT.md` stage 1 onward there is a live text session behind this panel, and committing on
    /// the way in bakes the very text the artist opened the panel to restyle.
    ///
    /// Stating it here rather than at the call site is the `Tool.paintsOnCanvas` move: the answer
    /// belongs somewhere a headless test can reach it, because "somebody added a bake" is a silent
    /// change that no view-layer test in this project can see.
    ///
    /// Nothing pending is stranded by the omission. A transient fill or smart shape stays in its own
    /// tier and is baked by `beginCanvasEdit()` at the next real canvas edit, exactly as it is while
    /// any other settings panel is open — and `beginCanvasEdit()` is where `ADD_TEXT.md` puts
    /// `commitInteractiveText()`, so the text session joins the same chokepoint rather than getting
    /// one of its own.
    ///
    /// A floating Move/Duplicate piece does survive into text mode, and that is the one case worth
    /// naming: `beginCanvasEdit()` deliberately does not settle a piece, so once text starts placing
    /// pixels the stage that does needs to decide whether Move commits first. Today text places
    /// nothing, so there is nothing to decide yet.
    func enterTextMode() {
        selectedTool = .text
    }

    /// The banner currently across the top of the canvas, or nil for none — the owner's replacement
    /// for the three modal alerts that used to interrupt drawing (`CanvasNotice` carries why).
    ///
    /// **One optional in place of three `Bool`s, and the collapse is the point rather than a
    /// tidying.** The three flags were mutually exclusive in fact and independent in the type: the one
    /// call site that raised them (`CanvasView.handleCatchAllTap`) set exactly one, but nothing said
    /// so, so every reader had to check all three and any two of them could be true at once and stack
    /// two alerts. An optional says "at most one message, and here is which" in the type, which is
    /// also what a banner *is* — there is one strip of screen and it shows one sentence.
    ///
    /// Nil rather than a `Bool` beside a payload for the same reason `LayerFolder.effect` is optional:
    /// presence is the state, so there is no second field to fall out of step with.
    ///
    /// Written only through `raise(_:)` below, and cleared by whoever is presenting it — the view owns
    /// the timer, because how long a banner stays up is a presentation decision and the model has no
    /// business scheduling one. `CanvasNotice.duration` is the model's advice, not its behaviour.
    @Published var notice: CanvasNotice?

    /// The picture half of a lasso fill that enclosed nothing — the tinted collar and the loop the
    /// artist drew, for `SelectionOverlayView` to hold and fade (LASSO_FILL.md §7.2 and §7.4).
    ///
    /// Raised in the same breath as `.nothingEnclosed` and subject to the same once-per-streak latch,
    /// so the two are never out of step: the banner tells the artist *what*, this tells them *where*.
    /// See `LassoFillDiagnostic` for why it is not a `CanvasNotice` — it is registered to the artwork
    /// rather than to the screen, so it has to live inside the canvas's transformed container.
    ///
    /// Cleared by whoever presents it, exactly as `notice` is, and for the same reason: the deadline
    /// is a presentation decision. `LassoFillDiagnostic.duration` is this model's advice about it.
    @Published var lassoFillDiagnostic: LassoFillDiagnostic?

    /// Shows a banner, **minting a fresh one every time**.
    ///
    /// A new `id` per raise is the whole of this method. Assigning an equal value to an `@Published`
    /// property still publishes, but the two `CanvasNotice`s would be `==`, so a presenter driving its
    /// transition and its dismissal timer off `.onChange(of: notice)` sees nothing and the second tap
    /// on a layer that cannot be drawn on produces no banner at all — the artist taps, gets told,
    /// taps again a moment later and is told nothing. `CanvasNotice`'s own doc calls this out; this is
    /// where it is honoured.
    ///
    /// Re-raising while one is already up is therefore a restart rather than a no-op, which is the
    /// behaviour that matches what the artist did: they asked again.
    func raise(_ kind: CanvasNotice.Kind) {
        let raised = CanvasNotice(kind)
        noticesRaised[raised.code, default: 0] += 1
        notice = raised
        ActionRecorder.shared.noticeShown(code: raised.code, message: raised.message, failure: raised.isFailure)
    }

    /// **Every notice raised in this session, by code** — `notices:` on `canvas.host`, so a test asks
    /// whether a banner was ever put up rather than whether one happens to be up when it looks (a banner
    /// dismisses itself).
    private(set) var noticesRaised: [String: Int] = [:]
    var noticesField: String {
        noticesRaised.isEmpty ? "none"
            : noticesRaised.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
    }

    /// A pinch-to-merge the layer panel is holding for confirmation rather than applying — set when
    /// `mergeLossKind` says the pair would lose something `mergeLayers` cannot preserve.
    ///
    /// **Not `CanvasNotice`.** That banner's whole design is to inform *after* the fact, with no way
    /// to gate or cancel an action already taken (its own doc: "does not take a tap to get rid of").
    /// This has to pause the merge until the artist answers, which is a different shape of interrupt
    /// — the owner's own request was a prompt that can be proceeded with or backed out of, not a
    /// sentence that fades on its own while the merge has already happened.
    ///
    /// `Identifiable` so `LayerPanel` can drive a SwiftUI `.alert(presenting:)` straight off it; a
    /// fresh `id` per raise for `CanvasNotice.raise`'s reason, though nothing here re-raises the same
    /// pair today.
    @Published var pendingMergeConfirmation: PendingMergeConfirmation?

    /// A Bake the layer panel is holding for the artist's yes — set when the plan would turn a vector
    /// layer into pixels or add drawings (`BakePlan.needsConfirmation`), and driven into an `.alert` for
    /// `pendingMergeConfirmation`'s reason: it has to pause the bake until answered, which a banner
    /// cannot do. `confirmPendingBake` and `cancelPendingBake` answer it.
    @Published var pendingBake: PendingBake?

    struct PendingMergeConfirmation: Identifiable, Equatable {
        let id = UUID()
        let firstID: UUID
        let secondID: UUID
        let lossKind: MergeLossKind
    }

    /// What a merge would lose, as answered by `mergeLossKind`.
    ///
    /// Neither a blend mode nor a flat colour is a loss: a blend is baked into the merged result
    /// (`CoreGraphicsCompositor.mergedDown`), and a layer that holds no pixels is not merged at all
    /// but baked (`bakeLayer`). What is left is the reading `mergeContribution` answers `.nothing`
    /// for, and the clip on the upper layer that it has always dropped in as many words without
    /// anything telling the artist.
    ///
    /// A confirmation rather than a silent refusal: refusing the gesture on a pair that looks
    /// mergeable is the same "control that does nothing" shape the owner has flagged elsewhere.
    enum MergeLossKind: Equatable {
        /// **The lower layer grades the layers beneath it through its own ink, and the merge cannot
        /// carry that** — TODO (92). Its grade acts on everything beneath the pair, which is outside
        /// the merge, so it reaches the result as nothing. A grade in the *upper* position is not
        /// here: that one is baked through its ink.
        case gradeInLowerPosition

        /// **The upper layer is clipped, and the merge cannot carry the clip** — an `AlphaMask`, or
        /// `.clipToBelow`, on the layer being consumed.
        ///
        /// Both are the same failure with two names. `mergeLayers` composites the upper layer's
        /// *pixels*, and neither form of clipping is in them: an `AlphaMask` names other layers by id
        /// and resolving one needs a whole `RenderRequest` a merge does not build, and `.clipToBelow`
        /// reaches `mergeContribution` through `BlendMode.compositedMode`, which resolves it to
        /// `.normal` — clipping being the mask machinery with an implicit source. So in both cases the
        /// upper layer's ink is baked in **unclipped**, appearing everywhere it was drawn rather than
        /// only where the mask let it show. That is artwork changing under the artist with nothing
        /// said, which is what this predicate exists to stop.
        ///
        /// **A mask on the *lower* layer is deliberately not here.** The survivor keeps its own
        /// `alphaMask` untouched, so nothing is lost — what is baked into it is simply masked along
        /// with everything else it holds.
        case clipDropped

        /// The confirmation's message. `CanvasNotice.message`'s pattern: wording lives with the case
        /// it belongs to, one place, rather than duplicated at every presenting call site.
        var confirmationMessage: String {
            switch self {
            case .gradeInLowerPosition:
                return "The lower layer applies an effect through its own drawing to the layers underneath the pair. Merging cannot convert that to drawings, so it will be discarded."
            case .clipDropped:
                return "The upper layer is clipped — by an alpha mask, or to the layer below it. Merging cannot keep that, so the clip is discarded and its drawing will show everywhere it was drawn."
            }
        }
    }

    /// Runs the merge a confirmed prompt named, then clears it.
    ///
    /// Re-reads nothing from the moment the prompt was raised except the two ids: `mergeLayers`
    /// re-validates both are still layers with an active cel at the current frame, so a merge
    /// confirmed after some other edit removed one of the pair fails the same guard an unconfirmed
    /// call would, rather than needing its own staleness check here.
    func confirmPendingMerge() {
        guard let pending = pendingMergeConfirmation else { return }
        pendingMergeConfirmation = nil
        mergeLayers(pending.firstID, pending.secondID)
    }

    /// Backs out of a pending merge confirmation without applying it — the prompt's "Cancel".
    func cancelPendingMerge() {
        pendingMergeConfirmation = nil
    }

    /// Ticks the debounce. The *what* travels in `pendingThumbnailRegens` rather than in the value,
    /// because `.debounce` keeps only the last element it saw — carrying `(layerIndex, celIndex)`
    /// directly would regenerate only the last-scheduled cel of a burst and leave earlier ones
    /// showing a stale thumbnail indefinitely. The queue is a set the debounced sink drains in full.
    private let thumbnailRegenSubject = PassthroughSubject<Void, Never>()

    /// Cels awaiting a debounced thumbnail regen, identified by `(layerID, celID)` rather than
    /// index — indices aren't stable across the debounce interval (deleting a layer or sorting cels
    /// renumbers them). Identity survives that; `flushPendingThumbnailRegens` resolves back to
    /// current indices at render time. A since-deleted cel resolves to nothing and is dropped.
    private var pendingThumbnailRegens: Set<CelLocation> = []

    struct CelLocation: Hashable {
        let layerID: UUID
        let celID: UUID
    }

    /// **Announces that one cel's tile has changed, to the two views that draw one.**
    ///
    /// PERFORMANCE.md §18.6. A tile now lives in a `ThumbnailTile` reference cell, so installing one
    /// mutates no `@Published` property and raises no SwiftUI pass — which is the entire point, and
    /// which means `TimelineTrackView` and `LayerStackListView` would otherwise never find out. They
    /// subscribe here instead and each does the narrow thing: the track repaints the one block view
    /// the cel owns, the rail marks itself for a reload.
    ///
    /// **A `PassthroughSubject` rather than a `@Published` anything**, because a published property
    /// on `CanvasManager` is exactly what this is escaping — every `ObservedObject` in the editor
    /// watches this object, and there is no way to publish to two of them and not the rest.
    ///
    /// **One send per install, uncoalesced, and the coalescing is the subscriber's business.** The
    /// artist's path sends one or two per flush; `regenerateAllThumbnails` and the load-time backfill
    /// send one per cel, which is why the rail schedules a reload instead of running one. Keeping the
    /// subject synchronous is what lets a logic test count sends against installs with no runloop
    /// pumping at all.
    let thumbnailInstalled = PassthroughSubject<CelLocation, Never>()

    /// **The Rename command's request: the layer or folder with this id is to be edited in its row.**
    /// Sent by the options panels' Rename and heard by the layer rail
    /// (`LayerStackListView.Coordinator`), which scrolls the row into view and hands its name to the
    /// keyboard (`LayerStackCell.beginRenaming`). A `PassthroughSubject` for `thumbnailInstalled`'s
    /// reason: the request is an event rather than a state, and a published property would wake every
    /// observer of this object for what one table cares about. The rename itself is `renameLayer` /
    /// `renameFolder`, called with what the artist typed.
    let rowRenameRequested = PassthroughSubject<UUID, Never>()

    /// Asks the rail to put the row with `id` — a layer, a folder or a node — into editing.
    func requestRowRename(_ id: UUID) { rowRenameRequested.send(id) }

    private var cancellables = Set<AnyCancellable>()

    /// `historyBudget` is the manager the undo steps are charged to: the one budget, or a test's own
    /// when it must hold undo to a size the rendering it also does would not fit in.
    init(historyBudget: MemoryBudget = .shared) {
        history = UndoHistory(budget: historyBudget)
        thumbnailRegenSubject
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] in
                // **Deferred, not synchronous** — PERFORMANCE.md §18. This sink is the one the artist
                // pays for: it fires 400 ms after a stroke or an undo, and the flatten inside it was
                // MEASURED at 25.4 ms per edit on the owner's iPad at 2048² and 73.7 ms at forty
                // strokes a cel, on the main thread, which was both the largest term of an edit and
                // the only one that grew with the drawing. See
                // `flushPendingThumbnailRegensDeferred()`.
                self?.flushPendingThumbnailRegensDeferred()
            }
            .store(in: &cancellables)

        // The history drops its oldest steps only past its disk limit (`UndoHistory`), and silently:
        // what this document owes then is the toolbar's `canUndo`/`canRedo` mirrors refreshed.
        history.onStacksChanged = { [weak self] in self?.refreshUndoRedoState() }
        Scene3DPictures.warmRuntime()
    }

    // MARK: - Layers

    /// Writes a layer-stack change into an active debug recording, with the resulting shape of the
    /// stack rather than only the fact that something happened — the stack is what decides which
    /// `StrokeGestureRecognizer` exists and which one the transform gestures wait on, so "now 3
    /// layers, active 2" is the part a reader needs. `internal`, not `private`: `CanvasManager` is
    /// split across extension files (see the note at the top of this file) and `addCel` calls this
    /// from `CanvasManager+Timeline`.
    ///
    /// The string is built only while the recorder is on — a recording, or the flight ring.
    func recordLayerStackChange(_ what: String) {
        ActionRecorder.ifRecording {
            $0.model("layers", "\(what) — now \(layers.count) layers, active \(currentLayerIndex)")
        }
    }

    /// Where a newly added layer goes: **directly above the active layer, inside the active layer's
    /// own container.** Every `add*Layer` below routes through this, so "+" means one thing.
    ///
    /// The old answer was `layers.append(...)`, which is the top of the *root* container however deep
    /// the artist was working — add a layer while painting inside a group and the new one appeared at
    /// the very top of the document, outside the group, several rows away from what it was for. It
    /// also never set `parentFolderID`, so the escape was silent rather than a drag away.
    ///
    /// **Why `currentLayerIndex + 1` cannot break the contiguous-span invariant** (`layerStackRows`:
    /// a folder's layers occupy a contiguous span of `layers`, and a span *is* a subtree in array
    /// form). Write `a` for the active index and `p` for its `parentFolderID`. The insertion point is
    /// the boundary between `a` and `a + 1`. Take any folder `F` with a span:
    ///
    /// - If the boundary is **strictly inside** `F`'s span — `F.lower <= a` and `F.upper >= a + 1` —
    ///   then `a` is inside `F`'s span, so layer `a` is in `F`'s subtree, so `p` is `F` or something
    ///   nested in `F`. The new layer therefore belongs in `F`'s subtree too, and `F`'s span simply
    ///   grows by one and stays contiguous. This is the mid-folder case, and the nested case: every
    ///   folder the boundary is strictly inside is an ancestor of `p`, and *only* ancestors of `p`
    ///   can be strictly inside it.
    /// - If `F.upper == a` — the active layer is **last in its folder** — the boundary is `F`'s upper
    ///   edge. When `F` is `p` or an ancestor of `p` the span extends by one; otherwise `F` is
    ///   untouched and the new layer lands just above its block. Either way nothing is split.
    /// - If `F.lower == a + 1` — the active layer sits at root **immediately below a folder's span** —
    ///   the boundary is `F`'s lower edge, `F` is not an ancestor of `p`, and the new layer lands
    ///   below all of `F`. `F`'s span shifts up by one, intact.
    ///
    /// So the only folders whose spans the insert enters are exactly the ones the new layer is a
    /// member of, which is what contiguity asks. No clamp is needed here, unlike `restackLayer` —
    /// that one takes an anchor chosen by a *drag*, which can name a container the anchor is not in.
    ///
    /// **`layers` empty, or `currentLayerIndex == -1`** (which `deleteLayer` sets when the last layer
    /// goes): there is no active layer to be above, so the answer is the top of the root container —
    /// `layers.count`, a boundary no span can be strictly inside since every span ends at or before
    /// `layers.count - 1`, with no parent folder. For an empty `layers` that is index 0, the only
    /// legal index there is.
    private var newLayerPlacement: (index: Int, parentFolderID: UUID?) {
        guard layers.indices.contains(currentLayerIndex) else { return (layers.count, nil) }
        return (currentLayerIndex + 1, layers[currentLayerIndex].parentFolderID)
    }

    /// **The one place a new layer of a kind gets its automatic name** — `LayerKind.nextDefaultName`'s
    /// answer over the names the stack holds now: `Layer 1, Layer 2, Raster 1`, each kind counting on
    /// its own. Every site that mints a layer calls this, so the numbering cannot drift apart between
    /// the `+` menu and the lasso verbs that make layers of their own.
    func defaultLayerName(for kind: LayerKind) -> String {
        kind.nextDefaultName(among: layers.lazy.map(\.name))
    }

    /// Inserts a freshly built layer at `newLayerPlacement` and makes it active. The one place the
    /// placement is spent, so the four `add*Layer` methods cannot drift on where "+" puts things.
    @discardableResult
    private func insertNewLayer(label: HistoryActionLabel, _ build: (UUID?) -> Layer) -> Bool {
        guard admitChildChange(inContainer: newLayerPlacement.parentFolderID) else { return false }
        return withStructureTransaction(label: label) {
            let placement = newLayerPlacement
            guard admitChildChange(inContainer: placement.parentFolderID) else { return false }
            let layer = build(placement.parentFolderID)
            layers.insert(layer, at: placement.index)
            currentLayerIndex = placement.index
            return layers.indices.contains(currentLayerIndex) && layers[currentLayerIndex].id == layer.id
        }
    }

    @discardableResult
    func addLayer(name: String? = nil) -> Bool {
        guard insertNewLayer(label: .addLayer, { parent in
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: newLayerBlockLength,
                          raster: .empty(size: canvasSize ?? CGSize(width: 1, height: 1)))
            return Layer(id: UUID(), name: name ?? defaultLayerName(for: .raster), opacity: 1.0,
                         isVisible: true, parentFolderID: parent, cels: [cel])
        }) else { return false }
        recordLayerStackChange("added raster layer")
        return true
    }

    /// Adds a `.vector` layer: brush strokes are stored as geometry (see `VectorCanvas`) so they can
    /// be moved/rotated/scaled without resolution loss, and it can also host imported images/shapes.
    /// Its cel still keeps an (empty) `raster` so every cel-lifecycle path assuming a non-optional
    /// raster keeps working — live strokes just live in `vector` instead.
    @discardableResult
    func addVectorLayer(name: String? = nil) -> Bool {
        guard insertNewLayer(label: .addVectorLayer, { parent in
            let size = canvasSize ?? CGSize(width: 1, height: 1)
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: newLayerBlockLength,
                          raster: .empty(size: size), vector: .empty(size: size))
            return Layer(id: UUID(), name: name ?? defaultLayerName(for: .vector), opacity: 1.0,
                         isVisible: true, kind: .vector, parentFolderID: parent, cels: [cel])
        }) else { return false }
        recordLayerStackChange("added vector layer")
        return true
    }

    /// Adds a `.value` layer — the kind that draws nothing of its own (§4.5) — in whichever of its two
    /// modes `effect` selects.
    ///
    /// With `effect` nil it *is* one flat colour across the whole canvas, which is Photoshop's Solid
    /// Colour layer: an operand for a Mix node, and a flat background or tint that blends with what is
    /// under it like any other leaf. With `effect` set it is §4.4's stack-layer wrapper instead,
    /// grading everything beneath it *within its own container* — Photoshop's adjustment layer.
    ///
    /// **One constructor for both modes, replacing the separate `addEffectLayer`.** The two used to be
    /// separate kinds and so needed separate constructors; they are now one kind whose mode is a field,
    /// and a second constructor would be a second place that has to know which fields make which mode.
    ///
    /// **A fill is stamped in *both* modes**, and that is the creation half of `Layer.valueFill`'s
    /// asymmetry: a layer added as an effect and later flipped to flat colour has to arrive somewhere,
    /// and mid-grey is the somewhere. Defaulting to mid-grey at full alpha is deliberate in its own
    /// right — a flat-colour layer added at the top of the stack turns the canvas one flat colour,
    /// which is correct and is what Photoshop does, so the first thing the artist sees has to read as a
    /// deliberate colour rather than as a crash, and mid-grey is also the constant the Mix-node case
    /// wants.
    ///
    /// It gets an empty cel, for `addVectorLayer`'s reason — every cel-lifecycle path in the app
    /// assumes a layer has one, and a blank cel is free (§8.1). Nothing ever draws into it: in
    /// flat-colour mode the fill is resolved into the snapshot's source at `leafSnapshots`, and in
    /// effect mode the snapshot elides the layer's pixels entirely and the compositor reaches the leaf
    /// by its grade before it would look for a source.
    @discardableResult
    func addValueLayer(color: PaletteColor = ValueFill.defaultColor,
                       effect: Effect? = nil, name: String? = nil) -> Bool {
        guard insertNewLayer(label: effect == nil ? .addValueLayer : .addEffectLayer, { parent in
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: newLayerBlockLength,
                          raster: .empty(size: canvasSize ?? CGSize(width: 1, height: 1)))
            return Layer(id: UUID(), name: name ?? defaultValueLayerName(effect: effect),
                         hasCustomName: name != nil, opacity: 1.0, isVisible: true,
                         kind: .value, effect: effect, fill: ValueFill(color: color),
                         parentFolderID: parent, cels: [cel])
        }) else { return false }
        recordLayerStackChange(effect == nil ? "added value layer" : "added effect layer")
        return true
    }

    /// **The one generator for a value layer's automatic name**, so the name it is born with and the
    /// name `setLayerEffect` renames it to cannot drift apart. Both call it; nothing else spells these
    /// strings.
    ///
    /// The grade's own `displayName` in effect mode — "Gaussian Blur", "Brightness / Contrast" — and
    /// the next `Value N` in flat-colour mode, numbered like every other kind (`defaultLayerName`).
    /// A layer coming back to flat colour is not among the names it is numbered against (its own is
    /// the grade's), so it takes the next free number rather than the one it had before.
    ///
    /// Two answers, not three: the transformation layer was this kind's third mode until
    /// 2026-09-11 and named itself "Transform n" from here; it is `LayerKind.transform` now and
    /// `addTransformLayer` names it once, at creation, since it has no mode to follow.
    func defaultValueLayerName(effect: Effect?) -> String {
        effect?.displayName ?? defaultLayerName(for: .value)
    }

    /// Adds a `.transform` layer — **the transformation layer, TRANSFORM_LAYER.md §2 ruling 2** — at
    /// rest, posing everything beneath it in its container exactly where it already is until the
    /// artist moves it. KEYFRAMES.md §4.4 is the model and the render path; this is the artist's way
    /// in, from the `+` menu's own "Transform Layer" entry.
    ///
    /// **It arrives with a pose, always.** A transform layer's whole payload is `Layer.transform`,
    /// and `restingContainerPose` is the one "no move yet" value there is — so unlike a value layer,
    /// which is configured after it lands, there is nothing to pick here before the Move box can
    /// come up: `+` → the panel's Move row → a box, which is the loop the owner found closed on itself
    /// when this was a mode (§4.4's entry pass). Before the document has a canvas size there is no
    /// rect to rest in and the layer is stamped with none, which poses nothing — reachable from a
    /// fixture, not from the app, whose canvas picker sets the size before any layer exists.
    ///
    /// **Its block is `newLayerBlockLength` — the scene's end — for TRANSFORM_LAYER.md §2 ruling 1's
    /// reason.** A transform layer acts only on the frames its bar covers, so a block that stopped
    /// short of the scene would be a layer that silently stops working partway through it; stamped to
    /// the end, it works everywhere until the artist shortens it, and lengthening it after the scene
    /// grows is the timeline's own Extend to End. It gets the empty cel for `addVectorLayer`'s
    /// reason too — every cel-lifecycle path assumes one — and nothing ever draws into it:
    /// `leafSnapshots` elides the leaf outright.
    ///
    /// No fill: `Layer.fill` is a value layer's payload and `valueFill` never reads it on this kind.
    @discardableResult
    func addTransformLayer(name: String? = nil) -> Bool {
        guard insertNewLayer(label: .addTransformLayer, { parent in
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: newLayerBlockLength,
                          raster: .empty(size: canvasSize ?? CGSize(width: 1, height: 1)))
            return Layer(id: UUID(), name: name ?? defaultLayerName(for: .transform),
                         hasCustomName: name != nil, opacity: 1.0, isVisible: true, kind: .transform,
                         transform: restingContainerPose, parentFolderID: parent, cels: [cel])
        }) else { return false }
        recordLayerStackChange("added transform layer")
        return true
    }

    /// Adds a `.scene3D` layer — the layer panel's **"3D Layer"** (FIGURE_3D.md §2 ruling 27: *"a 3D layer in the add
    /// layer type"*) passes `standingFigure: false`, an empty layer whose objects come from Add → Figure
    /// (`addScene3DFigure`). The default, one figure standing in the middle in the default pose with the shot framing
    /// it head to toe (`Scene3DLayer.standingFigure`, §5.7), is the fixture the 3D tests start from.
    ///
    /// **Its block runs to the scene's end** for `addTransformLayer`'s reason: the bar means "only here" (§2
    /// ruling 5), and a block that stopped short would be a figure that vanishes partway through. The empty cel is
    /// every cel-lifecycle path's assumption; nothing draws into it — its picture is computed
    /// (`scene3DCelContent`). Refused with no canvas size, since a shot is framed on the canvas.
    @discardableResult
    func addScene3DLayer(name: String? = nil, standingFigure: Bool = true) -> Bool {
        guard let canvasSize else { return false }
        let size = Engine3D.CanvasSize(width: Float(canvasSize.width), height: Float(canvasSize.height))
        let scene = standingFigure ? Scene3DLayer.standingFigure(canvas: size) : Scene3DLayer.empty(canvas: size)
        guard insertNewLayer(label: .addScene3DLayer, { parent in
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: newLayerBlockLength, raster: .empty(size: canvasSize))
            return Layer(id: UUID(), name: name ?? defaultLayerName(for: .scene3D),
                         hasCustomName: name != nil, opacity: 1.0, isVisible: true, kind: .scene3D,
                         scene3D: scene, parentFolderID: parent, cels: [cel])
        }) else { return false }
        recordLayerStackChange("added 3D layer")
        if let celID = layers[currentLayerIndex].cels.first?.id {
            scheduleThumbnailRegen(layerID: layers[currentLayerIndex].id, celID: celID)
        }
        return true
    }

    /// Sets or clears the grade on a `.value` layer — **the mode picker's whole model half.** Passing
    /// an `Effect` puts the layer in effect mode; passing nil returns it to flat colour.
    ///
    /// Nothing happens on a layer whose kind cannot carry one: the kind is what makes an effect live
    /// (`Layer.layerEffect`, `LayerKind.carriesEffect`), so writing one onto a raster layer would
    /// store a value that never renders. That guard used to read `.compositing`, then `.value`; it
    /// admits `.vector` since TODO (92), whose grade acts through the layer's own ink.
    ///
    /// **Clearing drops the effect and keeps the fill, and that asymmetry is deliberate** — see
    /// `Layer.valueFill`, which argues it. In short: `effect`'s presence *is* the mode, so it has to go
    /// for the layer to leave effect mode, while `fill` is inert storage in effect mode and keeping it
    /// is what makes flipping back restore the artist's colour instead of resetting it to grey. A mode
    /// picker that silently destroys the other mode's setting is not a mode picker.
    ///
    /// **And it destroys every keyframe track the new grade cannot drive**, which is the one place
    /// this method is *not* that asymmetry — `Layer.effectTracks` carries the argument for why a track
    /// is unlike a fill. `Effect.tracksAddressed(by:from:)` is the rule, shared with `setNodeEffect`
    /// and with the two blend-mode setters that clear a grade; it filters by parameter id, so
    /// re-picking the grade already set keeps every track and this method's own early-out above is not
    /// what makes that true.
    ///
    /// **Inside the `withStructureUndo` bracket, not through `setEffectParameterTrack`.** The bracket
    /// has already snapshotted `layers` and `effectTracks` is a field on `Layer`, so the clear rides
    /// the one step the pick was always going to cost. Routing it through the channel writer would
    /// record a second step and split one artist action in two — and would leave a reachable state in
    /// which the grade is back but its channels are not.
    ///
    /// **A value layer renames itself to follow the mode**, unless the artist has named it (owner's
    /// call, asked and answered directly: "yea rename it"). Enter Gaussian Blur and the row reads
    /// "Gaussian Blur"; switch to Levels and it follows; go back to a flat colour and it is "Value n"
    /// again. The row is where an artist reads their stack, and a row reading "Value 3" for something
    /// that is actually a blur is the state `LayerStackCell.title(for:)` exists to prevent — the
    /// rename in the *other* direction matters just as much, since leaving "Gaussian Blur" on a layer
    /// that is now a flat colour is the identical lie told backwards. **A vector layer keeps its
    /// name**: its grade is something it carries, not what it is, and the row's badge says which.
    ///
    /// `Layer.hasCustomName` is what makes that safe; see it for why a flag and not a guess.
    ///
    /// **Inside the same `withStructureUndo` as the effect write, not after it.** An artist who picks a
    /// grade and presses undo once expects the grade *and* the name back — two steps would leave the
    /// name of an effect on a layer that no longer has one, which is the exact inconsistency the rename
    /// exists to prevent, reachable by pressing undo.
    ///
    /// One undo step per call, like every other discrete pick.
    func setLayerEffect(layerIndex: Int, to effect: Effect?) {
        guard layers.indices.contains(layerIndex), layers[layerIndex].kind.carriesEffect,
              layers[layerIndex].effect != effect else { return }
        withStructureUndo(label: effect == nil ? .valueLayerColor : .valueLayerEffect) {
            layers[layerIndex].effect = effect
            layers[layerIndex].effectTracks = Effect.tracksAddressed(by: effect,
                                                                     from: layers[layerIndex].effectTracks)
            // A held pre-keyframe value is per-channel storage under the same ids, so it goes by the
            // same rule — see `Layer.pendingBaselines`. The **marks** stay: a keyframe is a point in
            // time rather than a property of a grade, and the artist's timeline must not silently
            // empty because they changed which effect the layer runs.
            layers[layerIndex].pendingBaselines =
                Effect.channelEntriesAddressed(by: effect, from: layers[layerIndex].pendingBaselines)
            if layers[layerIndex].kind == .value, !layers[layerIndex].hasCustomName {
                layers[layerIndex].name = defaultValueLayerName(effect: effect)
            }
        }
    }

    /// **A container showing its contents exactly where they are, measured against this canvas** —
    /// what `addTransformLayer` stamps, and what a transformation layer holds until the artist moves
    /// it.
    ///
    /// Nil before the document has a canvas size, which is the one state in which there is no box to
    /// measure a pose against. Every pose on this path is measured against the canvas rect: a
    /// container holds no geometry of its own (`LayerPose`'s doc), so there is no content bounding
    /// box for the reference frame to come from and `Homography(rect:to:)` recovers the same affine
    /// from any non-degenerate one anyway.
    var restingContainerPose: LayerPose? {
        canvasSize.map { LayerPose(restingIn: CGRect(origin: .zero, size: $0)) }
    }

    /// **Writes, replaces or removes one keyframe track on one effect parameter** — KEYFRAMES.md
    /// stage 2's write half, and the whole-curve writer the graph editor edits through.
    ///
    /// A grade has two homes and so does this: `setEffectParameterTrack(folderID:parameterID:to:)` is
    /// the folder overload (§2.21, stage 2b), and it states only what differs rather than restating
    /// any of the rules below.
    ///
    /// Passing a curve stores it against `parameterID`; passing nil, or an empty curve, removes the
    /// track. Those two are deliberately the same thing: a curve with no keys evaluates to 0 at every
    /// frame and `Effect.resolved(atFrame:through:)` skips it, so storing one would be a channel that
    /// exists, animates nothing, and shows up in a channel list.
    ///
    /// **Deliberately not routed through `setLayerEffect`, and not through `withStructureUndo`.** That
    /// bracket takes a whole-document-structure snapshot — `layers`, `folders` and `viewPresets`,
    /// twice, at a declared cost of 4096 — which is the right price
    /// for a discrete structural pick and the wrong one for a channel edit; an animated channel keys
    /// on every value change, and the recorder of §5 writes one per resampled stop.
    /// `setLayerEffect` is also *unusable* here for a second reason that has nothing to do with cost:
    /// it early-outs on `layers[i].effect != effect`, and the value a resolver hands back at a key's
    /// own frame is by construction equal to the value already stored. The whole write would vanish.
    ///
    /// So: one narrow closure pair over one parameter's curve, `cost` sized to the two curves it
    /// actually retains, and the layer addressed **by id inside the closures** rather than by the
    /// index passed in — a restack or a deletion between the edit and the undo moves the index, and
    /// `withStructureUndo`'s whole-array restore is what usually hides that.
    ///
    /// **Refused at the door rather than in the resolver**, on three counts, each returning false:
    /// a layer that is not grading at all (there is no parameter to address); an id that is not a
    /// parameter of the grade it *is* running; and a parameter this stage cannot drive — see
    /// `EffectParameter.isScalarAnimatable`, which names why for each of the nine. Storing one anyway
    /// would be a track that renders as nothing, which is the failure this stage is supposed to make
    /// impossible rather than merely unlikely.
    ///
    /// **Records nothing while an enclosing bracket is open**, which is `withStructureUndo`'s own rule
    /// and is right for the same reason: that bracket has already snapshotted `layers`, `effectTracks`
    /// is a field on `Layer`, so the enclosing step restores this edit along with everything else it
    /// spans. A second step here would split one artist action in two.
    ///
    /// - Returns: whether the document changed.
    @discardableResult
    func setEffectParameterTrack(layerIndex: Int, parameterID: String, to curve: AnimationCurve?) -> Bool {
        guard layers.indices.contains(layerIndex),
              let parameter = layers[layerIndex].layerEffect?.parameters.first(where: { $0.id == parameterID }),
              parameter.isScalarAnimatable
        else { return false }

        let layerID = layers[layerIndex].id
        let before = layers[layerIndex].effectTracks[parameterID]
        let after = (curve?.isEmpty == false) ? curve : nil
        guard after != before else { return false }

        // **The graph editor's own write, and therefore the one that used to strand a mark.** A key
        // dragged or tapped off a marked frame leaves the mark behind on the timeline with nothing
        // under it in the band — three device reports of one divergence. `marks(_:droppingKeyed:)`
        // is the rule and it is asked against the keys either side of this write, so the mark goes
        // with the node. Free when the target has no marks, which is every target once its first
        // keyframe cycle has landed.
        let marksBefore = layers[layerIndex].keyframeMarks
        let marksAfter: [Int]
        if marksBefore.isEmpty {
            marksAfter = marksBefore
        } else {
            let target = KeyframeTarget.layer(id: layerID)
            var stateAfter = keyframeState(of: target)
            if let after { stateAfter.tracks[parameterID] = after }
            else { stateAfter.tracks.removeValue(forKey: parameterID) }
            marksAfter = Self.marks(marksBefore,
                                    droppingKeyed: keyedFrames(of: target)
                                        .union(keyedFrames(of: target, in: stateAfter)))
        }

        // Every document edit is a canvas edit: a pending shape/fill/text transient bakes first, as
        // its own earlier step, rather than being swallowed into this one. Re-entrant-safe, so calling
        // it inside an enclosing bracket that already did is free.
        guard beginCanvasEdit() else { return false }
        writeEffectParameterTrack(after, marks: marksAfter, parameterID: parameterID, layerID: layerID)

        guard structureUndoDepth == 0, gestureSnapshot == nil else { return true }
        recordUndo(label: .effectKeys,
                   cost: Self.trackUndoCost(before) + Self.trackUndoCost(after),
                   undo: { [weak self] in
                       self?.writeEffectParameterTrack(before, marks: marksBefore,
                                                       parameterID: parameterID, layerID: layerID)
                   }, redo: { [weak self] in
                       self?.writeEffectParameterTrack(after, marks: marksAfter,
                                                       parameterID: parameterID, layerID: layerID)
                   })
        return true
    }

    /// The one mutation both directions of the undo above go through, addressing the layer by id.
    ///
    /// **The marks travel with the curve**, because pruning one is part of writing the other: a mark
    /// dropped when a key landed on it has to come back when that key is undone, and it can only do
    /// that if both directions carry the pair.
    private func writeEffectParameterTrack(_ curve: AnimationCurve?, marks: [Int],
                                           parameterID: String, layerID: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == layerID }) else { return }
        if let curve {
            layers[index].effectTracks[parameterID] = curve
        } else {
            layers[index].effectTracks.removeValue(forKey: parameterID)
        }
        if layers[index].keyframeMarks != marks { layers[index].keyframeMarks = marks }
    }

    /// **Delete one node from the graph editor** — TODO (38)(b), the item the node's own menu carries,
    /// on a grade's row, a target scalar's or a pose component's.
    ///
    /// **Through the kind's whole-curve funnel, which is the funnel and not a convenience.** That writer
    /// is where a mark the node was standing on is dropped and where the undo step is recorded, so
    /// removing a key any other way would be the second writer the rule of 2026-09-03 exists to
    /// forbid — a node and a keyframe indicator are one thing, and they stay one thing by there being
    /// one place that writes both. It is also what makes this **one press of Undo**, unchanged from
    /// the tap-to-remove it replaces: one call, no bracket, one step.
    ///
    /// Written here rather than in `AnimationTimeline`'s menu closure because that file is not
    /// compiled into `PaintSoftwareUITests`, so a curve edit spelled there would be pinned by nothing
    /// — `TimelineGraphBand`'s own doc gives the rule at length.
    ///
    /// - Returns: whether the document changed. False for a frame the channel does not key, which is
    ///   the state a menu left up while an undo removed the node underneath it reaches.
    ///
    /// **Addressed by `KeyframeTarget`** — the band it serves is on a layer or, since TODO (21)'s
    /// folder band, a folder, and `graphNodeCurve` reads whichever of the two homes the target names.
    @discardableResult
    func removeGraphNodeKey(target: KeyframeTarget, parameterID: String, frame: Int) -> Bool {
        guard var curve = graphNodeCurve(target: target, parameterID: parameterID),
              curve.key(atFrame: frame) != nil
        else { return false }
        curve.removeKey(atFrame: frame)
        return writeGraphNodeCurve(target: target, parameterID: parameterID, to: curve)
    }

    /// **The curve one graph-editor node belongs to, from whichever store owns its id** — the three
    /// channel kinds resolved in one place, on either of a target's two homes.
    ///
    /// The node menu addresses a node by `(target, parameterID, frame)` and cannot know which
    /// store the id names, so a reader that asked one store outright answered nil for the others'
    /// ids and every action then returned false in silence — Delete doing nothing on a node the
    /// artist is looking at. A pose component's node is the row the band draws, which is the
    /// component's curve merged across the layer's cels (`TimelineGraphBand.poseChannels`).
    private func graphNodeCurve(target: KeyframeTarget, parameterID: String) -> AnimationCurve? {
        guard targetExists(target) else { return nil }
        if PoseChannelID.isPose(parameterID: parameterID) {
            return TimelineGraphBand.poseChannels(poseSources(of: target), descriptorOffset: 0)
                .first { $0.parameterID == parameterID }?.curve
        }
        let state = keyframeState(of: target)
        if let channel = Scene3DChannelGroup.channel(parameterID: parameterID) {
            return state.scene3DTracks[channel.rawValue]
        }
        return TargetChannel.isTargetChannel(parameterID: parameterID)
            ? state.channelTracks[parameterID]
            : state.tracks[parameterID]
    }

    /// `graphNodeCurve`'s write half, routed to the same store — so a node menu action, and every
    /// band gesture (`TimelineTrackView`'s `writeGraphBandCurves`), reaches the funnel that applies
    /// §2.28's mark rule for that kind rather than the one that would refuse it. **Three stores, one
    /// shape**: a pose component's (TODO (139)), a target scalar's and a grade's each take a whole
    /// curve and refuse the others' ids silently, so an id routed to the wrong one would move the
    /// node under the finger and spring it back.
    @discardableResult
    func writeGraphNodeCurve(target: KeyframeTarget, parameterID: String,
                             to curve: AnimationCurve?) -> Bool {
        if PoseChannelID.isPose(parameterID: parameterID) {
            return setPoseChannelTrack(target, parameterID: parameterID, to: curve)
        }
        if Scene3DChannelGroup.isScene3D(parameterID: parameterID) {
            return setScene3DChannelTrack(target, parameterID: parameterID, to: curve)
        }
        guard TargetChannel.isTargetChannel(parameterID: parameterID) else {
            return setEffectParameterTrack(target, parameterID: parameterID, to: curve)
        }
        return setTargetChannelTrack(target, channelID: parameterID, to: curve)
    }

    /// **`setEffectParameterTrack` addressed by target** — the layer overload above or the folder
    /// overload below, chosen by the case. The graph editor band writes through this since TODO
    /// (21)'s folder band, so that one call site serves both homes and neither overload's rules
    /// are restated. Every rule of the two overloads holds: a missing target, a non-grading one and
    /// a non-scalar parameter all answer false at the door.
    @discardableResult
    func setEffectParameterTrack(_ target: KeyframeTarget, parameterID: String,
                                 to curve: AnimationCurve?) -> Bool {
        switch target {
        case .layer(let id):
            guard let index = layers.firstIndex(where: { $0.id == id }) else { return false }
            return setEffectParameterTrack(layerIndex: index, parameterID: parameterID, to: curve)
        case .folder(let id):
            return setEffectParameterTrack(folderID: id, parameterID: parameterID, to: curve)
        }
    }

    /// **Give one node its derived tangents back** — the node menu's Reset Curve, and the only way
    /// out of `.free` once a handle has been dragged.
    ///
    /// The handles are zeroed as well as the mode being restored, which is not redundant:
    /// `.autoClamped` ignores the stored pair, so leaving a dragged pair behind would store two
    /// numbers nothing reads and resurrect them the moment another handle drag seeded from
    /// `effectiveHandles` — the artist's reset would come undone one gesture later, with nothing on
    /// screen to explain it.
    ///
    /// - Returns: whether the document changed. False when the node is already on the default, which
    ///   is what lets the menu hide the item rather than offering an action that does nothing.
    @discardableResult
    func resetGraphNodeKeyCurve(target: KeyframeTarget, parameterID: String, frame: Int) -> Bool {
        guard var curve = graphNodeCurve(target: target, parameterID: parameterID),
              var key = curve.key(atFrame: frame)
        else { return false }
        key.tangentMode = .autoClamped
        key.inHandle = .zero
        key.outHandle = .zero
        curve.setKey(key)
        return writeGraphNodeCurve(target: target, parameterID: parameterID, to: curve)
    }

    /// Whether that node has anything to reset — an authored tangent rather than a derived one. The
    /// menu reads this so Reset Curve appears only where it would do something, which is
    /// `Clear Loop Range`'s rule on the ruler menu beside it.
    func graphNodeKeyIsAuthored(target: KeyframeTarget, parameterID: String, frame: Int) -> Bool {
        guard let key = graphNodeCurve(target: target, parameterID: parameterID)?
                .key(atFrame: frame)
        else { return false }
        return key.tangentMode != .autoClamped
    }

    /// **The same write, on a folder's grade** — KEYFRAMES.md §2.21, stage 2b, and the folder twin of
    /// `setEffectParameterTrack(layerIndex:parameterID:to:)` above.
    ///
    /// Every rule that overload's doc comment states holds here verbatim and for the same reasons, so
    /// they are not restated: nil-or-empty removes the track, `withStructureUndo` is avoided for its
    /// cost *and* because its equality early-out would swallow the write, non-scalar parameters are
    /// refused at the door rather than in the resolver, and nothing is recorded while an enclosing
    /// bracket is open. What follows is only what genuinely differs.
    ///
    /// **A folder is addressed by id, not by an index, and that is the shape the rest of the file
    /// already uses** — `setNodeEffect`, `setMixBlendMode`, `setAlphaMask(_:forFolder:)` and
    /// `setFolderOpacity` all take a `UUID`, because `folders` carries no ordering an artist can see
    /// (§4.1: sibling order is derived from the layers each folder holds, not from this array). So the
    /// by-id addressing the layer overload has to reach for *inside* its undo closures, to survive a
    /// restack, is simply what a folder's whole signature is — there is no index here to go stale.
    ///
    /// **Presence is `effect != nil` outright, with no `folderEffect` accessor to ask.** A layer needs
    /// one because `kind` and `effect` are two fields that can disagree — a `.raster` layer carrying a
    /// stale grade must not start grading — while `LayerFolder.effect`'s presence *is* the effect-node
    /// form (`LayerFolder.effect`, `maxInputCount`), so there is no second field to reconcile. This
    /// therefore accepts an ordinary group as readily as a compositor node, exactly as `setNodeEffect`
    /// does and for its stated reason.
    ///
    /// - Returns: whether the document changed.
    @discardableResult
    func setEffectParameterTrack(folderID: UUID, parameterID: String, to curve: AnimationCurve?) -> Bool {
        guard let index = folders.firstIndex(where: { $0.id == folderID }),
              let parameter = folders[index].effect?.parameters.first(where: { $0.id == parameterID }),
              parameter.isScalarAnimatable
        else { return false }

        let before = folders[index].effectTracks[parameterID]
        let after = (curve?.isEmpty == false) ? curve : nil
        guard after != before else { return false }

        // A mark a key lands on, or a key leaves, goes — the layer overload above carries the
        // argument, and it holds here for the same reason: §2.21 makes a folder's grade animate
        // exactly as a layer's, so its marks must not be able to strand either.
        let marksBefore = folders[index].keyframeMarks
        let marksAfter: [Int]
        if marksBefore.isEmpty {
            marksAfter = marksBefore
        } else {
            let target = KeyframeTarget.folder(id: folderID)
            var stateAfter = keyframeState(of: target)
            if let after { stateAfter.tracks[parameterID] = after }
            else { stateAfter.tracks.removeValue(forKey: parameterID) }
            marksAfter = Self.marks(marksBefore,
                                    droppingKeyed: keyedFrames(of: target)
                                        .union(keyedFrames(of: target, in: stateAfter)))
        }

        guard beginCanvasEdit() else { return false }
        writeFolderEffectParameterTrack(after, marks: marksAfter,
                                        parameterID: parameterID, folderID: folderID)

        guard structureUndoDepth == 0, gestureSnapshot == nil else { return true }
        recordUndo(label: .effectKeys,
                   cost: Self.trackUndoCost(before) + Self.trackUndoCost(after),
                   undo: { [weak self] in
                       self?.writeFolderEffectParameterTrack(before, marks: marksBefore,
                                                             parameterID: parameterID, folderID: folderID)
                   }, redo: { [weak self] in
                       self?.writeFolderEffectParameterTrack(after, marks: marksAfter,
                                                             parameterID: parameterID, folderID: folderID)
                   })
        return true
    }

    /// The one mutation both directions of the undo above go through, addressing the folder by id —
    /// re-resolved on every call rather than captured, because a folder deleted and restored between
    /// the edit and the undo is a different position in `folders` and the same id. The marks ride with
    /// the curve for the layer overload's reason.
    private func writeFolderEffectParameterTrack(_ curve: AnimationCurve?, marks: [Int],
                                                 parameterID: String, folderID: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == folderID }) else { return }
        if let curve {
            folders[index].effectTracks[parameterID] = curve
        } else {
            folders[index].effectTracks.removeValue(forKey: parameterID)
        }
        if folders[index].keyframeMarks != marks { folders[index].keyframeMarks = marks }
    }

    /// Roughly what one retained `AnimationCurve` costs `UndoHistory`'s byte budget.
    ///
    /// A key is one `Int`, five `Double`s and two small enum rawValues; 96 bytes is that with the
    /// array's own slack rounded up, and the 64 is the dictionary entry plus the id string. The number
    /// matters only in that it is *small*: a 40-key curve is under 4 KiB, so a session that keyframes
    /// heavily costs the history what a couple of structural edits do, rather than what one 16 MiB
    /// whole-cel snapshot does.
    private static func trackUndoCost(_ curve: AnimationCurve?) -> Int {
        guard let curve else { return 0 }
        return 64 + 96 * curve.keys.count
    }

    /// Renames a layer — **the Rename action's model half, and the one place `hasCustomName` is set.**
    ///
    /// It used to be a bare `canvasManager.layers[index].name = trimmed` in the panel, which is how the
    /// flag could have gone missing: a write nobody routes through cannot record that it happened. This
    /// mirrors `renameFolder`, including the undo step it always should have had.
    func renameLayer(at index: Int, to name: String) {
        guard layers.indices.contains(index) else { return }
        withStructureUndo(label: .renameLayer) {
            layers[index].name = name
            layers[index].hasCustomName = true
        }
    }

    /// Replaces the colour on a value layer, leaving every other property alone. Nothing happens on a
    /// layer that is not `.value` — the kind is what makes a fill live (`Layer.valueFill`), so writing
    /// one onto a raster layer would store a value that never renders. `setLayerEffect`'s rule.
    ///
    /// **Deliberately *not* also refused in effect mode**, which was the tempting symmetry. `fill` is
    /// the layer's stored colour in both modes and live in one; refusing to write it while an effect is
    /// on would mean the colour a flip-back restores could never be chosen in advance, and would make
    /// this setter and `Layer.valueFill` disagree about what the field is — one treating it as "the
    /// colour", the other as "the colour, when it counts". The panel hides the swatch in effect mode,
    /// which is where "you cannot pick this right now" belongs.
    func setLayerFill(layerIndex: Int, to fill: ValueFill) {
        guard layers.indices.contains(layerIndex), layers[layerIndex].kind == .value,
              layers[layerIndex].fill != fill else { return }
        withStructureUndo(label: .valueLayerColor) {
            layers[layerIndex].fill = fill
        }
    }

    func deleteLayer(at index: Int) {
        guard layers.indices.contains(index) else { return }
        if floatingPiece?.targetLayerID == layers[index].id {
            // This starts the piece's set-down; while it is on its way down the delete is refused out loud by the
            // transaction's `beginCanvasEdit` below (`prepareCanvasEdit`'s set-down arm).
            guard commitEditsInFlight() else { return }
        }
        // Settle a float lifted from this layer *before* the layer goes, for `rasterizeLayer`'s
        // reason one door along. `handleActiveContextChanged` below does commit it, but by then the
        // layer is out of `layers`, so `vectorCanvas(of:)` resolves nothing and the suppression
        // is left on the canvas — which `captureStructure` above is still holding by reference, so
        // undoing the delete brings the layer back with its ink suppressed and nothing left alive to
        // clear it.
        commitVectorFloatIfLifted(fromLayer: layers[index].id)
        withStructureUndo(label: .deleteLayer) {
            // If the deleted layer is the active one, currentLayerIndex's *numeric* value may end up
            // unchanged (a later layer slides into the same slot) — didSet won't fire, so
            // handleActiveContextChanged() must be called explicitly to invalidate any selection/
            // floating piece keyed to the now-deleted layer's UUID.
            let deletingActiveLayerInPlace = index == currentLayerIndex
            let deletedID = layers[index].id
            layers.remove(at: index)
            dropMaskSource(.layer(deletedID))
            if layers.isEmpty {
                currentLayerIndex = -1
            // Deleting a layer *below* the active one shifts every later index down by one, so
            // currentLayerIndex must shift too, or "active" silently jumps to whatever slid into the
            // old index and subsequent strokes land on the wrong layer.
            } else if index < currentLayerIndex {
                currentLayerIndex -= 1
            } else if currentLayerIndex >= layers.count {
                currentLayerIndex = layers.count - 1
            } else if deletingActiveLayerInPlace {
                handleActiveContextChanged()
            }
        }
        recordLayerStackChange("deleted layer at \(index)")
    }

    // MARK: - Playhead

    /// **No ceiling.** The playhead goes wherever it is sent, and the track is laid out past it.
    ///
    /// It used to clamp to the scene's length, which on a new document is 12 — so the ruler drew
    /// columns the playhead flatly refused to visit, because `TimelineTrackView.displayedFrameCount`
    /// always lays out a screenful past the right edge while this clamped to the scene. Scrubbing
    /// stopped dead partway across a track that visibly continued. The owner's report: "im not sure
    /// why I cannot move the time selection in the timeline past a certian frame (default is 12)".
    ///
    /// **Scrubbing is not authoring, and that is why this method is two lines and touches nothing
    /// else.** An earlier version of the fix lengthened the scene to admit the frame, on the
    /// reasoning that the length was the laid-out track rather than the animation. It shipped a real
    /// bug: a new layer's first block spans the scene (`newLayerBlockLength`), so a scrub out to
    /// frame 200 gave the next layer a 200-frame block, and playback then ran two hundred frames of
    /// empty track — for real, because by then the block *was* the content, and it was saved that
    /// way. The scene is what has been drawn; the playhead reaching a frame is not a drawing
    /// reaching it.
    func goToFrame(_ frame: Int) {
        let target = max(0, frame)
        if target != currentFrame {
            if !isPlaying { FrameStepCensus.stepped(to: target) }
            noteFrameStep()
        }
        currentFrame = target
    }

    /// **A frame step is a flip, until it settles** — the transport's step buttons, a tap or scrub on
    /// the ruler. True from the step until `frameStepSettleSeconds` pass with no other step, and while
    /// it is the live pair is not re-minted (`mintSandwichRebuild`) and no under picture is made: the
    /// owner, 2026-11-18, *"frames are already baked, so a step should show the baked frame at once"*.
    ///
    /// **150 ms, since S1 (SCHEDULER_DESIGN.md §4: "steps stopped 150 ms")** — it was half a second while
    /// the layers' pictures could reach the screen one at a time, and the bake had to stay up long
    /// enough to hide that. The hosts now take over from the bake as one set (`CanvasPresenter`), so
    /// the quiet only keeps a burst of steps from starting renders nobody will see.
    @Published private(set) var frameStepIsSettling = false
    private var frameStepSettle: DispatchWorkItem?
    /// How long after the last step the layers are asked for their own pictures again.
    static let frameStepSettleSeconds: TimeInterval = 0.15

    /// **Whether the frames are flipping**: playing, or a step that has not settled.
    var framesAreFlipping: Bool { isPlaying || frameStepIsSettling }

    private func noteFrameStep() {
        guard !isPlaying else { return }
        if !frameStepIsSettling { frameStepIsSettling = true }
        frameStepSettle?.cancel()
        let settle = DispatchWorkItem { [weak self] in self?.endFrameStepSettle() }
        frameStepSettle = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.frameStepSettleSeconds, execute: settle)
    }

    /// Ends the settle at once — a touch that is about to edit needs the layers drawing themselves.
    private func endFrameStepSettle() {
        frameStepSettle?.cancel()
        frameStepSettle = nil
        if frameStepIsSettling { frameStepIsSettling = false }
    }

    /// `loopStartFrame`/`loopEndFrame` ordered, with a missing one standing in as the animation's own
    /// boundary — frame 0 for a missing start, the last drawn frame for a missing end.
    ///
    /// **Floored at zero and not ceilinged at all, which is a deliberate asymmetry.** Markers are
    /// *intent*: an artist who put one out past the last drawing said "my shot runs to here", and
    /// `FrameExport.frameRange`'s doc turns on the same reading. There used to be a ceiling — the
    /// stored `sceneFrameCount`, i.e. the laid-out track — and when that field went (TODO 50) the
    /// obvious substitution was `contentEndFrame`. That would have been wrong in a way a test caught:
    /// it silently retracts a marker the artist placed in the empty track, and the empty track is
    /// where a marker for a shot you are about to draw naturally goes.
    var effectiveLoopRange: ClosedRange<Int> {
        let lastDrawn = max(contentEndFrame - 1, 0)
        let a = loopStartFrame ?? 0
        let b = loopEndFrame ?? lastDrawn
        let start = max(min(a, b), 0)
        // `max(…, start)` and not merely `max(a, b)`: two markers both below zero would otherwise
        // produce an upper bound under the floored lower one, and `start...end` traps on that.
        let end = max(max(a, b), start)
        return start...end
    }

    func setLoopStart(_ frame: Int) {
        let end = loopEndFrame ?? max(contentEndFrame - 1, 0)
        loopStartFrame = min(frame, end)
        loopEndFrame = max(frame, end)
    }

    func setLoopEnd(_ frame: Int) {
        let start = loopStartFrame ?? 0
        loopStartFrame = min(start, frame)
        loopEndFrame = max(start, frame)
    }

    func clearLoopRange() {
        loopStartFrame = nil
        loopEndFrame = nil
    }

    /// Step/step-back, wrapping the same way playback does so the two agree about where the
    /// animation ends — with no markers set that is the last drawn frame, not the last laid-out one
    /// (see `contentEndFrame`).
    ///
    /// Only the looping branch wraps. With looping off this walks out into the empty track without a
    /// ceiling, which is how the playhead reaches a blank frame to start a new block on in the first
    /// place; clamping it to the content would make those frames unreachable from the transport
    /// buttons.
    func stepFrame(by delta: Int) {
        var next = currentFrame + delta
        if isLoopEnabled {
            let start = playbackStartFrame
            let end = playbackEndFrame
            if next < start { next = end }
            if next > end { next = start }
            goToFrame(next)
            return
        }
        // Not clamped to the scene either — `goToFrame` is the one place the playhead's bounds are
        // decided, so the transport button and a ruler scrub cannot disagree about where the timeline
        // ends. It walks out into the empty track the view lays out past the last drawing.
        goToFrame(next)
    }

    // MARK: - Playback bounds
    //
    // An unset loop marker means "the end of the *animation*", not "no boundary": the first frame
    // stands in for a missing loop start and the last drawn frame for a missing loop end. That
    // substitution lets both modes share one rule instead of each needing a special case for unset
    // markers. Set both markers and they become the animation window outright, content or no.

    /// **One past the last frame any layer actually has a block on — the end of the scene, and the
    /// only account of it.** How long the animation is, how far the ruler and the gridlines are
    /// ruled, how long a new layer's first block is, what "extend to end" fills to, where playback
    /// stops, what an export covers, and the universe `BakeQueue` bakes over: all of them, this.
    ///
    /// **There used to be a second answer and it was wrong.** `sceneFrameCount` was a stored
    /// `@Published var … = 12` whose every write in the app was `sceneFrameCount = max(sceneFrameCount,
    /// …)` — eight of them, so it could rise and never fall — persisted into `ProjectManifest` and
    /// snapshotted by `captureStructure`. The owner found it from behaviour (TODO 50): *"if I do an
    /// extend to end on a cel, then it extends that cel to the 12th frame even if the last cel is not
    /// on frame 12… if I manually extend a frame to a further frame, then retract it back, then do an
    /// extend to end, then the extend to end goes up to that last frame I extended to."* Both are the
    /// same defect — a high-water mark reported as a length — and playback was the one consumer that
    /// escaped it, because playback already asked this accessor. The field is gone; do not bring back
    /// a stored one, and do not add a recompute that runs on *some* edits, which is how a derived
    /// quantity becomes a stale one.
    ///
    /// **The empty track past the end is a view concern and stays one**, so nothing here needs to be
    /// larger than the drawing: `TimelineTrackView.Coordinator.displayedFrameCount` lays out two
    /// screenfuls beyond wherever the artist has scrolled, which is what lets a block be dropped out
    /// past the last one, and `TimelineGraphBand.drawnFrameCount` widens for a key sitting past the
    /// end. Neither is this number, and neither ever was.
    ///
    /// **Written as a walk rather than `flatMap`**, because it is read on the scroll delegate, in
    /// `relayout`, on every bake kick and on every playback tick, and a document is 300–1000 cels: the
    /// obvious `layers.flatMap(\.cels).map(\.endFrame).max()` allocates two arrays each time and this
    /// allocates none.
    ///
    /// Zero when no layer holds a cel at all — an empty document has no scene — which the callers
    /// turn back into frame 0 rather than a negative bound. See `defaultNewSceneFrameCount` for what
    /// the twelve became.
    var contentEndFrame: Int {
        var end = 0
        for layer in layers {
            for cel in layer.cels where cel.endFrame > end { end = cel.endFrame }
        }
        return end
    }

    /// **How long a brand-new document is**, and all that is left of the old field's `= 12`.
    ///
    /// It applies at exactly one moment: the first layer added to a document with no layers at all,
    /// which is what `CanvasSizePickerView.createCanvas()` does immediately after setting the canvas
    /// size. Every later layer is sized by `newLayerBlockLength` to the scene that already exists.
    static let defaultNewSceneFrameCount = 12

    /// The length of the single block a genuinely **new** layer's cel gets — one with no source cel to
    /// match — is **the scene**, or `defaultNewSceneFrameCount` when there is no scene yet.
    ///
    /// One accessor because there are three constructors that mint a layer out of nothing —
    /// `addLayer`, `addVectorLayer`, `addValueLayer` — and they used to spell `max(sceneFrameCount, 1)`
    /// three times. A new layer that did not span the scene would be undrawable at frames the rest of
    /// the document has.
    ///
    /// Selection transfers have a source duration to preserve instead. Vector Duplicate and To
    /// New Layer keep the source span; independent raster Duplicate starts that duration at the
    /// pressed document frame. None falls back to inventing a whole-scene span for a missing source.
    var newLayerBlockLength: Int {
        max(contentEndFrame, layers.isEmpty ? Self.defaultNewSceneFrameCount : 1)
    }

    /// **The denominator the transport's "Frame n/N" shows** — the scene, widened to admit a playhead
    /// parked past the end of it.
    ///
    /// A model accessor rather than three tokens inside `AnimationTimeline.frameLabel`, because a rule
    /// a view holds is a rule the fast tier cannot see: hard-coding the old `12` here passed the whole
    /// suite when it was tried as a mutation, which is precisely the "assert what is drawn, not only
    /// what is stored" hole CLAUDE.md describes.
    ///
    /// **The widening is display-only and must stay so.** Parking out past the end reads "Frame 40/40"
    /// rather than the impossible "Frame 40/12"; nothing is written back, because scrubbing is not
    /// authoring (`goToFrame`).
    var displayedSceneLength: Int { max(contentEndFrame, currentFrame + 1) }

    /// Whether the user has placed either loop marker.
    var hasLoopBoundary: Bool { loopStartFrame != nil || loopEndFrame != nil }

    /// The frame playback runs from: the loop start, or the first frame.
    var playbackStartFrame: Int { hasLoopBoundary ? effectiveLoopRange.lowerBound : 0 }

    /// The last frame playback shows: the loop end, or the last frame that has a drawing on it.
    var playbackEndFrame: Int {
        hasLoopBoundary ? effectiveLoopRange.upperBound : max(contentEndFrame - 1, 0)
    }

    /// Where the playhead should sit when the play button is pressed. Pressing play while parked at
    /// (or past) the end replays from the start rather than stopping on the spot.
    func playbackEntryFrame() -> Int {
        (currentFrame < playbackStartFrame || currentFrame >= playbackEndFrame) ? playbackStartFrame : currentFrame
    }

    /// Advances the playhead `count` frames of playback. Returns false when playback has run off the
    /// end and should stop — with looping off, or while a recording must end at the boundary.
    ///
    /// `count` is a number of *frames of elapsed time*, not a number of ticks — see `PlaybackClock`.
    /// A tick that arrives two frame intervals late passes 2 and the animation skips a frame, which
    /// is the point: the alternative is playing back in slow motion whenever the main thread is busy.
    /// A refused advance still leaves the playhead on the end frame it reached, and `count` frames
    /// cost **one** write to `currentFrame` — whose `didSet` runs `handleActiveContextChanged`, which
    /// is not free — rather than one per frame stepped over.
    ///
    /// The walk is the single-frame rule applied `count` times and deliberately not a second,
    /// parallel account of where playback wraps and stops;
    /// `testAdvancingByNIsExactlyNSingleAdvances` pins that against the characterizations above.
    @discardableResult
    func advancePlayback(by count: Int = 1) -> Bool {
        // Hoisted: `playbackEndFrame` walks every cel of every layer, and neither bound depends on
        // where the playhead is.
        let start = playbackStartFrame
        let end = playbackEndFrame
        // A take ends at its first endpoint, including a tick that crosses it by many frames.
        // Periodic folding must not consume that boundary before tickPlayback can stop the take.
        let looping = isLoopEnabled && !isRecording
        var remaining = max(count, 0)
        var frame = currentFrame
        var taken = 0
        var ranOff = false
        while taken < remaining {
            // Inside the loop range the walk is periodic, so an arbitrarily long catch-up folds to
            // at most one cycle of real work. Outside it the walk is not yet periodic — parked
            // before the start it plays *forward* into the range, and past the end it snaps in on
            // the first step — but reaching the range costs at most the scene's length in steps.
            if looping, frame >= start, frame <= end {
                remaining = taken + (remaining - taken) % (end - start + 1)
                if taken >= remaining { break }
            }
            guard frame < end else {
                guard looping else {
                    ranOff = true
                    break
                }
                frame = start
                taken += 1
                continue
            }
            frame += 1
            taken += 1
        }
        if frame != currentFrame { currentFrame = frame }
        return !ranOff
    }

    // MARK: - The playback clock
    //
    // The clock lives here and not on `AnimationTimeline`, which owned it as two `@State`s and a
    // `Timer` until 2026-09-01. Four defects came with that and all four are structural rather than
    // fixable in place: the timer ran in the default run-loop mode, so playback stalled during any
    // scroll or drag; `1.0 / fps` was captured into the timer's interval when play was pressed, so
    // a rate change mid-play did nothing; there was no wall clock, so a late tick *stretched* time
    // instead of skipping and the clock drifted; and nothing outside that one view could see that
    // playback was running. The last is the one that blocked work rather than merely being wrong —
    // a background baker cannot prebake ahead of a playhead it cannot observe (RENDER §3.6-3.7),
    // and audio (TODO 28) and keyframe scrubbing (KEYFRAMES §5) need the same hoist.

    /// Whether the animation is playing. Observable, so anything in the app can ask — which is the
    /// half of this that the view could not provide at all.
    @Published private(set) var isPlaying: Bool = false

    /// The wall clock, injectable so a logic test can hand it numbers rather than sleeping through
    /// real frames. Playback reads it through `playbackNow`.
    ///
    /// Foundation only. RENDER §2.6 rules out anything one OS can signal and another cannot, which
    /// is why this is not `CACurrentMediaTime` or a `CADisplayLink`.
    var wallClock: () -> TimeInterval = { Date.timeIntervalSinceReferenceDate }

    /// **The clock playback derives its position from** — FILM_AND_SOUND.md §4.2: while sound plays, the
    /// time the sound device has presented (`SoundTransport.now`), so sound and picture cannot drift; with
    /// none playing, the wall clock. A take's samples are timed against it too, so they land on the frames
    /// that were on screen.
    func playbackNow() -> TimeInterval {
        soundStorage?.now() ?? wallClock()
    }

    private var playbackClock: PlaybackClock?
    private var playbackTimer: Timer?

    private func playbackDeadline(clock: PlaybackClock, from frame: Int, through end: Int) -> TimeInterval {
        let remaining = max(0, end - frame)
        let finalFrameOffset = Double(clock.framesConsumed) + Double(remaining)
        return clock.epoch + finalFrameOffset / Double(fps)
    }

    /// Manual stops use the current clock before it is cleared. A tick that reaches the end passes
    /// its deadline explicitly, using the clock and playhead from before the tick spent its frames.
    func recordingPlaybackDeadline() -> TimeInterval? {
        guard let clock = playbackClock else { return nil }
        return playbackDeadline(clock: clock, from: currentFrame, through: playbackEndFrame)
    }

    /// How much faster than the frame rate the tick source asks. The tick only sets the *resolution*
    /// of the answer — `PlaybackClock` decides how many frames are actually due — but a tick source
    /// running at exactly `1/fps` lands 0 frames on one fire and 2 on the next as the two clocks
    /// beat against each other, which reads as judder. Oversampling costs a handful of integer
    /// comparisons a second and removes the beat.
    private static let playbackTickOversample: Double = 3

    /// Play, from `playbackEntryFrame()` — with the document's sound when it has any, whose device then
    /// times the picture (`playbackNow`).
    func play() {
        guard !isPlaying else { return }
        // Pressing Play puts a selected figure down (FIGURE_3D.md §4.1).
        leaveScene3D(.play)
        // Through `goToFrame`, which is the one place the playhead's bounds are decided.
        goToFrame(playbackEntryFrame())
        // Playing is the flip itself; the entry jump is not a step left to settle after it stops.
        endFrameStepSettle()
        let heard = soundIsAudible ? sound.play(soundScore(from: currentFrame), wallNow: playbackNow()) : nil
        // The clock starts when the first frame's sound is heard: the picture waits out the device's latency.
        playbackClock = PlaybackClock(startedAt: heard ?? playbackNow())
        isPlaying = true
        schedulePlaybackTimer()
    }

    /// Stop, from wherever. Idempotent — `@Published` fires on every write, equal or not, so the
    /// guard is what keeps a stop from a view that is merely disappearing off the invalidation path.
    func stopPlayback(atRecordingDeadline deadline: TimeInterval? = nil) {
        guard isPlaying else { return }
        let recordingDeadline = isRecording ? (deadline ?? recordingPlaybackDeadline()) : nil
        playbackTimer?.invalidate()
        playbackTimer = nil
        playbackClock = nil
        playbackHeld = false
        isPlaying = false
        soundStorage?.stop()
        parkSound()
        // **A take cannot outlive the clock it is timed against** — KEYFRAMES.md §5. Playback stops
        // from four places besides the record button (the end of the scene, a canvas touch, the play
        // button, `returnToGallery`) and a take left armed through any of them would keep capturing
        // against a clock that is no longer moving the playhead, so its samples would all resample
        // onto one frame. `stopRecording` calls this in turn; the `isRecording` guard there is what
        // makes the pair terminate.
        if isRecording { stopRecording(atPlaybackDeadline: recordingDeadline) }
    }

    func togglePlayback() {
        if isPlaying { stopPlayback() } else { play() }
    }

    /// Whether the tick source is paused without playback having stopped — see `holdPlayback`.
    private var playbackHeld = false

    /// **Pauses the playhead for the moment it takes to learn what a finger on the canvas is**, and
    /// does not stop playback. A lone finger may be about to draw — and a stroke cannot have the
    /// playhead move under it (`settleInteraction`) — or may be the first of the two fingers of a
    /// pan, in which case playback was never supposed to notice (TODO (130)). Holding is the answer
    /// that is right for both: the ticks wait, then `stopPlayback` ends it for a stroke, or
    /// `releasePlaybackHold` resumes it for a transform.
    ///
    /// **Not while a take is recording**, whose clock is the performance: pausing it would leave a
    /// gap in what is being captured, and a touch that continues a take has nothing to wait for.
    func holdPlayback() {
        guard isPlaying, !isRecording else { return }
        playbackHeld = true
        // Sound pauses with the picture; its device runs on, silent, so a resume needs no restart.
        soundStorage?.hold()
    }

    /// Resumes a held playhead **from where it stands**: the clock is rebased, so the time spent
    /// held is not owed back as skipped frames.
    func releasePlaybackHold() {
        guard playbackHeld else { return }
        playbackHeld = false
        playbackClock?.rebase(at: recueSound() ?? playbackNow())
    }

    /// Hands the playhead whatever frames the wall clock says are due, and stops playback if that
    /// ran off the end. Called by the tick source, and directly by tests driving `wallClock`.
    func tickPlayback() {
        guard isPlaying, !playbackHeld else { return }
        followSound()
        guard let previousClock = playbackClock else { return }
        let previousFrame = currentFrame
        var clock = previousClock
        let due = clock.take(at: playbackNow(), fps: fps)
        playbackClock = clock
        guard due > 0 else { return }
        let advanced = advancePlayback(by: due)
        // **The anchor every interval in a `PlaybackTrace` report is measured between**, and it is
        // placed *after* the advance deliberately: the flip is what the artist sees, and the SwiftUI
        // pass that draws it has not started yet. See `PlaybackTrace` for what the report is for.
        PlaybackTrace.mark(.tick, value: currentFrame)
        // A take stops on the final frame even with looping enabled (KEYFRAMES.md §5). The clock
        // from before this tick gives that frame's deadline even when the tick arrived late.
        let end = isRecording ? playbackEndFrame : nil
        if !advanced {
            let deadline = end.map { playbackDeadline(clock: previousClock, from: previousFrame, through: $0) }
            stopPlayback(atRecordingDeadline: deadline)
        } else if let end, currentFrame >= end {
            stopRecording(atPlaybackDeadline: playbackDeadline(clock: previousClock, from: previousFrame, through: end))
        }
    }

    private func schedulePlaybackTimer() {
        playbackTimer?.invalidate()
        let interval = 1.0 / (Double(max(fps, 1)) * Self.playbackTickOversample)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            self.tickPlayback()
        }
        // `.common`, not the default mode: a timer in the default mode does not fire while a scroll
        // view or a drag gesture is tracking, so playback used to freeze for as long as the artist
        // held a finger on the timeline.
        RunLoop.main.add(timer, forMode: .common)
        playbackTimer = timer
    }

    private func rebasePlaybackClock() {
        guard isPlaying else { return }
        // Sound is cued again at the new rate, so its frames and the picture's stay one count.
        playbackClock?.rebase(at: (playbackHeld ? nil : recueSound()) ?? playbackNow())
        // The tick source's interval is derived from the rate, so it is re-cut with it.
        schedulePlaybackTimer()
    }

    // MARK: - Sound (FILM_AND_SOUND.md §4.2, F3)

    /// **The document's sound rows** — what plays with the picture (FILM_AND_SOUND.md §2.6): saved as
    /// `ProjectManifest.soundTracks`, each clip's file in the package's `audio/` folder. Published so the
    /// recorder writes it into the scene; **never part of a bake key** — sound reaches no pixel, so a change
    /// here marks no structure write and dirties no frame (`SoundDocumentLogicTests` pins it).
    @Published var soundTracks: [SoundTrack] = [] {
        didSet {
            guard soundTracks != oldValue else { return }
            soundTracksChanged()
            guard !isPlaying else { return }
            parkSound()
        }
    }

    /// **The sound clip the artist has picked on the timeline** (F4b): its card (volume, fades) is on the dock
    /// while it is set, and a second tap on it opens its menu. Cleared when the clip goes (`soundTracksChanged`).
    @Published var selectedSoundClipID: UUID?

    /// **Each sound file's waveform and length, once read** — built off main by an R2 job per file
    /// (`requestSoundWaveforms`) and drawn in the sound rows. Derived, never saved.
    @Published var soundWaveforms: [SoundAssetID: SoundWaveform] = [:]
    /// Files whose waveform job is out or has failed, so a file is read once.
    var soundWaveformsAsked: Set<SoundAssetID> = []
    /// The rows as they were when a sound drag or slider began — what each live change is computed from, and
    /// the undo step's "before" (`beginSoundGesture`).
    var soundGestureBaseline: [SoundTrack]?

    /// **Files imported this session and not yet saved** — where each one waits (`SoundImport.directory`)
    /// until a save copies it into the package.
    private var importedSoundFiles: [SoundAssetID: URL] = [:]

    /// **Where a clip's file is**: the package's `audio/` once a save has put it there, else the staged copy
    /// an import made this session. Read against `projectURL` at the time of asking, so a save that renames
    /// the package moves nothing here. Nil when neither names it; a file that has gone from where it was named
    /// is the decoder's to report, and play says so (`CanvasNotice.soundUnavailable`) — the clip is kept.
    func soundFileURL(_ asset: SoundAssetID) -> URL? {
        if let projectURL,
           let url = try? ProjectPackageLayout.existingURL(named: asset.fileName, role: .sound, in: projectURL),
           FileManager.default.fileExists(atPath: url.path) { return url }
        return importedSoundFiles[asset]
    }

    /// Records where an imported file's bytes are until a save copies them in — the import's landing, and a
    /// test's way to hand the player a fixture.
    func adoptSoundFile(_ url: URL, as asset: SoundAssetID) {
        importedSoundFiles[asset] = url
    }

    /// **Every file the sound rows name, and where its bytes are now** — what a save copies into `audio/`.
    /// A file found nowhere (its staged copy gone) is left out and its clip kept: play says it is missing.
    ///
    /// **And every file an undo or redo step still names** (F4a's hand-off rule): a clip deleted and then saved
    /// keeps its file in `audio/` while its delete can be undone, so the undo finds it.
    func soundFilesForSave() -> [SoundAssetID: URL] {
        var files: [SoundAssetID: URL] = [:]
        for asset in SoundEdit.assets(soundTracks).union(history.soundAssetsNamed) {
            if let url = soundFileURL(asset), FileManager.default.fileExists(atPath: url.path) { files[asset] = url }
        }
        return files
    }

    /// The decoder sound files are read with: the import's measure and the transport's reads.
    var soundDecoder: any SoundDecoder = AppleSoundDecoder()

    /// **Imports a sound file** (Add → Import Sound, FILM_AND_SOUND.md §3.2): copied whole and measured by an
    /// R1 job — the artist just picked it, and a long recording's copy is not main's work — then placed on a
    /// track of its own, starting on the frame the playhead was on when it was picked, as one undo step.
    /// `completion` answers whether it landed; a file that will not open as sound is refused and left out.
    func importSound(at picked: URL, completion: @escaping (Bool) -> Void = { _ in }) {
        let frame = currentFrame
        let decoder = soundDecoder
        Scheduler.shared.submit(Job(key: JobKey("sound import", UUID()), jobClass: .answer, name: "sound import",
                                    work: { _ in Result { try SoundImport.stage(picked, decoder: decoder) } },
                                    land: { [weak self] result in
            guard let self, case .success(let staged) = result else { return completion(false) }
            completion(self.placeImportedSound(staged, at: frame))
        }))
    }

    /// The import's landing on main: the staged file adopted and its clip placed, undoably.
    @discardableResult
    func placeImportedSound(_ staged: SoundImport.Staged, at frame: Int) -> Bool {
        // Earlier edits own their history before this step joins it (`insertVideo`'s rule).
        guard commitAllInteractiveState() else { return false }
        adoptSoundFile(staged.file, as: staged.asset)
        let before = soundTracks
        let after = SoundImport.adding(SoundImport.clip(for: staged, at: frame), to: before)
        soundTracks = after
        recordSoundEdit(.importSound, from: before, to: after)
        return true
    }

    /// **Samples the sound device has presented since play started**, nil while no sound plays — exposed on
    /// the play button's accessibility value, so a UI test can see sound advance (F4a's gate).
    var soundPresentedSamples: Int64? { soundStorage?.presentedSamples }

    /// The transport, made the first time the document has sound to play or prefetch.
    private var soundStorage: SoundTransport?

    /// **The player's sound**: the Apple device and decoder unless a test installs its own.
    var sound: SoundTransport {
        get {
            if let soundStorage { return soundStorage }
            let made = SoundTransport(makeOutput: { AppleSoundOutput() }, decoder: soundDecoder, scheduler: .shared)
            install(made)
            return made
        }
        set { install(newValue) }
    }

    private func install(_ transport: SoundTransport) {
        soundStorage?.stop()
        transport.resolveAsset = { [weak self] in self?.soundFileURL($0) }
        transport.onEvent = { [weak self] in self?.soundEvent($0) }
        soundStorage = transport
    }

    /// Whether any clip would be heard — with none, nothing about sound is made or asked.
    private var soundIsAudible: Bool { SoundTransport.isAudible(soundTracks) }

    /// What the transport plays from `frame`: the loop is the picture's own (`advancePlayback`).
    private func soundScore(from frame: Int) -> SoundTransport.Score {
        SoundTransport.Score(tracks: soundTracks, fps: fps, entryFrame: frame,
                             range: playbackStartFrame...max(playbackStartFrame, playbackEndFrame),
                             looping: isLoopEnabled && !isRecording)
    }

    /// Cues sound from the playhead while the device runs; the moment that frame is heard, or nil.
    private func recueSound() -> TimeInterval? {
        guard let soundStorage, soundStorage.isSounding else { return nil }
        return soundStorage.recue(soundScore(from: currentFrame))
    }

    /// **Each tick while sound plays**: a rate, a loop marker or a track changed under the cue is cued
    /// again from the playhead (and the picture's clock rebased with it); then decode is topped up.
    private func followSound() {
        guard let soundStorage, soundStorage.isSounding else { return }
        if let heard = soundStorage.follow(soundScore(from: currentFrame)) { playbackClock?.rebase(at: heard) }
        soundStorage.tick()
    }

    /// **Parked**: the first seconds of what play would hear are decoded now (R2), so play starts at once.
    private func parkSound() {
        guard !isPlaying else { return }
        if soundIsAudible { sound.park(soundScore(from: playbackEntryFrame())) } else { soundStorage?.stop() }
    }

    private func soundEvent(_ event: SoundTransport.Event) {
        switch event {
        case .stopRequested:
            stopPlayback()
        case .routeChanged:
            guard isPlaying, !playbackHeld, let soundStorage else { return }
            let heard = soundStorage.restart(soundScore(from: currentFrame), wallNow: wallClock())
            playbackClock?.rebase(at: heard ?? playbackNow())
        case .failed(let message):
            raise(.soundUnavailable(message))
        }
    }

    // MARK: - The frame baker (RENDER.md §3.5-§3.7)

    /// This document's background baker: the store, the ring, the queue and the serial loop.
    ///
    /// **Here rather than on `CanvasView.Coordinator`**, for the reason the playback clock was
    /// hoisted here in stage 1 and stated in the same words: a `UIViewRepresentable` coordinator is
    /// per-*view* and the bake is per-*document*, `FrameBaker` is `@MainActor` and already holds a
    /// `weak var manager` pointing back here, and the timeline's baked-frame indication needs to
    /// reach it from somewhere that is not the canvas.
    ///
    /// **Lazy, and that is load-bearing rather than a micro-optimisation.** `FrameBakeStore.init`
    /// creates its root directory, so a baker built eagerly would put a `bakes/<uuid>/` folder in
    /// the real Caches directory for every `CanvasManager` that has ever existed — including the
    /// hundreds a logic-test run makes. Nothing touches this until a canvas view reconciles
    /// (`syncFrameBake`), which is exactly when a document is on screen.
    @MainActor private(set) lazy var frameBaker: FrameBaker = makeFrameBaker()

    /// A lightweight lease, activated on first video access. Frozen recipes retain the lease so a
    /// closed document cannot restart decoding; other open documents keep their shared residency.
    private(set) var videoFrames = VideoFrameSource.shared.makeClient()

    /// The decoded ring's floor, in bytes: 96 MiB, which is four half-size frames at 5000² and eleven
    /// full ones at the owner's 2048×1024.
    static let minimumFrameRingByteBudget = 96 * 1024 * 1024

    /// **The decoded ring's budget: a flat share of the one budget, whatever the canvas** — a sixth
    /// (148 MiB on the iPad 9's 888, six half-size frames at 5000²; the two full frames the old rule
    /// held there were 190, and the playcheck's undo peak has 31 MiB of room), and no more than that and no less than the floor above.
    ///
    /// It used to be a function of the frame's size with a cliff: two full frames or none, and none
    /// from ~4900², where playback decoded on the display thread. Bake files now hold a half-size
    /// level, and a canvas at fit zoom reads that — 25 MiB at 5000², so the share holds eight frames
    /// where it held two — and a frame bigger than the share is still read for the screen (the
    /// baker keeps the one answer outside the ring), so no size switches the ring off. What the
    /// canvas is zoomed to decides which level it holds (`FrameBaker.displayLevel`); SCHEDULER_DESIGN.md
    /// §3's manager replaces this share when it lands.
    static func frameRingByteBudget(sharedBudgetBytes: Int = MemoryBudget.deviceTotalBytes) -> Int {
        max(minimumFrameRingByteBudget, sharedBudgetBytes / 6)
    }

    @MainActor
    private func makeFrameBaker() -> FrameBaker {
        let baker = FrameBaker(manager: self,
                               store: FrameBakeStore(root: FrameBakeStore.defaultRoot(projectID: projectID,
                                                                                      renderResolution: renderResolution)),
                               ring: DecodedFrameRing(byteBudget: Self.frameRingByteBudget(),
                                                      nextUse: .unlikely, charged: false))
        // The first baker of a session may adopt the frames kept for the package the document was
        // opened from; taken whether or not it does, so no later baker can.
        if let token = packageBakeToken {
            packageBakeToken = nil
            if keepsBakedFrames, let root = keptBakeRoot { baker.adopt(root: root, token: token) }
        }
        isFrameBakerMade = true
        return baker
    }

    /// Where this scene's kept frames live (`KeptBakes`): inside the package it was opened from.
    private var keptBakeRoot: URL? {
        projectURL.map { KeptBakes.root(package: $0, renderResolution: renderResolution) }
    }

    private var isFrameBakerMade = false

    /// The baker if one exists — asking never makes it.
    @MainActor var madeFrameBaker: FrameBaker? { isFrameBakerMade ? frameBaker : nil }

    /// **What a save keeps of the bake**, taken with the scene frozen: the frames the baker holds clean
    /// and the files that depict them, where to put them and how many bytes they may take — nil when
    /// the artist has not asked for kept frames or no baker has run. Reads, never creates, the baker.
    @MainActor
    func keptBakeSnapshot() -> KeptBakeSnapshot? {
        guard keepsBakedFrames, isFrameBakerMade, !frameBaker.isClosed else { return nil }
        guard let package = projectURL, let capacity = BakeDiskLimit.capacity(at: package, held: 0) else { return nil }
        return KeptBakeSnapshot(frames: frameBaker.cleanFramesOnDisk(), playhead: currentFrame,
                                renderResolution: renderResolution, limit: BakeDiskLimit.bytes(capacity: capacity))
    }

    /// **`FrameBaker.close()`'s real caller.** `ContentView.returnToGallery` calls this on the way
    /// back to the gallery: the canvas is off screen, but `ContentView` keeps this `CanvasManager` in
    /// `@State` rather than discarding it, so `frameBaker` would otherwise sit idle holding its
    /// bookkeeping and its decoded-frame ring — up to `Self.frameRingByteBudget` bytes — for a
    /// document nobody is looking at. `close()` cancels live landings and drops both, leaving the
    /// on-disk store available for a new canvas owner.
    ///
    /// **Unguarded on purpose.** `frameBaker` is lazy so a manager whose canvas was never shown never
    /// pays for a `FrameBakeStore` (and the cache directory its `init` creates) — see the doc comment
    /// on `frameBaker` itself. That guard would be needed here too if this could run before the
    /// canvas ever appeared, but it cannot: `returnToGallery` is reachable only from `DrawingView`,
    /// and showing that view is what makes `syncFrameBake` — and so `frameBaker` — run at least once.
    @MainActor
    func closeFrameBaker() {
        canvasPreparations?.cancel()
        canvasUpdatePhase = .idle
        thumbnailBackfillTask?.cancel()
        thumbnailBackfillTask = nil
        frameBaker.close()
        videoFrames.close()
        // The document is leaving the screen, and its stream clients must not go on reconnecting
        // to a laptop for a canvas nobody is looking at.
        streamCoordinator.stopAll()
    }

    /// **The live screen streams' coordinator** — STREAM.md §5.3, one per document. Lazy for
    /// `frameBaker`'s reason: a manager whose canvas is never shown never registers for the
    /// background notifications it observes.
    @MainActor private(set) lazy var streamCoordinator = ScreenStreamCoordinator(manager: self)

    /// Where the playhead was the last time `syncFrameBake` ran, so a scrub can be given a direction.
    private var lastBakePlayhead = 0

    /// **The cadence.** Called once per canvas reconciliation pass — see
    /// `CanvasView.Coordinator.reconcileLayers`, which is the only caller.
    ///
    /// ## Why that is the right rate, and why there is no hook instead
    ///
    /// §3.6 established there is no push funnel in this model that knows a frame, so dirty marking
    /// is a sweep (`FrameBaker.syncDirty`). A sweep needs a clock, and the one this picks is **the
    /// same clock the live canvas has always redrawn on**: a SwiftUI pass that reaches
    /// `reconcileLayers`. That makes its sufficiency an identity rather than a hope — the set of
    /// events that publish is precisely the set that used to move `SandwichKey` and rebuild the
    /// composite, so a bake started here is started at the exact moment the old rebuild was. A
    /// mutation that reaches no pass would not have redrawn the canvas either.
    ///
    /// It is also cheap enough to sit there. `syncDirty` is O(layers + cels) of integer and pointer
    /// comparison beside a `renderTree` derivation and a whole-tree `==` that `reconcileLayers` is
    /// already paying for on the same line.
    ///
    /// **`suspended` is the one thing the sweep cannot work out for itself** — see
    /// `FrameBaker.isSuspended`. A dab publishes nothing, so mid-stroke passes are rare rather than
    /// absent (the cel spawn on the first stroke of a frame is one), and each would otherwise start
    /// a composite of a picture the artist is halfway through replacing.
    ///
    /// **A live transform edit suspends it too, and that one is the model's to know** (TODO (125)).
    /// Every tick of a keyed pose's drag dirties every frame the pose spans, so without the hold the
    /// baker started a whole-frame composite whenever the last one landed — MEASURED at five inside a
    /// two-second graph-node drag (PERFORMANCE.md §24), every one of a picture the next tick replaced,
    /// and all of it CPU taken from the drag. The owner's *"pause the background renderer until the
    /// user raises their pen off the move tool"*: held while `liveTransformEdit` is set, and the pass
    /// that clears it is the one that kicks the bake of the result.
    @MainActor
    func syncFrameBake(suspended: Bool) {
        if videoFrames.isClosed { videoFrames = VideoFrameSource.shared.makeClient() }
        // Re-rooted rather than reset when the store's directory moves — a different document, or
        // the artist moving the Render Resolution knob, which `defaultRoot` puts in the path. The
        // read of `frameBaker` on this line is what instantiates it, against the *current* values,
        // so the first call through here never rebuilds.
        let wanted = FrameBakeStore.defaultRoot(projectID: projectID, renderResolution: renderResolution)
        if frameBaker.isClosed || frameBaker.store.root != wanted {
            frameBaker.close()
            frameBaker = makeFrameBaker()
        }

        let baker = frameBaker
        let playheadMoved = currentFrame != lastBakePlayhead
        // §3.6's band 2. Equal leaves it alone: a pass that did not move the playhead says nothing
        // about which way the artist is going.
        if currentFrame > lastBakePlayhead {
            baker.playbackDirection = .forward
        } else if currentFrame < lastBakePlayhead {
            baker.playbackDirection = .backward
        }
        lastBakePlayhead = currentFrame

        // The decoded frames are the next ones on screen only while playing (`DecodedFrameRing.nextUse`).
        let ringNextUse: MemoryBudget.NextUse = isPlaying ? .soon(rank: 0) : .unlikely
        if baker.ring.nextUse != ringNextUse { baker.ring.nextUse = ringNextUse }

        baker.isSuspended = suspended || liveTransformEdit != nil
        // `noteDocumentChanged` rather than `syncDirty()` + `kick()`: they are the same two lines,
        // and two spellings of one path is what §2.15 calls a peculiarity — the one the tests use
        // has to be the one the app takes, or the suite pins a path nothing runs.
        baker.noteDocumentChanged()
        // The frame left behind keeps no canvas-sized picture nobody will draw (TODO (18)).
        if playheadMoved { baker.letGoOfPicturesNobodyWants() }
    }

    // MARK: - Drawing updates

    // Live strokes are stamped directly into the `RasterLayerTexture` instance already referenced by
    // `Cel.raster` (a shared class, not a value type), so there's no separate "push the finished
    // drawing back into the model" step mid-stroke — `strokeEnded` below is the only hook the
    // drawing surface needs, to trigger a thumbnail regen and force the `@Published layers` diff
    // that in-place texture mutation alone wouldn't otherwise produce.

    /// Called once per completed stroke. Any pending shape/fill was already baked at stroke *start*
    /// (`beginCanvasEdit`), so there's nothing transient left to settle, only the thumbnail to
    /// refresh. Goes through the debounce rather than rasterizing on the spot: regenerating a
    /// 2048x2048 cel's thumbnail costs ~4.3 ms against a ~14 ms stroke, so a burst of quick strokes
    /// pays it once 400 ms after the user stops instead of once per stroke.
    ///
    /// Safe to defer because nothing reads `Cel.thumbnail`/`Layer.thumbnail` except the timeline and
    /// layer-panel views. In particular **saving does not** — `ProjectStore.Snapshot` renders its
    /// own gallery thumbnail and stores each cel's pixels directly, so a pending regen can't put a
    /// stale image on disk. (`flushPendingThumbnailRegens()` exists for callers needing sync
    /// freshness.)
    ///
    /// **The publish is the other half of the contract and it is not about the thumbnail.** The
    /// paragraph above this function has always said this hook exists *"to trigger a thumbnail regen
    /// **and force the `@Published layers` diff** that in-place texture mutation alone wouldn't
    /// otherwise produce"* — and until PERFORMANCE.md §18.6 the diff came for free, because the
    /// debounced install wrote `Cel.thumbnail` through `@Published layers` 400 ms later. §18.6 moved
    /// the tile into a `ThumbnailTile` reference cell so that install publishes nothing, which left
    /// a brush lift raising **no SwiftUI pass at all** on every stroke after the first on a cel
    /// (the first spawns a cel, which publishes; `refreshUndoRedoState` publishes only when `canUndo`
    /// *moves*, so it is silent as soon as anything undoable has happened).
    ///
    /// A pass is not cosmetic here — it is the clock. `CanvasView.reconcileLayers` is the only caller
    /// of `syncFrameBake`, which un-suspends `FrameBaker` and calls `noteDocumentChanged()`
    /// (RENDER.md §3.6), and it is the only caller of `updateSandwich`, `updateOnionSkin` and
    /// `updateInterpolationPreviews`. With no pass the frame the stroke landed on is never marked
    /// dirty, never baked, and `updateSandwich`'s trap 2 holds the mid-stroke pair forever; the
    /// Behind onion ghost is never re-cut against the ink that was just drawn.
    ///
    /// So the send is explicit, at the lift, rather than a side effect of a *derived* picture landing
    /// later — which is what `celContentChangedOutsideStroke` (this function's outside-a-stroke twin,
    /// same two lines) has always done, and what `importedImageElement`, the video insert and
    /// `PlaybackProbe.commitStroke` each spell out beside their own `scheduleThumbnailRegen`.
    /// **It costs no pass that `origin/main` did not already pay**: main raised exactly one per brush
    /// stroke, at +400 ms, and this is the same one moved to the moment it is about.
    func strokeEnded(layerIndex: Int, celIndex: Int) {
        scheduleThumbnailRegen(layerIndex: layerIndex, celIndex: celIndex)
        objectWillChange.send()

        // TODO (73)'s picker history: "the last N colours actually used to paint" — every
        // `paintsOnCanvas` tool reaches this method on a lift, but the eraser is one of them and
        // paints nothing with `brushColor` (`.destinationOut`/a punch, not ink), so it is excluded
        // here rather than left to flood the list with whatever colour happened to be selected.
        if selectedTool != .eraser && selectedTool != .liquify {
            colorPanel.recordPainted(brushColor)
        }
    }

    func scheduleThumbnailRegen(layerIndex: Int, celIndex: Int) {
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].cels.indices.contains(celIndex) else { return }
        scheduleThumbnailRegen(layerID: layers[layerIndex].id,
                               celID: layers[layerIndex].cels[celIndex].id)
    }

    /// The ID-based entry point every scheduled regen funnels through — for undo/redo closures,
    /// which can fire long after other structural edits have shifted indices.
    func scheduleThumbnailRegen(layerID: UUID, celID: UUID) {
        pendingThumbnailRegens.insert(CelLocation(layerID: layerID, celID: celID))
        thumbnailRegenSubject.send(())
    }

    /// Renders every queued thumbnail immediately and empties the queue — **synchronously, on the
    /// main actor**, which is the whole of its contract.
    ///
    /// **No longer what the debounced sink calls.** The sink goes through
    /// `flushPendingThumbnailRegensDeferred()` (`CanvasManager+Document.swift`), which resolves here
    /// and renders on a queue — PERFORMANCE.md §18. This spelling stays for the callers the doc
    /// comment was always about: anything needing `Cel.thumbnail` guaranteed current *right now*
    /// rather than one render from now, which is every bench that measures the flush and nothing on
    /// the artist's path.
    func flushPendingThumbnailRegens() {
        PlaybackTrace.span(.thumbnailFlush) { flushPendingThumbnailRegensNow() }
    }

    /// Empties the pending queue and hands back what was in it. **The single drain point**, so the
    /// synchronous flush above and the deferred one cannot disagree about what "pending" means or
    /// leave an entry behind for the other to find.
    func takePendingThumbnailRegens() -> Set<CelLocation> {
        defer { pendingThumbnailRegens.removeAll() }
        return pendingThumbnailRegens
    }

    private func flushPendingThumbnailRegensNow() {
        let pending = takePendingThumbnailRegens()
        guard !pending.isEmpty else { return }
        for location in pending {
            guard let layerIndex = layers.firstIndex(where: { $0.id == location.layerID }),
                  let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.id == location.celID }) else { continue }
            regenerateThumbnail(layerIndex: layerIndex, celIndex: celIndex)
        }
    }

    /// Deliberately *not* debounced: this is a whole-project fan-out over every cel (project load,
    /// canvas resize) and every thumbnail genuinely has to be rendered. Queueing would only defer
    /// the same work by 400 ms while leaving the timeline blank. Any queued regen is redundant once
    /// this has run, so the queue is cleared.
    func regenerateAllThumbnails() {
        pendingThumbnailRegens.removeAll()
        for layerIndex in layers.indices {
            for celIndex in layers[layerIndex].cels.indices {
                regenerateThumbnail(layerIndex: layerIndex, celIndex: celIndex)
            }
        }
    }

    /// How many thumbnail re-renders have actually run (reached the renderer, not bailed on a stale
    /// index). Instrumentation for `PerfBaselineTests` — thumbnail regeneration rasterizes the whole
    /// cel, a real cost. Never read by the app itself; not `@Published` so reading it can't drive a
    /// view update.
    private(set) var thumbnailRegenerationCount = 0

    /// Records renders performed by the deferred backfill, which happen off the main actor and so
    /// cannot bump the counter where they run.
    ///
    /// Kept on the *same* counter deliberately. It means "cel rasterizes charged to thumbnails", and
    /// a second counter would make the blocking and deferred opens incomparable — which is exactly
    /// the comparison item 9(c) exists to make.
    func recordThumbnailRenders(_ count: Int) { thumbnailRegenerationCount += count }

    /// The deferred thumbnail pass started by `ProjectStore.loadInBackground`, if one is running —
    /// see `startThumbnailBackfill` (PERFORMANCE.md item 9(c)). Held so a second load can cancel the
    /// first's, and so a test can await it rather than sleep. Not `@Published`: nothing draws from it.
    var thumbnailBackfillTask: Task<Void, Never>?

    /// The timeline/layer-panel thumbnail box. Named because two renderers now fit into it — the
    /// synchronous regen below and the deferred backfill in `CanvasManager+Document.swift` — and a
    /// second literal is how they would start disagreeing about what a thumbnail is.
    static let celThumbnailSize = CGSize(width: 120, height: 120)

    /// The box a cel is flattened into on the way to `celThumbnailSize`.
    ///
    /// **A thumbnail must never mint a native-size entry in `PixelOps.rasterizeCache`.**
    /// `RasterizeKey` carries width and height, so a flatten at canvas size is a *different* entry
    /// from the one the sandwich holds for the same cel at its clamped render size. Both are
    /// canvas-sized — 64 MiB apiece at 4096², where six layers of sandwich already need 201 MiB
    /// against a 192 MiB budget — so the two sets evicted each other and every rebuild ran cold. At
    /// 2048×1024 the same pair is 48 MiB and nothing showed, which is why this was a large-canvas
    /// symptom.
    ///
    /// Four times the tile on the long side is more resolution than a 120 pt tile can show, and it
    /// bounds the entry at ~0.9 MiB whatever the canvas is. The downsample in `ThumbnailRenderer`
    /// still runs from the true `canvasSize`, so the tile's own dimensions are unchanged.
    static let celThumbnailRasterBound = CGSize(width: 480, height: 480)

    /// One cel's thumbnail pixels. **Pure, and reachable from any thread**: it reads the cel it is
    /// handed and nothing else, which is what lets the deferred backfill render off the main actor
    /// through the *same* code the synchronous path uses. Every tier it touches serialises on its own
    /// lock — see `PixelOps.parallelMap`, which makes the same argument at length.
    ///
    /// **`derived` is the `ContentProvider` seam** (VECTOR_INTERPOLATION item 18) — resolved by the
    /// caller, since this must stay pure. It is also in the *gate*: a `.generate` in-between has
    /// neither `bakedImage` nor `vector`, so without this clause it took the raster branch below and
    /// rendered a blank timeline thumbnail for a frame the canvas was showing ink on.
    static func celThumbnailImage(for cel: Cel, canvasSize: CGSize,
                                  derived: DerivedCelContent? = nil) -> UIImage? {
        if derived != nil || cel.bakedImage != nil || cel.vector != nil {
            // PixelOps.rasterize folds bakedImage/raster/vector into one image already —
            // into `celThumbnailRasterBound` rather than the whole canvas, which is what keeps its
            // memo entry out of the compositor's way (see the constant).
            let size = RenderRequest.renderSize(fitting: canvasSize, within: celThumbnailRasterBound)
            let flattened = PlaybackTrace.span(.thumbnailFlatten) {
                PixelOps.rasterize(cel: cel, canvasSize: size, derived: derived,
                                   fittingDerivedFrom: canvasSize)
            }
            guard let flattened else { return nil }
            return PlaybackTrace.span(.thumbnailDownsample) {
                ThumbnailRenderer.render(flattened, canvasSize: canvasSize,
                                         thumbnailSize: celThumbnailSize)
            }
        }
        return ThumbnailRenderer.render(cel.raster, canvasSize: canvasSize, thumbnailSize: celThumbnailSize)
    }

    func regenerateThumbnail(layerIndex: Int, celIndex: Int) {
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].cels.indices.contains(celIndex),
              let canvasSize else { return }
        thumbnailRegenerationCount += 1
        let cel = layers[layerIndex].cels[celIndex]
        // A cel's thumbnail is the picture at the frame that cel *starts* on. That is the only
        // honest answer for a held cel — one tile stands for the whole block — and it is the frame
        // `CelBlockView` draws the tile against.
        //
        // **The render and the install are two rows of a `PlaybackTrace` report, not one.**
        // §11.11c bounded the render (a 480² tile whatever the canvas is) and the flush stayed
        // expensive anyway; the install writes `@Published layers`, and `Layer`/`Cel` are structs,
        // so what it costs is a function of how many cels the document has rather than of how many
        // pixels the canvas does. Two different levers, so two rows.
        let image = PlaybackTrace.span(.thumbnailRender) {
            Self.celThumbnailImage(for: cel, canvasSize: canvasSize,
                                   derived: derivedCelContent(for: cel, atFrame: cel.startFrame))
        }
        guard let image else { return }
        PlaybackTrace.span(.thumbnailInstall, value: layers[layerIndex].cels.count) {
            installThumbnail(image, layerIndex: layerIndex, celIndex: celIndex)
        }
    }

    /// Puts a rendered thumbnail on its cel. The single writer, so the deferred backfill cannot
    /// install one differently from the synchronous path.
    ///
    /// **The write below reaches `ThumbnailTile`, not `@Published layers`** — PERFORMANCE.md §18.6,
    /// and `Cel.thumbnail` carries the argument. `layers` is *read* on the way to the cell, so no
    /// publisher fires and no SwiftUI pass is raised; what tells the views instead is the
    /// `thumbnailInstalled` send on the last line, which they answer with a repaint of the one block
    /// that changed rather than with a rebuild of the editor.
    ///
    /// **There used to be a second write here, mirroring the image onto the layer itself when the
    /// cel installing was the one at the playhead** — TODO (78). That was a second opinion nothing
    /// kept in step: `currentFrame` moving on its own never re-ran this function, so a scrub onto a
    /// cel that was rendered while a *different* frame was showing (a hold's boundary, an in-between,
    /// a load-time backfill landing off-screen) left the layer's own copy showing whichever cel was
    /// live last time this function's condition happened to be true. `LayerRowModel` now reads the
    /// displayed cel's own `Cel.thumbnail` fresh on every rebuild instead, which cannot go stale this
    /// way because there is nothing left to keep in step.
    func installThumbnail(_ image: UIImage, layerIndex: Int, celIndex: Int) {
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].cels.indices.contains(celIndex) else { return }
        layers[layerIndex].cels[celIndex].thumbnail = image
        thumbnailInstalled.send(CelLocation(layerID: layers[layerIndex].id,
                                            celID: layers[layerIndex].cels[celIndex].id))
    }

    /// Drops the tile a cel is carrying, and says so.
    ///
    /// **The counterpart to `installThumbnail`, and it exists because the send does.** Two document
    /// operations blank every cel's tile rather than re-rendering it — a canvas resize and a mirror
    /// — and left to a bare `thumbnail = nil` they would now blank the storage and leave the old
    /// picture on the timeline, because a tile write publishes nothing and the tile is no longer in
    /// `TimelineLayoutKey`. Both of those operations change the *geometry* the tile is a picture of,
    /// so the stale block would be wrong rather than merely late.
    func clearThumbnail(layerIndex: Int, celIndex: Int) {
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].cels.indices.contains(celIndex) else { return }
        layers[layerIndex].cels[celIndex].thumbnail = nil
        thumbnailInstalled.send(CelLocation(layerID: layers[layerIndex].id,
                                            celID: layers[layerIndex].cels[celIndex].id))
    }

    // MARK: - Fill state (the operations live in CanvasManager+Fill.swift)
    //
    // Stays here rather than moving with the code that drives it: extensions can't declare stored
    // properties, and none can be `private` since CanvasManager+Fill.swift reads/writes all of them.

    /// Slider ranges for the two fill settings, mirrored from `FillSettingsPanel`. The interactive
    /// drag clamps to these and maps a full sweep onto a fixed amount of finger travel.
    static let fillGapRange: ClosedRange<CGFloat> = 0...40
    static let fillThresholdRange: ClosedRange<CGFloat> = 0...1
    static let fillExpandRange: ClosedRange<CGFloat> = 0...6
    static let fillMendReachRange: ClosedRange<CGFloat> = 1...40

    /// The layer edit currently preparing its bounded mend windows. Observed only at start/end so
    /// reopening the menu shows progress and cannot launch a second retained edit plan.
    @Published var fillMendingLayerID: UUID?

    /// **The fill lane**: every fill computation for the active gesture is an R1 job of this group
    /// (`fillWork`), so they run one at a time in the order they were asked, and the GPU session and
    /// the window below are only ever touched by one at once.
    let fillGroup = UUID()
    let fillLock = NSLock()

    /// **The live gesture's renders, on the fill lane** — TODO (179): one job in flight, the newest
    /// request minted when it lands, and each result shown before the next is minted, so a drag across
    /// a fill slider renders as fast as the GPU can and no faster, and the main thread holds at most one
    /// landing. Made by `beginFillGeneration` and let go by `endFillGeneration`.
    ///
    /// **One per gesture, not one for the manager, because of the commit.** A gesture's first render
    /// has to be on the fill lane the moment the gesture begins — its landing is what bakes the fill
    /// for a tap queued behind it (`landQueuedFills`), and a request standing behind the last gesture's
    /// job, not yet minted, is not on it. A new instance is idle, so its first request is minted and
    /// enqueued at once, behind whatever the last gesture left on the queue (`LatestWins`' clause 3).
    ///
    /// Reached through `MainActor.assumeIsolated`: `LatestWins` is main-actor, and `CanvasManager` is
    /// main-thread by convention rather than isolated — the test target compiles it without the app's
    /// default isolation — so the calls state the thread they are on rather than hop to it.
    var fillRenders: LatestWins?
    /// The settings the live gesture's last render was minted for. A request at the same settings
    /// mints nothing, so a touch-move that moves no quantized value costs no render. Main thread only.
    var fillMintedKey: FillKey?

    /// **Which gesture the fill lane is working for.** Bumped by every `begin*Fill`, and again by
    /// `commitInteractiveFill`/`cancelInteractiveFill` when the gesture retires. Written on the main
    /// thread under `fillLock`, read on the fill lane under it, read freely on main (the only writer).
    ///
    /// It exists because a *second* fill is the case the old invariant did not cover — the owner's
    /// *"using the fill tool more than once breaks it sometimes"*. A render whose gesture has been
    /// replaced must not run and must not store its result for the commit; `renderFill` checks this
    /// at both points, on the queue. On the main thread the same retirement is the gesture's
    /// `fillRenders` being cancelled, which drops its landing. See `CanvasManager+Fill.swift`'s
    /// `beginFillGeneration` / `FillGestureContext`.
    var fillGeneration: UInt64 = 0

    /// The live gesture's latest render, stored by `renderFill` on the fill lane under `fillLock`
    /// *before* the hop to main that installs it — so `commitInteractiveFill` can bake a fill whose
    /// pixels exist but have not reached the main thread yet. See `FillRenderResult`.
    var fillRenderedRegion: FillRenderResult?
    /// The gesture the fill lane last finished a render for, empty or not — what tells "the first
    /// picture exists, and may be empty" from "nothing has rendered yet" (`fillHasProduced`). Under
    /// `fillLock`, with `fillRenderedRegion`.
    var fillAnsweredGeneration: UInt64?

    /// Gesture context. `fillSession`/`fillWindow`/`fillGestureReferences`/`fillSeedColor`/
    /// `fillGestureLoopPath` are only touched on the fill lane; everything below is main-thread only.
    /// **Nothing here is read from the fill lane** — a worker gets what it needs as an immutable
    /// `FillGestureContext` snapshot instead, because the old arrangement ("set on the main thread
    /// before any fill-lane work runs, then only read after") is false the moment a second gesture
    /// starts while the first is still on the GPU.
    var fillSession: MetalFillSession?
    /// The window `fillSession` was built for — TODO (86). A bucket's grows on the fill lane as the
    /// paint reaches its rim (`renderFill`), and the session is rebuilt with it; the two are
    /// written together and only there.
    var fillWindow: FillWindow?
    /// The reference layers the live gesture floods against, held for the gesture so a grown window
    /// can composite them again. The same list every render of the gesture reads — the artwork
    /// cannot change while a fill is adjustable, since every edit runs `beginCanvasEdit` first.
    var fillGestureReferences: [(layer: Layer, cel: Cel)] = []
    /// The cel the live gesture lands on, in the shape `fillGestureReferences` has so the same
    /// composite reads it — what a mend grows toward (TODO (113)). The fill lane only, held for the
    /// gesture for the same reason the references are: a grown window composites it again.
    var fillGestureNeighbours: [(layer: Layer, cel: Cel)] = []

    /// The loop the live lasso gesture drew, in canvas coordinates — kept so an empty result can
    /// redraw the artist's own fence (LASSO_FILL.md §7.4). Nil for a bucket fill.
    ///
    /// **Written beside `fillSession`, on the fill lane, and that pairing is the point**: the path and
    /// the session are two halves of one gesture, and the queue is serial, so a second loop drawn
    /// while the first is still rendering cannot pair one gesture's fence with the other's result.
    /// Setting it on the main thread would allow exactly that.
    var fillGestureLoopPath: CGPath?
    var fillSeedColor: SIMD4<Float> = .zero
    /// True while an interactive fill exists — either a finger is dragging it, or it's in the
    /// post-lift *adjustable* state (session still alive, preview shown, not yet baked). Cleared
    /// only on commit or cancel. Main-thread only.
    var fillGestureActive = false
    /// True only while a finger is actively pressing/dragging the fill; false in the adjustable state.
    var fillFingerDown = false         // main-thread only
    /// Whether the live fill came from a drawn loop rather than a tap.
    ///
    /// **No longer just the undo label.** It also clamps Edge Overlap to 0 (`currentFillKey`), and
    /// downstream of it the session runs an entirely different algorithm — ring seed, loop-confined
    /// flood, invert, empty check (see `beginInteractiveLassoFill` and LASSO_FILL.md §6).
    var fillGestureIsLasso = false     // main-thread only
    /// Whether the artist has already been told this lasso gesture encloses nothing. Latches the §7
    /// signal to once per empty *streak*, so dragging a slider through a run of empty results does
    /// not flicker the banner; cleared as soon as a fill lands, or when a new gesture starts.
    ///
    /// **fill-lane-owned, not main-thread**, and that is load-bearing rather than incidental: the
    /// §7.2 collar tint is built from the session's buffers on that queue, so the decision *whether
    /// to build it* has to be taken there too. Latching on main would mean rendering a canvas-sized
    /// tint on every empty render just so the main thread could throw all but the first away — a
    /// full-canvas allocation per slider tick, for a picture nobody sees. One latch rather than two
    /// because two would drift, and the drift would show as a banner without its tint.
    var lassoFillReportedEmpty = false  // the fill lane only
    /// True when a fill exists and the finger is NOT pressing (adjustable state). The coordinator checks
    /// this in the fill-press handler so that a two-finger pan's first touch doesn't commit the fill.
    var isFillInAdjustableState: Bool { fillGestureActive && !fillFingerDown }
    var fillGestureSeed: (x: Int, y: Int) = (0, 0)
    var fillGestureColor: SIMD4<Float> = .zero   // premultiplied 0..1
    var fillGestureFillColor: CodableColor = .init(red: 0, green: 0, blue: 0, alpha: 1)
    // IDs, not indices: the fill can stay adjustable across other edits, so the layer/cel it
    // targets must be re-resolved by identity rather than trusting a captured index to still
    // point at the same one (see `registerUndoableCelChange` for the same principle).
    var fillGestureLayerID: UUID?
    var fillGestureCelID: UUID?
    /// **Fill taps waiting for the fill before them to land** (owner ruling, Nov 26): a tap made while
    /// the live fill has not produced its first picture yet is queued, in order, and begins the moment
    /// that fill is baked — never dropped, and the main thread never waits for it. Main thread only.
    var queuedFills: [QueuedFill] = []
    /// The live fill is to be baked the moment its first picture lands: an edit asked for it before
    /// there was anything to bake (`prepareInteractiveFill`), or a tap is queued behind it. Main thread.
    var fillCommitsOnLanding = false
    /// Fill taps ever queued behind a fill still drawing — monotonic, a test's view of the queue.
    var fillsQueued = 0
    /// **How long every fill render waits before it runs** — zero on every ordinary launch, set only
    /// by `UITestSeeds.applyFillDelayIfRequested` (`-uiTestSlowFillMillis`, simulator only).
    nonisolated(unsafe) static var fillRenderDelay: TimeInterval = 0

    /// Records the artist's own answer for whether a layer bounds the fill (§6.6) — written by the
    /// row's drop button, which is the only control that sets it.
    ///
    /// **Writes the override even when the effective value doesn't move.** Setting a visible layer to
    /// "yes" looks like a no-op today and is the difference between it staying a reference when it is
    /// hidden later and silently dropping out; the guard is on the *decision*, not on the value the
    /// decision currently produces.
    func setFillReference(layerIndex: Int, isReference: Bool) {
        guard layers.indices.contains(layerIndex) else { return }
        guard layers[layerIndex].fillReferenceOverride != isReference else { return }
        withStructureUndo(label: .fillReference) {
            layers[layerIndex].fillReferenceOverride = isReference
        }
    }

    /// Flips a layer's visibility. A layer nobody has decided about follows visibility as its fill
    /// boundary too — that fall-out is `Layer.isFillReference`'s own default (§6.6) rather than a
    /// write from here, which is what keeps it from overwriting a choice the artist did make.
    /// When a view preset is active, the change is saved into that preset automatically.
    func toggleLayerVisibility(layerIndex: Int) {
        guard layers.indices.contains(layerIndex) else { return }
        withStructureUndo(label: .toggleVisibility) {
            layers[layerIndex].isVisible.toggle()
            saveVisibilityToActiveView()
        }
    }

    /// Toggles a folder's own visibility. The flag **gates** the group's subtree rather than being
    /// copied into it (§4.1): everything inside is hidden while the folder is, and comes back exactly
    /// as it was when the folder does.
    ///
    /// It wrote through to every descendant until phase 4, which made hide-then-show destructive —
    /// re-showing a group clobbered whichever layers inside it the artist had hidden individually.
    /// The gate lives in three places now, one per consumer: `Compositor` walks the tree,
    /// `isLayerEffectivelyVisible` answers for the live canvas, and `ProjectStore.load` migrates the
    /// projects saved under the old rule.
    ///
    /// When a view preset is active the change is saved into it — the folder's own flag only, since
    /// there are no longer child changes to record.
    func toggleFolderVisibility(_ folderID: UUID) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }) else { return }
        withStructureUndo(label: .toggleVisibility) {
            folders[idx].isVisible.toggle()
            saveVisibilityToActiveView()
        }
    }

    /// Sets a group's opacity, applied once to its finished composite (§4.1).
    ///
    /// Records no undo step of its own **because its caller already brackets the drag**: the slider
    /// wraps a gesture in `beginStructureGesture`/`commitStructureGesture` (`LayerStackListView`),
    /// and `captureStructure` snapshots `folders`, so one drag is one "Opacity" step. Taking a step
    /// per set would nest inside that bracket and be swallowed anyway — see `withStructureUndo`'s
    /// depth guard — which is why this is a bare write rather than an oversight.
    /// **Since TODO (21) this is the *base* write, and the folder slider no longer takes it.** That
    /// slider routes through `applyTargetChannelEdit(_:channel:newValue:atFrame:)`, which applies
    /// the keyframe rule and reaches this write only on its `.storedValue` arms. What is left here
    /// is the direct set — "put the number on the folder, no keyframe rule" — which is what a
    /// fixture and a non-slider caller want.
    func setFolderOpacity(_ folderID: UUID, to opacity: Double) {
        setStoredValue(of: .folder(id: folderID), channel: .opacity, to: opacity)
    }

    /// Flips a group between isolated and pass-through (§4.2). Wrapped here rather than by a caller,
    /// unlike the opacity slider above: it is a single press with no drag to bracket.
    func setFolderIsolated(_ folderID: UUID, isIsolated: Bool) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }), folders[idx].isIsolated != isIsolated else { return }
        withStructureUndo(label: isIsolated ? .isolateGroup : .passThrough) {
            folders[idx].isIsolated = isIsolated
        }
    }

    /// Sets a layer's blend mode (§7). Undoable as one step, like every other discrete pick.
    /// **On a layer that grades, picking a blend clears the grade** — `setMixBlendMode`'s rule, arriving
    /// here because the owner asked for the same collapse the node picker already had: "Move all the
    /// things in mode into blend mode for value." One menu now answers *what is this layer*, and the two
    /// answers it offers are mutually exclusive, so the setter that writes one has to clear the other.
    /// A vector layer's grade (TODO (92)) is cleared the same way and for the same reason: the render
    /// pins a grading leaf to `.normal`, so a mode beside a grade is a tick the canvas never shows.
    ///
    /// Without this, the merged menu could leave both set: `RenderTree`'s leaf derivation pins an
    /// effect-carrying leaf to `.normal` whatever the layer stores, so the artist would pick Multiply,
    /// see the checkmark move, and watch nothing change on the canvas. That is the state the row is
    /// meant to make unreachable rather than the state it explains afterwards.
    ///
    /// Clearing the grade takes its keyframe tracks with it (`Layer.effectTracks`), so this is three
    /// writes and one undo step, with the rename inside it — `setLayerEffect` argues all of them, and
    /// a layer still named "Gaussian Blur" after the blur was cleared is the same lie told backwards.
    /// Ordinary layers are untouched: they have no grade for a blend to conflict with.
    ///
    /// **Refused on a transform layer**, `setLayerEffect`'s rule for the wrong kind: the render pins
    /// a pixel-less leaf to `.normal` (`RenderTree.renderNodes`), so a mode written here would be a
    /// value nothing reads with a tick beside it. The panel offers no blend row on that kind, so this
    /// is a guard for a direct caller rather than a refusal an artist can meet. It used to clear the
    /// pose as well as the grade, as the one route out of the value layer's transform mode; that
    /// mode is a kind now (TRANSFORM_LAYER.md §2 ruling 2) and there is no route to clear.
    func setLayerBlendMode(layerIndex: Int, to mode: BlendMode) {
        guard layers.indices.contains(layerIndex), layers[layerIndex].kind != .transform else { return }
        let clearsEffect = layers[layerIndex].layerEffect != nil
        guard layers[layerIndex].blendMode != mode || clearsEffect else { return }
        withStructureUndo(label: .blendMode) {
            layers[layerIndex].blendMode = mode
            if clearsEffect {
                layers[layerIndex].effect = nil
                // The grade is gone, so its channels go with it — `setLayerEffect`'s rule, reached by
                // the other door, through the one function that spells it. Nil addresses nothing.
                layers[layerIndex].effectTracks = Effect.tracksAddressed(by: nil,
                                                                         from: layers[layerIndex].effectTracks)
                layers[layerIndex].pendingBaselines =
                    Effect.channelEntriesAddressed(by: nil, from: layers[layerIndex].pendingBaselines)
                if layers[layerIndex].kind == .value, !layers[layerIndex].hasCustomName {
                    layers[layerIndex].name = defaultValueLayerName(effect: nil)
                }
            }
        }
    }

    /// Sets a group's blend mode — applied once to the group's assembled composite, never per child,
    /// which is the same rule its opacity follows and the reason both need an intermediate buffer.
    func setFolderBlendMode(_ folderID: UUID, to mode: BlendMode) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }), folders[idx].blendMode != mode else { return }
        withStructureUndo(label: .blendMode) {
            folders[idx].blendMode = mode
        }
    }

    /// Sets a node's operation to a **blend of two inputs** in `mode` (§4.3) — a different question
    /// from `setFolderBlendMode` above, which the same folder also answers: that one is how the node's
    /// finished composite blends into whatever contains it.
    ///
    /// Still narrow: it refuses anything that is not already a node, because an ordinary folder the
    /// artist made is not a node and must not acquire an op by being asked about one. What widened is
    /// *which* node — it used to require the node already be a `.mix`, which made the picker one-way
    /// the moment an effect node could exist, with no route back to a blend.
    ///
    /// **Picking a blend clears the grade**, which is the other half of `setNodeEffect`'s rule and the
    /// reason both live next to each other. A node cannot both fold two inputs and grade one: the op
    /// and the effect would be two unrelated answers to "what does this node do", with nothing to say
    /// which runs first. One undo step — the state where both are set never exists, not even
    /// transiently on the undo stack — and the cleared grade's keyframe tracks go in the same step,
    /// which is `setLayerBlendMode`'s line on the other grade home.
    func setMixBlendMode(_ folderID: UUID, to mode: BlendMode) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }), folders[idx].isCompositorNode,
              folders[idx].compositorOp != .mix(mode) || folders[idx].effect != nil else { return }
        guard admitMixTransition(folders[idx]) else { return }
        withStructureTransaction(label: .mixMode) {
            guard let idx = folders.firstIndex(where: { $0.id == folderID }),
                  folders[idx].isCompositorNode, admitMixTransition(folders[idx]) else { return false }
            folders[idx].compositorRole = .node(op: .mix(mode))
            folders[idx].effect = nil
            // …and the grade's channels with it, the folder half of `setLayerBlendMode`'s line.
            folders[idx].effectTracks = Effect.tracksAddressed(by: nil, from: folders[idx].effectTracks)
            folders[idx].pendingBaselines =
                Effect.channelEntriesAddressed(by: nil, from: folders[idx].pendingBaselines)
            // A node that was named for the grade it no longer has must stop claiming it — the same
            // rule `setLayerEffect` applies to a value layer, in the same undo step. See
            // `renameFolderToFollowItsRole`.
            renameFolderToFollowItsRole(idx)
            return true
        }
    }

    /// Shape changes admit the new maximum; editing the blend of an existing Mix adds no input.
    private func admitMixTransition(_ folder: LayerFolder) -> Bool {
        if case .mix(_)? = folder.compositorOp, folder.effect == nil { return true }
        var requested = folder
        requested.compositorRole = .node(op: .mix(.normal))
        requested.effect = nil
        guard let maximum = requested.maxInputCount,
              directChildCount(inContainer: folder.id) > maximum else { return true }
        raise(.nodeInputLimit(maximum))
        return false
    }

    /// Sets or clears the grade a folder applies to its own finished composite (§4.4's 1-input node
    /// form) — **the node panel's Effects section, and `setLayerEffect`'s folder twin.**
    ///
    /// Accepts any folder, not only a node: `LayerFolder.effect` has always been legal on an ordinary
    /// group, which is what "a group is a 1-input compositor node" means, and refusing it here would
    /// make the derivation's unconditional `effect: folder.effect` reachable only through load.
    ///
    /// **On a node, setting an effect forces the op to `.stack`** — the 1-input form — which is the
    /// converse of `setMixBlendMode` clearing the effect. `.stack` rather than a new
    /// `CompositorOp.effect(Effect)` case: `LayerFolder.effect`'s doc carries that argument, and
    /// `maxInputCount` is where the resulting arity-1 cap is stated. An ordinary folder keeps its nil
    /// `compositorRole` and does not become a node by acquiring a grade.
    ///
    /// **A node that already holds two children keeps them both.** The alternatives were to refuse the
    /// switch, which dead-ends the artist in a picker that will not pick until they go and drag a child
    /// out first, or to promote the extra child into the parent, which is a structural edit performed
    /// silently by a dropdown. Keeping them costs nothing and renders correctly with no special case:
    /// the op is `.stack`, so both backends' `fold` draws the children bottom-to-top into the node's
    /// own buffer exactly as an ordinary folder's, and the grade then runs on that assembled
    /// composite — which is precisely what §4.4's "input" means here, *this container's own
    /// composite*, however many children went into it. `maxInputCount` reads 1 against a real child
    /// count of 2 until the artist drags one out; `canDrop`'s `<` gets that right without help, so no
    /// third child can land and reordering the two that are there stays legal.
    ///
    /// **Changing the grade destroys the keyframe tracks the new one cannot drive**, exactly as it
    /// does on a layer and through the same `Effect.tracksAddressed(by:from:)` — `Layer.effectTracks`
    /// carries the argument and `LayerFolder.effectTracks` is why it is not restated here.
    ///
    /// One undo step per call, like every other discrete pick.
    func setNodeEffect(_ folderID: UUID, to effect: Effect?) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }) else { return }
        let opNeedsReshaping = effect != nil && folders[idx].isCompositorNode
            && folders[idx].compositorOp != .stack
        guard folders[idx].effect != effect || opNeedsReshaping else { return }
        withStructureUndo(label: effect == nil ? .clearEffect : .valueLayerEffect) {
            folders[idx].effect = effect
            // `setLayerEffect`'s track clear, on the other grade home and by the same one rule —
            // `LayerFolder.effectTracks` is `Layer.effectTracks`'s twin in every observable respect
            // and this is one of them.
            folders[idx].effectTracks = Effect.tracksAddressed(by: effect, from: folders[idx].effectTracks)
            folders[idx].pendingBaselines =
                Effect.channelEntriesAddressed(by: effect, from: folders[idx].pendingBaselines)
            if opNeedsReshaping { folders[idx].compositorRole = .node(op: .stack) }
            renameFolderToFollowItsRole(idx)
        }
    }

    /// Sets (or clears) a layer's alpha mask — §6.2's model half of the §6.5 panel.
    ///
    /// One undo step per call, like every other discrete pick. §6.6 wants a whole mask-edit *session*
    /// to coalesce into one step instead, and that bracket is the panel's to open
    /// (`beginStructureGesture`/`commitStructureGesture`, which nests these the way the opacity
    /// slider already nests `setFolderOpacity`) — so the rule lives with the mode that has a
    /// beginning and an end, rather than being guessed at here.
    func setAlphaMask(_ mask: AlphaMask?, forLayer index: Int) {
        guard layers.indices.contains(index), layers[index].alphaMask != mask else { return }
        withStructureUndo(label: .mask) {
            layers[index].alphaMask = mask
        }
    }

    func setAlphaMask(_ mask: AlphaMask?, forFolder folderID: UUID) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }), folders[idx].alphaMask != mask else { return }
        withStructureUndo(label: .mask) {
            folders[idx].alphaMask = mask
        }
    }

    // MARK: - Mask-edit mode (§6.5, §6.6)
    //
    // Every layer panel row carries a mask checkmark for as long as one node's options menu is open:
    // opening the menu *is* the session (`syncMaskEditSession`), a checkmark routes to
    // `toggleMaskSource`, and closing the menu ends it. Every mutation in between goes through the
    // by-index/by-id `setAlphaMask` overloads above, so it is still true that those two calls are
    // the only place `alphaMask` is ever written.

    /// Reads whichever of `Layer.alphaMask`/`LayerFolder.alphaMask` `target` names.
    func alphaMask(for target: MaskSource) -> AlphaMask? {
        switch target {
        case .layer(let id): return layers.first { $0.id == id }?.alphaMask
        case .folder(let id): return folders.first { $0.id == id }?.alphaMask
        // A render node's, never a panel target (`MaskSource.ink`): nothing declares a mask on one.
        case .ink: return nil
        }
    }

    /// Routes to the by-index/by-id overload `target` names — kept here rather than duplicated,
    /// since a `MaskSource` already carries which one applies.
    func setAlphaMask(_ mask: AlphaMask?, for target: MaskSource) {
        switch target {
        case .layer(let id):
            guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
            setAlphaMask(mask, forLayer: index)
        case .folder(let id):
            setAlphaMask(mask, forFolder: id)
        case .ink:
            break
        }
    }

    /// Enters mask-edit mode for `target`. Nothing is written yet — see `withMaskSessionUndo`.
    func beginMaskEdit(for target: MaskSource) {
        guard maskEditTarget == nil else { return } // one session at a time
        maskEditTarget = target
    }

    /// Closes the session and records whatever it changed as the one step. Safe to call with nothing
    /// pending, and idempotent — the panel calls it both from the action about to edit structure and
    /// again when SwiftUI notices the menu closed.
    func endMaskEdit() {
        commitHeldMask()
        guard maskEditTarget != nil else { return }
        maskEditTarget = nil
        guard maskSessionIsRecording else { return }
        maskSessionIsRecording = false
        commitStructureGesture(label: .mask)
    }

    /// **One undo step per session (§6.6), not one per checkmark — opened on the first write rather
    /// than on entry.** Every mask write in the session runs through here, so the bracket exists from
    /// the first one onwards and the `setAlphaMask` calls after it land inside `withStructureUndo`'s
    /// depth guard as nested no-ops, the same coalescing the opacity slider relies on.
    ///
    /// Lazy because the session now begins whenever a node's options menu opens (§6.5). Bracketing on
    /// entry would record an empty step for every menu the artist merely looked at, and creating the
    /// empty `AlphaMask` there — which is what used to give that step something to hold — would hang
    /// a mask off every node whose menu was ever opened.
    func withMaskSessionUndo(_ body: () -> Void) {
        if maskEditTarget != nil, !maskSessionIsRecording {
            guard beginStructureGesture() else { return }
            maskSessionIsRecording = true
        }
        body()
    }

    /// Flips whether `source` clips the node under edit — a row's mask checkmark.
    ///
    /// Refuses a cyclic `source` via `canMask` even though the picker is expected to already filter
    /// with the same call before offering the row (§6.2: "the picker must filter with this call, do
    /// not write a second rule") — this is the one path both a correctly filtered row and a stale
    /// one still on screen from before a structural edit both go through, so it is where the rule is
    /// enforced rather than only trusted.
    ///
    /// **Picking enables the mask**, which is no longer the override it was when a Mask switch could
    /// pause one: with that switch gone, `isEnabled` is exactly "has sources", set here and cleared
    /// by `dropping(_:)` when the last one goes. The field stays in the model because §6.2 persists
    /// it and the render tree reads it.
    func toggleMaskSource(_ source: MaskSource) {
        guard let target = maskEditTarget, canMask(target.id, with: source) else { return }
        withMaskSessionUndo {
            var mask = alphaMask(for: target) ?? AlphaMask()
            if mask.sources.contains(source) {
                // `dropping(_:)` is also §6.6's deletion rule — reused rather than re-stated, so
                // "the list emptied" disables the mask exactly once, however it emptied.
                mask = mask.dropping(source)
            } else {
                mask.sources.append(source)
                mask.isEnabled = true
            }
            setAlphaMask(mask, for: target)
        }
    }

    /// Whether `source` currently clips the node under edit — a picker row's checkmark.
    func isMaskSource(_ source: MaskSource) -> Bool {
        guard let target = maskEditTarget else { return false }
        return alphaMask(for: target)?.sources.contains(source) == true
    }

    /// Whether `source` is legal to offer for the node under edit right now — `canMask` guards a
    /// cycle; there is nothing to offer at all outside a session.
    func maskEditAllows(_ source: MaskSource) -> Bool {
        guard let target = maskEditTarget else { return false }
        return canMask(target.id, with: source)
    }

    /// §6.5's on-canvas half of mask-edit mode: how much a layer should dim while a session is open,
    /// read by `CanvasView.reconcileLayers` alongside the opacity/visibility folding it already
    /// does. Two states rather than the picker row's three — the node under edit reads as "not a
    /// legal pick" here too (`maskEditAllows` already says so, via the same self-mask case `canMask`
    /// gives every layer), since a canvas dim has no good way to distinguish "this is what you're
    /// editing" from "this would cycle" the way a row's glyph can.
    func maskEditCanvasDim(forLayerAt index: Int) -> CGFloat {
        guard layers.indices.contains(index), maskEditTarget != nil else { return 1 }
        return maskEditAllows(.layer(layers[index].id)) ? 1 : 0.25
    }

    /// Sets `invert` on a node's mask (§6.5) — the options menu's own switch, which sits beside the
    /// rows that carry the checkmarks rather than in them, since inverting is a property of the
    /// mask and not of any one source. Coalesces into the open session like a pick does.
    func setMaskInvert(_ invert: Bool, for target: MaskSource) {
        guard var mask = alphaMask(for: target), mask.invert != invert else { return }
        withMaskSessionUndo {
            mask.invert = invert
            setAlphaMask(mask, for: target)
        }
    }

    /// Keeps §6.5's modal state in step with which options menu is open, which is the whole of what
    /// enters and leaves the session now that the Mask switch is gone: the menu names its target
    /// already, so a second control that said "…and mean it" was the redundancy the owner called out.
    ///
    /// **Every folder is a target, including a node.** The exclusion here was a consequence of input
    /// slots: a node held only its slots and a slot held only whatever was dropped in it, so neither
    /// was content an artist would clip. With slots gone a node is a folder that composites its
    /// children — as legal a mask target as any group, and §6.2's rule that a group can be masked
    /// *and* be a mask source applies to it unchanged.
    func syncMaskEditSession(toOptionsTarget id: UUID?) {
        var target: MaskSource?
        if let id {
            if folders.contains(where: { $0.id == id }) {
                target = .folder(id)
            } else if layers.contains(where: { $0.id == id }) {
                target = .layer(id)
            }
        }
        guard target != maskEditTarget else { return }
        endMaskEdit()
        if let target { beginMaskEdit(for: target) }
    }

    /// Toggles whether a folder's child layers are shown in the layer panel.
    func toggleFolderExpanded(_ folderID: UUID) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[idx].isExpanded.toggle()
    }

    /// **The artist picked a layer's row** — a tap on a cel, a slot, a panel row or a timeline
    /// name, or a block lifted off it. Sets `currentLayerIndex` and, whether or not that changes,
    /// drops any folder pick: `currentLayerIndex`'s own `didSet` clears it only on a change, for the
    /// undo reason given there, so a tap that re-picks the layer the brush is already on has to say
    /// so here or the band would stay on a folder the artist has just tapped away from.
    ///
    /// Refuses an index that names no layer rather than writing it, which every caller of the raw
    /// property already guards against by hand.
    func selectLayer(_ index: Int) {
        guard layers.indices.contains(index) else { return }
        // A deliberate layer pick changes the Move target even when the brush index is unchanged.
        if vectorFloat?.folder != nil, !commitAllInteractiveState() { return }
        if selectedFolderID != nil { selectedFolderID = nil }
        currentLayerIndex = index
    }

    /// **The artist picked a folder's row in the timeline** — `selectedFolderID`'s one writer.
    /// The graph editor band, if open, moves under the folder; if closed, it opens there on the
    /// next press. The brush is not moved: `currentLayerIndex` is untouched, so ink keeps landing
    /// where it did.
    func selectFolderRow(_ folderID: UUID) {
        guard folders.contains(where: { $0.id == folderID }) else { return }
        selectedFolderID = folderID
    }

    /// The container the active layer sits in, or nil when it sits at the top level (or when there is
    /// no active layer at all) — **what "+" should add into**, and the folder half of
    /// `newLayerPlacement`.
    ///
    /// A property rather than a new default for `addFolder`/`addCompositorNode` below, and that was a
    /// close call. Those two take `parentFolderID: UUID?` where nil means the root, so making nil mean
    /// "inherit" instead would have silently rewritten ~96 existing call sites that pass nothing and
    /// mean root — several of which run with the active layer inside a folder (`restackLayer` preserves
    /// the active layer across a move into one), so the change would land as a handful of fixtures
    /// quietly building a different tree than they describe, with no compile error anywhere. Swift has
    /// no way to distinguish "passed nil" from "passed nothing" for an `Optional` parameter short of a
    /// double optional or an enum, both of which read as puzzles at every call site to buy a default.
    ///
    /// So the inheritance is stated at the call site instead: the panel's "+" passes this, and every
    /// other caller goes on meaning exactly what it says.
    var activeContainerID: UUID? {
        layers.indices.contains(currentLayerIndex) ? layers[currentLayerIndex].parentFolderID : nil
    }

    /// Creates an empty folder. It shows up at the top of the container that holds it (see
    /// `layerStackRows`) until layers are dragged into it.
    ///
    /// `parentFolderID` nil is the root, explicitly — pass `activeContainerID` to put the folder
    /// beside whatever the artist is working on, which is what the panel's "+" does.
    @discardableResult
    func addFolder(name: String? = nil, parentFolderID: UUID? = nil) -> UUID? {
        guard admitChildChange(inContainer: parentFolderID) else { return nil }
        let folder = LayerFolder(id: UUID(),
                                 name: name ?? defaultFolderName(effect: nil, op: nil),
                                 // `addValueLayer`'s rule: a supplied name is a chosen name.
                                 hasCustomName: name != nil,
                                 parentFolderID: parentFolderID)
        guard withStructureTransaction(label: .addFolder, {
            guard admitChildChange(inContainer: parentFolderID) else { return false }
            folders.append(folder)
            return true
        }) else { return nil }
        return folder.id
    }

    // MARK: - Compositor nodes (§4.3)

    /// Creates a compositor node — a folder whose direct children are its inputs. Returns its id.
    ///
    /// **Empty, and that is the whole of it.** The node used to arrive with one auto-created slot
    /// folder per input; §4.3's redesign deleted slots, so a node is now created exactly the way a
    /// folder is and is filled the same way — by dragging layers and folders into it. Input index is
    /// position: the bottom child is input 0, the backdrop.
    ///
    /// `parentFolderID` follows `addFolder`'s rule: nil is the root, explicitly, and the panel's "+"
    /// passes `activeContainerID` to land the node beside what the artist is working on.
    ///
    /// The op reshapes after creation too — `setMixBlendMode` picks a blend, `setNodeEffect` picks a
    /// grade, and each clears the other — so this is the starting op rather than the only one it can
    /// ever have.
    @discardableResult
    func addCompositorNode(op: CompositorOp, name: String? = nil, parentFolderID: UUID? = nil) -> UUID? {
        guard admitChildChange(inContainer: parentFolderID) else { return nil }
        let node = LayerFolder(id: UUID(), name: name ?? defaultNodeName(for: op),
                               hasCustomName: name != nil,
                               parentFolderID: parentFolderID, compositorRole: .node(op: op))
        guard withStructureTransaction(label: .addNode, {
            guard admitChildChange(inContainer: parentFolderID) else { return false }
            folders.append(node)
            return true
        }) else { return nil }
        return node.id
    }

    private func defaultNodeName(for op: CompositorOp) -> String {
        defaultFolderName(effect: nil, op: op)
    }

    /// **The one generator for a folder's automatic name** — `defaultValueLayerName`'s twin, and there
    /// for its reason: `addFolder`, `groupLayers`, `addCompositorNode`, `setNodeEffect` and
    /// `setMixBlendMode` all produce names, and five spellings of "Mix \(n)" is how a node comes to be
    /// born with one name and renamed to a different one for the same state.
    ///
    /// **The grade wins over the op**, because a node with a grade *is* an effect node whatever op it
    /// stores — `LayerFolder.effect` is the discriminant and `.stack` is only the shape that carries it.
    /// A node named "Group 2" for a Gaussian Blur would be naming the implementation.
    ///
    /// **The number is `DefaultName`'s, the rule a layer's is** — one past the highest `<stem> N` among
    /// the folders already standing, so a name is never handed out twice (`Folder 1` and `Folder 2`,
    /// delete `Folder 1`, add: `Folder 3`, where a count of the folders gave a second `Folder 2`).
    /// `skipping` leaves one folder's own name out of the names read, for a folder being re-named.
    func defaultFolderName(effect: Effect?, op: CompositorOp?, skipping skipped: Int? = nil) -> String {
        if let effect { return effect.displayName }
        let names = folders.indices.lazy.filter { $0 != skipped }.map { self.folders[$0].name }
        return DefaultName.next(stem: Self.defaultFolderStem(op: op), among: names)
    }

    /// The word an automatic folder name carries before its number.
    private static func defaultFolderStem(op: CompositorOp?) -> String {
        switch op {
        case .none:    return "Folder"
        case .stack?:  return "Group"
        case .mix?:    return "Mix"
        }
    }

    /// Re-derives `folders[idx]`'s automatic name after its op or grade changed, and leaves a
    /// hand-named folder alone (`LayerFolder.hasCustomName`).
    ///
    /// **Reads the folder's state after the write rather than taking the new op as an argument**, so it
    /// cannot disagree with what was actually stored — `setNodeEffect` reshapes the op as a side effect
    /// of setting a grade, and a caller passing what it *meant* to set would name the node for a state
    /// one line of code away from the one it is in.
    ///
    /// Must be called from inside the caller's `withStructureUndo`, for `setLayerEffect`'s reason: the
    /// rename and the reshape are one edit and undo has to treat them as one.
    private func renameFolderToFollowItsRole(_ idx: Int) {
        guard folders.indices.contains(idx), !folders[idx].hasCustomName else { return }
        // A name that is already `<stem> N` for the role the folder now has is kept: re-deriving it
        // would renumber it past its siblings for a change that did not alter what it is called.
        let folder = folders[idx]
        if folder.effect == nil,
           DefaultName.number(in: folder.name, stem: Self.defaultFolderStem(op: folder.compositorOp)) != nil { return }
        folders[idx].name = defaultFolderName(effect: folder.effect, op: folder.compositorOp, skipping: idx)
    }

    /// Removes a folder, keeping everything that was inside it. Its layers and subfolders move up
    /// into whatever contained the folder, in the same stacking positions.
    ///
    /// **A node is not a special case (§4.3's first owner decision).** Deleting one promotes its
    /// children like any other folder. The old `deleteCompositorNode` destroyed the whole subtree for
    /// one reason only — a promoted *slot* folder would be stranded, tagged as input to a node that
    /// no longer exists, with nothing on it to say which node it lost. No slots, no stranding, no
    /// second behaviour: a node's children are ordinary layers and folders and belong in the stack.
    @discardableResult
    func deleteFolder(_ folderID: UUID) -> Bool {
        guard admitChildPromotion(of: folderID) else { return false }
        return withStructureTransaction(label: .deleteFolder) {
            guard admitChildPromotion(of: folderID),
                  let idx = folders.firstIndex(where: { $0.id == folderID }) else { return false }
            // Children move up into whatever contained this folder, not to the root, so deleting a
            // nested folder doesn't yank its contents out of the enclosing one.
            let grandparent = folders[idx].parentFolderID
            folders.remove(at: idx)
            for li in layers.indices where layers[li].parentFolderID == folderID {
                layers[li].parentFolderID = grandparent
            }
            for fi in folders.indices where folders[fi].parentFolderID == folderID {
                folders[fi].parentFolderID = grandparent
            }
            for vi in viewPresets.indices {
                viewPresets[vi].folderVisibility.removeValue(forKey: folderID)
            }
            dropMaskSource(.folder(folderID))
            return true
        }
    }

    /// Forgets a mask source that no longer exists (§6.6).
    ///
    /// **Called from inside the deletion's own `withStructureUndo`**, which is what makes one undo
    /// restore the source and the masks that pointed at it together — the alternative, a separate
    /// step, would restore a layer that nothing clips to any more.
    ///
    /// Deliberately unlike the render tree's own tolerance of a stale source, which carries on and
    /// contributes no alpha: that is what keeps a document *rendering*, and this is what keeps the
    /// document *true*. Both exist because either alone leaves a hole — dropping only here would
    /// leave a mask pointing at nothing whenever a source vanishes some way this misses.
    private func dropMaskSource(_ source: MaskSource) {
        for index in layers.indices where layers[index].alphaMask?.sources.contains(source) == true {
            layers[index].alphaMask = layers[index].alphaMask?.dropping(source)
        }
        for index in folders.indices where folders[index].alphaMask?.sources.contains(source) == true {
            folders[index].alphaMask = folders[index].alphaMask?.dropping(source)
        }
    }

    /// Renames a folder. Called with what the artist typed into the row's `InlineNameField`, and the
    /// one place a folder's `hasCustomName` is set — `renameLayer`'s twin.
    func renameFolder(_ folderID: UUID, to name: String) {
        guard let idx = folders.firstIndex(where: { $0.id == folderID }) else { return }
        withStructureUndo(label: .renameFolder) {
            folders[idx].name = name
            folders[idx].hasCustomName = true
        }
    }

    // MARK: - Smart Shapes state (the operations live in CanvasManager+Shape.swift)
    //
    // Stays here for the same reason the fill state above does: extensions can't declare stored
    // properties, and none can be `private` since CanvasManager+Shape.swift reads/writes all of them.

    /// True while an interactive shape exists — either the finger is still down, or it's in the
    /// post-lift *adjustable* state (preview shown, handles visible, not yet baked). Cleared only on
    /// commit or cancel. Main-thread only.
    var shapeGestureActive = false
    /// True only while the drawing finger is actively pressing; false in the adjustable state.
    var shapeFingerDown = false
    /// True when a shape exists and the finger is NOT pressing (adjustable state).
    var isShapeInAdjustableState: Bool { shapeGestureActive && !shapeFingerDown }
    /// True while the finger that drew the shape is still down and steering it, before lift hands it
    /// over to the adjustable state. Named rather than spelled out at each call site as
    /// `shapeGestureActive && !isShapeInAdjustableState`, which reads as a double negative.
    var isShapeFollowingFinger: Bool { shapeGestureActive && shapeFingerDown }

    /// The shape's editable geometry. Handle drags read this, adjust it, and write it back, so it
    /// stays *unconstrained* — `resolvedShape` is what the constraint gets applied to, and what the
    /// user sees and gets. Folding the constraint in here instead would bake it in permanently the
    /// first time a drag round-tripped through.
    var shapeGeometry = ShapeGeometry(kind: .line, startPoint: .zero, endPoint: .zero)
    var shapeIsConstrained = false
    /// Identify the target cel by ID, not index: the shape stays adjustable across other edits that
    /// may shift array positions before it commits (same reasoning as `fillGestureLayerID`).
    var shapeGestureLayerID: UUID?
    var shapeGestureCelID: UUID?
    /// The pose the shape's layer was shown through when the shape was drawn (`inkPose`) — the
    /// outline is in canvas points, and the commit, which can come a frame change later, writes it
    /// through this pose's inverse.
    var shapeGestureInkPose: PoseMap?
    var shapeGestureColor: CodableColor = .init(red: 0, green: 0, blue: 0, alpha: 1)
    var shapeGestureStrokeWidth: CGFloat = 5
    var shapeGestureOpacity: Double = 1.0
    /// The original stroke samples captured before shape detection fired, saved so they can be
    /// collapsed onto the final shape geometry at commit time (preserving brush dynamics).
    var shapeGestureSamples: [VectorSample] = []
    var shapeGestureBrush: Brush = BrushLibrary.roundSoft
    /// The random field the shape's dabs are drawn from — BRUSH.md §4. Minted once when the shape is
    /// confirmed, so every re-render of the live preview lays the same jittered ink and the committed
    /// shape lays it too. Without it a scattering brush's preview reshuffled on every handle drag.
    var shapeGestureSeed: UInt64 = DabRandom.freshSeed()

    // MARK: - Text session state (the operations live in CanvasManager+Text.swift)
    //
    // Here rather than in the extension for the reason the two blocks above say: extensions cannot
    // declare stored properties. `ADD_TEXT.md` §1 "the overlay is the editor; the model is the
    // owner" — every mutation during a session lands in this draft tier, mirroring the smart-shape
    // scalars directly above, and `commitInteractiveText()` is what moves it into the document.

    /// True while a text session exists — a box is placed, whether or not the caret is in it.
    /// Cleared only on commit or cancel. Main-thread only.
    @Published var textGestureActive = false
    /// True only while the box is being dragged. The text tool's counterpart to `shapeFingerDown`,
    /// and the first arm of `finalizePendingGesturesForHistoryAction`'s three-way branch.
    var textFingerDown = false
    /// True while the on-canvas `UITextView` holds first responder. The arm fill and shape do not
    /// have: undo mid-typing must not strand a floating editor over a baked bitmap, so this is what
    /// tells `finalizePendingGesturesForHistoryAction` to resign focus before it commits.
    var textIsFocused = false

    /// The text tool's recipe and what its font resolved to — observed by the Text panel and the
    /// colour swatch while a box is open, and by nothing else, so a slider tick or a keystroke is not a
    /// pass over the editor (TODO (179); see `TextSettings`).
    let textSettings = TextSettings()
    /// The draft the panel's controls and the overlay's keystrokes both write — `textSettings.recipe`.
    var textRecipe: TextRecipe {
        get { textSettings.recipe }
        set { textSettings.recipe = newValue }
    }
    /// Where the draft sits on the canvas. Not `@Published`: it changes on every frame of a box
    /// drag, and the only view that reads it is the overlay, which the canvas re-lays when told
    /// (`onHeldPictureMoved`).
    var textFrame = TextFrame(origin: .zero, size: .zero)
    /// Identify the target cel by ID, not index — the session outlives other edits that may shift
    /// array positions before it commits (`shapeGestureLayerID`'s reasoning).
    var textGestureLayerID: UUID?
    var textGestureCelID: UUID?
    /// The pose this text is shown through, captured on opening: the element's complete group/cel/
    /// container pose for a re-edit, or `inkPose` for a new ungrouped box. The pose is removed
    /// through its inverse when the edit lands.
    var textGesturePose: PoseMap?
    /// The handle drag in flight, or nil. Holds the **whole starting quad and the anchor**, latched
    /// at touch-down, so a mid-drag pinch-zoom cannot move the reference frame under the gesture
    /// (`ADD_TEXT.md` §1, and `TextFrameDrag`'s own doc for the second half of the argument).
    ///
    /// Here rather than on the overlay view for the reason the draft tier itself is here: the model
    /// owns the session, and a reference frame living in a view is a reference frame that dies when
    /// SwiftUI decides to rebuild one.
    var textHandleDrag: TextFrameDrag?
    /// What the four **corner** grips do — size the box the way stage 4 shipped, or move that one
    /// corner on its own, which is `ADD_TEXT.md` §3 stage 5's projective distort.
    ///
    /// **Tool state, not document state, and that is why it is here rather than on `TextFrame`.**
    /// §1's rule is that the object stores what the text is and where it sits and nothing else; which
    /// gesture the artist currently has selected is neither. It also has to survive between sessions
    /// — an artist putting six labels onto the same wall sets it once — which is the same argument
    /// the recipe's font and colour already win.
    ///
    /// A mode rather than a modifier because the owner framed the Move tool's version as one ("each
    /// of the 4 points can be moved independently"), and because stage 4 deliberately built
    /// corner-drag-as-scale and pinned it with a dozen identities. Distort is additive to that, not a
    /// replacement for it. The edge grips and the rotation knob are unaffected in either mode.
    @Published var textCornerMode: TextCornerMode = .scale
    /// The id of the **already-committed vector element** this session re-opened, or nil for a box
    /// that does not exist in any display list yet (a fresh placement, or any raster session).
    ///
    /// It is what makes the commit an upsert at the element's own index instead of an append, so
    /// re-typing the label behind a drawing does not pull it in front of it, and it is what the
    /// session's `VectorCanvas.editingElementID` suppression is set from. `ADD_TEXT.md` stage 3.
    var textEditingElementID: UUID?
    /// True while this session is re-editing a text object that is still sitting in a vector layer's
    /// display list, suppressed from the flatten. What `CanvasView`'s `makeSandwichKey` reads to
    /// freeze the active layer's content version for the session (`ADD_TEXT.md` §4 rule 5) — the
    /// belt to rule 4's braces, and what stops an unrelated bump (a timeline tick) triggering a
    /// full-canvas snapshot mid-edit.
    ///
    /// Deliberately *not* simply `textGestureActive`: a fresh box on a raster layer has nothing in
    /// any display list to freeze against, and freezing there would hold the active layer's version
    /// stale across whatever else the artist does while the box sits adjustable.
    var isTextEditLive: Bool { textGestureActive && textEditingElementID != nil }

    /// Installed by the on-canvas overlay so the model can drop the keyboard without knowing what a
    /// first responder is. Nil whenever no overlay is mounted, which is every headless test.
    ///
    /// A closure rather than a delegate protocol because there is exactly one caller and exactly one
    /// implementor, and a protocol for that pair is ceremony that hides the coupling instead of
    /// naming it.
    var textFocusResigner: (() -> Void)?

    /// Current editor contents for a side-effect-free preparation. Reading it preserves queued
    /// keystrokes without resigning focus before the complete canvas edit has been admitted.
    var textDraftReader: (() -> String?)?

    /// Installed by the same overlay. Asked *before* undo/redo does anything: returns true when the
    /// caret is live and the keyboard's own undo stack consumed the action.
    ///
    /// This is `ADD_TEXT.md` §5.1 — "undo while you are typing undoes the typing" — and it is the
    /// owner's decision, not an implementation convenience. Only once you tap away does undo remove
    /// the whole text object. The alternative, undo always stepping through drawing history, throws
    /// away typing corrections.
    var textEditUndoHandler: ((_ isRedo: Bool) -> Bool)?

    /// What must happen when a cel's committed content changes without a live stroke driving it (a
    /// transient baking down, an undo/redo of one): refresh the layer-panel thumbnail and republish.
    ///
    /// `RasterLayerTexture`/`VectorCanvas` are reference types mutated in place, so `@Published
    /// layers` is unchanged and nothing else would trigger a SwiftUI pass. Repainting the canvas
    /// itself is handled separately by the version check in `reconcileLayers`.
    func celContentChangedOutsideStroke(layerID: UUID, celID: UUID) {
        scheduleThumbnailRegen(layerID: layerID, celID: celID)
        objectWillChange.send()
    }

    // MARK: - Undo / redo

    func undo() {
        guard PlaybackTrace.isOn else { undoNow(); return }
        // The UI owns the opt-in trace on main. Logic tests also compile CanvasManager
        // without the app target's default main-actor isolation.
        MainActor.assumeIsolated { PlaybackTrace.shared.traceUndo { undoNow() } }
    }

    private func undoNow() {
        // Before everything, including the finalize below: with the caret live, undo belongs to the
        // keyboard's own stack (`textEditUndoHandler`, and §5.1 of `ADD_TEXT.md` for why the owner
        // chose that). Returning here is the whole of it — the drawing history is untouched, so the
        // next undo after tapping away still finds the text object waiting on it.
        if textEditUndoHandler?(false) == true { return }
        // An open lasso is the newest thing the artist did, and nothing it did is in the history:
        // the press takes back its last corner or stroke and is spent.
        if openLasso != nil {
            retractOpenLasso()
            return
        }
        // Pins out and not committed: the press steps back the last pin action (owner, Dec 4, Q3). With
        // none left the session has closed and the press goes on.
        if puppet != nil, undoPuppetPinAction() { return }
        // **A lift nobody dragged is undone by putting it back, and that press is spent.** The split
        // is the only thing that has happened since, and it carries no step of its own — so falling
        // through to `history.undo()` here would leave the artist's own drawing intact but revert
        // whatever they did *before* they drew the loop, which is not what they asked for.
        if vectorFloat?.nudges == 0 {
            cancelVectorFloat()
            return
        }
        // A fill still drawing is the newest thing too, and is in no step yet: the press takes it back. So is a Liquify
        // stroke held or lifting.
        if takeBackDrawingFill() || takeBackLiquify() || takeBackMoveLift() || takeBackMoveSetDown() { return }
        guard finalizePendingGesturesForHistoryAction() else { return }
        // `history.undo()` returns nil (and does nothing) on an empty stack — that is the "silent
        // when nothing happened" case `raise` must not be called for. `finalizePendingGesturesFor-
        // HistoryAction` above may itself have just pushed a step (a lifted fill/shape gesture
        // becoming a real undo entry), so the label reported is always whatever this call actually
        // reverted, never stale.
        if let label = history.undo() {
            raise(.historyUndo(label))
            documentEdited.send()
        }
        refreshUndoRedoState()
        scene3DShotMayHaveChanged()
    }

    func redo() {
        PlaybackTrace.span(.undoPress, value: 1) { redoNow() }
    }

    private func redoNow() {
        // `undo()`'s twin — see the comment there.
        if textEditUndoHandler?(true) == true { return }
        // And an open lasso has nothing to redo, which is why the button is dim while one is up.
        if openLasso != nil { return }
        // An open Puppet session redoes its own pin actions and nothing past them (Q3).
        if puppet != nil { return redoPuppetPinAction() }
        // A fill still drawing is a new edit, so there is nothing to redo past it.
        if fillIsDrawing { return }
        guard finalizePendingGesturesForHistoryAction() else { return }
        if let label = history.redo() {
            raise(.historyRedo(label))
            documentEdited.send()
        }
        refreshUndoRedoState()
        scene3DShotMayHaveChanged()
    }

    /// An undo/redo can't operate on an interactive fill's or shape's private, off-stack state, so
    /// both are resolved first: one still under the finger is discarded; a lifted, still-adjustable
    /// one is committed so it becomes a real step the following `undo()` reverts, instead of the
    /// undo silently hitting the previous action while it lingers.
    private func finalizePendingGesturesForHistoryAction() -> Bool {
        // A history press cancels finger-held drafts and commits lifted ones. Both are deferred
        // until all lifted pixel admissions succeed, so refusal changes neither drafts nor stacks.
        guard let prepared = prepareCanvasEdit(cancellingFingerDrafts: true), prepared.commit() else { return false }
        cancelBoxNudge()
        // The lasso move's version of the same three-way rule — see
        // `finalizeVectorFloatForHistoryAction`, where the zero-nudge case is the one that has to be
        // un-happened rather than stepped back from.
        finalizeVectorFloatForHistoryAction()
        // A selection edit under the finger is the fill's first arm — discarded, not committed. There
        // is no lifted-but-adjustable state for it to have: the slider's lift *is* the commit, so a
        // session that is still open when undo lands is one the artist is still dragging.
        cancelSelectionEdit()
        // An effect or channel slider under the finger is the same case, and is let go the same way:
        // its held value was never written (TODO (179)).
        revertHeldGrade()
        revertHeldChannel()
        revertHeldCurves()
        endInterpolationHold()
        // The gradient panel is the opposite case: it has no finger to be under, so what is open is
        // an adjustable edit, and it commits so the undo that follows has a real step to revert. A value
        // layer's colour picker is the gradient's case.
        commitGradientEdit()
        commitHeldValueFill()
        return true
    }

    func refreshUndoRedoState() {
        // A lifted-but-not-yet-committed fill or shape is itself an undoable action (undo finalizes
        // then reverts it), so the Undo affordance must be live even when the committed stack is empty.
        // A live text session joins the fill and the shape: it is an undoable action in its own
        // right (undo finalizes it, then reverts it), so the affordance must be live even on an
        // empty committed stack.
        // A lasso move's float is one too, and it is live from the moment of the lift rather than
        // from the first nudge: with zero nudges, undo closes a hole the artist can see, so the
        // affordance must be lit even on an empty committed stack. It absorbed the whole-layer
        // transform's own clause when that path was deleted (TODO item (12) stage 2): Move with no
        // selection is a float now, so `vectorFloat != nil` is the whole answer for both.
        //
        // An open lasso is the last: Undo takes back its newest corner or stroke (`retractOpenLasso`),
        // and Redo has nothing of its own to bring back, so it is dim for as long as one is up.
        let closingPins = drawingPuppetIsUp && puppet?.committing == true
        let newCanUndo = !closingPins && (fillGestureActive || shapeGestureActive || textGestureActive
            || gradientEdit?.edit.applied == true || vectorFloat != nil || drawingPuppetIsUp || openLasso != nil || history.canUndo)
        let newCanRedo = !closingPins && !fillGestureActive && !shapeGestureActive && !textGestureActive
            && gradientEdit?.edit.applied != true && openLasso == nil
            && (puppet.map { !$0.undone.isEmpty } ?? history.canRedo)
        if canUndo != newCanUndo { canUndo = newCanUndo }
        if canRedo != newCanRedo { canRedo = newCanRedo }
    }

    // MARK: - Structural undo state (the operations live in CanvasManager+Undo.swift)
    //
    // Both properties stay here for the same reason as above; internal rather than private since
    // CanvasManager+Undo.swift reads and writes both.

    /// Nesting depth of `withStructureUndo`, so composite edits record exactly one step.
    var structureUndoDepth = 0

    /// In-flight snapshot for a continuous drag (opacity slider, object transform, timeline cel
    /// resize/move) — these call their `CanvasManager` mutator on every gesture-`.changed` event,
    /// so wrapping each individual call would flood the stack with one step per touch-move frame.
    /// Callers instead bracket the whole gesture: `beginStructureGesture()` at `.began`,
    /// `commitStructureGesture(label:)` at `.ended`/`.cancelled`.
    var gestureSnapshot: StructureSnapshot?

    /// How many gesture brackets are open, so an inner one nests instead of clobbering the outer's
    /// snapshot — `withStructureUndo`'s rule, applied to the continuous form.
    ///
    /// It became reachable when the mask-edit session grew to span an open layer options menu (§6.5):
    /// the rows stay live underneath it, so an opacity drag now begins a bracket inside the session's.
    /// Without the depth, that drag's `begin` overwrites the session's baseline and its `commit`
    /// records a step from the wrong one, leaving the session with nothing to commit at all.
    var structureGestureDepth = 0

    /// Accepted writes during the current outer gesture, including an out-and-back drag. This is
    /// transient history ownership, not snapshot equality or a per-feature dirty flag.
    var structureGestureHasAcceptedWrite = false

    /// **A label claimed for the *outermost* bracket by an inner action that spans it**, honoured by
    /// `commitStructureGesture` when the last bracket closes.
    ///
    /// It exists for one shape that only the live take reaches, and reaches every time. A take now
    /// begins under the artist's finger (KEYFRAMES.md §5, and the owner's 2026-09-09 ruling), so the
    /// recorder's bracket opens on the slider's touch-down and the slider's own bracket opens
    /// *inside* it a moment later. The take then ends at the end of the scene — usually while the
    /// finger is still down. `stopRecording`'s `commitStructureGesture(label: .recordAnimation)`
    /// therefore closes at depth 2, which merely decrements; the step is recorded later, when the
    /// artist lets go, under **the slider's** label. That is precisely the undo step that lies:
    /// `.recordAnimation` exists so an artist who recorded a bloom does not read "Adjust Layer
    /// Effect" and conclude the grade itself has gone.
    ///
    /// Claiming rather than forcing, because the rule is still `commitStructureGesture`'s — the step
    /// belongs to the action that spans the others, and here that action is the take, which cannot
    /// be present to say so at the moment the bracket finally closes.
    var pendingGestureLabel: HistoryActionLabel?

    /// **The pose keys the structure step now being built has cropped**, waiting for that step to
    /// reach the undo stack before the artist is told — TODO (62)'s *"it says what it discarded"*.
    ///
    /// Written only through `noteKeyframeCrop`, which **replaces inside a gesture and accumulates
    /// inside a discrete step**: a resize handle calls its verb on every `.changed` of one drag, each
    /// call recomputes the whole result from `gestureSnapshot`, and the crop is part of that result —
    /// so the last call's answer is the drag's answer, and a drag that went past a key and came back
    /// reports nothing; a merge or a bake splits several times inside one step and owes every crop.
    /// Raised by `flushPendingKeyframeCrop` from the three places a step is recorded
    /// (`withStructureUndo`'s and `withInterpolationUndo`'s outermost scopes, and
    /// `commitStructureGesture`), and dropped by `cancelStructureGesture`.
    ///
    /// Raised *after* the step is recorded rather than from the verb, so that the banner's *"Undo
    /// brings them back"* is true at the moment it is read.
    var pendingKeyframeCrop: KeyframeCrop?

    /// Whether the open mask-edit session has already opened its undo bracket (§6.6). Nil-until-used
    /// rather than opened in `beginMaskEdit`, because the session now begins whenever a layer's
    /// options menu opens: bracketing there would record an empty step for every menu merely looked at.
    var maskSessionIsRecording = false
}
