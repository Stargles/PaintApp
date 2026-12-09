import UIKit

/// **The ink that is on screen but is not in the layer's installed base**, as a value.
///
/// One invariant, and the whole of this type is holding it:
///
/// > *The pictures shown above the base are exactly the ink the installed base does not contain.*
///
/// **The defect it closes** ([BUGS.md](BUGS.md), 2026-09-04, "Starting a stroke before the last one
/// has rendered leaves the last one off screen"). RENDER.md §2.13 moved the pen-up rasterize off the
/// main thread, so between a stroke committing and its render landing the base slot holds a picture
/// the stroke is *not* in, and the stroke's own live scratch stands in for it. That worked for one
/// stroke and could not work for two: there is a single `scratchView`, so beginning stroke *n+1*
/// put its pixels where stroke *n*'s were and **stroke *n* was on screen nowhere at all** — not in
/// the base, which predates it, and not in the overlay, which the new stroke had taken. The artist
/// watched a finished stroke vanish and come back.
///
/// The fix is to stop conflating the two meanings the overlay had. *"The stroke under the pen"* is
/// one thing and *"ink the base does not have yet"* is another; the live scratch is the first, this
/// is the second, and a stroke moves from one to the other at pen-up.
///
/// **It allocates no pixel storage.** It retains an already-shown `UIImage` or `IOSurface` by
/// reference. Ordinary stroke and edit pictures stay windowed; a transformed group can be
/// canvas-sized because that is the existing Move latch being kept on screen until its base lands.
/// Its lifetime is governed by the installed-content revision below.
///
/// **Why a value type in `Views/` rather than state inside the view.** The picture and retirement
/// plan can be tested without loading `StrokeCanvasView`'s touch stack; the view retains and presents
/// the decisions made here.
struct UnlandedInk {

    /// A retained presentation of content not yet in the installed base. Contents keep their
    /// existing bitmap or surface storage; transformed groups also retain their shown placement.
    struct Picture {
        /// Identity, monotonic per view. Present so a test can say *which* picture without
        /// comparing bitmaps, and so the view can tell "the same held set" from "a set that happens
        /// to be the same length" when it decides whether to rebuild its layers.
        let id: Int
        /// The host's committed-content revision this ink is in. A base installed at this revision
        /// or later contains it, which is the whole of `retire(upTo:)`.
        fileprivate(set) var version: Int
        /// The picture's window in canvas points; transformed groups use the full canvas bounds.
        let windowRect: CGRect
        /// Display alpha. Ordinary additive scratch pictures preserve stroke opacity; replacement
        /// pictures have already applied it inside their pixels.
        let alpha: CGFloat
        /// Whether the picture *stands in for* the base inside its window rather than sitting over
        /// it — a vector eraser or an element edit. The base is punched out underneath, exactly as it
        /// is for a live one.
        enum Mode {
            case additive
            case localReplacement
            case celContent(CGPath)
        }
        let mode: Mode
        var replacesBase: Bool {
            if case .additive = mode { return false }
            return true
        }
        enum Contents {
            case image(UIImage)
            case surface(WindowSurfaceView.FrozenWindow)
            case transformedGroup(image: UIImage, canvasSize: CGSize, transform: CATransform3D,
                                  windows: [WindowSurfaceView.FrozenWindow])

            var ownsPlacement: Bool {
                if case .transformedGroup = self { return true }
                return false
            }

            /// A stroke's image is shown by `CanvasInk` (its level is made in `makeCanvasView`, where
            /// its rectangle is known), frozen windows hand their existing surfaces straight to Core
            /// Animation. Only a level past 0 is new pixels; no arm copies the picture itself.
            func makeView(level: Int) -> UIView {
                let view: UIView
                switch self {
                case .image(let image):
                    // The image itself until `makeCanvasView` places it (a level past 0 replaces it there).
                    let ink = UIImageView(image: image)
                    CanvasInk.configure(ink.layer)
                    return ink
                case .surface(let frozen):
                    view = UIView()
                    view.layer.contents = frozen.surface
                    view.layer.contentsScale = 1
                    view.layer.contentsGravity = .resize
                    view.layer.magnificationFilter = .nearest
                    view.layer.minificationFilter = WindowSurfaceView.minificationFilter(atLevel: level)
                    return view
                case .transformedGroup(let image, let canvasSize, let transform, let windows):
                    view = UIView(frame: CGRect(origin: .zero, size: canvasSize))
                    view.layer.transform = transform
                    let imageView = UIImageView(image: image)
                    imageView.frame = view.bounds
                    imageView.contentMode = .scaleToFill
                    imageView.isUserInteractionEnabled = false
                    imageView.layer.magnificationFilter = .nearest
                    imageView.layer.minificationFilter = .trilinear
                    view.addSubview(imageView)
                    for frozen in windows {
                        view.addSubview(frozen.makeView(level: level))
                    }
                }
                view.layer.magnificationFilter = .nearest
                view.layer.minificationFilter = .trilinear
                return view
            }
        }
        let contents: Contents
        /// **The elements whose ink this picture is**, in canvas order: the ids its commit appended to the canvas.
        /// Empty where the picture is not one run of appended elements (an eraser's window, an edit, a fill) — such
        /// a picture shows until a base retires it. With them, the picture is shown only while the document holds
        /// its ink (`inDocument`): an Undo of a held stroke takes it off the screen in the Undo's own turn, a Redo
        /// puts it back, and neither waits for a picture to be made.
        var ink: [UUID] = []

