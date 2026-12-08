import UIKit
import CryptoKit

// MARK: - The bake key (RENDER.md §3.3)
//
// One key names the pixels of one frame: the resolved tree, one `LayerContentVersion` per leaf, the
// resolved mask stacks, the buffer size, the paper and the knob — everything `CanvasView.SandwichKey`
// carries except `activeLayerIndex` (which decides where the tree is *cut*, not what it composites to)
// and `frame`, plus the inputs a persistent store needs. **Leaving `frame` out is the whole design,
// not a saving**: a
// nine-frame hold is one `Cel`, so every frame of it has byte-identical leaf versions and an
// identical tree, and leaving `frame` out is what makes those nine frames resolve to one file.
// `frame` reaches no pixel; the compositor reads it only to rebuild sub-requests
// (`Compositor.swift`, `MaskResolver.swift`). Putting it back would multiply the store by the
// length of every hold in the document.
//
// ## Why this file hand-writes an encoder instead of using `Hashable`
//
// **`LayerContentVersion.hash(into:)` deliberately omits `effect`.** Its own doc comment argues the
// point and is correct for its own purpose — *"Hashing is allowed to collide; equality is what
// decides a cache hit"* — because every in-memory cache in this app compares `==` after the bucket
// lookup, so a collision costs one compare. `InterpolatedCelIdentity.hash(into:)` omits five
// fields for the same reason and with the same justification.
//
// **A content-addressed disk store has no second chance.** The filename *is* the digest; there is
// no stored key to compare against and nothing to fall back on. A digest that omitted `effect`
// would resolve two frames differing only in a layer's grade to one file, and the store would then
// serve the wrong picture with no error anywhere — a green suite and a wrong canvas. So nothing
// here goes through `hashValue`, `Hasher`, or any `Hashable` conformance (`Hasher` is seeded per
// process and could not name a file even if it were complete). Every field is walked by hand.
//
// Three rules make the walk safe, and they are worth more than any test in
// `FrameBakeKeyLogicTests`:
//
// 1. **No `default:` clause anywhere below.** Every switch is exhaustive over its enum, so adding
//    an `Effect` case or a `BlendMode` tomorrow is a *compile error* here rather than a silent
//    digest collision. That is the durable half of the guarantee.
// 2. **A discriminator byte per enum case and a length prefix per collection**, so no two distinct
//    keys can concatenate to the same byte string. Without them `["ab"] + ["c"]` and `["a"] + ["bc"]`
//    are one encoding.
// 3. **Fixed-width, fixed-endian scalars.** Floats go in as their `bitPattern` little-endian;
//    owner `UUID` values as their 16 bytes (never a reusable object address).

/// A type that can name itself to the bake key — the seam for `LayerContentVersion.derived`, which
/// is an `AnyHashable` this file cannot switch over.
///
/// Nothing in the app conforms yet. `DerivedCelContent`'s identities (today
/// `InterpolatedCelIdentity`, tomorrow a pose key) are the intended conformers; until one exists,
/// `BakeKeyEncoder.derived(_:)` falls back to reflection and says so.
protocol BakeKeyEncodable {
    func encodeForBakeKey(into encoder: inout BakeKeyEncoder)
}

/// A canonical byte encoder — append-only, no dictionaries, no reflection except at the one seam
/// named above.
///
/// Little-endian throughout, chosen once here rather than per call site: every device this ships to
/// is little-endian, and a file written on one and read on another would otherwise disagree about
/// a `bitPattern` without disagreeing about anything visible.
struct BakeKeyEncoder {

    private(set) var bytes = Data()

    // MARK: Scalars

    /// A one-byte tag. Every optional, every enum case and every structural boundary emits one.
    mutating func tag(_ value: UInt8) { bytes.append(value) }

    mutating func u16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
    mutating func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
    mutating func u64(_ value: UInt64) { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }

    /// `Int` as a fixed 64 bits, so a 32-bit build and a 64-bit build agree.
    mutating func int(_ value: Int) { u64(UInt64(bitPattern: Int64(value))) }

    mutating func bool(_ value: Bool) { tag(value ? 1 : 0) }

    /// **By bit pattern, never by description.** `0.1 + 0.2` and `0.3` are different pictures to a
    /// shader and different bit patterns here, which is the behaviour wanted; `-0.0` and `0.0`
    /// differ too, which costs at worst a re-bake and never a wrong picture.
    mutating func double(_ value: Double) { u64(value.bitPattern) }
    mutating func float(_ value: Float) { u32(value.bitPattern) }
    mutating func cgFloat(_ value: CGFloat) { double(Double(value)) }

