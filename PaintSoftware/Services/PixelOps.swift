import UIKit
import SwiftUI

/// Shared pixel processing for raster edits, snapshots and mask-to-vector contours. Vector
/// selections retain their editable elements; only operations that need pixels use these helpers.
enum PixelOps {
    /// **The one renderer format for the app's pictures: 8-bit premultiplied, transparent, drawn as
    /// it is asked.** `preferredRange = .standard` is what makes it immediate, and that is a memory
    /// decision before it is a colour one. Left at `.automatic`, UIKit backs the renderer with an
    /// *auto context* that records the drawing as a display list so it can pick the bitmap's range at
    /// the end: every image drawn in is retained by the list until the picture is made, and each is
    /// then decoded again into a buffer of its own (`rip_auto_context` → `img_data_lock`). MEASURED on
    /// the owner's playcheck, iPad 9 simulator, 5000² five layers (2026-11-21, `PlaycheckGateUITests`
    /// through `tools/playcheck.sh`): a bake that draws its leaves into one frame three at a time and
    /// lets each batch go held **every** leaf and a second copy of each at once, 763 MiB live at the
    /// frame's end, and took the app past the iPad 9's 1,850 MiB limit. On a wide-colour device the
    /// same `.automatic` also picks 16 bits per component, twice what every byte count here assumes.
    static func transparentFormat(scale: CGFloat = 1) -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        format.preferredRange = .standard
        return format
    }

    /// **A picture drawn straight into the buffer the image wraps** — what `UIGraphicsImageRenderer
    /// .image {}` does, without the second canvas-sized copy it makes of its bitmap when the picture
    /// is taken (MEASURED in the playcheck's memgraphs, 2026-11-21: every vector render briefly held
    /// two 95 MiB copies at 5000²). The same pixels as `transparentFormat(scale:)`: sRGB, 8 bits,
    /// premultiplied BGRA, a flipped UIKit context made current so `UIImage.draw` works inside.
    ///
    /// **Admitted by the one budget first** (`MemoryBudget`, in the calling thread's lane): nil when
    /// the bytes are refused, which every caller already reads as a refused render and keeps what it
    /// had. The grant is held by the image's pixels and given back when they are freed, so a cache
    /// that keeps the picture registers an uncharged entry — the handle that frees it — not a second
    /// charge. `draw` returns false to abandon the picture.
    static func drawImage(size: CGSize, scale: CGFloat = 1, file: StaticString = #fileID, line: UInt = #line,
                          _ draw: (CGContext) -> Bool) -> UIImage? {
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = width * 4, count = bytesPerRow * height
        // Admitted in the asking job's class: an answer is never refused, background work may be.
        guard let grant = MemoryBudget.shared.admit(count, file: file, line: line), let buffer = calloc(count, 1) else { return nil }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: buffer, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: bytesPerRow, space: sRGBColorSpace, bitmapInfo: info) else {
            free(buffer); return nil
        }
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(cg)
        let completed = draw(cg)
        UIGraphicsPopContext()
        guard completed else { free(buffer); return nil }
        guard let image = image(adopting: buffer, grant: grant, width: width, height: height,
                                bytesPerRow: bytesPerRow, space: sRGBColorSpace,
                                bitmapInfo: CGBitmapInfo(rawValue: info), shouldInterpolate: true) else { return nil }
        return UIImage(cgImage: image, scale: scale, orientation: .up)
    }

    /// **A picture over a `malloc`ed buffer that keeps its grant for as long as the pixels live** — the
    /// one spelling of "the image owns the bytes and the one budget counts them until it is really
    /// gone, wherever it was handed meanwhile" (`drawImage`, `CoreGraphicsCompositor.makeImage`, a
    /// mask image, a GPU readback). The provider frees the buffer and releases the grant together;
    /// on a nil return both are already given back. 32 bits a pixel, 8 a component.
    static func image(adopting buffer: UnsafeMutableRawPointer, grant: MemoryBudget.Grant, width: Int, height: Int,
                      bytesPerRow: Int, bitsPerPixel: Int = 32, space: CGColorSpace, bitmapInfo: CGBitmapInfo,
                      shouldInterpolate: Bool) -> CGImage? {
        let held = Unmanaged.passRetained(grant)
        guard let provider = CGDataProvider(dataInfo: held.toOpaque(), data: buffer, size: bytesPerRow * height,
                                            releaseData: { info, data, _ in
            free(UnsafeMutableRawPointer(mutating: data))
            info.map { Unmanaged<MemoryBudget.Grant>.fromOpaque($0).release() }
        }) else { held.release(); free(buffer); return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: bitsPerPixel,
                       bytesPerRow: bytesPerRow, space: space, bitmapInfo: bitmapInfo, provider: provider,
                       decode: nil, shouldInterpolate: shouldInterpolate, intent: .defaultIntent)
    }

    /// The space `transparentFormat` renders in, shared by `drawImage` so the two make the same bytes.
    static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// A fully transparent image of `size`, at scale 1.
    ///
    /// One spelling for what several call sites were writing as a bare renderer with an empty body,
    /// and the app's answer to "the pixels that were not there": a blank
    /// `RasterLayerTexture.renderToUIImage()` hands back a 1×1 of this, and an undo patch for a
    /// region of a tier that had no bitmap is one of these at the patch's own size.
    static func transparentImage(size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: transparentFormat()).image { _ in }
    }

    static let deviceRGBColorSpace = CGColorSpaceCreateDeviceRGB()

    /// `transform` applied to `0..<count` across every core, results in index order.
    ///
    /// **The one fan-out primitive for the two per-cel walks PERFORMANCE.md item 9 is about**, which
    /// are the same walk: `ProjectStore.load` decodes one cel per iteration, and `FrameRecipe.resolveSources`
    /// rasterizes one. Both were serial, both are embarrassingly parallel — no iteration reads what
    /// another writes — and the second was MEASURED at 78.2 ms on the main actor for six layers at
    /// 2048×1024 on a playback tick, which was the largest main-thread term on that tick. With this
    /// in place the same test reads **~22 ms** (MEASURED 2026-08-20; PERFORMANCE.md item 4b carries
    /// the re-taken table and the three unchanged composites that calibrate it).
    ///
    /// **What this does and does not buy, stated plainly.** It shortens wall clock by spreading the
    /// work over cores. It does **not** move the work off the calling thread — `concurrentPerform`
    /// blocks its caller and in fact recruits it as one of the workers, so a main-actor caller is
    /// still blocked, for a fraction of what it was. Getting off the main thread entirely is a
    /// separate change with a separate risk (`ProjectStore.loadInBackground`), and conflating the two
    /// would have made this primitive look like it did something it does not.
    ///
    /// **Every tier the two callers touch is already documented as reachable off-main**, which is why
    /// this is safe rather than merely plausible: `RasterLayerTexture` serialises on its own `NSLock`,
    /// `VectorCanvas.render()` says in its own header that a background queue reaches it, the
    /// `rasterizeCache` is lock-guarded, and `Compositor.composite` has run `UIGraphicsImageRenderer`
    /// on `sandwichQueue` since the sandwich landed. What this adds is concurrency *between* cels, and
    /// two different cels share no mutable state at all.
    ///
    /// Below two iterations there is nothing to distribute and the dispatch is pure overhead, so the
    /// call runs inline — which also keeps a one-layer document exactly as it was.
    static func parallelMap<T>(_ count: Int, _ transform: (Int) -> T) -> [T] {
        guard count > 1 else { return count == 1 ? [transform(0)] : [] }
        let buffer = UnsafeMutablePointer<T>.allocate(capacity: count)
        // An autorelease pool per iteration, for `PerfBaselineTests.stamp`'s reason one tier up: each
        // of these produces a canvas-sized `UIImage` (8 MiB at 2048×1024), and without a pool per
        // worker thread they accumulate until the enclosing pool drains — which for a 32-cel document
        // is a quarter of a gigabyte of temporaries that the serial version never held at once.
        // The caller's class goes with the work to every thread (`JobClass.current`): a task-local
        // does not cross `concurrentPerform`.
        // The job goes too, so a cancelled job's walks on the other threads stop with it, and the bake's
        // strip plan (`StripedCompositor.keepsWholePictures`), which those walks read.
        let jobClass = JobClass.current, ledger = WorkLedger.current, job = JobContext.current
        let keepsWholePictures = StripedCompositor.keepsWholePictures
        DispatchQueue.concurrentPerform(iterations: count) { index in
            autoreleasepool {
                JobContext.$current.withValue(job) {
                    WorkLedger.$current.withValue(ledger) {
                        StripedCompositor.$keepsWholePictures.withValue(keepsWholePictures) {
                            JobClass.$outsideAJob.withValue(jobClass) { (buffer + index).initialize(to: transform(index)) }
                        }
                    }
                }
            }
        }
        let results = Array(UnsafeBufferPointer(start: buffer, count: count))
        buffer.deinitialize(count: count)
        buffer.deallocate()
        return results
    }

    /// A genuinely independent copy of `rect` out of `image`, in UIKit top-left coordinates.
    ///
    /// **Not** `CGImage.cropping(to:)`: that returns an image which keeps a reference to the original
    /// image's pixel data, so the parent buffer stays alive and a "crop" retains just as much memory
    /// as the whole thing. This renders into a fresh buffer of exactly `rect.size`, which is the
    /// entire point when the caller is shrinking what an undo step holds on to.
    ///
    /// Returns nil for an empty or fully out-of-bounds rect.
    static func copiedSubimage(of image: UIImage, in rect: CGRect) -> UIImage? {
        let bounds = CGRect(origin: .zero, size: image.size)
        let clamped = rect.integral.intersection(bounds)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else { return nil }
        return UIGraphicsImageRenderer(size: clamped.size, format: transparentFormat()).image { _ in
            image.draw(at: CGPoint(x: -clamped.origin.x, y: -clamped.origin.y))
        }
    }

    static func uiColor(from color: Color, opacity: Double = 1.0) -> UIColor {
        color.resolvedUIColor(opacity: opacity)
    }

    /// Flattens a cel's fill-tool wash, baked raster content, and live strokes into one
    /// canvas-sized image — the full stack a select/move/fill-selection/clear op should treat as
    /// "the cel's pixels".
    /// `quality` reaches only the vector tier, which is the only one with a cheaper mode to offer:
    /// `RasterLayerTexture` has a single rendering. Defaulted to `.full` so the ~10 existing callers
    /// are unchanged — it is threaded through for `RenderRequest`, whose §9.1 contract is to carry a
    /// quality, and a quality the snapshot then ignored would be a field that lies.
    ///
    /// **Memoized per cel version (§5.2).** The two tiers underneath already cache — `renderToUIImage`
    /// per `RasterLayerTexture.version`, `VectorCanvas.render` per its own — but the *flatten* did
    /// not, so every call paid a canvas-sized `UIGraphicsImageRenderer` and up to four full-canvas
    /// draws. That was measured as the expensive half of a composite: six layers at 2048² cost 276 ms
    /// to snapshot against 84 ms to actually composite. §5.2 names this memo as the fix and notes it
    /// "helps every consumer rather than only the live path", which is why it lives here rather than
    /// in `makeRenderRequest`.
    ///
    /// This is **not** the texture cache phase 2 deleted. That one keyed on the identity of a
    /// `UIImage` this function mints fresh every call, so it could never hit and was measured never
    /// hitting. The key here comes from the model instead, exactly as that post-mortem prescribed:
    /// cel id, both tier versions, both image identities, size and quality. It adds no new trust —
    /// those versions are already what the two caches below it rely on.
    /// `memoize: false` renders without reading or writing the shared cache, for a caller that keeps
    /// its own — `OnionSkinRasterCache`, which asks for a cel at a *reduced* size.
    ///
    /// **It exists because this cache evicts FIFO under a shared byte budget**, and its entries are
    /// canvas-sized: 64 MiB each at 4096². Ten small onion-skin entries pushed through it would walk
    /// ten of the compositor's out in insertion order, trading a stall on the ghost for a stall on
    /// the artwork. The alternative — a second copy of `rasterizeUncached`'s draw order living in the
    /// onion skin — is the "two compositing implementations drift" mistake this file's own header
    /// warns about, one tier down. One flag is cheaper than either.
    ///
    /// **`derived` is the `ContentProvider` seam** (VECTOR_INTERPOLATION item 18, KEYFRAMES §8): the
    /// content a cel *shows* when it is not the content it *stores*. Nil — the default, and what
    /// every caller passed before the seam existed — is exactly today's behaviour, so the change is
    /// opt-in call site by call site. Resolved by the caller rather than by a provider held here,
    /// because this function runs on `parallelMap`'s worker threads and resolving a provider reads
    /// the document; see `DerivedCelContent.render`.
    ///
    /// **Its identity is in the memo key and that is not optional.** The moment this can return
    /// different pixels for one `Cel`, a key built only from the cel's stored tiers is a key that
    /// cannot tell them apart — and the symptom is silence, because the caches *above* this one
    /// (`CanvasView.SandwichKey`, which compares the whole node tree) rebuild happily from the stale
    /// entry. KEYFRAMES §4.5, "pin this on day one".
    /// Required native or raster rendering may refuse its private picture. Callers preserve prior state.
    static func rasterize(cel: Cel, canvasSize: CGSize, quality: RenderQuality = .full,
                          memoize: Bool = true, derived: DerivedCelContent? = nil,
                          pose: PoseMap? = nil, fittingDerivedFrom derivedCanvasSize: CGSize? = nil) -> UIImage? {
        let derivedResolution: CGFloat
        if derived != nil, let derivedCanvasSize {
            let scale = VectorCanvas.Frozen.resolution(of: derivedCanvasSize, filling: canvasSize)
            // UIKit rounds raster dimensions up. A quotient can multiply back a fraction over
            // the bounding pixel due to floating-point rounding.
            if derivedCanvasSize.width * scale > canvasSize.width ||
                derivedCanvasSize.height * scale > canvasSize.height {
                derivedResolution = scale.nextDown
            } else {
                derivedResolution = scale
            }
        } else {
            derivedResolution = 1
        }
        let identity = FrozenCel.Identity(cel: cel, derived: derived?.identity, pose: pose)
        guard memoize else {
            return rasterizeUncached(FrozenCel(cel: cel, identity: identity, derived: derived,
                                               pose: pose, quality: quality),
                                     canvasSize: canvasSize, quality: quality,
                                     derivedResolution: derivedResolution)?.image
        }
        let key = RasterizeKey(cel: identity, canvasSize: canvasSize, quality: quality,
                               window: nil, derivedResolution: derivedResolution)
        if let hit = rasterizeCache.value(for: key) { return hit }
        // Frozen only after the memo has missed, so a hit never touches either tier — the tiers'
        // own memos are not free to fill (`RasterLayerTexture.renderToUIImage` pins the context's
        // buffer copy-on-write) and a warm flatten has no business filling them.
        let made = rasterizeUncached(FrozenCel(cel: cel, identity: identity, derived: derived,
                                               pose: pose, quality: quality),
                                     canvasSize: canvasSize, quality: quality, derivedResolution: derivedResolution)
        // A picture handed through is its owner's memo, not this one's.
        if let made, made.kept { rasterizeCache.store(made.image, for: key) }
        return made?.image
    }

    /// The same flatten over values a caller froze earlier — `FrameRecipe`'s half of this function,
    /// and the reason the two cannot draw a cel differently from each other.
    ///
    /// **Through the same memo, keyed exactly as the live path keys it**, which is not an
    /// optimisation but the correctness rule: the live canvas and the bake must hit the same entries
    /// or an unchanged cel is flattened twice. `FrozenCel.Identity` is what makes that literal —
    /// there is one key type and one field list, built either from a live `Cel` or from the frozen
    /// copy of the same fields.
    /// **`window` is RENDER.md §3.8's strip.** Nil is a whole frame and every caller but the strip
    /// driver passes nil, so this is the identity everywhere it always was. Non-nil renders the same
    /// cel at the same *frame* scale into a `canvasSize` buffer that is a band of it — a translated
    /// CTM, not a smaller drawing, so a strip of a cel is byte-identical to that band of the whole.
    static func rasterize(_ frozen: FrozenCel, canvasSize: CGSize, quality: RenderQuality,
                          window: StripWindow? = nil) -> UIImage? {
        let key = RasterizeKey(cel: frozen.identity, canvasSize: canvasSize, quality: quality,
                               window: window)
        if let hit = rasterizeCache.value(for: key) { return hit }
        let made = rasterizeUncached(frozen, canvasSize: canvasSize, quality: quality, window: window)
        // **A strip's band is not kept**: it is drawn once per strip of one bake, and the cel's whole
        // picture it is cut from is what the next strip needs (the memo). Kept, a graded 5000² bake's bands
        // filled the cache with up to 162 MiB nobody asked for again, beside the memos it could not fit
        // (TODO (18)).
        if let made, made.kept, window == nil { rasterizeCache.store(made.image, for: key) }
        return made?.image
    }

    /// One cel's render inputs, frozen as immutable handles. An unresolved recipe does not decode
    /// raster pixels; only a requested dependency resolves them inside the residency owner's budget.
    /// A transient source for a display recipe. No save, bake, thumbnail or export supplies one.
    struct CelDisplay {
        let identity = UUID()
        var vector: VectorCanvas.Frozen?
        var windows: [InkWindow] = []
        var replacingBase: RasterSource?
        var drawOverlays: ((CGContext, CGRect) -> Bool)?
    }

    /// The stroke scratch as drawn on glass, held immutably until a window composite lands.
    struct InkWindow {
        let image: UIImage
        let rect: CGRect
        let canvasSize: CGSize
        let opacity: CGFloat
        let replacesBase: Bool
        var pose: PoseMap? = nil

        var displayedBounds: CGRect {
            pose?.mapped(CGPath(rect: rect, transform: nil))?.boundingBoxOfPath ?? rect
        }
    }

    struct FrozenCel {

        /// Identity of a flatten, drawn entirely from model state.
        ///
        /// Owner UUIDs outlive any reusable object address in a cache key. A snapshot of one owner
        /// shares its identity/version; replacing an owner creates a fresh identity even at version0.
        struct Identity: Hashable {
            let celID: UUID
            let raster: UUID
            let rasterVersion: Int
            let vector: UUID?
            let vectorVersion: Int
            let bakedImage: UUID?
            /// **The seam's half of the key.** Nil for a cel that shows what it stores, which is
            /// every cel in a document using neither animation system — so an untouched document's
            /// keys are exactly the keys it had before `DerivedCelContent` existed. Type-erased
            /// because the *derivation* owns the enumeration: interpolation folds in the recipe's
            /// `t`, mode, spacing, local-edit ids and its keyframes' content
            /// versions, and a pose key will fold in the frame, and neither this type nor this file
            /// should have to learn either list. `AnyHashable` compares unequal across types, so two
            /// derivations can never collide on one entry.
            let derived: AnyHashable?
            /// **KEYFRAMES §4.4's container pose, as `PoseMap.encoded`** — what a transformation
            /// layer above this leaf resolved to at this frame. Six
            /// numbers for an affine pose and nine for a keystone (§8 stage 5b).
            ///
            /// **`derived` does not imply it, which is why this is here.** A vector cel folds the
            /// same pose into its derivation identity; a cel whose ink is in the raster tier has no
            /// derivation at all, and is posed below by the CTM instead (§2.12: raster resamples,
            /// vector re-poses). Without this field every frame of a move over a raster layer is one
            /// key, and the memo serves frame one's pixels for all of them — §4.5's trap in the exact
            /// form it describes, since `SandwichKey` compares the whole tree and rebuilds happily
            /// from the stale entry.
            let pose: [CGFloat]?

            init(cel: Cel, derived: AnyHashable?, pose: PoseMap? = nil) {
                self.derived = derived
                self.pose = pose.map(\.encoded)
                celID = cel.id
                // **Identity *and* version, for both tiers, and the identity is the load-bearing
                // half.** A version alone is monotonic only within one object's lifetime, while a
                // cel id outlives any number of them: reopening a project rebuilds every
                // `RasterLayerTexture` with its counter back at 0 under the same cel id saved in the
                // manifest, so a version-only key could match an entry cached before the last edit
                // and serve pre-edit pixels. Undoing a cel-content change can swap in a texture
                // object the same way. Keying on the object as well makes a fresh buffer a fresh key
                // by construction, which is cheaper to guarantee than to remember to clear the cache
                // at every point one can be replaced.
                raster = cel.raster.residencyID
                rasterVersion = cel.raster.version
                vector = cel.vector?.residencyID
                // -1 rather than 0 for "no vector tier at all", so acquiring an empty one is a change.
                vectorVersion = cel.vector?.version ?? -1
                bakedImage = cel.bakedImage?.residencyID
            }
        }

        let identity: Identity
        let size: CGSize
        let display: CelDisplay?
        let bakedImage: RasterSource?
        /// The raster tier's pixels, or nil where it holds no bitmap at all — the skip
        /// `rasterizeUncached` has always made, taken at freeze time so the answer cannot change
        /// under the draw. Every vector cel has an empty raster tier, so nil is the common case.
        let strokesImage: RasterSource?
        let vector: VectorCanvas.Frozen?
        /// Already values-only and thread-safe by its own contract — see `DerivedCelContent.render`.
        let derived: DerivedCelContent?
        /// **§4.4's container pose, applied to the *stored* tiers** — see `Identity.pose` for why it
        /// is not implied by `derived`, and `rasterizeUncached` for where it is spent.
        let pose: PoseMap?

        init(cel: Cel, identity: Identity, derived: DerivedCelContent?,
             pose: PoseMap? = nil, quality: RenderQuality, display: CelDisplay? = nil) {
            self.display = display
            size = cel.raster.size
            self.identity = identity
            self.derived = display?.vector == nil ? derived : nil
            self.pose = pose
            bakedImage = cel.bakedImage
            strokesImage = cel.raster.snapshot()
            // The native tier remains available to direct window/display rendering. A present
            // derived provider owns its pixels and cannot fall back here after refusing.
            vector = display?.vector ?? cel.vector?.freeze(quality: quality)
        }

        init(cel: Cel, derived: DerivedCelContent?, pose: PoseMap? = nil,
             quality: RenderQuality, display: CelDisplay? = nil) {
            self.init(cel: cel, identity: Identity(cel: cel, derived: display.map { AnyHashable($0.identity) } ?? derived?.identity, pose: pose),
                      derived: derived, pose: pose, quality: quality, display: display)
        }
    }

    private struct RasterizeKey: Hashable {
        let cel: FrozenCel.Identity
        let width: Int
        let height: Int
        let quality: RenderQuality
        /// **Where in the frame this flatten is a band of** — nil for the whole frame, which is
        /// every entry anything but RENDER.md §3.8's strip driver mints.
        ///
        /// **Without it two strips of equal height collide on one entry.** The rest of this key is
        /// the cel's identity and the buffer's *size*, and a plan's strips are all the same size but
        /// the last — so the second strip of a frame would be served the first strip's pixels, and
        /// the picture would be one band repeated down the canvas with no error anywhere. That is
        /// the same family as the memo trap KEYFRAMES §4.5 names (a pose key the memo cannot see),
        /// reached through the one field nobody thought a flatten needed.
        let window: StripWindow?
        /// A timeline tile can ask the provider for a reduced intermediate while another
        /// consumer fits the native intermediate into the same output dimensions.
        let derivedResolution: CGFloat

        init(cel: FrozenCel.Identity, canvasSize: CGSize, quality: RenderQuality,
             window: StripWindow?, derivedResolution: CGFloat = 1) {
            self.derivedResolution = derivedResolution
            self.cel = cel
            width = Int(canvasSize.width.rounded())
            height = Int(canvasSize.height.rounded())
            self.quality = quality
            self.window = window
        }
    }

    /// The entry ceiling on `rasterizeCache` below, a named constant because something outside this
    /// file has to be able to ask **how many canvas-sized flattens that cache can actually hold** —
    /// see `OnionSkinBudget.cachedSourceCount(for:resolution:sharedBudgetBytes:)`, which needs it to
    /// answer whether an onion-skin window at Full fits, since at Full the onion skin caches through
    /// here rather than through its own store. Read-only; the cache is still the only writer.
    static let sharedRasterizeEntryLimit = 24

    /// The flatten memo. **Its bytes are the one budget's** (SCHEDULER.md rule 5, `MemoryBudget`):
    /// every stored flatten is a `.cache` entry there, evicted lowest priority and least recently
    /// used first across every cache in the app — it owns no byte figure of its own. The entry count
    /// is kept as a working-set ceiling for small canvases, where the bytes never bind and a
    /// superseded flatten (the key carries `rasterVersion`, so every finished stroke mints a new one)
    /// would otherwise stay until something needed the room.
    ///
    /// A vector-only cel is not stored at all: its flatten *is* the canvas's memo
    /// (`rasterizeUncached`), already an entry under `VectorRenderCache`.
    private static let rasterizeCache = RasterizeCache(limit: sharedRasterizeEntryLimit)

    private nonisolated final class RasterizeCache {
        private let limit: Int
        private var entries: [RasterizeKey: (image: UIImage, charge: MemoryBudget.Entry)] = [:]
        private var order: [RasterizeKey] = []
        private let lock = NSLock()

        init(limit: Int) {
            self.limit = limit
        }

        func value(for key: RasterizeKey) -> UIImage? {
            lock.lock()
            let hit = entries[key]
            lock.unlock()
            hit?.charge.touch()
            return hit?.image
        }

        func store(_ image: UIImage, for key: RasterizeKey) {
            let bytes = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
            let owner = MemoryBudget.EntryRef()
            // Uncharged: every stored flatten is a `drawImage` picture, whose pixels hold their own grant.
            let charge = MemoryBudget.shared.entry("PixelOps.rasterizeCache", nextUse: .unlikely,
                                                     comesBack: .rebuild(ms: VectorRenderCache.rebuildMs), charged: false) { [weak self] in
                self?.remove(key, charge: owner.entry)
            }
            owner.entry = charge
            lock.lock()
            if entries.updateValue((image, charge), forKey: key) == nil { order.append(key) }
            var dropped: [MemoryBudget.Entry] = []
            while order.count > limit {
                if let removed = entries.removeValue(forKey: order.removeFirst()) { dropped.append(removed.charge) }
            }
            lock.unlock()
            dropped.forEach { $0.update(bytes: 0) }
            charge.update(bytes: bytes)
            MemoryBudget.shared.settle(keeping: charge)
        }

        /// The budget evicted `key`'s entry.
        private func remove(_ key: RasterizeKey, charge: MemoryBudget.Entry?) {
            lock.lock()
            if let charge, entries[key]?.charge === charge {
                entries.removeValue(forKey: key)
                order.removeAll { $0 == key }
            }
            lock.unlock()
        }

        func removeAll() {
            lock.lock()
            let charges = entries.values.map(\.charge)
            entries.removeAll(); order.removeAll()
            lock.unlock()
            charges.forEach { $0.update(bytes: 0) }
        }

        var bytesResident: Int {
            lock.lock()
            let charges = entries.values.map(\.charge)
            lock.unlock()
            return charges.reduce(0) { $0 + $1.bytes }
        }
    }

    /// Drops every memoized flatten. For tests that need to measure the uncached cost, and for a
    /// memory warning, which reaches it through `MemoryBudget`.
    static func clearRasterizeCache() { rasterizeCache.removeAll() }

    /// What the flatten memo is holding, for `PerfBaselineTests`. Nothing in the render path reads it.
    static var rasterizeCacheBytes: Int { rasterizeCache.bytesResident }

    /// Samples global canvas coordinates into the caller's private picture. Full frames and windows
    /// share the same grid and request only the source support each bounded tile actually needs.
    static func drawPosedRaster(canvasSize: CGSize, through pose: PoseMap, into cg: CGContext,
                                opacity: CGFloat = 1, source: (CGRect) -> UIImage?) -> Bool {
        let frame = CGRect(origin: .zero, size: canvasSize)
        guard let mapped = pose.mapped(CGPath(rect: frame, transform: nil)) else { return false }
        let shown = mapped.boundingBoxOfPath.intersection(cg.boundingBoxOfClipPath)
        if shown.isNull || shown.isEmpty { return true }
        let transform = cg.ctm
        let scale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
        guard scale.isFinite, scale > 0,
              let map = ImageWarp.inverseTexelMap(homography: pose.homography, boxSize: canvasSize,
                sourceScale: 1, destinationOrigin: .zero, destinationScale: scale) else { return false }
        let output = shown.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        return ImageWarp.drawRaster(sourceSize: canvasSize, destination: output, inverseTexelMap: map,
            source: { source($0)?.cgImage }, consume: { image, rect in
                UIImage(cgImage: image).draw(in: rect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)),
                                           blendMode: .normal, alpha: opacity)
            })
    }

    /// A layer-local immutable window. Transparent pixels replace only its mapped footprint.
    @discardableResult
    static func drawWindow(_ image: UIImage, rect: CGRect, canvasSize: CGSize,
                           through pose: PoseMap?, into cg: CGContext, content: CGRect,
                           opacity: CGFloat = 1, replacing: Bool) -> Bool {
        let local = CGPath(rect: rect, transform: nil)
        var completed = true
        withCelWindow(footprint: pose?.mapped(local) ?? local, canvasSize: canvasSize, into: cg,
                      content: content, replacing: replacing) {
            if let pose, !pose.isIdentity {
                completed = drawPosedRaster(canvasSize: canvasSize, through: pose, into: cg, opacity: opacity) { crop in
                    UIGraphicsImageRenderer(size: crop.size, format: transparentFormat()).image { _ in
                        image.draw(in: rect.offsetBy(dx: -crop.minX, dy: -crop.minY))
                    }
                }
            } else { image.draw(in: rect, blendMode: .normal, alpha: opacity) }
        }
        return completed
    }

    /// Shared canvas placement and replacement hole for a complete cel-content picture. Its ink
    /// renderer chooses native geometry posing; transformed raster uses the shared bounded sampler.
    static func withCelWindow(footprint: CGPath, canvasSize: CGSize,
                              into cg: CGContext, content: CGRect, replacing: Bool,
                              drawing draw: () -> Void) {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return }
        let frame = CGRect(origin: .zero, size: canvasSize)
        cg.saveGState()
        cg.translateBy(x: content.minX, y: content.minY)
        cg.scaleBy(x: content.width / canvasSize.width, y: content.height / canvasSize.height)
        if replacing {
            cg.saveGState()
            cg.addPath(footprint)
            cg.clip()
            cg.clear(frame)
            cg.restoreGState()
        }
        draw()
        cg.restoreGState()
    }

    /// A canvas-sized `image` carried through `pose` — what the canvas shows of it where `pose` is the
    /// map its layer is shown through (TODO (124): `CanvasManager.inkPose`). Run through a pose's
    /// *inverse* it is the other direction, which is how a picture the artist moved on screen is
    /// written back into the layer's own space.
    static func posed(_ image: UIImage, through pose: PoseMap) -> UIImage? {
        guard !pose.isIdentity else { return image }
        guard let source = CelPixelSnapshot(capturing: nil, baked: image, size: image.size) else { return nil }
        var completed = true
        let output = UIGraphicsImageRenderer(size: image.size, format: transparentFormat()).image { context in
            completed = drawPosedRaster(canvasSize: image.size, through: pose, into: context.cgContext) {
                source.replacementWindow(in: $0)
            }
        }
        return completed ? output : nil
    }

    enum CelTier { case combined, backing, ink }

    /// The live cel band keeps these pictures only for the drag. The ordinary flatten memo holds
    /// combined cels, so these two pictures never use its keys or occupy its budget.
    static func rasterize(_ tier: CelTier, of cel: FrozenCel, canvasSize: CGSize,
                          quality: RenderQuality) -> CGImage? {
        rasterizeUncached(cel, canvasSize: canvasSize, quality: quality, tier: tier)?.image.cgImage
    }

    private static func rasterizeUncached(_ cel: FrozenCel, canvasSize: CGSize,
                                          quality: RenderQuality, window: StripWindow? = nil,
                                          tier: CelTier = .combined,
                                          derivedResolution: CGFloat = 1) -> (image: UIImage, kept: Bool)? {
        let bounds = CGRect(origin: .zero, size: canvasSize)
        let content = window.map {
            CGRect(origin: CGPoint(x: -$0.origin.x, y: -$0.origin.y), size: $0.frameSize)
        } ?? bounds
        var vectorImage: UIImage?
        if tier != .backing, cel.display?.replacingBase == nil, let derived = cel.derived {
            guard let rendered = derived.render(quality, resolution: derivedResolution) else { return nil }
            vectorImage = rendered
        } else if tier != .backing, cel.display == nil, let vector = cel.vector {
            // A strip (`window` set) draws its band of the cel's one full-frame picture, exactly as an
            // unwindowed flatten does: that picture is the canvas's own memo, so a bake of what is on
            // screen re-walks nothing, and a bake of anything else walks each cel once rather than once
            // per strip. Re-walking the display list into every strip (7ce30627, 2026-10-14) cost
            // layers x strips full walks - 5.9 s a frame at 5000^2 x 5 on an iPad 9's budget.
            //
            // **Unless the machine has no room for that picture** (rule: limits are read from the
            // machine): then the strip walks the list into its own band (the `draw` below) — slower,
            // within two channel steps of the picture's band (`BakeStripWalkLogicTests`), and never a
            // refusal. Held in the one budget, a graded 5000² frame of five layers needs its five
            // pictures at once, more than background work may hold beside the shown frame's live mask,
            // and asked for them again every retry, for ever (TODO (18), MEASURED: 356 refusals in 30 s
            // under HSV, no frame baked). Asked before the render, so a strip that would be refused does
            // not ask (a refusal is counted, and read). **Nor when the bake's plan has given that room to
            // its strips** (`StripedCompositor.keepsWholePictures`): one more picture fitting is not room
            // for it beside the strip being made (TODO 192, the retry that never landed). **Nor for a window
            // that is a small repair of a picture** (`LivePairRepair`): its band of a cel walks the band, since
            // the whole picture of the cel it changed is the cost the repair exists to avoid.
            let pictureFits = window == nil || vector.hasStandingPicture
                || (StripedCompositor.keepsWholePictures && (JobClass.current != .later
                    || MemoryBudget.shared.roomForLaterWork() >= Int(content.width.rounded()) * Int(content.height.rounded()) * 4))
            if pictureFits, let rendered = vector.render(quality: quality, fittingInto: content.size) {
                vectorImage = rendered
            } else if window == nil { return nil }
        }
        let bakedImage: UIImage?
        let strokesImage: UIImage?
        let replacingBase: UIImage?
        do {
            replacingBase = try cel.display?.replacingBase?.resolveImage().get()
            if tier != .ink, replacingBase == nil {
                bakedImage = try cel.bakedImage?.resolveImage().get()
                strokesImage = try cel.strokesImage?.resolveImage().get()
            } else { bakedImage = nil; strokesImage = nil }
        } catch { return nil }
        // **A cel that is only its vector picture is that picture** — the canvas's own memo, already
        // charged to the one budget — so it is handed back rather than drawn into a second
        // canvas-sized copy (MEASURED: 95 MiB a layer at 5000², held twice by the memo next door).
        // A derived picture (an in-between) is nobody's memo but this one's, so it is still kept.
        // **A strip's band of that memo is the memo too**, cut rather than copied: `cropping` reads the
        // memo's own bytes, so the band costs nothing the budget does not already hold. Drawn, every
        // strip of a composite held one band per cel beside the memos it was cut from — MEASURED on the
        // install gate under HSV (Dec 7): 204 MiB of 31 MiB bands at the app's peak, each asked by an
        // answer already holding its frame and so granted past the budget (`PixelOps+31MiB/holds`).
        if tier != .backing, let vectorImage, replacingBase == nil, bakedImage == nil, strokesImage == nil,
           cel.display == nil, vectorImage.scale == 1,
           let picture = vectorImage.cgImage, picture.width == Int(content.width.rounded()),
           picture.height == Int(content.height.rounded()) {
            if content == bounds { return (vectorImage, kept: cel.derived != nil) }
            let band = CGRect(x: -content.minX, y: -content.minY, width: bounds.width, height: bounds.height)
            if cel.derived == nil, let cut = picture.cropping(to: band),
               cut.width == Int(bounds.width.rounded()), cut.height == Int(bounds.height.rounded()) {
                return (UIImage(cgImage: cut, scale: 1, orientation: .up), kept: false)
            }
        }
        var completed = true
        let image = drawImage(size: bounds.size) { cg in
            if let replacement = replacingBase { drawPicture(replacement, over: content, into: bounds) }
            else {
                if let pose = cel.pose, !pose.isIdentity, bakedImage != nil || strokesImage != nil {
                    let source = CelPixelSnapshot(rasterSource: cel.strokesImage, bakedSource: cel.bakedImage, size: cel.size)
                    withCelWindow(footprint: CGPath(rect: CGRect(origin: .zero, size: cel.size), transform: nil),
                                  canvasSize: cel.size, into: cg, content: content, replacing: false) {
                        completed = drawPosedRaster(canvasSize: cel.size, through: pose, into: cg) {
                            source.replacementWindow(in: $0)
                        }
                    }
                    guard completed else { return false }
                } else {
                    if let bakedImage { drawPicture(bakedImage, over: content, into: bounds) }
                    if let strokesImage { drawPicture(strokesImage, over: content, into: bounds) }
                }
                // Native geometry keeps its existing renderer and independently resolved placement.
                if let vectorImage { drawPicture(vectorImage, over: content, into: bounds) }
                else if tier != .backing, let vector = cel.vector {
                    guard vector.draw(into: cg, frameRect: content, quality: quality) != nil else {
                        completed = false; return false
                    }
                }
            }
            if let overlays = cel.display?.drawOverlays, !overlays(cg, content) { completed = false; return false }
            for ink in cel.display?.windows ?? [] {
                guard drawWindow(ink.image, rect: ink.rect, canvasSize: ink.canvasSize, through: ink.pose,
                                 into: cg, content: content, opacity: ink.opacity,
                                 replacing: ink.replacesBase) else { completed = false; return false }
            }
            return true
        }
        guard completed else { return nil }
        // The one budget refused the picture (background work only — an answer is never refused):
        // nothing is made, and the work is asked again later.
        guard let image else { return nil }
        return (image, kept: true)
    }

    /// **A cel's canvas-sized picture, laid over the frame rect `content`, read for the part the buffer `bounds`
    /// shows** — a strip's band (RENDER §3.8) asks the picture for its band alone (`PictureSource`, VIEWPORT_RENDER
    /// V2). Drawn into the current UIKit context.
    static func drawPicture(_ picture: UIImage, over content: CGRect, into bounds: CGRect) {
        guard let cg = picture.cgImage else { picture.draw(in: content); return }
        drawPicture(ImagePictureSource(cg), over: content, into: bounds)
    }

    static func drawPicture(_ source: PictureSource, over content: CGRect, into bounds: CGRect) {
        guard let band = source.pixelRect(of: bounds.offsetBy(dx: -content.minX, dy: -content.minY), in: content.size)
        else { return }
        source.read(band, level: 0) { region in
            UIImage(cgImage: region.image, scale: 1, orientation: .up)
                .draw(in: region.isWhole(of: source) ? content : region.placement(in: content, of: source))
        }
    }

    // `compositeCanvas` lived here: a flat walk of `layers` that drew each visible layer's active cel
    // at its own opacity, always `.normal`, for the project thumbnail. It is deleted rather than
    // deprecated — LAYER_COMPOSITING.md §5.2, phase 3 — because the whole argument of §1 is that two
    // compositing implementations drift, and a second one kept "just for thumbnails" is exactly how
    // that starts. `Compositor.composite` is the one path now; `ProjectStore.SaveSnapshot` calls it.
    //
    // The flat walk itself survives as `CompositorParityLogicTests.flatWalkComposite`, where it is
    // the oracle rather than an implementation: the tree walk is required to reproduce it byte for
    // byte, and freezing it in the test is what keeps that claim meaningful now that nothing in the
    // app performs it.

    /// Finds the bounding rect (in point space, assuming scale 1 — which everything here renders at)
    /// of all non-transparent pixels in the image. Returns nil if the image has no visible content.
    ///
    /// Scans through an unsafe pointer rather than subscripting the array: this runs synchronously on
    /// the main thread when the Move tool engages, and a canvas-sized image is several million
    /// pixels — enough for the bounds-checked version to be a visible hang in a debug build.
    static func opaqueContentBounds(_ image: UIImage) -> CGRect? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: width * 4, space: deviceRGBColorSpace,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width, minY = height, maxX = -1, maxY = -1
        pixels.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for y in 0..<height {
                let row = base + y * width * 4
                // Narrow the horizontal search to what's still unknown: once a row's pixels all sit
                // inside the running [minX, maxX] span they can't widen it, so only the edges matter.
                var x = 0
                var rowHasContent = false
                while x < width {
                    if row[x * 4 + 3] > 0 {
                        rowHasContent = true
                        if x < minX { minX = x }
                        break
                    }
                    x += 1
                }
                guard rowHasContent else { continue }
                var right = width - 1
                while right > maxX {
                    if row[right * 4 + 3] > 0 { maxX = right; break }
                    right -= 1
                }
                if y < minY { minY = y }
                maxY = y
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: CGFloat(minX), y: CGFloat(minY),
                      width: CGFloat(maxX - minX + 1), height: CGFloat(maxY - minY + 1))
    }

    /// Splits a canvas-sized image into the pixels inside `path` ("piece") and the same image with
    /// that region cleared to transparent ("remainder"), both still canvas-sized.
    static func maskedPiece(image: UIImage, path: CGPath, using residency: RasterResidency = .shared)
        -> Result<(piece: RasterSource, remainder: RasterSource), RasterResidency.Failure> {
        let bounds = CGRect(origin: .zero, size: image.size)
        return RasterSource.render(size: image.size, using: residency) { context in
            context.addPath(path)
            context.clip()
            image.draw(in: bounds)
            return true
        }.flatMap { piece in
            clear(base: image, path: path, using: residency).map { (piece, $0) }
        }
    }

    /// Crops a canvas-sized (scale-1) image to `rect`, in the same point space it was rendered at.
    static func crop(_ image: UIImage, to rect: CGRect) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let pixelRect = CGRect(x: rect.origin.x * image.scale, y: rect.origin.y * image.scale,
                                width: rect.width * image.scale, height: rect.height * image.scale).integral
        guard let cropped = cgImage.cropping(to: pixelRect) else { return nil }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    /// The most destination texels a distorted piece's warp may write, per axis.
    ///
    /// `TextLayout.maximumWarpDestinationTexels`' number and its argument, restated for the second
    /// consumer rather than reached across a `View`-adjacent file: `ImageWarp.warpedImage` holds three
    /// `w × h × 4` buffers of the destination at once, so 4096 is 3 × 64 MiB on top of the
    /// canvas-sized flatten and composite the bake already pays. It is not a refusal — past the cap
    /// the warp is rasterised smaller and drawn up into the full rectangle — and the clip to the
    /// canvas below comes first, so on a canvas of 4096² or less it never binds at all.
    static let maximumFloatingWarpTexels: CGFloat = 4096

    /// Renders a floating piece (with its live transform applied) into a canvas-sized image, ready
    /// to be composited over a target cel's baked image at commit time.
    ///
    /// **Two arms, and the affine one is untouched.** A piece nobody has distorted takes the
    /// `concatenate`-and-draw it always took, bit for bit — which matters more than it looks, because
    /// the projective solver *would* have answered for it: an undistorted quad comes back with `g`
    /// and `h` at exactly zero and its corners within 4.5e-13 of the affine's own answer
    /// (`tools/distort_seam_ab.swift`, MEASURED 2026-09-02). Routing it through the warp anyway would
    /// trade CoreGraphics' resampler for `ImageWarp`'s bilinear one on every existing Move, which is
    /// a change to shipped output for no gain.
    static func render(floatingPiece piece: FloatingPiece, into canvasSize: CGSize,
                       using residency: RasterResidency = .shared) -> Result<RasterSource, RasterResidency.Failure> {
        RasterSource.render(size: canvasSize, using: residency) { context in
            drawFloatingPiece(piece, into: context, clippedTo: CGRect(origin: .zero, size: canvasSize))
        }
    }

    /// The live display draws the existing cropped bitmap into its own window, never a canvas image.
    @discardableResult
    static func drawFloatingPiece(_ piece: FloatingPiece, into cg: CGContext, clippedTo clip: CGRect) -> Bool {
        if piece.distortQuad != nil, let source = piece.pieceImage.cgImage,
           piece.baseSize.width > 0, let map = piece.homography {
            let destination = piece.canvasQuad.boundingBox.integral.intersection(clip.integral)
            guard destination.width >= 1, destination.height >= 1,
                  let warped = ImageWarp.warpedImage(source: source,
                    sourceScale: CGFloat(source.width) / piece.baseSize.width, boxSize: piece.baseSize,
                    homography: map, destination: destination,
                    maximumDestinationTexels: maximumFloatingWarpTexels) else { return false }
            UIImage(cgImage: warped, scale: 1, orientation: .up).draw(in: destination)
            return true
        }
        cg.saveGState()
        cg.concatenate(piece.transform.affineTransform)
        piece.pieceImage.draw(in: CGRect(x: -piece.baseSize.width / 2, y: -piece.baseSize.height / 2,
                                         width: piece.baseSize.width, height: piece.baseSize.height))
        cg.restoreGState()
        return true
    }

    /// Draws `overlay` on top of `base`, into one admitted immutable edit result.
    static func compositeOver(base: UIImage?, overlay: UIImage, using residency: RasterResidency = .shared)
        -> Result<RasterSource, RasterResidency.Failure> {
        let bounds = CGRect(origin: .zero, size: overlay.size)
        return RasterSource.render(size: overlay.size, using: residency) { _ in
            base?.draw(in: bounds)
            overlay.draw(in: bounds)
            return true
        }
    }

    /// Flat color fill inside `path`, composited over `base` in the shared persistent drawing seam.
    static func fill(base: UIImage, path: CGPath, color: UIColor, using residency: RasterResidency = .shared)
        -> Result<RasterSource, RasterResidency.Failure> {
        let bounds = CGRect(origin: .zero, size: base.size)
        return RasterSource.render(size: base.size, using: residency) { context in
            base.draw(in: bounds)
            context.setFillColor(color.cgColor)
            context.addPath(path)
            context.fillPath()
            return true
        }
    }

    /// Clips a fill's window picture to the active selection, leaving outside pixels transparent.
    /// The picture and path share the fill window's working coordinates.
    static func maskedComposite(overlay: UIImage, insidePath path: CGPath) -> UIImage {
        let bounds = CGRect(origin: .zero, size: overlay.size)
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: transparentFormat())
        return renderer.image { ctx in
            ctx.cgContext.saveGState()
            ctx.cgContext.addPath(path)
            ctx.cgContext.clip()
            overlay.draw(in: bounds)
            ctx.cgContext.restoreGState()
        }
    }

    /// Clears the pixels inside `path` to transparent, over `base` (canvas-sized).
    static func clear(base: UIImage, path: CGPath, using residency: RasterResidency = .shared)
        -> Result<RasterSource, RasterResidency.Failure> {
        let bounds = CGRect(origin: .zero, size: base.size)
        return RasterSource.render(size: base.size, using: residency) { context in
            base.draw(in: bounds)
            context.setBlendMode(.clear)
            context.addPath(path)
            context.fillPath()
            return true
        }
    }

    // MARK: - Automatic (magic wand) selection

    /// Flood-fills from `point` (canvas point space) across pixels within `tolerance` (0...1 fraction
    /// of the 0-255 channel range) of the starting pixel's color, 4-connected, then traces the
    /// boundary of the filled region into a `CGPath` usable both for the marching-ants overlay and
    /// for masking. Runs against `image` rendered at scale 1, so pixel coordinates equal point
    /// coordinates.
    static func floodFillMask(image: UIImage, point: CGPoint, tolerance: Double) -> CGPath? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: width * 4, space: deviceRGBColorSpace,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // `image` is a canvas-point-sized image rendered at scale 1, but its cgImage's pixel
        // dimensions can still differ slightly from the CGPoint-space width/height passed in via
        // `image.size` if scale != 1; since every caller here renders at scale 1, size == pixel count.
        let px = Int(point.x.rounded(.down)), py = Int(point.y.rounded(.down))
        guard px >= 0, px < width, py >= 0, py < height else { return nil }

        func colorAt(_ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
            let i = (y * width + x) * 4
            return (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]), Int(pixels[i + 3]))
        }
        let target = colorAt(px, py)
        let tol = tolerance * 255.0
        func matches(_ x: Int, _ y: Int) -> Bool {
            let c = colorAt(x, y)
            return abs(Double(c.0 - target.0)) <= tol && abs(Double(c.1 - target.1)) <= tol &&
                   abs(Double(c.2 - target.2)) <= tol && abs(Double(c.3 - target.3)) <= tol
        }

        var visited = [Bool](repeating: false, count: width * height)
        var stack: [(Int, Int)] = [(px, py)]
        visited[py * width + px] = true
        while let (x, y) = stack.popLast() {
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                let idx = ny * width + nx
                if !visited[idx], matches(nx, ny) {
                    visited[idx] = true
                    stack.append((nx, ny))
                }
            }
        }

        return contourPath(selected: visited, width: width, height: height)
    }

    /// Traces a boolean pixel mask into closed, axis-aligned loops. The four low bits at each
    /// grid vertex store its outgoing east/south/west/north edges: one byte per vertex, including
    /// corner contacts with two outgoing edges. There is no per-edge allocation or copied graph.
    ///
    /// Vertices are visited in row order. At a shared corner the walk turns right, staying with
    /// the selected pixel it arrived beside, so touching regions keep separate loops. Only turns
    /// are emitted; holes retain their opposite winding and straight runs need no point arrays.
    ///
    /// `maximumPointCount` limits the simplified output, not unit boundary edges. The vertex pass
    /// counts those turns exactly and refuses before constructing a CGPath. Nil preserves the
    /// existing unlimited callers. Nil output means an empty/invalid mask or a refused limit;
    /// callers supplying a limit must distinguish an empty mask from a refused nonempty one.
    static func contourPath(selected: [Bool], width: Int, height: Int,
                            maximumPointCount: Int? = nil) -> CGPath? {
        guard width > 0, height > 0, width < Int.max, height < Int.max else { return nil }
        let (pixelCount, pixelOverflow) = width.multipliedReportingOverflow(by: height)
        let vertexWidth = width + 1
        let (vertexCount, vertexOverflow) = vertexWidth.multipliedReportingOverflow(by: height + 1)
        guard !pixelOverflow, !vertexOverflow, selected.count >= pixelCount else { return nil }
        func isSelected(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && x < width && y >= 0 && y < height && selected[y * width + x]
        }

        var edges = [UInt8](repeating: 0, count: vertexCount)
        var pointCount = 0
        for y in 0...height {
            for x in 0...width {
                let upLeft = isSelected(x - 1, y - 1), upRight = isSelected(x, y - 1)
                let downLeft = isSelected(x - 1, y), downRight = isSelected(x, y)
                var outgoing: UInt8 = 0
                if downRight && !upRight { outgoing |= 1 } // east
                if downLeft && !downRight { outgoing |= 2 } // south
                if upLeft && !downLeft { outgoing |= 4 } // west
                if upRight && !upLeft { outgoing |= 8 } // north
                edges[y * vertexWidth + x] = outgoing
                let count = (upLeft ? 1 : 0) + (upRight ? 1 : 0)
                    + (downLeft ? 1 : 0) + (downRight ? 1 : 0)
                if count == 1 || count == 3 { pointCount += 1 }
                else if count == 2 && upLeft == downRight { pointCount += 2 }
                if let maximumPointCount, pointCount > maximumPointCount { return nil }
            }
        }
        guard pointCount > 0 else { return nil }

        let path = CGMutablePath()
        for start in edges.indices {
            while edges[start] != 0 {
                var current = start
                let firstHeading = edges[start].trailingZeroBitCount
                var heading = firstHeading
                var began = false
                func emit(_ vertex: Int) {
                    let point = CGPoint(x: vertex % vertexWidth, y: vertex / vertexWidth)
                    if began { path.addLine(to: point) }
                    else { path.move(to: point); began = true }
                }
                while true {
                    edges[current] &= ~(UInt8(1) << heading)
                    let next: Int
                    switch heading {
                    case 0: next = current + 1
                    case 1: next = current + vertexWidth
                    case 2: next = current - 1
                    default: next = current - vertexWidth
                    }
                    if next == start {
                        if heading != firstHeading { emit(start) }
                        break
                    }
                    let available = edges[next]
                    guard available != 0 else { return nil } // A complete mask always closes.
                    let right = (heading + 1) & 3
                    let nextHeading = available & (UInt8(1) << right) != 0
                        ? right : available.trailingZeroBitCount
                    if heading != nextHeading { emit(next) }
                    current = next
                    heading = nextHeading
                }
                path.closeSubpath()
            }
        }
        return path
    }

    // MARK: - Fill mask to vector path

    /// Converts a premultiplied-last RGBA byte buffer (e.g. the output of `MetalFillSession.fill`)
    /// into a closed `CGPath` by thresholding the alpha channel to produce a boolean mask and then
    /// tracing its contour. Used to create `VectorFillElement` geometry from the GPU flood fill.
    ///
    /// - Parameter minimumAlpha: the alpha at which a pixel counts as inside. 1 — any alpha at all —
    ///   is right for the bucket fill, whose output is a hard-edged region painted at one uniform
    ///   opacity. It is *wrong* for the lasso fill, which carries a coverage ramp along the artwork's
    ///   antialiased fringe (LASSO_FILL.md §6 step 6): tracing at `> 0` there would push the contour
    ///   out to the full threshold band. `CanvasManager.commitInteractiveFill` passes half the
    ///   gesture's opacity, which is the fringe's midpoint.
    static func pathFromAlphaMask(bytes: [UInt8], width: Int, height: Int,
                                  minimumAlpha: UInt8 = 1) -> CGPath? {
        guard width > 0, height > 0, bytes.count >= width * height * 4 else { return nil }
        let mask = (0..<(width * height)).map { bytes[$0 * 4 + 3] >= minimumAlpha }
        return contourPath(selected: mask, width: width, height: height)
    }
}
