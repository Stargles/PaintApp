import XCTest

/// Pure-logic tests for the brush engine's math — BRUSH.md §6's pressure rows and
/// `StrokeStabilizer`'s smoothing — run as plain `XCTestCase` methods (no `XCUIApplication`, no
/// simulator gestures) so they exercise exactly the same code the app draws with, without needing a
/// real touch/pencil.
///
/// Living in `PaintSoftwareUITests` rather than a dedicated unit-test target, per this repo's
/// engine-rewrite instructions (adding a new unit-test target means `.pbxproj` target/scheme
/// surgery this effort intentionally avoids). A `bundle.ui-testing` product doesn't link against
/// the app binary the way a real unit-test target's `BUNDLE_LOADER`/`TEST_HOST` does (confirmed by
/// trying `@testable import PaintSoftware` here first: it type-checked fine but failed to *link*,
/// "symbol(s) not found for architecture arm64" — the declarations are visible via the app's
/// `.swiftmodule`, but the executable code lives only inside PaintSoftware.app's own Mach-O binary,
/// which nothing else links against). `Engine/Brush.swift` and `Engine/StrokeStabilizer.swift` are
/// therefore compiled a second time directly into *this* target too (see the project file's "Engine
/// sources shared with PaintSoftwareUITests" group and this target's Sources build phase) — both
/// files are pure Foundation/CoreGraphics with no UIKit or other app dependency, so that's a
/// harmless, ordinary multi-target-membership source file, not a fork of the logic. Their types
/// (`Brush`, `BrushModulations`, `StrokeStabilizer`) are consequently local to this module already —
/// no import needed (and no `@testable import PaintSoftware` either, which would make every one of
/// those names ambiguous between the two copies).
final class BrushEngineLogicTests: XCTestCase {

    // MARK: - BRUSH.md §6 — the pressure rows that replaced `BrushDynamics`

    /// The two rows every shipped preset carries, as a brush. `size`'s base is `1 - amount` and
    /// `flow`'s is too, which is the pairing that makes a full press reach full width — see
    /// `BrushLibrary` and `StrokeSettingsPanel.pressureAmountBinding`.
    ///
    /// **The second row drives `flow` since §12 stage 8.** BRUSH.md §2.11 makes opacity the stroke's
    /// cap rather than a dab's multiplier, and the row that used to be spelled `opacity ← pressure`
    /// was always the arithmetic of *what one stamp lays down*. The parameter keeps the name the
    /// tests below read it by; the output it drives is flow.
    private func pressureBrush(size: Double, atZero: Double, opacity: Double) -> Brush {
        Brush(name: "fixture", tip: .round, size: 10,
              dab: BrushDabSettings(size: 1 - size, flow: 1 - opacity),
              modulations: BrushModulations([
                .sizeFromPressure(amount: size, atZero: atZero),
                .flowFromPressure(amount: opacity)
              ]))
    }

    private func sizeFraction(_ brush: Brush, _ pressure: CGFloat) -> Double {
        brush.dabValues(atPressure: pressure).size
    }

    private func opacityFraction(_ brush: Brush, _ pressure: CGFloat) -> Double {
        brush.dabValues(atPressure: pressure).flow
    }

    func testSizeFractionIsFixedWhenSizePressureIsZero() {
        let brush = pressureBrush(size: 0, atZero: 0.2, opacity: 0)
        // A `size ← pressure` row at amount 0 means pressure has no effect at all: the fraction is
        // the base, 1, regardless of how light or hard the touch is.
        XCTAssertEqual(sizeFraction(brush, 0), 1, accuracy: 0.0001)
        XCTAssertEqual(sizeFraction(brush, 0.5), 1, accuracy: 0.0001)
        XCTAssertEqual(sizeFraction(brush, 1), 1, accuracy: 0.0001)
    }

    func testSizeFractionSpansTheRampFloorToOneWhenTheRowIsFullAmount() {
        let brush = pressureBrush(size: 1, atZero: 0.3, opacity: 0)
        // Amount 1: at zero pressure the stamp shrinks to exactly the ramp's floor, and grows
        // linearly to the full 1.0 at maximum pressure.
        XCTAssertEqual(sizeFraction(brush, 0), 0.3, accuracy: 0.0001)
        XCTAssertEqual(sizeFraction(brush, 1), 1.0, accuracy: 0.0001)
        XCTAssertEqual(sizeFraction(brush, 0.5), 0.65, accuracy: 0.0001)
    }

    func testSizeFractionIncreasesMonotonicallyWithPressure() {
        let brush = pressureBrush(size: 0.7, atZero: 0.25, opacity: 0)
        var previous = sizeFraction(brush, 0)
        for step in stride(from: 0.1, through: 1.0, by: 0.1) {
            let value = sizeFraction(brush, CGFloat(step))
            XCTAssertGreaterThanOrEqual(value, previous, "the size row should never decrease as pressure increases")
            previous = value
        }
    }

    func testSizeFractionClampsOutOfRangePressure() {
        let brush = TestBrushes.softRound
        XCTAssertEqual(sizeFraction(brush, -5), sizeFraction(brush, 0), accuracy: 0.0001)
        XCTAssertEqual(sizeFraction(brush, 5), sizeFraction(brush, 1), accuracy: 0.0001)
    }

    func testOpacityFractionIsFixedWhenOpacityPressureIsZero() {
        let brush = pressureBrush(size: 0, atZero: 1, opacity: 0)
        XCTAssertEqual(opacityFraction(brush, 0), 1, accuracy: 0.0001)
        XCTAssertEqual(opacityFraction(brush, 1), 1, accuracy: 0.0001)
    }

    func testOpacityFractionTracksPressureDirectlyWhenOpacityPressureIsMax() {
        let brush = pressureBrush(size: 0, atZero: 1, opacity: 1)
        XCTAssertEqual(opacityFraction(brush, 0), 0, accuracy: 0.0001)
        XCTAssertEqual(opacityFraction(brush, 0.4), 0.4, accuracy: 0.0001)
        XCTAssertEqual(opacityFraction(brush, 1), 1, accuracy: 0.0001)
    }

    // MARK: - StrokeStabilizer

    func testStabilizerWithZeroStabilizationTracksInputExactly() {
        var stabilizer = StrokeStabilizer(stabilization: 0)
        stabilizer.reset(to: CGPoint(x: 0, y: 0))
        let output = stabilizer.update(rawPoint: CGPoint(x: 100, y: 50))
        XCTAssertEqual(output.x, 100, accuracy: 0.0001, "Zero stabilization should snap straight to the raw point")
        XCTAssertEqual(output.y, 50, accuracy: 0.0001)
    }

    func testStabilizerResetSnapsExactlyToTouchDownPoint() {
        var stabilizer = StrokeStabilizer(stabilization: 0.9)
        stabilizer.reset(to: CGPoint(x: 200, y: 300))
        XCTAssertEqual(stabilizer.current?.x, 200)
        XCTAssertEqual(stabilizer.current?.y, 300)
    }

    /// Feeds the same jittery synthetic zigzag through two stabilizers — one with no smoothing, one
    /// heavily smoothed — and asserts the smoothed output has strictly lower variance around the
    /// straight-line trend than the raw input does, i.e. it actually damps the jitter out rather
    /// than just being "different."
    func testHigherStabilizationSmoothsJitterMoreThanRawInput() {
        // A straight-line trend plus a sharp zigzag jitter riding on top of it.
        var rawXs: [CGFloat] = []
        for i in 0..<40 {
            let trend: CGFloat = CGFloat(i) * 5
            let jitter: CGFloat = (i % 2 == 0) ? 8 : -8
            rawXs.append(trend + jitter)
        }

        var unsmoothed = StrokeStabilizer(stabilization: 0)
        var smoothed = StrokeStabilizer(stabilization: 0.85)
        unsmoothed.reset(to: CGPoint(x: rawXs[0], y: 0))
        smoothed.reset(to: CGPoint(x: rawXs[0], y: 0))

        var unsmoothedOutputs: [CGFloat] = []
        var smoothedOutputs: [CGFloat] = []
        for x in rawXs {
            unsmoothedOutputs.append(unsmoothed.update(rawPoint: CGPoint(x: x, y: 0)).x)
            smoothedOutputs.append(smoothed.update(rawPoint: CGPoint(x: x, y: 0)).x)
        }

        func jitterEnergy(_ values: [CGFloat]) -> CGFloat {
            // Sum of squared second differences: large for a sharp zigzag, near zero for a smooth
            // (even if still sloped) line.
            guard values.count > 2 else { return 0 }
            var total: CGFloat = 0
            for i in 1..<(values.count - 1) {
                let secondDiff = values[i + 1] - 2 * values[i] + values[i - 1]
                total += secondDiff * secondDiff
            }
            return total
        }

        let rawJitter = jitterEnergy(unsmoothedOutputs)
        let smoothedJitter = jitterEnergy(smoothedOutputs)
        XCTAssertLessThan(smoothedJitter, rawJitter, "A heavily-stabilized stroke should have far less zigzag jitter than an unsmoothed one")
    }

    /// With higher stabilization, the trailing point should lag further behind the raw input at any
    /// given step along a steady linear motion — the "trails further behind" behavior the stabilizer
    /// is meant to produce.
    func testHigherStabilizationTrailsFurtherBehindRawInput() {
        var lowStabilization = StrokeStabilizer(stabilization: 0.2)
        var highStabilization = StrokeStabilizer(stabilization: 0.8)
        lowStabilization.reset(to: .zero)
        highStabilization.reset(to: .zero)

        var lowLag: CGFloat = 0
        var highLag: CGFloat = 0
        for i in 1...20 {
            let raw = CGPoint(x: CGFloat(i) * 10, y: 0)
            let lowOutput = lowStabilization.update(rawPoint: raw)
            let highOutput = highStabilization.update(rawPoint: raw)
            lowLag = raw.x - lowOutput.x
            highLag = raw.x - highOutput.x
        }
        XCTAssertGreaterThan(highLag, lowLag, "Higher stabilization should trail further behind the raw touch than lower stabilization")
    }

    func testStabilizerEventuallyCatchesUpToAHeldStillPoint() {
        var stabilizer = StrokeStabilizer(stabilization: 0.95)
        stabilizer.reset(to: CGPoint(x: 0, y: 0))
        let target = CGPoint(x: 500, y: 500)
        var last = CGPoint(x: 0, y: 0)
        for _ in 0..<400 {
            last = stabilizer.update(rawPoint: target)
        }
        XCTAssertEqual(last.x, target.x, accuracy: 0.5, "Even maximal stabilization should converge to a held-still point given enough updates, not stall short of it forever")
        XCTAssertEqual(last.y, target.y, accuracy: 0.5)
    }

    // MARK: - stampCircle's alpha profile

    /// `stampCircle` caches its radial gradient across dabs, which it can only do because the
    /// per-dab alpha is *not* baked into the gradient's colour stops — it is applied separately with
    /// `CGContext.setAlpha`. These tests pin the resulting alpha profile so that substitution can't
    /// silently drift: if someone re-bakes alpha into the stops, or the two techniques turn out not
    /// to compose the way `RasterLayerTexture.dabGradients` documents, the rendered dab changes and
    /// these fail. The tiny-round regressions below cover integrated pixel energy and geometry at
    /// the other end of the raster's footprint range.

    /// Reads a texture's pixels back as straight (un-premultiplied) RGBA bytes.
    private func rgbaPixels(of texture: RasterLayerTexture) -> (bytes: [UInt8], width: Int, height: Int)? {
        let cg: CGImage
        do {
            guard let image = try texture.renderToUIImage().get().cgImage else { return nil }
            cg = image
        } catch {
            XCTFail("Could not render raster test pixels: \(error)")
            return nil
        }
        let width = cg.width, height = cg.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? (bytes, width, height) : nil
    }

    private func alpha(_ pixels: (bytes: [UInt8], width: Int, height: Int), x: Int, y: Int) -> CGFloat {
        CGFloat(pixels.bytes[(y * pixels.width + x) * 4 + 3]) / 255
    }

    /// A fully hard dab (hardness 1 puts the transparent stop at the very edge) stamped at alpha
    /// `a` must land alpha `a` at its centre — i.e. the requested per-dab opacity survives the
    /// gradient-plus-`setAlpha` composition exactly, not scaled or squared by it.
    func testStampCircleCentreAlphaMatchesRequestedAlpha() {
        for requested in [CGFloat(0.25), 0.5, 0.75, 1.0] {
            let texture = RasterLayerTexture(size: CGSize(width: 64, height: 64))
            texture.stampCircle(at: CGPoint(x: 32, y: 32), radius: 12, color: .black,
                                alpha: requested, hardness: 1)
            guard let pixels = rgbaPixels(of: texture) else {
                return XCTFail("Could not read back the stamped texture")
            }
            // 1/255 for the 8-bit quantisation of the destination bitmap, plus a little slack for
            // CG's gradient sampling right at the centre point.
            XCTAssertEqual(alpha(pixels, x: 32, y: 32), requested, accuracy: 0.02,
                           "A hardness-1 dab requested at alpha \(requested) should render that alpha at its centre")
        }
    }

    /// The falloff shape: hardness sets where the opaque core ends, and alpha decays to nothing by
    /// the dab's outer radius. Checked at hardness 0.5, where the core stop sits halfway out — the
    /// midpoint stays at full requested alpha and the rim is clear.
    func testStampCircleFalloffHoldsCoreThenFadesToTransparent() {
        let texture = RasterLayerTexture(size: CGSize(width: 64, height: 64))
        let requested: CGFloat = 0.8
        texture.stampCircle(at: CGPoint(x: 32, y: 32), radius: 20, color: .black,
                            alpha: requested, hardness: 0.5)
        guard let pixels = rgbaPixels(of: texture) else {
            return XCTFail("Could not read back the stamped texture")
        }

        XCTAssertEqual(alpha(pixels, x: 32, y: 32), requested, accuracy: 0.02,
                       "The core of the dab carries the full requested alpha")
        // Just inside the core boundary (hardness 0.5 of radius 20 = 10px out) is still full alpha.
        XCTAssertEqual(alpha(pixels, x: 41, y: 32), requested, accuracy: 0.03,
                       "Alpha should not start falling off until past the hardness-defined core")
        // Halfway through the falloff band (15px out of 20) is about half the requested alpha.
        XCTAssertEqual(alpha(pixels, x: 47, y: 32), requested * 0.5, accuracy: 0.08,
                       "Alpha should fall off linearly through the band between the core and the rim")
        // `options: []` means nothing is painted past endRadius at all.
        XCTAssertEqual(alpha(pixels, x: 54, y: 32), 0, accuracy: 0.01,
                       "Nothing should be painted beyond the dab's radius")
    }

    /// Erasing composites the same alpha profile through `.destinationOut`, so a half-alpha eraser
    /// dab removes half of what was there. This is the case where `setAlpha` had to be verified
    /// separately: it multiplies *source* alpha, which is what `.destinationOut` reads.
    func testStampCircleErasesInProportionToRequestedAlpha() {
        let texture = RasterLayerTexture(size: CGSize(width: 64, height: 64))
        texture.stampCircle(at: CGPoint(x: 32, y: 32), radius: 20, color: .black, alpha: 1, hardness: 1)
        texture.stampCircle(at: CGPoint(x: 32, y: 32), radius: 12, color: .black, alpha: 0.5,
                            hardness: 1, blendMode: .destinationOut)
        guard let pixels = rgbaPixels(of: texture) else {
            return XCTFail("Could not read back the stamped texture")
        }
        XCTAssertEqual(alpha(pixels, x: 32, y: 32), 0.5, accuracy: 0.02,
                       "A 0.5-alpha eraser dab over opaque ink should leave half of it behind")
    }

    // MARK: - Vector render isolation

    /// `VectorCanvas.renderLocalContent` stamps strokes straight into its `UIGraphicsImageRenderer`
    /// context now, instead of into a throwaway `RasterLayerTexture` that was then composited in. The
    /// scratch texture *isolated* the strokes from the fills and images beneath them, so dropping it
    /// naively would let a non-normal brush blend with that backdrop and change the render. A
    /// transparency layer restores the isolation; this test is what proves it is there.
    ///
    /// The colours are chosen so the two behaviours cannot be confused. A **green** stroke set to
    /// **multiply** laid over a **red** fill renders green when isolated (the stroke layer composites
    /// source-over), but `multiply((0,1,0), (1,0,0))` = black if the dab blends directly against the
    /// fill. Green vs. black is unambiguous.
    func testVectorMultiplyStrokeDoesNotBlendWithTheFillBeneathIt() throws {
        let size = CGSize(width: 64, height: 64)
        let fillPath = CGPath(rect: CGRect(x: 0, y: 0, width: 64, height: 64), transform: nil)
        let fill = VectorFillElement(path: fillPath,
                                     color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1))
        let brush = Self.opaqueTestBrush(blendMode: .multiply)
        let stroke = VectorStroke(brush: brush,
                                  color: CodableColor(red: 0, green: 1, blue: 0, alpha: 1),
                                  size: 20, opacity: 1,
                                  samples: [VectorSample(x: 32, y: 32, pressure: 1),
                                            VectorSample(x: 32, y: 32, pressure: 1)])
        let canvas = VectorCanvas(size: size, strokes: [stroke], fills: [fill])