    /// Length-prefixed UTF-8 — see rule 2 in this file's header.
    mutating func string(_ value: String) {
        let utf8 = Array(value.utf8)
        u64(UInt64(utf8.count))
        bytes.append(contentsOf: utf8)
    }

    mutating func uuid(_ value: UUID) { withUnsafeBytes(of: value.uuid) { bytes.append(contentsOf: $0) } }

    // MARK: Structure

    /// A length prefix. Every collection emits one before its elements.
    mutating func count(_ value: Int) { int(value) }

    /// `nil` is one byte; a value is one byte and then itself.
    mutating func optional<T>(_ value: T?, _ encode: (inout BakeKeyEncoder, T) -> Void) {
        guard let value else { return tag(0) }
        tag(1)
        encode(&self, value)
    }

    mutating func array<T>(_ values: [T], _ encode: (inout BakeKeyEncoder, T) -> Void) {
        count(values.count)
        for value in values { encode(&self, value) }
    }

    // MARK: Geometry and colour

    mutating func size(_ value: CGSize) { cgFloat(value.width); cgFloat(value.height) }

    mutating func rect(_ value: CGRect) {
        cgFloat(value.origin.x); cgFloat(value.origin.y)
        cgFloat(value.size.width); cgFloat(value.size.height)
    }

    /// **The resolved colour, not the model's `Color`.** `CanvasView.SandwichKey` deliberately carries the
    /// model's `Color` and its visibility flag rather than the resolved `RenderBackground`, on the
    /// grounds that resolving through `PixelOps.uiColor` is one more thing that could make two equal
    /// states compare unequal. That argument is about a live in-memory cache being *missed*. Here
    /// the question is which bytes were written, so the key names the colour that reached them.
    mutating func color(_ value: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if value.getRed(&r, green: &g, blue: &b, alpha: &a) {
            tag(1)
        } else {
            // A colour outside an RGB space (a pattern, or a device-gray built by hand) cannot be
            // read as four components. Name it by its description rather than silently encoding
            // four zeros, which would make every such colour one key.
            tag(0)
            string(String(describing: value))
            return
        }
        cgFloat(r); cgFloat(g); cgFloat(b); cgFloat(a)
    }

    // MARK: The one reflective seam

    /// `LayerContentVersion.derived`, which is an `AnyHashable` by design — the *derivation* owns
    /// the enumeration (`FrozenCel.Identity.derived` says so) and neither this file nor that one
    /// should have to learn the list.
    ///
    /// **Its `hashValue` is unusable here for this file's whole reason**, and the live example is
    /// exact: `InterpolatedCelIdentity.hash(into:)` omits `spacing`, `groups`, `guides` and
    /// `thicknessFade` while its synthesized `==` includes them. So conform the identity to
    /// `BakeKeyEncodable` and it is named field by field; until something does, fall back to
    /// `String(reflecting:)`, which is `Mirror`-based and therefore walks **every stored property**
    /// recursively rather than the subset the hash chose. The fallback's weakness is unordered
    /// members (a `Set` prints in hash order, which is per-process), and that direction is safe: it
    /// can produce two descriptions for one value — a re-bake — never one description for two.
    mutating func derived(_ value: AnyHashable?) {
        guard let value else { return tag(0) }
        if let encodable = value.base as? BakeKeyEncodable {
            tag(1)
            string(String(reflecting: type(of: value.base)))
            encodable.encodeForBakeKey(into: &self)
        } else {
            tag(2)
            string(String(reflecting: type(of: value.base)))
            string(String(reflecting: value.base))
        }
    }
}

// MARK: - The key

/// What names one frame's pixels on disk. RENDER.md §3.3.
///
/// Build it from a `FrameRecipe` — which already carries the resolved tree, the leaf versions, the
/// mask stacks, the render size, the paper and the quality — plus the resolution, backend and
/// store format version. Mask tuning and colour keys are in the recipe’s mask values.
struct FrameBakeKey: Hashable {

    /// SHA-256 of the canonical encoding — 32 bytes.
    let digest: Data

    /// The filename: 64 lowercase hex characters, no extension of its own kind. Content-addressed,
    /// so two frames of one hold are one file and a frame a change did not reach keeps the file it
    /// had (RENDER §2.16).
    var fileName: String { digest.map { String(format: "%02x", $0) }.joined() }