        /// The version of a picture no base retires: a stroke waiting for a Liquify lift, taken down by `remove(id:)`
        /// once it is written over the lift's pixels.
        static let landsByID = Int.max

        init(id: Int, version: Int, windowRect: CGRect, alpha: CGFloat,
             replacesBase: Bool, contents: Contents) {
            self.id = id
            self.version = version
            self.windowRect = windowRect
            self.alpha = alpha
            self.mode = replacesBase ? .localReplacement : .additive
            self.contents = contents
        }

        init(id: Int, version: Int, windowRect: CGRect, replacing footprint: CGPath, contents: Contents) {
            self.id = id
            self.version = version
            self.windowRect = windowRect
            self.alpha = 1
            self.mode = .celContent(footprint)
            self.contents = contents
        }

        func footprint(placement: CelContentPlacement) -> CGPath {
            if case .celContent(let path) = mode { return path }
            // A transformed group may extend beyond its origin rect. The full-canvas path is a
            // conservative clipping footprint; only replacement pictures contribute base holes.
            let local = CGPath(rect: windowRect, transform: nil)
            if contents.ownsPlacement { return local }
            return placement.ink?.mapped(local) ?? local
        }

        /// The wrapper has no pixel storage. Its mask lives in the common shown space, while old
        /// additive/eraser textures keep the same origin-anchored local pose they have always used.
        /// `level` is the box level ink is shown from where the held pictures are on screen
        /// (`CanvasInk.level(in:)`): a stroke's picture is shown from it, as the live stroke was.
        func makeCanvasView(size: CGSize, placement: CelContentPlacement, level: Int) -> UIView {
            let wrapper = UIView(frame: CGRect(origin: .zero, size: size))
            let image = contents.makeView(level: level)
            image.contentMode = .scaleToFill
            image.isUserInteractionEnabled = false
            let place = { (view: UIView) in
                if case .image(let picture) = contents, let ink = view as? UIImageView {
                    CanvasInk.show(picture, in: windowRect, level: level, on: ink)
                } else {
                    view.frame = windowRect
                }
            }
            if case .celContent = mode {
                place(image)
                wrapper.addSubview(image)
            }
            else if contents.ownsPlacement { wrapper.addSubview(image) }
            else {
                place(image)
                let local = UIView(frame: wrapper.bounds)
                local.layer.anchorPoint = .zero
                local.layer.position = .zero
                local.layer.transform = placement.ink?.layerTransform ?? CATransform3DIdentity
                local.addSubview(image)
                wrapper.addSubview(local)
            }
            wrapper.alpha = alpha
            wrapper.isUserInteractionEnabled = false
            return wrapper
        }

        init(id: Int, version: Int, windowRect: CGRect, alpha: CGFloat,
             replacesBase: Bool, image: UIImage) {
            self.init(id: id, version: version, windowRect: windowRect, alpha: alpha,
                      replacesBase: replacesBase, contents: .image(image))
        }
    }

    /// **What a picture made of a canvas holds of it** — the canvas, the host's committed-content revision, and the
    /// canvas's elements in order, by value (`VectorCanvas.elements` is copy-on-write: holding it costs a reference).
    /// A live pair whose picture holds a layer's committed ink (`LivePairCut.inkOnlyLayerIDs`) records one per such
    /// layer when it is minted; when it lands, the held ink up to `revision` is in it (`retire(upTo:)`), and until
    /// another lands, a change of that layer that is only held ink needs no new picture (`isTheWholeChange`).
    struct Basis<Element: Identifiable & Equatable> where Element.ID == UUID {
        let canvas: ObjectIdentifier
        let revision: Int
        let elements: [Element]
    }

