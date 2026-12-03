import XCTest

/// Characterization tests for `Effect.parameters` — KEYFRAMES.md §8 stage 1's descriptor table.
///
/// **These were written against the settings bar, not against the table.** Every literal in
/// `sliderRows` below was transcribed by hand out of `EffectSettingsBar.rows`' 25 `slider(...)`
/// call sites *before* that switch was touched, and landed while it still hard-coded its own
/// ranges and formats. So they are a genuine pin of what the bar did on 2026-08-28 rather than a
/// restatement of the table: after `rows` was rewritten to read `Effect.parameters`, these same
/// assertions passing unchanged is the evidence that the rewrite moved no number.
///
/// **They cannot see `EffectSettingsBar` itself.** `Views/EffectSection.swift` is a SwiftUI file
/// and only the UIKit/CoreGraphics/Combine sources are compiled into this target a second time
/// (see `CanvasManagerTestSupport`'s header), so a fast-tier test can reach `Effect` and not the
/// view that draws it. The pin is therefore on the table the view now reads. What it does not
/// cover — that `rows` looks each parameter up by the right id, and that it still orders and
/// conditions the rows the way it did — is the `EffectSettingsBar` XCUITests' job, and
/// `EffectSettingsBar.sliderParameter` traps on a miss so a wrong id cannot render as a
/// silently-absent row in a debug build.
///
/// See `CanvasManagerTestSupport.swift` for the characterization-vs-specification distinction.
final class EffectParameterCharacterizationTests: XCTestCase {

    // MARK: - Fixtures

    /// **Hand-typed, because `Effect` cannot be `CaseIterable`** — it has associated values. Every
    /// all-effects sweep in this suite is a literal like this one, which is exactly why
    /// `Effect.parameters` is an exhaustive switch with no `default:`: nothing here would notice a
    /// sixteenth effect, so the compiler has to.
    ///
    /// **Twenty entries over sixteen cases.** Sixteen entries the day the Computer Screen shipped,
    /// nineteen with TODO (60)'s splits, twenty with TODO (61)'s Duplicate Offset. Gaussian
    /// and Directional Blur are one case split by `Blur.isDirectional`, and both are listed so the
    /// "same case, same table" claim is exercised rather than assumed; TODO (60)'s Dither and Halftone
    /// (`Posterize.screen`) are the same claim reached through one more field, so both are listed here
    /// for the identical reason rather than covered only by the smaller equivalence checks in
    /// `testTheSlidersMatchTheSettingsBarCallSitesTheyReplaced`. Neither adds a stored field or a
    /// slider — every sweep below that would otherwise double-count Posterize's own parameters
    /// across its split entries dedupes the same way `testThereAreThirtyEightSlidersInTheWholeCatalogue`
    /// already deduped the two blurs.
    ///
    /// **Hue Colorize (`HSVShift.colorize`) is the same claim, but is no longer one of the array's
    /// own "menu entries" as of TODO (65)** — the merge folded its catalogue row into HSV Shift's, so
    /// listing it here would count a state this array's own name says is a *menu entry* and is not
    /// one any more. `HueColorizeEffectLogicTests` and `testTheColorizeBridgeRenamesTheEffect` still
    /// pin the "same table, different reading" claim on their own; nothing here would notice if that
    /// coverage went missing, so it is named rather than merely dropped.
    private static let everyMenuEntry: [Effect] = [
        .brightnessContrast(Effect.BrightnessContrast()),
        .levels(Effect.Levels()),
        .curves(Effect.Curves()),
        .hsvShift(Effect.HSVShift()),
        .gradientMap(Effect.GradientMap()),
        .recolor(Effect.Recolor()),
        .posterize(Effect.Posterize()),
        .posterize(Effect.Posterize(screen: .ordered, screenStrength: 1)),
        .posterize(Effect.Posterize(screen: .halftone, screenStrength: 1)),
        .blur(Effect.Blur(radius: 8)),
        .blur(Effect.Blur(radius: 12, angleDegrees: 0, isDirectional: true)),
        .sharpen(Effect.Sharpen(radius: 3, amount: 1)),
        .bloom(Effect.Bloom()),
        .sobel(Effect.Sobel()),
        .outline(Effect.Outline(width: 2)),
        .duplicateOffset(Effect.DuplicateOffset(offsetX: -8, offsetY: 8)),
        .chromaticAberration(Effect.ChromaticAberration(offsetX: 3, offsetY: 0)),
        .noise(Effect.Noise(amount: 0.08)),
        .crtScreen(Effect.CRTScreen.preset(.crt)),
        // TODO (63). One entry for all three types — `CRTScreen`'s convention, not `Blur`'s: the
        // in-bar Type picker is a settings-bar concept and every type shares this one table.
        .glare(Effect.Glare()),
        // TODO (63). One entry for four wheels — they are one corrector; every dot at the centre.
        .colorWheels(Effect.ColorWheels()),
        // TODO (74). A filter, so it arrives visible — the catalogue's radius 8 on a round aperture.
        .lensBlur(Effect.LensBlur(radius: 8)),
        // TODO (88). One entry for three modes — `Glare`'s convention: the in-bar Mode picker is a
        // settings-bar concept and every mode shares this one table.
        .guide(Effect.Guide()),
    ]

    /// One line per slider row: the four facts a `slider(...)` call site carried — its
    /// accessibility identifier, its label, its range and its format string.
    private func sliderRows(_ effect: Effect) -> [String] {
        effect.parameters.compactMap { parameter in
            guard let range = parameter.uiRange else { return nil }
            return "\(parameter.controlIdentifier ?? "-")|\(parameter.name)"
                + "|\(range.lowerBound)...\(range.upperBound)|\(parameter.format ?? "-")"
        }
    }

    private func ids(_ effect: Effect) -> [String] { effect.parameters.map(\.id) }

    private func parameter(_ id: String, of effect: Effect,
                           file: StaticString = #filePath, line: UInt = #line) -> EffectParameter? {
        let found = effect.parameters.first { $0.id == id }
        XCTAssertNotNil(found, "No parameter \(id) on \(effect.displayName)", file: file, line: line)
        return found
    }

    // MARK: - The pin: every slider the settings bar drew, before the table existed