    init(recipe: FrameRecipe,
         renderResolution: RenderResolution,
         backend: CompositorBackend = Compositor.backend,
         formatVersion: UInt16 = FrameBakeStore.formatVersion) {
        let bytes = Self.canonicalBytes(recipe: recipe,
                                        renderResolution: renderResolution,
                                        backend: backend,
                                        formatVersion: formatVersion)
        digest = Data(SHA256.hash(data: bytes))
    }

    /// For a store reading a header back: the digest it found, as a key to compare against.
    init(rawDigest: Data) { digest = rawDigest }

    /// The bytes the digest is taken over. Exposed so a test can assert determinism over the
    /// encoding itself rather than only over its hash, and so a future divergence can be diffed.
    ///
    /// **`frame` is not in here.** See this file's header; it is the design.
    ///
    /// `drawsHere`, when given, names the leaves that reach one tile (`FrameTileKeys`): any other leaf is
    /// written as drawing nothing there, so a tile no edit reached keeps its bytes whatever moved elsewhere.
    static func canonicalBytes(recipe: FrameRecipe,
                               renderResolution: RenderResolution,
                               backend: CompositorBackend,
                               formatVersion: UInt16,
                               drawsHere: ((Int) -> Bool)? = nil) -> Data {
        var e = BakeKeyEncoder()
        // A version byte for the *encoding*, distinct from the store's file format version: changing
        // how a field is written must invalidate every digest even if the file layout is unchanged.
        e.tag(0x04)
        e.u16(formatVersion)

        // The buffer. `FrameRecipe.canvasSize` is a `RenderSizing` already applied and rounded to
        // whole pixels, so it is the real extent — and canvas *padding* is already folded into it
        // twice over: `CanvasManager.canvasSize` includes the margin, and the margin's only reach
        // into any pixel is `RenderBackground.rect`, encoded below. `renderResolution` is *not*
        // implied by it, which is why it is a parameter: `.native` sizing ignores the knob outright,
        // and under `.liveComposite` two different knob positions can round to one size on a small
        // enough canvas.
        e.size(recipe.canvasSize)
        e.tag(renderResolution.bakeKeyTag)
        e.tag(recipe.quality.bakeKeyTag)

        // The backend is a process setting; per-mask tuning is encoded with its mask below.
        e.tag(backend.bakeKeyTag)

        // The paper, which is an input to the picture since EFFECT_BACKDROP §6 step 3 — and the only
        // route canvas padding takes into a composited pixel (`canvasBackground(renderedInto:)`
        // insets this rect by the padding). Nil is "paper hidden", which is a different picture from
        // white and not the same key.
        e.optional(recipe.background) { e, background in
            e.color(background.color)
            e.rect(background.rect)
        }

        e.encode(tree: recipe.tree)
        e.array(Array(recipe.leaves.enumerated())) { e, leaf in
            // A third state beside absent (0) and present (1): present in the frame, nothing in this tile.
            if leaf.element != nil, let drawsHere, !drawsHere(leaf.offset) { return e.tag(2) }
            e.encode(leaf: leaf.element)
        }

        // A dictionary has no order, so it is sorted into one before it is encoded — by source kind
        // and then by the id's bytes. Two documents whose mask stacks differ only in dictionary
        // layout must not be two keys.
        let stacks = recipe.maskStacks.sorted { $0.key.bakeKeySortOrder < $1.key.bakeKeySortOrder }
        e.count(stacks.count)
        for (source, nodes) in stacks {
            e.encode(maskSource: source)
            e.encode(tree: nodes)
        }
        return e.bytes
    }
}

// MARK: - The key of one tile (PERFORMANCE §39.3 win 2)

/// **Where a cel paints** — a bound proven to contain every pixel it draws, nothing at all, or not known.
nonisolated enum PaintedExtent: Equatable {
    case nothing
    case within(CGRect)
    case unknown
}

extension PixelOps.FrozenCel {
    /// **Where this cel paints in a frame of `frameSize` pixels** — only for a cel that shows its vector
    /// tier alone (no derivation, pose, display, raster or baked tier: those are `.unknown`), its ink drawn
    /// across the frame as `rasterizeUncached` draws it, grown by a resample's reach and two pixels.
    func paintedExtent(inFrameOf frameSize: CGSize) -> PaintedExtent {
        guard let vector = vectorAlone else { return .unknown }
        return framed(vector.paintedExtent, inFrameOf: frameSize)
    }