        guard let pixels = rgbaPixels(of: (try XCTUnwrap(canvas.render())), width: 64, height: 64) else {
            return XCTFail("Could not read back the rendered vector canvas")
        }
        let (r, g, b) = rgb(pixels, x: 32, y: 32)
        XCTAssertGreaterThan(g, 0.8, "The multiply stroke should composite source-over onto the fill, staying green")
        XCTAssertLessThan(r, 0.2, "A red component here means the stroke blended with the red fill beneath it instead of being isolated from it")
        XCTAssertLessThan(b, 0.2)

        // Sanity: away from the stroke, the fill itself is untouched red.
        let (fr, fg, _) = rgb(pixels, x: 4, y: 4)
        XCTAssertGreaterThan(fr, 0.8, "The fill should still render red where the stroke doesn't cover it")
        XCTAssertLessThan(fg, 0.2)
    }

    /// The ordinary case, and the one that must not have regressed: a plain `.normal` stroke over a
    /// fill still lands on top of it. Source-over is associative, so this needs no isolation — but if
    /// the transparency-layer condition were inverted, or the dabs stopped reaching the context at
    /// all, this is what would catch it.
    func testVectorNormalStrokeStillPaintsOverTheFill() throws {
        let size = CGSize(width: 64, height: 64)
        let fillPath = CGPath(rect: CGRect(x: 0, y: 0, width: 64, height: 64), transform: nil)
        let fill = VectorFillElement(path: fillPath,
                                     color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1))
        let brush = Self.opaqueTestBrush(blendMode: .normal)
        let stroke = VectorStroke(brush: brush,
                                  color: CodableColor(red: 0, green: 0, blue: 1, alpha: 1),
                                  size: 20, opacity: 1,
                                  samples: [VectorSample(x: 32, y: 32, pressure: 1),
                                            VectorSample(x: 32, y: 32, pressure: 1)])
        let canvas = VectorCanvas(size: size, strokes: [stroke], fills: [fill])

        guard let pixels = rgbaPixels(of: (try XCTUnwrap(canvas.render())), width: 64, height: 64) else {
            return XCTFail("Could not read back the rendered vector canvas")
        }
        let (r, _, b) = rgb(pixels, x: 32, y: 32)
        XCTAssertGreaterThan(b, 0.8, "A normal blue stroke should paint over the red fill")
        XCTAssertLessThan(r, 0.2)
    }

    /// A fully deterministic, fully opaque brush: no pressure dynamics, no scatter, no
    /// rotation jitter, hard edge. Any of those would make a single-pixel colour assertion flaky.
    private static func opaqueTestBrush(blendMode: BrushBlendMode) -> Brush {
        Brush(name: "Test", tip: .round, size: 20, opacity: 1, dab: BrushDabSettings(flow: 1, spacing: 0.1, hardness: 1, angle: BrushAngleSettings(jitter: 0)), stroke: BrushStrokeSettings(stabilization: 0, blendMode: blendMode))
    }

    private func rgbaPixels(of image: UIImage, width: Int, height: Int) -> (bytes: [UInt8], width: Int, height: Int)? {
        guard let cg = image.cgImage else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? (bytes, width, height) : nil
    }

    /// Un-premultiplied RGB at a pixel. The dabs under test are fully opaque, so dividing out alpha
    /// is only guarding against a near-1 alpha skewing the comparison.
    private func rgb(_ pixels: (bytes: [UInt8], width: Int, height: Int), x: Int, y: Int) -> (CGFloat, CGFloat, CGFloat) {
        let i = (y * pixels.width + x) * 4
        let a = CGFloat(pixels.bytes[i + 3]) / 255
        guard a > 0 else { return (0, 0, 0) }
        return (CGFloat(pixels.bytes[i]) / 255 / a,
                CGFloat(pixels.bytes[i + 1]) / 255 / a,
                CGFloat(pixels.bytes[i + 2]) / 255 / a)
    }

    private func redEnergy(_ pixels: (bytes: [UInt8], width: Int, height: Int),
                           pixelArea: CGFloat = 1) -> CGFloat {
        var total: CGFloat = 0
        for index in stride(from: 0, to: pixels.bytes.count, by: 4) {
            total += CGFloat(pixels.bytes[index]) / 255
        }
        return total / pixelArea
    }

    private func redPixelBounds(_ pixels: (bytes: [UInt8], width: Int, height: Int),
                                scaleX: CGFloat = 1, scaleY: CGFloat = 1) -> CGRect? {
        var minX = pixels.width, minY = pixels.height, maxX = -1, maxY = -1
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where pixels.bytes[(y * pixels.width + x) * 4] > 0 {
                minX = min(minX, x); minY = min(minY, y)
                maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: CGFloat(minX) / scaleX, y: CGFloat(minY) / scaleY,
                      width: CGFloat(maxX - minX + 1) / scaleX,
                      height: CGFloat(maxY - minY + 1) / scaleY)
    }

    /// Upper bound on integrated-energy loss across the two 8-bit RGBA rasterizations in
    /// `renderedRoundDab` and `rgbaPixels`. Each supported pixel can lose at most half an alpha
    /// quantum at either stage; normalize device pixels back to user-space area like `redEnergy`.
    private func rgbaQuantizationEnergyBound(radius: CGFloat, center: CGPoint,
                                             scaleX: CGFloat, scaleY: CGFloat,
                                             flipY: Bool) -> CGFloat {
        let centerDeviceX = center.x * scaleX
        let centerDeviceY = flipY ? 64 * scaleY - center.y * scaleY : center.y * scaleY
        let firstX = Int(floor(centerDeviceX - radius * scaleX))
        let lastX = Int(ceil(centerDeviceX + radius * scaleX))
        let firstY = Int(floor(centerDeviceY - radius * scaleY))
        let lastY = Int(ceil(centerDeviceY + radius * scaleY))
        var supportedPixels = 0

        for y in firstY..<lastY {
            // Raw bitmap rows are top-first. With an unflipped CTM, convert those rows back to
            // logical y; with a y-flipped CTM, the CTM and storage reversal cancel.
            let pixelY0 = !flipY ? (64 * scaleY - CGFloat(y + 1)) / scaleY
                                 : CGFloat(y) / scaleY
            let pixelY1 = !flipY ? (64 * scaleY - CGFloat(y)) / scaleY
                                 : CGFloat(y + 1) / scaleY
            let minY = min(pixelY0, pixelY1), maxY = max(pixelY0, pixelY1)
            let nearestY = center.y < minY ? minY - center.y
                : (center.y > maxY ? center.y - maxY : 0)
            for x in firstX..<lastX {
                let minX = CGFloat(x) / scaleX, maxX = CGFloat(x + 1) / scaleX
                let nearestX = center.x < minX ? minX - center.x
                    : (center.x > maxX ? center.x - maxX : 0)
                if hypot(nearestX, nearestY) < radius { supportedPixels += 1 }
            }
        }

        return CGFloat(supportedPixels) / 255 / (scaleX * scaleY)
    }

    private func maximumAlphaDifference(_ lhs: (bytes: [UInt8], width: Int, height: Int),
                                        _ rhs: (bytes: [UInt8], width: Int, height: Int)) -> CGFloat {
        guard lhs.width == rhs.width, lhs.height == rhs.height else { return 1 }
        var difference: CGFloat = 0
        for index in stride(from: 3, to: lhs.bytes.count, by: 4) {
            difference = max(difference,
                             abs(CGFloat(lhs.bytes[index]) - CGFloat(rhs.bytes[index])) / 255)
        }
        return difference
    }

    private func renderedDabPixels(scaleX: CGFloat, scaleY: CGFloat, flipY: Bool,
                                   background: UIColor? = nil, draw: (CGContext) -> Void)
        -> (bytes: [UInt8], width: Int, height: Int)? {
        let width = Int(64 * scaleX), height = Int(64 * scaleY)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let image = bytes.withUnsafeMutableBytes { raw -> CGImage? in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return nil
            }
            if let background {
                context.setFillColor(background.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
            if flipY {
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: scaleX, y: -scaleY)
            } else {
                context.scaleBy(x: scaleX, y: scaleY)
            }
            draw(context)
            return context.makeImage()
        }
        guard let image else { return nil }
        return rgbaPixels(of: UIImage(cgImage: image), width: width, height: height)
    }

    private func renderedRoundDab(radius: CGFloat, center: CGPoint,
                                  scaleX: CGFloat, scaleY: CGFloat, flipY: Bool = false,
                                  hardness: CGFloat = 0.8, alpha: CGFloat = 1,
                                  blendMode: CGBlendMode = .normal, background: UIColor? = nil)
        -> (pixels: (bytes: [UInt8], width: Int, height: Int), hits: Int, misses: Int)? {
        let cache = DabGradientCache()
        guard let pixels = renderedDabPixels(scaleX: scaleX, scaleY: scaleY, flipY: flipY,
                                             background: background, draw: { context in
            cache.stamp(into: context, at: center, radius: radius, color: .red, alpha: alpha,
                        hardness: hardness, blendMode: blendMode)
        }) else { return nil }
        return (pixels, cache.hits, cache.misses)
    }

    /// The unchanged native three-stop gradient is the endpoint oracle. Drawing it directly keeps
    /// the expected profile independent of the production small-dab admission and mixing formula.
    private func renderedNativeRoundDab(radius: CGFloat, center: CGPoint,
                                        scaleX: CGFloat, scaleY: CGFloat, flipY: Bool,
                                        hardness: CGFloat)
        -> (bytes: [UInt8], width: Int, height: Int)? {
        let colors = [UIColor.red.cgColor, UIColor.red.cgColor,
                      UIColor(red: 1, green: 0, blue: 0, alpha: 0).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, hardness, 1]) else { return nil }
        return renderedDabPixels(scaleX: scaleX, scaleY: scaleY, flipY: flipY) { context in
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: radius, options: [])
        }
    }

    /// The saved 1pt Opaque Round stroke is the first case. Other sizes and raster scales pin both
    /// sides of the pixel-sampling boundary: coverage stays integrated and bounded without changing
    /// the requested circle's geometric radius. The integrated-energy oracle includes the
    /// maximum RGBA8 quantization error for each pixel the radial support touches; a mathematically
    /// nonzero subpixel dab can be smaller than half a byte in every supported pixel.
    func testTinyRoundDabCoverageTracksDevicePixelsAndSubpixelPhase() {
        let diameters: [CGFloat] = [0.1, 0.5, 0.75, 1, 1.2, 1.4, 1.414, 1.416,
                                    1.5, 1.68, 1.69, 2, 2.002]
        let phases = [CGPoint(x: 32, y: 32), CGPoint(x: 32.5, y: 32.5),
                      CGPoint(x: 32.25, y: 32.75)]
        let scales: [(CGFloat, CGFloat, Bool)] = [(1, 1, false), (2, 2, false),
                                                  (3, 3, false), (2, 1, false),
                                                  (2, 1, true)]
        let hardness: CGFloat = 0.8
        let meanCoverage = (1 + hardness + hardness * hardness) / 3

        for diameter in diameters {
            let radius = diameter / 2
            for (scaleX, scaleY, flipY) in scales {
                for center in phases {
                    guard let rendered = renderedRoundDab(radius: radius, center: center,
                                                          scaleX: scaleX, scaleY: scaleY,
                                                          flipY: flipY) else {
                        return XCTFail("Could not render radius \(radius) at \(scaleX)×\(scaleY)")
                    }
                    let pixels = rendered.pixels
                    let expectedEnergy = .pi * radius * radius * meanCoverage
                    let energy = redEnergy(pixels, pixelArea: scaleX * scaleY)
                    let quantizationBound = rgbaQuantizationEnergyBound(
                        radius: radius, center: center, scaleX: scaleX, scaleY: scaleY,
                        flipY: flipY)
                    XCTAssertGreaterThan(energy + quantizationBound, expectedEnergy * 0.65,
                                         "The radial profile must retain integrated coverage for diameter \(diameter), phase \(center), at \(scaleX)×\(scaleY)")
                    XCTAssertLessThan(energy - quantizationBound, expectedEnergy * 1.35,
                                      "Coverage must stay close to the unchanged radial profile's area")

                    let geometricBounds = dabCircleBounds(at: center, radius: radius)
                    if let measured = redPixelBounds(pixels, scaleX: scaleX, scaleY: scaleY) {
                        let actual = !flipY
                            ? CGRect(x: measured.minX, y: 64 - measured.maxY,
                                     width: measured.width, height: measured.height)
                            : measured
                        XCTAssertGreaterThanOrEqual(actual.minX, geometricBounds.minX - 1 / scaleX - 0.001)
                        XCTAssertGreaterThanOrEqual(actual.minY, geometricBounds.minY - 1 / scaleY - 0.001)
                        XCTAssertLessThanOrEqual(actual.maxX, geometricBounds.maxX + 1 / scaleX + 0.001)
                        XCTAssertLessThanOrEqual(actual.maxY, geometricBounds.maxY + 1 / scaleY + 0.001)
                    } else {
                        let symmetricIntegerDot = diameter == 0.1
                            && center.x == 32 && center.y == 32
                            && scaleX == 1 && scaleY == 1 && !flipY
                        XCTAssertTrue(symmetricIntegerDot,
                                      "Only the documented 0.1pt integer-phase 1× case may have no RGBA8-supported pixel")
                        if symmetricIntegerDot {
                            XCTAssertLessThan(expectedEnergy / 4, 0.5 / 255,
                                              "Each of the four symmetric pixel quadrants is below one half-byte, so RGBA8 may round every one to zero")
                        }
                        XCTAssertLessThanOrEqual(expectedEnergy * 0.65, quantizationBound,
                                                 "A fully quantized-away dab is allowed only when the supported pixels' RGBA8 rounding bound covers its integrated energy")
                    }

                    let centerDeviceX = center.x * scaleX
                    let centerDeviceY = flipY ? CGFloat(pixels.height) - center.y * scaleY
                                              : center.y * scaleY
                    let columns = Int(ceil(centerDeviceX + radius * scaleX))
                        - Int(floor(centerDeviceX - radius * scaleX))
                    let rows = Int(ceil(centerDeviceY + radius * scaleY))
                        - Int(floor(centerDeviceY - radius * scaleY))
                    let deviceRadius = radius * max(scaleX, scaleY)
                    let minorDeviceRadius = radius * min(scaleX, scaleY)
                    let areaPathExpected = deviceRadius < 3 && minorDeviceRadius < 1.5
                        && columns > 0 && columns <= 7 && rows > 0 && rows <= 7
                    let pureAreaExpected = areaPathExpected && minorDeviceRadius <= 1
                        && deviceRadius <= 2
                    XCTAssertEqual(rendered.misses, pureAreaExpected ? 0 : 1,
                                   "Pure area coverage needs no gradient; the transition and larger dabs share the existing cached native gradient")
                    XCTAssertLessThanOrEqual(rendered.hits, 1)
                }
            }
        }

        // A narrow device-space ellipse must be integrated over its actual support intersection;
        // sampling only the full pixel can miss every sample even though the dab is representable.
        let thinRadii: [CGFloat] = [0.05, 0.1]
        for radius in thinRadii {
            for center in phases {
                guard let rendered = renderedRoundDab(radius: radius, center: center,
                                                      scaleX: 20, scaleY: 1) else {
                    return XCTFail("Could not render the bounded thin anisotropic dab")
                }
                let expectedEnergy = .pi * radius * radius * meanCoverage
                let energy = redEnergy(rendered.pixels, pixelArea: 20)
                XCTAssertGreaterThan(energy, expectedEnergy * 0.65)
                XCTAssertLessThan(energy, expectedEnergy * 1.35)
                XCTAssertEqual(rendered.misses, 0,
                               "The thin support must use bounded local coverage instead of disappearing between pixel centers")
            }
        }

        // The old half-pixel-diagonal boundary is no longer a switch: both neighbouring radii use
        // phase-aware integration, so the complete pixel profile changes only by the radius delta.
        let sampleBoundary = sqrt(0.5)
        for center in phases {
            guard let below = renderedRoundDab(radius: sampleBoundary.nextDown, center: center,
                                               scaleX: 1, scaleY: 1),
                  let above = renderedRoundDab(radius: sampleBoundary.nextUp, center: center,
                                               scaleX: 1, scaleY: 1) else {
                return XCTFail("Could not render the pixel-sample boundary pair")
            }
            XCTAssertLessThan(maximumAlphaDifference(below.pixels, above.pixels), 0.02,
                              "A dab must not disappear or jump at the nearest-sample distance for phase \(center)")
        }

        // The original near-cutoff pair remains smooth on the native path; a small radius change
        // must not create a profile jump when no point-sample-error threshold is involved.
        guard let smaller = renderedRoundDab(radius: 2.961, center: CGPoint(x: 32, y: 32),
                                             scaleX: 1, scaleY: 1),
              let larger = renderedRoundDab(radius: 2.962, center: CGPoint(x: 32, y: 32),
                                            scaleX: 1, scaleY: 1) else {
            return XCTFail("Could not render the nearby integrated-coverage profiles")
        }
        XCTAssertLessThan(maximumAlphaDifference(smaller.pixels, larger.pixels), 0.03,
                          "The radial profile must vary smoothly with dab radius")

        // Preserve the original three-device-pixel boundary oracle even though compact dabs now
        // meet the native profile sooner. The thin-ellipse work bound is checked separately below.
        for center in [CGPoint(x: 32.5, y: 32.5), CGPoint(x: 32.25, y: 32.75)] {
            guard let below = renderedRoundDab(radius: CGFloat(1).nextDown, center: center,
                                               scaleX: 3, scaleY: 3),
                  let above = renderedRoundDab(radius: CGFloat(1).nextUp, center: center,
                                               scaleX: 3, scaleY: 3) else {
                return XCTFail("Could not render the three-device-pixel cutoff pair")
            }
            XCTAssertLessThan(maximumAlphaDifference(below.pixels, above.pixels), 0.02,
                              "The radial profile must stay continuous at the original three-device-pixel boundary")
        }
    }

    /// The compact-dab exit is a 1.5-pixel minor radius. Thin ellipses instead meet native at the
    /// three-pixel major-radius work bound, before the seven-cell footprint can reject them. Pin the
    /// complete native endpoint and both immediate and nearby neighbours at each actual exit.
    /// CoreGraphics can itself change its sampled profile abruptly; the handoff must add no jump
    /// beyond the native change measured at those same two radii.
    func testTinyRoundCoverageMeetsNativeAtBothSamplingAndWorkBounds() {
        let fixtures: [(CGFloat, CGFloat, CGFloat, Bool)] = [
            (1.5, 1, 1, false), (0.75, 2, 2, false), (0.5, 3, 3, false),
            (1.5, 2, 1, false), (1.5, 2, 1, true),
            (0.15, 20, 1, false), (0.15, 1, 20, true)
        ]
        let phases = [CGPoint(x: 32, y: 32), CGPoint(x: 32.5, y: 32.5),
                      CGPoint(x: 32.25, y: 32.75)]
        for (radius, scaleX, scaleY, flipY) in fixtures {
            for hardness in [CGFloat(0), 0.8, 1] {
                for center in phases {
                    for sampleRadius in [radius, radius.nextUp,
                                         radius + 0.001 / max(scaleX, scaleY)] {
                        guard let actual = renderedRoundDab(radius: sampleRadius, center: center,
                                                            scaleX: scaleX, scaleY: scaleY,
                                                            flipY: flipY, hardness: hardness),
                              let native = renderedNativeRoundDab(radius: sampleRadius, center: center,
                                                                  scaleX: scaleX, scaleY: scaleY,
                                                                  flipY: flipY, hardness: hardness) else {
                            return XCTFail("Could not render a native coverage endpoint")
                        }
                        XCTAssertTrue(actual.pixels.bytes == native.bytes,
                                      "The coverage endpoint and larger dabs must use the unchanged native gradient at \(radius), \(scaleX)×\(scaleY), phase \(center), hardness \(hardness)")
                    }
                    for delta in [radius - radius.nextDown,
                                  0.001 / max(scaleX, scaleY)] {
                        guard let below = renderedRoundDab(radius: radius - delta, center: center,
                                                          scaleX: scaleX, scaleY: scaleY,
                                                          flipY: flipY, hardness: hardness),
                              let above = renderedRoundDab(radius: radius + delta, center: center,
                                                          scaleX: scaleX, scaleY: scaleY,
                                                          flipY: flipY, hardness: hardness),
                              let nativeBelow = renderedNativeRoundDab(radius: radius - delta, center: center,
                                                                      scaleX: scaleX, scaleY: scaleY,
                                                                      flipY: flipY, hardness: hardness),
                              let nativeAbove = renderedNativeRoundDab(radius: radius + delta, center: center,
                                                                      scaleX: scaleX, scaleY: scaleY,
                                                                      flipY: flipY, hardness: hardness) else {
                            return XCTFail("Could not render the coverage handoff neighbours")
                        }
                        var extraProfileChange: CGFloat = 0
                        for index in stride(from: 3, to: below.pixels.bytes.count, by: 4) {
                            let actualChange = Int(above.pixels.bytes[index]) - Int(below.pixels.bytes[index])
                            let nativeChange = Int(nativeAbove.bytes[index]) - Int(nativeBelow.bytes[index])
                            extraProfileChange = max(extraProfileChange,
                                                     CGFloat(abs(actualChange - nativeChange)) / 255)
                        }
                        XCTAssertLessThan(extraProfileChange, 0.02,
                                          "The handoff must add no profile jump beyond native at \(radius), \(scaleX)×\(scaleY), phase \(center), hardness \(hardness)")
                    }
                }
            }
        }
    }

    /// The area/native transition is one source, so its alpha scales once and its two passes never
    /// add to existing ink. Compare production pixels with source-over/destination-out arithmetic;
    /// the full-alpha operand also proves that convex mixing retains a completely covered core.
    func testTinyRoundTransitionBlendsOnceAtRequestedAlpha() {
        let fixtures: [(CGFloat, CGFloat, CGFloat, Bool)] = [
            (1.125, 1, 1, false), (1.25, 1, 1, false), (1.375, 1, 1, false),
            (2, 1, 1, false), (2.75, 1, 1, false),
            (1, 2, 2, false), (2 / 3, 3, 3, false), (1, 2, 1, true)
        ]
        let center = CGPoint(x: 32.25, y: 32.75)
        let requested: CGFloat = 0.37
        for (radius, scaleX, scaleY, flipY) in fixtures {
            guard let source = renderedRoundDab(radius: radius, center: center,
                                                scaleX: scaleX, scaleY: scaleY, flipY: flipY,
                                                hardness: 1),
                  let painted = renderedRoundDab(radius: radius, center: center,
                                                 scaleX: scaleX, scaleY: scaleY, flipY: flipY,
                                                 hardness: 1, alpha: requested, background: .blue),
                  let erased = renderedRoundDab(radius: radius, center: center,
                                                scaleX: scaleX, scaleY: scaleY, flipY: flipY,
                                                hardness: 1, alpha: requested,
                                                blendMode: .destinationOut, background: .blue) else {
                return XCTFail("Could not render the transition's normal/eraser composition")
            }
            var maximumPaintError: CGFloat = 0
            var maximumEraseError: CGFloat = 0
            var maximumSourceAlpha: CGFloat = 0
            for index in stride(from: 0, to: source.pixels.bytes.count, by: 4) {
                let sourceAlpha = CGFloat(source.pixels.bytes[index + 3]) / 255
                maximumSourceAlpha = max(maximumSourceAlpha, sourceAlpha)
                let appliedAlpha = sourceAlpha * requested
                let paintedExpected: [CGFloat] = [appliedAlpha, 0, 1 - appliedAlpha, 1]
                let erasedExpected: [CGFloat] = [0, 0, 1 - appliedAlpha, 1 - appliedAlpha]
                for channel in 0..<4 {
                    maximumPaintError = max(maximumPaintError,
                        abs(CGFloat(painted.pixels.bytes[index + channel]) / 255 - paintedExpected[channel]))
                    maximumEraseError = max(maximumEraseError,
                        abs(CGFloat(erased.pixels.bytes[index + channel]) / 255 - erasedExpected[channel]))
                }
            }
            XCTAssertEqual(maximumSourceAlpha, 1, accuracy: 1 / 255,
                           "The transition's convex weights must retain an opaque hard core")
            // One byte for the full-alpha reference and one for the scaled/composited result.
            XCTAssertLessThanOrEqual(maximumPaintError, 2 / 255,
                                     "Normal blending must apply the combined source once at its requested alpha")
            XCTAssertLessThanOrEqual(maximumEraseError, 2 / 255,
                                     "Erasing must remove the same combined source coverage once at its requested alpha")
        }
    }

    /// The one-point saved profile must survive the production vector-render path. These paths cover
    /// the original horizontal stroke, integer/half/fractional phases, and vertical/diagonal walks;
    /// geometry remains exactly one point wide while its pixels acquire nonzero integrated coverage.
    func testOnePointVectorStrokesKeepCoverageWithoutWideningGeometry() throws {
        let paths: [(String, [CGPoint])] = [
            ("saved-horizontal", [CGPoint(x: 35.25, y: 27), CGPoint(x: 47.25, y: 27),
                                   CGPoint(x: 51.25, y: 27)]),
            ("half-pixel-horizontal", [CGPoint(x: 20, y: 27.5), CGPoint(x: 36, y: 27.5)]),
            ("fractional-horizontal", [CGPoint(x: 20.25, y: 27.25), CGPoint(x: 36.25, y: 27.25)]),
            ("vertical", [CGPoint(x: 27, y: 20), CGPoint(x: 27, y: 36)]),
            ("diagonal", [CGPoint(x: 20.5, y: 20.5), CGPoint(x: 31.8137085, y: 31.8137085)])
        ]
        let red = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        let brush = Brush(name: "One-point round coverage", tip: .round, size: 1, opacity: 1,
                          dab: BrushDabSettings(size: 1, flow: 1, spacing: 0.05, hardness: 0.8),
                          stroke: BrushStrokeSettings(stabilization: 0),
                          modulations: BrushModulations())
        XCTAssertEqual(brush.dabValues(atPressure: 1).size, 1, accuracy: 0.0001)

        // The first path is the exact decoded brush profile and sample sequence from the retained
        // Test1 package. Keep the other paths synthetic so phase and orientation coverage is broad.
        let savedProfileData = Data(#"{"opacity":1,"preset":{"opacity":1,"stroke":{"stabilization":0.2,"blendMode":"normal"},"size":1,"modulations":[{"output":"size","input":{"kind":"pressure"},"modules":[{"kind":"curveRamp","curve":{"keys":[{"interpolation":"linear","frame":0,"value":0.75,"outHandle":{"deltaValue":0,"deltaFrames":0},"tangentMode":"vector","inHandle":{"deltaValue":0,"deltaFrames":0}},{"interpolation":"linear","frame":1024,"value":1,"outHandle":{"deltaFrames":0,"deltaValue":0},"tangentMode":"vector","inHandle":{"deltaFrames":0,"deltaValue":0}}],"step":1}}],"amount":0.15}],"dab":{"spacing":0.05,"density":1,"flow":1,"size":0.85,"hueShift":0,"scatterAlong":0,"angle":{"jitter":0,"base":0,"directionFollow":0},"saturationShift":0,"scatterAcross":0,"brightnessShift":0,"hardness":0.8},"id":"B7051000-0000-4000-A000-000000000012","name":"Opaque Round","tip":{"kind":"round"}},"size":1}"#.utf8)
        let savedBrush = try JSONDecoder().decode(ToolProfile.self, from: savedProfileData).preset

        for (name, points) in paths {
            let strokeBrush = name == "saved-horizontal" ? savedBrush : brush
            let stroke = VectorStroke(
                id: name == "saved-horizontal"
                    ? UUID(uuidString: "1C2B2CA8-2BCC-4021-9929-7C29ADA6B3AC")! : UUID(),
                brush: strokeBrush, color: red, size: 1, opacity: 1,
                samples: StrokeSamples(points: points),
                seed: name == "saved-horizontal" ? 4_883_679_283_720_077_707 : 1)
            if name == "saved-horizontal" {
                XCTAssertEqual(stroke.samples.positions, points)
                XCTAssertEqual(stroke.seed, 4_883_679_283_720_077_707)
                XCTAssertEqual(stroke.brush.dabValues(atPressure: 1).size, 1, accuracy: 0.0001)
            }
            let geometry = VectorStrokeRenderWalk(stroke).geometry().bounds
            let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
            let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
            XCTAssertEqual(geometry.minX, minX - 0.5, accuracy: 0.001, "\(name) geometry left")
            XCTAssertEqual(geometry.maxX, maxX + 0.5, accuracy: 0.001, "\(name) geometry right")
            XCTAssertEqual(geometry.minY, minY - 0.5, accuracy: 0.001, "\(name) geometry top")
            XCTAssertEqual(geometry.maxY, maxY + 0.5, accuracy: 0.001, "\(name) geometry bottom")

            let canvas = VectorCanvas(size: CGSize(width: 64, height: 64), strokes: [stroke])
            let image = try XCTUnwrap(canvas.render(quality: .full, resolution: 1), "\(name) render")
            let cg = try XCTUnwrap(image.cgImage, "\(name) bitmap")
            guard let pixels = rgbaPixels(of: image, width: cg.width, height: cg.height),
                  let actual = redPixelBounds(pixels) else {
                return XCTFail("\(name) produced no readable red pixels")
            }
            if name == "saved-horizontal" {
                let attachment = XCTAttachment(image: image)
                attachment.name = "tiny-round-saved-stroke-corrected-render"
                attachment.lifetime = .keepAlways
                add(attachment)
                let probeAlphaIndex = (26 * pixels.width + 43) * 4 + 3
                let probeCoverage = CGFloat(pixels.bytes[probeAlphaIndex]) / 255
                XCTAssertGreaterThan(probeCoverage, 0.05,
                                     "The saved stroke's original pixel probe must regain partial coverage; it need not be opaque")
            }
            let pathLength = zip(points, points.dropFirst()).reduce(CGFloat.zero) { total, pair in
                total + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
            }
            XCTAssertGreaterThan(redEnergy(pixels), pathLength * 0.3,
                                 "\(name) keeps nonzero integrated ink coverage")
            XCTAssertGreaterThanOrEqual(actual.minX, geometry.minX - 1.001, "\(name) raster left")
            XCTAssertGreaterThanOrEqual(actual.minY, geometry.minY - 1.001, "\(name) raster top")
            XCTAssertLessThanOrEqual(actual.maxX, geometry.maxX + 1.001, "\(name) raster right")
            XCTAssertLessThanOrEqual(actual.maxY, geometry.maxY + 1.001, "\(name) raster bottom")
        }
    }

    // MARK: - Display list: `VectorElement`

    private static let canvasSide = 64
    private static let canvasSize = CGSize(width: 64, height: 64)

    private func opaqueFill(_ color: CodableColor) -> VectorFillElement {
        VectorFillElement(path: CGPath(rect: CGRect(origin: .zero, size: Self.canvasSize), transform: nil),
                          color: color)
    }

    /// A stroke that lands as one hard, opaque blob at the centre of the canvas. Two identical samples
    /// so `stampStroke` lays exactly one dab, which keeps single-pixel assertions exact.
    private func centreStroke(_ color: CodableColor, blendMode: BrushBlendMode = .normal,
                              composite: StrokeComposite = .paint) -> VectorStroke {
        VectorStroke(brush: Self.opaqueTestBrush(blendMode: blendMode), color: color,
                     size: 20, opacity: 1,
                     samples: [VectorSample(x: 32, y: 32, pressure: 1),
                               VectorSample(x: 32, y: 32, pressure: 1)],
                     composite: composite)
    }

    private func solidImage(_ color: UIColor, side: CGFloat = 16) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private func placedImage(_ color: UIColor) throws -> VectorImageElement {
        VectorImageElement(source: try CanvasFixture.placedSource(solidImage(color)),
                           transform: LayerTransform(position: CGPoint(x: 32, y: 32), scale: 1, rotation: 0),
                           fileName: "placed.png")
    }

    private func renderedBytes(_ canvas: VectorCanvas) throws -> [UInt8]? {
        rgbaPixels(of: (try XCTUnwrap(canvas.render())), width: Self.canvasSide, height: Self.canvasSide)?.bytes
    }

    private func alphaAtCentre(_ canvas: VectorCanvas) throws -> CGFloat? {
        guard let pixels = rgbaPixels(of: (try XCTUnwrap(canvas.render())), width: Self.canvasSide, height: Self.canvasSide) else { return nil }
        return alpha(pixels, x: 32, y: 32)
    }

    /// One-word tag per element kind, so an expected z-order reads as a literal in the assertions.
    private func kinds(_ elements: [VectorElement]) -> [String] {
        elements.map {
            switch $0 {
            case .fill: return "fill"
            case .image: return "image"
            case .text: return "text"
            case .video: return "video"
            case .stream: return "stream"
            case .stroke(let stroke): return stroke.composite == .erase ? "erase" : "stroke"
            }
        }
    }

    /// Reassigning the writable kind-filtered accessors preserves every existing z-position,
    /// including pictures interleaved with the edited kinds.
    func testKindAccessorGetSetRoundTripPreservesElementOrder() throws {
        let fill = opaqueFill(CodableColor(red: 1, green: 0, blue: 0, alpha: 1))
        let image = try placedImage(.green)
        let first = centreStroke(CodableColor(red: 0, green: 0, blue: 1, alpha: 1))
        let second = centreStroke(CodableColor(red: 1, green: 1, blue: 0, alpha: 1))
        let original: [VectorElement] = [.fill(fill), .image(image), .stroke(first), .stroke(second)]

        for label in ["strokes", "fills"] {
            let canvas = VectorCanvas(size: Self.canvasSize, elements: original)
            switch label {
            case "strokes": canvas.strokes = canvas.strokes
            default: canvas.fills = canvas.fills
            }
            XCTAssertEqual(canvas.elements.map(\.id), original.map(\.id),
                           "Reading and re-assigning .\(label) must leave the display list exactly as it was")
        }
    }

    /// The setter contract on an empty bucket: with no existing element of that kind there is no
    /// position to preserve, so the positional splice falls back to `insertionIndex` and the fill goes
    /// under the strokes. That is the right answer for the one thing still reconstructing a list this
    /// way — a legacy project whose fills were all beneath the line art — and it is why fill *undo*
    /// does not go through this setter at all any more: an appended fill has a z-position this cannot
    /// recover, so `registerVectorElementsUndo` swaps the whole array instead.
    func testAssigningFillsToACanvasWithNoneKeepsThemBeneathTheStrokes() {
        let stroke = centreStroke(CodableColor(red: 0, green: 0, blue: 1, alpha: 1))
        let canvas = VectorCanvas(size: Self.canvasSize, elements: [.stroke(stroke)])
        canvas.fills = [opaqueFill(CodableColor(red: 1, green: 0, blue: 0, alpha: 1))]

        XCTAssertEqual(kinds(canvas.elements), ["fill", "stroke"],
                       "A fill assigned back onto a canvas that currently has none belongs under the strokes, matching addFill")
    }

    /// `addStroke` and `addImage` still insert by kind, keeping the legacy images→strokes z-order —
    /// **`addFill` no longer does, and the change is deliberate.** It appends, so a fill lands on top
    /// of what is already on the layer (LASSO_FILL.md §2a, the owner's *"Cover everything"* of
    /// 2026-08-21); this used to assert `["fill", "image", "stroke", "stroke"]` on the same four calls,
    /// from when a fill drawn after a line was required to go *under* it.
    func testAddingElementsKeepsTheKindOrderExceptForAFillWhichGoesOnTop() throws {
        let canvas = VectorCanvas(size: Self.canvasSize)
        canvas.addStroke(centreStroke(CodableColor(red: 0, green: 0, blue: 1, alpha: 1)))
        canvas.addFill(opaqueFill(CodableColor(red: 1, green: 0, blue: 0, alpha: 1)))
        canvas.addImage(try placedImage(.green))
        canvas.addStroke(centreStroke(CodableColor(red: 1, green: 1, blue: 0, alpha: 1)))

        XCTAssertEqual(kinds(canvas.elements), ["image", "stroke", "fill", "stroke"],
                       "The fill sits where the artist put it — above the stroke that was already "
                       + "there — while the other two adds still sort by kind")
    }

    // MARK: - Display list: importing two images (owner report 7)
    //
    // Every import is centred on the canvas, so without a cascade a second image would land exactly on
    // the first — same stored `position`, same `fit` for same-aspect images — and nothing in the app
    // could separate them afterwards: Move only carries the whole cel, and `splitForLassoMove` (below)
    // selects an image purely by its stored centre, so two bit-identical centres can never be told
    // apart by any loop. The import cascades by a step of canvas points per picture already on the
    // cel (`CanvasManager.addedImageElement`), through the active shown pose before insertion.

    /// A manager holding one vector layer, active — what an import lands on.
    private func importFixture() -> (manager: CanvasManager, vector: VectorCanvas)? {
        let manager = CanvasFixture.manager(layerCount: 0)
        manager.addVectorLayer()
        manager.currentLayerIndex = 0
        guard let celIdx = manager.activeCelIndex(inLayer: 0, atFrame: manager.currentFrame),
              let vector = manager.layers[0].cels[celIdx].vector else { return nil }
        return (manager, vector)
    }

    /// The bug as the owner saw it: two imports, one canvas, no separation. Not a magic-number check —
    /// just that the two stored positions cannot be the same point, which is the one thing that made
    /// the second image unrecoverable.
    func testAddingTwoImagesToAVectorLayerPlacesThemAtDistinctPositions() throws {
        let fx = try XCTUnwrap(importFixture(), "Setup: expected a vector cel")
        XCTAssertTrue(fx.manager.insertImage(solidImage(.red)))
        XCTAssertTrue(fx.manager.insertImage(solidImage(.green)))
        let images = fx.vector.images
        XCTAssertEqual(images.count, 2, "Setup: both imports should have landed")

        XCTAssertNotEqual(images[0].transform.position, images[1].transform.position,
                          "A second image centred on the same canvas point as the first must not land "
                          + "on the exact same stored position, or it is permanently indistinguishable from it")
    }

    /// Input placement pulls an image through the real shown pose; canonical insertion preserves that placement.
    func testAPlacedImageMapsPositionAndScaleThroughTheShownPose() throws {
        let transform = CGAffineTransform(translationX: 100, y: 50).scaledBy(x: 2, y: 2)
        let canvas = VectorCanvas(size: Self.canvasSize, elements: [])
        let canvasCentre = CGPoint(x: Self.canvasSize.width / 2, y: Self.canvasSize.height / 2)
        let fit: CGFloat = 0.8

        let shown = VectorImageElement(
            source: try CanvasFixture.placedSource(solidImage(.blue)),
            transform: LayerTransform(position: canvasCentre, scale: fit, rotation: 0))
        let placed = try XCTUnwrap(CanvasManager.inLayerSpace(.image(shown), shownThrough: PoseMap(transform))?.image)
        let element = canvas.addImage(placed)

        let mappedBackToCanvas = element.transform.position.applying(transform)
        XCTAssertEqual(mappedBackToCanvas.x, canvasCentre.x, accuracy: 0.001,
                       "The stored local position must map back to the canvas centre through the layer's own transform")
        XCTAssertEqual(mappedBackToCanvas.y, canvasCentre.y, accuracy: 0.001,
                       "The stored local position must map back to the canvas centre through the layer's own transform")

        XCTAssertEqual(element.transform.scale * 2, fit, accuracy: 0.0001,
                       "The stored local scale must render back out at the canvas-space `fit` it was given")
    }

    /// The only per-element move path in the app is the lasso: `splitForLassoMove` decides membership
    /// purely by an element's stored centre (`VectorLayer.swift`, the `.image` case). A loop drawn
    /// tightly around the first image's own centre must therefore pick up the first image and leave the
    /// second behind — which is only possible at all because the two centres are no longer identical.
    func testALassoLoopAroundOneImageDoesNotSelectTheOther() throws {
        let fx = try XCTUnwrap(importFixture(), "Setup: expected a vector cel")
        XCTAssertTrue(fx.manager.insertImage(solidImage(.red)))
        XCTAssertTrue(fx.manager.insertImage(solidImage(.green)))
        let first = fx.vector.images[0], second = fx.vector.images[1]
        XCTAssertNotEqual(first.transform.position, second.transform.position, "Setup: see the distinct-positions test above")

        let radius: CGFloat = 6
        let loop = CGPath(ellipseIn: CGRect(x: first.transform.position.x - radius,
                                            y: first.transform.position.y - radius,
                                            width: radius * 2, height: radius * 2), transform: nil)

        guard let split = fx.vector.splitForLassoMove(insideLocalPath: loop) else {
            return XCTFail("A loop drawn around the first image's own centre should select something")
        }
        XCTAssertTrue(split.insideIDs.contains(first.id), "The loop was drawn around the first image's own centre")
        XCTAssertFalse(split.insideIDs.contains(second.id), "The second image's centre must fall outside a loop drawn only around the first")
    }

    /// Undo removes the second import; redo must put back the very same element at the very same
    /// cascaded offset, not reconstruct a fresh one. `insertImage` binds `element` once
    /// from `VectorCanvas.addImage(_:)`'s return value, outside both closures, so redo
    /// replays that captured value — recomputing the cascade inside the redo closure instead (from the
    /// cel's live image count, read at redo time rather than at the moment of the original import) would
    /// still often land on the same number by coincidence, but it would build a *new* `VectorImageElement`
    /// with a fresh id, which this test also catches.
    func testUndoThenRedoOfASecondImageImportReplaysTheSameElementAtTheSameOffset() {
        let manager = CanvasFixture.manager(layerCount: 0)
        manager.addVectorLayer()
        manager.currentLayerIndex = 0
        XCTAssertTrue(manager.insertImage(solidImage(.red)))
        XCTAssertTrue(manager.insertImage(solidImage(.green)))
        // The import arrives held in the Move box; putting it down records nothing, so the next undo
        // is the import's own.
        manager.commitVectorFloatIfNeeded()

        guard let celIdx = manager.activeCelIndex(inLayer: 0, atFrame: manager.currentFrame),
              let vector = manager.layers[0].cels[celIdx].vector else {
            return XCTFail("Setup: expected a vector cel holding the two imported images")
        }
        XCTAssertEqual(vector.images.count, 2, "Setup: both imports should have landed")
        let secondBeforeUndo = vector.images[1]

        manager.undo()
        XCTAssertEqual(vector.images.count, 1, "Undo should remove only the second import")

        manager.redo()
        XCTAssertEqual(vector.images.count, 2, "Redo should restore the second import")
        let secondAfterRedo = vector.images[1]

        XCTAssertEqual(secondAfterRedo.id, secondBeforeUndo.id,
                       "Redo should replay the very element undo removed, not construct a fresh one")
        XCTAssertEqual(secondAfterRedo.transform.position, secondBeforeUndo.transform.position,
                       "Redo must re-place the second image at the identical cascaded offset it had before undo")
    }

    /// A fill appended after image A stays between A and a newly placed image B through history.
    /// Kind-only snapshots cannot recover B's position once Undo removes its slot.
    func testImagePlacementRedoPreservesInterleavedFillOcclusionAndSourceIdentity() throws {
        let fx = try XCTUnwrap(importFixture(), "Setup: expected a vector cel")
        let first = try placedImage(.red)
        fx.vector.addImage(first)
        let fill = opaqueFill(CodableColor(red: 0, green: 1, blue: 0, alpha: 1))
        fx.vector.addFill(fill)
        let beforeIDs = [first.id, fill.id]
        XCTAssertEqual(fx.vector.elements.map(\.id), beforeIDs, "setup: the fill covers image A")

        let source = solidImage(.blue)
        XCTAssertTrue(fx.manager.placeImage(source, centre: CGPoint(x: 32, y: 32), width: 16))
        let second = try XCTUnwrap(fx.vector.images.last)
        let secondSource = second.source
        let afterIDs = beforeIDs + [second.id]
        XCTAssertEqual(fx.vector.elements.map(\.id), afterIDs, "image B lands above the fill")
        let forward = try XCTUnwrap(fx.vector.render())
        let forwardPixels = try XCTUnwrap(rgbaPixels(of: forward, width: 64, height: 64))
        XCTAssertEqual(rgb(forwardPixels, x: 32, y: 32).2, 1, accuracy: 0.01,
                       "setup: image B visibly covers the green fill")

        fx.manager.undo()
        XCTAssertEqual(fx.vector.elements.map(\.id), beforeIDs, "Undo removes only image B")
        let undone = try XCTUnwrap(fx.vector.render())
        let undoPixels = try XCTUnwrap(rgbaPixels(of: undone, width: 64, height: 64))
        XCTAssertEqual(rgb(undoPixels, x: 32, y: 32).1, 1, accuracy: 0.01,
                       "Undo reveals the green fill, not image A")
        XCTAssertTrue(try XCTUnwrap(fx.vector.images.first).source === first.source,
                      "Undo keeps image A's original source handle")

        fx.manager.redo()
        let redone = try XCTUnwrap(fx.vector.render())
        let redoPixels = try XCTUnwrap(rgbaPixels(of: redone, width: 64, height: 64))
        XCTAssertEqual(redoPixels.bytes, forwardPixels.bytes,
                       "Redo restores the actual occlusion: blue image B must cover the green fill")
        XCTAssertEqual(fx.vector.elements.map(\.id), afterIDs,
                       "Redo restores the exact ordered identities [image A, fill, image B]")
        let restored = try XCTUnwrap(fx.vector.images.last)
        XCTAssertEqual(restored.transform, second.transform, "Redo keeps image B's placement")
        XCTAssertTrue(restored.source === secondSource, "Redo keeps image B's original source handle")
        XCTAssertTrue(try XCTUnwrap(fx.vector.images.first).source === first.source,
                      "Redo also keeps image A's original source handle")
    }

    // MARK: - Display list: `StrokeComposite` decoding

    /// Encodes `value`, drops `keys` from the resulting JSON object, and hands back the JSON — the way
    /// to build an authentic "saved by an older build" payload without checking a blob into the suite.
    private func jsonObject<T: Encodable>(_ value: T, removing keys: [String] = []) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "test", code: 1)
        }
        for key in keys { object.removeValue(forKey: key) }
        return object
    }

    /// The migration hinge. A `Codable` struct's *synthesized* decoder ignores property defaults and
    /// throws `keyNotFound`, so without the hand-written `init(from:)` on `VectorStroke` every project
    /// saved before `composite` existed would fail to load. This is the test that would catch that.
    func testVectorStrokeDecodesAsPaintWhenTheCompositeKeyIsAbsent() throws {
        let legacy = try jsonObject(centreStroke(CodableColor(red: 0, green: 0, blue: 1, alpha: 1)),
                                    removing: ["composite"])
        XCTAssertNil(legacy["composite"], "Setup: the key must actually be missing for this to test anything")

        let data = try JSONSerialization.data(withJSONObject: legacy)
        let decoded = try JSONDecoder().decode(VectorStroke.self, from: data)
        XCTAssertEqual(decoded.composite, .paint, "A stroke saved before the field existed is a paint stroke")
    }

    func testVectorStrokeRoundTripsTheEraseComposite() throws {
        let eraser = centreStroke(CodableColor(red: 0, green: 0, blue: 0, alpha: 1), composite: .erase)
        let decoded = try JSONDecoder().decode(VectorStroke.self, from: JSONEncoder().encode(eraser))
        XCTAssertEqual(decoded.composite, .erase)
        XCTAssertEqual(decoded.id, eraser.id)
        XCTAssertEqual(decoded.samples, eraser.samples)
    }

    // MARK: - stampStroke's visible range

    /// `visibleRange` has to be a *filter over the original walk*, not a re-derivation of it — that is
    /// the entire reason a cut stroke can now be pixel-exact (see `DabLattice`). Stamping two
    /// complementary ranges of one stroke into one texture must therefore reproduce stamping it whole,
    /// byte for byte.
    ///
    /// The cut is deliberately at a fractional parameter and off any dab position, so nothing about the
    /// result is an artefact of the boundary landing on a sample or on a lattice step.
    func testComplementaryVisibleRangesReproduceTheWholeStrokeExactly() {
        let brush = TestBrushes.hardRound
        // Curved, with a pressure ramp: both the dab spacing carry across segments and the pressure
        // interpolation have to survive the filter, not just the positions.
        let samples = StrokeSamples((0..<9).map { i -> VectorSample in
            let t = CGFloat(i) / 8
            return VectorSample(point: CGPoint(x: 6 + 52 * t, y: 30 + 12 * sin(t * .pi)),
                                pressure: 0.35 + 0.65 * t)
        }, channels: .pressureOnly)
        let cut: CGFloat = 3.37

        func stamp(into texture: RasterLayerTexture, visibleRange: ClosedRange<CGFloat>?) {
            BrushStamper.stampStroke(into: texture, samples: samples, brush: brush, color: .black,
                                     brushSize: 9, brushOpacity: 1, random: DabRandom(seed: 99),
                                     visibleRange: visibleRange)
        }

        let whole = RasterLayerTexture(size: Self.canvasSize)
        stamp(into: whole, visibleRange: nil)
        let head = RasterLayerTexture(size: Self.canvasSize)
        stamp(into: head, visibleRange: 0...cut)
        let pieces = RasterLayerTexture(size: Self.canvasSize)
        stamp(into: pieces, visibleRange: 0...cut)
        stamp(into: pieces, visibleRange: cut...8)

        guard let wholeBytes = rgbaPixels(of: whole)?.bytes,
              let headBytes = rgbaPixels(of: head)?.bytes,
              let pieceBytes = rgbaPixels(of: pieces)?.bytes else {
            return XCTFail("Could not read back the stamped textures")
        }
        XCTAssertEqual(pieceBytes, wholeBytes,
                       "Two complementary visible ranges must lay exactly the dabs the uncut stroke laid")
        XCTAssertNotEqual(headBytes, wholeBytes,
                          "Setup: half the range alone should be visibly less ink, or this test compares nothing")
    }

    /// A piece's lattice has to survive a save. It is the only record of where that piece's dabs go, so
    /// a project reopened without it would show every cut stroke re-phased on its own first sample —
    /// precisely the artefact the split exists to avoid, arriving a day later than the cut. And an
    /// ordinary stroke must not start writing the key, so files that contain no pieces are unchanged.
    func testAPieceLatticeSurvivesEncodingAndAnOrdinaryStrokeDoesNotCarryOne() throws {
        let parent = VectorStroke(brush: TestBrushes.hardRound,
                                  color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                  size: 9, opacity: 1,
                                  // Pressures in *even* 255ths, and coordinates on whole points, so
                                  // this fixture survives TODO item (8)'s storage quantisation exactly
                                  // — including the midpoint sample `splitStrokeRuns` interpolates at
                                  // 2.5, whose numerator is then still an integer. That is what lets
                                  // the assertions below stay the strict, byte-exact ones they were:
                                  // this test's subject is the lattice, not the codec, and widening
                                  // its tolerance to accommodate quantisation would have cost the
                                  // suite its only comparison of *pixels* across a save.
                                  // `SampleCodingLogicTests` is where lossy values are pinned.
                                  samples: StrokeSamples((0..<5).map {
                                      VectorSample(x: 8 + CGFloat($0) * 12, y: 32,
                                                   pressure: CGFloat(50 + $0 * 10) / 255)
                                  }, channels: .pressureOnly))
        guard let run = StrokeGeometry.splitStrokeRuns(parent.samples, removing: [2.5...3.5]).first else {
            return XCTFail("Setup: cutting the middle out should leave a head run")
        }
        var piece = parent
        piece.id = UUID()
        piece.samples = parent.samples.replacingSamples(run.samples)
        piece.lattice = DabLattice(samples: parent.samples, parameters: run.parameters)

        // **Both operands of both assertions reach the in-memory original**, and that is deliberate
        // rather than incidental. Comparing a decode against another decode is tautological under a
        // format that is a fixed point — a `DabLattice.encode` that dropped every pressure to 1 would
        // satisfy it, and every reloaded cut stroke would come back untapered.
        let decoded = try JSONDecoder().decode(VectorStroke.self,
                                               from: try JSONEncoder().encode(piece))
        XCTAssertEqual(decoded.lattice, piece.lattice, "The lattice must round-trip intact")
        let before = try XCTUnwrap(try renderedBytes(VectorCanvas(size: Self.canvasSize, elements: [.stroke(piece)])),
                                   "Setup: the saved piece must render")
        let after = try XCTUnwrap(try renderedBytes(VectorCanvas(size: Self.canvasSize, elements: [.stroke(decoded)])),
                                  "Setup: the reloaded piece must render")
        XCTAssertEqual(after, before,
                       "A reloaded piece must render exactly as the one that was saved")

        let plain = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(parent)) as? [String: Any]
        XCTAssertNil(plain?["lattice"],
                     "A stroke that is nobody's piece writes no lattice key")
        XCTAssertNil(try JSONDecoder().decode(VectorStroke.self, from: try JSONEncoder().encode(parent)).lattice,
                     "…and decodes back without one")
    }

    // MARK: - Display list: eraser z-order semantics

    /// "The eraser lowers the alpha of everything beneath it" — fills included, which three parallel
    /// arrays could never express because strokes were always drawn last but erasing was a *destructive*
    /// sample edit that never touched a fill.
    func testEraseStrokeAfterAFillRemovesAlphaFromThatFill() throws {
        let canvas = VectorCanvas(size: Self.canvasSize,
                                  elements: [.fill(opaqueFill(CodableColor(red: 1, green: 0, blue: 0, alpha: 1))),
                                             .stroke(centreStroke(CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                                                                  composite: .erase))])
        guard let pixels = rgbaPixels(of: (try XCTUnwrap(canvas.render())), width: Self.canvasSide, height: Self.canvasSide) else {
            return XCTFail("Could not read back the rendered vector canvas")
        }
        XCTAssertEqual(alpha(pixels, x: 32, y: 32), 0, accuracy: 0.02,
                       "The erase stroke should punch through the fill beneath it, not just through other strokes")
        XCTAssertEqual(alpha(pixels, x: 4, y: 4), 1, accuracy: 0.02,
                       "Away from the eraser the fill is untouched")
    }

    /// The bug this whole refactor exists to prevent. With erasers pinned to the end of a fixed render
    /// order, a stroke drawn *after* an erase would be eaten by it. Position in the display list is what
    /// decides, and it has to decide in both directions.
    func testStrokeDrawnAfterAnEraseElementIsNotEatenByIt() throws {
        let blue = CodableColor(red: 0, green: 0, blue: 1, alpha: 1)
        let eraser = centreStroke(CodableColor(red: 0, green: 0, blue: 0, alpha: 1), composite: .erase)
        let fill = opaqueFill(CodableColor(red: 1, green: 0, blue: 0, alpha: 1))

        let strokeAfter = VectorCanvas(size: Self.canvasSize,
                                       elements: [.fill(fill), .stroke(eraser), .stroke(centreStroke(blue))])
        guard let pixels = rgbaPixels(of: (try XCTUnwrap(strokeAfter.render())), width: Self.canvasSide, height: Self.canvasSide) else {
            return XCTFail("Could not read back the rendered vector canvas")
        }
        XCTAssertEqual(alpha(pixels, x: 32, y: 32), 1, accuracy: 0.02,
                       "A stroke later in the display list than the erase element must survive it")
        let (r, _, b) = rgb(pixels, x: 32, y: 32)
        XCTAssertGreaterThan(b, 0.8, "…and it must be the stroke's own colour")
        XCTAssertLessThan(r, 0.2)

        // The mirror image: same three elements, eraser last, and now the stroke *is* erased. Same
        // content, different z-order, opposite result — which is the point.
        let strokeBefore = VectorCanvas(size: Self.canvasSize,
                                        elements: [.fill(fill), .stroke(centreStroke(blue)), .stroke(eraser)])
        XCTAssertEqual(try alphaAtCentre(strokeBefore) ?? -1, 0, accuracy: 0.02,
                       "An erase element after the stroke removes it, so order is genuinely what decides")
    }

    /// Group boundaries. An `.erase` element ends the current paint run, and the next run has to get its
    /// own transparency layer if it needs one — otherwise a non-normal brush drawn after an erase would
    /// start blending with the fill beneath it, the exact regression
    /// `testVectorMultiplyStrokeDoesNotBlendWithTheFillBeneathIt` pins for the simple case.
    func testANonNormalRunAfterAnEraseElementIsStillIsolated() throws {
        // The eraser sits in a corner so it doesn't overlap the assertion point.
        var eraser = centreStroke(CodableColor(red: 0, green: 0, blue: 0, alpha: 1), composite: .erase)
        eraser.samples = [VectorSample(x: 4, y: 4, pressure: 1), VectorSample(x: 4, y: 4, pressure: 1)]
        let canvas = VectorCanvas(size: Self.canvasSize,
                                  elements: [.fill(opaqueFill(CodableColor(red: 1, green: 0, blue: 0, alpha: 1))),
                                             .stroke(eraser),
                                             .stroke(centreStroke(CodableColor(red: 0, green: 1, blue: 0, alpha: 1),
                                                                  blendMode: .multiply))])
        guard let pixels = rgbaPixels(of: (try XCTUnwrap(canvas.render())), width: Self.canvasSide, height: Self.canvasSide) else {
            return XCTFail("Could not read back the rendered vector canvas")
        }
        let (r, g, b) = rgb(pixels, x: 32, y: 32)
        XCTAssertGreaterThan(g, 0.8, "The multiply run after the erase element is still isolated, so it stays green")
        XCTAssertLessThan(r, 0.2, "A red component means the run blended with the fill beneath it")
        XCTAssertLessThan(b, 0.2)
        XCTAssertEqual(alpha(pixels, x: 4, y: 4), 0, accuracy: 0.02,
                       "…and the erase element still punched its own hole in the fill")
    }

    /// The cache must not leak one dab's alpha into the next. Stamping full alpha *after* a faint
    /// dab, at the same colour and hardness (so the second stamp is a cache hit), still has to paint
    /// fully opaque — a stale baked-in alpha would show up here as a faint second dab.
    func testStampCircleCacheHitDoesNotReuseThePreviousDabsAlpha() {
        let texture = RasterLayerTexture(size: CGSize(width: 64, height: 64))
        texture.stampCircle(at: CGPoint(x: 16, y: 32), radius: 8, color: .black, alpha: 0.1, hardness: 1)
        texture.stampCircle(at: CGPoint(x: 48, y: 32), radius: 8, color: .black, alpha: 1.0, hardness: 1)
        guard let pixels = rgbaPixels(of: texture) else {
            return XCTFail("Could not read back the stamped texture")
        }
        XCTAssertEqual(texture.dabGradientCacheHits, 1,
                       "Same colour and hardness: the second dab must be served from the cache, or this test isn't exercising the case it claims to")
        XCTAssertEqual(alpha(pixels, x: 16, y: 32), 0.1, accuracy: 0.02, "The faint dab stays faint")
        XCTAssertEqual(alpha(pixels, x: 48, y: 32), 1.0, accuracy: 0.02,
                       "The opaque dab must be opaque despite reusing the faint dab's cached gradient")
    }

    // MARK: - Real-size stamp preview (SizePreview.swift)
    //
    // The window that pops up beside a held size slider. Its whole reason to exist is that the
    // number on the slider is in *canvas* points and the mark the artist is about to judge is in
    // *screen* points, and the two differ by the canvas zoom — a 40-point brush at 0.3x is a
    // 12-point mark. Every assertion below is on `SizePreviewGeometry`/`SizePreviewVisibility`
    // rather than on the view, because `Views/SizePreviewWindow.swift` is not compiled into this
    // target and nothing inside it could be reached from here.

    /// The load-bearing one: the stamp is `size x zoom`, at every zoom the canvas offers.
    func testSizePreviewStampIsBrushSizeTimesCanvasScaleAcrossTheZoomRange() {
        let request = SizePreviewRequest(sliderID: "brushPanel.sizeSlider", tool: .brush, side: .leading)
        var profiles = ToolProfiles()
        profiles.eraser.size = 999
        for zoom in [CGFloat(0.125), 0.3, 0.5, 1, 2, 3, 4] {
            for brushSize in [CGFloat(1), 5, 40, 200] {
                profiles.brush.size = brushSize
                let size = profiles[request.tool].size
                let geometry = SizePreviewGeometry(toolSize: size, canvasScale: zoom)
                XCTAssertEqual(geometry.stampDiameter, brushSize * zoom, accuracy: 0.0001,
                               "A \(brushSize)-point brush at \(zoom)x must preview as \(brushSize * zoom) screen points, not \(brushSize)")
            }
        }
    }

    /// The eraser has its own profile, and the preview must read that one — its size and its opacity.
    func testSizePreviewStampReadsTheEraserProfileNotTheBrushs() {
        let eraser = SizePreviewRequest(sliderID: "eraserPanel.sizeSlider", tool: .eraser, side: .leading)
        let brush = SizePreviewRequest(sliderID: "brushPanel.sizeSlider", tool: .brush, side: .leading)
        var profiles = ToolProfiles()
        profiles.brush.size = 5
        profiles.brush.opacity = 1
        profiles.eraser.size = 20
        profiles.eraser.opacity = 0.4
        for zoom in [CGFloat(0.125), 0.5, 1, 2, 4] {
            let eraserGeometry = SizePreviewGeometry(toolSize: profiles[eraser.tool].size, canvasScale: zoom)
            XCTAssertEqual(eraserGeometry.stampDiameter, 20 * zoom, accuracy: 0.0001,
                           "The eraser preview must scale the eraser's size, not the brush's")
            let brushGeometry = SizePreviewGeometry(toolSize: profiles[brush.tool].size, canvasScale: zoom)
            XCTAssertEqual(brushGeometry.stampDiameter, 5 * zoom, accuracy: 0.0001,
                           "…and the brush preview the other way round")
        }
        XCTAssertEqual(profiles[eraser.tool].opacity, 0.4, accuracy: 0.0001)
        XCTAssertEqual(profiles[brush.tool].opacity, 1, accuracy: 0.0001)
    }

    /// **TODO (79)(b)'s pop-up percentage** reads the request's own tool — the eraser's own percent,
    /// never the brush's, and the other way round.
    func testSizePreviewSizePercentReadsTheRequestsOwnToolNotTheOther() {
        let eraser = SizePreviewRequest(sliderID: "eraserPanel.sizeSlider", tool: .eraser, side: .leading)
        let brush = SizePreviewRequest(sliderID: "brushPanel.sizeSlider", tool: .brush, side: .leading)
        let manager = CanvasFixture.manager()
        manager.canvasSize = CGSize(width: 100, height: 100)
        manager.toolProfiles.brush.size = 20
        manager.toolProfiles.eraser.size = 5
        XCTAssertEqual(manager.sizePercent(of: eraser.tool), 0.05, accuracy: 0.0001)
        XCTAssertEqual(manager.sizePercent(of: brush.tool), 0.2, accuracy: 0.0001)
    }

    /// **`SizePreviewPercentFormat` is the one place either the rail's Opacity caption or the Size
    /// pop-up rounds a fraction** — TODO (79)(b). Below 1% keeps a decimal so it never reads as "the
    /// tool has no size at all"; everywhere else is a whole number.
    func testSizePreviewPercentFormatKeepsADecimalOnlyBelowOnePercent() {
        XCTAssertEqual(SizePreviewPercentFormat.string(for: 0), "0%")
        XCTAssertEqual(SizePreviewPercentFormat.string(for: 0.001), "0.1%", "0.1% of the reference extent")
        XCTAssertEqual(SizePreviewPercentFormat.string(for: 0.005), "0.5%")
        XCTAssertEqual(SizePreviewPercentFormat.string(for: 0.01), "1%", "exactly 1% has no decimal")
        XCTAssertEqual(SizePreviewPercentFormat.string(for: 0.2), "20%")
        XCTAssertEqual(SizePreviewPercentFormat.string(for: 1), "100%")
    }

    /// Past the ceiling the window stops growing and the stamp is **not** scaled down to fit —
    /// scaling to fit would destroy the only thing the preview communicates, so it is clipped
    /// instead, and `isClipped` is what tells the view to make the crop look deliberate.
    func testSizePreviewWindowStopsGrowingButTheStampStaysRealSize() {
        let max = SizePreviewGeometry.maximumWindowSide

        let fits = SizePreviewGeometry(toolSize: 40, canvasScale: 1)
        XCTAssertEqual(fits.windowSide, 40 + 2 * SizePreviewGeometry.margin, accuracy: 0.0001,
                       "A stamp that fits gets a window sized to it plus its margins")
        XCTAssertFalse(fits.isClipped)

        for zoom in [CGFloat(2), 4] {
            let huge = SizePreviewGeometry(toolSize: 200, canvasScale: zoom)
            XCTAssertEqual(huge.windowSide, max, accuracy: 0.0001,
                           "The window must stop at its maximum instead of growing to \(200 * zoom)")
            XCTAssertEqual(huge.stampDiameter, 200 * zoom, accuracy: 0.0001,
                           "…and the stamp must still be drawn at real size, not shrunk to fit the window")
            XCTAssertTrue(huge.isClipped, "…and must say so, so the crop reads as deliberate")
        }
    }

    /// …and the other end: a hairline brush at the lowest zoom still gets a window big enough to
    /// look at, without the stamp inside it being inflated to match.
    func testSizePreviewWindowHasAFloorSoATinyStampIsStillVisible() {
        let tiny = SizePreviewGeometry(toolSize: 1, canvasScale: 0.125)
        XCTAssertEqual(tiny.windowSide, SizePreviewGeometry.minimumWindowSide, accuracy: 0.0001)
        XCTAssertEqual(tiny.stampDiameter, 0.125, accuracy: 0.0001,
                       "The floor is on the window, never on the stamp")
        XCTAssertFalse(tiny.isClipped)
    }

    // MARK: Visibility

    /// Down shows, lift hides. The owner asked for touch-down specifically, which is why the view
    /// layer feeds this from a `@GestureState`-backed touch tracker (`View.trackingTouch`,
    /// `minimumDistance: 0`) rather than from `Slider.onEditingChanged` alone — see
    /// `SizePreviewVisibility`'s own doc comment for TODO (79)(c), the bug that mattered to.
    func testSizePreviewShowsOnTouchDownAndHidesOnLift() {
        let request = SizePreviewRequest(sliderID: "sideToolbar.brushSizeSlider", tool: .brush, side: .above)
        var visibility = SizePreviewVisibility()
        XCTAssertFalse(visibility.isVisible, "Nothing is showing before anything is touched")

        visibility.editingChanged(true, for: request)
        XCTAssertTrue(visibility.isVisible, "Touch-down alone must raise it, with no drag at all")
        XCTAssertEqual(visibility.tool, .brush)

        visibility.editingChanged(false, for: request)
        XCTAssertFalse(visibility.isVisible, "Lift must lower it")
    }

    /// Dragging the slider is the whole point of holding it, so a value change in between must not
    /// dismiss the window the press just raised.
    func testSizePreviewSurvivesAValueChangeWhileTheSliderIsHeld() {
        let request = SizePreviewRequest(sliderID: "brushPanel.sizeSlider", tool: .brush, side: .leading)
        var visibility = SizePreviewVisibility()
        visibility.editingChanged(true, for: request)

        // What a drag does: the binding writes a new size, and `onEditingChanged` is not called
        // again — except that SwiftUI is free to re-assert `true`, which must also be harmless.
        for newSize in [CGFloat(9), 24, 61, 200] {
            visibility.editingChanged(true, for: request)
            XCTAssertTrue(visibility.isVisible, "Still held at size \(newSize)")
            XCTAssertEqual(SizePreviewGeometry(toolSize: newSize, canvasScale: 0.5).stampDiameter,
                           newSize * 0.5, accuracy: 0.0001,
                           "…and following the new value")
        }

        visibility.editingChanged(false, for: request)
        XCTAssertFalse(visibility.isVisible)
    }

    /// Two size sliders drive the same `brushSize` — the rail's and the panel's — so a lift has to
    /// name which one it came from or a stale one could dismiss the other's preview.
    func testSizePreviewIgnoresALiftFromADifferentSlider() {
        let rail = SizePreviewRequest(sliderID: "sideToolbar.brushSizeSlider", tool: .brush, side: .above)
        let panel = SizePreviewRequest(sliderID: "brushPanel.sizeSlider", tool: .brush, side: .leading)
        var visibility = SizePreviewVisibility()

        visibility.editingChanged(true, for: rail)
        visibility.editingChanged(false, for: panel)
        XCTAssertTrue(visibility.isVisible, "The panel's lift must not lower the rail's preview")
        XCTAssertEqual(visibility.active?.sliderID, rail.sliderID)

        visibility.editingChanged(false, for: rail)
        XCTAssertFalse(visibility.isVisible)
    }

    /// **TODO (79)(c): the state machine's own half of the fix, and why it needed no change here.**
    /// The stuck-indicator bug was never in `SizePreviewVisibility` — `editingChanged(false, for:)`
    /// has always cleared `active` unconditionally — it was that nothing reliably *called* it when a
    /// Pencil stroke on the canvas interrupted a held rail slider, because the old touch tracker
    /// (`DragGesture.onEnded` plus `Slider.onEditingChanged`, both requiring UIKit to deliver this
    /// view's own end-of-touch) simply never fired. The fix replaced that tracker with a
    /// `@GestureState`, which SwiftUI resets whether the gesture it backs ends cleanly or is cut off
    /// from underneath — so from *this* type's point of view a cancellation and a clean lift are the
    /// same call. This pins that a bare `false`, with no drag and no repeated `true` first, is
    /// sufficient on its own: the shape a cancellation collapses to. (The tracker itself lives in
    /// `SizePreviewWindow.swift`, a `View` file this target does not compile, so the fix's other half
    /// is provable only by driving the app — see `BrushSizeSliderUITests` and its own report.)
    func testSizePreviewClearsOnABareFalseWithNoPrecedingDragOrRepeatedTrue() {
        let request = SizePreviewRequest(sliderID: "sideToolbar.brushSizeSlider", tool: .brush, side: .above)
        var visibility = SizePreviewVisibility()
        visibility.editingChanged(true, for: request)
        XCTAssertTrue(visibility.isVisible, "PREMISE: raised")

        visibility.editingChanged(false, for: request)
        XCTAssertFalse(visibility.isVisible,
                       "a single false must clear it — a cancellation and a clean lift report the same call")
    }

    // MARK: Placement

    /// The rail's slider is vertical and the hand travels its whole length, so the window goes
    /// *above* it — and gets clamped back onto the screen, since a 176-point window centred on a
    /// 64-point rail hangs off the leading edge.
    func testSizePreviewWindowSitsAboveARailSliderAndInsideTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let slider = CGRect(x: 12, y: 300, width: 56, height: 150)
        let side: CGFloat = 176
        let origin = SizePreviewGeometry.windowOrigin(sliderFrame: slider, side: .above,
                                                      windowSide: side, within: screen)
        XCTAssertEqual(origin.y, slider.minY - SizePreviewGeometry.gap - side, accuracy: 0.0001,
                       "Clear above the track, where a hand on the track cannot be")
        XCTAssertGreaterThanOrEqual(origin.x, screen.minX + SizePreviewGeometry.screenInset,
                                    "…and pulled back onto the screen rather than half off it")
        XCTAssertLessThanOrEqual(origin.x + side, screen.maxX - SizePreviewGeometry.screenInset)
    }

    /// The panel's slider is horizontal inside a 300-point dropdown pinned to the trailing edge, so
    /// the window goes past its leading edge — outside the bounds the hand is inside.
    func testSizePreviewWindowSitsLeadingOfAPanelSlider() {
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let slider = CGRect(x: 736, y: 200, width: 276, height: 30)
        let side: CGFloat = 120
        let origin = SizePreviewGeometry.windowOrigin(sliderFrame: slider, side: .leading,
                                                      windowSide: side, within: screen)
        XCTAssertEqual(origin.x, slider.minX - SizePreviewGeometry.gap - side, accuracy: 0.0001)
        XCTAssertLessThan(origin.x + side, slider.minX, "Never on top of the panel it belongs to")
        XCTAssertEqual(origin.y + side / 2, slider.midY, accuracy: 0.0001, "Level with the row")
    }

    // MARK: The stamp itself

    /// Not a grey disc: the preview goes through `BrushStamper.stampDab`, so what comes back is the
    /// real brush at the real size. Rendered at 4x zoom and read back in pixels — at 1x a point 15
    /// away from a 10-point brush's centre would be blank, and here it must be inked.
    func testSizePreviewStampRendersARealDabAtItsRealScreenSize() {
        let brush = Brush(name: "Preview", tip: .round, size: 10, opacity: 1, dab: BrushDabSettings(spacing: 0.1, hardness: 1), stroke: BrushStrokeSettings(stabilization: 0))
        let geometry = SizePreviewGeometry(toolSize: 10, canvasScale: 4)
        XCTAssertEqual(geometry.stampDiameter, 40, accuracy: 0.0001)

        let image = SizePreviewStampRenderer.stampImage(geometry: geometry, brush: brush, tool: .brush,
                                                        color: .black, opacity: 1)
        guard let cg = image.cgImage,
              let pixels = rgbaPixels(of: image, width: cg.width, height: cg.height) else {
            return XCTFail("Could not read back the preview stamp")
        }
        let scale = CGFloat(cg.width) / geometry.windowSide
        let centre = cg.width / 2

        XCTAssertEqual(alpha(pixels, x: centre, y: centre), 1, accuracy: 0.05,
                       "The dab's own centre is solid ink")
        XCTAssertEqual(alpha(pixels, x: centre + Int(15 * scale), y: centre), 1, accuracy: 0.1,
                       "15 points out is inside a 40-point stamp — this is the whole zoom claim")
        XCTAssertEqual(alpha(pixels, x: centre + Int(24 * scale), y: centre), 0, accuracy: 0.05,
                       "…and 24 points out is past its 20-point radius")
    }

    /// The eraser preview shows a removal, not eraser-coloured ink: the dab is composited
    /// `.destinationOut` through a patch of ink, so it comes back as a hole.
    func testSizePreviewEraserStampPunchesAHoleRatherThanPainting() {
        let brush = Brush(name: "Preview", tip: .round, size: 10, opacity: 1, dab: BrushDabSettings(spacing: 0.1, hardness: 1), stroke: BrushStrokeSettings(stabilization: 0))
        let geometry = SizePreviewGeometry(toolSize: 10, canvasScale: 2)
        let image = SizePreviewStampRenderer.stampImage(geometry: geometry, brush: brush, tool: .eraser,
                                                        color: .black, opacity: 1)
        guard let cg = image.cgImage,
              let pixels = rgbaPixels(of: image, width: cg.width, height: cg.height) else {
            return XCTFail("Could not read back the preview stamp")
        }
        let centre = cg.width / 2
        XCTAssertEqual(alpha(pixels, x: centre, y: centre), 0, accuracy: 0.05,
                       "Where the eraser lands there is nothing left")
        XCTAssertEqual(alpha(pixels, x: 1, y: 1), 1, accuracy: 0.05,
                       "…and outside it the ink patch it was cut from is untouched")
    }

    // MARK: The live canvas scale

    /// Silent unless a preview is up (the scale changes every frame of a pinch and this is pushed
    /// from a path that runs inside `updateUIView`), and up to date the moment one opens.
    func testCanvasDisplayScaleOnlyPublishesWhileAPreviewIsUp() {
        let scale = CanvasDisplayScale()
        scale.record(3)
        XCTAssertEqual(scale.scale, 1, accuracy: 0.0001, "Nobody is looking, so nothing is published")
        XCTAssertEqual(scale.latest, 3, accuracy: 0.0001, "…but the value is kept")

        scale.beginPublishing()
        XCTAssertEqual(scale.scale, 3, accuracy: 0.0001, "Opening a preview catches up to the canvas")

        scale.record(0.5)
        XCTAssertEqual(scale.scale, 0.5, accuracy: 0.0001, "…and then tracks it live, so a pinch resizes the stamp")

        scale.endPublishing()
        scale.record(9)
        XCTAssertEqual(scale.scale, 0.5, accuracy: 0.0001, "Silent again after the lift")
        XCTAssertEqual(scale.latest, 9, accuracy: 0.0001)
    }

    /// A degenerate transform must not poison the preview's arithmetic.
    func testCanvasDisplayScaleRejectsNonPositiveAndNonFiniteScales() {
        let scale = CanvasDisplayScale()
        scale.beginPublishing()
        scale.record(2)
        scale.record(0)
        scale.record(-1)
        scale.record(.nan)
        scale.record(.infinity)
        XCTAssertEqual(scale.scale, 2, accuracy: 0.0001)
    }

    // MARK: - StrokeScratch: the live stroke is bounded by the stroke, not by the canvas

    /// **The 16k crash, as arithmetic.** A 16383² canvas is 268 million pixels — 1 GiB of RGBA —
    /// and the live stroke used to open one of those per gesture, materialise its context on the
    /// first dab and re-image it per touch-move. A stroke covering a 100×100 patch has no business
    /// touching more than a few hundred thousand pixels, and that is what this asserts: the window
    /// holds the stroke's own dirty rect plus its growth margin, three orders of magnitude below the
    /// canvas.
    ///
    /// This is the test that goes red if the scratch is ever sized to `canvasSize` again — which is
    /// the single line the whole defect was.
    func testAStrokeOnA16kCanvasHoldsAWindowRoundTheStrokeAndNotACanvas() {
        let canvas = CGSize(width: 16383, height: 16383)
        let scratch = StrokeScratch(canvasSize: canvas, role: .additive)
        for x in stride(from: CGFloat(8000), through: 8100, by: 4) {
            scratch.stampCircle(at: CGPoint(x: x, y: 8000), radius: 6, color: .black,
                                alpha: 1, hardness: 1, blendMode: .normal)
        }
        guard let dirty = scratch.dirtyRect else {
            return XCTFail("Dabs were stamped, so the scratch has a dirty rect")
        }
        XCTAssertEqual(dirty, CGRect(x: 7994, y: 7994, width: 112, height: 12),
                       "The dirty rect is the union of the dabs, in canvas points")
        XCTAssertTrue(scratch.windowRect.contains(dirty),
                      "Every dab has to be inside the window it was stamped into")
        let canvasPixels = 16383 * 16383
        XCTAssertLessThan(scratch.windowPixelCount, canvasPixels / 1000,
                          "A 100-point stroke may not hold a canvas. Window is "
                          + "\(scratch.windowRect) = \(scratch.windowPixelCount) px against "
                          + "\(canvasPixels) px of canvas")
    }

    /// A gesture that never moves — a tap that lays one dab, or one that lays none at all — must not
    /// allocate on the promise of a stroke that may never come. Touch-down used to open the canvas
    /// buffer before the first dab was drawn.
    func testAScratchAllocatesNothingUntilTheFirstDab() {
        let scratch = StrokeScratch(canvasSize: CGSize(width: 16383, height: 16383), role: .additive)
        XCTAssertEqual(scratch.windowPixelCount, 0)
        XCTAssertNil(scratch.image)
        XCTAssertNil(scratch.dirtyRect)
    }

    /// **The sharpest form of "not proportional to canvas area": the same stroke gets the same
    /// window whatever canvas it is drawn on.** Nothing in the window's size may read `canvasSize`
    /// except the clamp at the edges, so a stroke placed well inside both canvases must produce
    /// windows that are equal — not merely both small.
    ///
    /// A ratio against the ink would be the obvious assertion and is a much weaker one: it passes
    /// for any implementation that happens to be generous, and its number moves with where the
    /// growth margin lands. Equality does not.
    func testTheWindowIsTheSameOnA4kCanvasAndOnA16kOne() {
        func window(onCanvasOfSide side: CGFloat) -> CGRect {
            let scratch = StrokeScratch(canvasSize: CGSize(width: side, height: side), role: .additive)
            for x in stride(from: CGFloat(900), through: 1100, by: 5) {
                scratch.stampCircle(at: CGPoint(x: x, y: 1000), radius: 6, color: .black,
                                    alpha: 1, hardness: 1, blendMode: .normal)
            }
            return scratch.windowRect
        }
        let small = window(onCanvasOfSide: 4096)
        let large = window(onCanvasOfSide: 16383)
        XCTAssertEqual(small, large,
                       "The window follows the stroke, so a canvas sixteen times the area must not "
                       + "change it by a pixel")
        XCTAssertFalse(small.isNull)
    }

    /// **A window's origin sits on the mip grid, however the stroke wanders.** The held picture and the
    /// base are minified through mip chains built over their own origins, so an origin off the grid
    /// filters the same ink to a different edge (`StrokeScratch.mipGrid`). A stroke started and grown
    /// at odd pixels, left and up, has the window re-placed at every growth.
    func testTheScratchWindowOriginStaysOnTheMipGrid() {
        let scratch = StrokeScratch(canvasSize: CGSize(width: 2048, height: 2048), role: .additive)
        for step in 0..<120 {
            let point = CGPoint(x: 1501 - CGFloat(step) * 7, y: 1203 - CGFloat(step) * 5)
            scratch.stampCircle(at: point, radius: 5, color: .black, alpha: 1, hardness: 1, blendMode: .normal)
            let window = scratch.windowRect
            XCTAssertEqual(window.minX.truncatingRemainder(dividingBy: StrokeScratch.mipGrid), 0,
                           "the window \(window) starts off the mip grid after dab \(step)")
            XCTAssertEqual(window.minY.truncatingRemainder(dividingBy: StrokeScratch.mipGrid), 0,
                           "the window \(window) starts off the mip grid after dab \(step)")
        }
        XCTAssertTrue(scratch.windowRect.contains(scratch.dirtyRect ?? .null),
                      "and every dab is still inside the window it was stamped into")
    }

    /// **A straight line gets a band, not a square.** The window used to outset *both* axes by half
    /// its own **longer** side, so the first growth squared the box and every growth after doubled
    /// it in both directions whatever shape the stroke was. MEASURED on the owner's iPad 9 at
    /// 16383²: one screen inch of pen travel held an 8617×8611 window — 283.1 MB — for a stroke
    /// whose own bounding box was 54 KB, against a 183.7 MB compositor budget (BUGS.md and
    /// PERFORMANCE.md §9 item 1, both 2026-09-02).
    ///
    /// The fixture is that gesture in miniature: 1212 points of travel, 12 points thick, well inside
    /// an 8192² canvas so the canvas clamp plays no part in the answer. Under the per-axis rule the
    /// window is 4576×140; under the max-of-both-axes rule it is 4576×4564, and **both assertions
    /// below fail on that number** — the first by 4564 against a bound of 268, the second by 20.9 M
    /// pixels against 1.36 M. Reverting the expression in `StrokeScratch.window(containing:)` is
    /// what this test is for, so it asserts the *shape* rather than an exact size: the growth
    /// margin's arithmetic may legitimately be re-tuned, and a band that is still a band should
    /// survive that.
    func testAStraightStrokeGetsABandAndNotASquare() {
        let scratch = StrokeScratch(canvasSize: CGSize(width: 8192, height: 8192), role: .additive)
        for x in stride(from: CGFloat(3000), through: 4200, by: 4) {
            scratch.stampCircle(at: CGPoint(x: x, y: 4000), radius: 6, color: .black,
                                alpha: 1, hardness: 1, blendMode: .normal)
        }
        guard let dirty = scratch.dirtyRect else {
            return XCTFail("Dabs were stamped, so the scratch has a dirty rect")
        }
        XCTAssertEqual(dirty, CGRect(x: 2994, y: 3994, width: 1212, height: 12),
                       "The ink is a long thin band, which is the whole premise of the test")
        XCTAssertTrue(scratch.windowRect.contains(dirty),
                      "Every dab has to be inside the window it was stamped into")

        // The axis the stroke never left keeps the extent the first dab gave it, plus at most the
        // couple of `minimumPad` outsets a wobble at the ends could have bought.
        XCTAssertLessThan(scratch.windowRect.height, dirty.height + 4 * 64,
                          "The stroke never moved vertically, so the window may not have grown "
                          + "vertically. Window is \(scratch.windowRect) round ink of \(dirty)")
        // And the area follows the ink's own band rather than the square of the stroke's length.
        let band = Int(dirty.width) * (Int(dirty.height) + 128)
        XCTAssertLessThan(scratch.windowPixelCount, band * 8,
                          "A window round a 1212×12 stroke may not cost the square of its length. "
                          + "Window is \(scratch.windowRect) = \(scratch.windowPixelCount) px "
                          + "against \(band) px of banded ink")
    }

    /// The case the per-axis rule has to get right and the one BUGS.md flags as the thing to check:
    /// a stroke that runs along one axis and then turns ninety degrees. The union carries the turn,
    /// so the second axis now grows geometrically from *its* own extent — several reallocations,
    /// each of them asymmetric, each copying the old window into a new one that is bigger in one
    /// direction only. That is the intended behaviour rather than a regression to the square, and
    /// what has to be proved about it is not its size but that it loses nothing: the commit must
    /// still be byte-for-byte what stamping into the cel would have been.
    func testAStrokeThatTurnsThroughNinetyDegreesCommitsExactly() throws {
        let size = CGSize(width: 512, height: 512)
        let direct = RasterLayerTexture(size: size)
        let viaScratch = RasterLayerTexture(size: size)
        let scratch = StrokeScratch(canvasSize: size, role: .additive)

        var dabs: [CGPoint] = []
        for x in stride(from: CGFloat(100), through: 400, by: 6) { dabs.append(CGPoint(x: x, y: 150)) }
        for y in stride(from: CGFloat(150), through: 400, by: 6) { dabs.append(CGPoint(x: 400, y: y)) }
        for point in dabs {
            direct.stampCircle(at: point, radius: 7, color: .black, alpha: 0.8, hardness: 0.9)
            scratch.stampCircle(at: point, radius: 7, color: .black, alpha: 0.8, hardness: 0.9,
                                blendMode: .normal)
        }
        XCTAssertGreaterThan(scratch.windowRect.height, 250,
                            "The turn is what grows the second axis — if it did not, the fixture is "
                            + "not exercising the case")
        try scratch.commit(into: viaScratch).get()

        assertPixelsMatch(viaScratch, direct,
                          "A stroke that turns must carry every dab through every asymmetric "
                          + "reallocation the turn causes")
    }

    /// **A dab that lands where the pixels cannot go is dropped, not chased.** Off-canvas ink is
    /// storable nowhere and displayable nowhere, so growing the window to reach it would be a
    /// straight loss — and on a stroke flicked past the edge it would be a large one.
    func testADabEntirelyOffTheCanvasGrowsNothing() {
        let scratch = StrokeScratch(canvasSize: CGSize(width: 512, height: 512), role: .additive)
        scratch.stampCircle(at: CGPoint(x: 5000, y: 5000), radius: 8, color: .black,
                            alpha: 1, hardness: 1, blendMode: .normal)
        XCTAssertEqual(scratch.windowPixelCount, 0)
        XCTAssertNil(scratch.image)
    }

    /// **A dab pressed against a clamped canvas edge must not force the window to keep regrowing.**
    /// `window(containing:)`'s fast path tested `windowRect.contains(rect)` against the dab's *raw*
    /// bounding box, but `windowRect` is always clamped to the canvas — so a dab whose circle pokes
    /// past the edge (even though everything it can actually paint is already inside the window)
    /// could never satisfy that test, and every such dab took the rebuild path instead of reusing
    /// the window it already had. The rebuild path is worse than merely wasteful here: it still uses
    /// the unclamped `rect` to compute `wanted`, so `wanted` also pokes past the canvas on every
    /// call, `pad` keeps seeing `wanted > held`, and the window creeps wider and wider — from tens of
    /// points to the whole canvas — purely from dabs that never put ink anywhere the window didn't
    /// already cover.
    func testADabStraddlingAClampedEdgeDoesNotRegrowTheWindowForever() {
        let scratch = StrokeScratch(canvasSize: CGSize(width: 512, height: 512), role: .additive)
        // Pressed against the left edge: the dab's own circle (x in [-4, 8]) pokes past x = 0, but
        // everything it can actually paint (x in [0, 8]) is on-canvas from the very first dab on.
        for _ in 0..<20 {
            scratch.stampCircle(at: CGPoint(x: 2, y: 256), radius: 6, color: .black, alpha: 1,
                                hardness: 1, blendMode: .normal)
        }
        XCTAssertLessThan(scratch.windowRect.width, 256,
                          "Twenty dabs at the same point must not regrow a window whose ink never "
                          + "moved past x = 8. Window is \(scratch.windowRect)")
    }

    /// **The window's pixels have to be the cel's pixels.** A paint stroke stamped into an
    /// `.additive` scratch and committed must land where the same dabs stamped straight into the
    /// texture would have — that equality is the whole licence for the live stroke to stop touching
    /// the cel, and it holds because the window's origin is integral (so the dab's sub-pixel phase is
    /// unchanged) and source-over is associative (so compositing the window over what is already
    /// there is the same as having stamped into it).
    ///
    /// **To within `assertPixelsMatch`'s two bytes, not byte-for-byte**, which is what this comment
    /// claimed and what the code has never asserted: all three callers take the default
    /// `tolerance: 2`, and that helper's own doc explains why (compositing into an 8-bit scratch and
    /// then over the layer rounds twice where stamping straight in rounds once). The slack is bounded
    /// and does not grow with the stroke; a geometry mistake is not bounded like that.
    func testAnAdditiveScratchCommitsExactlyWhatDirectStampingWouldHave() throws {
        let size = CGSize(width: 256, height: 256)
        let dabs: [(CGPoint, CGFloat)] = [(CGPoint(x: 90, y: 100), 12), (CGPoint(x: 104, y: 108), 14),
                                          (CGPoint(x: 120, y: 116), 10), (CGPoint(x: 133, y: 130), 16)]

        let direct = RasterLayerTexture(size: size)
        // Existing ink underneath, so the commit has something to composite *over* — the case a
        // `.copy` of the window would silently destroy.
        direct.stampCircle(at: CGPoint(x: 110, y: 110), radius: 40, color: .red, alpha: 0.6, hardness: 1)
        let viaScratch = RasterLayerTexture(size: size)
        viaScratch.stampCircle(at: CGPoint(x: 110, y: 110), radius: 40, color: .red, alpha: 0.6, hardness: 1)

        let scratch = StrokeScratch(canvasSize: size, role: .additive)
        for (point, radius) in dabs {
            direct.stampCircle(at: point, radius: radius, color: .blue, alpha: 0.5, hardness: 0.8)
            scratch.stampCircle(at: point, radius: radius, color: .blue, alpha: 0.5, hardness: 0.8,
                                blendMode: .normal)
        }
        try scratch.commit(into: viaScratch).get()

        assertPixelsMatch(viaScratch, direct,
                          "A paint stroke through the window must land the pixels stamping "
                          + "straight into the cel would have")
    }

    /// **Erasing a tier that has no bitmap commits nothing to the cel.** Its bounded coverage window
    /// is useful evidence that the stroke happened; writing that transparency into the cel would
    /// materialise the canvas-sized context this change avoids — 1 GiB at 16383², for a no-op.
    func testAnEraserOnABlankTierLeavesItBlankAndUnallocated() throws {
        let raster = RasterLayerTexture(size: CGSize(width: 16383, height: 16383))
        XCTAssertFalse(raster.hasContent)
        let blankBackdrop = try raster.renderIfNonEmpty().get()
        XCTAssertNil(blankBackdrop, "A blank raster tier has no backdrop picture")
        let scratch = StrokeScratch(canvasSize: raster.size,
                                    role: .subtractive(backdrop: nil))
        for x in stride(from: CGFloat(8000), through: 8060, by: 6) {
            scratch.stampCircle(at: CGPoint(x: x, y: 8000), radius: 10, color: .black, alpha: 1,
                                hardness: 1, blendMode: .normal)
        }
        XCTAssertFalse(scratch.windowRect.isNull, "Coverage dabs allocate their bounded stroke window")
        XCTAssertLessThan(scratch.windowPixelCount, 16383 * 16383,
                          "An erase over nothing must not allocate a canvas-sized window")
        XCTAssertNoThrow(try scratch.commit(into: raster).get())
        XCTAssertFalse(raster.hasContent,
                       "An erase over nothing must not be the thing that opens the canvas buffer")
        XCTAssertNil(try raster.renderIfNonEmpty().get(), "The erased blank tier remains image-free")
    }

    /// A blank tier has no image, rather than a canvas-sized sheet of transparency. `handleBegin`
    /// used to take one of those as its pre-stroke snapshot and memoize it, so the first touch on an
    /// empty raster cel cost a whole canvas before a single dab was visible.
    func testABlankTierRendersToNoImageAtAll() throws {
        let raster = RasterLayerTexture(size: CGSize(width: 16383, height: 16383))
        XCTAssertNil(try raster.renderIfNonEmpty().get(),
                     "Nothing has been drawn, so there is nothing to show and nothing to allocate")
        let painted = RasterLayerTexture(size: CGSize(width: 256, height: 256))
        painted.stampCircle(at: CGPoint(x: 100, y: 100), radius: 8, color: .black, alpha: 1, hardness: 1)
        try painted.lastMutationResult.get()
        XCTAssertNotNil(try painted.renderIfNonEmpty().get(), "…and one dab is enough to change the answer")
    }

    /// The selection clip, in the window instead of across the canvas: what the stroke put outside
    /// the path is dropped before the commit, so undo/redo only ever sees the clipped result.
    func testTheSelectionClipDropsWhatTheStrokePutOutsideThePath() throws {
        let size = CGSize(width: 256, height: 256)
        let raster = RasterLayerTexture(size: size)
        let scratch = StrokeScratch(canvasSize: size, role: .additive)
        scratch.stampCircle(at: CGPoint(x: 60, y: 128), radius: 12, color: .black, alpha: 1,
                            hardness: 1, blendMode: .normal)
        scratch.stampCircle(at: CGPoint(x: 200, y: 128), radius: 12, color: .black, alpha: 1,
                            hardness: 1, blendMode: .normal)
        scratch.clip(to: CGPath(rect: CGRect(x: 0, y: 0, width: 128, height: 256), transform: nil))
        try scratch.commit(into: raster).get()

        guard let pixels = rgbaPixels(of: raster) else {
            return XCTFail("Could not read back the committed texture")
        }
        XCTAssertEqual(alpha(pixels, x: 60, y: 128), 1, accuracy: 0.02,
                       "The dab inside the selection survives")
        XCTAssertEqual(alpha(pixels, x: 200, y: 128), 0, accuracy: 0.02,
                       "The dab outside it does not")
    }

    // MARK: - BRUSH.md §2.11 — Flow is what one stamp lays down, Opacity is what the stroke may reach

    /// **A stroke that crosses itself, as one stroke.** Along `y = 32`, sharply back to the top
    /// middle, then straight down through `x = 32` — so `(32, 32)` is covered by two passes of the
    /// same stroke and `(14, 32)` by one. Both corners turn through 135°, which `StrokePath.isCorner`
    /// takes as a crease, so both the horizontal and the vertical leg are straight chords and land on
    /// the probe points exactly.
    ///
    /// Every probe is on `y = 32` of a 64-tall canvas and the figure is symmetric about it, so
    /// nothing here can be an artefact of a y-flip in the read-back.
    private static func crossingStroke() -> StrokeSamples {
        StrokeSamples([VectorSample(x: 6, y: 32, pressure: 1),
                       VectorSample(x: 58, y: 32, pressure: 1),
                       VectorSample(x: 32, y: 6, pressure: 1),
                       VectorSample(x: 32, y: 58, pressure: 1)], channels: .pressureOnly)
    }

    /// A brush with no rows at all, so every dab lays down exactly `flow` and nothing about these
    /// tests depends on the matrix.
    private static func flatBrush(flow: Double, spacing: Double,
                                  blendMode: BrushBlendMode = .normal) -> Brush {
        Brush(name: "flow fixture", tip: .round, size: 8, opacity: 1,
              dab: BrushDabSettings(size: 1, flow: flow, spacing: spacing, hardness: 1),
              stroke: BrushStrokeSettings(stabilization: 0, blendMode: blendMode),
              modulations: BrushModulations())
    }

    /// The largest alpha in a square of side `2 · reach + 1` about `(x, y)` — used where a probe point
    /// need not land on a dab centre, so the assertion is about how much ink the stroke put down near
    /// there rather than about where the walk happened to place a dab.
    private func maxAlpha(_ pixels: (bytes: [UInt8], width: Int, height: Int),
                          around x: Int, _ y: Int, reach: Int = 5) -> CGFloat {
        var worst: CGFloat = 0
        for dy in -reach...reach where (0..<pixels.height).contains(y + dy) {
            for dx in -reach...reach where (0..<pixels.width).contains(x + dx) {
                worst = max(worst, alpha(pixels, x: x + dx, y: y + dy))
            }
        }
        return worst
    }

    /// **The ruling, stated as a pixel fact: a stroke reaches its opacity at a crossing and no
    /// further.** BRUSH.md §2.11 — *"Opacity caps what the whole stroke can reach however often it
    /// crosses itself"*.
    ///
    /// The two operands are two pixels of **one** stroke: the point two passes covered and a point one
    /// pass covered. Under the ruling they are the same number, because the cap is applied once to the
    /// whole walk. Under the arithmetic this stage replaced they are 0.4 and `1 - 0.6² = 0.64`, and the
    /// third assertion names that number so a regression cannot pass by making both pixels wrong
    /// together — which comparing them alone would allow.
    func testAStrokeThatCrossesItselfReachesItsOpacityAndNoFurther() {
        let texture = RasterLayerTexture(size: Self.canvasSize)
        // Dense spacing and full flow, so one pass alone already saturates the buffer's coverage:
        // that is what makes "the crossing is capped" a statement about the cap rather than about
        // how much ink two passes happen to lay.
        BrushStamper.stampStroke(into: texture, samples: Self.crossingStroke(),
                                 brush: Self.flatBrush(flow: 1, spacing: 0.15), color: .black,
                                 brushSize: 8, brushOpacity: 0.4, random: DabRandom(seed: 7))
        guard let pixels = rgbaPixels(of: texture) else {
            return XCTFail("Could not read back the stamped texture")
        }
        let crossed = alpha(pixels, x: 32, y: 32)
        let single = alpha(pixels, x: 14, y: 32)
        XCTAssertEqual(single, 0.4, accuracy: 0.02, "one pass at 40% opacity reads 40%")
        XCTAssertEqual(crossed, single, accuracy: 0.02,
                       "the crossing must read exactly what a single pass reads — that is the cap")
        XCTAssertLessThan(crossed, 0.5,
                          "and it must not be 1 - 0.6² = 0.64, which is what stamping the cap into "
                          + "every dab produced before §12 stage 8")
    }

    /// **Build-up still works, and opacity scales the finished stroke rather than each stamp.** The
    /// owner's ruling: *"Pressure drives flow, not a per-dab ceiling. A light pass is faint; go over it
    /// again and it darkens, up to the stroke's opacity and no further."*
    ///
    /// Wide spacing and a low flow, so a single pass genuinely does not saturate and the crossing has
    /// somewhere to darken to. The second half is the sharper assertion: halving the stroke's opacity
    /// must halve **every** pixel by the same factor, because opacity multiplies a finished coverage
    /// map. Folding it into each dab instead does not scale uniformly — it would leave the crossing
    /// proportionally darker than the single pass — so this cannot pass under the arithmetic it
    /// replaced.
    func testFlowBuildsUpWhereAStrokeCrossesItselfAndOpacityScalesTheWhole() {
        func render(opacity: Double) -> (bytes: [UInt8], width: Int, height: Int)? {
            let texture = RasterLayerTexture(size: Self.canvasSize)
            BrushStamper.stampStroke(into: texture, samples: Self.crossingStroke(),
                                     brush: Self.flatBrush(flow: 0.25, spacing: 0.4), color: .black,
                                     brushSize: 8, brushOpacity: opacity, random: DabRandom(seed: 7))
            return rgbaPixels(of: texture)
        }
        let cap = 0.3
        guard let full = render(opacity: 1), let capped = render(opacity: cap) else {
            return XCTFail("Could not read back the stamped textures")
        }
        let crossed = maxAlpha(full, around: 32, 32, reach: 3)
        let single = maxAlpha(full, around: 12, 32, reach: 3)
        XCTAssertGreaterThan(single, 0.3, "a single pass at flow 0.25 is faint but present")
        XCTAssertLessThan(single, 0.7, "…and one pass of a 25% flow is not a solid line")
        XCTAssertGreaterThan(crossed, single * 1.3,
                             "going over it again has to darken it — that is what flow is for")
        XCTAssertLessThan(crossed, 0.95, "…and the fixture still has headroom to darken into")

        // **Opacity scales a finished stroke, so it scales every pixel of it by the same factor.**
        // Folding the cap into each stamp instead cannot do that: `1 - (1 - o·f)ⁿ` is not
        // `o · (1 - (1 - f)ⁿ)` for n > 1, and the two diverge exactly where the ink built up. Asserted
        // over the whole canvas rather than at two probes, because the claim is about every pixel.
        var worst: (delta: CGFloat, x: Int, y: Int) = (0, -1, -1)
        for y in 0..<full.height {
            for x in 0..<full.width {
                let delta = abs(alpha(capped, x: x, y: y) - CGFloat(cap) * alpha(full, x: x, y: y))
                if delta > worst.delta { worst = (delta, x, y) }
            }
        }
        XCTAssertLessThanOrEqual(worst.delta, 2.0 / 255,
                                 "every pixel of the capped stroke must be \(cap) of the uncapped "
                                 + "one, to within a byte of quantisation — worst was "
                                 + "\(worst.delta * 255)/255 at (\(worst.x), \(worst.y))")
    }

    /// **A 50% eraser removes 50% wherever it goes, however often it crosses back over itself** — the
    /// owner's second ruling, on both tiers that erase.
    ///
    /// The `.full` tier is `stampStroke` with `isEraser`, which is what a vector cel replays and what
    /// the shape tool commits. The live tier is a `.subtractive` `StrokeScratch`, which is what the pen
    /// draws into on a raster layer and in the vector eraser's Mode 1; it is fed the dabs `stampStroke`
    /// itself would lay, `.normal`, exactly as `StrokeCanvasView.stampPath` feeds it.
    ///
    /// `1 - 0.5² = 0.75` removed — 25% of the ink left standing — is what punching each dab
    /// separately produced, and the assertions name it so a regression cannot pass by darkening both
    /// probes together.
    func testAnEraserAtHalfOpacityTakesAwayHalfOnBothTiers() throws {
        let eraser = Self.flatBrush(flow: 1, spacing: 0.15)
        let samples = Self.crossingStroke()

        func opaqueTexture() throws -> RasterLayerTexture {
            let texture = RasterLayerTexture(size: Self.canvasSize)
            texture.reset(toSource: try CanvasFixture.rasterSource(Self.solidImage(.black, size: Self.canvasSize)), strokeCount: 1)
            return texture
        }

        // The replay tier.
        let replayed = try opaqueTexture()
        BrushStamper.stampStroke(into: replayed, samples: samples, brush: eraser, color: .black,
                                 brushSize: 8, brushOpacity: 0.5, isEraser: true,
                                 random: DabRandom(seed: 7))

        // The live tier: the same dabs, into the window the pen erases into.
        let committed = try opaqueTexture()
        let scratch = StrokeScratch(canvasSize: Self.canvasSize,
                                    role: .subtractive(backdrop: CelContentPicture(size: Self.canvasSize,
                                        window: CGRect(origin: .zero, size: Self.canvasSize), backing: nil,
                                        patch: nil, ink: .rendered(try committed.renderToUIImage().get()))),
                                    opacity: 0.5)
        let walk = BrushStamper.bake(samples: samples, brush: eraser, color: .black, brushSize: 8,
                                     brushOpacity: 0.5, isEraser: true, random: DabRandom(seed: 7))
        XCTAssertEqual(walk.opacity, 0.5, "the bake carries the stroke's cap, not each dab's")
        XCTAssertEqual(walk.blendMode, .destinationOut, "…and the punch that cap is applied through")
        for dab in walk.dabs {
            guard case .round(let hardness) = dab.tip else { continue }
            scratch.stampCircle(at: dab.center, radius: dab.radius, color: dab.color,
                                alpha: dab.alpha, hardness: hardness, blendMode: dab.blendMode)
        }
        try scratch.commit(into: committed).get()

        for (tier, texture) in [("the replay tier", replayed), ("the live tier", committed)] {
            guard let pixels = rgbaPixels(of: texture) else {
                return XCTFail("Could not read back \(tier)")
            }
            let crossed = alpha(pixels, x: 32, y: 32)
            let single = alpha(pixels, x: 14, y: 32)
            XCTAssertEqual(single, 0.5, accuracy: 0.02,
                           "\(tier): a 50% eraser leaves half the ink where it passed once")
            XCTAssertEqual(crossed, single, accuracy: 0.02,
                           "\(tier): and exactly the same half where it crossed back over itself")
            XCTAssertGreaterThan(crossed, 0.35,
                                 "\(tier): 0.25 is what punching every dab separately left — "
                                 + "1 - 0.5² removed rather than 0.5")
        }
    }

    /// **Nothing is clipped by the merge, under a brush that throws its dabs as far as this engine
    /// allows.** The group opens its buffer over the union of the rectangles its dabs actually
    /// painted, so this is the assertion that the union is right: heavy `size` and `scatter`
    /// modulation puts dabs well off the centreline and at widely varying widths, and the same walk
    /// drawn with no group at all must produce the same picture.
    ///
    /// The two operands are the shipped `stampStroke` and its own dabs replayed one at a time — the
    /// bake, which is `stampStroke` into a collector. So the walk, the random field and every dab's
    /// alpha are held identical by construction and the only difference between the arms is whether
    /// the merge happened. At opacity 1 under `.normal` the merge is source-over into a transparent
    /// buffer and then source-over onto the destination, which is associative, so the two agree; a
    /// bound that fell short would take a dab's edge — or a whole dab — off one side.
    func testAScatteringStrokeLosesNoInkToTheMerge() {
        // **All three of §2.30's configurations, and the across-only one is the point.** The bound is
        // the union of the rectangles the dabs actually painted, so it cannot under-bound *any* of
        // these — but a bound derived from a brush's stated reach could take the larger of the two
        // axes, or one of them, or an isotropic amount that no longer exists, and only an
        // asymmetric brush tells those apart. Under-bounding clips ink and is silent, which is the
        // failure direction the assertion exists for.
        for (label, across, along) in [("isotropic", 0.9, 0.9), ("across only", 0.9, 0.0),
                                       ("along only", 0.0, 0.9)] {
            var brush = Self.flatBrush(flow: 0.7, spacing: 0.3)
            brush.dab.scatterAcross = across
            brush.dab.scatterAlong = along
            brush.modulations = BrushModulations([BrushModulation(.size, .pressure, amount: -0.7),
                                                  BrushModulation(across > 0 ? .scatterAcross : .scatterAlong,
                                                                  .pressure, amount: 0.5)])
            let samples = StrokeSamples((0..<12).map {
                VectorSample(x: 8 + CGFloat($0) * 4, y: 14 + CGFloat($0) * 3,
                             pressure: 0.12 + CGFloat($0) * 0.08)
            }, channels: .pressureOnly)

            let grouped = RasterLayerTexture(size: Self.canvasSize)
            BrushStamper.stampStroke(into: grouped, samples: samples, brush: brush, color: .black,
                                     brushSize: 14, brushOpacity: 1, random: DabRandom(seed: 4242))

            let direct = RasterLayerTexture(size: Self.canvasSize)
            let walk = BrushStamper.bake(samples: samples, brush: brush, color: .black, brushSize: 14,
                                         brushOpacity: 1, random: DabRandom(seed: 4242))
            XCTAssertGreaterThan(walk.dabs.count, 10, "\(label): there are dabs, at a range of widths")
            XCTAssertGreaterThan(Set(walk.dabs.map(\.radius)).count, 5,
                                 "\(label): the size row is actually moving the dabs' widths")
            // **The setup assertion that makes the asymmetric arms discriminating**: the dabs really
            // do leave the centreline on the axis this arm asked for. The samples run along
            // (4, 3)/5, so the perpendicular distance from that line is the across displacement and
            // nothing else — an along-only brush leaves it at zero, and an across-only brush must
            // not. Without this an arm could bound nothing because it scattered nothing.
            let perpendicular = walk.dabs.map { dab in
                abs((dab.center.x - 8) * 0.6 - (dab.center.y - 14) * 0.8)
            }.max() ?? 0
            if across > 0 {
                XCTAssertGreaterThan(perpendicular, 3,
                                     "\(label): the dabs must actually leave the centreline sideways")
            } else {
                XCTAssertLessThan(perpendicular, 0.001,
                                  "\(label): an along-only brush displaces nothing across the stroke")
            }
            for dab in walk.dabs {
                guard case .round(let hardness) = dab.tip else { continue }
                direct.stampCircle(at: dab.center, radius: dab.radius, color: dab.color,
                                   alpha: dab.alpha, hardness: hardness, blendMode: dab.blendMode)
            }

            assertPixelsMatch(grouped, direct,
                              "\(label): the merge must not clip a scattered dab that landed off the centreline")
        }
    }

    /// **The clean-cut gate still refuses a brush that would not remove the ink outright**, which is
    /// the one guard §12 stage 8 could have turned into a tautology: it used to ask twice — once on
    /// `opacity · flow` and once on the matrix's own `opacity` output — and that second output is gone,
    /// so a guard left reading it would have been comparing a base that is now always 1.
    ///
    /// A false "clean cut" **deletes ink that should have faded**, which `supportsCleanCut`'s own doc
    /// names as the asymmetric direction. Mutation-tested: relaxing the surviving guard to
    /// `>= 0` makes the first two rows below pass, so this is looking at the product.
    func testTheCleanCutGateReadsTheMergedAlphaRatherThanADeletedOutput() {
        var solid = TestBrushes.hardRound
        solid.dab.hardness = 1
        solid.dab.flow = 1
        solid.dab.scatterAcross = 0
        solid.dab.scatterAlong = 0
        solid.modulations = BrushModulations()

        XCTAssertTrue(VectorEraser.supportsCleanCut(brush: solid, opacity: 1, minPressure: 1),
                      "an opaque eraser at full flow removes the ink outright and may cut cleanly")

        var faint = solid
        faint.dab.flow = 0.8
        XCTAssertFalse(VectorEraser.supportsCleanCut(brush: faint, opacity: 1, minPressure: 1),
                       "a brush laying 80% per stamp leaves ink behind — refuse the cut")

        XCTAssertFalse(VectorEraser.supportsCleanCut(brush: solid, opacity: 0.5, minPressure: 1),
                       "and so does a full-flow brush the artist has set to half opacity")

        // The gate reads the *product*, so a stroke can fail on either factor and on both together.
        var pressureDriven = solid
        pressureDriven.dab.flow = 0
        pressureDriven.modulations = BrushModulations([.flowFromPressure(amount: 1)])
        XCTAssertTrue(VectorEraser.supportsCleanCut(brush: pressureDriven, opacity: 1, minPressure: 1),
                      "a `flow ← pressure` brush pressed hard reaches 1 and may cut")
        XCTAssertFalse(VectorEraser.supportsCleanCut(brush: pressureDriven, opacity: 1, minPressure: 0.9),
                       "…and the same brush at the lightest pressure the gesture carried does not")
    }

    /// **A blend-mode stroke blends against what is under it once, not once per overlap.** BRUSH.md
    /// §2.11's other half: the mode travels on the stroke's merge, so a `.multiply` stroke that crosses
    /// itself is not darker at the crossing.
    ///
    /// Over an opaque mid grey, a `.multiply` stroke of the same grey lands `0.5 · 0.5` where it passed
    /// once. Multiplying per dab lands `0.5³` at a crossing, which is a different colour by 60 counts —
    /// so the third assertion names that number rather than only comparing the two probes, which a
    /// regression that darkened both would satisfy.
    ///
    /// The existing blend-mode tests are all one-dab or comparative (`VectorCanvas`' isolation rules
    /// compare a run against a run) and pin nothing about a stroke's overlap with itself.
    func testAMultiplyStrokeBlendsOnceWhereItCrossesItself() throws {
        let backdrop = UIColor(white: 0.5, alpha: 1)
        let texture = RasterLayerTexture(size: Self.canvasSize)
        texture.reset(toSource: try CanvasFixture.rasterSource(Self.solidImage(backdrop, size: Self.canvasSize)), strokeCount: 1)
        BrushStamper.stampStroke(into: texture, samples: Self.crossingStroke(),
                                 brush: Self.flatBrush(flow: 1, spacing: 0.15, blendMode: .multiply),
                                 color: UIColor(white: 0.5, alpha: 1),
                                 brushSize: 8, brushOpacity: 1, random: DabRandom(seed: 7))
        guard let pixels = rgbaPixels(of: texture) else {
            return XCTFail("Could not read back the stamped texture")
        }
        func red(_ x: Int, _ y: Int) -> Int { Int(pixels.bytes[(y * pixels.width + x) * 4]) }
        let crossed = red(32, 32), single = red(14, 32), untouched = red(2, 2)

        XCTAssertEqual(untouched, 128, accuracy: 2, "Setup: the backdrop is a mid grey")
        XCTAssertEqual(single, 64, accuracy: 3, "one pass of a 50% multiply over 50% grey is 25%")
        XCTAssertEqual(crossed, single, accuracy: 3,
                       "the crossing must be the same colour — the mode belongs to the stroke")
        XCTAssertGreaterThan(crossed, 45,
                             "and not 0.5³ = 32, which is what multiplying once per dab produced")
    }

    /// A solid rectangle of `color`, for the tests above that need something to erase or to blend
    /// against. `RasterLayerTexture` has no fill primitive of its own — it stamps dabs — so the
    /// backdrop arrives the way an undo patch does, through `reset(to:strokeCount:)`.
    private static func solidImage(_ color: UIColor, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Whole-texture comparison at a tolerance of `tolerance` on every byte — the form the scratch's
    /// commit claims have to take, since "looks the same" is exactly what a half-pixel offset or a
    /// re-composited backdrop would also do.
    ///
    /// **Two bytes, and not zero, and the reason is quantisation rather than slack.** Compositing
    /// into an 8-bit scratch and then compositing that over the layer rounds twice where stamping
    /// straight into the layer rounds once, so an anti-aliased dab edge can land a step either way.
    /// It is bounded and it does not accumulate with stroke length — the dabs are composited against
    /// each other identically in both arrangements. A geometry mistake is not bounded like that: a
    /// window off by one pixel, or an origin taken before the clamp, moves a dab edge by a whole
    /// dab's contrast and fails this at any tolerance worth the name.
    private func assertPixelsMatch(_ lhs: RasterLayerTexture, _ rhs: RasterLayerTexture,
                                   tolerance: Int = 2, _ message: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        guard let a = rgbaPixels(of: lhs), let b = rgbaPixels(of: rhs) else {
            return XCTFail("Could not read back the textures", file: file, line: line)
        }
        XCTAssertEqual(a.width, b.width, file: file, line: line)
        XCTAssertEqual(a.height, b.height, file: file, line: line)
        guard a.bytes.count == b.bytes.count else {
            return XCTFail(message, file: file, line: line)
        }
        var offending = 0
        var worst = 0
        for i in 0..<a.bytes.count {
            let delta = abs(Int(a.bytes[i]) - Int(b.bytes[i]))
            worst = max(worst, delta)
            if delta > tolerance { offending += 1 }
        }
        XCTAssertEqual(offending, 0,
                       message + " — \(offending) bytes past a tolerance of \(tolerance), worst by \(worst)",
                       file: file, line: line)
    }
}