    func testTheSlidersMatchTheSettingsBarCallSitesTheyReplaced() {
        XCTAssertEqual(sliderRows(.brightnessContrast(Effect.BrightnessContrast())), [
            "brightness|Brightness|0.0...2.0|%.2f",
            "contrast|Contrast|0.0...2.0|%.2f",
        ])

        XCTAssertEqual(sliderRows(.levels(Effect.Levels())), [
            "inputBlack|Input Black|0.0...1.0|%.2f",
            "inputWhite|Input White|0.0...1.0|%.2f",
            "gamma|Gamma|0.1...5.0|%.2f",
            "outputBlack|Output Black|0.0...1.0|%.2f",
            "outputWhite|Output White|0.0...1.0|%.2f",
        ])

        // The Curves panel is a `CurveEditor`, a caption and a Reset button — no slider anywhere.
        XCTAssertEqual(sliderRows(.curves(Effect.Curves())), [])

        let hsvRows = sliderRows(.hsvShift(Effect.HSVShift()))
        XCTAssertEqual(hsvRows, [
            "hue|Hue|-180.0...180.0|%.0f°",
            "saturation|Saturation|0.0...2.0|%.2f",
            "value|Value|0.0...2.0|%.2f",
        ])
        // TODO (60). Hue Colorize is `colorize` set on the same payload — `colorize` has no `uiRange`
        // (it is `.boolean`), so it contributes no row and the three sliders above are unmoved.
        XCTAssertEqual(sliderRows(.hsvShift(Effect.HSVShift(colorize: true))), hsvRows,
                       "Hue Colorize shares HSV Shift's table exactly")

        // The stops editor comes first and carries no slider of its own; Mix is the only one.
        XCTAssertEqual(sliderRows(.gradientMap(Effect.GradientMap())), [
            "mix|Mix|0.0...1.0|%.2f",
        ])

        XCTAssertEqual(sliderRows(.chromaticAberration(Effect.ChromaticAberration())), [
            "offsetX|Offset X|-20.0...20.0|%.1f px",
            "offsetY|Offset Y|-20.0...20.0|%.1f px",
        ])

        // Screen Strength is drawn only when a screen is selected; the *address* exists either way,
        // which is why it is here for a `.none` posterize.
        let posterizeRows = sliderRows(.posterize(Effect.Posterize()))
        XCTAssertEqual(posterizeRows, [
            "levels|Levels|2.0...32.0|%.0f",
            "screenStrength|Screen Strength|0.0...1.0|%.2f",
        ])
        // TODO (60). Dither and Halftone are `Posterize` with `screen` set — the table does not branch
        // on `screen`'s value (only the view's row-visibility choice above does), so both share this
        // exact list.
        XCTAssertEqual(sliderRows(.posterize(Effect.Posterize(screen: .ordered, screenStrength: 1))),
                       posterizeRows, "Dither shares Posterize's table exactly")
        XCTAssertEqual(sliderRows(.posterize(Effect.Posterize(screen: .halftone, screenStrength: 1))),
                       posterizeRows, "Halftone shares Posterize's table exactly")

        XCTAssertEqual(sliderRows(.noise(Effect.Noise())), [
            "amount|Amount|0.0...0.5|%.3f",
        ])

        // Angle likewise: hidden on a Gaussian blur, addressable on both.
        let gaussianRows = sliderRows(.blur(Effect.Blur(radius: 8)))
        XCTAssertEqual(gaussianRows, [
            "radius|Radius|0.0...64.0|%.1f px",
            "angle|Angle|0.0...360.0|%.0f°",
        ])
        XCTAssertEqual(sliderRows(.blur(Effect.Blur(radius: 12, isDirectional: true))), gaussianRows,
                       "Gaussian and Directional Blur are one case and share one table")

        XCTAssertEqual(sliderRows(.bloom(Effect.Bloom())), [
            "threshold|Threshold|0.0...1.0|%.2f",
            "radius|Radius|0.0...64.0|%.1f px",
            "intensity|Intensity|0.0...4.0|%.2f",
        ])

        // TODO (60). Sobel's first slider.
        XCTAssertEqual(sliderRows(.sobel(Effect.Sobel())), [
            "gain|Gain|0.25...8.0|%.2f",
        ])

        XCTAssertEqual(sliderRows(.sharpen(Effect.Sharpen())), [
            "radius|Radius|0.0...32.0|%.1f px",
            "amount|Amount|0.0...4.0|%.2f",
        ])

        XCTAssertEqual(sliderRows(.outline(Effect.Outline())), [
            "width|Width|0.0...24.0|%.1f px",
            "threshold|Alpha Threshold|0.0...1.0|%.2f",
        ])

        // Recolour's tolerance and softness are *per entry* and live inside `RecolorEntriesEditor`,
        // not in the table — the table cannot address the n-th entry's slider. So the effect has no
        // `slider(...)` row of its own, like Curves.
        XCTAssertEqual(sliderRows(.recolor(Effect.Recolor())), [])

        // The Computer Screen's six, under a preset picker that is not a parameter (TODO (60)).
        // Transcribed from `EffectSettingsBar.rows` the day the case was added, 2026-09-11.
        XCTAssertEqual(sliderRows(.crtScreen(Effect.CRTScreen())), [
            "scanlines|Scanlines|0.0...1.0|%.2f",
            "scanlinePeriod|Line Spacing|1.0...16.0|%.1f px",
            "apertureMask|RGB Stripes|0.0...1.0|%.2f",
            "curvature|Curvature|0.0...1.0|%.2f",
            "vignette|Vignette|0.0...1.0|%.2f",
            "aberration|Colour Fringe|0.0...8.0|%.1f px",
        ])

        // The Duplicate Offset's six (TODO (61) stage 6): the box's five scalars, which the Move box
        // writes as well, and the opacity. Region, blend mode and colour are a picker, a picker and a
        // swatch. Transcribed from `EffectSettingsBar.rows` the day the case was added, 2026-09-11.
        XCTAssertEqual(sliderRows(.duplicateOffset(Effect.DuplicateOffset())), [
            "offsetX|Offset X|-200.0...200.0|%.1f px",
            "offsetY|Offset Y|-200.0...200.0|%.1f px",
            "scaleX|Scale X|0.1...4.0|%.2f×",
            "scaleY|Scale Y|0.1...4.0|%.2f×",
            "rotation|Rotation|-180.0...180.0|%.0f°",
            "opacity|Opacity|0.0...1.0|%.2f",
        ])

        // TODO (63). Every row exists whatever `type` is — the bar hides what a type does not use,
        // the table does not. `type` and `rotate45` are `.option`/`.boolean` and carry no `uiRange`,
        // so neither is here, the same reason `blur.directional` and `bloom.input` are not.
        XCTAssertEqual(sliderRows(.glare(Effect.Glare())), [
            "threshold|Threshold|0.0...1.0|%.2f",
            "intensity|Intensity|0.0...2.0|%.2f",
            "streaks|Streaks|2.0...16.0|%.0f",
            "angleOffset|Angle|0.0...180.0|%.0f°",
            "fade|Fade|0.0...1.0|%.2f",
            "length|Length|0.0...64.0|%.1f px",
            "size|Size|2.0...9.0|%.1f",
        ])

        // TODO (63). Sixteen, four per wheel, in the bar's order. Every one carries a range — hue
        // and saturation are driven by the wheel's dot rather than a `Slider`, but the graph editor
        // draws its Y axis over `uiRange` and a keyed dot needs one — and the control identifier
        // carries the wheel, since `effectSettings.hue` would name four controls.
        XCTAssertEqual(sliderRows(.colorWheels(Effect.ColorWheels())), [
            "colorWheels.shadows.hue|Shadows Hue|0.0...360.0|%.0f°",
            "colorWheels.shadows.saturation|Shadows Saturation|0.0...1.0|%.2f",
            "colorWheels.shadows.luminance|Shadows Luminance|-1.0...1.0|%.2f",
            "colorWheels.shadows.strength|Shadows Strength|0.0...1.0|%.2f",
            "colorWheels.midtones.hue|Midtones Hue|0.0...360.0|%.0f°",
            "colorWheels.midtones.saturation|Midtones Saturation|0.0...1.0|%.2f",
            "colorWheels.midtones.luminance|Midtones Luminance|-1.0...1.0|%.2f",
            "colorWheels.midtones.strength|Midtones Strength|0.0...1.0|%.2f",
            "colorWheels.highlights.hue|Highlights Hue|0.0...360.0|%.0f°",
            "colorWheels.highlights.saturation|Highlights Saturation|0.0...1.0|%.2f",
            "colorWheels.highlights.luminance|Highlights Luminance|-1.0...1.0|%.2f",
            "colorWheels.highlights.strength|Highlights Strength|0.0...1.0|%.2f",
            "colorWheels.global.hue|Global Hue|0.0...360.0|%.0f°",
            "colorWheels.global.saturation|Global Saturation|0.0...1.0|%.2f",
            "colorWheels.global.luminance|Global Luminance|-1.0...1.0|%.2f",
            "colorWheels.global.strength|Global Strength|0.0...1.0|%.2f",
        ])
    }

