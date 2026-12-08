import UIKit

/// **The live picture: the bands of one rebuild, with the key and the cut they were minted
/// for** — wrapped as `UIImage` once so assigning them is an identity check rather than a
/// fresh wrapper, and therefore a Core Animation no-op, on every one of the many SwiftUI
/// passes that change nothing.
///
/// **`full` is not here any more: it is the baked frame** (RENDER.md §3.6, stage 4d). This is
/// the live picture and nothing else — a different product from the bake, keyed additionally
/// by where the tree is cut, and transient rather than stored.
///
/// **Three cuts, one product** (TODO (125), TODO (160)). Cut around the hosts, it is two thirds of
/// the live pair (TODO 145) and only makes a picture with the layers it was cut around: the third,
/// their own pictures, went to their hosts in the same main-thread turn (`finishSandwichRebuild`).
/// Cut over the hosts, it is one band — the frame without them — and the hosts draw over it. Cut
/// around a transform edit's runs, it is every band of the frame, the moving ones re-posed per
/// update from `mintMaps` (`showMovingBands`).
struct LivePicture {
    /// The `SandwichKey` the bands were minted at. Stale bands are still shown — at most one
    /// edit behind — while the rebuild that replaces them runs.
    let key: SandwichKey
    let cut: LivePairCut
    /// The frame they were minted at — what keeps a transform edit's bands from outliving a
    /// scrub after the finger lifts.
    let frame: Int
    /// One image per band, bottom-to-top; nil for a band the cut left empty, and for the run a
    /// host draws (a cut around the host composites only its two halves). One image for a cut over
    /// the hosts, so `above` is nil there.
    let bands: [UIImage?]
    let celBand: SandwichRecipe.CelBand?
    /// A transform edit's bands only: the edit, and the map each run's ink was shown through
    /// at the mint (`CanvasManager.liveTransformMaps`) — what each moving band's transform is
    /// measured from.
    let edit: LiveTransformEdit?
    let mintMaps: [PoseMap]
    /// What the picture holds of each layer whose host draws only the ink no picture holds (`LivePairCut
    /// .inkOnlyLayerIDs`), as it was when the picture was minted (`StrokeCanvasView.pictureBasis`).
    var inkBases: [UUID: UnlandedInk.Basis<VectorElement>] = [:]
    /// What the bands were composited from, for the next mint to reuse or repair them (`LivePairRepair`) —
    /// nil for a transform edit's bands, which are always composited.
    let basis: LivePairRepair.Basis?

    var below: UIImage? { bands.first ?? nil }
    var above: UIImage? { bands.count > 1 ? bands[bands.count - 1] : nil }

    /// Whether these are a transform edit's bands of `frame` — what keeps them up after the finger has
    /// lifted (`SandwichPresentation.Held.bandsOfThisFrame`).
    func holdsBands(of frame: Int) -> Bool {
        if case .aroundRuns = cut { return self.frame == frame }
        return false
    }
}

/// **A host's third of the live pair** — what the host of each layer the pair is cut around
/// shows as its own picture at the pair's key, produced on `sandwichQueue` beside the two
/// halves and handed over with them (TODO 145).
///
/// **Why with the halves, and not by the pass that un-blanks the host.** A blanked host keeps
/// nothing current: `updateInterpolationPreviews` skips it, which is TODO (53)'s whole fix,
/// and `refreshDisplay` declines a rasterize nobody can see. So what it holds is the picture
/// from the last time it drew itself, any number of edits ago — and the edges that un-blank
/// it are not SwiftUI passes: the prepared stroke begin action latches a stroke and applies it on the spot,
/// and a rebuild or a bake landing reconciles from its own callback. A host refreshed only
/// by a later pass comes back on screen showing that old picture until the pass arrives,
/// which is the owner's *"The first stroke briefly appears"*: draw, undo, draw again, and
/// the undone stroke is under the pen for the length of the second one. Minted here, the
/// host's picture is never older than the halves either side of it, blanked or not.
enum LiveActivePicture {
    /// A picture in place of the cel's own ink — a pose or an in-between,
    /// `LiveCelPreview.derived`. Coverage is the immutable content revision captured with it.
    case derived(layerID: UUID, content: DerivedCelContent,
                 covering: CelContentCoverage)
    /// The cel's own committed render, for a blanked host, which is not keeping it current.
    /// Rendered into the canvas's own memo — the one `refreshDisplay` reads — so the edge that
    /// un-blanks the host installs it synchronously instead of showing what it had.
    case committed(VectorCanvas, version: Int)

