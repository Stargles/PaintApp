import XCTest
import UIKit
import CoreGraphics

/// **TODO 40 step 3: the new engine behind the evaluator's seam** (docs/INTERPOLATION_V2.md §7 step 3).
///
/// - Per-sample opacity reaches the display list: the wipe (R1) cuts a stroke into runs of equal
///   strength, and the keys come back bit for bit at `t = 0` and `t = 1`.
/// - The in-between's identity names its keys at their content: a key edit is a different picture,
///   and the stand-in shown while the spans build is a picture of its own — on screen at preview
///   quality only; a full render (export, merge, save) is always the real frame.
/// - Generate is one cancellable job per span: a key edit supersedes the stale build (rule 4), and a
///   scrub builds nothing.
final class InbetweenSeamLogicTests: XCTestCase {

    private static let brush = TestBrushes.hardRound

    /// A sketchy horizontal line of `points` samples at `y`, from `x0` to `x0 + 200`.
    private func line(x0: CGFloat, y: CGFloat, points: Int = 101, id: UUID = UUID(),
                      color: CodableColor = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)) -> VectorStroke {
        let samples = (0..<points).map { i -> VectorSample in
            let f = CGFloat(i) / CGFloat(points - 1)
            return VectorSample(x: x0 + 200 * f, y: y + 2 * sin(f * 9), pressure: 1)
        }
        return VectorStroke(id: id, brush: Self.brush, color: color, size: 6, opacity: 1,
                            samples: StrokeSamples(samples, channels: .pressureOnly))
    }

    /// Two keys: a line and a short tick in A; the same, moved 60 pt right and 30 down, in C.
    private func keys() -> (a: [VectorElement], c: [VectorElement]) {
        let a: [VectorElement] = [.stroke(line(x0: 40, y: 100)), .stroke(line(x0: 40, y: 140, points: 41))]
        let c: [VectorElement] = [.stroke(line(x0: 100, y: 130)), .stroke(line(x0: 100, y: 170, points: 41))]
        return (a, c)
    }

    private func recipe(_ a: CelRef, _ c: CelRef, t: CGFloat = 0.5) -> InterpolationRecipe {
        InterpolationRecipe(references: [InterpolationReference(cels: [a]), InterpolationReference(cels: [c])],
                            t: t, mode: .generate)
    }

    // MARK: - Per-sample opacity reaches the display list

    /// Reversing a line in the second drawing changes which end of each segment
    /// supplies its opacity. With few samples one segment could disappear entirely
    /// or be painted twice. Check the visible length and strength across each mark.
    func testReversedAndUnequallySampledInkCoversEachSegmentOnce() throws {
        for (size, opacity) in [(CGFloat(0.8), 1.0), (12, 0.35)] {
            func mark(_ x: CGFloat, _ y: CGFloat, _ count: Int, _ reversed: Bool) -> VectorElement {
                var samples = (0..<count).map { i in
                    VectorSample(x: x + 32 * CGFloat(i) / CGFloat(count - 1), y: y, pressure: 1)
                }
                if reversed { samples.reverse() }
                var stroke = line(x0: x, y: y)
                stroke.size = size
                stroke.opacity = opacity
                stroke.samples = StrokeSamples(samples, channels: .pressureOnly)
                return .stroke(stroke)
            }
            let a = [mark(10, 100, 3, false), mark(72, 100, 7, false)]
            let c = [mark(70, 160, 2, true), mark(132, 160, 15, false)]
            let span = InbetweenSpan(keyA: a, keyC: c)
            for step in 0...100 {
                let t = CGFloat(step) / 100
                let drawn = InterpolationEvaluator.displayList(span.ink(at: t)).compactMap(\.stroke)
                // Sweep along both centre lines. One continuous application of the pen,
                // at its original opacity, with 30 px of untouched paper between them.
                for x in 0..<94 {
                    let sample = CGFloat(x) + 10.5 + t * 60
                    var alpha = 0.0
                    for stroke in drawn {
                        let points = stroke.samples.positions
                        if zip(points, points.dropFirst()).contains(where: { p, q in
                            min(p.x, q.x) <= sample && sample < max(p.x, q.x)
                        }) { alpha += (1 - alpha) * stroke.opacity }
                    }
                    let expected = (32..<62).contains(x) ? 0 : opacity
                    if abs(alpha - expected) > 0.01 {
                        XCTFail("At \(step)% on \(size) px ink, x \(x) gave \(alpha) instead of \(expected)")
                        return
                    }
                }
            }
        }
    }

    func testMatchingPensLeaveBothContoursWholeAtTheMiddle() {
        let (a, c) = keys()
        let span = InbetweenSpan(keyA: a, keyC: c)
        let strokes = InterpolationEvaluator.displayList(span.ink(at: 0.5)).compactMap(\.stroke)
        XCTAssertEqual(strokes.count, 2)
        for stroke in strokes {
            XCTAssertEqual(stroke.opacity, 1)
            XCTAssertEqual(Inbetween.arcLength(stroke.samples.positions), 200, accuracy: 2)
        }
    }

    /// At the same physical end of this moving mark, A starts with almost no pressure
    /// and C finishes with more pressure. Its tip should fill in without swapping ends.
    func testPressureFollowsTheTipWhenTheArtistReversesTheStroke() throws {
        func tapered(_ x: CGFloat, _ y: CGFloat, _ reversed: Bool) -> VectorElement {
            var s = line(x0: x, y: y)
            let points = (0...20).map { index -> VectorSample in
                let f = CGFloat(index) / 20
                let tip: CGFloat = reversed ? 0.5 : 0.1
                return VectorSample(x: x + 200 * f, y: y, pressure: tip + (1 - tip) * f, deltaTime: 0.01)
            }
            s.samples = StrokeSamples(reversed ? Array(points.reversed()) : points, channels: .captured)
            return .stroke(s)
        }
        let a = [tapered(60, 100, false)], c = [tapered(120, 160, true)]
        let span = InbetweenSpan(keyA: a, keyC: c)
        for step in 41..<60 {
            let t = CGFloat(step) / 100
            let drawn = InterpolationEvaluator.displayList(span.ink(at: t)).compactMap(\.stroke)
            guard drawn.count == 1, let samples = drawn.first?.samples, samples.count > 1 else {
                return XCTFail("Expected one uninterrupted taper at \(step)%")
            }
            let first = samples[0], last = samples[samples.count - 1]
            let (tip, base) = first.x < last.x ? (first, last) : (last, first)
            XCTAssertEqual(tip.pressure, 0.1 + 0.4 * Inbetween.smooth((t - 0.4) / 0.2), accuracy: 0.001)
            XCTAssertEqual(base.pressure, 1, accuracy: 0.001)
            XCTAssertEqual(samples.storedValues(.deltaTime).dropFirst().reduce(0, +), 0.2, accuracy: 0.001)
            XCTAssertEqual(first.x < last.x, step <= 50)
        }
    }

    /// The new stroke touches one line at its end and crosses a second
    /// before its free tip. Read the pressure and extent of the actual ink
    /// as it appears, even with the pen travelling the other way.
    func testACrossingRevealsTheSameTaperInEitherPenDirection() {
        func stroke(_ samples: [VectorSample]) -> VectorElement {
            var ink = line(x0: 0, y: 0)
            ink.samples = StrokeSamples(samples, channels: .pressureOnly)
            return .stroke(ink)
        }
        let bars = (0..<8).map { i in
            stroke([VectorSample(x: 0, y: CGFloat(i * 45), pressure: 1),
                    VectorSample(x: 200, y: CGFloat(i * 45), pressure: 1)])
        }
        let points = (0...60).map { i in
            VectorSample(x: 100, y: CGFloat(i), pressure: CGFloat(i + 1) / 64)
        }
        for order in [points, Array(points.reversed())] {
            let span = InbetweenSpan(keyA: bars, keyC: bars + [stroke(order)])
            let ink = span.ink(at: 0.46)
            let shown = InterpolationEvaluator.displayList([ink.last!]).compactMap(\.stroke)
            let samples = shown.filter { $0.opacity == 1 }.flatMap { run in
                (0..<run.samples.count).map { run.samples[$0] }
            }
            XCTAssertTrue(samples.contains { $0.y == 45 } && samples.contains { $0.y < 40 } &&
                          samples.allSatisfy { $0.y > 15 && $0.y < 55 && $0.pressure == ($0.y + 1) / 64 },
                          "The tapered line should spread from the second bar with its original pressure")
        }
    }

    /// With different pens each matched line shows C's texture on one side of a moving
    /// seam and A's on the other: the strength changes along a stroke, so the display list carries the
    /// stroke as runs, one of them at partial strength, every run with an id of its own.
    func testTheWipesPerSampleOpacityReachesTheDisplayList() throws {
        let (a, c) = keys()
        let wider = c.map { element -> VectorElement in
            var stroke = element.stroke!
            stroke.size *= 2
            return .stroke(stroke)
        }
        let span = InbetweenSpan(keyA: a, keyC: wider)
        let ink = span.ink(at: 0.5)
        XCTAssertEqual(ink.count, a.count + c.count, "key A's elements then key C's, one entry each")
        let partial = ink.filter { $0.opacity.count > 1 && $0.opacity.contains { $0 > 0.01 && $0 < 0.99 } }
        XCTAssertFalse(partial.isEmpty, "mid-wipe, some stroke's strength changes along it")

        let list = InterpolationEvaluator.displayList(ink)
        let strokes = list.compactMap(\.stroke)
        XCTAssertGreaterThan(strokes.count, 2, "a stroke whose strength changes along it is cut into runs")
        XCTAssertTrue(strokes.contains { $0.opacity > 0.01 && $0.opacity < 0.99 },
                      "a run inside the seam carries its partial strength as its opacity")
        XCTAssertEqual(Set(list.map(\.id)).count, list.count, "no id twice in one display list")
        // Every run is a piece of a key stroke at the placed positions: nothing outside the two keys' span.
        for stroke in strokes { XCTAssertGreaterThanOrEqual(stroke.samples.count, 2, "a run is joined to its neighbour") }
    }

    /// At the keys the frame is the key's own elements, bit for bit — no solve that lands near them.
    func testTheKeysComeBackExactlyAtZeroAndOne() throws {
        let (a, c) = keys()
        let refA = CelRef(layerID: UUID(), celID: UUID()), refC = CelRef(layerID: UUID(), celID: UUID())
        let content: InterpolationEvaluator.ContentProvider = { $0 == refA ? a : ($0 == refC ? c : []) }
        let atA = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe(refA, refC), at: 0, content: content))
        XCTAssertEqual(atA.displayList, a)
        let atC = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe(refA, refC), at: 1, content: content))
        XCTAssertEqual(atC.displayList, c)
        // And in between, the line has moved: A's stroke is not where key A drew it.
        let mid = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe(refA, refC), at: 0.3, content: content))
        let shownA = try XCTUnwrap(mid.ink.first?.element.stroke)
        XCTAssertGreaterThan(abs(shownA.samples.positions[50].x - a[0].stroke!.samples.positions[50].x), 5,
                             "at 30 % the line is on its way")
    }

    /// A tap leaves a stroke of one sample — a dot with no length to walk. It rides the nearest matched
    /// line beside the rest of the drawing, and keys of nothing but dots build and evaluate (they used
    /// to index an empty footprint: a crash on Generate).
    func testADotOfOneSampleIsCarried() throws {
        func dot(_ x: CGFloat, _ y: CGFloat) -> VectorElement {
            .stroke(VectorStroke(id: UUID(), brush: Self.brush, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                 size: 6, opacity: 1,
                                 samples: StrokeSamples([VectorSample(x: x, y: y, pressure: 1)], channels: .pressureOnly)))
        }
        let (a, c) = keys()
        let span = InbetweenSpan(keyA: a + [dot(150, 120)], keyC: c + [dot(210, 150)])
        let ink = span.ink(at: 0.3)
        XCTAssertEqual(ink.count, a.count + c.count + 2)
        let moved = try XCTUnwrap(ink[a.count].element.stroke?.samples.positions.first)
        XCTAssertGreaterThan(moved.x, 150 + 5, "the dot travels with the line beside it")

        let dots = InbetweenSpan(keyA: [dot(100, 100)], keyC: [dot(140, 100)])
        XCTAssertEqual(dots.ink(at: 0.5).count, 2, "keys of nothing but dots evaluate")
    }

    /// Fills are not carried yet (step 5): one drawn identically in both keys — the same value, a new id,
    /// as a fill redrawn in place always is — holds at full strength; one that changed cross-fades over
    /// the wipe, A's and C's strengths adding to one, so a fill never blinks out mid-span.
    func testAFillHoldsOrCrossFadesAndNeverBlinksOut() throws {
        let blue = CodableColor(red: 0, green: 0, blue: 1, alpha: 1), red = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        func fill(_ rect: CGRect, _ colour: CodableColor) -> VectorElement {
            .fill(VectorFillElement(path: CGPath(rect: rect, transform: nil), color: colour))
        }
        let (a, c) = keys()
        let same = CGRect(x: 10, y: 10, width: 20, height: 20)
        let span = InbetweenSpan(keyA: a + [fill(same, blue), fill(CGRect(x: 60, y: 10, width: 20, height: 20), red)],
                                 keyC: c + [fill(same, blue), fill(CGRect(x: 90, y: 10, width: 20, height: 20), red)])
        for t in stride(from: CGFloat(0.05), through: 0.95, by: 0.05) {
            let ink = span.ink(at: t)
            let heldA = ink[a.count].opacity[0], heldC = ink[a.count + 2 + c.count].opacity[0]
            XCTAssertEqual(heldA, 1, "t \(t): the unchanged fill shows from key A whole")
            XCTAssertEqual(heldC, 0, "t \(t): …and key C's copy never, so it is not drawn twice")
            let movedA = ink[a.count + 1].opacity[0], movedC = ink[a.count + 2 + c.count + 1].opacity[0]
            XCTAssertEqual(movedA + movedC, 1, accuracy: 1e-9, "t \(t): the changed fill is always wholly shown")
        }
    }

    // MARK: - One drawing order through the whole span

    /// The in-between's picture at `t`, drawn by the app's own path, and the evaluation it came from.
    private func picture(_ a: [VectorElement], _ c: [VectorElement], at t: CGFloat,
                         span: InbetweenSpan) throws -> (evaluation: InterpolationEvaluator.Evaluation, bytes: [UInt8]) {
        let refA = CelRef(layerID: UUID(), celID: UUID()), refC = CelRef(layerID: UUID(), celID: UUID())
        let evaluation = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe(refA, refC, t: t), at: t,
            content: { $0 == refA ? a : ($0 == refC ? c : []) }, spans: [span]))
        let image = try XCTUnwrap(InterpolationEvaluator.composite(evaluation, size: Self.paper))
        return (evaluation, try XCTUnwrap(image.cgImage.flatMap(CanvasFixture.rgbaBytes)))
    }

    private static let paper = CGSize(width: 320, height: 240)

    /// The premultiplied red and the alpha at `p`: the strongest alpha in the 3 × 3 pixels around it,
    /// and the red of that pixel.
    private func pixel(_ bytes: [UInt8], _ p: CGPoint) -> (red: Int, alpha: Int) {
        var best = (red: 0, alpha: -1)
        for dy in -1...1 {
            for dx in -1...1 {
                let x = Int(p.x.rounded()) + dx, y = Int(p.y.rounded()) + dy
                let i = (y * Int(Self.paper.width) + x) * 4
                if Int(bytes[i + 3]) > best.alpha { best = (Int(bytes[i]), Int(bytes[i + 3])) }
            }
        }
        return best
    }

    /// Where two placed strokes come closest: the crossing of a line and the eraser across it.
    private func crossing(_ first: VectorElement, _ second: VectorElement) throws -> CGPoint {
        let p = try XCTUnwrap(first.stroke).samples.positions, q = try XCTUnwrap(second.stroke).samples.positions
        var best = (d: CGFloat.infinity, at: CGPoint.zero)
        for a in p { for b in q where Inbetween.dist(a, b) < best.d { best = (Inbetween.dist(a, b), (a + b) * 0.5) } }
        return best.at
    }

    private func pen(_ points: [CGPoint], size: CGFloat = 6, composite: StrokeComposite = .paint) -> VectorElement {
        .stroke(VectorStroke(brush: Self.brush, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: size,
                             opacity: 1, samples: StrokeSamples(points.map { VectorSample(point: $0) }, channels: .pressureOnly),
                             composite: composite))
    }

    private func straight(_ from: CGPoint, _ to: CGPoint, _ count: Int = 81) -> [CGPoint] {
        (0..<count).map { from + (to - from) * (CGFloat($0) / CGFloat(count - 1)) }
    }

    /// Both key drawings hold one plain line and a wide eraser stroke that nicks it near the line's end
    /// and near one end of the eraser, without cutting it in two (a soft or partial pass). The whole
    /// drawing moves. Wherever the eraser is drawn in a key, the nick stays open on every frame: the
    /// line keeps one place under both drawings' eraser through the handover, in either direction,
    /// whichever end of the eraser touches it and whichever way the eraser was drawn.
    func testAnEraserKeepsItsNickOpenThroughTheHandover() throws {
        for (top, downward) in [(CGFloat(20), true), (20, false), (90, true), (90, false)] {
            var nick = straight(CGPoint(x: 210, y: top), CGPoint(x: 210, y: top + 90))
            if !downward { nick.reverse() }
            let a = [pen(straight(CGPoint(x: 20, y: 100), CGPoint(x: 220, y: 100))), pen(nick, size: 16, composite: .erase)]
            let c = [pen(straight(CGPoint(x: 80, y: 130), CGPoint(x: 280, y: 130))),
                     pen(nick.map { $0 + CGPoint(x: 60, y: 30) }, size: 16, composite: .erase)]
            for (first, last) in [(a, c), (c, a)] {
                let span = InbetweenSpan(keyA: first, keyC: last)
                for step in 0...100 {
                    let t = CGFloat(step) / 100
                    let (evaluation, bytes) = try picture(first, last, at: t, span: span)
                    let ink = evaluation.ink, k = step == 100 ? first.count : 0
                    let at = try crossing(ink[k].element, ink[k + 1].element)
                    let line = ink[k].element.stroke!.samples.positions[20]
                    XCTAssertGreaterThan(pixel(bytes, line).alpha, 200, "the line is drawn at \(step)%")
                    let left = pixel(bytes, at).alpha
                    if left > 80 {
                        return XCTFail("\(downward ? "down" : "up")ward eraser from y \(top), \(first == a ? "forward" : "backward"): "
                                       + "the nick is filled in at \(step)% (alpha \(left))")
                    }
                }
            }
        }
    }

    /// An eraser stroke left untouched while the line under it moved is held: one stroke in both keys.
    /// It erases the moved line on every frame, not only at the second key drawing.
    func testAnUnchangedEraserStillErasesTheLineThatMoved() throws {
        let eraser = pen(straight(CGPoint(x: 140, y: 40), CGPoint(x: 140, y: 160)), size: 16, composite: .erase)
        let a = [pen(straight(CGPoint(x: 40, y: 100), CGPoint(x: 240, y: 100))), eraser]
        let c = [pen(straight(CGPoint(x: 40, y: 104), CGPoint(x: 240, y: 104))), eraser]
        for (first, last) in [(a, c), (c, a)] {
            let span = InbetweenSpan(keyA: first, keyC: last)
            for step in 0...100 {
                let t = CGFloat(step) / 100
                let (evaluation, bytes) = try picture(first, last, at: t, span: span)
                let ink = evaluation.ink, k = step == 100 ? first.count : 0
                let y = ink[k].element.stroke!.samples.positions[50].y
                XCTAssertGreaterThan(pixel(bytes, CGPoint(x: 60, y: y)).alpha, 200, "the line is drawn at \(step)%")
                let left = pixel(bytes, CGPoint(x: 140, y: y)).alpha
                if left > 80 {
                    return XCTFail("\(first == a ? "forward" : "backward"): the erased gap is filled in at \(step)% (alpha \(left))")
                }
            }
        }
    }

    /// One cel holds colour with an outline over it; the colour changed between the keys and the
    /// outline moved. The outline stays on top of both drawings' colour through the whole span.
    /// With the outline under the colour instead, the colour covers it on every frame alike: the
    /// pixel on the outline changes smoothly, with no jump at the middle.
    func testAnOutlineKeepsItsPlaceAgainstColourThroughTheHandover() throws {
        let red = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        func fill(_ rect: CGRect) -> VectorElement { .fill(VectorFillElement(path: CGPath(rect: rect, transform: nil), color: red)) }
        let fillA = fill(CGRect(x: 20, y: 60, width: 240, height: 80)), fillC = fill(CGRect(x: 14, y: 54, width: 252, height: 92))
        let lineA = pen(straight(CGPoint(x: 40, y: 100), CGPoint(x: 240, y: 100)))
        let lineC = pen(straight(CGPoint(x: 40, y: 104), CGPoint(x: 240, y: 104)))
        for over in [true, false] {
            let a = over ? [fillA, lineA] : [lineA, fillA], c = over ? [fillC, lineC] : [lineC, fillC]
            for (first, last) in [(a, c), (c, a)] {
                let span = InbetweenSpan(keyA: first, keyC: last)
                let lineIndex = over ? 1 : 0
                var previous: Int?
                for step in 0...100 {
                    let t = CGFloat(step) / 100
                    let (evaluation, bytes) = try picture(first, last, at: t, span: span)
                    let k = step == 100 ? first.count + lineIndex : lineIndex
                    let y = evaluation.ink[k].element.stroke!.samples.positions[40].y
                    let (r, alpha) = pixel(bytes, CGPoint(x: 140, y: y))
                    XCTAssertGreaterThan(alpha, 200, "the outline's pixel is covered at \(step)%")
                    let direction = first == a ? "forward" : "backward"
                    if over, r > 60 {
                        return XCTFail("\(direction): the colour covers the outline at \(step)% (red \(r))")
                    }
                    if !over, let previous, abs(r - previous) > 25 {
                        return XCTFail("\(direction): the covered outline jumps from red \(previous) to \(r) at \(step)%")
                    }
                    previous = r
                }
            }
        }
    }

    // MARK: - The app: identity, the stand-in, Generate as a job

    private func manager() -> (CanvasManager, cels: [Cel], layer: Int) {
        let manager = CanvasFixture.manager(layerCount: 1)
        // Big enough to hold the keys (`keys()` draws out to x 300, y 175), so a render is of the drawing.
        manager.canvasSize = CGSize(width: 320, height: 240)
        manager.addVectorLayer()
        let size = CGSize(width: 320, height: 240)
        let cels = (0..<3).map { i in
            Cel(id: UUID(), startFrame: i * 4, frameCount: 4, raster: .empty(size: size), vector: .empty(size: size))
        }
        manager.layers[1].cels = cels
        let (a, c) = keys()
        for element in a { cels[0].vector?.addStroke(element.stroke!) }
        for element in c { cels[2].vector?.addStroke(element.stroke!) }
        manager.enterInterpolateMode()
        manager.toggleInterpolationReference(celID: cels[0].id, inLayer: manager.layers[1].id)
        manager.toggleInterpolationReference(celID: cels[2].id, inLayer: manager.layers[1].id)
        return (manager, cels, 1)
    }

    private func settle(_ manager: CanvasManager) {
        XCTAssertTrue(manager.settleInbetweens(), "the spans and commits landed")
    }

    private func derived(_ manager: CanvasManager, _ cel: Int = 1, t: CGFloat? = nil) throws -> DerivedCelContent {
        let cel = manager.layers[1].cels[cel]
        return try XCTUnwrap(manager.derivedCelContent(for: cel, atFrame: cel.startFrame, overridingT: t))
    }

    /// Generate writes the recipe at once and builds off the main thread: until the span lands the
    /// in-between is a stand-in (the nearer key, faded) under an identity of its own; then the frame.
    /// A key edit is a different span and a different picture, and the stand-in shows again until the
    /// new span lands.
    func testAKeyEditChangesTheIdentityAndTheStandInIsAPictureOfItsOwn() throws {
        let (manager, cels, layer) = manager()
        XCTAssertNil(manager.interpolate(mode: .generate, layerIndex: layer, celIndex: 1))
        XCTAssertNotNil(manager.layers[layer].cels[1].interpolation, "the recipe is written at once")
        let standIn = try derived(manager)
        XCTAssertTrue(standIn.isProvisional, "the span is still building: the stand-in shows")
        settle(manager)
        let frame = try derived(manager)
        XCTAssertFalse(frame.isProvisional)
        XCTAssertNotEqual(frame.identity, standIn.identity, "the stand-in and the frame never share a cache entry")
        let picture = try XCTUnwrap(frame.render(.full))
        XCTAssertNotNil(PixelOps.opaqueContentBounds(picture), "the frame draws the drawing")
        // A full render never keeps a stand-in (export, a merge, a save's thumbnail): it is the frame.
        XCTAssertEqual(standIn.render(.full)?.pngData(), frame.render(.full)?.pngData(),
                       "the stand-in, asked at full quality, draws the real frame")
        XCTAssertNotEqual(standIn.render(.preview)?.pngData(), frame.render(.preview)?.pngData(),
                          "at preview quality it is the stand-in")

        cels[0].vector?.addStroke(line(x0: 60, y: 220))
        let edited = try derived(manager)
        XCTAssertTrue(edited.isProvisional, "a key edit needs a new span; the stale one is not shown")
        settle(manager)
        let rebuilt = try derived(manager)
        XCTAssertFalse(rebuilt.isProvisional)
        XCTAssertNotEqual(rebuilt.identity, frame.identity, "a key edit is a different picture")
    }

    /// Scrubbing evaluates the span it has: ten slider positions build nothing (no matching per tick),
    /// and each position is a picture of its own.
    func testAScrubBuildsNothing() throws {
        let (manager, _, layer) = manager()
        manager.interpolate(mode: .generate, layerIndex: layer, celIndex: 1)
        settle(manager)
        let built = manager.inbetweens.built
        var identities = Set<AnyHashable>()
        for step in 0...10 {
            let content = try derived(manager, t: CGFloat(step) / 10)
            XCTAssertFalse(content.isProvisional)
            identities.insert(content.identity)
        }
        XCTAssertEqual(manager.inbetweens.built, built, "a scrub tick never starts a Generate")
        XCTAssertEqual(identities.count, 11, "each slider position is its own picture")
    }

    /// Commit is an answer off the main thread and lands as the frame drawn: at `t = 0`, key A exactly.
    func testCommitLandsTheFrameOffTheMainThread() throws {
        let (manager, cels, layer) = manager()
        manager.interpolate(mode: .generate, layerIndex: layer, celIndex: 1)
        manager.setInterpolationT(0, forCel: cels[1].id, inLayer: manager.layers[layer].id)
        settle(manager)
        XCTAssertNil(manager.commitInterpolation(layerIndex: layer, celIndex: 1))
        settle(manager)
        XCTAssertNil(manager.layers[layer].cels[1].interpolation, "the recipe goes with the commit")
        XCTAssertEqual(manager.layers[layer].cels[1].vector?.elements, cels[0].vector?.elements,
                       "committed at t = 0: key A's elements, bit for bit")
    }

    // MARK: - Latest wins (SCHEDULER.md rule 4)

    /// Two builds asked for the same two cels at different content: the first is cancelled before it
    /// builds anything, and only the second lands.
    func testAStaleGenerateIsCancelled() {
        let executor = VirtualExecutor()
        let scheduler = Scheduler(executor: executor, machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4))
        let cache = InbetweenCache(scheduler: scheduler)
        let (a, c) = keys()
        let slot = InbetweenCache.Slot(a: [CelRef(layerID: UUID(), celID: UUID())], c: [CelRef(layerID: UUID(), celID: UUID())])
        let stale = InbetweenCache.Key(slot: slot, versions: [.init(owner: nil, version: 1)])
        let fresh = InbetweenCache.Key(slot: slot, versions: [.init(owner: nil, version: 2)])
        XCTAssertNil(cache.span(for: stale, keyA: a, keyC: c, jobClass: .answer))
        XCTAssertNil(cache.span(for: fresh, keyA: a, keyC: c + [.stroke(line(x0: 0, y: 300))], jobClass: .answer))
        while !executor.workers.isEmpty { executor.runWorker() }
        executor.drainMain()
        XCTAssertGreaterThanOrEqual(scheduler.stats.cancelled, 1, "the stale build was cancelled")
        XCTAssertEqual(cache.landed, 1, "only the fresh build landed")
        XCTAssertNotNil(cache.span(for: fresh, keyA: a, keyC: c), "the fresh span is ready")
        XCTAssertNil(cache.span(for: stale, keyA: a, keyC: c), "the stale content has no span")
    }
}