    /// 61 ranged parameters across the whole catalogue — 25 was the count of `slider(...)` call
    /// sites in `EffectSettingsBar.rows` on the day the table was written, still 25 with Recolour
    /// (whose tolerance/softness are per entry, not a `slider(...)` row of their own — see above), 26
    /// with TODO (60)'s `sobel.gain` (`bloom.color` does not add one: a `.compound` value has no
    /// `uiRange`), 32 with the Computer Screen's six, 38 with the Duplicate Offset's six (five box
    /// scalars and an opacity; its region, mode and colour are not sliders), 45 with TODO (63)'s
    /// Glare's seven (threshold, intensity, streaks, angle, fade, length, size; `type` and
    /// `rotate45` are not sliders), and **61 with its Colour Wheels' sixteen** — the first ranged
    /// parameters that are not all `Slider`s: each wheel's luminance and strength are compact
    /// sliders in `ColorWheelsEditor`, and its hue and saturation are the dot, ranged for the graph
    /// editor's axis rather than for a slider's travel.
    func testThereAreSeventySixRangedParametersInTheWholeCatalogue() {
        let cases = Self.everyMenuEntry.filter {
            // Blur and Posterize each still back more than one menu entry; count each case once,
            // through whichever entry is its "base" reading. `hsvShift` no longer needs this guard —
            // TODO (65) removed its second entry from `everyMenuEntry` itself — but the check is
            // left in as a no-op: a colorize-true literal reappearing here would silently pass
            // without it, which is exactly the drift this table exists to catch.
            if case .blur(let blur) = $0 { return !blur.isDirectional }
            if case .posterize(let post) = $0 { return post.screen == .none }
            if case .hsvShift(let hsv) = $0 { return !hsv.colorize }
            return true
        }
        XCTAssertEqual(cases.count, 20, "Twenty cases behind twenty-three menu entries")
        // TODO (74)'s Lens Blur: radius, blades, threshold and boost are ranged; `input` is not.
        // TODO (88)'s Guide: eleven of its fourteen — `mode`, `color` and `twoPoint` are not.
        XCTAssertEqual(cases.flatMap { sliderRows($0) }.count, 76)
    }

    /// **Every parameter a keyframe channel can drive carries a format string** — the premise TODO
    /// (38)(d)'s readout rests on, and the reason `TimelineGraphBand.Channel.format` is optional and
    /// yet never nil in practice.
    ///
    /// `isScalarAnimatable` is `.continuous && .double`, which is exactly the `double(…)` factory,
    /// and every one of its call sites passes a format. So a dragged node always prints in the units
    /// its own slider prints in and never falls through to the generic three-significant-figures
    /// answer. The day a `double(…)` arrives with `format: nil` this goes red, which is the day the
    /// band would start reading a number differently from the settings bar.
    func testEveryAnimatableParameterCarriesAFormatForTheGraphEditorToRead() {
        // By id, because `everyMenuEntry` lists Gaussian and Directional Blur separately and they are
        // one case sharing one table — the same dedup `testThereAreSixtyOneRangedParametersInTheWholeCatalogue`
        // does by filtering the case, reached from the other side. Ids are unique across the
        // catalogue (`testIdsAreUniqueWithinAndAcrossEffects`), so a set of them is the true count.
        var animatable: Set<String> = []
        for effect in Self.everyMenuEntry {
            for parameter in effect.parameters where parameter.isScalarAnimatable {
                XCTAssertNotNil(parameter.format, "\(parameter.id) animates but prints in no units")
                animatable.insert(parameter.id)
            }
        }
        // TODO (63): Glare's six continuous doubles (`glare.streaks` is `.stepped`, an `Int`), and
        // the Colour Wheels' sixteen, every one a continuous `Double`. TODO (74): the Lens Blur's
        // radius, threshold and boost (`lensBlur.blades` is an `Int`, `lensBlur.input` an option).
        // TODO (88): the Guide's nine doubles (spacing, angle, width, opacity, horizon, four
        // vanishing-point coordinates).
        XCTAssertEqual(animatable.count, 71,
                       "PREMISE: the animatable set — got \(animatable.sorted())")
        XCTAssertFalse(animatable.contains("posterize.levels"), """
            PREMISE: not among them — an `Int` field, so `.stepped` rather than `.continuous`, and no             scalar channel drives it. The graph editor cannot draw a curve for it, so the readout is             never asked about it.
            """)
        XCTAssertFalse(animatable.contains("glare.streaks"), "PREMISE: the same shape, for the same reason")
    }

    /// A slider is exactly a parameter with a UI range, and a UI range implies a format string.
    func testAUiRangeAndAFormatArriveTogether() {
        for effect in Self.everyMenuEntry {
            for parameter in effect.parameters {
                XCTAssertEqual(parameter.uiRange == nil, parameter.format == nil,
                               "\(parameter.id) has one of range/format and not the other")
            }
        }
    }

    // MARK: - Coverage of the payload structs