    /// Whether `render` rasterizes: always for a derived picture, and for a committed one only when
    /// its canvas has no current memo.
    private var rasterizes: Bool {
        switch self {
        case .derived: return true
        case .committed(let canvas, _):
            if case .ready = canvas.cachedRender(quality: .full) { return false }
            return true
        }
    }

    /// The picture, on `sandwichQueue`. A committed render lands in the canvas's memo, so
    /// there is nothing to hand over.
    func render() -> UIImage? {
        // For a posed layer this *is* the pen-up render, so it takes the pen-up render's seam
        // — zero on every ordinary launch; see `UITestSeeds.slowVectorRenderDelay`. **Only where a
        // rasterize happens**: the seam slows the rasterize and nothing else, and a committed cel
        // whose memo is current is a lookup — slept on, every pair rebuild of a scene that has not
        // changed took the seam's seconds, which no device ever takes (TODO (18), S5: every document's
        // live pair carries its active layer's committed picture).
        if UITestSeeds.slowVectorRenderDelay > 0, rasterizes {
            // In slices, so a rebuild a step cancelled stops here as its walk would (`JobContext`).
            let end = Date().addingTimeInterval(UITestSeeds.slowVectorRenderDelay)
            while Date() < end, JobContext.current?.token.isCancelled != true { Thread.sleep(forTimeInterval: 0.02) }
        }
        if JobContext.current?.token.isCancelled == true { return nil }
        switch self {
        case .derived(_, let content, _):
            return content.render(.full)
        case .committed(let canvas, let version):
            _ = canvas.render(quality: .full, ifStillAtVersion: version)
            return nil
        }
    }
}

/// **One rebuild of the live picture, minted on the main actor and rendered off it** — everything the
/// rebuild needs, frozen at one moment from the model: the recipe (pure over the values it froze, so
/// an edit the artist makes while it runs reaches the live tiers and not this), the cut, the maps a
/// transform edit's bands were shown through, and each host's third of the pair.
struct LivePictureMint {
    let key: SandwichKey
    let frame: Int
    let recipe: SandwichRecipe
    let cut: LivePairCut
    /// A transform edit's bands only (see `LivePicture.edit`).
    let edit: LiveTransformEdit?
    let mintMaps: [PoseMap]
    let active: [LiveActivePicture]
    /// `LivePicture.inkBases`, read on the main actor with the recipe.
    var inkBases: [UUID: UnlandedInk.Basis<VectorElement>] = [:]
    /// The pair the canvas holds, of this same cut: each band is taken from it where it still stands, or
    /// repaired where only bounded ink changed (`LivePairRepair`). Nil for a transform edit's bands.
    var held: LivePairRepair.Held?

    /// What `render` produced, for the main actor to adopt or discard.
    struct Rendered {
        /// All or none: a half-updated pair would put a `below` from this frame under an `above` from
        /// the last one. Nil when a complete picture could not be rendered.
        let bands: [CGImage?]?
        let celBand: SandwichRecipe.CelBand?
        /// One per `active`, in order.
        let activeImages: [UIImage?]
    }

    /// The whole of the rebuild's pixel work — call it off the main thread. Since RENDER.md stage 2
    /// that includes resolving the recipe's pixels, not only compositing them.
    func render() -> Rendered {
        // **`full` is deliberately not composited here.** It is the same product as the baked frame,
        // and §2.15 allows exactly one producer of it; that producer is `FrameBaker`, which chunks the
        // walk under a memory ceiling (§3.4) and writes the result where play and export can read it.
        // `SandwichRecipe.resolve()` still mints it because the *cut* is defined against it — the
        // bands are correct precisely when they recompose to `full` — and that invariant is what
        // `SandwichLogicTests` pins. Nothing on the canvas resolves it.
        //
        // **`compositeHalves`/`compositeBands` rather than `Compositor.composite`, and that is the
        // whole of RENDER.md §2.12 on this path.** Each band goes through `StripedCompositor` and
        // `ChunkedCompositor` — the same two cuts the bake takes — so a document whose textures do not
        // fit the device is composited in horizontal bands at the size the knob asked for, rather than
        // refused by the GPU and re-rendered whole on the CPU reference for the duration of every
        // stroke. A document that fits takes the identical path it took before: one composite per
        // band, unwindowed, unchunked.
        let pictures: (images: [CGImage?]?, cel: SandwichRecipe.CelBand?) = PlaybackTrace.span(.sandwichComposite) {
            switch cut {
            case .aroundRuns:
                let bands = edit.flatMap { recipe.compositeMovingBands(for: $0) }
                return (bands?.images, bands?.cel)
            case .overHost: return (recipe.compositeBands(repairing: held), nil)
            case .aroundHost: return (recipe.compositeHalves(repairing: held).map { [$0.below, nil, $0.above] }, nil)
            }
        }
        // A rebuild a step cancelled (rule 4) goes no further: its pictures are of a frame left behind.
        if JobContext.current?.token.isCancelled == true { return Rendered(bands: nil, celBand: nil, activeImages: []) }
        // **The third picture of the pair, on the same queue and for the same key** — see
        // `LiveActivePicture`. After the halves, so a pair is never waiting on a half.
        return Rendered(bands: pictures.images, celBand: pictures.cel,
                        activeImages: active.map { $0.render() })
    }