    /// **Where this cel paints differently from `older` in a frame of `frameSize` pixels** — the vector diff
    /// (`VectorCanvas.Frozen.changedInk`) framed as `paintedExtent` frames ink, for two cels that each show
    /// their vector tier alone at one size; `.unknown` otherwise. What the live pair repairs (`LivePairRepair`).
    func changedExtent(since older: PixelOps.FrozenCel, inFrameOf frameSize: CGSize) -> PaintedExtent {
        guard let vector = vectorAlone, let before = older.vectorAlone, size == older.size else { return .unknown }
        return framed(vector.changedInk(since: before), inFrameOf: frameSize)
    }

    /// The vector tier, for a cel that shows it alone (no derivation, pose, display, raster or baked tier).
    private var vectorAlone: VectorCanvas.Frozen? {
        guard derived == nil, display == nil, bakedImage == nil, strokesImage == nil, pose == nil,
              size.width > 0, size.height > 0 else { return nil }
        return vector
    }

    /// Ink in the cel's points drawn across the frame as `rasterizeUncached` draws it, grown by a resample's
    /// reach and two pixels.
    private func framed(_ extent: PaintedExtent, inFrameOf frameSize: CGSize) -> PaintedExtent {
        guard case .within(let ink) = extent else { return extent }
        let sx = frameSize.width / size.width, sy = frameSize.height / size.height
        let reach = 2 + 2 * max(1, sx, sy)
        return .within(CGRect(x: ink.minX * sx, y: ink.minY * sy, width: ink.width * sx, height: ink.height * sy)
            .insetBy(dx: -reach, dy: -reach).integral)
    }
}

/// **The bake key of each tile of a frame's file** — PERFORMANCE §39.3 win 2: a tile whose key a stored file
/// already holds is that file's tile, byte for byte, and is copied rather than composited. One digest a tile, in
/// `BakeFile`'s directory order (the full level row by row, then the half level).
///
/// A full-level tile's key is the frame's key (`FrameBakeKey.canonicalBytes`) with every leaf that cannot
/// reach the tile written as drawing nothing there, and the tile's place. A leaf may be left out only where
/// leaving it out cannot change a pixel of the tile: a vector-only cel (`paintedExtent`) whose own node draws
/// it plainly — normal blend, no effect — and whose ink misses the tile. Every other leaf is in every tile's
/// key. Where every effect in the tree reads only its own pixel the ink is taken as it is and tiles are cut
/// both ways; otherwise the ink reaches the tree's apron up and down (the summed vertical reach of every
/// effect and mask, `StripedCompositor.apron`) and **the whole width of the frame**, since no effect states a
/// sideways reach — and tiles are made a whole row at a time, as strips are. A half-level tile is the box
/// filter of the full tiles under it, so its key is theirs.
nonisolated struct FrameTileKeys: Equatable {
    let digests: [Data]
    /// Whether a tile may be made with a window cut across as well as down: every effect is pointwise.
    let cutsColumns: Bool
    /// `StripedCompositor.apron` of the frame: the rows of context a window needs above and below.
    let apron: Int

    init(recipe: FrameRecipe, renderResolution: RenderResolution,
         backend: CompositorBackend = Compositor.backend,
         formatVersion: UInt16 = FrameBakeStore.formatVersion) {
        let width = Int(recipe.canvasSize.width.rounded()), height = Int(recipe.canvasSize.height.rounded())
        let header = BakeFile.Header(fullWidth: max(1, width), fullHeight: max(1, height), digest: Data(count: 32))
        let apron = StripedCompositor.apron(of: recipe.tree, maskStacks: recipe.maskStacks, frameSize: (width, height))
        let cutsColumns = Self.effects(recipe).allSatisfy(\.readsOnlyItsOwnPixel)
        let plain = Self.plainlyDrawnLeaves(recipe)
        let reach: [CGRect?] = recipe.leaves.enumerated().map { index, leaf in
            // nil: reaches every tile. `.null`: reaches none.
            guard plain.contains(index), case .cel(let cel)? = leaf?.content else { return nil }
            switch cel.paintedExtent(inFrameOf: recipe.canvasSize) {
            case .nothing: return .null
            case .within(let ink):
                return cutsColumns ? ink : CGRect(x: 0, y: ink.minY - CGFloat(apron), width: CGFloat(width),
                                                  height: ink.height + 2 * CGFloat(apron))
            case .unknown: return nil
            }
        }
        var setBytes: [[Bool]: Data] = [:]
        var digests: [Data] = []
        digests.reserveCapacity(header.tileCount(of: .full) + header.tileCount(of: .half))
        for tile in 0..<header.tileCount(of: .full) {
            let r = header.tileRect(tile, of: .full)
            let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
            let here = reach.map { $0.map { $0.intersects(rect) } ?? true }
            if setBytes[here] == nil {
                setBytes[here] = FrameBakeKey.canonicalBytes(recipe: recipe, renderResolution: renderResolution,
                                                             backend: backend, formatVersion: formatVersion,
                                                             drawsHere: { here[$0] })
            }
            var e = BakeKeyEncoder()
            e.tag(0x50)
            e.array(Array(setBytes[here]!)) { $0.tag($1) }
            e.int(r.x); e.int(r.y); e.int(r.width); e.int(r.height)
            digests.append(Data(SHA256.hash(data: e.bytes)))
        }
        for tile in 0..<header.tileCount(of: .half) {
            let r = header.tileRect(tile, of: .half)
            var e = BakeKeyEncoder()
            e.tag(0x51)
            e.int(r.x); e.int(r.y); e.int(r.width); e.int(r.height)
            e.array(header.fullTiles(under: tile)) { e, child in e.array(Array(digests[child])) { $0.tag($1) } }
            digests.append(Data(SHA256.hash(data: e.bytes)))
        }
        self.digests = digests
        self.apron = apron
        self.cutsColumns = cutsColumns
    }

    /// Every effect the frame applies, in its tree and its masks' stacks.
    static func effects(_ recipe: FrameRecipe) -> [Effect] {
        var found: [Effect] = []
        func walk(_ nodes: [RenderNode]) {
            for node in nodes {
                if let effect = node.effect { found.append(effect) }
                if case .node(_, let inputs) = node.content { inputs.forEach(walk) }
            }
        }
        walk(recipe.tree)
        recipe.maskStacks.values.forEach(walk)
        return found
    }

    /// The leaves every node drawing them draws plainly — normal blend, no effect — at the root, in a folder
    /// or in a mask's stack. A leaf one node draws otherwise is in every tile's key.
    static func plainlyDrawnLeaves(_ recipe: FrameRecipe) -> Set<Int> {
        var plain: Set<Int> = [], other: Set<Int> = []
        func walk(_ nodes: [RenderNode]) {
            for node in nodes {
                switch node.content {
                case .leaf(let index):
                    if node.blendMode == .normal, node.effect == nil { plain.insert(index) } else { other.insert(index) }
                case .node(_, let inputs):
                    inputs.forEach(walk)
                }
            }
        }
        walk(recipe.tree)
        recipe.maskStacks.values.forEach(walk)
        return plain.subtracting(other)
    }
}