    /// **97 stored fields over 20 payload structs, and every one of them addressable.** 33 the day
    /// the table was written, plus Recolour's own 2 (its new payload struct), the same day's
    /// `Bloom.color` and `Sobel.gain` (2 more on existing payloads), the Computer Screen's 6 (its own
    /// new payload struct), TODO (60)'s `HSVShift.colorize` (1 more, the boolean mode switch
    /// `Effect.displayName` and `EffectReference`'s colorize branch both key on), TODO (61)'s
    /// Duplicate Offset's 9 (its own payload struct: the box's five, region, blend mode, opacity,
    /// colour), TODO (63)'s Glare's 9 and its Colour Wheels' 16 (four `Wheel` structs of four
    /// fields, counted through the nesting — `storedFieldCount` below walks one level down for it).
    /// Dither and Halftone add no field of their own — `Posterize.screen` already existed.
    /// The count is the point: a field added to a payload struct and not to the table is a knob no
    /// keyframe can reach, and nothing else in the app would say so.
    func testEveryStoredFieldOfEveryPayloadHasAnAddress() {
        let expected: [(Effect, Int)] = [
            (.levels(Effect.Levels()), 5),
            (.curves(Effect.Curves()), 1),
            (.brightnessContrast(Effect.BrightnessContrast()), 2),
            (.hsvShift(Effect.HSVShift()), 4),
            (.gradientMap(Effect.GradientMap()), 2),
            (.chromaticAberration(Effect.ChromaticAberration()), 2),
            (.posterize(Effect.Posterize()), 3),
            (.noise(Effect.Noise()), 3),
            (.blur(Effect.Blur()), 3),
            (.bloom(Effect.Bloom()), 5),
            (.sobel(Effect.Sobel()), 1),
            (.sharpen(Effect.Sharpen()), 2),
            (.outline(Effect.Outline()), 3),
            (.recolor(Effect.Recolor()), 2),
            (.crtScreen(Effect.CRTScreen()), 6),
            (.duplicateOffset(Effect.DuplicateOffset()), 9),
            // TODO (63): type, threshold, intensity, streaks, angleOffset, fade, length, rotate45, size.
            (.glare(Effect.Glare()), 9),
            // TODO (63): four wheels × (hue, saturation, luminance, strength).
            (.colorWheels(Effect.ColorWheels()), 16),
            // TODO (74): radius, blades, threshold, boost, input.
            (.lensBlur(Effect.LensBlur()), 5),
            // TODO (88): mode, spacing, subdivisions, angle, line width, colour, opacity, density,
            // horizon, two vanishing points of two coordinates each, and the two-point switch.
            (.guide(Effect.Guide()), 14),
        ]
        for (effect, count) in expected {
            XCTAssertEqual(effect.parameters.count, count,
                           "\(effect.displayName) has \(count) stored fields")
            // `Mirror` counts what the struct actually stores, so this fails when a field is added
            // to a payload and not to the table — which is the drift the table exists to prevent.
            XCTAssertEqual(Self.storedFieldCount(effect), count,
                           "\(effect.displayName)'s payload no longer has \(count) stored fields")
        }
        XCTAssertEqual(expected.map(\.1).reduce(0, +), 97)
    }

    private static func storedFieldCount(_ effect: Effect) -> Int {
        switch effect {
        // The one nested payload: each child is a `Wheel`, and the wheel's own fields are what the
        // table addresses — so the count is the sum over the wheels, not the number of wheels.
        case .colorWheels(let p):
            return Mirror(reflecting: p).children.reduce(0) { $0 + Mirror(reflecting: $1.value).children.count }
        case .glare(let p):               return Mirror(reflecting: p).children.count
        case .levels(let p):              return Mirror(reflecting: p).children.count
        case .curves(let p):              return Mirror(reflecting: p).children.count
        case .brightnessContrast(let p):  return Mirror(reflecting: p).children.count
        // TODO 19: `colorModel` is which effect this is (HSV Shift or HSL Shift, a menu row each), not a
        // knob — a keyframe cannot turn one effect into the other — so it has no address.
        case .hsvShift(let p):            return Mirror(reflecting: p).children.count - 1
        case .gradientMap(let p):         return Mirror(reflecting: p).children.count
        case .chromaticAberration(let p): return Mirror(reflecting: p).children.count
        case .posterize(let p):           return Mirror(reflecting: p).children.count
        case .noise(let p):               return Mirror(reflecting: p).children.count
        case .blur(let p):                return Mirror(reflecting: p).children.count
        case .bloom(let p):               return Mirror(reflecting: p).children.count
        case .sobel(let p):               return Mirror(reflecting: p).children.count
        case .sharpen(let p):             return Mirror(reflecting: p).children.count
        case .outline(let p):             return Mirror(reflecting: p).children.count
        case .recolor(let p):             return Mirror(reflecting: p).children.count
        case .crtScreen(let p):           return Mirror(reflecting: p).children.count
        case .duplicateOffset(let p):     return Mirror(reflecting: p).children.count
        case .lensBlur(let p):            return Mirror(reflecting: p).children.count
        case .guide(let p):               return Mirror(reflecting: p).children.count
        }
    }

    /// **Sobel was the zero-parameter effect until TODO (60)** — it now has exactly one, `sobel.gain`,
    /// and the table says so with a one-entry list rather than the empty one it used to return.
    func testSobelHasOneParameter() {
        XCTAssertEqual(Effect.sobel(Effect.Sobel()).parameters.count, 1)
        XCTAssertEqual(Effect.sobel(Effect.Sobel()).parameters.first?.id, "sobel.gain")
        XCTAssertEqual(Effect.sobel(Effect.Sobel()).displayName, "Sobel")
    }

    // MARK: - The ids, which are what a saved keyframe track stores

