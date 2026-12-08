import XCTest
import UIKit

/// **The app's memory budgets, asserted as one table rather than recited in five doc comments.**
///
/// PERFORMANCE.md item 13 asked for the static budgets to be reconciled so they stop contradicting one
/// another; since S4 undo keeps no budget of its own (its steps are entries in the one manager), and
/// **this file is the reconciliation**,
/// because a reconciliation that lives only in prose is a claim that drifts the first time somebody
/// edits one of the five constants. `PerfBaselineTests.testTheOwnersCrashSceneCostsMoreTextureThanA3GBDeviceCanHold`
/// is the precedent — a table in a comment, asserted rather than recited.
///
/// **The second half of the file is the audit rather than the table** — BUGS.md's memory-allocation
/// audit names sites that cost bytes nothing declares and nothing evicts, and the ones stage 0 of
/// RENDER.md §5 closes are pinned here: what an undrawn tier renders to, what a thumbnail leaves in
/// the flatten memo, and which caches a backgrounded app actually drops.
///
/// Headless throughout: arithmetic over pure-logic types, plus the cases that post a notification or
/// build a fixture cel and read what it left resident.
final class MemoryBudgetLogicTests: XCTestCase {

    /// The one budget's total before a test narrowed it — the device's, which `shared` starts at.
    private static let originalTotal = MemoryBudget.deviceTotalBytes

    /// Room in the one budget for exactly `bytes` beyond what is held now.
    private func allowOnly(_ bytes: Int) {
        let held = MemoryBudget.shared.heldBytes
        MemoryBudget.shared.totalBytes = bytes > Int.max / 2 ? Int.max / 2 : held + bytes
    }

    private func restoreBudget() { MemoryBudget.shared.totalBytes = Self.originalTotal }


    private static let mib = 1024 * 1024

    private func step(_ cost: Int, label: HistoryActionLabel = .brushStroke) -> UndoHistory.Action {
        UndoHistory.Action(label: label, cost: cost, undo: {}, redo: {})
    }

    // MARK: - Undo steps are entries in the one manager (TODO (6), S4)

    /// **Undo has no cap of its own, and memory never takes a step** (owner, TODO.md (9)(h), (13)): its
    /// steps are entries charged in the one budget, and settling past the budget — what a cache does after
    /// charging a memo — takes what can be made again and leaves every undo step, however far over.
    func testSettlingPastTheBudgetTakesTheMemoAndNoUndoStep() {
        let budget = MemoryBudget(totalBytes: 100)
        let history = UndoHistory(budget: budget)
        var stacksChanged = 0
        history.onStacksChanged = { stacksChanged += 1 }
        for _ in 0..<4 { history.record(step(30)) }
        XCTAssertEqual(budget.heldBytes, 120, "every step is charged in the one budget")
        var memoEvicted = false
        let memo = budget.entry("memo", nextUse: .unlikely, comesBack: .rebuild(ms: 500)) { memoEvicted = true }
        memo.update(bytes: 30)
        budget.settle()
        XCTAssertTrue(memoEvicted, "settling takes what can be made again")
        XCTAssertEqual(history.undoStack.count, 4, "and no undo step, though the history alone is past the budget")
        history.record(step(500))
        budget.settle()
        XCTAssertEqual(history.undoStack.count, 5, "an oversized step costs the history nothing either")
        XCTAssertEqual(budget.heldBytes, 620)
        XCTAssertEqual(stacksChanged, 0, "nothing went, so nothing was refreshed")
        withExtendedLifetime(memo) {}
    }

    /// **Nothing that asks for room takes an undo step** — it is the artist's work and comes back from
    /// nowhere. R2 and R3 are refused; an answer takes every picture that can be made again and is then
    /// granted the rest past the budget (TODO.md queue (13): a direct action is never refused for memory),
    /// with the history whole.
    func testNoAskerTakesAnUndoStepAndAnAnswerIsGrantedPastTheBudgetInstead() throws {
        let budget = MemoryBudget(totalBytes: 100)
        let history = UndoHistory(budget: budget)
        history.record(step(40))
        history.record(step(20))
        var memoEvicted = false
        let memo = budget.entry("memo", nextUse: .unlikely, comesBack: .rebuild(ms: 500)) { memoEvicted = true }
        memo.update(bytes: 30)
        // 10 free and a 30-byte memo: 50 would need the older undo step too.
        XCTAssertNil(budget.admit(50, as: .later), "background work takes no undo step")
        XCTAssertFalse(memoEvicted, "and a request it cannot meet costs nothing on the way to its refusal")
        XCTAssertEqual(history.undoStack.count, 2)
        let answer = try XCTUnwrap(budget.admit(70, as: .answer), "an answer is never refused")
        XCTAssertTrue(memoEvicted, "an answer takes the memo, which can be made again, first")
        XCTAssertEqual(history.undoStack.count, 2, "and no undo step: the rest is granted past the budget")
        XCTAssertEqual(budget.overdrafts, 1, "which the census counts")
        XCTAssertEqual(budget.heldBytes, 130, "60 of undo and the 70 granted")
        XCTAssertNil(budget.admit(1, as: .later), "background work waits while an answer holds the overdraft")
        answer.release()
        XCTAssertNotNil(budget.admit(1, as: .later), "and is admitted once it is handed back")
    }

    /// **The system's pressure takes the caches and never an undo step** — a warning or leaving the
    /// foreground, however often.
    func testPressureTakesTheCachesAndNeverAnUndoStep() {
        let budget = MemoryBudget(totalBytes: 1_000)
        let history = UndoHistory(budget: budget)
        for _ in 0..<3 { history.record(step(100)) }
        var evicted: [String] = []
        let memo = budget.entry("memo", nextUse: .unlikely, comesBack: .rebuild(ms: 500)) { evicted.append("memo") }
        memo.update(bytes: 400)
        budget.trim(for: .background)
        XCTAssertEqual(evicted, ["memo"])
        XCTAssertEqual(history.undoStack.count, 3, "a background keeps every undo step")
        memo.update(bytes: 400)
        budget.trim(for: .warning)
        XCTAssertEqual(evicted, ["memo", "memo"], "a warning takes what can be rebuilt first")
        XCTAssertEqual(history.undoStack.count, 3, "and keeps every undo step")
        budget.trim(for: .warning)
        budget.trim(for: .background)
        XCTAssertEqual(history.undoStack.count, 3, "however often it comes")
        XCTAssertEqual(budget.heldBytes, 300)
    }

    // MARK: - The eviction order and the reserve (S4)

    /// **One order across every feature**: least needed first, then cheapest to get back per byte,
    /// then least recently used.
    func testVictimsGoByNextUseThenCostToGetBackThenRecency() throws {
        let budget = MemoryBudget(totalBytes: 100)
        var evicted: [String] = []
        func entry(_ name: String, _ nextUse: MemoryBudget.NextUse, _ comesBack: MemoryBudget.ComesBack) -> MemoryBudget.Entry {
            let made = budget.entry(name, nextUse: nextUse, comesBack: comesBack) { evicted.append(name) }
            made.update(bytes: 20)
            return made
        }
        let kept = [entry("walk", .unlikely, .rebuild(ms: 500)), entry("decode", .unlikely, .disk(ms: 10)),
                    entry("next frame", .soon(rank: 0)  , .disk(ms: 10)), entry("far frame", .soon(rank: 3), .disk(ms: 10)),
                    entry("shown", .now, .rebuild(ms: 500))]
        let grant = try XCTUnwrap(budget.admit(80, as: .answer))
        XCTAssertEqual(evicted, ["decode", "walk", "far frame", "next frame"])
        XCTAssertNotNil(budget.admit(1, as: .answer), "an answer past everything it may take is still granted")
        XCTAssertEqual(evicted, ["decode", "walk", "far frame", "next frame"], "and what is on screen is never taken")
        withExtendedLifetime((kept, grant)) {}
    }

    /// **The answers' reserve**: R2 and R3 cannot be granted the last bytes an answer may need, and a
    /// floor keeps a feature's last frame against them.
    func testTheReserveAndTheFloorsHoldAgainstBackgroundWorkOnly() throws {
        let budget = MemoryBudget(totalBytes: 1_000)
        budget.reserveForAnswers(pictureBytes: 100)
        XCTAssertEqual(budget.answerReserveBytes, 100, "one picture")
        budget.reserveForAnswers(pictureBytes: 1_000)
        XCTAssertEqual(budget.answerReserveBytes, 200, "at most a fifth of the budget")
        XCTAssertNil(budget.admit(801, as: .soon), "R2 stops short of the reserve")
        let background = try XCTUnwrap(budget.admit(800, as: .later))
        let answer = try XCTUnwrap(budget.admit(200, as: .answer), "an answer takes the reserve")
        withExtendedLifetime((background, answer)) {}

        // The reserve is room an answer can *reach*: a picture it may evict counts toward it, an undo
        // step (taken last) and what is on screen do not.
        let reachable = MemoryBudget(totalBytes: 1_000)
        reachable.reserveForAnswers(pictureBytes: 200)
        let memo = reachable.entry("memo", nextUse: .unlikely, comesBack: .rebuild(ms: 500)) {}
        memo.update(bytes: 150)
        let shown = reachable.entry("shown", nextUse: .now, comesBack: .rebuild(ms: 500)) {}
        shown.update(bytes: 300)
        let history = UndoHistory(budget: reachable)
        history.record(step(100))
        history.record(step(1))
        // Held 551; free 449; an answer reaches 449 + the memo's 150, so R3 is held back by 50, not 200.
        XCTAssertNil(reachable.admit(400, as: .later), "R3 stops where the reserve would fall short")
        let bake = try XCTUnwrap(reachable.admit(399, as: .later),
                                 "and is not held back by the part of the reserve an answer can evict")
        let late = try XCTUnwrap(reachable.admit(200, as: .answer), "the answer still gets its reserve")
        XCTAssertEqual(history.undoStack.count, 2, "from the memo, not from the artist's history")
        withExtendedLifetime((memo, shown, bake, late)) {}

        let floored = MemoryBudget(totalBytes: 100)
        floored.setFloor(30, for: "ring")
        var frames: [MemoryBudget.Entry] = []
        for _ in 0..<2 {
            let frame = floored.entry("ring", nextUse: .unlikely, comesBack: .disk(ms: 10)) {}
            frame.update(bytes: 30)
            frames.append(frame)
        }
        let later = try XCTUnwrap(floored.admit(70, as: .later), "R3 takes one frame — the other is the ring's floor")
        XCTAssertNil(floored.admit(30, as: .later), "and not the floor, while the first grant is held")
        XCTAssertNotNil(floored.admit(30, as: .answer), "an answer goes below a floor")
        withExtendedLifetime((later, frames)) {}
    }

    /// **A window draw's strips ask for their working memory from free room** (TODO (9)(g),
    /// `BakedFrameWindow.draw`) and are drawn thinner without it — never evicting a kept picture for a
    /// transient.
    func testAShrinkingWindowDrawCountsItsStripsOrDrawsThinnerOnes() throws {
        XCTAssertLessThan(CanvasFilter.refusedStripSourcePixels, CanvasFilter.stripSourcePixels,
                          "a refused draw has a smaller strip to fall back to")
        let budget = MemoryBudget(totalBytes: 100)
        var evicted = false
        let memo = budget.entry("memo", nextUse: .unlikely, comesBack: .rebuild(ms: 500)) { evicted = true }
        memo.update(bytes: 60)
        let roomy = try XCTUnwrap(budget.admitFromFree(40))
        XCTAssertEqual(budget.heldBytes, 100, "the strips' memory is held while the draw runs")
        XCTAssertNil(budget.admitFromFree(40), "no room: the draw goes on with thinner strips")
        XCTAssertFalse(evicted, "and evicts nothing for it")
        roomy.release()
        XCTAssertEqual(budget.heldBytes, 60)
        withExtendedLifetime(memo) {}
    }


    /// What the budget is *worth*, in the two units an artist would recognise — **driven through the
    /// production path, because computing it by hand is how it stayed wrong for so long.**
    ///
    /// This case used to be arithmetic all the way down: it multiplied `2 * w * h * 4` itself and
    /// divided the budget by it. Every number it printed was right and the code charged **zero**
    /// `registerUndoableCelChange` mandates that a commit path hand
    /// its flattened result over as a `RasterLayerTexture` and pass nil for `newBaked`, and
    /// the cost was computed from those nils — so Move, Clear, Fill and Add Text each recorded a
    /// step of size 0, `UndoHistory.trim()` (which evicts by cost) could never reach one, and a test
    /// that never called the function could not see any of it.
    ///
    /// So the first assertion below is now a real `CanvasManager` doing a real whole-cel commit, and
    /// the arithmetic that follows is measured against what `history.currentCost` says rather than
    /// against a second copy of the formula.
    @MainActor
    func testWhatTheBudgetHoldsInWholeCelOperationsAtTheOwnersCanvas() throws {
        let owners = CGSize(width: 2048, height: 1024)
        // A whole-cel operation (a fill, a clear, a move commit, a text bake) retains a before *and*
        // an after buffer at canvas size.
        let wholeCelStep = 2 * Int(owners.width) * Int(owners.height) * 4

        let manager = CanvasManager()
        manager.canvasSize = owners
        manager.addLayer()
        let layerID = manager.layers[0].id
        let celID = manager.layers[0].cels[0].id
        let whole = CGRect(origin: .zero, size: owners)
        // Both sides have pixels, which is what a commit over existing artwork looks like. A blank
        // before-state is the other case and is charged nothing — `RasterLayerTexture.approximateCost`
        // asks `hasContent`, not the canvas size.
        let before = try CanvasFixture.rasterTexture(
            CanvasFixture.solidImage(.red, rect: whole, size: owners), size: owners)
        let after = try CanvasFixture.rasterTexture(
            CanvasFixture.solidImage(.blue, rect: whole, size: owners), size: owners)
        manager.layers[0].cels[0].raster = before
        // `addLayer` is itself an undoable step, so the history is not empty by the time the fixture
        // is standing up. Cleared rather than subtracted, so the number asserted below is the commit's
        // own cost and not a difference that would still read right if both halves moved.
        manager.history.removeAll()
        XCTAssertEqual(manager.history.currentCost, 0, "Control: the commit below is the only step recorded")
        // The one budget is the process's: another live manager's newest step is charged there too.
        let othersNewest = MemoryBudget.shared.entryBytes(named: UndoHistory.budgetName, nextUse: .now)

        manager.registerUndoableCelChange(layerID: layerID, celID: celID,
                                          oldRaster: before, oldBaked: nil,
                                          newRaster: after, newBaked: nil,
                                          label: .fill)

        XCTAssertEqual(manager.history.currentPictureBytes, wholeCelStep,
                       "One whole-cel commit keeps both canvas buffers alive")
        XCTAssertEqual(wholeCelStep, 16 * Self.mib)
        XCTAssertEqual(MemoryBudget.shared.entryBytes(named: UndoHistory.budgetName, nextUse: .now) - othersNewest, 0,
                       "and charges the budget none of them: they are RasterResidency's, which can write them out")
    }