// MARK: - Walking the tree
//
// Every switch below is exhaustive with **no `default:`**, which is what turns a new enum case into
// a compile error here instead of a collision on disk.

private extension BakeKeyEncoder {

    mutating func encode(tree: [RenderNode]) {
        array(tree) { e, node in e.encode(node: node) }
    }

    mutating func encode(node: RenderNode) {
        uuid(node.id)
        double(node.opacity)
        bool(node.isVisible)
        tag(node.blendMode.bakeKeyTag)
        bool(node.isIsolated)
        array(node.masks) { e, mask in e.encode(mask: mask) }
        // **The folder grade.** RENDER §3.3 puts the resolved tree in the key precisely because no
        // `LayerContentVersion` carries a *node's* effect — nothing indexed by layer could.
        optional(node.effect) { e, effect in e.encode(effect: effect) }
        switch node.content {
        case .leaf(let layerIndex):
            tag(0x10)
            int(layerIndex)
        case .node(let op, let inputs):
            tag(0x11)
            switch op {
            case .stack:
                tag(0x20)
            case .mix(let mode):
                tag(0x21)
                tag(mode.bakeKeyTag)
            }
            count(inputs.count)
            for slot in inputs { encode(tree: slot) }
        }
    }

    /// §6.2's mask, including the implicit clip-to-below one — `CanvasManager.renderNodes` resolves
    /// `.clipToBelow` into an ordinary `AlphaMask` whose source is the entry beneath, so it arrives
    /// here as a mask like any other and needs no case of its own.
    mutating func encode(mask: AlphaMask) {
        array(mask.sources) { e, source in e.encode(maskSource: source) }
        bool(mask.isEnabled)
        bool(mask.invert)
        float(mask.threshold); float(mask.antialiasHalfWidth)
        array(mask.colours) { e, key in
            e.encode(codableColor: key.from); e.double(key.tolerance); e.double(key.softness)
        }
    }