    func testTheIdsAreTheirWholeStableList() {
        // The two blur entries are one case, so the flattened list repeats blur's three; `Set`
        // folds them back together.
        XCTAssertEqual(Set(Self.everyMenuEntry.flatMap { ids($0) }).sorted(), [
            "bloom.color", "bloom.input", "bloom.intensity", "bloom.radius", "bloom.threshold",
            "blur.angle", "blur.directional", "blur.radius",
            "brightnessContrast.brightness", "brightnessContrast.contrast",
            "chromaticAberration.offsetX", "chromaticAberration.offsetY",
            "colorWheels.global.hue", "colorWheels.global.luminance",
            "colorWheels.global.saturation", "colorWheels.global.strength",
            "colorWheels.highlights.hue", "colorWheels.highlights.luminance",
            "colorWheels.highlights.saturation", "colorWheels.highlights.strength",
            "colorWheels.midtones.hue", "colorWheels.midtones.luminance",
            "colorWheels.midtones.saturation", "colorWheels.midtones.strength",
            "colorWheels.shadows.hue", "colorWheels.shadows.luminance",
            "colorWheels.shadows.saturation", "colorWheels.shadows.strength",
            "crtScreen.aberration", "crtScreen.apertureMask", "crtScreen.curvature",
            "crtScreen.scanlinePeriod", "crtScreen.scanlines", "crtScreen.vignette",
            "curves.points",
            "duplicateOffset.blendMode", "duplicateOffset.color",
            "duplicateOffset.offsetX", "duplicateOffset.offsetY", "duplicateOffset.opacity",
            "duplicateOffset.region", "duplicateOffset.rotation",
            "duplicateOffset.scaleX", "duplicateOffset.scaleY",
            "glare.angleOffset", "glare.fade", "glare.intensity", "glare.length",
            "glare.rotate45", "glare.size", "glare.streaks", "glare.threshold", "glare.type",
            "gradientMap.mix", "gradientMap.stops",
            "guide.angle", "guide.color", "guide.density", "guide.horizon", "guide.lineWidth",
            "guide.mode", "guide.opacity", "guide.spacing", "guide.subdivisions", "guide.twoPoint",
            "guide.vanishingPoint1X", "guide.vanishingPoint1Y",
            "guide.vanishingPoint2X", "guide.vanishingPoint2Y",
            "hsvShift.colorize", "hsvShift.hue", "hsvShift.saturation", "hsvShift.value",
            "lensBlur.blades", "lensBlur.boost", "lensBlur.input", "lensBlur.radius",
            "lensBlur.threshold",
            "levels.gamma", "levels.inputBlack", "levels.inputWhite",
            "levels.outputBlack", "levels.outputWhite",
            "noise.amount", "noise.monochrome", "noise.seed",
            "outline.color", "outline.threshold", "outline.width",
            "posterize.levels", "posterize.screen", "posterize.screenStrength",
            "recolor.entries", "recolor.preserveShading",
            "sharpen.amount", "sharpen.radius",
            "sobel.gain",
        ])
    }

    func testIdsAreUniqueWithinAndAcrossEffects() {
        var seen = Set<String>()
        for effect in Self.everyMenuEntry {
            XCTAssertEqual(Set(ids(effect)).count, ids(effect).count,
                           "\(effect.displayName) repeats an id")
            for id in ids(effect) where !seen.contains(id) { seen.insert(id) }
        }
        XCTAssertEqual(seen.count, 97)
    }

    /// **The id is not the field name, deliberately.** Two already differ, and a Swift rename must
    /// never move one — a document on disk carries these strings.
    func testTwoIdsDeliberatelyDoNotMatchTheirFieldNames() {
        XCTAssertEqual(parameter("hsvShift.hue", of: .hsvShift(Effect.HSVShift()))?.keyPath,
                       \Effect.HSVShift.hueDegrees)
        XCTAssertEqual(parameter("blur.angle", of: .blur(Effect.Blur()))?.keyPath,
                       \Effect.Blur.angleDegrees)
    }

    /// The key path is the typed half of the address, and `read`/`write` are built from it — so
    /// naming the wrong field here would be a wrong write, not merely a wrong label.
    func testKeyPathsNameTheFieldTheyClaim() {
        XCTAssertEqual(parameter("blur.radius", of: .blur(Effect.Blur()))?.keyPath,
                       \Effect.Blur.radius)
        XCTAssertEqual(parameter("bloom.intensity", of: .bloom(Effect.Bloom()))?.keyPath,
                       \Effect.Bloom.intensity)
        XCTAssertEqual(parameter("outline.color", of: .outline(Effect.Outline()))?.keyPath,
                       \Effect.Outline.color)
        XCTAssertEqual(parameter("curves.points", of: .curves(Effect.Curves()))?.keyPath,
                       \Effect.Curves.points)
        XCTAssertEqual(parameter("posterize.screen", of: .posterize(Effect.Posterize()))?.keyPath,
                       \Effect.Posterize.screen)
        // TODO (60).
        XCTAssertEqual(parameter("bloom.color", of: .bloom(Effect.Bloom()))?.keyPath,
                       \Effect.Bloom.color)
        XCTAssertEqual(parameter("sobel.gain", of: .sobel(Effect.Sobel()))?.keyPath,
                       \Effect.Sobel.gain)
        XCTAssertEqual(parameter("hsvShift.colorize", of: .hsvShift(Effect.HSVShift()))?.keyPath,
                       \Effect.HSVShift.colorize)
    }

    // MARK: - Animation kinds

    /// **Thirteen structural fields hold, and these are they.** TODO (63)'s Glare added three:
    /// `glare.type` is a formula like `duplicateOffset.region` — Streaks, Simple Star and Fog Glow
    /// are three different pass lists, nothing between them; `glare.streaks` is an `Int` like
    /// `posterize.levels`; `glare.rotate45` is a `Bool` like `noise.monochrome`. TODO (61)'s
    /// Duplicate Offset added two before it: its region and its blend mode are each a formula, not a
    /// quantity — half a rim is not a region and there is nothing between Multiply and Screen. Three
    /// of the original eight change the render *shape* rather than a number — `blur.directional`
    /// rewrites the pass list from two passes to one, `bloom.input` decides whether the compositor
    /// performs an entire sub-walk into two borrowed textures, and TODO (60)'s `hsvShift.colorize`
    /// swaps what `hueDegrees`/`saturation` mean and the effect's own `displayName` (its own doc: the
    /// same shape as `blur.directional`, reached through `HSVShift` instead of `Blur`) — so none of
    /// the three could be tweened even in principle. `recolor.preserveShading` is a `Bool` like
    /// `noise.monochrome`.
    func testTheNineteenSteppedParametersAreTheStructuralOnes() {
        let stepped = Self.everyMenuEntry
            .flatMap { $0.parameters }
            .filter { $0.animation == .stepped }
            .map(\.id)
        XCTAssertEqual(Set(stepped), [
            "posterize.levels", "posterize.screen",
            "noise.monochrome", "noise.seed",
            "blur.directional", "bloom.input",
            "recolor.preserveShading", "hsvShift.colorize",
            "duplicateOffset.region", "duplicateOffset.blendMode",
            "glare.type", "glare.streaks", "glare.rotate45",
            // TODO (74): an `Int` (blades) and an `Effect.Input`, `bloom.input`'s own shape.
            "lensBlur.blades", "lensBlur.input",
            // TODO (88): an enum, two `Int`s and a `Bool` — a grid with two and a half subdivisions
            // is not a grid, and half a second vanishing point is not one.
            "guide.mode", "guide.subdivisions", "guide.density", "guide.twoPoint",
        ])
    }

    /// The owner's ruling on KEYFRAMES.md §9 question 4: same count tweens element by element,
    /// different counts hold. Only two parameters carry a variable-length list.
    func testTheTwoVariableLengthParametersAreComponentwise() {
        let componentwise = Self.everyMenuEntry
            .flatMap { $0.parameters }
            .filter { $0.animation == .componentwise }
            .map(\.id)
        XCTAssertEqual(Set(componentwise), ["curves.points", "gradientMap.stops"])
    }