    /// **In commit order, which is z-order.** Source-over of finished strokes in the order they were
    /// made is precisely what `VectorCanvas.renderLocalContent` does to a run of `.normal` paint
    /// strokes — each stroke flattened at its own opacity, then composited — so the screen and the
    /// base that replaces it are the same arithmetic rather than an approximation of it.
    private(set) var pictures: [Picture] = []

    var isEmpty: Bool { pictures.isEmpty }

    /// A held picture's visible part after newer replacements have covered it. A replacement's
    /// transparent pixels still remove earlier ink, so ordinary source-over stacking is not enough.
    struct VisiblePicture {
        let picture: Picture
        /// In canvas-local points; nil means the entire window remains visible.
        let clip: CGPath?

        func applyClip(to view: UIView) {
            guard let clip else {
                if view.layer.mask != nil { view.layer.mask = nil }
                return
            }
            var local = CGAffineTransform(translationX: -view.frame.minX,
                                          y: -view.frame.minY)
            let mask = (view.layer.mask as? CAShapeLayer) ?? {
                let created = CAShapeLayer()
                created.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
                view.layer.mask = created
                return created
            }()
            mask.frame = view.bounds
            mask.path = clip.copy(using: &local)
        }
    }

    struct DisplayPlan {
        let pictures: [VisiblePicture]
        /// A geometric union: overlapping replacement windows never cancel each other's hole.
        let baseHole: CGPath?
        /// What punches the held edit's own picture: the replacements newer than it (`displayPlan`'s `heldEdit`).
        var heldEditHole: CGPath? = nil
    }

    /// Walk newest to oldest, cutting every earlier picture under each newer replacement. The
    /// Core Graphics booleans are shared with selection composition; no pixel buffers are made.
    /// `covering` contains newer live replacement windows, which also cover held pictures.
    func displayPlan(covering: [CGRect] = []) -> DisplayPlan {
        displayPlan(placement: .identity, coveringPaths: covering.map { CGPath(rect: $0, transform: nil) })
    }

    ///
    /// `heldEdit` is a held edit's footprint (a Liquify's picture, drawn beneath every held picture). It covers the
    /// pictures that wait for a base — older than the edit, which shows their ink — but not those that land by their
    /// own write (`Picture.landsByID`): strokes drawn while the edit's lift computes, newer than it. Those, and the live
    /// window, punch the edit's picture instead (`DisplayPlan.heldEditHole`).
    func displayPlan(placement: CelContentPlacement, coveringPaths: [CGPath], heldEdit: CGPath? = nil) -> DisplayPlan {
        func union(_ a: CGPath?, _ b: CGPath) -> CGPath? {
            guard !b.isEmpty else { return a }
            return a.map { $0.union(b, using: .winding) } ?? b
        }
        var newer: CGPath?
        for path in coveringPaths { newer = union(newer, path) }
        var visible: [VisiblePicture] = []
        for picture in pictures.reversed() {
            let footprint = picture.footprint(placement: placement)
            let covered = picture.version == Picture.landsByID ? newer : heldEdit.map { union(newer, $0) } ?? newer
            let clip: CGPath?
            if let covered, footprint.boundingBoxOfPath.intersects(covered.boundingBoxOfPath) {
                clip = footprint.subtracting(covered, using: .winding)
            } else { clip = nil }
            visible.append(VisiblePicture(picture: picture, clip: clip))
            if picture.replacesBase { newer = union(newer, footprint) }
        }
        return DisplayPlan(pictures: visible.reversed(), baseHole: heldEdit.map { union(newer, $0) } ?? newer,
                           heldEditHole: heldEdit == nil ? nil : newer)
    }

    /// **The pictures whose ink the document holds now** — `holds` answers whether an element is in the canvas. A
    /// picture of a stroke an Undo took out is not drawn, and is kept: a Redo shows it again at once. A picture with
    /// no known ink (`Picture.ink` empty) always shows. The held set itself is unchanged; only a base retires.
    ///
    /// **An element an edit rewrote under new ids is still held** (`heirs`): the eraser's Cut and Erase, To Cross and a
    /// lasso's split leave a stroke's ink as pieces with fresh ids, and the stroke's picture is that ink until the
    /// pieces' own picture lands — a base, which retires it. Read by id alone, the rest of a just-drawn stroke left the
    /// screen at the eraser's lift and came back with the next base (BUGS, "Held stroke cut by the eraser").
    func inDocument(_ holds: (UUID) -> Bool) -> UnlandedInk {
        var shown = self
        shown.pictures.removeAll { picture in
            !picture.ink.allSatisfy { id in holds(id) || heirs[id]?.contains(where: holds) == true }
        }
        return shown
    }