    mutating func encode(maskSource: MaskSource) {
        switch maskSource {
        case .layer(let id):  tag(0x30); uuid(id)
        case .folder(let id): tag(0x31); uuid(id)
        case .ink(let id):    tag(0x32); uuid(id)
        }
    }

    mutating func encode(leaf: LeafSnapshot?) {
        guard let leaf else { return tag(0) }
        tag(1)
        encode(version: leaf.version)
        switch leaf.content {
        case .none:
            // A real state, not an absence: §4.4's grading layer holds no pixels and still
            // contributes. `LeafSnapshot`'s own doc argues it.
            tag(0x40)
        case .some(.solid(let color)):
            tag(0x41)
            double(color.r); double(color.g); double(color.b); double(color.a)
        case .some(.cel):
            // `PixelOps.FrozenCel` is named entirely by the `LayerContentVersion` just encoded —
            // the two carry the same identity fields — so there is nothing further to say about it
            // that would not be said twice.
            tag(0x42)
        }
    }

    /// **`effect` is in here, and it is the field a digest built out of `Hashable` would have
    /// dropped.** `LayerContentVersion.hash(into:)` skips it on purpose (see this file's header);
    /// equality does not, and a digest stands in for equality.
    ///
    /// **MEASURED redundant, and kept anyway.** Deleting this one line leaves the whole suite green,
    /// because a leaf carrying a grade is also a `RenderNode` in the encoded tree carrying the same
    /// resolved grade — `leafSnapshots` and `renderNodes` read the same `layerEffect(atFrame:)` and
    /// say so in each other's comments. The *folder's* grade is the one this key would lose without
    /// the tree, and dropping `encode(node:)`'s effect line is what turns
    /// `testAFoldersGradeMovesTheDigest` red. This line stays because RENDER §3.3 names both lists
    /// and because the coupling that makes it redundant is two accessors agreeing, not a structural
    /// guarantee: the day a leaf's grade is resolved somewhere the tree derivation does not see, the
    /// redundancy is the only thing standing between that and a wrong picture on disk.
    mutating func encode(version: LayerContentVersion) {
        uuid(version.celID)
        uuid(version.raster)
        int(version.rasterVersion)
        optional(version.vector) { e, v in e.uuid(v) }
        int(version.vectorVersion)
        optional(version.bakedImage) { e, v in e.uuid(v) }
        optional(version.valueFill) { e, fill in
            e.uuid(fill.color.id)
            e.string(fill.color.hex)
        }
        optional(version.effect) { e, effect in e.encode(effect: effect) }
        // **KEYFRAMES §4.4's container pose, and it is the one field on this key that the "no
        // `default:`" rule could never have caught.** Rule 1 in this file's header turns a new *enum
        // case* into a compile error; a new *stored property* on `LayerContentVersion` is not a
        // compile error anywhere, and this walk would simply stop naming it. A raster leaf under a
        // transformation layer carries the pose here and nowhere else in this digest — the tree
        // carries no pose by design (`renderTreeAndPoses` says why) and `derived` is nil for a cel
        // with no vector tier — so omitting it resolves every frame of a move to one file on disk and
        // the store serves the first frame's pixels for all of them, with no error anywhere.
        // `TransformLayerLogicTests.testTheBakeDigestMovesWithAContainerPose` is the pin.
        optional(version.pose) { e, pose in e.array(pose) { e, value in e.cgFloat(value) } }
        derived(version.derived)
    }
}

// MARK: - Effects
//
// Twenty-one cases and their payload fields, by hand. Adding a twenty-second without touching this
// switch does not compile, which is the point.

private extension BakeKeyEncoder {