    /// The live picture these bands make, wrapped as `UIImage` once (see `LivePicture`).
    func picture(of bands: [CGImage?], celBand: SandwichRecipe.CelBand?) -> LivePicture {
        LivePicture(key: key, cut: cut, frame: frame,
                    bands: bands.map { $0.map { UIImage(cgImage: $0, scale: 1, orientation: .up) } },
                    celBand: celBand, edit: edit, mintMaps: mintMaps, inkBases: inkBases,
                    basis: edit == nil ? LivePairRepair.Basis(recipe) : nil)
    }
}

/// **A middle band of the sandwich, drawn through window surfaces** (`CanvasPictureView`) — a band is
/// canvas-sized, and handed to the render server as a bitmap it would be one more 95 MiB picture per
/// drag at the owner's 5000². Canvas-sized itself and pinned in the container like the hosts. The
/// ordinary picture moves as a whole; a mixed cel keeps its backing still and moves the ink picture
/// inside the same opacity group. A move is a Core Animation transform at once and a redraw of the
/// window the moved picture now covers, off the main thread.
final class LiveBandView: UIView {
    /// The band, or a mixed cel's backing.
    private let picture = CanvasPictureView()
    /// A mixed cel's ink, moved alone.
    private let celInk = CanvasPictureView()
    private var shownCel: SandwichRecipe.CelBand?

    /// Whether the band shows anything.
    var isShowing: Bool { !isHidden }
    /// Both pictures' newest draws are up or parked for the set (`CanvasPictureView.hasItsPictureReady`).
    var hasItsPictureReady: Bool { picture.hasItsPictureReady && celInk.hasItsPictureReady }
    /// The presenter the band's pictures go up through, with the halves'.
    var presenter: CanvasPresenter? {
        get { picture.presenter }
        set { picture.presenter = newValue; celInk.presenter = newValue }
    }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isHidden = true
        layer.allowsGroupOpacity = true
        addSubview(picture)
        addSubview(celInk)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // By bounds and centre, never `frame`: a moved picture carries a transform.
        for view in [picture, celInk] {
            view.bounds = bounds
            view.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    func show(_ image: UIImage?, cel: SandwichRecipe.CelBand?, smooth: Bool) {
        picture.smoothWhenMagnified = smooth
        celInk.smoothWhenMagnified = smooth
        if let cel {
            if shownCel !== cel {
                shownCel = cel
                picture.layer.transform = CATransform3DIdentity
                celInk.layer.transform = CATransform3DIdentity
                picture.show(UIImage(cgImage: cel.backing))
                celInk.show(UIImage(cgImage: cel.ink))
                alpha = cel.opacity
            }
        } else {
            if shownCel != nil {
                shownCel = nil
                celInk.show(nil)
                celInk.layer.transform = CATransform3DIdentity
                alpha = 1
            }
            if picture.image !== image { picture.show(image) }
        }
        let hidden = image == nil && cel == nil
        if isHidden != hidden { isHidden = hidden }
    }

    /// The canvas moved under the window: draw what of the band is now visible.
    func windowMoved() {
        picture.windowMoved()
        celInk.windowMoved()
    }

    @discardableResult
    func move(to transform: CATransform3D) -> Bool {
        let moving = shownCel != nil ? celInk : picture
        guard !CATransform3DEqualToTransform(moving.layer.transform, transform) else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        moving.layer.transform = transform
        CATransaction.commit()
        moving.windowMoved()
        return true
    }
}