    /// **The ids a held picture's ink is in now, where an edit rewrote it** — keyed by an id of some picture's `ink`,
    /// the elements that took its place. Values only; kept only while a picture names the key.
    private(set) var heirs: [UUID: Set<UUID>] = [:]

    /// **The document changed: `departed` left it and `arrived` came in, in one step** — what a held picture's ink is
    /// in from now on. Ink that left with nothing arriving was taken out (an Undo), and stays gone; ink that left while
    /// others arrived was rewritten (a cut, a split), and lives on in what arrived. An Undo of the rewrite brings the
    /// original back, and it is that again. Conservative by design: an unrelated arrival in the same step keeps a
    /// picture up until a base retires it, which is how every held picture behaved before `inDocument`.
    mutating func documentChanged(departed: Set<UUID>, arrived: Set<UUID>) {
        let named = Set(pictures.lazy.flatMap(\.ink))
        heirs = heirs.filter { named.contains($0.key) }
        guard !departed.isEmpty, !arrived.isEmpty else { return }
        for id in named {
            let lineage = heirs[id] ?? [id]
            guard !lineage.isDisjoint(with: departed) else { continue }
            heirs[id] = lineage.subtracting(departed).union(arrived)
        }
    }

    /// **Whether the held ink is the whole of what changed on a canvas since a picture of it** — `elements` (the
    /// canvas's elements now) are `basis.elements`, unchanged by value, with the ink of the held pictures newer than
    /// the basis appended, in order, each either there whole or undone whole. Then the picture under the held ink, and
    /// the held ink the document holds (`inDocument`), are the layer exactly, and no new picture of it is needed: a
    /// stroke, its Undo and its Redo are answered by the held ink alone. An element changed in place (same id), and a
    /// newer picture that is not appended ink (a replacement, or no known ink), are changes only a new picture shows.
    func isTheWholeChange<Element>(to elements: [Element], since basis: Basis<Element>) -> Bool {
        let held = basis.elements.count
        guard elements.count >= held,
              elements.count == held ? elements == basis.elements : elements.prefix(held).elementsEqual(basis.elements)
        else { return false }
        var tail = elements.dropFirst(held).map(\.id)[...]
        for picture in pictures where picture.version > basis.revision {
            guard !picture.ink.isEmpty, !picture.replacesBase else { return false }
            if tail.starts(with: picture.ink) { tail = tail.dropFirst(picture.ink.count) }
        }
        return tail.isEmpty
    }

    /// Every finished window survives until a base containing it lands. In particular, a second
    /// replacement can be disjoint from the first; retaining only the newer one loses visible ink.
    mutating func hold(_ picture: Picture) {
        pictures.append(picture)
    }

    /// Swaps a held picture's pixels in place (same id and version) when its newer render lands. A
    /// picture a base has already retired is gone, and the swap does nothing.
    @discardableResult
    mutating func replace(id: Int, window: CGRect, footprint: CGPath, image: UIImage) -> Bool {
        guard let at = pictures.firstIndex(where: { $0.id == id }) else { return false }
        pictures[at] = Picture(id: id, version: pictures[at].version, windowRect: window,
                               replacing: footprint, contents: .image(image))
        return true
    }

    /// **A base rasterized at `version` has been installed, so everything it contains stops being
    /// un-landed.** `<=` rather than `==`: renders are dispatched per commit onto one serial queue
    /// and a later one is a superset, so a base can arrive that covers several held pictures at once
    /// — which is exactly what happens when an artist finishes two strokes inside one render.
    mutating func retire(upTo version: Int) {
        pictures.removeAll { $0.version <= version }
    }

    /// **The picture `id`, held to `Picture.landsByID`, has been written into a vector cel** — and is in the document at
    /// `version`, which the cel's next base shows: it waits for that base from now on, as any vector stroke's picture does.
    mutating func awaitBase(id: Int, version: Int) {
        guard let at = pictures.firstIndex(where: { $0.id == id }) else { return }
        pictures[at].version = version
    }

    /// Takes down the picture `id`, held to `Picture.landsByID`, when what it shows has been written.
    mutating func remove(id: Int) {
        pictures.removeAll { $0.id == id }
    }

    /// **Nothing held is about this canvas any more.** Four callers, and each is a case where the
    /// base slot stops being a picture of the same list: the view is handed a different
    /// `VectorCanvas` (a layer, cel or frame change), the base becomes a derived in-between frame,
    /// the composite takes over drawing this layer, or a lasso move latches its float over the
    /// whole layer.
    mutating func removeAll() {
        pictures.removeAll()
    }
}