    /// 59 `Double`s plus three colours (`Bloom.color`, `Outline.color`, `DuplicateOffset.color`),
    /// each of whose four channels tween as one value with a fixed count — which is why they are
    /// continuous rather than componentwise. 24 doubles and one colour the day the table was written;
    /// TODO (60) added `sobel.gain` (a double) and `bloom.color` (a colour); the Computer Screen's
    /// six, every one a continuous `Double`, brought the doubles to 31; TODO (61)'s Duplicate Offset
    /// added six more doubles (the box's five and an opacity) and a colour; TODO (63)'s Glare added
    /// six more (threshold, intensity, angle, fade, length, size — `streaks` is `.stepped`, an `Int`)
    /// and no colour of its own, bringing the doubles to 43; and its Colour Wheels sixteen more, four
    /// per wheel, every one a `Double` — a hue is an angle but it is a number the wheel writes, and
    /// `params` wraps it — bringing the doubles to 59. Dither/Halftone/Hue Colorize add none of
    /// their own — `hsvShift.colorize` is `.stepped`, not `.continuous` — so the same dedup this
    /// file's header comment names keeps the count from tripling what Posterize and HSV Shift each
    /// contribute.
    func testSeventyFiveParametersAreContinuous() {
        let continuous = Self.everyMenuEntry
            .filter {
                if case .blur(let b) = $0 { return !b.isDirectional }
                if case .posterize(let post) = $0 { return post.screen == .none }
                if case .hsvShift(let hsv) = $0 { return !hsv.colorize }
                return true
            }
            .flatMap { $0.parameters }
            .filter { $0.animation == .continuous }
        // TODO (74)'s Lens Blur: three more doubles (radius, threshold, boost), no colour.
        // TODO (88)'s Guide: nine doubles and its line colour, the fourth.
        XCTAssertEqual(continuous.count, 75)
        // Bloom precedes Outline precedes Duplicate Offset precedes the Guide in `everyMenuEntry`.
        XCTAssertEqual(continuous.filter { $0.value == .colour }.map(\.id),
                       ["bloom.color", "outline.color", "duplicateOffset.color", "guide.color"])
        XCTAssertEqual(continuous.filter { $0.value == .double }.count, 71)
    }

    /// **`recolor.entries` is the one un-animatable parameter** — TODO (60)'s ruling that the
    /// from/to colours are not keyframeable in this version, because a variable-length list of
    /// colours is a variable number of channels and `TargetChannel`'s table does not describe one.
    /// Until it, nothing answered `.notAnimatable`; the case existed so a parameter that genuinely
    /// cannot be animated would not inherit `.stepped` by default, and this is that parameter.
    func testTheRecolourEntriesAreTheOneUnanimatableParameter() {
        let unanimatable = Self.everyMenuEntry.flatMap { $0.parameters }
            .filter { $0.animation == .notAnimatable }
            .map(\.id)
        XCTAssertEqual(unanimatable, ["recolor.entries"])
        XCTAssertEqual(parameter("recolor.entries", of: .recolor(Effect.Recolor()))?.value, .recolorEntries)
        XCTAssertFalse(parameter("recolor.entries", of: .recolor(Effect.Recolor()))?.isScalarAnimatable ?? true,
                       "No scalar curve may be pointed at the list")
    }

    // MARK: - The UI range and the model domain are two different facts

    /// **Every place the slider stops short of what the model accepts.** The blur radii are the
    /// headline — `maxBlurTaps` is 128 and the slider caps at 64 — but the grades clamp nothing at
    /// all, so most of the table's domains are infinite in both directions.
    func testTheModelDomainIsWiderThanTheSliderWhereverTheModelSaysSo() {
        // `tapCount` clamps to `maxBlurTaps`, and three effects reach it.
        for (id, effect, uiTop) in [
            ("blur.radius", Effect.blur(Effect.Blur()), 64.0),
            ("bloom.radius", Effect.bloom(Effect.Bloom()), 64.0),
            ("sharpen.radius", Effect.sharpen(Effect.Sharpen()), 32.0),
        ] {
            let p = parameter(id, of: effect)
            XCTAssertEqual(p?.uiRange?.upperBound, uiTop)
            XCTAssertEqual(p?.modelDomain.upperBound, 128, "\(id) reaches maxBlurTaps")
        }

        // `Sharpen.amount`'s own doc: negative is deliberately reachable, and `amount: -1`
        // reproduces a plain blur byte for byte.
        let amount = parameter("sharpen.amount", of: .sharpen(Effect.Sharpen()))
        XCTAssertEqual(amount?.uiRange, 0...4)
        XCTAssertTrue(amount?.modelDomain.contains(-1) == true,
                      "amount: -1 is the pinned blur identity and must be keyable")

        // `params` floors levels at 2 and imposes no ceiling; the 32 is the slider's alone.
        let levels = parameter("posterize.levels", of: .posterize(Effect.Posterize()))
        XCTAssertEqual(levels?.uiRange, 2...32)
        XCTAssertEqual(levels?.modelDomain.lowerBound, 2)
        XCTAssertEqual(levels?.modelDomain.upperBound, .infinity)

        // `max(intensity, 0)` — floored, never capped.
        let intensity = parameter("bloom.intensity", of: .bloom(Effect.Bloom()))
        XCTAssertEqual(intensity?.uiRange, 0...4)
        XCTAssertEqual(intensity?.modelDomain, 0...(.infinity))

        // TODO (60). `max(gain, 0)` — the same shape as `bloom.intensity` two lines up.
        let gain = parameter("sobel.gain", of: .sobel(Effect.Sobel()))
        XCTAssertEqual(gain?.uiRange, 0.25...8)
        XCTAssertEqual(gain?.modelDomain, 0...(.infinity))

        // Outline is the one parameter where the two agree exactly: the slider's ceiling *is*
        // `maxOutlineRadius`, which is also what `params` clamps to.
        let width = parameter("outline.width", of: .outline(Effect.Outline()))
        XCTAssertEqual(width?.uiRange, 0...Effect.maxOutlineRadius)
        XCTAssertEqual(width?.modelDomain, 0...Effect.maxOutlineRadius)

        // The two that clamp to exactly their slider range.
        XCTAssertEqual(parameter("bloom.threshold", of: .bloom(Effect.Bloom()))?.modelDomain, 0...1)
        XCTAssertEqual(parameter("outline.threshold", of: .outline(Effect.Outline()))?.modelDomain, 0...1)

        // And the Computer Screen's four strengths, which `params` clamps the same way; its period is
        // floored at 1 and capped by nothing, and its fringe is signed — negative swaps red and blue.
        let screen = Effect.crtScreen(Effect.CRTScreen())
        for id in ["crtScreen.scanlines", "crtScreen.apertureMask", "crtScreen.curvature", "crtScreen.vignette"] {
            XCTAssertEqual(parameter(id, of: screen)?.modelDomain, 0...1, id)
            XCTAssertEqual(parameter(id, of: screen)?.uiRange, 0...1, id)
        }
        XCTAssertEqual(parameter("crtScreen.scanlinePeriod", of: screen)?.modelDomain, 1...(.infinity))
        XCTAssertEqual(parameter("crtScreen.aberration", of: screen)?.modelDomain, EffectParameter.unbounded)
        XCTAssertTrue(parameter("crtScreen.aberration", of: screen)?.modelDomain.contains(-2) == true,
                      "A negative fringe is a real picture and must be keyable")
    }