    mutating func encode(effect: Effect) {
        switch effect {
        case .levels(let p):
            tag(0x50)
            double(p.inputBlack); double(p.inputWhite); double(p.gamma)
            double(p.outputBlack); double(p.outputWhite)
        case .curves(let p):
            tag(0x51)
            array(p.points) { e, point in e.double(point.x); e.double(point.y) }
        case .brightnessContrast(let p):
            tag(0x52)
            double(p.brightness); double(p.contrast)
        case .hsvShift(let p):
            tag(0x53)
            double(p.hueDegrees); double(p.saturation); double(p.value)
            // TODO (60). `colorize` changes what the three numbers above MEAN (an absolute target
            // instead of a relative shift) without changing any of them, so two frames differing only
            // in this flag would otherwise digest identically and collide in the disk-backed frame
            // store — `Bloom.color`'s own comment two cases below names the exact failure this guards.
            bool(p.colorize)
            // TODO 19. The model changes what the same three numbers do (HSL's lightness is not HSV's
            // value), so two frames differing only here must not share a key.
            string(p.colorModel.rawValue)
        case .gradientMap(let p):
            tag(0x54)
            array(p.stops) { e, stop in
                e.double(stop.position)
                e.encode(codableColor: stop.color)
            }
            double(p.mix)
        case .chromaticAberration(let p):
            tag(0x55)
            double(p.offsetX); double(p.offsetY)
        case .posterize(let p):
            tag(0x56)
            int(p.levels)
            switch p.screen {
            case .none:     tag(0x60)
            case .ordered:  tag(0x61)
            case .halftone: tag(0x62)
            }
            double(p.screenStrength)
        case .noise(let p):
            tag(0x57)
            double(p.amount); bool(p.isMonochrome); u32(p.seed)
        case .blur(let p):
            tag(0x58)
            double(p.radius); double(p.angleDegrees); bool(p.isDirectional)
        case .bloom(let p):
            tag(0x59)
            double(p.threshold); double(p.radius); double(p.intensity)
            encode(effectInput: p.input)
            // TODO (60). Without this the disk-backed frame store (RENDER.md §3.3) would collide two
            // frames differing only in the glow's tint onto one file — the exact failure this file's
            // own header warns about, "a green suite and a wrong canvas" — and did: an early build of
            // this feature left `color` out of the key, and a cold-start XCUITest driving the real
            // swatch (not just the model) was what caught it; the byte-level kernel tests never
            // touch this cache at all, so they stayed green throughout.
            encode(codableColor: p.color)
        case .sobel(let p):
            // TODO (60): `gain` is the one field now, encoded like any other Double below — the tag
            // alone was the whole encoding when the struct was empty, which is no longer true.
            tag(0x5A)
            double(p.gain)
        case .sharpen(let p):
            tag(0x5B)
            double(p.radius); double(p.amount)
        case .outline(let p):
            tag(0x5C)
            double(p.width)
            encode(codableColor: p.color)
            double(p.threshold)
        case .recolor(let p):
            tag(0x5D)
            array(p.entries) { e, entry in
                e.encode(codableColor: entry.from)
                e.encode(codableColor: entry.to)
                e.double(entry.tolerance)
                e.double(entry.softness)
            }
            bool(p.preserveShading)
        case .crtScreen(let p):
            tag(0x5E)
            double(p.scanlines)
            double(p.scanlinePeriod)
            double(p.apertureMask)
            double(p.curvature)
            double(p.vignette)
            double(p.aberration)
        case .duplicateOffset(let p):
            // TODO (61) stage 6: the five scalars the box writes, the region, the mode, the opacity
            // and the colour — every field, because two frames differing in any one of them are two
            // pictures, and the disk-backed store collides anything this leaves out onto one file
            // (`Bloom.color`'s comment above is the failure, found live).
            tag(0x5F)
            double(p.offsetX); double(p.offsetY)
            double(p.scaleX); double(p.scaleY)
            double(p.rotationDegrees)
            tag(p.region == .rim ? 0x65 : 0x66)
            tag(p.blendMode.bakeKeyTag)
            double(p.opacity)
            encode(codableColor: p.color)
        case .glare(let p):
            // TODO (63): every field, whatever `type` is — a field a type does not read is still a
            // field the artist can key, and this file's own header names the failure of leaving one
            // out. `type` first, so two Glares differing only in type never collide even when every
            // number happens to match.
            tag(0x67)
            switch p.type {
            case .streaks:    tag(0x68)
            case .simpleStar: tag(0x69)
            case .fogGlow:    tag(0x6A)
            }
            double(p.threshold); double(p.intensity)
            int(p.streaks); double(p.angleOffset); double(p.fade); double(p.length)
            bool(p.rotate45); double(p.size)
        case .colorWheels(let p):
            // TODO (63): all sixteen, positionally — four wheels in a fixed order, four fields each.
            // A wheel whose dot is at the centre still writes its hue, because a hue is a value the
            // artist can key and the next frame may read it at a saturation that is not zero; this
            // file's own header names the failure of leaving any field out.
            tag(0x6B)
            for wheel in [p.shadows, p.midtones, p.highlights, p.global] {
                double(wheel.hue); double(wheel.saturation)
                double(wheel.luminance); double(wheel.strength)
            }
        case .lensBlur(let p):
            // TODO (74): every field. `blades` reshapes the sample set and `input` decides the
            // sub-walk, so two frames differing in either are two pictures with every number equal.
            tag(0x6C)
            double(p.radius); int(p.blades); double(p.threshold); double(p.boost)
            encode(effectInput: p.input)
        case .guide(let p):
            // TODO (88): every field, whatever `mode` is — `glare`'s rule. The mode first, so two
            // guides differing only in mode never collide even when every number matches.
            tag(0x6D)
            switch p.mode {
            case .grid:        tag(0x6E)
            case .isometric:   tag(0x6F)
            case .perspective: tag(0x70)
            }
            double(p.spacing); int(p.subdivisions); double(p.angleDegrees); double(p.lineWidth)
            encode(codableColor: p.color)
            double(p.opacity); int(p.density); double(p.horizon)
            double(p.vanishingPoint1X); double(p.vanishingPoint1Y)
            double(p.vanishingPoint2X); double(p.vanishingPoint2Y)
            bool(p.twoPoint)
        }
    }

