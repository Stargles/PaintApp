import XCTest

/// **TODO 19, HSL Shift headlessly** — `HSVShift.colorModel == .hsl`, the second colour model of the HSV
/// Shift family. This file pins the colour maths against hand-computed HSL values, the identity, the
/// lightness extremes, the one thing that tells HSL from HSV (lightness on a pure primary), the saved
/// format (an older package still decodes; an unknown model throws) and the menu. Backend agreement is
/// `EffectParityLogicTests.sweep`'s `hslShift…`/`hslColorize` rows; the drawn result is
/// `HSLShiftUITests`.
final class HSLShiftLogicTests: XCTestCase {

    private static let side = 4

    private func flat(_ r: Int, _ g: Int, _ b: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Self.side * Self.side * 4)
        for p in stride(from: 0, to: bytes.count, by: 4) {
            bytes[p] = UInt8(r); bytes[p + 1] = UInt8(g); bytes[p + 2] = UInt8(b); bytes[p + 3] = 255
        }
        return bytes
    }

    private func grade(_ effect: Effect, _ r: Int, _ g: Int, _ b: Int) -> [Int] {
        let out = EffectReference.apply(effect, to: flat(r, g, b), width: Self.side, height: Self.side)
        return [Int(out[0]), Int(out[1]), Int(out[2])]
    }

    private func hsl(hue: Double = 0, saturation: Double = 1, lightness: Double = 1, colorize: Bool = false) -> Effect {
        .hsvShift(Effect.HSVShift(colorModel: .hsl, hueDegrees: hue, saturation: saturation,
                                  value: lightness, colorize: colorize))
    }

    private func hsv(hue: Double = 0, saturation: Double = 1, value: Double = 1) -> Effect {
        .hsvShift(Effect.HSVShift(hueDegrees: hue, saturation: saturation, value: value))
    }

    // MARK: - ColorMath

    func testRGBToHSLKnownValues() {
        let cases: [((Double, Double, Double), (Double, Double, Double))] = [
            ((1, 0, 0), (0, 1, 0.5)),
            ((0, 1, 0), (1.0 / 3, 1, 0.5)),
            ((0, 0, 1), (2.0 / 3, 1, 0.5)),
            ((0.2, 0.5, 0.8), (3.5 / 6, 0.6, 0.5)),
            ((0.75, 0.25, 0.25), (0, 0.5, 0.5)),
            ((1, 1, 1), (0, 0, 1)),
            ((0, 0, 0), (0, 0, 0)),
            ((0.5, 0.5, 0.5), (0, 0, 0.5)),
            ((1, 0.5, 0.5), (0, 1, 0.75)),
        ]
        for (rgb, want) in cases {
            let got = ColorMath.rgbToHSL(r: rgb.0, g: rgb.1, b: rgb.2)
            XCTAssertEqual(got.h, want.0, accuracy: 1e-9, "hue of \(rgb)")
            XCTAssertEqual(got.s, want.1, accuracy: 1e-9, "saturation of \(rgb)")
            XCTAssertEqual(got.l, want.2, accuracy: 1e-9, "lightness of \(rgb)")
        }
    }

    func testHSLToRGBKnownValues() {
        let lightGreen = ColorMath.hslToRGB(h: 1.0 / 3, s: 1, l: 0.75)
        XCTAssertEqual(lightGreen.r, 0.5, accuracy: 1e-9)
        XCTAssertEqual(lightGreen.g, 1, accuracy: 1e-9)
        XCTAssertEqual(lightGreen.b, 0.5, accuracy: 1e-9)
        let white = ColorMath.hslToRGB(h: 0.3, s: 1, l: 1)
        XCTAssertEqual([white.r, white.g, white.b], [1, 1, 1])
        let black = ColorMath.hslToRGB(h: 0.3, s: 1, l: 0)
        XCTAssertEqual([black.r, black.g, black.b], [0, 0, 0])
        let wrapped = ColorMath.hslToRGB(h: 1, s: 1, l: 0.5)
        XCTAssertEqual([wrapped.r, wrapped.g, wrapped.b], [1, 0, 0], "hue 1 turn is hue 0")
    }

    func testRGBToHSLToRGBRoundTrips() {
        for r in stride(from: 0.0, through: 1.0, by: 0.125) {
            for g in stride(from: 0.0, through: 1.0, by: 0.125) {
                for b in stride(from: 0.0, through: 1.0, by: 0.125) {
                    let c = ColorMath.rgbToHSL(r: r, g: g, b: b)
                    let back = ColorMath.hslToRGB(h: c.h, s: c.s, l: c.l)
                    XCTAssertEqual(back.r, r, accuracy: 1e-9, "r of (\(r), \(g), \(b))")
                    XCTAssertEqual(back.g, g, accuracy: 1e-9, "g of (\(r), \(g), \(b))")
                    XCTAssertEqual(back.b, b, accuracy: 1e-9, "b of (\(r), \(g), \(b))")
                }
            }
        }
    }

    // MARK: - The effect

    func testTheIdentityLeavesEveryColourAlone() {
        for (r, g, b) in [(255, 0, 0), (0, 255, 0), (51, 128, 204), (200, 200, 200), (0, 0, 0), (255, 255, 255), (250, 120, 10)] {
            let out = grade(hsl(), r, g, b)
            for (got, want) in zip(out, [r, g, b]) {
                XCTAssertEqual(got, want, accuracy: 1, "identity moved (\(r), \(g), \(b)) to \(out)")
            }
        }
    }

    func testLightnessExtremesAreBlackAndWhite() {
        for (r, g, b) in [(255, 0, 0), (51, 128, 204), (128, 128, 128), (250, 120, 10)] {
            XCTAssertEqual(grade(hsl(lightness: 0), r, g, b), [0, 0, 0], "lightness 0 is black for (\(r), \(g), \(b))")
            XCTAssertEqual(grade(hsl(lightness: 2), r, g, b), [255, 255, 255], "lightness 2 is white for (\(r), \(g), \(b))")
        }
    }

    func testLightnessMovesTowardWhiteOrBlackByHalf() {
        // Pure green is l 0.5: lightness 1.5 -> l 0.75 -> (128, 255, 128); 0.5 -> l 0.25 -> (0, 128, 0).
        let up = grade(hsl(lightness: 1.5), 0, 255, 0)
        XCTAssertEqual(up[0], 128, accuracy: 1); XCTAssertEqual(up[1], 255, accuracy: 1); XCTAssertEqual(up[2], 128, accuracy: 1)
        let down = grade(hsl(lightness: 0.5), 0, 255, 0)
        XCTAssertEqual(down[0], 0, accuracy: 1); XCTAssertEqual(down[1], 128, accuracy: 1); XCTAssertEqual(down[2], 0, accuracy: 1)
    }

    /// **The test that makes HSL not HSV**: lifting a pure primary. HSV's Value is already at its
    /// ceiling there and cannot lift it; HSL's lightness carries it toward white.
    func testLightnessLiftsAPurePrimaryWhereHSVValueCannot() {
        XCTAssertEqual(grade(hsv(value: 1.5), 0, 255, 0), [0, 255, 0], "PREMISE: HSV Value leaves pure green green")
        let lifted = grade(hsl(lightness: 1.5), 0, 255, 0)
        XCTAssertGreaterThan(lifted[0], 100, "HSL lightness lifts pure green: \(lifted)")
        XCTAssertGreaterThan(lifted[2], 100, "HSL lightness lifts pure green: \(lifted)")
    }

    func testHueShiftTurnsRedToGreenAtOneTwentyDegrees() {
        XCTAssertEqual(grade(hsl(hue: 120), 255, 0, 0), [0, 255, 0])
        XCTAssertEqual(grade(hsl(hue: -120), 255, 0, 0), [0, 0, 255])
    }

    func testZeroSaturationFlattensToTheLightnessGrey() {
        XCTAssertEqual(grade(hsl(saturation: 0), 255, 0, 0), [128, 128, 128], "red is l 0.5 -> mid grey")
        XCTAssertEqual(grade(hsl(saturation: 0), 0, 0, 0), [0, 0, 0])
    }

    func testColorizeTakesTheHueAndKeepsTheLightness() {
        // Mid grey (l 0.502) colorized to red at saturation 1 keeps its lightness: pure red.
        let red = grade(hsl(hue: 0, saturation: 1, colorize: true), 128, 128, 128)
        XCTAssertEqual(red[0], 255, accuracy: 1); XCTAssertEqual(red[1], 1, accuracy: 1); XCTAssertEqual(red[2], 1, accuracy: 1)
        // A light pixel stays light: colorized white is white.
        XCTAssertEqual(grade(hsl(hue: 200, saturation: 1, colorize: true), 255, 255, 255), [255, 255, 255])
    }

    // MARK: - Parameters, names, menu, bake key

    func testParamsCarryTheModel() {
        XCTAssertEqual(hsl().params.colorModel, 1)
        XCTAssertEqual(hsv().params.colorModel, 0)
        XCTAssertEqual(hsl().kindCode, hsv().kindCode, "one kernel branch, two models")
    }

    func testNamesAndTheLightnessLabel() {
        XCTAssertEqual(hsl().displayName, "HSL Shift")
        XCTAssertEqual(hsl(colorize: true).displayName, "HSL Colorize")
        XCTAssertEqual(hsv().displayName, "HSV Shift")
        XCTAssertEqual(effectMenuSlug(hsl()), "hslshift")
        XCTAssertEqual(hsl().parameters.first { $0.id == "hsvShift.value" }?.name, "Lightness")
        XCTAssertEqual(hsv().parameters.first { $0.id == "hsvShift.value" }?.name, "Value")
    }

    func testTheCatalogueListsBothAndEachTicksItsOwnRow() {
        let names = EffectCatalog.all.map(\.displayName)
        XCTAssertTrue(names.contains("HSV Shift") && names.contains("HSL Shift"))
        let hslPrototype = Effect.hsvShift(Effect.HSVShift(colorModel: .hsl))
        let hsvPrototype = Effect.hsvShift(Effect.HSVShift())
        XCTAssertTrue(EffectCatalog.isCurrent(hslPrototype, given: hsl(colorize: true)), "a colorized HSL ticks the HSL row")
        XCTAssertFalse(EffectCatalog.isCurrent(hsvPrototype, given: hsl()), "HSL does not tick HSV's row")
        XCTAssertFalse(EffectCatalog.isCurrent(hslPrototype, given: hsv()), "HSV does not tick HSL's row")
        XCTAssertEqual(EffectCatalog.resolve(hslPrototype, given: hsl(hue: 40)), hsl(hue: 40), "re-picking keeps the settings")
        XCTAssertEqual(EffectCatalog.resolve(hslPrototype, given: hsv(hue: 40)), hslPrototype, "switching model starts at the identity")
    }

    // MARK: - Saved format

    private func decode(_ json: String) throws -> Effect {
        try JSONDecoder().decode(Effect.self, from: Data(json.utf8))
    }

    func testAPackageWrittenBeforeHSLStillDecodesAsHSV() throws {
        let old = try decode(#"{"kind":"hsvShift","params":{"hueDegrees":30,"saturation":1.5,"value":0.5,"colorize":true}}"#)
        XCTAssertEqual(old, .hsvShift(Effect.HSVShift(hueDegrees: 30, saturation: 1.5, value: 0.5, colorize: true)))
        guard case .hsvShift(let p) = old else { return XCTFail("not an HSV shift") }
        XCTAssertEqual(p.colorModel, .hsv)
    }

    func testHSLRoundTripsAndAnUnknownModelFailsLoudly() throws {
        let original = hsl(hue: 45, saturation: 0.7, lightness: 1.3, colorize: true)
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try JSONDecoder().decode(Effect.self, from: data), original)
        XCTAssertThrowsError(try decode(#"{"kind":"hsvShift","params":{"colorModel":"hls"}}"#),
                             "an unreadable model must not read as HSV")
    }
}
