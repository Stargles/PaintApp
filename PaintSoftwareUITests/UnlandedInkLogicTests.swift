import XCTest
import UIKit

/// **BUGS.md's 2026-09-04 defect, run rather than reasoned about** — *"Starting a stroke before the
/// last one has rendered leaves the last one off screen"*.
///
/// That entry opens by saying the defect is *"confirmed by tracing every path that repaints the
/// base, not measured"*, because `StrokeCanvasView` is not in this target and the sequence is too
/// fast to catch by hand. `UnlandedInk` is the decision lifted out of the view for exactly that
/// reason, and this is the sequence the entry describes, step by step.
///
/// **What each test's two operands are** is written on it, because the failure shapes CLAUDE.md
/// records are all failures of the operands rather than of the arithmetic. The one that applies here
/// most is *"an assertion true at the wrong level"*: the thing worth pinning is not that an array
/// appends, it is that **the picture is still on screen at the step the old code dropped it**, so
/// every assertion below is taken at a named step of the artist's sequence rather than after it.
final class UnlandedInkLogicTests: XCTestCase {

    func testImagePicturesHandTheirExistingBitmapToTheLayer() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        let picture = UnlandedInk.Picture(id: 1, version: 1, windowRect: .zero, alpha: 1,
                                         replacesBase: false, image: image)
        let shown = try XCTUnwrap(picture.contents.makeView(level: 0) as? UIImageView)
        XCTAssertTrue(shown.image === image,
                      "brush pictures keep UIImage's scale and orientation handling without a copy")
    }

    func testTransformedGroupKeepsItsImagePlacementAndClipsUnderNewerReplacement() throws {
        let size = Self.canvasSize
        let image = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { context in
            UIColor.red.setFill()
            context.cgContext.fill(CGRect(x: 12, y: 12, width: 12, height: 10))
        }
        let transform = CATransform3DMakeTranslation(4, 0, 0)
        let contents = UnlandedInk.Picture.Contents.transformedGroup(image: image, canvasSize: size,
                                                                      transform: transform, windows: [])
        let shown = contents.makeView(level: 0)
        XCTAssertTrue(CATransform3DEqualToTransform(shown.layer.transform, transform))
        XCTAssertTrue((shown.subviews.first as? UIImageView)?.image === image,
                      "the held group aliases the bitmap that was already on screen")

        let picture = UnlandedInk.Picture(id: 1, version: 1,
            windowRect: CGRect(origin: .zero, size: size), alpha: 1,
            replacesBase: false, contents: contents)
        var ink = UnlandedInk()
        ink.hold(picture)
        let patch = CGRect(x: 20, y: 12, width: 12, height: 10)
        let blue = UIGraphicsImageRenderer(size: patch.size, format: PixelOps.transparentFormat()).image { context in
            UIColor.blue.setFill()
            context.cgContext.fill(CGRect(x: patch.width - 2, y: 0, width: 2, height: patch.height))
        }
        ink.hold(.init(id: 2, version: 2, windowRect: patch,
                       replacing: CGPath(rect: patch, transform: nil), contents: .image(blue)))
        let plan = ink.displayPlan(placement: .identity, coveringPaths: [])
        XCTAssertNotNil(plan.baseHole, "the newer replacement still punches only its own footprint")
        XCTAssertNotNil(plan.pictures.first?.clip,
                        "the older transformed picture is clipped beneath a later replacement")

        let actual = Self.plannedPicture(plan)
        let expected = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { context in
            UIColor.black.setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(x: 4, y: 0, width: size.width, height: size.height))
            context.cgContext.clear(patch)
            blue.draw(in: patch)
        }
        XCTAssertEqual(try Self.worstChannelDifference(Self.bytes(of: actual), Self.bytes(of: expected)), 0,
                       "the translated group keeps its placement, remains additive over the base, and yields to newer replacement ink")
    }

    // MARK: - The defect

    /// **The whole defect, as five steps.** Stroke *n* is finished and its render is in flight;
    /// stroke *n+1* begins, is drawn, and finishes, all before that render lands.
    ///
    /// The operands are *"is stroke n's picture among the pictures on screen"* at step 3 — the step
    /// where the shipped code released `scratchIsHeldForRerender` because a new `scratch` had been
    /// assigned — against *"it is"*. Deleting `hold`'s append, or restoring the old release, empties
    /// it and this goes red.
    func testAStrokeStartedBeforeTheLastOneRenderedLeavesBothOnScreen() {
        var ink = UnlandedInk()

        // 1. Stroke n commits at version 7. Its render is dispatched and has not landed.
        ink.hold(Self.paint(id: 1, version: 7))
        XCTAssertEqual(ink.pictures.map(\.id), [1],
                       "step 1: the stroke that has just been committed is on screen as held ink, "
                       + "because the base slot still holds the render that predates it")

        // 2. Stroke n+1 begins. The view mints a *new* live scratch here, which is the event the
        //    shipped code turned into "release the previous stroke". `UnlandedInk` is not told about
        //    it at all — a live scratch is not its business — so nothing may move.
        XCTAssertEqual(ink.pictures.map(\.id), [1],
                       "step 2: beginning the next stroke must not move held ink. This is the step "
                       + "BUGS.md names: the shipped code released the hold in `scratch`'s didSet, "
                       + "so stroke n was in neither the base nor the overlay")

        // 3. Stroke n+1 commits at version 8, before the render of 7 has landed.
        ink.hold(Self.paint(id: 2, version: 8))
        XCTAssertEqual(ink.pictures.map(\.id), [1, 2],
                       "step 3: two finished strokes, neither of them in the base, are both on screen")

        // 4. The render of version 7 lands. It contains stroke n and not stroke n+1.
        ink.retire(upTo: 7)
        XCTAssertEqual(ink.pictures.map(\.id), [2],
                       "step 4: the base now contains stroke n, so holding its picture as well would "
                       + "draw it twice — and stroke n+1 is still the base's alone to lack")

        // 5. The render of version 8 lands.
        ink.retire(upTo: 8)
        XCTAssertTrue(ink.isEmpty,
                      "step 5: a base that contains every stroke leaves nothing for the overlay to say")
    }

    /// **A later render is a superset, so one landing can retire several.** Renders are dispatched
    /// one per commit onto a single serial queue, and a fast artist finishes two strokes inside one
    /// of them — so the base that finally lands is a picture of both.
    ///
    /// Operands: the held set after `retire(upTo: 9)` against empty. It would go red on `==` instead
    /// of `<=`, which is the one-character mistake this pins.
    func testABaseThatArrivesLateRetiresEveryStrokeItContains() {
        var ink = UnlandedInk()
        ink.hold(Self.paint(id: 1, version: 7))
        ink.hold(Self.paint(id: 2, version: 8))
        ink.hold(Self.paint(id: 3, version: 9))
        ink.retire(upTo: 9)
        XCTAssertTrue(ink.isEmpty,
                      "a render of version 9 walked a display list containing all three strokes, so "
                      + "all three are in the base it installed")
    }

    /// **A base older than the ink does not retire it**, which is the other half of the same
    /// comparison and the half that would show as ink vanishing rather than as ink doubled.
    ///
    /// Reachable in the shipped app: `DeferredVectorRender.step` can install a *memoized* render
    /// (`.showNow`) for a version the canvas has since moved past, and `beginVectorFloat` renders
    /// synchronously at whatever version it finds.
    func testABaseOlderThanTheHeldInkRetiresNothing() {
        var ink = UnlandedInk()
        ink.hold(Self.paint(id: 1, version: 12))
        ink.retire(upTo: 11)
        XCTAssertEqual(ink.pictures.map(\.id), [1],
                       "a base rasterized before this stroke existed cannot contain it")
    }

    // MARK: - What reaches the screen

    /// **Commit order is z-order, and it is the order the base will draw them in.**
    /// `VectorCanvas.renderLocalContent` walks the display list in order and appends put a new
    /// stroke at the end, so a held set that composited in any other order would swap over at the
    /// moment the base landed.
    ///
    /// Operands: the ids in `pictures` against the order they were held in. It could go red — an
    /// implementation that inserted at the head, or sorted by version descending, or de-duplicated
    /// by window, would fail it.
    func testHeldPicturesStayInCommitOrder() {
        var ink = UnlandedInk()
        ink.hold(Self.paint(id: 5, version: 1))
        ink.hold(Self.paint(id: 6, version: 2))
        ink.hold(Self.paint(id: 7, version: 3))
        XCTAssertEqual(ink.pictures.map(\.id), [5, 6, 7],
                       "the screen stacks finished strokes in the order they were made, which is the "
                       + "order the display list will draw them in when the base replaces them")
    }

    /// **Every picture keeps its own alpha, and that is why they are separate layers rather than one
    /// accumulating surface.** BRUSH.md §2.11 caps a stroke at its own opacity once; two strokes at
    /// different opacities merged into one window and shown at one alpha is a different number from
    /// either of them, and the artist would watch both change shade when the base landed.
    ///
    /// Operands: the two alphas carried out of `pictures` against the two that went in.
    func testTwoStrokesAtDifferentOpacitiesKeepTheirOwnAlphas() {
        var ink = UnlandedInk()
        ink.hold(Self.paint(id: 1, version: 1, alpha: 0.25))
        ink.hold(Self.paint(id: 2, version: 2, alpha: 1))
        XCTAssertEqual(ink.pictures.map(\.alpha), [0.25, 1],
                       "a held picture is shown at the opacity its own stroke will merge at — the "
                       + "single overlay this replaced could carry only one of the two")
    }

    /// Compare the actual sibling views/masks with sequential clear-and-draw compositing. The
    /// latter is how replacement windows commit, independent of the display plan's path booleans.
    func testReplacementWindowsCompositeAsSequentialEdits() throws {
        for second in [CGRect(x: 52, y: 8, width: 28, height: 28),
                       CGRect(x: 24, y: 14, width: 28, height: 28),
                       CGRect(x: 8, y: 4, width: 48, height: 44)] {
            let edits = [
                Self.windowPicture(id: 1, rect: CGRect(x: 4, y: 4, width: 40, height: 28),
                                   color: .green, replacing: false),
                Self.windowPicture(id: 2, rect: CGRect(x: 12, y: 8, width: 28, height: 28),
                                   color: .red, replacing: true),
                Self.windowPicture(id: 3, rect: second, color: .blue, replacing: true),
                Self.windowPicture(id: 4, rect: CGRect(x: 20, y: 16, width: 14, height: 10),
                                   color: .yellow, replacing: false)
            ]
            var ink = UnlandedInk()
            for edit in edits { ink.hold(edit) }
            for covering in [[], [CGRect(x: 22, y: 18, width: 12, height: 12)]] {
                // The expected result uses the original edits: a broken hold may discard one.
                let truth = Self.sequentialPicture(edits, covering: covering)
                let screen = Self.plannedPicture(ink.displayPlan(covering: covering))
                XCTAssertEqual(try Self.worstChannelDifference(Self.bytes(of: screen), Self.bytes(of: truth)), 0,
                               "disjoint gaps, transparent overlap, and newer live replacements stay correct: \(second), \(covering)")
            }
        }
    }

    func testMovingLiveReplacementUpdatesAndRemovesAnExistingPictureClip() throws {
        var ink = UnlandedInk()
        let rect = CGRect(x: 12, y: 8, width: 28, height: 28)
        ink.hold(Self.windowPicture(id: 1, rect: rect, color: .red, replacing: false))
        let view = ink.pictures[0].contents.makeView(level: 0)
        view.frame = rect
        for covering in [[CGRect(x: 10, y: 10, width: 14, height: 24)],
                         [CGRect(x: 26, y: 8, width: 14, height: 28)], []] {
            let visible = try XCTUnwrap(ink.displayPlan(covering: covering).pictures.first)
            visible.applyClip(to: view)
            let actual = UIGraphicsImageRenderer(size: rect.size, format: PixelOps.transparentFormat()).image {
                view.layer.render(in: $0.cgContext)
            }
            let expected = UIGraphicsImageRenderer(size: rect.size, format: PixelOps.transparentFormat()).image { ctx in
                if case .image(let image) = ink.pictures[0].contents { image.draw(at: .zero) }
                for hole in covering { ctx.cgContext.clear(hole.offsetBy(dx: -rect.minX, dy: -rect.minY)) }
            }
            XCTAssertEqual(try Self.worstChannelDifference(Self.bytes(of: actual), Self.bytes(of: expected)), 0,
                           "the same displayed view follows the live window and loses its mask when it ends")
        }
    }

    /// **An additive picture is kept whatever is below it, including a removal**, and the composite
    /// is right without any rule at all: base (punched under the removal) + the removal's own window
    /// + the ink drawn after it. That is the same order and the same operations the display list
    /// runs when the render lands.
    ///
    /// Operands: the ids and the hole after erase-then-paint. Red if `hold` dropped everything below
    /// an additive picture, or if `baseHole` read the newest picture rather than the removal.
    func testPaintingAfterAnEraseKeepsBothAndKeepsTheHole() {
        var ink = UnlandedInk()
        let window = CGRect(x: 10, y: 10, width: 40, height: 40)
        ink.hold(Self.erase(id: 1, version: 1, window: window))
        ink.hold(Self.paint(id: 2, version: 2))
        XCTAssertEqual(ink.pictures.map(\.id), [1, 2],
                       "the erase stands in for the base inside its window and the later stroke's "
                       + "ink goes over it, which is what drawing after erasing means")
        XCTAssertEqual(ink.displayPlan().baseHole?.boundingBoxOfPath, window,
                       "the removal still needs the base punched out under it — the ink drawn "
                       + "afterwards does not put the erased pixels back")
    }

    /// **Nothing held survives a canvas the pictures are not about.** Two cels' `version` counters
    /// are independent and can be equal by coincidence, so a picture kept across a layer, cel or
    /// frame change would be drawn over the new cel's base and retired by an unrelated number.
    func testNothingSurvivesTheCanvasChanging() {
        var ink = UnlandedInk()
        ink.hold(Self.paint(id: 1, version: 3))
        ink.hold(Self.paint(id: 2, version: 4))
        // **The `before` operand, and it is here because a mutation run put it here.** Neutering
        // `hold` left this test green — "empty after `removeAll`" is true of a set that was never
        // filled, so without this line the assertion below is about nothing.
        XCTAssertEqual(ink.pictures.count, 2, "Setup: there is something to lose")
        ink.removeAll()
        XCTAssertTrue(ink.isEmpty, "held ink belongs to the canvas it was drawn on")
        XCTAssertNil(ink.displayPlan().baseHole, "and so does the hole it asked for")
    }

    // MARK: - Alpha, checked with pixels

    /// **Two held pictures at two opacities composite the same as the base that will replace them —
    /// checked on the bytes, not argued.** This is the assertion the design hangs on, and CLAUDE.md
    /// names it as where an overlay design most likely breaks.
    ///
    /// The two operands are two genuinely different code paths, which is what stops this being an
    /// assertion about arithmetic:
    ///
    /// * **truth** — `VectorCanvas.render()` of a display list holding both strokes, which walks
    ///   `renderLocalContent` and merges each stroke inside its own transparency layer at its own
    ///   opacity;
    /// * **screen** — each stroke rendered *alone at full opacity* (which is what a `StrokeScratch`
    ///   window holds: dabs at full flow, with the cap applied by the display) and then drawn one
    ///   over the other at its own alpha, which is what Core Animation does to `heldInkView`'s
    ///   siblings.
    ///
    /// The strokes overlap on purpose: over disjoint marks every compositing rule agrees and the
    /// test would pass by accident.
    func testHeldPicturesAtDifferentOpacitiesCompositeAsTheBaseWill() throws {
        let faint = Self.mark(seed: 1, y: 40, opacity: 0.35)
        let solid = Self.mark(seed: 2, y: 46, opacity: 1)

        let truth = try Self.bytes(of: try Self.render([faint, solid]))
        let screen = try Self.bytes(of: Self.composite([
            (try Self.render([Self.atFullOpacity(faint)]), 0.35),
            (try Self.render([Self.atFullOpacity(solid)]), 1)
        ]))

        let worst = try Self.worstChannelDifference(truth, screen)
        print("HELD ALPHA | two layers at their own alphas vs the display list: worst channel \(worst) of 255")
        // Not zero, and the reason is one rounding: the base multiplies the stroke's opacity into
        // its transparency layer in one 8-bit composite, and the screen does it in the layer's alpha
        // instead — the same product, rounded at a different moment.
        XCTAssertLessThanOrEqual(worst, 2,
                                 "a held picture shown at its stroke's own opacity has to composite "
                                 + "as the display list will merge it, or the artist watches the ink "
                                 + "change shade the instant the render lands (worst channel \(worst))")
    }

    /// **And the single accumulating surface this design refused would not.** The obvious cheaper
    /// answer — keep stamping the next stroke into the *same* window and show it at one alpha — is
    /// refuted here rather than in prose: a surface holding both strokes can carry only one opacity,
    /// so whichever it takes is wrong for the other.
    ///
    /// Operands: the same `truth`, against both strokes accumulated into one surface shown at the
    /// newest stroke's alpha. The assertion is that they **differ**, and it is not an assertion about
    /// mathematics because the difference is the faint stroke reaching full strength — a specific,
    /// visible, wrong picture, which the bound below is chosen to name rather than to tolerate.
    func testOneAccumulatingSurfaceCannotCarryTwoOpacities() throws {
        let faint = Self.mark(seed: 1, y: 40, opacity: 0.35)
        let solid = Self.mark(seed: 2, y: 46, opacity: 1)

        let truth = try Self.bytes(of: try Self.render([faint, solid]))
        let accumulated = try Self.bytes(of: Self.composite([
            (try Self.render([Self.atFullOpacity(faint)]), 1),
            (try Self.render([Self.atFullOpacity(solid)]), 1)
        ]))

        let worst = try Self.worstChannelDifference(truth, accumulated)
        print("HELD ALPHA | one accumulating surface vs the display list: worst channel \(worst) of 255")
        XCTAssertGreaterThan(worst, 60,
                             "the faint stroke would be drawn at full strength — this is the design "
                             + "`UnlandedInk` refused, and it is refused on the pixels (worst channel "
                             + "\(worst))")
    }

    // MARK: - Fixtures

    /// A real 1×1 image rather than a placeholder: the field is what the view hands to a layer's
    /// `contents`, and a type that would accept nil there is a type a caller can hold nothing in.
    private static let pixel: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }()

    private static func paint(id: Int, version: Int, alpha: CGFloat = 1) -> UnlandedInk.Picture {
        UnlandedInk.Picture(id: id, version: version,
                            windowRect: CGRect(x: 0, y: 0, width: 64, height: 64),
                            alpha: alpha, replacesBase: false, image: pixel)
    }

    private static func erase(id: Int, version: Int, window: CGRect) -> UnlandedInk.Picture {
        UnlandedInk.Picture(id: id, version: version, windowRect: window,
                            alpha: 1, replacesBase: true, image: pixel)
    }

    /// Replacement fixtures deliberately leave half their window transparent.
    private static func windowPicture(id: Int, rect: CGRect, color: UIColor,
                                      replacing: Bool) -> UnlandedInk.Picture {
        let image = UIGraphicsImageRenderer(size: rect.size, format: PixelOps.transparentFormat()).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: replacing ? rect.width / 2 : rect.width, height: rect.height))
        }
        return .init(id: id, version: id, windowRect: rect, alpha: 1, replacesBase: replacing, image: image)
    }

    private static func sequentialPicture(_ pictures: [UnlandedInk.Picture], covering: [CGRect]) -> UIImage {
        UIGraphicsImageRenderer(size: canvasSize, format: PixelOps.transparentFormat()).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: canvasSize))
            for picture in pictures {
                if picture.replacesBase { ctx.cgContext.clear(picture.windowRect) }
                if case .image(let image) = picture.contents { image.draw(in: picture.windowRect) }
            }
            for rect in covering { ctx.cgContext.clear(rect) }
        }
    }

    private static func plannedPicture(_ plan: UnlandedInk.DisplayPlan) -> UIImage {
        let bounds = CGRect(origin: .zero, size: canvasSize)
        let root = UIView(frame: bounds)
        let base = UIView(frame: bounds)
        base.backgroundColor = .black
        if let hole = plan.baseHole {
            let path = CGMutablePath(); path.addRect(bounds); path.addPath(hole)
            let mask = CAShapeLayer(); mask.frame = bounds; mask.fillRule = .evenOdd; mask.path = path
            base.layer.mask = mask
        }
        root.addSubview(base)
        for visible in plan.pictures {
            let view = visible.picture.makeCanvasView(size: canvasSize, placement: .identity, level: 0)
            visible.applyClip(to: view)
            root.addSubview(view)
        }
        return UIGraphicsImageRenderer(size: canvasSize, format: PixelOps.transparentFormat()).image {
            root.layer.render(in: $0.cgContext)
        }
    }

    // MARK: - An Undo of a held stroke (owner, Dec 7)

    /// **The owner's Dec 7 defect: a stroke undone 0.3 s after its lift stayed on screen 1.2 s**, until the bake —
    /// its held picture was retired by nothing but a base, and a host drawing over the pair's picture has none.
    /// Operands: the picture of the stroke the Undo took out, and the held set as the canvas then shows it.
    func testAHeldStrokeIsDrawnOnlyWhileTheDocumentHoldsIt() {
        let stroke = UUID(), unknown = UUID()
        var ink = UnlandedInk()
        ink.hold(Self.heldStroke(id: 1, version: 6, ink: [stroke]))
        ink.hold(Self.heldStroke(id: 2, version: 7, ink: []))
        var document: Set<UUID> = [stroke, unknown]
        XCTAssertEqual(ink.inDocument { document.contains($0) }.pictures.map(\.id), [1, 2], "both drawn at the lift")
        document.remove(stroke)   // Undo
        XCTAssertEqual(ink.inDocument { document.contains($0) }.pictures.map(\.id), [2],
                       "the undone stroke's picture is off the screen in the Undo's own turn; a picture with no known ink stays")
        XCTAssertEqual(ink.pictures.count, 2, "and is kept, for a Redo")
        document.insert(stroke)   // Redo
        XCTAssertEqual(ink.inDocument { document.contains($0) }.pictures.map(\.id), [1, 2], "a Redo shows it again at once")
    }

    /// **A held stroke the eraser cut keeps its picture until a base lands** (BUGS, "Held stroke cut by the eraser"):
    /// every cutter gives the pieces fresh ids, so read by id alone the stroke's picture left the screen at the cut and
    /// the ink outside the eraser's window with it. Operands: the held set as the canvas shows it after each step.
    func testAHeldStrokeCutIntoPiecesStaysDrawnUntilABaseLands() {
        let stroke = UUID(), other = UUID(), left = UUID(), right = UUID(), a = UUID(), b = UUID()
        var ink = UnlandedInk()
        ink.hold(Self.heldStroke(id: 1, version: 6, ink: [stroke]))
        var document: Set<UUID> = [other, stroke]
        func step(_ departed: Set<UUID>, _ arrived: Set<UUID>) {
            ink.documentChanged(departed: departed, arrived: arrived)
            document.subtract(departed)
            document.formUnion(arrived)
        }
        func shown() -> [Int] { ink.inDocument { document.contains($0) }.pictures.map(\.id) }
        step([stroke], [left, right])
        XCTAssertEqual(shown(), [1], "the cut's pieces keep the stroke's picture")
        step([left], [a, b])
        XCTAssertEqual(shown(), [1], "and the pieces of a piece cut again")
        step([a, b], [left])
        step([left, right], [stroke])
        XCTAssertEqual(shown(), [1], "both cuts undone: the stroke itself")
        step([stroke], [])
        XCTAssertEqual(shown(), [], "an Undo of the stroke still takes its picture off in the Undo's own turn")
        step([], [stroke])
        XCTAssertEqual(shown(), [1], "and a Redo puts it back")
        step([stroke], [left, right])
        ink.retire(upTo: 7)
        XCTAssertEqual(ink.pictures.count, 0, "the pieces' own picture (a base) retires it")
        step([left], [a])
        XCTAssertTrue(ink.heirs.isEmpty, "nothing is kept for a picture no longer held")
    }

    /// **The held ink is the whole change since the pair's picture, so no new picture is made** — a stroke, its
    /// Undo and its Redo are the held ink alone; anything else needs the pair remade. Operands: the canvas's elements
    /// after each edit, against the picture's basis.
    func testHeldInkIsTheWholeChangeOnlyWhenEveryOtherElementIsThePictures() {
        struct Element: Identifiable, Equatable { let id = UUID(); var colour = 0 }
        let a = Element(), b = Element(), s = Element(), t = Element(), old = Element()
        let basis = UnlandedInk.Basis(canvas: ObjectIdentifier(Self.self), revision: 5, elements: [a, b, old])
        var ink = UnlandedInk()
        // Pictures the basis already holds (minted after they were committed, landing still to come) — an eraser's
        // window among them, which the picture shows, so it asks for no new one.
        ink.hold(UnlandedInk.Picture(id: 0, version: 4, windowRect: .zero, alpha: 1, replacesBase: true, image: UIImage()))
        ink.hold(Self.heldStroke(id: 1, version: 5, ink: [old.id]))
        ink.hold(Self.heldStroke(id: 2, version: 6, ink: [s.id]))
        XCTAssertTrue(ink.isTheWholeChange(to: [a, b, old, s], since: basis), "the stroke, held")
        XCTAssertTrue(ink.isTheWholeChange(to: [a, b, old], since: basis), "its Undo")
        XCTAssertFalse(ink.isTheWholeChange(to: [a, b], since: basis), "an Undo past the picture needs a new one")
        XCTAssertFalse(ink.isTheWholeChange(to: [b, a, old, s], since: basis), "a reorder needs a new one")
        var recoloured = a
        recoloured.colour = 1
        XCTAssertFalse(ink.isTheWholeChange(to: [recoloured, b, old], since: basis),
                       "an element changed in place, same id, needs a new one")
        XCTAssertFalse(ink.isTheWholeChange(to: [recoloured, b, old, s], since: basis),
                       "and so with held ink after it")
        XCTAssertFalse(ink.isTheWholeChange(to: [a, b, old, s, t], since: basis), "ink no picture holds needs a new one")
        ink.hold(Self.heldStroke(id: 3, version: 7, ink: [t.id]))
        XCTAssertTrue(ink.isTheWholeChange(to: [a, b, old, s, t], since: basis), "two strokes, held")
        XCTAssertTrue(ink.isTheWholeChange(to: [a, b, old, t], since: basis), "the first undone, a stroke after it held")
        ink.hold(UnlandedInk.Picture(id: 4, version: 8, windowRect: .zero, alpha: 1, replacesBase: true,
                                     image: UIImage()))
        XCTAssertFalse(ink.isTheWholeChange(to: [a, b, old, s, t], since: basis),
                       "an eraser's window is not appended ink: only a new picture shows it")
    }

    /// **A pair's key moves with the active layer's vector document; it is still the pair's picture when only that
    /// moved** — the same cel and canvas, nothing else of the layer's content and no other layer.
    func testAKeyDiffersOnlyInOneLayersVectorDocument() {
        let size = CGSize(width: 8, height: 8)
        let canvas = VectorCanvas.empty(size: size)
        let cel = Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: size), vector: canvas)
        let other = LayerContentVersion(cel: Cel(id: UUID(), startFrame: 0, frameCount: 1, raster: .empty(size: size),
                                                 vector: .empty(size: size)))
        let before = LayerContentVersion(cel: cel)
        canvas.bumpVersion()
        let after = LayerContentVersion(cel: cel)
        XCTAssertNotEqual(before, after, "premise: the edit moved the layer's content")
        func key(_ contents: [LayerContentVersion?], active: Int = 0) -> SandwichKey {
            SandwichKey(tree: [], activeLayerIndex: active, drawnByHosts: [], contents: contents, renderResolution: .full,
                        canvasBackgroundColor: .white, isCanvasBackgroundVisible: true)
        }
        XCTAssertTrue(key([after, other]).differsOnlyInVectorDocument(ofLayer: 0, from: key([before, other])))
        XCTAssertFalse(key([after, after]).differsOnlyInVectorDocument(ofLayer: 0, from: key([before, other])),
                       "another layer's content moved too")
        XCTAssertFalse(key([after, other], active: 1).differsOnlyInVectorDocument(ofLayer: 0, from: key([before, other])),
                       "the cut moved too")
        XCTAssertFalse(key([other, other]).differsOnlyInVectorDocument(ofLayer: 0, from: key([before, other])),
                       "another cel")
        let posed = LayerContentVersion(cel: cel, pose: PoseMap(CGAffineTransform(translationX: 1, y: 0)))
        XCTAssertFalse(key([posed, other]).differsOnlyInVectorDocument(ofLayer: 0, from: key([before, other])),
                       "a pose moved too")
        let derived = LayerContentVersion(cel: cel, derived: AnyHashable(1))
        XCTAssertFalse(key([derived, other]).differsOnlyInVectorDocument(ofLayer: 0, from: key([before, other])),
                       "a derived cel shows something other than its elements")
        canvas.bumpVersion()
        let rasterMoved = LayerContentVersion(cel: Cel(id: cel.id, startFrame: 0, frameCount: 1,
                                                       raster: .empty(size: size), vector: canvas))
        XCTAssertFalse(key([rasterMoved, other]).differsOnlyInVectorDocument(ofLayer: 0, from: key([before, other])),
                       "the raster tier moved too")
    }

    private static func heldStroke(id: Int, version: Int, ink: [UUID]) -> UnlandedInk.Picture {
        var picture = UnlandedInk.Picture(id: id, version: version, windowRect: CGRect(x: 0, y: 0, width: 4, height: 4),
                                          alpha: 1, replacesBase: false, image: UIImage())
        picture.ink = ink
        return picture
    }

    // MARK: - Pixel plumbing

    /// Small on purpose: these run in the fast tier and the comparison is over every pixel.
    private static let canvasSize = CGSize(width: 96, height: 72)

    /// A short arc at `y`, overlapping its sibling. Deterministic — a fixed seed, fixed samples.
    private static func mark(seed: UInt64, y: CGFloat, opacity: Double) -> VectorStroke {
        let samples = StrokeSamples((0..<6).map { step -> VectorSample in
            let t = CGFloat(step) / 5
            return VectorSample(x: 14 + t * 66, y: y + sin(t * .pi) * 10, pressure: 1)
        }, channels: .pressureOnly)
        return VectorStroke(brush: Brush(name: "Held", tip: .round, size: 10,
                                         dab: BrushDabSettings(spacing: 0.3)),
                            color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                            size: 10, opacity: opacity, samples: samples, seed: seed)
    }

    /// The same stroke with the display's half of the cap removed — what a `StrokeScratch` window
    /// holds, since the live tier stamps at full flow and `showOverlays` applies the opacity.
    private static func atFullOpacity(_ stroke: VectorStroke) -> VectorStroke {
        VectorStroke(brush: stroke.brush, color: stroke.color, size: stroke.size, opacity: 1,
                     samples: stroke.samples, composite: stroke.composite, seed: stroke.seed)
    }

    private static func render(_ strokes: [VectorStroke]) throws -> UIImage {
        let canvas = VectorCanvas(size: canvasSize)
        for stroke in strokes { canvas.addStroke(stroke) }
        return try XCTUnwrap(canvas.render())
    }

    /// Core Animation's sibling composite, on the CPU: each picture source-over at its own alpha, in
    /// order, over nothing.
    private static func composite(_ layers: [(UIImage, CGFloat)]) -> UIImage {
        UIGraphicsImageRenderer(size: canvasSize, format: PixelOps.transparentFormat()).image { _ in
            for (image, alpha) in layers { image.draw(at: .zero, blendMode: .normal, alpha: alpha) }
        }
    }

    private static func bytes(of image: UIImage) throws -> [UInt8] {
        try XCTUnwrap(CanvasFixture.rgbaBytes(XCTUnwrap(image.cgImage)))
    }

    private static func worstChannelDifference(_ a: [UInt8], _ b: [UInt8]) throws -> Int {
        XCTAssertEqual(a.count, b.count, "two pictures of the same canvas have the same bytes")
        var worst = 0
        for i in 0..<min(a.count, b.count) { worst = max(worst, abs(Int(a[i]) - Int(b[i]))) }
        return worst
    }
}