    /// EFFECT_BACKDROP §4 — what Bloom and the Lens Blur see. Outline's is fixed and never stored,
    /// so this reaches only the two stored choices.
    mutating func encode(effectInput: Effect.Input) {
        switch effectInput {
        case .backdrop: tag(0x63)
        case .ink:      tag(0x64)
        }
    }

    mutating func encode(codableColor: CodableColor) {
        double(codableColor.red); double(codableColor.green)
        double(codableColor.blue); double(codableColor.alpha)
    }
}

// MARK: - Discriminators for the small enums
//
// Written as exhaustive switches rather than `rawValue`, because a `String` raw value is
// exhaustive-by-construction and would let a new case through silently — which is precisely what
// this file exists to prevent.

private extension BlendMode {
    var bakeKeyTag: UInt8 {
        switch self {
        case .normal:       return 0x80
        case .multiply:     return 0x81
        case .screen:       return 0x82
        case .overlay:      return 0x83
        case .add:          return 0x84
        case .subtract:     return 0x85
        case .darken:       return 0x86
        case .lighten:      return 0x87
        case .colorDodge:   return 0x88
        case .colorBurn:    return 0x89
        case .softLight:    return 0x8A
        case .hardLight:    return 0x8B
        case .linearLight:  return 0x8C
        case .difference:   return 0x8D
        case .vividLight:   return 0x8E
        case .pinLight:     return 0x8F
        case .linearBurn:   return 0x90
        case .hue:          return 0x91
        case .saturation:   return 0x92
        case .color:        return 0x93
        case .luminosity:   return 0x94
        case .divide:       return 0x95
        case .exclusion:    return 0x96
        case .lighterColor: return 0x97
        case .darkerColor:  return 0x98
        // Nothing downstream of the render tree ever carries this — `renderNodes` resolves it into
        // `.normal` plus a mask — but the enum has the case, so the switch has it too.
        case .clipToBelow:  return 0x99
        }
    }
}

private extension RenderResolution {
    var bakeKeyTag: UInt8 {
        switch self {
        case .full:         return 0xA0
        case .threeQuarter: return 0xA1
        case .half:         return 0xA2
        }
    }
}

private extension RenderQuality {
    var bakeKeyTag: UInt8 {
        switch self {
        case .full:    return 0xA8
        case .preview: return 0xA9
        }
    }
}

private extension CompositorBackend {
    /// **`.automatic` is its own tag rather than being resolved to what it would pick.** A frame
    /// baked under `.automatic` may have been drawn by either implementation — `Compositor.composite`
    /// asks the tree, and a `.metal` attempt can still come back `.unavailable` and fall back — so
    /// resolving here would claim more than the key knows. The two forced cases exist for the parity
    /// suites and the measurements, and a frame baked under one of them is not interchangeable with
    /// a frame baked under the other: the backends agree only to within a channel step.
    var bakeKeyTag: UInt8 {
        switch self {
        case .coreGraphics: return 0xB0
        case .metal:        return 0xB1
        case .automatic:    return 0xB2
        }
    }
}

private extension MaskSource {
    /// A total order over the mask-stack dictionary's keys, so its iteration order cannot reach the
    /// digest.
    var bakeKeySortOrder: String {
        switch self {
        case .layer(let id):  return "0" + id.uuidString
        case .folder(let id): return "1" + id.uuidString
        case .ink(let id):    return "2" + id.uuidString
        }
    }
}