    /// **The charge is for a bitmap, not for a canvas size**, which is what keeps the fix above from
    /// turning every commit on an untouched cel into 16 MiB of imaginary retention.
    ///
    /// `RasterLayerTexture` allocates its `CGContext` on the first stamp and not before, so a cel
    /// nobody has drawn on holds nothing whatever its `size` says. The first stroke on a fresh cel
    /// hands `registerUndoableCelChange` exactly that pair — a blank before and a drawn after — and
    /// charging the blank one would make an empty document read as half a budget's worth of history.
    @MainActor
    func testABlankRasterIsChargedNothingWhateverItsCanvasSizeSays() throws {
        let owners = CGSize(width: 2048, height: 1024)
        let blank = RasterLayerTexture(size: owners)
        XCTAssertFalse(blank.hasContent, "Premise: a texture with no bitmap")
        XCTAssertEqual(blank.approximateCost, 0)

        let drawn = try CanvasFixture.rasterTexture(
            CanvasFixture.solidImage(.red, rect: CGRect(origin: .zero, size: owners), size: owners),
            size: owners)
        XCTAssertEqual(drawn.approximateCost, Int(owners.width) * Int(owners.height) * 4)

        let manager = CanvasManager()
        manager.canvasSize = owners
        manager.addLayer()
        manager.history.removeAll()   // `addLayer` records a step of its own — see the case above
        manager.registerUndoableCelChange(layerID: manager.layers[0].id, celID: manager.layers[0].cels[0].id,
                                          oldRaster: blank, oldBaked: nil,
                                          newRaster: drawn, newBaked: nil,
                                          label: .fill)
        XCTAssertEqual(manager.history.currentPictureBytes, drawn.approximateCost,
                       "The first commit on a blank cel keeps one buffer, not two")
    }

    // MARK: - The audit (BUGS.md "Memory allocation audit", RENDER.md §5 stage 0)

    /// **A tier with no bitmap renders to one shared pixel, not to a canvas of nothing.**
    ///
    /// Every vector cel carries an empty `RasterLayerTexture`, and `renderToUIImage()` used to answer
    /// one with a freshly minted canvas-sized transparent `UIImage` *and memoise it on the texture* —
    /// a memo with no budget, no eviction and no pressure hook. 300 vector cels at the owner's canvas
    /// is 2.4 GB of nothing, and it is not hypothetical residency: `startThumbnailBackfill` walks
    /// every cel in the document the moment a project is opened.
    ///
    /// **Identity across two different textures is the assertion, not size**, because size alone does
    /// not distinguish "small" from "shared": a 1×1 minted per cel would pass a size check and still
    /// be a per-cel retention of exactly the kind this is about.
    func testABlankRasterTierRendersToOneSharedPixelRatherThanACanvasOfNothing() throws {
        let canvas = CGSize(width: 2048, height: 1024)
        let blank = RasterLayerTexture.empty(size: canvas)
        XCTAssertFalse(blank.hasContent, "control: an untouched tier has no bitmap")

        XCTAssertEqual(try blank.renderToUIImage().get().size, CGSize(width: 1, height: 1),
                       "a tier with no bitmap must not render to a canvas-sized sheet of transparency")

        let second = RasterLayerTexture.empty(size: canvas)
        XCTAssertTrue(try blank.renderToUIImage().get() === second.renderToUIImage().get(),
                      "and it has to be *shared* — one image for every blank tier in the document, not one each")
        XCTAssertFalse(blank.hasContent, "asking must not have allocated the bitmap either")
    }