    /// The grades guard rather than clamp, so a key outside the slider's travel is meaningful for
    /// every one of them.
    func testTheGradesHaveNoModelBoundAtAll() {
        let unbounded = [
            ("levels.inputBlack", Effect.levels(Effect.Levels())),
            ("levels.inputWhite", Effect.levels(Effect.Levels())),
            ("levels.outputBlack", Effect.levels(Effect.Levels())),
            ("levels.outputWhite", Effect.levels(Effect.Levels())),
            ("brightnessContrast.brightness", .brightnessContrast(Effect.BrightnessContrast())),
            ("brightnessContrast.contrast", .brightnessContrast(Effect.BrightnessContrast())),
            ("hsvShift.hue", .hsvShift(Effect.HSVShift())),
            ("hsvShift.saturation", .hsvShift(Effect.HSVShift())),
            ("hsvShift.value", .hsvShift(Effect.HSVShift())),
            ("gradientMap.mix", .gradientMap(Effect.GradientMap())),
            ("chromaticAberration.offsetX", .chromaticAberration(Effect.ChromaticAberration())),
            ("chromaticAberration.offsetY", .chromaticAberration(Effect.ChromaticAberration())),
            ("posterize.screenStrength", .posterize(Effect.Posterize())),
            ("noise.amount", .noise(Effect.Noise())),
            ("blur.angle", .blur(Effect.Blur())),
            ("sharpen.amount", .sharpen(Effect.Sharpen())),
        ]
        for (id, effect) in unbounded {
            XCTAssertEqual(parameter(id, of: effect)?.modelDomain, EffectParameter.unbounded, id)
        }
        // `transfer` skips the power when gamma <= 0, so gamma is the one grade with a floor.
        XCTAssertEqual(parameter("levels.gamma", of: .levels(Effect.Levels()))?.modelDomain,
                       0...(.infinity))
    }

    // MARK: - Quantisation

    /// **The trap a graph editor has to say out loud.** `tapCount` rounds a radius to whole pixels
    /// before either backend sees it, so radius 8.0 and 8.4 render byte-identically and a smoothly
    /// keyframed ramp comes out in integer steps. It is not only the blur's — bloom's, sharpen's and
    /// TODO (63)'s Glare's `length` all reach the same function (Fog Glow's `size` does not: it never
    /// reaches `tapCount` at all, since it delegates straight to `Bloom.radius`, itself already here).
    func testFourRadiiAreRoundedByTheRenderPath() {
        let rounded = Self.everyMenuEntry
            .flatMap { $0.parameters }
            .filter { $0.quantisation == .roundedByTheRenderPath }
            .map(\.id)
        XCTAssertEqual(Set(rounded), ["blur.radius", "bloom.radius", "sharpen.radius", "glare.length"])

        // The measurement behind the claim: two radii inside one pixel, one pass list.
        XCTAssertEqual(Effect.blur(Effect.Blur(radius: 8.0)).passes,
                       Effect.blur(Effect.Blur(radius: 8.4)).passes)
        XCTAssertNotEqual(Effect.blur(Effect.Blur(radius: 8.0)).passes,
                          Effect.blur(Effect.Blur(radius: 8.6)).passes)

        // Outline sidesteps it — `params` puts the fractional width in `amount`, not in `taps` —
        // and the table records that by leaving it continuous.
        XCTAssertEqual(parameter("outline.width", of: .outline(Effect.Outline()))?.quantisation,
                       .continuous)
        XCTAssertNotEqual(Effect.outline(Effect.Outline(width: 2.0)).params.amount,
                          Effect.outline(Effect.Outline(width: 2.4)).params.amount)
    }

    func testTheIntegralParametersAreTheOnesWhoseFieldIsNotADouble() {
        let integral = Self.everyMenuEntry
            .flatMap { $0.parameters }
            .filter { $0.quantisation == .integral }
            .map(\.id)
        XCTAssertEqual(Set(integral), [
            "posterize.levels", "posterize.screen",
            "noise.monochrome", "noise.seed",
            "blur.directional", "bloom.input",
            "recolor.preserveShading", "hsvShift.colorize",
            // TODO (61): two enums, a region and a blend mode.
            "duplicateOffset.region", "duplicateOffset.blendMode",
            // TODO (63): an enum, an `Int` and a `Bool`.
            "glare.type", "glare.streaks", "glare.rotate45",
            // TODO (74): an `Int` and an enum.
            "lensBlur.blades", "lensBlur.input",
            // TODO (88): an enum, two `Int`s and a `Bool`.
            "guide.mode", "guide.subdivisions", "guide.density", "guide.twoPoint",
        ])
    }

    // MARK: - The scalar bridge

    /// Read a value, write a different one, read it back. Covers all 36 scalar parameters, which is
    /// what a keyframe channel actually drives.
    func testEveryScalarParameterRoundTripsThroughReadAndWrite() {
        for effect in Self.everyMenuEntry {
            for parameter in effect.parameters where parameter.read(effect) != nil {
                // A value inside the model domain and distinct from the default.
                let probe: Double
                switch parameter.value {
                case .boolean:         probe = parameter.read(effect) == 0 ? 1 : 0
                case .option:          probe = parameter.modelDomain.upperBound
                case .unsignedInteger: probe = 4242
                case .integer:         probe = 7
                default:               probe = min(max(0.375, parameter.uiRange?.lowerBound ?? 0),
                                                   parameter.uiRange?.upperBound ?? 1)
                }
                let written = parameter.write(effect, probe)
                XCTAssertEqual(parameter.read(written) ?? .nan, probe, accuracy: 1e-9,
                               "\(parameter.id) did not read back what was written")
                // Writing a parameter must never change *which* effect this is, with the exceptions
                // that are exactly what splits one case across two-or-three menu entries:
                // `blur.directional` (Gaussian/Directional Blur), `posterize.screen` (TODO (60)'s
                // Posterize/Dither/Halftone) and `hsvShift.colorize` (TODO (60)'s HSV Shift/Hue
                // Colorize).
                XCTAssertTrue(written.displayName == effect.displayName
                              || parameter.id == "blur.directional"
                              || parameter.id == "posterize.screen"
                              || parameter.id == "hsvShift.colorize",
                              "\(parameter.id) changed which effect this is")
            }
        }
    }

