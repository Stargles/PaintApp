import CoreGraphics
import Foundation
import Metal

/// **The live lane's picture of one Liquify gesture** (LIQUIFY.md §3 rules 5–6, §5, L3): a map and a picture over
/// the canvas that was on screen at touch-down, at the screen's resolution, both kept for the whole gesture and
/// updated a tick at a time.
///
/// - **Bounded by the screen, not the canvas** (rule 6). A Liquify stroke cannot pan or zoom, so everything it can
///   change while live is inside `region`, the visible canvas rectangle at touch-down. The grid is that rectangle at
///   `scale` texels a canvas point, `min(1, screen pixels a point)`, so its memory is read from the machine's screen
///   and admitted once (`liveBytes`), whatever the canvas size.
/// - **Work per tick is bounded by the new dabs, not the stroke** (rule 5). Each tick applies only the dabs placed
///   since the last one to the map — `M ← M ∘ D⁻¹`, one batch, one read of the old map (§8.1: a read per dab
///   smears the swept band) — and resamples only their footprint from the touch-down picture. Texels outside it
///   keep the picture they had, which the new dabs cannot change.
/// - **Coalescing.** The touch side offers the dabs not yet taken (`offer`); a tick takes all of them at once
///   (`advance`). A tick that is late leaves its dabs for the next, which applies them as one batch — none is
///   dropped, and the map does not care how they were grouped beyond the one read per batch.
///
/// The picture is the cel's whole content in `region` (backing and ink) moved as pixels: a preview. The lift
/// replays the gesture once at full resolution from the original pixels and points (§5), so nothing here is saved.
///
/// **One lane at a time.** `advance` runs on the lane that owns the gesture (one job in flight); `offer` runs on
/// main. They share only the pending range, under `lock`.
nonisolated final class LiquifyLive: @unchecked Sendable {
    /// The visible canvas rectangle at touch-down, in canvas points, integral.
    let region: CGRect
    /// Texels a canvas point.
    let scale: CGFloat
    let width: Int, height: Int
    /// A grid texel carried to the field (the gesture's ink space).
    let space: LiquifyDabs.Space
    /// The longest field distance one grid texel spans — what the grab's flat core is widened by (`LiquifyField.minimumCore`).
    let fieldPerTexel: CGFloat
    /// Texels the dabs' maps have written — the structural count §9.2 bounds per dab.
    private(set) var texelUpdates = 0
    private(set) var ticks = 0

    /// Push: where the follower stood at touch-down, and the narrowest grab core it has had since (field space).
    private var touchDown: CGPoint?
    private var narrowestCore = CGFloat.infinity
    /// Push with a selection: a dab's swept core has touched the wall's ramp, so the core is no longer a pure
    /// translation of the touch-down ink and is left to the batch for the rest of the gesture.
    private var wallReached = false

    private let lock = NSLock()
    private var pending: (field: LiquifyField, range: Range<Int>)?
    private var taken = 0

    private let engine: MetalWarpEngine?
    private let map: WarpMap
    private var source: [UInt8] = []
    private var sourceTexture: MTLTexture?
    private var output: MTLTexture?
    private var picture: [UInt8] = []
    /// The live peak, admitted once by `prepare` on the lane (SCHEDULER.md rule 5); held for the gesture's life by
    /// this object and by every picture it hands the presenter.
    private(set) var grant: MemoryBudget.Grant?
    /// The memory manager refused the live peak (`prepare`) — the notice names memory as the cause.
    private(set) var wasRefused = false

    /// Bytes a live gesture holds on a grid of `texels`: the touch-down picture (bytes and texture), the result
    /// (texture and bytes), the image a tick hands the presenter and the presenter's two surfaces (4 bytes a texel
    /// each), and the map where it is written (8 bytes a texel, at most the grid).
    static func liveBytes(texels: Int) -> Int { texels * (4 * 7 + 8) }

    /// The grid for `visible` (canvas points) on a screen showing `pixelsPerPoint` screen pixels a canvas point.
    static func grid(visible: CGRect, canvas: CGSize, pixelsPerPoint: CGFloat) -> (region: CGRect, scale: CGFloat)? {
        let region = visible.integral.intersection(CGRect(origin: .zero, size: canvas))
        guard !region.isNull, region.width >= 1, region.height >= 1, pixelsPerPoint > 0 else { return nil }
        return (region, min(1, pixelsPerPoint))
    }

    /// **The gesture's geometry, at touch-down on main**: the grid over `region` at `scale` and how a grid texel
    /// reaches the field (`bridge` carries a canvas point to the field). Pointer work only — nothing is admitted or
    /// allocated for the picture until `prepare` runs on the lane. Nil when the region is empty or the bridge cannot
    /// be inverted.
    init?(region: CGRect, scale: CGFloat, bridge: PoseMap?, engine: MetalWarpEngine? = MetalWarpEngine.shared) {
        let width = max(1, Int((region.width * scale).rounded(.up)))
        let height = max(1, Int((region.height * scale).rounded(.up)))
        let toCanvas = CGAffineTransform(a: 1 / scale, b: 0, c: 0, d: 1 / scale, tx: region.minX, ty: region.minY)
        let carry = PoseMap(toCanvas).concatenating(bridge ?? .identity)
        guard !region.isNull, !region.isEmpty, scale > 0, let space = LiquifyDabs.Space(bridge: carry),
              let map = WarpMap(rect: CGRect(x: 0, y: 0, width: width, height: height)) else { return nil }
        let o = space.field(.zero) ?? .zero
        let ax = space.field(CGPoint(x: 1, y: 0)) ?? o, ay = space.field(CGPoint(x: 0, y: 1)) ?? o
        self.fieldPerTexel = max(hypot(ax.x - o.x, ax.y - o.y), hypot(ay.x - o.x, ay.y - o.y))
        self.region = region; self.scale = scale; self.width = width; self.height = height
        self.space = space
        self.engine = engine
        self.map = map
    }

    /// The geometry and the touch-down picture at once (tests and the bench). Nil when either is refused.
    convenience init?(region: CGRect, scale: CGFloat, picture: [UInt8], bridge: PoseMap?,
                      engine: MetalWarpEngine? = MetalWarpEngine.shared) {
        self.init(region: region, scale: scale, bridge: bridge, engine: engine)
        guard prepare(picture: picture) else { return nil }
    }

    /// Whether `prepare` has admitted the live peak and holds the touch-down picture.
    var isPrepared: Bool { grant != nil }

    /// **The touch-down picture, on the lane** — the first tick's work: admits the live peak once from the memory
    /// manager and keeps `picture` (the cel's content over `region` at `scale`, premultiplied RGBA8,
    /// `width`×`height`) as the source every tick resamples. False when the manager refuses the peak or the bytes
    /// are the wrong size — the caller says so before any ink moves.
    func prepare(picture: [UInt8]) -> Bool {
        guard grant == nil, picture.count == width * height * 4 else { return false }
        guard let grant = MemoryBudget.shared.admit(Self.liveBytes(texels: width * height)) else {
            wasRefused = true
            return false
        }
        self.grant = grant
        self.source = picture
        self.picture = picture
        return true
    }

    // MARK: The touch side

    /// **Offers the gesture's dabs from the first one no tick has taken to the end** — on main, after the walk
    /// appended them. A newer offer replaces an older one not yet taken: it holds the same dabs and more.
    func offer(_ field: LiquifyField) {
        while true {
            lock.lock(); let from = taken; lock.unlock()
            let end = field.steps.count
            guard end > from else { return }
            let part = field.slice(from..<end, minimumCore: 4 * fieldPerTexel)
            lock.lock()
            if taken == from {
                pending = (part, from..<end)
                lock.unlock()
                return
            }
            lock.unlock()
        }
    }

    /// The dabs a tick has applied.
    var appliedCount: Int { lock.lock(); defer { lock.unlock() }; return taken }

    // MARK: The lane

    /// **One tick**: takes every dab offered since the last, applies them to the map as one batch and resamples
    /// their footprint. Returns the grid rectangle that changed, `.null` when nothing was offered, nil when neither
    /// the GPU nor the CPU path could apply them (the picture is then as it was).
    @discardableResult
    func advance() -> CGRect? {
        guard isPrepared else { return nil }
        lock.lock()
        let next = pending
        pending = nil
        if let next { taken = next.range.upperBound }
        lock.unlock()
        guard let field = next?.field, !field.isEmpty else { return .null }
        ticks += 1
        guard let footprints = LiquifyDabs.footprints(of: field, in: space) else { return nil }
        let grid = CGRect(x: 0, y: 0, width: width, height: height)
        let dirty = footprints.reduce(CGRect.null) { $0.union($1) }.intersection(grid).integral
        guard !dirty.isNull, !dirty.isEmpty else { return .null }
        texelUpdates += footprints.reduce(0) { total, box in
            let clipped = box.intersection(grid)
            return total + (clipped.isNull ? 0 : Int(clipped.width * clipped.height))
        }
        if gpuAdvance(field, dirty: dirty) { return dirty }
        guard LiquifyDabs.referenceApply(field, in: space, to: map), pinCore(field),
              let warped = map.referenceWarp(source: source, sourceRect: grid, destination: dirty) else { return nil }
        write(warped, into: dirty)
        return dirty
    }

    /// The picture as the last tick left it: premultiplied RGBA8, `width`×`height`, a copy the presenter owns.
    func image() -> CGImage? {
        guard isPrepared else { return nil }
        let data = picture.withUnsafeBytes { Data($0) } as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The picture's bytes (tests and the bench read them).
    var pictureBytes: [UInt8] { picture }

    // MARK: Private

    /// The GPU half: the batch into the map and the dirty rectangle's resample in one command buffer, waited for on
    /// this lane. False — nothing applied — when the GPU path refuses; the CPU reference then applies the batch.
    private func gpuAdvance(_ field: LiquifyField, dirty: CGRect) -> Bool {
        guard let engine, engine.mapState != nil else { return false }
        if sourceTexture == nil {
            guard let input = engine.makeTexture(width: width, height: height, usage: [.shaderRead]),
                  let result = engine.makeTexture(width: width, height: height, usage: [.shaderWrite]) else { return false }
            source.withUnsafeBytes { raw in
                input.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                              withBytes: raw.baseAddress!, bytesPerRow: width * 4)
            }
            sourceTexture = input; output = result
        }
        guard let input = sourceTexture, let result = output,
              let mapCommands = engine.queue.makeCommandBuffer(),
              let batch = engine.encodeLiquifyDabs(field, in: space, into: map, commands: mapCommands) else { return false }
        defer { batch.release() }
        // The batch, then the pinned core (on the CPU, between the two command buffers), then the resample.
        mapCommands.commit(); mapCommands.waitUntilCompleted()
        guard mapCommands.error == nil else { return false }
        _ = pinCore(field) // a refused tile leaves the batch's own core, which is still a picture
        guard let commands = engine.queue.makeCommandBuffer() else { return false }
        let x = Int(dirty.minX), y = Int(dirty.minY), w = Int(dirty.width), h = Int(dirty.height)
        guard engine.encodeWarpThroughMap(map, source: input, sourceOrigin: (0, 0), destination: dirty,
                                          into: result, at: (x, y), commands: commands) else {
            // The batch has run: resample on the CPU from the updated map.
            let grid = CGRect(x: 0, y: 0, width: width, height: height)
            guard let warped = map.referenceWarp(source: source, sourceRect: grid, destination: dirty) else { return false }
            write(warped, into: dirty)
            return true
        }
        let done = DispatchSemaphore(value: 0)
        commands.addCompletedHandler { _ in done.signal() }
        commands.commit()
        done.wait()
        guard commands.error == nil else { return false }
        picture.withUnsafeMutableBytes { raw in
            result.getBytes(raw.baseAddress! + (y * width + x) * 4, bytesPerRow: width * 4,
                            from: MTLRegionMake2D(x, y, w, h), mipmapLevel: 0)
        }
        return true
    }

    /// **The grab's core, written exactly** (Push only). Inside the flat core every point moves with the follower, so
    /// the ink there is the ink that was there at touch-down, carried by the follower's whole travel: `M(y) = y − T`.
    /// The batch reaches the same value by reading the old map bilinearly, which is exact only where the old map is a
    /// translation across the read's stencil — so each read wears the exact zone in by about a texel, and after a few
    /// ticks the error reaches the pen and compounds (MEASURED: 114 texels over 126 ticks, `LiquifyLiveLogicTests`).
    /// Writing the core from `T` each tick restores it.
    ///
    /// **With a selection the lasso edge is a wall** (owner, Dec 4, Q3): the core is pinned only while every dab's swept
    /// core has stayed inside the selection clear of the wall's ramp — there the selection changes nothing, so the core
    /// is exactly the touch-down ink translated by `T`, and pinning it moves nothing the wall holds. The first dab whose
    /// core reaches the ramp ends pinning for the gesture: from then on the wall stops part of the grab, and the batch
    /// alone (which respects the wall) carries it.
    private func pinCore(_ field: LiquifyField) -> Bool {
        guard field.mode == .push, !wallReached, let first = field.steps.first, let last = field.steps.last
        else { return true }
        if touchDown == nil { touchDown = first.center }
        for step in field.steps {
            let core = field.core(radius: step.radius)
            narrowestCore = min(narrowestCore, core)
            if !field.isClearOfWall(step.center, radius: core + hypot(step.travel.x, step.travel.y)) { wallReached = true }
        }
        guard !wallReached, let touchDown else { return true }
        let pen = CGPoint(x: last.center.x + last.travel.x, y: last.center.y + last.travel.y)
        let travel = CGPoint(x: pen.x - touchDown.x, y: pen.y - touchDown.y)
        let radius = narrowestCore - fieldPerTexel
        guard radius > 0, let box = space.pixelBounds(of: CGRect(x: pen.x - radius, y: pen.y - radius,
                                                                 width: 2 * radius, height: 2 * radius)) else { return true }
        let grid = CGRect(x: 0, y: 0, width: width, height: height)
        let region = box.insetBy(dx: -1, dy: -1).intersection(grid)
        guard !region.isNull, !region.isEmpty else { return true }
        var inside: [(Int, Int, SIMD2<Float>)] = []
        for y in Int(region.minY)..<Int(region.maxY) { for x in Int(region.minX)..<Int(region.maxX) {
            let centre = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
            guard let f = space.field(centre), hypot(f.x - pen.x, f.y - pen.y) < radius,
                  let from = space.pixel(CGPoint(x: f.x - travel.x, y: f.y - travel.y)) else { continue }
            inside.append((x, y, SIMD2<Float>(Float(from.x - centre.x), Float(from.y - centre.y))))
        } }
        guard !inside.isEmpty else { return true }
        var values: [Int: SIMD2<Float>] = [:]
        for (x, y, d) in inside { values[y * width + x] = d }
        return map.writeDisplacements(over: region) { x, y in
            values[y * width + x] ?? map.displacement(x: x, y: y)
        }
    }

    private func write(_ bytes: [UInt8], into rect: CGRect) {
        let x = Int(rect.minX), y = Int(rect.minY), w = Int(rect.width), h = Int(rect.height)
        picture.withUnsafeMutableBytes { out in
            bytes.withUnsafeBytes { input in
                for row in 0..<h {
                    memcpy(out.baseAddress! + ((y + row) * width + x) * 4, input.baseAddress! + row * w * 4, w * 4)
                }
            }
        }
    }
}