    /// The same claim through `PixelOps.rasterize`, which is the caller the 2.4 GB went through.
    ///
    /// A cel's flatten reads all four tiers, and on a vector cel the raster one is empty — so it is
    /// skipped rather than stretched over the canvas, and the flatten leaves the texture exactly as it
    /// found it. The flatten's own size is asserted first: bounding the tier must not shrink the
    /// picture the cel actually has.
    func testFlatteningAVectorCelLeavesNothingMemoisedOnItsEmptyRasterTier() throws {
        let canvas = CGSize(width: 512, height: 256)
        var cel = Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: canvas))
        cel.vector = VectorCanvas(
            size: canvas,
            fills: [VectorFillElement(path: CGPath(ellipseIn: CGRect(x: 16, y: 16, width: 64, height: 64),
                                                   transform: nil),
                                      color: CodableColor(red: 0, green: 0, blue: 1, alpha: 1))])

        let flattened = try XCTUnwrap(PixelOps.rasterize(cel: cel, canvasSize: canvas, memoize: false))
        XCTAssertEqual(flattened.size, canvas, "control: the flatten is canvas-sized — this cel has content")

        XCTAssertFalse(cel.raster.hasContent, "flattening must not allocate the empty tier's bitmap")
        XCTAssertEqual(try cel.raster.renderToUIImage().get().size, CGSize(width: 1, height: 1),
                       "and must not leave a canvas-sized image memoised on it — that memo is the 2.4 GB")
    }

    /// **A 120 pt tile must not mint a native-size entry in the flatten memo.**
    ///
    /// `PixelOps.RasterizeKey` carries width and height, so a thumbnail flattened at canvas size is a
    /// *different* entry from the one the sandwich holds for the same cel at its clamped render size.
    /// Both are canvas-sized: 64 MiB apiece at 4096², where six layers of sandwich already want
    /// 201 MiB against a 192 MiB budget, so the two working sets evicted each other and every rebuild
    /// ran cold. At 2048×1024 the same pair is 48 MiB and nothing showed — which is why the freeze
    /// RENDER.md §3.1 describes is a large-canvas symptom.
    ///
    /// The tile's own geometry is asserted alongside, because bounding the flatten must not move it.
    func testACelThumbnailFlattensIntoItsOwnBoundRatherThanTheWholeCanvas() throws {
        let canvas = CGSize(width: 1024, height: 512)
        let canvasEntryBytes = Int(canvas.width) * Int(canvas.height) * 4
        var cel = Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: canvas))
        cel.bakedImage = try CanvasFixture.rasterSource(CanvasFixture.solidImage(.red,
            rect: CGRect(x: 0, y: 0, width: 400, height: 200), size: canvas))

        PixelOps.clearRasterizeCache()
        defer { PixelOps.clearRasterizeCache() }
        let tile = try XCTUnwrap(CanvasManager.celThumbnailImage(for: cel, canvasSize: canvas))

        XCTAssertEqual(tile.size, CGSize(width: 120, height: 60),
                       "the tile itself must not move — only what it is flattened from")
        XCTAssertGreaterThan(PixelOps.rasterizeCacheBytes, 0,
                             "control: the thumbnail path goes through the memo, or the bound below proves nothing")
        XCTAssertLessThan(PixelOps.rasterizeCacheBytes, canvasEntryBytes / 2,
                          "a tile must not leave a canvas-sized entry behind — that is what evicts the sandwich's")
    }

    /// **Both caches that dropped only on a memory warning now drop on backgrounding too.**
    ///
    /// PERFORMANCE.md item 12 records that the warning never fires on the owner's device, so a cache
    /// wired to it alone sits at its high-water mark for as long as the artist is in another app.
    /// `PixelOps` and the Metal engine already take both events — `CompositorParityLogicTests`
    /// `testEnteringBackgroundPurgesTheUploadCacheAndTheRasterizeCache` is that pair — and these two
    /// are the pair the audit's item 9 names.
    ///
    /// Both halves are populated first and asserted non-empty, so a cache that had never held anything
    /// could not pass by being empty all along.
    @MainActor
    func testEnteringBackgroundDropsTheMaskCacheAndTheOnionSkinCache() {
        MaskResolver.clearCache()
        OnionSkinRasterCache.removeAll()
        defer {
            MaskResolver.clearCache()
            OnionSkinRasterCache.removeAll()
        }

        let manager = CanvasFixture.manager(layerCount: 2)
        CanvasFixture.setBakedContent(manager, layerIndex: 0,
                                      CanvasFixture.solidImage(.red, rect: CGRect(x: 0, y: 0, width: 32, height: 64)))
        CanvasFixture.setBakedContent(manager, layerIndex: 1,
                                      CanvasFixture.solidImage(.blue,
                                                               rect: CGRect(origin: .zero, size: CanvasFixture.canvasSize)))
        manager.layers[1].alphaMask = AlphaMask(sources: [.layer(manager.layers[0].id)])

        guard let mask = manager.layers[1].alphaMask,
              let request = manager.makeRenderRequest(atFrame: 0, includeBackground: false),
              MaskResolver.coverage(for: [mask], of: request) != nil else {
            return XCTFail("The mask must resolve")
        }
        // A *reduced* size, or the onion skin hands back the compositor's own memo and stores nothing
        // of its own — see `OnionSkinRasterCache.image(for:canvasSize:at:)`.
        _ = OnionSkinRasterCache.image(for: manager.layers[1].cels[0],
                                       canvasSize: CanvasFixture.canvasSize,
                                       at: CGSize(width: 32, height: 32))

        XCTAssertGreaterThan(MaskResolver.cacheEntryCount, 0,
                             "control: the mask cache must be warm, or the purge below proves nothing")
        XCTAssertGreaterThan(OnionSkinRasterCache.residentBytes, 0,
                             "control: the onion skin cache must be warm too")

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)

        XCTAssertEqual(MaskResolver.cacheEntryCount, 0,
                       "Backgrounding must drop resolved masks — the memory warning is the event that never arrives")
        XCTAssertEqual(OnionSkinRasterCache.residentBytes, 0,
                       "and the onion skin's reduced flattens with them")
    }

    // MARK: - RENDER.md §5 stage 7 — the count-only caches, the seam, and the undo charge

    /// A 2048x1024 vector cel, for the caches that are bounded in bytes rather than in entries. One
    /// stroke, because an empty canvas renders to a shared 1×1 and memoizes nothing.
    private func ownersCanvasCel() -> VectorCanvas {
        let canvas = VectorCanvas.empty(size: CGSize(width: 2048, height: 1024))
        var samples = StrokeSamples(channels: .pressureOnly)
        for step in 0..<8 {
            samples.append(VectorSample(x: 100 + CGFloat(step) * 40, y: 200, pressure: 0.7))
        }
        canvas.addStroke(VectorStroke(brush: Brush(name: "Bench", tip: .round, size: 12),
                                      color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                      size: 12, opacity: 1, samples: samples))
        return canvas
    }

    /// **The vector render memo is bounded by bytes, and the bound is the policy rather than a
    /// number.**
    ///
    /// BUGS.md's census item 5: `vectorRenderCacheLimit` was a count of **12**, which is 96 MB at the
    /// owner's canvas, 768 MB at 4096² and 12 GB at 16383² — the same twelve. MEASURED before the
    /// change, on a hundred-cel document at 2048x1024: a scrub left **104 MB** memoized with nothing
    /// bounding it (RENDER.md §5 stage 7).
    ///
    /// Asserted as the *policy* and not as a constant: eviction happens **at the byte bound**, so the
    /// number of survivors is whatever the budget divided by an entry allows. Two budgets, one entry
    /// size, and the survivor count has to follow — a test that pinned "three entries" would pass
    /// against a cache that had gone back to counting.
    @MainActor
    func testTheVectorRenderMemoEvictsAtTheByteBoundRatherThanAtACount() {
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        defer { VectorRenderCache.removeAll(); restoreBudget() }

        let entryBytes = 2048 * 1024 * 4
        for allowed in [2, 5] {
            VectorRenderCache.removeAll()
            allowOnly(entryBytes * allowed)
            // Held so nothing is deallocated under the registry: a canvas that goes away is pruned,
            // and the test would then be measuring its own fixture's lifetime.
            let canvases = (0..<8).map { _ in ownersCanvasCel() }
            for canvas in canvases { autoreleasepool { _ = canvas.render() } }

            XCTAssertEqual(VectorRenderCache.entryCount, allowed,
                           "a budget of \(allowed) entries' worth must hold \(allowed), whatever the count ceiling says")
            XCTAssertLessThanOrEqual(VectorRenderCache.residentBytes, entryBytes * allowed,
                                     "and the resident bytes must be inside the budget, not merely near it")
            let survivors = canvases.enumerated().filter { $0.element.hasCachedImage }.map(\.offset)
            XCTAssertEqual(survivors, Array((8 - allowed)..<8),
                           "and the survivors are the ones rendered most recently")
        }
    }

    /// **What nobody will ask for goes now, and only that** (TODO (18), `VectorRenderCache.letGo`): a
    /// canvas a host shows, one the caller still wants and one holding only its reduced slot (a ghost's
    /// or a thumbnail's) all keep their pictures; the one canvas-sized picture nobody wants is let go of
    /// through the budget, which counts it.
    @MainActor
    func testLettingGoTakesOnlyTheCanvasSizedPictureNobodyWants() {
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        defer { VectorRenderCache.removeAll(); restoreBudget() }
        let shown = ownersCanvasCel(), wanted = ownersCanvasCel(), unwanted = ownersCanvasCel()
        let reduced = ownersCanvasCel()
        for canvas in [shown, wanted, unwanted] { autoreleasepool { _ = canvas.render() } }
        autoreleasepool { _ = reduced.render(resolution: 0.25) }
        XCTAssertTrue([shown, wanted, unwanted].allSatisfy(\.holdsFullResolutionPicture), "PREMISE: three pictures")
        XCTAssertTrue(reduced.hasCachedImage && !reduced.holdsFullResolutionPicture, "PREMISE: a reduced slot alone")
        let pin = VectorRenderCache.DisplayPin(shown)
        let before = MemoryBudget.shared.entriesLetGo

        VectorRenderCache.letGo(keeping: [ObjectIdentifier(wanted)])

        XCTAssertTrue(shown.holdsFullResolutionPicture, "a picture a host shows is never let go of")
        XCTAssertTrue(wanted.holdsFullResolutionPicture, "nor one the frame wanted now draws")
        XCTAssertTrue(reduced.hasCachedImage, "nor a reduced slot, which a neighbour's ghost reads")
        XCTAssertFalse(unwanted.hasCachedImage, "the picture nobody wants is gone")
        XCTAssertEqual(MemoryBudget.shared.entriesLetGo - before, 1, "and the budget let it go")
        withExtendedLifetime(pin) {}
    }

    /// **The frame on screen's layer pictures outlast another frame's under the budget** (TODO 190, bar 7,
    /// `VectorRenderCache.keepForTheNextAnswer`): the next edit's pair is made from them, and the bake of
    /// the other frames, walking cels of its own, took them least recently used first — so the next edit
    /// re-walked every layer (MEASURED, `HideSceneUITests` effect-off: the pair walked all four). Counted
    /// as walks, not time: with room for five pictures, four kept for the next answer and four of another
    /// frame made after them, the next answer walks nothing, and the other frame gives up its own.
    @MainActor
    func testTheShownFramesPicturesOutlastAnotherFramesSoTheNextEditWalksNothing() {
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        defer { VectorRenderCache.keepForTheNextAnswer([]); VectorRenderCache.removeAll(); restoreBudget() }
        allowOnly(2048 * 1024 * 4 * 5)
        let shown = (0..<4).map { _ in ownersCanvasCel() }, other = (0..<4).map { _ in ownersCanvasCel() }
        VectorRenderCache.keepForTheNextAnswer(Set(shown.map(ObjectIdentifier.init)))
        for canvas in shown + other { autoreleasepool { _ = canvas.render() } }

        XCTAssertEqual(other.filter(\.holdsFullResolutionPicture).count, 1,
                       "PREMISE: the budget was tight — the other frame kept only its newest picture")
        WalkProbe.reset()
        for canvas in shown { autoreleasepool { _ = canvas.render() } }
        XCTAssertEqual(WalkProbe.walks, 0, "the next edit finds every picture of the frame on screen")

        VectorRenderCache.keepForTheNextAnswer([])
        XCTAssertFalse(shown.contains(where: VectorRenderCache.isKeptForTheNextAnswer),
                       "and play keeps none of them")
        withExtendedLifetime(shown + other) {}
    }

    /// **A picture background work made settles as background work** (`VectorRenderCache.noteRendered`,
    /// `MemoryBudget.settle(keeping:as:)`): a bake of another frame memoizing its cel past the budget may take
    /// only what background work may (`.unlikely`), never the frame on screen's pictures kept for the next
    /// edit (`.soon`). Settled as an answer, it took the oldest of them and the next edit walked it again.
    /// Counted as walks: room for the four kept and one more, then the budget lowered by one picture and the
    /// other frame's picture settled again from a background job — the next answer walks nothing.
    @MainActor
    func testABackgroundPictureSettlesAsBackgroundWorkAndLeavesTheShownFramesPictures() {
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        defer { VectorRenderCache.keepForTheNextAnswer([]); VectorRenderCache.removeAll(); restoreBudget() }
        let picture = 2048 * 1024 * 4
        allowOnly(picture * 5)
        let shown = (0..<4).map { _ in ownersCanvasCel() }, other = ownersCanvasCel()
        VectorRenderCache.keepForTheNextAnswer(Set(shown.map(ObjectIdentifier.init)))
        for canvas in shown { autoreleasepool { _ = canvas.render() } }
        autoreleasepool { _ = JobClass.$outsideAJob.withValue(.later) { other.render() } }
        XCTAssertTrue((shown + [other]).allSatisfy(\.holdsFullResolutionPicture),
                      "PREMISE: room for the frame on screen's four and the other frame's one")

        MemoryBudget.shared.totalBytes -= picture
        WalkProbe.reset()
        autoreleasepool { _ = JobClass.$outsideAJob.withValue(.later) { other.render() } }
        XCTAssertEqual(WalkProbe.walks, 0, "PREMISE: the other frame's picture was memoized, so it settled without a walk")
        for canvas in shown { autoreleasepool { _ = canvas.render() } }
        XCTAssertEqual(WalkProbe.walks, 0, "the bake's settle left every picture of the frame on screen to the next edit")
        withExtendedLifetime(shown + [other]) {}
    }

    /// **The layer pictures held for the screen are the pinned ones** (SCHEDULER_DESIGN.md §6 S5,
    /// `layers:` on `canvas.host`): a memo the composites left on a canvas no host shows is a cache
    /// entry, not a picture on screen, and a pin let go stops counting.
    @MainActor
    func testPinnedCountIsThePicturesAHostHoldsNotTheCache() {
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        defer { VectorRenderCache.removeAll(); restoreBudget() }
        allowOnly(2048 * 1024 * 4 * 8)
        let before = (pinned: VectorRenderCache.pinnedCount, memos: VectorRenderCache.entryCount)
        let canvases = (0..<3).map { _ in ownersCanvasCel() }
        for canvas in canvases { autoreleasepool { _ = canvas.render() } }
        var pin: VectorRenderCache.DisplayPin? = VectorRenderCache.DisplayPin(canvases[0])
        XCTAssertEqual(VectorRenderCache.entryCount - before.memos, 3, "PREMISE: three memos held")
        XCTAssertEqual(VectorRenderCache.pinnedCount - before.pinned, 1, "one host shows one of them")
        pin = nil
        XCTAssertNil(pin)
        XCTAssertEqual(VectorRenderCache.pinnedCount - before.pinned, 0, "a host that lets go holds nothing")
        let unrendered = ownersCanvasCel()
        let empty = VectorRenderCache.DisplayPin(unrendered)
        XCTAssertEqual(VectorRenderCache.pinnedCount - before.pinned, 0,
                       "a pin on a canvas with no picture yet is no picture: \(empty.canvas === unrendered)")
        // Held to here: Release frees the array after its last use above, and the registry prunes
        // a deallocated canvas's memo — the premise would then count the fixture's lifetime.
        withExtendedLifetime(canvases) {}
    }

    /// **A canvas a layer host is showing is neither charged nor evicted, because evicting it frees
    /// nothing** — the November 16 iPad test (`VectorRenderCache.pin`).
    ///
    /// The owner's document is five vector layers at 5000², and the iPad 9's budget holds two such
    /// renders. Every render on one layer evicted the others' memos, which their image views went on
    /// holding — no byte freed — so the next undo on a visible layer found no base and walked the
    /// whole cel (0.71 s on the device), and every bake of the frame on screen re-walked four layers
    /// (2.2–7.4 s a frame). Same ratio here at the owner's old canvas: two entries' budget, five
    /// layers on screen, three cels off it.
    @MainActor
    func testACanvasOnScreenKeepsTheBaseItsNextUndoRepairs() {
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        defer { VectorRenderCache.removeAll(); restoreBudget() }
        let entryBytes = 2048 * 1024 * 4
        let base = MemoryBudget.shared.heldBytes
        // Room for the five on screen — what is shown is counted, it is memory — and two more.
        allowOnly(entryBytes * (5 + 2))

        let shown = (0..<5).map { _ in ownersCanvasCel() }
        var pins = shown.map(VectorRenderCache.DisplayPin.init)
        let offScreen = (0..<3).map { _ in ownersCanvasCel() }
        for canvas in shown + offScreen { autoreleasepool { _ = canvas.render() } }
        XCTAssertEqual(shown.filter(\.hasCachedImage).count, 5,
                       "every layer on screen keeps the picture its host is holding anyway")
        XCTAssertEqual(offScreen.filter(\.hasCachedImage).count, 2,
                       "and the budget still binds what is held beyond the screen")
        XCTAssertLessThanOrEqual(VectorRenderCache.residentBytes, entryBytes * 2)

        // A second stroke on the top layer lands, then is undone: the undo repairs the stroke's
        // rectangle on the standing picture rather than walking the cel.
        let top = shown[4]
        let beforeStroke = top.elements
        var samples = StrokeSamples(channels: .pressureOnly)
        for step in 0..<8 { samples.append(VectorSample(x: 300 + CGFloat(step) * 40, y: 600, pressure: 0.7)) }
        top.addStroke(VectorStroke(brush: Brush(name: "Bench", tip: .round, size: 12),
                                   color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                   size: 12, opacity: 1, samples: samples))
        _ = top.render()
        for canvas in offScreen { autoreleasepool { _ = canvas.render() } }
        let repairs = top.regionRepairs
        top.restoreElements(beforeStroke, changedInk: nil)
        _ = top.render()
        XCTAssertEqual(top.regionRepairs, repairs + 1,
                       "the undo must repair the stroke's rectangle on the picture on screen, not walk the whole cel")

        // What a bake of the frame on screen asks: every other layer's picture, already drawn.
        let walks = shown.dropLast().map(\.rasterizations)
        for canvas in shown.dropLast() { _ = canvas.render() }
        XCTAssertEqual(shown.dropLast().map(\.rasterizations), walks,
                       "asking the layers on screen for their pictures must walk none of them")

        // Off screen again, they are ordinary entries and the budget takes them back. The pins are
        // never read, so Release may free them at their last use: hold them to here explicitly.
        withExtendedLifetime(pins) {}
        pins.removeAll()
        MemoryBudget.shared.totalBytes = base + entryBytes * 2
        autoreleasepool { _ = ownersCanvasCel().render() }
        XCTAssertLessThanOrEqual(VectorRenderCache.entryCount, 2,
                                 "a canvas no host shows is the cache's again, bounded like any other")
        XCTAssertLessThanOrEqual(VectorRenderCache.residentBytes, entryBytes * 2)
        withExtendedLifetime((shown, offScreen)) {}
    }

    /// **A canvas the allocator puts where a dead one stood is still evictable.**
    ///
    /// The registry keys on `ObjectIdentifier`, an address, and a canvas has no `deinit` hook: its
    /// entry outlives it until a prune. The next canvas allocated at that address registered under the
    /// dead one's key, inherited its nil owner, was pruned as dead — and held a memo no eviction could
    /// reach. It showed up as `InterpolationModelLogicTests`' scrub test keeping a third cel, red only
    /// in the full run, where hundreds of earlier tests had left dead entries behind.
    ///
    /// The address reuse is the allocator's to give, so the test asks for it and **fails if it never
    /// comes** — a premise that quietly did not hold would pass against the defect.
    @MainActor
    func testACanvasAllocatedAtADeadCanvasesAddressIsStillEvictable() {
        VectorRenderCache.removeAll()
        defer { VectorRenderCache.removeAll() }

        // Built *with* its stroke rather than given one afterwards: `addStroke` invalidates, and an
        // invalidation reports to the registry under the canvas's own key — which would sweep the dead
        // canvas's entry away and leave nothing for the successor to inherit.
        var samples = StrokeSamples(channels: .pressureOnly)
        samples.append(VectorSample(x: 8, y: 8, pressure: 1))
        samples.append(VectorSample(x: 56, y: 56, pressure: 1))
        let stroke = VectorStroke(brush: Brush(name: "B", tip: .round, size: 8),
                                  color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                  size: 8, opacity: 1, samples: samples)
        func canvas() -> VectorCanvas { VectorCanvas(size: CGSize(width: 64, height: 64), strokes: [stroke]) }

        var deadKeys: Set<ObjectIdentifier> = []
        var successor: VectorCanvas?
        for _ in 0..<64 where successor == nil {
            autoreleasepool {
                let dead = canvas()
                _ = dead.render()
                deadKeys.insert(ObjectIdentifier(dead))
            }
            let next = canvas()
            if deadKeys.contains(ObjectIdentifier(next)) { successor = next }
        }
        guard let successor else {
            return XCTFail("PREMISE: the allocator never put a canvas at a dead canvas's address")
        }

        _ = successor.render()
        XCTAssertTrue(successor.hasCachedImage, "PREMISE: the successor holds a memoized render")
        MemoryBudget.shared.trim(for: .background)
        XCTAssertFalse(successor.hasCachedImage,
                       "a live canvas that registered under a dead canvas's key must still be a victim of the budget")
    }

    /// **The bound scales with canvas size, which is the whole complaint against a count.**
    ///
    /// One budget, two canvases: the smaller one must hold strictly more entries. This is the
    /// property a count of twelve cannot have, and it is asserted as an inequality rather than as two
    /// numbers so that changing the budget does not falsify it.
    @MainActor
    func testTheVectorRenderBoundHoldsMoreEntriesOnASmallerCanvas() {
        defer { VectorRenderCache.removeAll(); restoreBudget() }
        allowOnly(2048 * 1024 * 4 * 4)    // four of the owner's canvases

        func entriesHeld(width: Int, height: Int) -> Int {
            VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
            let canvases = (0..<10).map { _ -> VectorCanvas in
                let canvas = VectorCanvas.empty(size: CGSize(width: width, height: height))
                var samples = StrokeSamples(channels: .pressureOnly)
                samples.append(VectorSample(x: 4, y: 4, pressure: 1))
                samples.append(VectorSample(x: CGFloat(width) / 2, y: CGFloat(height) / 2, pressure: 1))
                canvas.addStroke(VectorStroke(brush: Brush(name: "B", tip: .round, size: 8),
                                              color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                              size: 8, opacity: 1, samples: samples))
                return canvas
            }
            for canvas in canvases { autoreleasepool { _ = canvas.render() } }
            let held = VectorRenderCache.entryCount
            withExtendedLifetime(canvases) {}
            return held
        }

        let large = entriesHeld(width: 2048, height: 1024)
        let small = entriesHeld(width: 512, height: 512)
        XCTAssertGreaterThan(small, large,
                             "the same budget must hold more small canvases than large ones — a count cannot do that")
        XCTAssertEqual(large, 4, "and four of the owner's canvases is what four of the owner's canvases buys")
    }

    /// **The mask cache is bounded in bytes too** — BUGS.md's standalone entry of 2026-08-20, "the one
    /// canvas-sized cache with no byte bound", which the census's item 5 also names. Eight entries is
    /// 16 MiB at the owner's canvas and **128 MiB at 4096²**.
    ///
    /// The assertion is the policy: with a budget smaller than eight entries, the *bytes* bind and the
    /// entry count of eight does not.
    @MainActor
    func testTheMaskCacheEvictsAtItsByteBoundAndNotOnlyAtEightEntries() {
        MaskResolver.clearCache()
        defer { MaskResolver.clearCache(); CompositorBudget.budgetOverrideBytes = nil }

        let side = 256
        let coverageBytes = side * side
        // `cacheBudgetBytes` is an eighth of the texture budget, so this buys three coverage buffers.
        CompositorBudget.budgetOverrideBytes = coverageBytes * 3 * 8

        // Seven source layers plus one masked one. **Distinct sources, not distinct opacities** —
        // `CacheKey` carries the masks and the sources' content versions and knows nothing about the
        // masked layer's opacity, so six resolutions that differed only in that would be *one* entry
        // and this test would pass against a cache that had no bound at all. That is the trap the
        // first version of this fell into, found by mutation-testing the byte clause.
        let manager = CanvasFixture.manager(layerCount: 8)
        manager.canvasSize = CGSize(width: side, height: side)
        for index in 0..<7 {
            CanvasFixture.setBakedContent(manager, layerIndex: index,
                                          CanvasFixture.solidImage(.red,
                                                                   rect: CGRect(x: 0, y: 0, width: 16 + index * 8, height: 64),
                                                                   size: CGSize(width: side, height: side)))
        }
        var distinctKeys = 0
        for index in 0..<7 {
            manager.layers[7].alphaMask = AlphaMask(sources: [.layer(manager.layers[index].id)])
            guard let mask = manager.layers[7].alphaMask,
                  let request = manager.makeRenderRequest(atFrame: 0, includeBackground: false),
                  MaskResolver.coverage(for: [mask], of: request) != nil else {
                return XCTFail("the mask must resolve")
            }
            distinctKeys += 1
        }

        XCTAssertEqual(distinctKeys, 7, "control: seven resolutions were asked for")
        XCTAssertGreaterThan(MaskResolver.cacheEntryCount, 0, "control: the cache must be warm")
        XCTAssertLessThan(MaskResolver.cacheEntryCount, MaskResolver.cacheEntryLimit,
                          "the bytes must bind before the entry count of eight does")
        XCTAssertLessThanOrEqual(MaskResolver.cacheBytes, MaskResolver.cacheBudgetBytes,
                                 "and what it holds must be inside the byte budget")
    }

    /// **Every cache the audit names answers one seam.** BUGS.md's census item 6: "every eviction
    /// signal is a `UIApplication` notification", six of them, each hand-rolled in a different file,
    /// with no list a non-iOS host could signal. RENDER.md §2.6 rules that portable.
    ///
    /// Asserted by *name* rather than by effect, because the effect is what the two tests below check
    /// and this one is about the registry existing at all — a cache added without registering is
    /// what this catches.
    @MainActor
    func testEveryCacheTheAuditNamesRegistersWithTheMemoryPressureSeam() {
        // Touch each cache so its lazy registration has happened. A static cache in Swift is created
        // on first use, so a test that asserted the list without warming them would be asserting the
        // order this file happens to run in.
        let manager = CanvasFixture.manager(layerCount: 1)
        _ = manager.makeRenderRequest(atFrame: 0, includeBackground: false)
        _ = PixelOps.rasterizeCacheBytes
        _ = MaskResolver.cacheEntryCount
        _ = BrushPreviewCache.shared.cached(BrushPreviewKey(brush: BrushLibrary.brushPen,
                                                              size: CGSize(width: 156, height: 26),
                                                              scale: 2))
        // Through a render, which is the path the app takes — `VectorRenderCache` registers lazily
        // from `noteRendered` because there is no instance whose initialiser could do it, and warming
        // it any other way would assert that a seam nothing reaches is nonetheless wired.
        _ = ownersCanvasCel().render()
        _ = OnionSkinRasterCache.image(for: manager.layers[0].cels[0],
                                       canvasSize: CanvasFixture.canvasSize,
                                       at: CGSize(width: 16, height: 16))

        let names = Set(MemoryPressure.registeredNames)
        for expected in ["MemoryBudget", "MaskResolver.cache", "BrushPreviewCache", "OnionSkinRasterCache"] {
            XCTAssertTrue(names.contains(expected),
                          "\(expected) must answer MemoryPressure — \(names.sorted()) did")
        }
        // Undo answers through the one budget since S4: its steps are entries `MemoryBudget.trim`
        // reaches, not a cache with a registration of its own.
        XCTAssertFalse(names.contains("UndoHistory"), "undo must not answer a warning a second time, beside the budget")
        let undoBefore = MemoryBudget.shared.entryBytes(named: UndoHistory.budgetName)
        manager.history.record(.init(label: .brushStroke, cost: 4096, undo: {}, redo: {}))
        XCTAssertEqual(MemoryBudget.shared.entryBytes(named: UndoHistory.budgetName) - undoBefore, 4096,
                       "an undo step is an entry the budget's pressure answer can reach")
        withExtendedLifetime(manager) {}
    }

    /// **A warning halves the byte-budgeted caches; backgrounding empties them.**
    ///
    /// The change RENDER.md §5 stage 7 makes to the response, and the reason is a measurement:
    /// dropping `PixelOps.rasterizeCache` wholesale costs a full re-flatten of the current frame on
    /// the exact turn the device is struggling (MEASURED at 19.8 ms a frame on a hundred-cel document
    /// at 2048x1024 on an M4 simulator; PERFORMANCE.md §1 puts the owner's iPad 9 at ~5× that), while
    /// halving keeps the entries stored most recently — the current frame's own — and costs nothing
    /// visible. `UndoBudget.pressuredMaxCostBytes` already made this argument for undo; this is the
    /// same argument reaching the caches.
    ///
    /// **Asserted as a pair.** Without the background arm, a cache that ignored the warning entirely
    /// and one that halved it would look the same to a test that only checked "smaller than before".
    @MainActor
    func testAWarningHalvesTheVectorRenderMemoAndBackgroundingEmptiesIt() {
        defer { VectorRenderCache.removeAll(); restoreBudget() }
        let entryBytes = 2048 * 1024 * 4
        allowOnly(entryBytes * 8)

        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        let canvases = (0..<8).map { _ in ownersCanvasCel() }
        for canvas in canvases { autoreleasepool { _ = canvas.render() } }
        XCTAssertEqual(VectorRenderCache.entryCount, 8, "control: the cache must be full")

        MemoryPressure.signal(.warning)
        XCTAssertEqual(VectorRenderCache.entryCount, 4,
                       "a warning trims to half the budget — it must not clear a cache the next frame needs")

        MemoryPressure.signal(.background)
        XCTAssertEqual(VectorRenderCache.entryCount, 0,
                       "and backgrounding gives all of it back, because nothing is about to be drawn")
        withExtendedLifetime(canvases) {}
    }

    /// **A bitmap the host refuses is a refused render, not a trap — TODO (86).**
    ///
    /// The owner's iPad logged `EXC_BREAKPOINT` in `VectorCanvas.walk` four times at 6000²: CoreGraphics
    /// would not make the canvas-sized context, UIKit then does not run the renderer's drawing block
    /// at all, and the walk's findings stayed an implicitly unwrapped nil. A row CoreGraphics refuses
    /// on any host — 2³¹ pixels wide — reproduces the refusal without needing the memory to run out.
    ///
    /// Two things have to be true of the refusal: the render refuses (nil, and installs no memo), and
    /// nothing else happens — no cache is told to give back and no banner goes up, since a bitmap the
    /// host itself will not make is not the memory manager's to answer (TODO.md queue (13)).
    @MainActor
    func testABitmapTheHostRefusesIsARefusedRenderAndNothingElse() {
        defer { VectorRenderCache.removeAll() }
        let manager = CanvasFixture.manager(layerCount: 1)   // registers the notice's responder
        let refusedSize = CGSize(width: 2_147_483_648, height: 1)
        let canvas = VectorCanvas(size: refusedSize,
                                  strokes: [VectorStroke(brush: manager.toolProfiles.brush.preset,
                                                         color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                                         size: 4, opacity: 1,
                                                         samples: [VectorSample(x: 2, y: 0, pressure: 1),
                                                                   VectorSample(x: 8, y: 0, pressure: 1)])])
        let signalsBefore = MemoryPressure.signalsDelivered
        manager.notice = nil

        let picture = canvas.render()

        XCTAssertNil(picture, "a refused render must not become a successful blank picture")
        XCTAssertFalse(canvas.hasCachedImage, "…and nothing is memoized under it")
        XCTAssertNil(canvas.render(quality: .full, ifStillAtVersion: canvas.version),
                     "the version-checked entry answers nil for the refusal, as it does for a moved version")

        let settled = expectation(description: "a hop to main, where a notice would land")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        XCTAssertEqual(MemoryPressure.signalsDelivered, signalsBefore, "no cache was told to give back")
        XCTAssertNil(manager.notice, "and no banner — got \(manager.notice?.code ?? "nothing")")
        withExtendedLifetime(manager) {}
    }

    /// **The bake queue's own trap, the same way.** The decoder held a decoded frame in
    /// `Data(count:)`, which is a `fatalError` when `malloc` answers nil — the owner's iPad logged
    /// it under `loadDecoded` on 2026-09-08. A frame the host will not give the bytes for is a miss.
    func testAFrameTheHostRefusesTheBytesForIsAMissNotATrap() {
        let signalsBefore = MemoryPressure.signalsDelivered
        // A header claiming 14 GB of pixels: more than any host will hand out, and a size the budget
        // refuses before `malloc` is asked.
        let header = BakeFile.Header(fullWidth: 60_000, fullHeight: 60_000, digest: Data(repeating: 0, count: 32))
        let directory = BakeFile.Directory(header: header, entries: [])
        XCTAssertThrowsError(try FrameBakeStore.decodeLevel(directory, level: .full, payload: Data()),
                             "a refused allocation is a miss, not a frame")
        XCTAssertEqual(MemoryPressure.signalsDelivered, signalsBefore, "…and tells no cache to give back")
    }

    /// A warning halves what a cache keeps; a background empties it.
    func testAWarningHalvesACacheAndABackgroundEmptiesIt() {
        XCTAssertEqual(MemoryPressurePolicy.budget(.warning, normalBytes: 100), 50)
        XCTAssertEqual(MemoryPressurePolicy.budget(.background, normalBytes: 100), 0)
    }

    /// **Undo is charged what a step retains, and the old constant was wrong in both directions.**
    ///
    /// MEASURED (RENDER.md §5 stage 7): `(from.count + to.count) * 512` charged **0.98 MB** for one
    /// stroke added to a thousand-stroke cel that retains **0.55 MB** — 1.8× over — and **512 bytes**
    /// for a single 5,631-sample stroke that retains **135,720** — 265× under. BUGS.md recorded only
    /// the first, at 3–6×, and PERFORMANCE.md §9 item 4 only the second.
    ///
    /// Asserted as the two *directions* rather than as two numbers: the long-list case must be charged
    /// below the old constant and the long-stroke case above it, which is a statement about the shape
    /// of the model and survives a change to the stride.
    func testAnUndoStepIsChargedTheArrayItHoldsAndTheGeometryOnlyItRetains() {
        func stroke(samples n: Int) -> VectorElement {
            var samples = StrokeSamples(channels: .pressureOnly)
            samples.reserveCapacity(n)
            for step in 0..<n { samples.append(VectorSample(x: CGFloat(step), y: 4, pressure: 0.5)) }
            return .stroke(VectorStroke(brush: Brush(name: "B", tip: .round, size: 8),
                                        color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                        size: 8, opacity: 1, samples: samples))
        }

        // A long list of short strokes: the old charge counted both arrays, and a run of steps holds
        // one apiece because step k's `to` is step k+1's `from`.
        let many = (0..<1000).map { _ in stroke(samples: 40) }
        let manyPlusOne = many + [stroke(samples: 40)]
        let listCost = VectorUndoCost.bytes(from: many, to: manyPlusOne)
        let oldListCharge = (many.count + manyPlusOne.count) * 512
        XCTAssertLessThan(listCost, oldListCharge,
                          "a long list of short strokes was over-charged, so the new cost must be lower")
        XCTAssertEqual(listCost, MemoryLayout<VectorElement>.stride + 40 * (16 + 8),
                       "the one added stroke's slot and its own samples, and none of the thousand it sits among (TODO 16)")

        // One long stroke: the old charge was a flat 512 for a payload two orders of magnitude bigger.
        let long = [stroke(samples: 5631)]
        let strokeCost = VectorUndoCost.bytes(from: [], to: long)
        XCTAssertGreaterThan(strokeCost, 512 * 100,
                             "a 5,631-sample stroke retains two orders of magnitude more than 512 bytes")
        XCTAssertEqual(strokeCost, MemoryLayout<VectorElement>.stride + 5631 * (16 + 8))

        // These identical lists hold the same elements bit for bit, so there is no delta to retain.
        let unchanged = VectorUndoCost.bytes(from: many, to: many)
        XCTAssertEqual(unchanged, 0, "two identical lists change nothing and retain nothing")
    }

    func testSaturatedPayloadCostsTrimRealHistoryAndExtensionsWithoutWrappingOrRunningClosures() {
        XCTAssertEqual(UndoCost.payloadBytes(count: Int.max / 2 + 1, stride: 2), Int.max)
        XCTAssertEqual(UndoCost.addingCost(Int.max - 1, 2), Int.max)
        XCTAssertEqual(UndoCost.payloadBytes(count: 3, stride: 8), 24)
        XCTAssertEqual(UndoCost.addingCost(3, 8), 11)
        XCTAssertEqual(UndoCost.addingCost(-1, 1), Int.max, "Invalid negative byte prices also refuse conservatively.")
        let budget = MemoryBudget(totalBytes: 64)
        let history = UndoHistory(budget: budget)
        var runs = 0
        history.record(.init(label: .move, cost: 32, undo: { runs -= 1 }, redo: { runs += 1 }))
        XCTAssertEqual(history.currentCost, 32)
        history.record(.init(label: .move, cost: UndoCost.payloadBytes(count: Int.max, stride: 2),
                             undo: { runs -= 10 }, redo: { runs += 10 }))
        XCTAssertEqual(history.currentCost, 0)
        XCTAssertFalse(history.canUndo, "A saturated new price cannot be charged: it takes the history it sits on.")
        XCTAssertEqual(runs, 0, "Trimming never executes discarded history closures.")
        history.record(.init(label: .move, cost: 32, undo: { runs -= 1 }, redo: { runs += 1 }))
        XCTAssertEqual(history.undo(), .move)
        XCTAssertEqual(history.currentCost, 32, "Redo keeps the same captured price.")
        XCTAssertEqual(history.redo(), .move)
        XCTAssertEqual(runs, 0)
        XCTAssertTrue(history.extendLast(cost: Int.max, undo: { runs -= 10 }, redo: { runs += 10 }))
        XCTAssertEqual(history.currentCost, 0)
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(runs, 0)
        XCTAssertEqual(budget.heldBytes, 0, "and nothing saturated is ever charged to the budget")
    }

    private func payloadStroke(_ count: Int, y: CGFloat = 12) -> VectorStroke {
        var samples = StrokeSamples(channels: .captured)
        for n in 0..<count {
            samples.append(VectorSample(x: CGFloat(n) + 8, y: y, pressure: 0.5,
                                        deltaTime: 0.01, tiltAltitude: 1, tiltAzimuth: 0.2))
        }
        return VectorStroke(brush: TestBrushes.hardRound,
                            color: CodableColor(red: 0, green: 0, blue: 1, alpha: 1),
                            size: 4, opacity: 1, samples: samples)
    }

    func testSameIDGeometryRewriteChargesNewPositionsWhileRecolourSharesAllChannels() {
        let original = payloadStroke(12)
        var recoloured = original
        recoloured.color = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        let slots = MemoryLayout<VectorElement>.stride
        XCTAssertEqual(VectorUndoCost.bytes(from: [.stroke(original)], to: [.stroke(recoloured)]), 2 * slots,
                       "A metadata-only recolour holds the old and the new element, sharing the position and sensor buffers.")
        var translated = recoloured
        translated.samples = translated.samples.transformed(by: CGAffineTransform(translationX: 16, y: 0))
        XCTAssertEqual(translated.id, original.id)
        XCTAssertEqual(translated.samples[0].x - original.samples[0].x, 16)
        XCTAssertEqual(VectorUndoCost.bytes(from: [.stroke(original)], to: [.stroke(translated)]),
                       2 * slots + 2 * 12 * MemoryLayout<CGPoint>.stride,
                       "Only distinct old/new positions are retained; all four sensor arrays still share.")
        var rotated = original
        rotated.samples = rotated.samples.transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
        XCTAssertEqual(VectorUndoCost.bytes(from: [.stroke(original)], to: [.stroke(rotated)]),
                       2 * slots + 2 * 12 * (MemoryLayout<CGPoint>.stride + MemoryLayout<CGFloat>.stride),
                       "Rotation also replaces azimuth, while pressure/time/altitude share their buffers.")
    }

    func testRetainedRestPlacementAndAncestorBuffersAreCountedOnceByRealOwnership() {
        var own = payloadStroke(3)
        let ancestor = payloadStroke(5, y: 20).samples
        let native = payloadStroke(4, y: 24).samples
        let rest = payloadStroke(2, y: 28).samples
        let parameters: [CGFloat] = [0, 1, 4]
        let restParameters: [CGFloat] = [0, 4]
        let lattice = DabLattice(samples: ancestor, parameters: parameters)
        own.lattice = lattice
        own.restWalk = StrokeRestWalk(samples: rest,
                                      lattice: DabLattice(samples: ancestor, parameters: restParameters),
                                      size: 4, pose: BrushStamper.DabPose.identity)
        own.placement = StrokePlacement(map: .identity, restSize: 4,
                                       source: .retained(samples: native, lattice: lattice))
        let slots = MemoryLayout<VectorElement>.stride
        let samples = (3 + 5 + 4 + 2) * (MemoryLayout<CGPoint>.stride + 4 * MemoryLayout<CGFloat>.stride)
        let parameterBytes = (3 + 2) * MemoryLayout<CGFloat>.stride
        XCTAssertEqual(VectorUndoCost.bytes(from: [.stroke(own)], to: []), slots + samples + parameterBytes,
                       "Shared ancestor/lattice buffers are one payload even when rest and placement refer to them.")
        XCTAssertEqual(VectorUndoCost.bytes(from: [], to: [.stroke(own)]), slots + samples + parameterBytes)
        var rewritten = own
        rewritten.restWalk?.samples = rest.transformed(by: CGAffineTransform(translationX: 3, y: 0))
        XCTAssertEqual(VectorUndoCost.bytes(from: [.stroke(own)], to: [.stroke(rewritten)]),
                       2 * slots + 2 * 2 * MemoryLayout<CGPoint>.stride,
                       "A rest-only rewrite retains its own changed positions without recharging shared ancestors.")
    }

    func testFillArchiveIdentityDistinguishesInlineBytesSharedAliasesAndEqualHeapCopies() {
        let path = CGPath(rect: CGRect(x: 4, y: 4, width: 8, height: 8), transform: nil)
        var before = VectorFillElement(path: path, color: CodableColor(red: 0, green: 0, blue: 1, alpha: 1))
        var after = before
        let slots = MemoryLayout<VectorElement>.stride
        // These are deliberately not path archives: pricing must never decode them or borrow a
        // temporary inline stack address as evidence that two values share a heap allocation.
        before.pathData = Data([1, 2, 3])
        after.pathData = Data([4, 5, 6])
        XCTAssertEqual(VectorUndoCost.bytes(from: [.fill(before)], to: [.fill(after)]), 2 * slots + 6)
        after.pathData = before.pathData
        after.opacity = 0.5
        XCTAssertEqual(VectorUndoCost.bytes(from: [.fill(before)], to: [.fill(after)]), 2 * slots + 6,
                       "Small inline Data uses a conservative logical allowance, never address deduplication.")
        before.pathData = Data(repeating: 7, count: 128)
        after.pathData = Data(repeating: 7, count: 128)
        before.pathData.withUnsafeBytes { a in after.pathData.withUnsafeBytes { b in
            XCTAssertNotEqual(a.baseAddress, b.baseAddress, "Fixture: byte-identical archives have separate real backing buffers.")
        } }
        XCTAssertEqual(before.pathData, after.pathData)
        after.opacity = 0.5
        XCTAssertEqual(VectorUndoCost.bytes(from: [.fill(before)], to: [.fill(after)]), 2 * slots + 256,
                       "Content equality is not storage sharing, even under the same element ID.")
        after.pathData = before.pathData
        XCTAssertEqual(VectorUndoCost.bytes(from: [.fill(before)], to: [.fill(after)]), 2 * slots,
                       "A true large archive alias survives a metadata edit without a second payload charge.")
    }

    func testFillReshapeChargesBothActualArchivesAndImageAliasesChargeOneImmutablePicture() throws {
        let colour = CodableColor(red: 0, green: 0, blue: 1, alpha: 1)
        let fill = VectorFillElement(path: CGPath(rect: CGRect(x: 4, y: 4, width: 8, height: 8), transform: nil),
                                     color: colour)
        let moved = fill.reshaped(to: CGPath(rect: CGRect(x: 24, y: 4, width: 8, height: 8), transform: nil))
        let slots = MemoryLayout<VectorElement>.stride
        XCTAssertEqual(VectorUndoCost.bytes(from: [.fill(fill)], to: [.fill(moved)]),
                       2 * slots + fill.pathData.count + moved.pathData.count)
        let before = try XCTUnwrap(VectorCanvas(size: CanvasFixture.canvasSize, elements: [.fill(fill)]).render()?.cgImage)
        let after = try XCTUnwrap(VectorCanvas(size: CanvasFixture.canvasSize, elements: [.fill(moved)]).render()?.cgImage)
        let a = try XCTUnwrap(CanvasFixture.rgbaBytes(before)), b = try XCTUnwrap(CanvasFixture.rgbaBytes(after))
        let old = (8 * before.width + 8) * 4, new = (8 * after.width + 28) * 4
        XCTAssertEqual(Array(a[old..<(old + 4)]), [0, 0, 255, 255])
        XCTAssertEqual(b[old + 3], 0)
        XCTAssertEqual(Array(b[new..<(new + 4)]), [0, 0, 255, 255])
        let image = VectorImageElement(source: try CanvasFixture.placedSource(UIImage(cgImage: before)), transform: .identity)
        var alias = image
        alias.id = UUID()
        let bytes = before.bytesPerRow * before.height
        XCTAssertEqual(VectorUndoCost.bytes(from: [], to: [.image(image), .image(alias)]), 2 * slots,
                       "a placed picture is not priced as the step's own bytes")
        let kept = VectorUndoCost.kept(of: [VectorElementsDelta(from: [], to: [.image(image), .image(alias)])])
        XCTAssertEqual(kept.map(\.spillableBytes), [bytes], "two aliases keep one picture version alive")
        XCTAssertEqual(VectorUndoCost.kept(of: [VectorElementsDelta(from: [.image(image)], to: [.image(alias)])]).count, 0,
                       "Element IDs differ, but both snapshots retain the same immutable source handle.")
    }

    func testInterpolationHistoryKeepsEveryStepUnderEvictionAndUndoRedoDrawTheChargedSnapshots() throws {
        let manager = CanvasFixture.manager(layerCount: 0)
        manager.addVectorLayer()
        let vector = try XCTUnwrap(manager.layers[0].cels[0].vector)
        let stroke = payloadStroke(12)
        vector.addStroke(stroke)
        manager.history.removeAll()
        let slots = MemoryLayout<VectorElement>.stride
        let metadataCost = 4096 + 2 * slots
        let rewriteCost = 4096 + 2 * slots + 2 * 12 * MemoryLayout<CGPoint>.stride
        manager.withInterpolationUndo(label: .move, touching: [vector]) {
            var changed = stroke
            changed.opacity = 0.75
            vector.elements = [.stroke(changed)]
            vector.bumpVersion()
        }
        let before = vector.elements
        let oldImage = try XCTUnwrap(vector.render()?.cgImage)
        manager.withInterpolationUndo(label: .move, touching: [vector]) {
            var changed = vector.strokes[0]
            changed.samples = changed.samples.transformed(by: CGAffineTransform(translationX: 16, y: 0))
            vector.elements = [.stroke(changed)]
            vector.bumpVersion()
        }
        let newImage = try XCTUnwrap(vector.render()?.cgImage)
        XCTAssertNotEqual(CanvasFixture.rgbaBytes(oldImage), CanvasFixture.rgbaBytes(newImage))
        XCTAssertEqual(manager.history.currentCost, metadataCost + rewriteCost)
        MemoryBudget.shared.evictEverythingAnAnswerMay()
        XCTAssertEqual(manager.history.currentCost, metadataCost + rewriteCost)
        XCTAssertEqual(manager.history.undoStack.count, 2, "Memory takes no undo step (TODO.md (13)).")
        manager.undo()
        XCTAssertEqual(vector.strokes[0].samples, before[0].stroke?.samples)
        XCTAssertEqual(CanvasFixture.rgbaBytes(try XCTUnwrap(vector.render()?.cgImage)), CanvasFixture.rgbaBytes(oldImage))
        XCTAssertEqual(manager.history.currentCost, metadataCost + rewriteCost, "Redo retains the same charged snapshots.")
        manager.redo()
        XCTAssertEqual(CanvasFixture.rgbaBytes(try XCTUnwrap(vector.render()?.cgImage)), CanvasFixture.rgbaBytes(newImage))
    }

    /// **A fill session predicts its own cost, and the prediction is what it allocates.**
    ///
    /// `MetalFillEngine.fillBudgetBytes` weighs `predictedBytes` before a byte is allocated, so a
    /// prediction that drifted from the allocation would be a budget about a session nobody makes.
    /// MEASURED: 38.0 bytes per canvas pixel for a bucket session and 42.0 for a lasso one at
    /// 2048x1024 — the census read 34 and 44 off the source, missing the CPU copy of the reference in
    /// one direction and over-counting the lasso in the other.
    func testAFillSessionsPredictedCostIsWhatItActuallyAllocates() throws {
        let engine = try XCTUnwrap(MetalFillEngine.shared, "no Metal device")
        let side = 256, count = side * side
        let reference = [UInt8](repeating: 0, count: count * 4)

        let bucket = try XCTUnwrap(engine.makeSession(referenceRGBA: reference, width: side, height: side).session)
        XCTAssertEqual(bucket.allocatedBytes,
                       MetalFillSession.predictedBytes(width: side, height: side, isLasso: false),
                       "the budget must weigh what the session actually holds")

        var lassoMask = [UInt8](repeating: 0, count: count)
        for index in 0..<(count / 2) { lassoMask[index] = 255 }
        let lasso = try XCTUnwrap(engine.makeSession(referenceRGBA: reference, width: side, height: side,
                                                     lassoMask: lassoMask).session)
        XCTAssertLessThanOrEqual(lasso.allocatedBytes,
                                 MetalFillSession.predictedBytes(width: side, height: side, isLasso: true),
                                 "the lasso prediction assumes two reference colours, so it may only over-estimate")
        XCTAssertGreaterThan(lasso.allocatedBytes, bucket.allocatedBytes,
                             "control: a lasso session really is the bigger of the two")
    }

    /// **A fill on a nearly full iPad is made** (TODO.md queue (13), owner, Dec 2: *"Why would I ever want
    /// to be denied an action i made?"*). The valve reads exactly twice what the fill's window needs — shut
    /// — and the session is made all the same: a fill is an answer, and the budget makes room for an
    /// answer rather than refusing it.
    func testAFillOnANearlyFullDeviceIsMadeNotRefused() throws {
        let engine = try XCTUnwrap(MetalFillEngine.shared, "no Metal device")
        let side = 256, count = side * side
        let reference = [UInt8](repeating: 0, count: count * 4)
        defer { MemoryBudget.shared.availableOverrideBytes = nil }
        let needed = MetalFillSession.predictedBytes(width: side, height: side, isLasso: false)
        MemoryBudget.shared.availableOverrideBytes = needed * 2
        XCTAssertFalse(MemoryBudget.valveAllows(needed, available: needed * 2), "PREMISE: the valve is shut")
        XCTAssertNotNil(engine.makeSession(referenceRGBA: reference, width: side, height: side).session,
                        "a fill the valve would have declined is made")
    }

    /// **A memo *read* keeps a cel alive ahead of one rendered more recently** — the half of the
    /// policy that use order buys over insertion order.
    ///
    /// The old evictor sorted by frame distance because a registry did not exist. Insertion order
    /// would have said almost the same thing during a scrub; this is the case where it does not — an
    /// onion skin, or a cel the artist keeps coming back to, is *read* rather than re-rendered, and
    /// under insertion order it would age out behind cels rendered once and never looked at again.
    ///
    /// **Both ways of reading a memo, because they are two entry points and only one of them was
    /// covered.** `cachedRender()` is what `StrokeCanvasView.refreshDisplay` asks before it decides
    /// whether to dispatch, and `render()` on a hit is what every other caller does; they reach
    /// `VectorRenderCache` through `noteUsed` and through `noteRendered`'s update path respectively,
    /// and a mutation sweep found the second one untested.
    @MainActor
    func testAMemoReadKeepsACelAheadOfOneRenderedMoreRecently() {
        for readsThroughRender in [false, true] {
            defer { VectorRenderCache.removeAll(); restoreBudget() }
            let entryBytes = 2048 * 1024 * 4
            VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
            allowOnly(entryBytes * 3)

            let canvases = (0..<3).map { _ in ownersCanvasCel() }
            for canvas in canvases { autoreleasepool { _ = canvas.render() } }
            XCTAssertEqual(VectorRenderCache.entryCount, 3, "control: the cache is exactly full")

            // Read the oldest one's memo. Nothing is rasterized either way — the second arm is a memo
            // *hit*, which is what makes it a use rather than a store.
            let rasterizationsBefore = canvases[0].rasterizations
            if readsThroughRender {
                autoreleasepool { _ = canvases[0].render() }
            } else if case .ready = canvases[0].cachedRender() {} else {
                XCTFail("control: the oldest entry must still be memoized before the read")
            }
            XCTAssertEqual(canvases[0].rasterizations, rasterizationsBefore,
                           "control: the read must be a hit, or this is measuring a store")

            // One more render, so exactly one entry has to go.
            let newcomer = ownersCanvasCel()
            autoreleasepool { _ = newcomer.render() }

            XCTAssertTrue(canvases[0].hasCachedImage,
                          "the cel that was read must survive — under insertion order it would be the victim (readsThroughRender: \(readsThroughRender))")
            XCTAssertFalse(canvases[1].hasCachedImage, "and the least recently used one is what goes")
            withExtendedLifetime(canvases) {}
            withExtendedLifetime(newcomer) {}
        }
    }

    /// **A canvas holding both a full and a preview render is charged for both.** `hasCachedImage`
    /// answers yes to either, so a cache that counted canvases would read a mid-slider-drag document
    /// as half the size it is — BUGS.md's census item 5 puts the vector memo at "up to two canvas
    /// images each" and that is the factor of two.
    @MainActor
    func testACanvasHoldingAFullAndAPreviewRenderIsChargedForBoth() {
        defer { VectorRenderCache.removeAll(); restoreBudget() }
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        allowOnly(Int.max)

        let canvas = ownersCanvasCel()
        _ = canvas.render(quality: .full)
        let full = VectorRenderCache.residentBytes
        XCTAssertGreaterThan(full, 0, "control: a full render is charged something")

        _ = canvas.render(quality: .preview)
        XCTAssertEqual(VectorRenderCache.residentBytes, full * 2,
                       "one canvas, two memos, twice the bytes — and one entry, which is why a count is not a bound")
        XCTAssertEqual(VectorRenderCache.entryCount, 1)
        withExtendedLifetime(canvas) {}
    }

    /// **An invalidation that frees the pixels frees the budget with them.**
    ///
    /// A memo dropped by an edit rather than by eviction still has to reach `VectorRenderCache`, or
    /// the budget goes on charging a canvas for a bitmap it no longer holds — and over-charging is
    /// not the harmless direction: it evicts *other* cels' renders to make room for bytes that are
    /// already free. Found by mutation-testing `invalidateRenderOnly`'s hook, which nothing caught.
    @MainActor
    func testAnInvalidationThatFreesThePixelsFreesTheBudgetWithThem() {
        defer { VectorRenderCache.removeAll(); restoreBudget() }
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        allowOnly(Int.max)

        let canvas = ownersCanvasCel()
        autoreleasepool { _ = canvas.render() }
        XCTAssertGreaterThan(VectorRenderCache.residentBytes, 0, "control: the render is charged")

        // **`bumpVersion()` and not `elements = []`**, which was the first attempt and did not free
        // anything: a wholesale list assignment declares a *region* of damage, and a region keeps the
        // picture it is going to repair. Only `.everything` drops both bases, which is what makes it
        // the edit that frees a canvas outright.
        canvas.bumpVersion()
        XCTAssertFalse(canvas.hasCachedImage, "control: the canvas really is holding nothing")
        XCTAssertEqual(VectorRenderCache.residentBytes, 0,
                       "and the budget must know — a stale charge evicts other cels to make room for free bytes")
        withExtendedLifetime(canvas) {}
    }

    /// **Dropping a memo by hand takes the canvas out of the budget too.** `dropCachedImage()` is
    /// called from outside eviction — by `VectorRenderCache.removeAll`, and by anything that decides a
    /// cel is not worth a render — and each of those has to give the bytes back to the accounting as
    /// well as to the allocator. The other half of the mutation that found the case above.
    @MainActor
    func testDroppingAMemoByHandGivesTheBytesBackToTheBudget() {
        defer { VectorRenderCache.removeAll(); restoreBudget() }
        VectorRenderCache.removeAll(); PixelOps.clearRasterizeCache()
        allowOnly(Int.max)

        let canvases = (0..<3).map { _ in ownersCanvasCel() }
        for canvas in canvases { autoreleasepool { _ = canvas.render() } }
        let full = VectorRenderCache.residentBytes
        XCTAssertEqual(VectorRenderCache.entryCount, 3, "control: three entries")

        canvases[1].dropCachedImage()

        XCTAssertEqual(VectorRenderCache.entryCount, 2)
        XCTAssertLessThan(VectorRenderCache.residentBytes, full,
                          "a hand-dropped memo must leave the accounting as well as the heap")
        withExtendedLifetime(canvases) {}
    }

    /// **A fill tapped on a nearly full iPad lands and says nothing**, end to end through
    /// `beginInteractiveFill` — what reaches the artist, not what the engine returns. The valve reads one
    /// byte to spare.
    @MainActor
    func testAFillTappedOnANearlyFullDeviceLandsAndSaysNothing() throws {
        try XCTSkipIf(MetalFillEngine.shared == nil, "no Metal device")
        defer { MemoryBudget.shared.availableOverrideBytes = nil }
        let manager = CanvasFixture.manager(layerCount: 1)
        CanvasFixture.setBakedContent(manager, layerIndex: 0,
                                      CanvasFixture.solidImage(.white,
                                                               rect: CGRect(origin: .zero, size: CanvasFixture.canvasSize)))
        MemoryBudget.shared.availableOverrideBytes = 1

        manager.notice = nil
        manager.beginInteractiveFill(at: CGPoint(x: 8, y: 8))
        manager.endInteractiveFill()
        manager.waitForFillWork()
        let settled = expectation(description: "anything owed to main has landed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { settled.fulfill() }
        wait(for: [settled], timeout: 5)

        XCTAssertNil(manager.notice, "no notice — got \(manager.notice?.code ?? "nothing")")
        XCTAssertTrue(manager.fillGestureActive, "the fill is up and adjustable, as with room to spare")
    }

    /// **The headroom valve declines a fill the budget allows.** `CompositorBudget.hasHeadroom` is
    /// dynamic where the budget is static — the distinction that type's own doc comment draws — and it
    /// is inert on the simulator, where `os_proc_available_memory()` answers 0. So the rule is asserted
    /// through the seam that takes the available bytes as an argument, which is the same split
    /// `textureBudgetBytes(physicalMemory:)` already uses.
    func testTheHeadroomValveDeclinesAFillThatTheBudgetWouldAllow() {
        let needed = MetalFillSession.predictedBytes(width: 2048, height: 1024, isLasso: false)
        // **`needed * 3 / 2` and not `needed`**, which is the whole assertion: a valve that had lost
        // its doubling would still decline at exactly `needed` (the test would be blind to the
        // mutation, and was) and would wrongly allow at one and a half times it. The doubling is
        // there because the textures are not the whole cost of the operation they belong to.
        XCTAssertFalse(MemoryBudget.valveAllows(needed, available: needed * 3 / 2),
                       "half again the bytes is not enough — the readback and the upload are paid on top")
        XCTAssertTrue(MemoryBudget.valveAllows(needed, available: needed * 3))
        XCTAssertTrue(MemoryBudget.valveAllows(needed, available: 0),
                      "0 is no information, not no memory — this must stay inert on the simulator")
    }

    // MARK: - SCHEDULER.md rule 5 — the one budget

    /// The number, from the device's measured limit: 0.48 of the iPad 9's 1,850 MiB — inside the two
    /// measured bounds `MemoryBudget.canvasFraction` derives — and the simulator runs on the reference.
    func testTheOneBudgetIsTheCanvasShareOfTheDevicesMeasuredLimit() {
        XCTAssertEqual(MemoryBudget.totalBytes(appLimitBytes: 1850 * Self.mib) / Self.mib, 888)
        XCTAssertEqual(MemoryBudget.referenceAppLimitBytes, 1850 * Self.mib)
        XCTAssertEqual(Self.originalTotal, MemoryBudget.totalBytes(appLimitBytes: 1850 * Self.mib),
                       "the simulator answers 0 available, so it runs on the reference iPad")
        XCTAssertGreaterThanOrEqual(Self.originalTotal / Self.mib, 667 + 191,
                                    "the owner's scene on screen and a bake's two-frame peak must fit")
        XCTAssertLessThanOrEqual(Self.originalTotal / Self.mib + 252, 1165,
                                 "and the rest of the app, measured, must still fit the gate's allowance")
        XCTAssertLessThan(MemoryBudget.canvasFraction, CanvasManager.gradedWorkingSetBudgetFraction,
                          "canvas-sized memory must leave the rest of the app room inside what the gate allows it")
    }

    /// Admission: within the budget a grant; beyond it, with nothing left to evict, an R1 answer is
    /// granted past the budget (counted as an overdraft, never refused) while R3 is refused; a release
    /// gives the bytes back.
    func testAnAnswerBeyondTheBudgetIsGrantedPastItAndBackgroundWorkIsRefused() {
        let budget = MemoryBudget(totalBytes: 100)
        let first = budget.admit(60, as: .answer)
        XCTAssertNotNil(first)
        XCTAssertNil(budget.admit(50, as: .later), "60 + 50 is over 100: background work is refused")
        XCTAssertEqual(budget.refusals, 1)
        let second = budget.admit(50, as: .answer)
        XCTAssertNotNil(second, "an answer is not: nothing can be evicted, so it is granted past the budget")
        XCTAssertEqual(budget.refusals, 1)
        XCTAssertEqual(budget.overdrafts, 1)
        XCTAssertEqual(budget.heldBytes, 110)
        first?.release()
        XCTAssertEqual(budget.heldBytes, 50, "a grant let go of is given back, one held is counted")
        withExtendedLifetime(second) {}
    }

    /// **Later work parked holding memory gives it back to an answer waiting for room** — SCHEDULER.md
    /// rule 5 (R2/R3 stay queued holding nothing). The install gate, Dec 7: at the Move lift a bake parked
    /// at its checkpoint (rule 3) kept its 95 MiB frame while the answers ran, and they were granted past
    /// the budget on top of it (`FrameBaker:862=95` among the holders of 1,266 MiB). The answer now waits
    /// for that frame as it waits for another answer's, and the bake, asked at its checkpoint, declines
    /// and lets go — counted as a refusal, so the bake defers the frame rather than failing it.
    func testLaterWorkParkedHoldingMemoryGivesItBackToAnAnswerWaitingForRoom() {
        let budget = MemoryBudget(totalBytes: 100)
        XCTAssertFalse(budget.laterWorkMustGiveBack(), "no answer waits: nothing is asked of anyone")

        // The bake: 80 held, parked at its checkpoint until it is asked to give it back (at most 3 s).
        let bakeHolds = DispatchSemaphore(value: 0)
        var gaveBack = false, askedWhileNothingWaited = true
        let bake = expectation(description: "the parked bake")
        Thread {
            JobClass.$outsideAJob.withValue(.later) {
                WorkLedger.run(.later) {
                    let frame = budget.admit(80, as: .later)
                    askedWhileNothingWaited = budget.laterWorkMustGiveBack()
                    bakeHolds.signal()
                    let end = Date().addingTimeInterval(3)
                    while Date() < end, !gaveBack {
                        gaveBack = budget.laterWorkMustGiveBack()
                        Thread.sleep(forTimeInterval: 0.02)
                    }
                    frame?.release()
                }
            }
            bake.fulfill()
        }.start()
        bakeHolds.wait()
        XCTAssertFalse(askedWhileNothingWaited, "PREMISE: a bake with no answer waiting keeps going")

        var heldWhenGranted = 0
        let answer = expectation(description: "the answer")
        Thread {
            WorkLedger.run(.answer) {
                let grant = budget.admit(50, as: .answer)
                heldWhenGranted = budget.heldBytes
                grant?.release()
            }
            answer.fulfill()
        }.start()
        wait(for: [bake, answer], timeout: 5)
        XCTAssertTrue(gaveBack, "the parked bake was never asked to give its frame back")
        XCTAssertEqual(budget.overdrafts, 0, "the answer was granted past the budget on top of the parked bake's frame")
        XCTAssertEqual(heldWhenGranted, 50, "the answer was granted inside the budget once the frame came back")
        XCTAssertEqual(budget.givenBack, 1)
        XCTAssertEqual(budget.refusals, 1, "a give-back is the bake's refusal, so it defers the frame (`.deferred`)")
    }

    /// **Answers running at once do not stack past the budget** (TODO (18), MEASURED on the install gate
    /// under load: an Undo's picture was granted past the budget on top of another answer's pair rebuild
    /// and a bake's frame — six layer pictures and two merged pairs, 1,096 of 888 MiB). An answer with
    /// nothing left to evict and nothing granted in its own work waits for what other work in flight
    /// hands back, and is then granted inside the budget; what it waits for is counted per piece of work
    /// (`WorkLedger`), never per thread — pool threads keep running jobs whose pictures outlive them.
    func testAnAnswerWaitsForAnotherAnswersMemoryRatherThanStackingPastTheBudget() {
        let budget = MemoryBudget(totalBytes: 100)
        /// Runs `body` as one piece of work of `jobClass` on a thread of its own.
        func work(_ name: String, _ jobClass: JobClass = .answer, _ body: @escaping () -> Void) -> XCTestExpectation {
            let done = expectation(description: name)
            Thread { WorkLedger.run(jobClass) { body() }; done.fulfill() }.start()
            return done
        }

        // Another answer's 80 in flight: the second waits for it and is granted inside the budget.
        let firstHeld = DispatchSemaphore(value: 0)
        let first = work("the first answer holds 80 for 0.2 s") {
            let grant = budget.admit(80, as: .answer)
            firstHeld.signal()
            Thread.sleep(forTimeInterval: 0.2)
            grant?.release()
        }
        firstHeld.wait()
        var heldWhenGranted = 0
        let second = work("the second answer") {
            let grant = budget.admit(50, as: .answer)
            heldWhenGranted = budget.heldBytes
            grant?.release()
        }
        wait(for: [first, second], timeout: 5)
        XCTAssertEqual(budget.overdrafts, 0, "the second answer waited for the first's 80 instead of overdrawing")
        XCTAssertEqual(heldWhenGranted, 50, "and was granted inside the budget once they came back")
        XCTAssertEqual(budget.answerWaits, 1)

        // A thread that ran an earlier job whose picture outlives it still waits in its next job: the
        // kept 30 is not this work's (pc2: pool threads holding pictures overdrew without waiting).
        var kept: MemoryBudget.Grant?
        let firstJobKept = DispatchSemaphore(value: 0), secondJobMayRun = DispatchSemaphore(value: 0)
        let next = expectation(description: "the thread's second job is granted")
        Thread {
            WorkLedger.run(.answer) { kept = budget.admit(30, as: .answer) }
            firstJobKept.signal()
            secondJobMayRun.wait()
            WorkLedger.run(.answer) {
                let grant = budget.admit(50, as: .answer)
                heldWhenGranted = budget.heldBytes
                grant?.release()
            }
            next.fulfill()
        }.start()
        firstJobKept.wait()
        let otherHeld = DispatchSemaphore(value: 0)
        let other = work("an answer holds 60 for 0.2 s") {
            let grant = budget.admit(60, as: .answer)
            otherHeld.signal()
            Thread.sleep(forTimeInterval: 0.2)
            grant?.release()
        }
        otherHeld.wait()
        secondJobMayRun.signal()
        wait(for: [other, next], timeout: 5)
        XCTAssertEqual(budget.overdrafts, 0, "the job waited although its thread holds an earlier job's picture")
        XCTAssertEqual(heldWhenGranted, 80)
        XCTAssertEqual(budget.answerWaits, 2)
        kept = nil

        // What ended work kept is not in flight, and a bake is never waited for: granted past the
        // budget at once, counted, no wait (once the landing that follows ended work has had its turn).
        Thread.sleep(forTimeInterval: MemoryBudget.landingGrace)
        var keptByEndedWork = budget.admit(80, as: .answer)
        let bakeHeld = DispatchSemaphore(value: 0), bakeMayEnd = DispatchSemaphore(value: 0)
        let bake = work("a bake holds 15", .later) {
            let grant = budget.admit(15, as: .later)
            bakeHeld.signal()
            bakeMayEnd.wait()
            grant?.release()
        }
        bakeHeld.wait()
        var waitedFor = 0.0
        let third = work("an answer with nothing in flight to wait for") {
            let started = Date()
            let grant = budget.admit(50, as: .answer)
            waitedFor = Date().timeIntervalSince(started)
            grant?.release()
        }
        wait(for: [third], timeout: 5)
        bakeMayEnd.signal()
        wait(for: [bake], timeout: 5)
        XCTAssertEqual(budget.overdrafts, 1, "granted past the budget")
        XCTAssertEqual(budget.answerWaits, 2, "without waiting")
        XCTAssertLessThan(waitedFor, MemoryBudget.answerWait / 2)
        XCTAssertNotNil(keptByEndedWork)
        keptByEndedWork = nil

        // Work in flight that does not end is waited for only so long: granted past the budget, never refused.
        let stuckHeld = DispatchSemaphore(value: 0), stuckMayEnd = DispatchSemaphore(value: 0)
        let stuck = work("an answer holds 80 and does not end") {
            let grant = budget.admit(80, as: .answer)
            stuckHeld.signal()
            stuckMayEnd.wait()
            grant?.release()
        }
        stuckHeld.wait()
        let fourth = work("an answer behind it") {
            let started = Date()
            let grant = budget.admit(50, as: .answer)
            waitedFor = Date().timeIntervalSince(started)
            grant?.release()
        }
        wait(for: [fourth], timeout: 5)
        stuckMayEnd.signal()
        wait(for: [stuck], timeout: 5)
        XCTAssertEqual(budget.overdrafts, 2, "granted past the budget once the wait ran out")
        XCTAssertGreaterThanOrEqual(waitedFor, MemoryBudget.answerWait * 0.9)
    }

    /// **SCHEDULER.md rule 5: a job asks for its whole peak once, before it holds anything** (TODO (18),
    /// MEASURED pc5: a walk already holding its frame asked for a 95 MiB layer picture and, holding
    /// memory, could not wait — granted past the budget `[holds]`). Every ask inside the work draws from
    /// the peak, so its one wait is taken holding nothing; what it did not use goes back when it ends;
    /// what it keeps has landed and no longer stops the next step of the same job waiting.
    func testAJobAdmittedForItsWholePeakWaitsHoldingNothingAndDrawsEveryAskFromIt() throws {
        let budget = MemoryBudget(totalBytes: 100)
        func work(_ name: String, _ body: @escaping () -> Void) -> XCTestExpectation {
            let done = expectation(description: name)
            Thread { WorkLedger.run(.answer) { body() }; done.fulfill() }.start()
            return done
        }
        /// Another answer holding 80 for 0.2 s while `body` runs as an answer of its own.
        func behindAnotherAnswer(_ body: @escaping () -> Void) {
            let held = DispatchSemaphore(value: 0)
            let other = work("another answer holds 80 for 0.2 s") {
                let grant = budget.admit(80, as: .answer)
                held.signal()
                Thread.sleep(forTimeInterval: 0.2)
                grant?.release()
            }
            held.wait()
            let job = work("the job", body)
            wait(for: [other, job], timeout: 5)
        }

        // Drawn from the peak: three asks inside cost the budget nothing beyond it; past it, counted.
        var heldInside: [Int] = []
        var kept: MemoryBudget.Grant?
        var roomInside: [Int] = []
        wait(for: [work("a job of three asks") {
            budget.withPeak(60, as: .answer) { admitted in
                XCTAssertTrue(admitted)
                heldInside.append(budget.heldBytes)
                kept = budget.admit(40, as: .answer)
                let patch = budget.admit(20, as: .answer)
                heldInside.append(budget.heldBytes)
                roomInside.append(budget.peakRoom)
                patch?.release()
                roomInside.append(budget.peakRoom)
                let past = budget.admit(50, as: .answer)
                heldInside.append(budget.heldBytes)
                past?.release()
            }
        }], timeout: 5)
        XCTAssertEqual(heldInside, [60, 60, 110], "asks inside the peak draw from it; past it they are asked anew")
        XCTAssertEqual(roomInside, [0, 20], "a grant let go of inside the work goes back to its peak")
        XCTAssertEqual(budget.heldBytes, 40, "the unused 20 went back when the work ended; the kept 40 stays")
        XCTAssertTrue(budget.censusField.contains("pastPeak"), budget.censusField)
        kept = nil
        XCTAssertEqual(budget.heldBytes, 0, "and is handed back when let go")
        let overdraftsBefore = budget.overdrafts

        // Refused whole, holding nothing: background work that does not fit does not start.
        budget.withPeak(150, as: .later) { admitted in
            XCTAssertFalse(admitted)
            XCTAssertEqual(budget.heldBytes, 0)
        }

        // The wait is taken holding nothing: behind another answer's 80, the peak waits for it and is
        // granted inside the budget, and the job's own asks never ask again.
        var heldWhenAdmitted = 0
        behindAnotherAnswer {
            budget.withPeak(60) { _ in
                heldWhenAdmitted = budget.heldBytes
                let picture = budget.admit(50, as: .answer), patch = budget.admit(10, as: .answer)
                withExtendedLifetime((picture, patch)) {}
            }
        }
        XCTAssertEqual(heldWhenAdmitted, 60, "admitted once the other answer's 80 came back")
        XCTAssertEqual(budget.overdrafts, overdraftsBefore, "never past the budget")
        XCTAssertEqual(budget.answerWaits, 1)

        // A picture the job's first step kept has landed: its next step still waits rather than overdraw.
        Thread.sleep(forTimeInterval: MemoryBudget.landingGrace)
        var landed: MemoryBudget.Grant?
        behindAnotherAnswer {
            budget.withPeak(10) { _ in landed = budget.admit(10, as: .answer) }
            budget.withPeak(20) { _ in heldWhenAdmitted = budget.heldBytes }
        }
        XCTAssertEqual(budget.overdrafts, overdraftsBefore, "the kept 10 is the canvas's, not the job's, once installed")
        XCTAssertEqual(budget.answerWaits, 2)
        XCTAssertEqual(heldWhenAdmitted, 30)
        landed = nil

        // …and is not work in flight to anyone else either: an answer behind a job still running, whose
        // finished step kept 80, is not held a whole `answerWait` for bytes that will not come back.
        Thread.sleep(forTimeInterval: MemoryBudget.landingGrace)
        var keptByStep: MemoryBudget.Grant?
        let stepKept = DispatchSemaphore(value: 0), jobMayEnd = DispatchSemaphore(value: 0)
        let running = work("a job whose first step kept 80") {
            budget.withPeak(80) { _ in keptByStep = budget.admit(80, as: .answer) }
            stepKept.signal()
            jobMayEnd.wait()
        }
        stepKept.wait()
        var waitedBehindKept = 0.0
        wait(for: [work("an answer beside it") {
            let started = Date()
            let grant = budget.admit(50, as: .answer)
            waitedBehindKept = Date().timeIntervalSince(started)
            grant?.release()
        }], timeout: 5)
        jobMayEnd.signal()
        wait(for: [running], timeout: 5)
        XCTAssertLessThan(waitedBehindKept, MemoryBudget.answerWait / 2, "the kept 80 landed when its step ended")
        keptByStep = nil
        let overdraftsBehindKept = budget.overdrafts - overdraftsBefore

        // **No job holding memory waits for more** (rule 5): a peak asked by work that already holds
        // something is granted past the budget at once, never waited for.
        Thread.sleep(forTimeInterval: MemoryBudget.landingGrace)
        var waitedFor = 0.0
        let waitsBefore = budget.answerWaits
        behindAnotherAnswer {
            let holding = budget.admit(10, as: .answer)
            let started = Date()
            budget.withPeak(50) { _ in waitedFor = Date().timeIntervalSince(started) }
            holding?.release()
        }
        XCTAssertEqual(budget.overdrafts, overdraftsBefore + overdraftsBehindKept + 1, "granted past the budget")
        XCTAssertEqual(budget.answerWaits, waitsBefore, "without waiting")
        XCTAssertLessThan(waitedFor, MemoryBudget.answerWait / 2)
        XCTAssertTrue(budget.censusField.contains("0MiB/holds"), budget.censusField)

        // Nested work draws its peak from the enclosing one's.
        Thread.sleep(forTimeInterval: MemoryBudget.landingGrace)
        var nested: MemoryBudget.Grant?
        budget.withPeak(70, as: .answer) { _ in
            budget.withPeak(40, as: .answer) { _ in nested = budget.admit(40, as: .answer) }
            XCTAssertEqual(budget.heldBytes, 70, "the inner peak came out of the outer one")
            XCTAssertEqual(budget.peakRoom, 30)
        }
        XCTAssertEqual(budget.heldBytes, 40)
        nested = nil
        XCTAssertEqual(budget.heldBytes, 0)
        withExtendedLifetime((kept, landed, nested, keptByStep)) {}
    }

    /// Eviction order: what is kept in case goes first, least recently used first, then what is
    /// current; what is shown never.
    func testAdmissionEvictsCacheBeforeCurrentLeastRecentlyUsedFirstAndNeverWhatIsShown() {
        let budget = MemoryBudget(totalBytes: 100)
        var evicted: [String] = []
        func entry(_ name: String, _ nextUse: MemoryBudget.NextUse, _ bytes: Int) -> MemoryBudget.Entry {
            let made = budget.entry(name, nextUse: nextUse, comesBack: .rebuild(ms: 100)) { evicted.append(name) }
            made.update(bytes: bytes)
            return made
        }
        let shown = entry("shown", .now, 40)
        let current = entry("current", .soon(rank: 0), 20)
        let older = entry("older", .unlikely, 15)
        let newer = entry("newer", .unlikely, 15)
        older.touch()   // read after `newer` was made: `newer` is now the least recently used
        XCTAssertEqual(budget.heldBytes, 90)

        let first = budget.admit(20, as: .answer)
        XCTAssertNotNil(first)
        XCTAssertEqual(evicted, ["newer"], "the least recently used cache entry, and only as much as needed")
        let second = budget.admit(25, as: .answer)
        XCTAssertNotNil(second)
        XCTAssertEqual(evicted, ["newer", "older", "current"], "the rest of the cache, then what is current")
        let third = budget.admit(16, as: .answer)
        XCTAssertNotNil(third, "40 shown and 45 granted leave 15: an answer is granted past the budget")
        XCTAssertEqual(shown.bytes, 40, "and what is shown is never evicted for it")
        XCTAssertEqual(budget.overdrafts, 1)
        withExtendedLifetime((shown, current, older, newer, first, second, third)) {}
    }

    /// R2/R3 never take the frame about to be played, and main never waits.
    func testBackgroundWorkEvictsOnlyTheCacheAndMainNeverWaits() {
        let budget = MemoryBudget(totalBytes: 100)
        let current = budget.entry("current", nextUse: .soon(rank: 0), comesBack: .disk(ms: 10)) {}
        current.update(bytes: 80)
        let started = Date()
        XCTAssertNil(budget.admit(30, as: .later), "on main, R3 is refused rather than waiting")
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "and refused at once")
        XCTAssertEqual(current.bytes, 80, "R3 must not evict what is current")
        let answer = budget.admit(30, as: .answer)
        XCTAssertNotNil(answer, "an R1 answer may")
        XCTAssertEqual(current.bytes, 0)
        withExtendedLifetime(answer) {}
    }

    /// R2/R3 wait before they start, holding nothing, off main — for a release, or until cancelled.
    /// An allocation itself is never waited on, so a job cannot wait on memory it holds itself.
    func testBackgroundWorkWaitsForRoomBeforeItStartsAndStopsWhenCancelled() {
        let budget = MemoryBudget(totalBytes: 100)
        let holder = budget.admit(90, as: .answer)
        XCTAssertFalse(budget.waitForRoom(50), "main never waits")
        XCTAssertNil(budget.admit(50, as: .later), "and an allocation is answered at once")
        let roomed = expectation(description: "R3 finds room after the release")
        DispatchQueue.global().async {
            if budget.waitForRoom(50), budget.heldBytes == 0 { roomed.fulfill() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { holder?.release() }
        wait(for: [roomed], timeout: 5)
        XCTAssertEqual(budget.heldBytes, 0, "waiting for room holds none of it")

        let full = budget.admit(90, as: .answer)
        let cancelledAnswer = expectation(description: "a cancelled wait answers false")
        DispatchQueue.global().async {
            if !budget.waitForRoom(50, cancelled: { true }) { cancelledAnswer.fulfill() }
        }
        wait(for: [cancelledAnswer], timeout: 2)
        withExtendedLifetime(full) {}
    }

    /// **A `makeRoom` that says no is a refusal, counted where it was asked** — TODO (18): a graded
    /// bake's GPU composite asks `makeRoom` for its textures, and a no that the census did not count
    /// read to the bake as a composite that cannot be made, failing every graded frame for good where a
    /// refusal is a retry. An answer's room is always made, and a yes is no refusal.
    func testAMakeRoomRefusalIsCountedAtItsSite() {
        let budget = MemoryBudget(totalBytes: 100)
        let held = budget.admit(60, as: .answer)
        XCTAssertTrue(budget.makeRoom(for: 30, as: .later))
        XCTAssertEqual(budget.refusals, 0, "room that is there is no refusal")
        XCTAssertFalse(budget.makeRoom(for: 50, as: .later), "60 + 50 is over 100")
        XCTAssertEqual(budget.refusals, 1)
        XCTAssertTrue(budget.censusField.contains("refusedBy:MemoryBudgetLogicTests"), "the site is named: \(budget.censusField)")
        XCTAssertTrue(budget.makeRoom(for: 50, as: .answer))
        XCTAssertEqual(budget.refusals, 1, "an answer is never refused")
        withExtendedLifetime(held) {}
    }

    /// **The device's valve is inside the one budget**: on a nearly full iPad, background work is
    /// refused what the budget allows; an answer makes room first — everything it may take goes, so the
    /// device has it back — and is granted.
    func testTheDeviceValveRefusesBackgroundWorkAndMakesRoomForAnAnswer() {
        let budget = MemoryBudget(totalBytes: 1000)
        var evicted = false
        let memo = budget.entry("memo", nextUse: .soon(rank: 0), comesBack: .rebuild(ms: 100)) { evicted = true }
        memo.update(bytes: 10)
        budget.availableOverrideBytes = 150
        XCTAssertNil(budget.admit(100, as: .later), "150 left on the device is less than twice 100")
        XCTAssertNotNil(budget.admit(70, as: .later), "and more than twice 70")
        XCTAssertFalse(evicted, "R3 takes nothing that is wanted soon")
        XCTAssertNotNil(budget.admit(100, as: .answer), "an answer is granted")
        XCTAssertTrue(evicted, "after what it may take was let go")
        XCTAssertFalse(budget.makeRoom(for: 100, as: .later))
        XCTAssertTrue(budget.makeRoom(for: 100, as: .answer))
        budget.availableOverrideBytes = 0
        XCTAssertTrue(budget.makeRoom(for: 900, as: .later), "0 available is no information, not no memory")
        withExtendedLifetime(memo) {}
    }

    /// **A picture is counted for as long as its pixels live**, not for as long as a cache names it:
    /// evicting a memo while a job still draws from it frees nothing, and the budget must say so.
    func testADrawnPictureIsHeldUntilItsPixelsAreFreedWhereverItWent() {
        let before = MemoryBudget.shared.inFlightBytes
        autoreleasepool {
            let picture = PixelOps.drawImage(size: CGSize(width: 100, height: 50)) { cg in
                cg.setFillColor(UIColor.red.cgColor); cg.fill(CGRect(x: 0, y: 0, width: 10, height: 10)); return true
            }
            XCTAssertEqual(MemoryBudget.shared.inFlightBytes - before, 100 * 50 * 4, "the pixels are charged")
            XCTAssertEqual(picture?.cgImage?.width, 100)
        }
        XCTAssertEqual(MemoryBudget.shared.inFlightBytes, before, "and given back with them")
        autoreleasepool {
            XCTAssertNil(PixelOps.drawImage(size: CGSize(width: 10, height: 10)) { _ in false }, "an abandoned draw is no picture")
        }
        XCTAssertEqual(MemoryBudget.shared.inFlightBytes, before, "and charges nothing")
    }

    /// No cache above its share: the ring is a flat sixth of the budget whatever the canvas — and
    /// at the owner's 5000² that sixth holds six half-size frames, where it held two full ones — and
    /// source pixels are held to the budget itself.
    func testNoCacheIsSizedAboveItsShareOfTheOneBudget() {
        let budget = 888 * Self.mib
        let half5000 = 2500 * 2500 * 4
        XCTAssertEqual(CanvasManager.frameRingByteBudget(sharedBudgetBytes: budget), budget / 6, "a sixth of the one budget")
        XCTAssertGreaterThanOrEqual(CanvasManager.frameRingByteBudget(sharedBudgetBytes: budget) / half5000, 6,
                                    "the owner's scene keeps at least six frames resident at fit zoom")
        XCTAssertEqual(CanvasManager.frameRingByteBudget(sharedBudgetBytes: 64 * Self.mib),
                       CanvasManager.minimumFrameRingByteBudget, "and never below the floor")
        XCTAssertEqual(RasterResidency.shared.budgetBytes, MemoryBudget.deviceTotalBytes,
                       "source pixels hold up to the one budget, never a number of their own")
    }

    /// **A vector-only cel's flatten is the canvas's own memo, not a second canvas-sized copy** — the
    /// 95 MiB-a-layer double the playcheck's memgraphs found at 5000².
    @MainActor
    func testAVectorOnlyFlattenIsTheCanvasMemoAndIsNotMemoisedTwice() {
        PixelOps.clearRasterizeCache()
        defer { PixelOps.clearRasterizeCache(); VectorRenderCache.removeAll() }
        let canvas = ownersCanvasCel()
        var cel = Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: CGSize(width: 2048, height: 1024)))
        cel.vector = canvas
        let flattened = PixelOps.rasterize(cel: cel, canvasSize: CGSize(width: 2048, height: 1024))
        XCTAssertNotNil(flattened)
        XCTAssertTrue(flattened === canvas.render(), "the flatten must hand the canvas's picture through")
        XCTAssertEqual(PixelOps.rasterizeCacheBytes, 0, "and the flatten memo must not hold it a second time")
    }

    /// **R2 waits for a bake's memory, and the bake yields to it** (SCHEDULER.md §2: R2 outranks R3).
    /// MEASURED on the iPad (TODO 18, Dec 4, fill at 5000² × 5 layers): refused instead, the onion ghost
    /// asked again every settle and lost to the bake's next frame 6–12 times — each a counted refusal —
    /// before it was drawn. Waiting holds nothing (rule 5), and R3 asks for no room while R2 waits.
    func testSoonWorkWaitsForABakesMemoryAndTheBakeYieldsToIt() {
        let budget = MemoryBudget(totalBytes: 100)
        func work(_ name: String, _ jobClass: JobClass, _ body: @escaping () -> Void) -> XCTestExpectation {
            let done = expectation(description: name)
            Thread { WorkLedger.run(jobClass) { body() }; done.fulfill() }.start()
            return done
        }
        let lock = NSLock()
        var ghostGrantedAt = Date.distantFuture, laterRoomAt = Date.distantPast, ghostAdmitted = false

        let bakeHolds = DispatchSemaphore(value: 0)
        let bake = work("a bake's frame holds 80 for 0.4 s", .later) {
            budget.withPeak(80, as: .later) { admitted in
                XCTAssertTrue(admitted)
                bakeHolds.signal()
                Thread.sleep(forTimeInterval: 0.4)
            }
        }
        bakeHolds.wait()
        let ghost = work("the onion ghost asks for 50", .soon) {
            budget.withPeak(50, as: .soon) { admitted in
                lock.lock(); ghostAdmitted = admitted; ghostGrantedAt = Date(); lock.unlock()
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertEqual(budget.soonWaits, 1, "the ghost waits for the bake's frame rather than being refused")
        // 20 is free now, but the bake's next frame does not take it while the ghost waits.
        let nextFrame = work("the bake's next frame asks for 20", .later) {
            let room = budget.waitForRoom(20)
            lock.lock(); laterRoomAt = Date(); lock.unlock()
            XCTAssertTrue(room)
        }
        wait(for: [bake, ghost, nextFrame], timeout: 5)
        XCTAssertTrue(ghostAdmitted, "the ghost is drawn once the bake's frame hands its memory back")
        XCTAssertEqual(budget.refusals, 0, "and nothing was refused")
        XCTAssertGreaterThan(laterRoomAt, ghostGrantedAt, "R3 asked again only after R2 had its room")
    }
}