    /// A write through the wrong case is the identity, not a crash and not a silent conversion —
    /// the property that lets a channel survive the artist changing the effect out from under it.
    func testWritingThroughTheWrongCaseChangesNothing() {
        let bloom = Effect.bloom(Effect.Bloom())
        let radius = parameter("blur.radius", of: .blur(Effect.Blur()))
        XCTAssertNil(radius?.read(bloom))
        XCTAssertEqual(radius?.write(bloom, 40), bloom)
    }

    /// The five compound values have no single number, so the scalar bridge refuses them rather
    /// than half-addressing one. Four need a channel that speaks their own type; the recolour's
    /// list is ruled to have none at all.
    func testCompoundParametersHaveNoScalarBridge() {
        let compound: [(String, Effect)] = [
            ("curves.points", .curves(Effect.Curves())),
            ("gradientMap.stops", .gradientMap(Effect.GradientMap())),
            ("outline.color", .outline(Effect.Outline())),
            ("recolor.entries", .recolor(Effect.Recolor())),
            ("bloom.color", .bloom(Effect.Bloom())),
        ]
        for (id, effect) in compound {
            let p = parameter(id, of: effect)
            XCTAssertNil(p?.read(effect), "\(id) must not pretend to be a scalar")
            XCTAssertEqual(p?.write(effect, 0.5), effect, "\(id) must not accept a scalar write")
        }
    }

    /// An option addresses every case of its enum by index, in `allCases` order.
    func testTheOptionBridgeReachesEveryCase() {
        let screen = parameter("posterize.screen", of: .posterize(Effect.Posterize()))
        XCTAssertEqual(screen?.modelDomain, 0...2)
        for (index, expected) in Effect.Screen.allCases.enumerated() {
            let written = screen?.write(.posterize(Effect.Posterize()), Double(index))
            guard case .posterize(let p)? = written else { return XCTFail("not a posterize") }
            XCTAssertEqual(p.screen, expected)
        }
        // TODO (60). The write also renames the effect — Dither and Halftone are Posterize with this
        // field set, the Blur precedent — which is the model-level half of `EffectCatalog.isCurrent`
        // ticking the right menu row; `EffectCatalog` itself is SwiftUI and unreachable from this
        // target (this file's own header), so an XCUITest is the other half.
        XCTAssertEqual(screen?.write(.posterize(Effect.Posterize()), 0).displayName, "Posterize")
        XCTAssertEqual(screen?.write(.posterize(Effect.Posterize()), 1).displayName, "Dither")
        XCTAssertEqual(screen?.write(.posterize(Effect.Posterize()), 2).displayName, "Halftone")

        let input = parameter("bloom.input", of: .bloom(Effect.Bloom()))
        XCTAssertEqual(input?.modelDomain, 0...1)
        for (index, expected) in Effect.Input.allCases.enumerated() {
            let written = input?.write(.bloom(Effect.Bloom()), Double(index))
            guard case .bloom(let p)? = written else { return XCTFail("not a bloom") }
            XCTAssertEqual(p.input, expected)
        }
    }

    /// **TODO (60)'s boolean twin of the option-bridge test above.** `hsvShift.colorize`'s write
    /// also renames the effect — the model-level half of Hue Colorize's menu entry ticking correctly,
    /// the same argument `testTheOptionBridgeReachesEveryCase` makes for `posterize.screen`.
    func testTheColorizeBridgeRenamesTheEffect() {
        let colorize = parameter("hsvShift.colorize", of: .hsvShift(Effect.HSVShift()))
        XCTAssertEqual(colorize?.write(.hsvShift(Effect.HSVShift()), 0).displayName, "HSV Shift")
        XCTAssertEqual(colorize?.write(.hsvShift(Effect.HSVShift()), 1).displayName, "Hue Colorize")
    }

    /// The `Int` bridge rounds the way the settings bar's Levels slider already did.
    func testTheIntegerBridgeRoundsRatherThanTruncates() {
        let levels = parameter("posterize.levels", of: .posterize(Effect.Posterize()))
        guard case .posterize(let p)? = levels?.write(.posterize(Effect.Posterize()), 6.7) else {
            return XCTFail("not a posterize")
        }
        XCTAssertEqual(p.levels, 7)
    }

    /// A seed is a `UInt32`, and a channel evaluating below 0 or above its range must not trap.
    func testTheSeedBridgeClampsRatherThanTraps() {
        let seed = parameter("noise.seed", of: .noise(Effect.Noise()))
        guard case .noise(let low)? = seed?.write(.noise(Effect.Noise()), -5) else {
            return XCTFail("not a noise")
        }
        XCTAssertEqual(low.seed, 0)
        guard case .noise(let high)? = seed?.write(.noise(Effect.Noise()), 1e18) else {
            return XCTFail("not a noise")
        }
        XCTAssertEqual(high.seed, UInt32.max)
    }

    // MARK: - The address space is not `EffectParams`

    /// **`EffectParams` cannot be the address space, and this is why in code.** Levels' five knobs
    /// and the whole Curves editor resolve into `lookupTable` and contribute *nothing* to it, so a
    /// track addressed through it would drive a value the render never reads.
    func testEffectParamsIsLossyForLevelsAndCurves() {
        XCTAssertEqual(Effect.levels(Effect.Levels(inputBlack: 0.2, gamma: 2.2)).params,
                       Effect.levels(Effect.Levels()).params,
                       "Levels contributes nothing to EffectParams — it resolves into lookupTable")
        XCTAssertNotEqual(Effect.levels(Effect.Levels(inputBlack: 0.2, gamma: 2.2)).lookupTable,
                          Effect.levels(Effect.Levels()).lookupTable)

        // ... and aliased: one `amount` field carries four unrelated quantities.
        XCTAssertEqual(Effect.sobel(Effect.Sobel()).params.amount,
                       Float(1.0 / 20.0.squareRoot()), accuracy: 1e-6)
        XCTAssertEqual(Effect.outline(Effect.Outline(width: 3)).params.amount, 3,
                       "Outline's *width* rides EffectParams.amount")
        XCTAssertEqual(Effect.noise(Effect.Noise(amount: 0.25)).params.amount, 0.25)
        XCTAssertEqual(Effect.sharpen(Effect.Sharpen(amount: 2)).params.amount, 2)

        // TODO (60). `gain` folds into the same scalar the fixed divisor already occupies — on top
        // of it, not instead of it, so gain 1 (the default) is unchanged and gain 2 doubles it exactly.
        XCTAssertEqual(Effect.sobel(Effect.Sobel(gain: 2)).params.amount,
                       Float(2.0 / 20.0.squareRoot()), accuracy: 1e-6,
                       "gain multiplies the fixed divisor rather than replacing it")
    }
}
