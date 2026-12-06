import Foundation

// MARK: - Effects
//
// LAYER_COMPOSITING.md §4.4 and §7's Tier 3. **This file is the abstraction every later effect
// inherits**, so its shape matters more than the seven kernels it currently describes.
//
// **An effect knows nothing about which wrapper produced its input.** §4.4 ships every effect twice
// — as a stack layer (`LayerKind.compositing`, grading the accumulated backdrop within its own
// container) and as a 1-input node (grading its slot) — and says only the input-resolution rule
// differs. So an `Effect` is a colour transform and holds no reference to a layer, a slot, a
// container, or a tree. That is what lets one value serve both forms, and it is the reason the
// reserved `LayerKind.compositing` case can hold one: the layer supplies the texture, this supplies
// the transform.
//
// **Both backends consume the same derived values, and neither switches on the enum.** `passes`,
// `lookupTable` and `weights` are what `applyEffect` in `Composite.metal` is bound to and what
// `EffectReference.apply` reads. An effect's *interpretation* — which knob means what, how a curve
// becomes a table, how a radius becomes a set of convolution weights — happens exactly once, here, in
// Swift. The alternative (each backend destructuring the associated values itself) is two places to
// get a parameter's meaning wrong, and the way it fails is a picture that differs between GPU and CPU
// for reasons nothing to do with the arithmetic under test.
//
// **A multi-pass effect declares itself by returning more than one `EffectPass`, and nothing else
// about it is special.** `passes` is a list of (kind, parameter block) pairs, and both backends run
// the list in order, feeding each pass the previous one's output. A per-pixel effect returns one
// element and its encode path is the single dispatch it always was — no intermediate is allocated, no
// branch is taken, nothing is paid. A separable blur returns two elements differing only in their step
// vector; bloom returns four. The kernel is never told "which pass is this": a pass is fully described
// by the parameters it carries, so pass identity is data rather than a branch, and the same code that
// runs one dispatch runs four. See `Effect.passes` for why that is stated as a step vector rather than
// a pass index.
//
// That is `MaskResolver`'s pattern rather than a new one: §6.3's threshold is resolved once on the
// CPU and both backends receive the finished coverage, for the same reason. It buys exactness on the
// resolved part and costs a real thing, which is worth stating plainly — **a parity sweep cannot
// catch a mistake in the resolution itself**, because both sides make it identically. What catches
// that is a spot check against a value computed from the published formula, which is why
// `EffectParityLogicTests` has both shapes of test and not just the sweep.
//
// **A *grade* never changes alpha** (see `EffectReference.apply`), which is what makes one composable
// as an adjustment: it regrades what is there without reshaping it. **Blur and bloom do change alpha,
// and that is not an exception being tolerated — it is what those two effects are.** A Gaussian blur
// that left coverage alone would soften the colour inside a shape and leave its silhouette razor
// sharp, which is not a blur; a glow that could not spread past the artwork's own coverage would not
// be visible at all, since a glow is by definition the light outside the thing emitting it. So the
// contract is per effect and `Effect.reshapesCoverage` states it in code rather than in prose:
// everything that answers false is pinned byte-for-byte on alpha by `testNoEffectChangesAlpha`, and
// the five that answer true are pinned instead on the property that actually matters for them, which is
// that they convolve *premultiplied* values so colour and coverage stay in step (a blur of
// unpremultiplied colour pulls in the colour of pixels that are not there — the same argument
// `ChromaticAberration` already makes about its bilinear tap).

/// One Tier 3 effect and the parameters it runs with.
///
/// An enum with associated values rather than a kind-plus-every-parameter struct, for the reason
/// `BlendMode`'s exhaustive switches give: a Brightness effect cannot carry a gradient's stops, and
/// adding a case fails to compile in `kindCode`, `params`, `lookupTable` and `displayName` until
/// someone has decided what it does in each. A struct with one field per effect would carry seven
/// sets of dead parameters through every document and would make "which of these is live" a runtime
/// question.
enum Effect: Equatable {
    /// The five-knob transfer function every levels UI is, resolved into `lookupTable`.
    case levels(Levels)
    /// An arbitrary tone curve through control points — the same table as `levels`, built differently.
    case curves(Curves)
    case brightnessContrast(BrightnessContrast)
    case hsvShift(HSVShift)
    case gradientMap(GradientMap)
    case chromaticAberration(ChromaticAberration)
    /// Posterize, ordered dither and halftone: one quantizer, three screens (§7 lists them as one item).
    case posterize(Posterize)
    case noise(Noise)
    /// Gaussian and directional, which are the same 1D convolution run twice and once (§7's "separable,
    /// two passes" item — the first effect in this file that is not one dispatch).
    case blur(Blur)
    /// Threshold, blur, add — §7's "nearly free once blur exists", and it is: two small kernel cases
    /// and a four-element pass list, with no new plumbing anywhere.
    case bloom(Bloom)

    /// **The 3×3 Sobel gradient magnitude of `Lum`, one direct pass.** §7 pairs it with Outline: "it
    /// can derive line art from a painting". It reads a 3×3 neighbourhood of the *premultiplied* texel
    /// directly — never unpremultiplied, the same convention `blur1D` follows — so a transparency edge
    /// and a colour edge are the same kind of gradient and the impulse fixture (opaque on transparent)
    /// exercises exactly what a painted line-art edge needs. The output is `(m, m, m, a)` clamped to
    /// `rgb <= a`, where `m` is the normalized magnitude and `a` is the coverage the kernel was handed:
    /// an edge map over whatever image it was given, opaque exactly where that image was. It replaces
    /// the image rather than being mixed over it — see `reshapesCoverage`.
    case sobel(Sobel)
    /// **Sharpen / unsharp mask: `x + amount·(x − blur_r(x))`.** Fits the multi-pass contract with zero
    /// new plumbing — see `Sharpen`'s doc for the three-pass shape, which is bloom's combine shape
    /// exactly, and for what "amount" operates on.
    case sharpen(Sharpen)
    /// **Outline / stroke around alpha — one direct disc gather.** Exact Euclidean distance, not the
    /// L∞ a pair of separable max passes would give (which paints a square ring around a round shape).
    /// See `Outline` and `Effect.maxOutlineRadius` for the cost that choice buys.
    case outline(Outline)
    /// **Recolour — After Effects' *Change to Color*, TODO (60), designed 2026-09-10.** An ordered
    /// list of from→to pairs, each with a tolerance measured in **Oklab** and a softness beside it;
    /// the first entry that claims a pixel wins, and shading inside a matched region is kept by
    /// default. One per-pixel pass, no neighbourhood. See `Recolor` for the four rulings.
    case recolor(Recolor)
    /// **Computer Screen — TODO (60)'s "mimics that computer screen look", designed 2026-09-11.** Six
    /// ingredients in one gather pass — scanlines, an RGB subpixel mask, barrel curvature, a vignette
    /// and a radial colour fringe — behind named presets that *write the fields* rather than being
    /// stored. Each ingredient is zero-able on its own and the effect is the identity when all are.
    /// See `CRTScreen` for what each knob means and why bloom is not among them.
    case crtScreen(CRTScreen)
    /// **Duplicate Offset — TRANSFORM_LAYER.md §3.4 and §5.6, TODO (61) stage 6, designed
    /// 2026-09-11.** A copy of the drawing beneath, flattened to one colour, slid, resized and turned
    /// through a box, and painted back *inside the original's own coverage* under a layer blend mode
    /// — on the rim (where the original is and the copy is not) or the intersection (where both are).
    /// Two passes on both backends: the resample, then the combine. See `DuplicateOffset` for the
    /// coverage rule and the five scalars the box writes.
    case duplicateOffset(DuplicateOffset)
    /// **Glare — Blender's compositor Glare node, TODO (63), designed 2026-09-12.** A `type` picker
    /// over three looks (Streaks, Simple Star, Fog Glow) rather than a mode of Bloom, because the
    /// parameters differ per type. Streaks and Simple Star share one kernel — a fused threshold +
    /// N-direction gather + additive combine, three passes whatever `streaks` is, reusing Bloom's own
    /// threshold and combine kinds (`Sharpen`'s precedent for sharing a code) — and Fog Glow
    /// **is** `Effect.bloom` at a derived radius, reached by literal delegation rather than a second
    /// copy of its passes. See `Glare` for the four rulings and why Ghosts did not ship.
    case glare(Glare)
    /// **Colour Wheels — Lumetri's four-way corrector, TODO (63), designed 2026-09-13.** Shadows,
    /// Midtones, Highlights and Global, each a hue-and-saturation offset applied in Oklab with a
    /// luminance lift and a strength beside it; the three tonal ranges are smooth weights on the
    /// pixel's own `L` that partition unity. One per-pixel pass, no neighbourhood. See `ColorWheels`
    /// for the shape of the weights and for how a keyed hue tweens.
    case colorWheels(ColorWheels)
    /// **Lens Blur — a defocused lens, TODO (74), designed 2026-09-17.** One gather over a fixed
    /// disc of `lensBlurSampleCount` samples (a Vogel spiral, shaped into a polygon by `blades`),
    /// each sample weighted up by how far its brightness sits above a threshold so highlights bloom
    /// into bright discs — the bokeh a Gaussian cannot make, since a Gaussian's weights never depend
    /// on what they land on. One pass, no intermediate. See `LensBlur` for the four knobs and the
    /// weighting, and `lensBlurSampleOffsets` for the sample set both backends are handed.
    case lensBlur(LensBlur)
    /// **Guide — a drawing guide drawn over the picture, TODO (88), designed 2026-09-17.** Grid,
    /// isometric or perspective lines in frame coordinates at full resolution, composited over
    /// whatever the layer sits on at a colour and opacity of the artist's. A per-pixel grade in the
    /// strict sense — alpha untouched, nothing drawn where nothing is — reached through the same
    /// unpremultiply/regrade/re-premultiply wrapper Noise and the dither are, since like them it is a
    /// function of the pixel's *position*. It replaced the Actions menu's "Drawing Guide" stub. See
    /// `Guide` for the three modes and what each reads.
    case guide(Guide)

    /// The label an effect picker shows, written out for the reason `BlendMode.displayName` is.
    var displayName: String {
        switch self {
        case .levels:              return "Levels"
        case .curves:              return "Curves"
        case .brightnessContrast:  return "Brightness / Contrast"
        // TODO (65), 2026-09-13: **no longer a menu-identity split.** `colorize` swaps what
        // `hueDegrees`/`saturation` mean (an absolute target instead of a relative shift) and still
        // earns its own name here — the layer row and the settings bar's own title both read better
        // naming which mode is live — but the two readings are one catalogue entry now, reached by
        // the `hsvShift.colorize` toggle rather than by picking a second row (the owner: *"I'm not
        // sure why HSV Shift and Hue Colorize are two different options. Make them one with just a
        // toggle."*). `EffectCatalog.isCurrent` special-cases `.hsvShift` for exactly this — the one
        // case where two different `displayName`s must still tick the same row — rather than keying
        // on this string, which is the Blur/Posterize precedent it can no longer share.
        case .hsvShift(let hsv):
            switch hsv.colorModel {
            case .hsv: return hsv.colorize ? "Hue Colorize" : "HSV Shift"
            case .hsl: return hsv.colorize ? "HSL Colorize" : "HSL Shift"
            }
        case .gradientMap:         return "Gradient Map"
        case .chromaticAberration: return "Chromatic Aberration"
        // TODO (60). Dither and Halftone are `Posterize` with its `screen` set — §7 already grouped
        // the three as one quantizer, three screens, and `Blur.isDirectional` is the precedent for
        // stating that as a `displayName` split rather than a third and fourth `case`.
        case .posterize(let post):
            switch post.screen {
            case .none:     return "Posterize"
            case .ordered:  return "Dither"
            case .halftone: return "Halftone"
            }
        case .noise:               return "Noise"
        case .blur(let blur):      return blur.isDirectional ? "Directional Blur" : "Gaussian Blur"
        case .bloom:               return "Bloom"
        case .sobel:               return "Sobel"
        case .sharpen:             return "Sharpen"
        case .outline:             return "Outline"
        case .recolor:             return "Recolour"
        case .crtScreen:           return "Computer Screen"
        case .duplicateOffset:     return "Duplicate Offset"
        case .glare:               return "Glare"
        case .colorWheels:         return "Colour Wheels"
        case .lensBlur:            return "Lens Blur"
        case .guide:               return "Guide"
        }
    }

    /// Whether this effect may change alpha. **False for every grade, true for blur, bloom, Sobel,
    /// sharpen and outline** — the file header's argument for blur and bloom (a blur that left the
    /// silhouette sharp is not a blur) applies to all three of the newer effects for their own reasons:
    /// Sobel replaces the image with an edge map, sharpen's combine operates on the full premultiplied
    /// vector exactly as bloom's does, and an outline by definition paints coverage where the shape had
    /// none.
    ///
    /// **Sobel's `true` became conservative rather than descriptive on 2026-08-27, and is left that
    /// way deliberately.** It now writes back the coverage it was handed (`sobel` in either backend),
    /// so its alpha out equals its alpha in on every fixture and it does not in fact move coverage.
    /// It stays `true` because what answers false here is pinned byte-for-byte on alpha as a *grade* —
    /// something that regrades what is there without replacing it — and an edge map is not one.
    /// Moving it is a ruling of its own, not a consequence of deleting a control.
    ///
    /// Stated as a property rather than a comment because it is the precondition of a test: everything
    /// answering false is swept for byte-exact alpha, and a grade that quietly started reshaping
    /// coverage would have to come here and say so first.
    ///
    /// **Computer Screen is the sixth, for curvature.** A barrel-bent picture no longer reaches its own
    /// corners, and a texel pulled from outside the image is transparent (`crtScreen` in either
    /// backend) — so coverage moves where the curvature is non-zero, and it is pinned like the
    /// other five on convolving *premultiplied* texels rather than on alpha equality.
    ///
    /// **Duplicate Offset answers false, and that is a property of its two regions rather than a
    /// choice.** Rim is `orig − dup` and intersection is `orig ∩ dup`, both subsets of the
    /// original's coverage (TRANSFORM_LAYER.md §2 ruling 14), so the combine writes the alpha it was
    /// handed back byte for byte and paints colour only under it — an adjustment in the strict sense,
    /// which is what lets it sit anywhere in a tree, and what `testNoEffectChangesAlpha`'s sweep pins.
    var reshapesCoverage: Bool {
        switch self {
        // **Glare, for Bloom's reason.** A streak paints where there was no ink — the seventh
        // effect that reshapes coverage rather than regrading what is there. **Lens Blur for
        // Blur's**: a defocus that left the silhouette sharp would not be a defocus.
        case .blur, .bloom, .sobel, .sharpen, .outline, .crtScreen, .glare, .lensBlur: return true
        default:                                                                      return false
        }
    }

    /// **How Bake carries this effect into the drawings beneath it** — TODO (131).
    enum BakeRoute: Equatable {
        /// One colour in, one colour out, wherever it sits: the effect is a function of the colour of
        /// the pixel and nothing else, so it can be applied to the colour of each stroke, fill and
        /// piece of text, and the drawing stays a drawing.
        case colour
        /// The result depends on where the pixel is or on its neighbours, so no per-object colour
        /// stands for it: the layer's pixels are graded, and a vector layer becomes a raster layer.
        case pixels
    }

    /// **The route Bake takes for this effect.** Exhaustive with no `default:`, for `input`'s reason:
    /// an effect added later must be forced to say whether it is a function of colour alone.
    ///
    /// `.pixels` is the eight effects that `reshapesCoverage` names — which have to, a blur has no
    /// colour — **and five more that do not reshape coverage but still cannot be a colour**: Noise,
    /// Guide and a dithered or halftoned Posterize are functions of the pixel's *position*, Chromatic
    /// Aberration fringes by *neighbour*, and Duplicate Offset paints a copy of the drawing slid
    /// sideways. Only a flat Posterize quantises colour alone.
    var bakeRoute: BakeRoute {
        switch self {
        case .levels, .curves, .brightnessContrast, .hsvShift, .gradientMap, .recolor, .colorWheels:
            return .colour
        case .posterize(let posterize):
            return posterize.screen == .none ? .colour : .pixels
        case .blur, .bloom, .sobel, .sharpen, .outline, .crtScreen, .glare, .lensBlur,
             .chromaticAberration, .noise, .guide, .duplicateOffset:
            return .pixels
        }
    }

    /// **Which image an effect is handed** — EFFECT_BACKDROP.md §4.
    ///
    /// Until 2026-08-27 there was only one answer and so no property: the live canvas painted the
    /// paper as a `UIView` behind the composite, so every effect graded an accumulator that was
    /// transparent wherever the artist had not painted, and every kernel correctly short-circuited on
    /// alpha 0. That was "every effect and blend mode is masked to the layer's own ink" (`2a0379d5`) —
    /// the kernels were right and the input was wrong. Once the paper is in the accumulator the
    /// question becomes real, because three effects read the accumulator's alpha as **coverage** and
    /// filling paper into it destroys that information.
    enum Input: String, Codable, Equatable, CaseIterable {
        /// Everything below this node, paper included. What a grade wants: a brightness layer over a
        /// white canvas should brighten the canvas.
        case backdrop
        /// Everything below this node with the paper left out — the sub-walk re-run into a fresh
        /// transparent buffer (EFFECT_BACKDROP.md §3 option A), so alpha still means coverage.
        case ink
    }

    /// The §4 table in code. **Exhaustive with no `default:`, deliberately**, for the reason
    /// CLAUDE.md records three times over in `CanvasManager`'s history: a hand-maintained list of
    /// exceptions rots, and a sixteenth effect added later must be *forced* to answer this question
    /// rather than inherit an answer that happens to be wrong for it. `reshapesCoverage` above takes
    /// the other bargain — it has a `default:` — and is the reason this one does not.
    ///
    /// **Nine grades read colour and take the backdrop.** Levels, Curves, Brightness/Contrast, HSV
    /// Shift, Gradient Map, Posterize, Noise and Chromatic Aberration have nothing to say about
    /// shape; Blur convolves premultiplied values and blurring uniform paper is the identity, so an
    /// opaque backdrop changes almost nothing about it.
    ///
    /// **Sharpen is the tenth, and §4's table does not name it** — it lists twelve of the thirteen
    /// cases. `.backdrop` is the answer that needs no new behaviour and is right on its own terms:
    /// sharpen is `x + amount·(x − blur_r(x))`, whose second term is zero across flat paper, so a
    /// uniform backdrop is the identity for it exactly as it is for the blur it is built on.
    ///
    /// **Three read shape instead of colour**, which is why they are here at all:
    /// - **Outline** keys on `src.a > threshold`, so over an opaque backdrop that is true everywhere
    ///   and there is no silhouette left to trace. `.ink` is fixed, not a default — `.backdrop` would
    ///   not be a mode, it would be a no-op.
    /// - **Bloom** thresholds luminance, and white paper is Lum 1.0, so paper-inclusive bloom makes
    ///   the whole canvas a source. Ruled the artist's choice, **defaulting to `.ink`** — which is
    ///   the shipped look, so nothing visibly changes.
    /// - **Sobel** convolves, and it takes the backdrop — **fixed, and with no control**. It writes
    ///   back the coverage it was handed, so over the paper the flat regions are opaque black and the
    ///   edges are bright: what an edge detector conventionally is. That is a change to what ships and
    ///   an artist with a Sobel layer in an open document will see it. It joins the literal list below
    ///   rather than getting a case of its own, even though it reads shape rather than colour, because
    ///   the answer is a constant again.
    ///
    ///   **It had an artist-facing `.ink` setting for a few hours on 2026-08-27 and the owner deleted
    ///   it the same day**: *"drop it. Remember to cleanly remove and delete the feature so no remnants
    ///   of it are left in the code."* EFFECT_BACKDROP.md §5.2 keeps the superseded ruling and §2.2 the
    ///   two measurements that killed it — `(m,m,m,m)` over white paper composites to
    ///   `m·255 + 255(1−m) = 255` for **every** m, so an ink-only Sobel is arithmetically invisible on
    ///   the default paper whatever colour the ink is; and the kernel reads *premultiplied* rgb, so
    ///   black ink is `(0,0,0)` inside the stroke and `(0,0,0)` outside it and an ink-only Sobel finds
    ///   **zero** edges in black line art. The setting was near-useless for the two commonest documents
    ///   there are.
    ///
    /// Bloom's is the one answer here that is the artist's stored choice rather than a fixed one
    /// (EFFECT_BACKDROP.md §6 step 5) — it reads its own `Bloom.input` field, seeded with the ruled
    /// default above, which is why it binds its associated value rather than joining the literal list.
    var input: Input {
        switch self {
        case .levels, .curves, .brightnessContrast, .hsvShift, .gradientMap,
             .posterize, .noise, .chromaticAberration, .blur, .sharpen, .sobel:
            return .backdrop
        // **Recolour reads colour, so it takes the backdrop like the other grades.** TODO (60)
        // records that this is what keeps it off the paper: EFFECT_BACKDROP §2 grades the artist's
        // ink over the paper, and a from-colour the paper happens to match would recolour the paper
        // too — which is what an adjustment layer means, and what the artist's tolerance controls.
        case .recolor:
            return .backdrop
        // **A screen look over paper is the point** (TODO (60)): the scanlines and the mask have
        // to cross the white of the canvas, or the picture is a drawing with stripes on the ink
        // and none on the paper, which is not a monitor. Over the paper the whole frame is the tube.
        case .crtScreen:
            return .backdrop
        case .outline:
            return .ink
        // **Duplicate Offset reads shape, so it is ink like Outline** — TRANSFORM_LAYER.md §3.4. Both
        // of its regions are derived from the original's alpha as *coverage*: over an opaque backdrop
        // the whole frame is "the drawing", the copy of the whole frame slid sideways still covers
        // nearly all of it, and the rim collapses to a sliver at the frame's edge. Fixed, not a
        // default — `.backdrop` would not be a mode, it would be an effect that draws nothing.
        case .duplicateOffset:
            return .ink
        // **Glare reads shape too, and is `.ink` fixed, not a stored choice like Bloom's** — a streak
        // of white paper is the whole canvas glowing, which is not what the three types show off
        // Blender's own reference pictures. Unlike Bloom, Glare has no `input` field to disagree with
        // this later, so there is nothing for a document to drift out of step with.
        case .glare:
            return .ink
        // **Colour Wheels read colour, so they take the backdrop like the other grades** (TODO (63)):
        // a grade over white paper should be able to tint the paper, which is what an adjustment
        // layer means, and every one of its sixteen knobs is about colour rather than shape.
        case .colorWheels:
            return .backdrop
        case .bloom(let params):
            return params.input
        // **Lens Blur is the second stored choice, for Bloom's reason exactly** (TODO (74)): its
        // highlight boost thresholds brightness, and white paper is Lum 1.0, so a paper-inclusive
        // lens blur weights the whole canvas up and bleeds it over the ink. Defaulting to `.ink`
        // keeps the defocus on the drawing; the toggle is there for a painting that covers its
        // paper and wants the bokeh across all of it.
        case .lensBlur(let params):
            return params.input
        // **A guide draws over everything the layer sits on, paper included** (TODO (88)) — it
        // reads no colour and no shape, only where a pixel is, so there is nothing for an ink-only
        // re-walk to change and `.backdrop` costs nothing.
        case .guide:
            return .backdrop
        }
    }
}

// MARK: - Parameters

extension Effect {

    /// Photoshop's and GIMP's Levels, which is also every other implementation of it:
    /// `out = outBlack + (clamp((c - inBlack) / (inWhite - inBlack)) ^ (1/gamma)) * (outWhite - outBlack)`.
    ///
    /// One set of knobs for all three channels — the composite channel of a levels dialog. Per-channel
    /// levels needs no kernel work whatever, because `lookupTable` is already RGBA per entry and the
    /// kernel already indexes each channel with its own value; it is a parameter change here and
    /// nothing else, which is why the table is RGBA rather than a single 256-byte ramp.
    struct Levels: Equatable {
        var inputBlack: Double = 0
        var inputWhite: Double = 1
        /// The midtone slider. Above 1 lifts shadows, below 1 deepens them — `t^(1/gamma)`.
        var gamma: Double = 1
        var outputBlack: Double = 0
        var outputWhite: Double = 1
    }

    /// A tone curve as control points, resolved by **monotone cubic (Fritsch–Carlson) interpolation**.
    ///
    /// Shape-preserving is the whole requirement for a tone curve: a natural cubic spline through the
    /// same points overshoots between them, which on a curve reads as a dark band appearing above a
    /// point the artist dragged up. Fritsch–Carlson is the standard fix and is what the monotonicity
    /// assertion in `EffectParityLogicTests` pins.
    ///
    /// Outside the first and last point the curve holds flat, so a curve that does not start at x = 0
    /// clips rather than extrapolating off the end of the table.
    struct Curves: Equatable {
        var points: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    }

    /// **CSS Filter Effects Module Level 1's `contrast()` and `brightness()`**, in that order.
    ///
    /// A published definition rather than one of the many plausible ones: `contrast(amount)` is the
    /// linear transfer `slope = amount, intercept = 0.5 - 0.5 * amount` and `brightness(amount)` is
    /// `slope = amount, intercept = 0`, so 1 is the identity for both. Choosing the spec matters here
    /// for the same reason phases 5a/7 chose W3C Compositing Level 1 for the blend modes — a
    /// "reasonable" alternative (adding a signed offset, or scaling around black instead of mid-grey)
    /// is a different picture, and there is no way to tell later which one the document was graded
    /// with.
    ///
    /// The spec composes filter functions in list order, and this applies contrast first: it is the
    /// order the two names are written in everywhere, and the result is clamped once at the end rather
    /// than between the two, so a value driven briefly out of range by contrast can be brought back by
    /// brightness instead of being flattened in between.
    ///
    /// **Applied to the stored values, not to linear light.** SVG filter primitives default to
    /// linearRGB; CSS filter *functions* specify sRGB; this app is device-RGB and colour-management-free
    /// end to end (`Composite.metal`'s header is emphatic about why), so the transfer runs on the bytes
    /// as stored. Same convention as the blend modes, which W3C also states in a managed space.
    struct BrightnessContrast: Equatable {
        var brightness: Double = 1
        var contrast: Double = 1
    }

    /// A shift in HSV — hue rotated, saturation and value scaled.
    ///
    /// **Not CSS `hue-rotate()`**, which is a fixed 3×3 matrix approximating a luminance-preserving
    /// rotation and leaves greys grey only by construction. §7 asks for an HSV shift, which is what
    /// Photoshop's and CSP's Hue/Saturation adjustment does, and the difference is visible: a matrix
    /// rotation desaturates saturated primaries as it turns them, an HSV rotation does not.
    ///
    /// The conversion is `ColorMath.rgbToHSB`/`hsbToRGB` — the app's existing one, already used by the
    /// colour picker — which is deliberate: it makes the CPU reference for this effect an
    /// *independently written* implementation rather than a transcription of the shader, so the
    /// measured GPU-vs-CPU delta for HSV is worth more than it would be if both sides came from one
    /// author's hand in one sitting.
    ///
    /// **One effect family over two colour models (TODO 19).** `colorModel` picks the model the three
    /// knobs act in: `.hsv` is everything above; `.hsl` runs the same hue / saturation / third-knob
    /// shift in HSL, where the third knob (`value`, labelled "Lightness") moves *toward white or
    /// black* rather than scaling the brightest channel. The type keeps its HSV name and the
    /// persisted `"hsvShift.*"` addresses stay, for the reason `EffectParameter.id` never changes.
    struct HSVShift: Equatable {
        enum ColorModel: String, Codable, Equatable, CaseIterable {
            case hsv, hsl
        }
        /// Which colour model the knobs act in. Absent in a document saved before HSL existed, which
        /// decodes to `.hsv` — the only model there was.
        var colorModel: ColorModel = .hsv
        /// Degrees, wrapping. Artist-facing units; the conversion helpers take turns.
        ///
        /// **Two meanings, chosen by `colorize` below.** Off, this rotates the pixel's own hue by
        /// this many degrees, exactly as it always has. On, it *is* the hue every pixel takes —
        /// Photoshop's Hue/Saturation → Colorize, the owner's *"color correcting images to look like
        /// the background"* — so the slider's travel is unchanged (hue is cyclic; −180…180 already
        /// covers the wheel either way) and only the kernel's interpretation moves.
        var hueDegrees: Double = 0
        /// Off, a multiplier on the pixel's own saturation (0 flattens it, 2 doubles it, unbounded
        /// above). On, the absolute saturation every pixel takes, clamped 0…1 in the kernel — the UI
        /// range still runs 0…2, which is harmless: a colorize saturation past 1 just holds at fully
        /// saturated rather than doing anything stranger.
        var saturation: Double = 1
        /// **HSL reads it as a lightness move on the same 0…2 travel**, identity 1: below 1 the pixel's
        /// own lightness is scaled toward black (0 is black), above 1 it is lifted toward white
        /// (`l + (1-l)(value-1)`, 2 is white) — "±100%" with the identity in the middle. The slider
        /// shows it that way.
        ///
        /// Unchanged by `colorize` — see its own doc: a multiplier either way, just on a different
        /// base (the pixel's own `V` when off, a lightness-preserving `V` solved for the target hue
        /// and saturation when on).
        var value: Double = 1
        /// **TODO (60) — Hue Colorize, a mode on this effect rather than a new one**, because it is
        /// the same three knobs read a different way: `hueDegrees` and `saturation` stop being a
        /// shift and become the constant every pixel is pushed toward, and `EffectReference`'s
        /// colorize branch solves for the `V` that keeps the pixel's own `Lum` (the `0.3R+0.59G+0.11B`
        /// this file already uses for `GradientMap`) — so a photo takes on the target hue while
        /// keeping its own light and dark, which a naive `hsbToRGB(hue, sat, v * value)` would not:
        /// at high saturation `v` alone cannot reach a mid pixel's `Lum` for every hue (a fully
        /// saturated blue's own ceiling is `Lum ≈ 0.11`), so the solve clamps there and only there —
        /// a physical gamut limit, not a bug, and the reason `HueColorizeEffectLogicTests`'s own
        /// fixtures pick a saturation (0.5, the same figure the catalogue's own prototype used to
        /// carry before TODO (65) removed it as a separate entry) low enough to keep the identity
        /// fixture inside the reachable range at every hue. Default `false` so every document saved
        /// before this field existed decodes into the shift it always was — `HSVShift`'s own
        /// guarantee, extended.
        var colorize: Bool = false
    }

    /// Luminance in, colour out — the gradient sampled at the pixel's own brightness.
    ///
    /// **Luminance is W3C Compositing Level 1's `Lum`** (0.3 R + 0.59 G + 0.11 B), which is not a new
    /// choice: it is the same weighting `Compositor.swift`'s `lum` and `Composite.metal`'s `lum`
    /// already use for Hue/Saturation/Color/Luminosity and Lighter/Darker Color, and "how bright is
    /// this colour" gets one definition in this app rather than two that nearly agree.
    ///
    /// Stop alpha is ignored, because an effect never changes coverage.
    struct GradientMap: Equatable {
        var stops: [GradientStop] = [
            GradientStop(position: 0, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1)),
            GradientStop(position: 1, color: CodableColor(red: 1, green: 1, blue: 1, alpha: 1)),
        ]
        /// 0 leaves the pixel alone, 1 replaces it with the mapped colour.
        var mix: Double = 1
    }

    /// §7's "per-channel UV offset": red sampled at `+offset`, blue at `-offset`, green where it is.
    ///
    /// Directional rather than radial. Radial (scaling each channel's distance from an optical centre)
    /// is what a lens actually does and is the natural next parameter, but it is a second behaviour in
    /// the same kernel, and a displacement stated in pixels is a thing a test can assert exactly.
    ///
    /// Sampling is bilinear with clamp-to-edge, on **premultiplied** texels — which is the whole reason
    /// premultiplied storage exists, since interpolating unpremultiplied colour across an alpha edge
    /// pulls in the colour of pixels that are not there.
    struct ChromaticAberration: Equatable {
        var offsetX: Double = 0
        var offsetY: Double = 0
    }

    /// Quantization to `levels` steps, offset by a screen.
    ///
    /// The three effects §7 groups together are one formula: `floor(c * (n - 1) + d) / (n - 1)`, where
    /// `d` is the screen's value at this pixel. At `d = 0.5` that is plain rounding, which is
    /// posterize; a Bayer matrix in `d` is ordered dithering; a clustered-dot matrix is halftone. So
    /// `screen` selects a table and `screenStrength` fades `d` back toward 0.5, and posterize is the
    /// strength-0 case rather than a separate branch.
    struct Posterize: Equatable {
        /// Steps per channel, at least 2 — two steps is pure black and white.
        var levels: Int = 4
        var screen: Screen = .none
        /// 0 is flat posterize whatever the screen; 1 is the screen at full amplitude.
        var screenStrength: Double = 0
    }

    /// Uniform noise added to colour, from a hash of the pixel's coordinates.
    ///
    /// A hash rather than a random buffer so the grain is a pure function of position and seed — the
    /// same value on both backends, at any canvas size, without either one uploading anything. See
    /// `EffectReference.noiseValue` for why the hash is stated in wrapping 32-bit integer arithmetic
    /// and truncated to 24 bits before it becomes a float.
    struct Noise: Equatable {
        /// Peak deviation, in colour units, of the uniform noise added to each channel.
        var amount: Double = 0
        /// One value per pixel rather than one per channel — grain, rather than colour speckle.
        var isMonochrome: Bool = true
        var seed: UInt32 = 1
    }

    /// Gaussian and directional blur — **one 1D convolution, run on two axes or on one**.
    ///
    /// A Gaussian is separable: convolving with a 2D Gaussian is convolving with a 1D Gaussian
    /// horizontally and then vertically, which turns `O(r²)` taps per pixel into `O(r)` and is the
    /// entire reason §7 calls this the item that needs the ping-pong buffer. A directional (motion)
    /// blur is the *same* 1D convolution run once, along an arbitrary angle rather than along an axis.
    /// So the two are one kernel and one weight table, differing only in the pass list `passes` builds:
    /// two passes stepping `(1, 0)` and `(0, 1)`, or one stepping `(cos θ, sin θ)`.
    ///
    /// **`radius` is the support, and `sigma` is derived as `radius / 3`.** Truncating a Gaussian at 3σ
    /// is the standard rule (it discards ~0.3% of the mass, below a channel step), and stating the knob
    /// as the radius rather than as σ is what every blur UI does — so the artist's number is the one
    /// that says how far the blur actually reaches, and the tap count follows from it rather than
    /// being a second thing to get wrong.
    ///
    /// **Capped at `Effect.maxBlurTaps`.** A blur is the first effect in this file whose cost is not
    /// bounded by the pixel count alone — it is `2 · (2r + 1)` samples per pixel — so the cap is a real
    /// limit rather than a defensive one, and it is here rather than in a UI because both backends have
    /// to agree on what an out-of-range radius means.
    struct Blur: Equatable {
        /// Pixels. 0 is the identity, and exactly so — the pass list collapses to a single centre tap.
        var radius: Double = 0
        /// Only read when `isDirectional`. 0° steps along +x, 90° along +y.
        var angleDegrees: Double = 0
        /// One angled pass instead of two axis-aligned ones. See the type's note: this is not a
        /// different kernel, it is a different pass list over the same one.
        var isDirectional: Bool = false
    }

    /// Threshold, blur, add — the three passes §7 names, plus the blur's own second pass, so four.
    ///
    /// **The bright pass carries its brightness in *coverage*, not in colour.** The threshold pass
    /// scales the whole premultiplied texel by how far the pixel's `Lum` sits above the threshold, so a
    /// pixel just over the line contributes a faint, mostly-transparent glow and one at full white
    /// contributes all of itself. That is what makes the blur that follows spread the glow correctly:
    /// convolving premultiplied values weights each contribution by its own coverage, which is exactly
    /// the "how much light is here" the combine pass then adds.
    ///
    /// Additive rather than screen or lighten, because a glow is light arriving on top of the image and
    /// addition is what light does. The combine pass clamps and then re-imposes `rgb <= a`, since an
    /// additive result can otherwise leave the premultiplied invariant and make a later unpremultiply
    /// produce a colour above 1.
    struct Bloom: Equatable {
        /// `Lum` above which a pixel starts to glow. 1 means nothing glows; 0 means everything does.
        var threshold: Double = 0.75
        /// The glow's reach, in pixels — the same radius `Blur` takes, resolved the same way.
        var radius: Double = 8
        /// How much of the blurred bright pass is added back. 0 is the identity.
        var intensity: Double = 1
        /// EFFECT_BACKDROP.md §4/§6 step 5 — the artist's choice of what Bloom sees. Defaults to
        /// `.ink`, which is today's shipped look, so a document saved before this field existed
        /// decodes into the same picture it already drew.
        var input: Effect.Input = .ink
        /// **TODO (60) — a multiply on the glow before it is added in the combine pass, not a second
        /// grade.** Opaque white is the identity (`(1,1,1) × glow == glow`), which is why it is the
        /// default: a document saved before this field existed decodes into the same picture it
        /// already drew, the same guarantee `input` above makes. The tint's own alpha is ignored —
        /// `intensity` already controls how much glow is added, so a second, weaker way to say the
        /// same thing would just be two knobs fighting over one effect. Precedent is `Outline.color`:
        /// same type, same swatch-opens-a-picker row, same reason a colour can't ride `EffectParams`
        /// as a scalar.
        var color: CodableColor = CodableColor(red: 1, green: 1, blue: 1, alpha: 1)
    }

    /// **TODO (60) — Sobel's one knob**, and the reason it is a knob rather than a second effect: it
    /// scales the same normalized magnitude the fixed divisor already produces, applied *after* that
    /// divisor rather than instead of it (`Effect.params`'s own comment says where). Default 1 is the
    /// identity, so a document saved before this field existed decodes into the same picture it
    /// already drew — the divisor alone, exactly as it always was.
    ///
    /// **This is not the `input` field that lived here for a few hours on 2026-08-27 and was deleted
    /// by the owner's ruling** (`Effect.input`'s Sobel bullet carries the two measurements,
    /// EFFECT_BACKDROP.md §5.2 the superseded ruling). That was a choice of what the kernel reads;
    /// this is a scale on what it computes, and `Sobel`'s own `Codable` conformance below still has no
    /// key named `input` — a document written while that field existed decodes with it ignored, same
    /// as before this struct gained a field of its own.
    struct Sobel: Equatable {
        var gain: Double = 1
    }

    /// The blur half is **exactly** `Effect.blur(Blur(radius: radius))` — same `gaussianHalfKernel`,
    /// same σ = radius/3, same 128-tap cap — which is the load-bearing fact `weights` states in code
    /// and two tests in `EffectMultiPassLogicTests` pin: that the kernel is shared rather than re-typed,
    /// and that `amount: −1` reproduces the plain blur byte for byte (`x + (−1)(x − blur) ≡ blur`).
    ///
    /// **The combine sharpens the whole premultiplied vector, alpha included** — the same shape
    /// `bloomCombine` already has (its two operands are this effect's blurred pass and its own
    /// `original`, clamped and re-imposed the same way) rather than a colour-only combine that would
    /// need the gather kernel to unpremultiply itself. That crisps the silhouette along with the
    /// colour, which is why this is one of the effects `reshapesCoverage` names; an artist who wants
    /// colour-only sharpening with the alpha left soft is a mode this effect does not yet offer.
    struct Sharpen: Equatable {
        /// Pixels — same meaning as `Blur.radius`. 0 makes the blur pass-through, so `amount` cannot
        /// do anything either: see `taps == 0` in `blur1D`.
        var radius: Double = 0
        /// How much of `original − blur` is added back. 0 is the identity for any radius. Negative is
        /// reachable here even before a UI admits it, because `amount: −1` is the strongest cheap test
        /// this effect has — it ties a brand-new combine to the blur kernel already proven by
        /// `EffectMultiPassLogicTests`' impulse-response and separable-vs-direct checks.
        var amount: Double = 0
    }

    /// A stroke painted where alpha is absent within `width` of alpha that is present — §7's "distance
    /// field around alpha". **Outside mode only**: a pixel already part of the shape (`alpha >
    /// threshold`) is left byte-for-byte unchanged, and a pixel outside it within `width` becomes fully
    /// opaque `color`, replacing whatever partial coverage was there.
    ///
    /// `threshold` is the same binary-with-a-threshold shape §6.3's `MaskResolver` uses: one comparison
    /// resolved the same way by both backends rather than a soft ramp, so an alpha sitting exactly on
    /// the line reads as the same side everywhere.
    struct Outline: Equatable {
        /// Pixels, Euclidean. **Capped by `Effect.maxOutlineRadius`, not `Effect.maxBlurTaps`** — a
        /// disc gather is `O((2r+1)²)`, not `O(r)`, so a blur's cap would be a hang waiting to happen.
        var width: Double = 1
        var color: CodableColor = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
        /// The alpha above which a pixel counts as "in the shape". 0.5 is the usual choice for content
        /// that already anti-aliases its own edge.
        var threshold: Double = 0.5
    }

    /// **A list of from→to colour pairs, applied in order** — TODO (60)'s recolour, and the four
    /// rulings that make it work on a character rather than produce fringes (settled 2026-09-10):
    ///
    /// 1. **Tolerance is measured in Oklab, not RGB.** RGB distance is perceptually uneven, so one
    ///    slider cannot mean the same thing across a character's colours; an Oklab radius means
    ///    "this much colour difference" everywhere. `ColorMath.rgbToOklab` is the conversion, the
    ///    one the gradient map already ships.
    /// 2. **Softness beside the tolerance.** A hard radius draws a visible ring on anti-aliased ink
    ///    where the test flips. Full replacement inside `tolerance · (1 − softness)`, easing out to
    ///    nothing at `tolerance` — see `RecolorTableEntry` for the ramp.
    /// 3. **First match in the list wins.** The list is what the artist sees, so order is already
    ///    visible; nearest-match would be invisible and impossible to reason about from the panel.
    ///    *How* the first match wins is stated on `RecolorTableEntry`: a pixel in an entry's soft
    ///    ring hands the remainder of its weight down the list rather than back to the original.
    /// 4. **Shading is preserved by default.** A matched pixel moves to the target colour and keeps
    ///    its own lightness offset from the matched centre, so a shaded fill stays shaded;
    ///    `preserveShading = false` is the flat "replace exactly" the cases that want it get.
    ///
    /// **The from/to colours are not keyframeable in this version** — every non-pose channel goes
    /// through `TargetChannel`, and a variable-length list of colours is not a thing that table
    /// describes. `Effect.parameters` says so with `.notAnimatable`, the first parameter to answer it.
    ///
    /// An empty list is the identity, and is what `EffectCatalog` hands the artist: the grades start
    /// at their identity, and the first entry arrives by tapping Add in the settings bar.
    struct Recolor: Equatable {
        var entries: [RecolorEntry] = []
        var preserveShading: Bool = true
    }

    /// **A computer screen over the picture** — TODO (60)'s *"mimics that computer screen look. You
    /// can add options for different presets"*, designed 2026-09-11. One gather pass, six knobs:
    ///
    /// - **`scanlines`** darkens one row in every `scanlinePeriod` by this much. The dark row is a
    ///   one-pixel tent on the picture's own rows (post-curvature), so it bends with the tube and
    ///   anti-aliases under a fractional period rather than flickering row to row.
    /// - **`scanlinePeriod`** is in **output pixels** — the pixels of the buffer being composited,
    ///   which is what every other pixel-unit knob in this file means (`Blur.radius`, `Outline.width`,
    ///   `ChromaticAberration.offsetX`). `RenderResolution` is a live-canvas draft setting applied in
    ///   `makeSandwichRecipe` and "nothing downstream has to know a scale was applied at all"; a period
    ///   in canvas pixels would make this the one effect that has to, and the bake store is keyed by
    ///   resolution anyway. So at 50% the lines are twice as coarse on screen, exactly as a blur is
    ///   twice as wide; the exported frame is what the number describes.
    /// - **`apertureMask`** is the RGB subpixel grille: a three-column repeat where each column passes
    ///   its own channel and attenuates the other two by this much. Also a tent per column, for the
    ///   scanline's reason.
    /// - **`curvature`** is barrel distortion about the centre — `w = n · (1 + k·n.yx²)` on the
    ///   normalised frame coordinate, `k = curvature · maxCurvature`, the shape every CRT shader uses
    ///   since Lottes'. A destination pixel whose warped source falls outside the frame is
    ///   **transparent**; that is what makes this effect reshape coverage, and it is why the corners
    ///   of a curved screen show whatever the canvas paints behind its composite.
    /// - **`vignette`** darkens toward the corners on the *unwarped* frame coordinate — it is the
    ///   monitor's lighting, not the picture's — with a flat centre (`smoothstep` of `|n|²/2`).
    /// - **`aberration`** is a radial per-channel offset, **in pixels at the frame's edge**: red is
    ///   sampled outward and blue inward by `aberration · w`, green where it is, under the sampling
    ///   convention `ChromaticAberration` states (bilinear, clamp-to-edge, premultiplied, each channel
    ///   unpremultiplied by the alpha it was sampled with). Its kernel is not called; the three taps
    ///   are this pass's own, so the whole look is one dispatch.
    ///
    /// **Bloom is deliberately not an ingredient.** It is four passes (`Bloom`), and a node carries
    /// one effect, so a glow goes on a Bloom node of its own above this one — the settings bar says so.
    /// The multi-pass contract would make an in-effect bloom no cheaper than that node: the same
    /// threshold, blur, blur, combine, run inside a fifth pass list instead of its own.
    ///
    /// **The type's default is the identity, and the catalogue hands the artist a preset.** That is
    /// `Blur`'s convention exactly: `Blur.radius` is 0 and `EffectCatalog` starts at 8, because a
    /// filter that arrives invisible reads as broken. Here `CRTScreen()` has every strength at 0 —
    /// which `testAllZeroIsTheIdentityByteForByte` pins — and `EffectCatalog` starts at `.crt`.
    ///
    /// **Presets are written, not stored.** `preset(_:)` returns the six fields a name means and the
    /// settings bar writes them through the same `onChange` a slider uses; `preset` reads back which
    /// name the current fields are, or nil when they are none of them, which the bar shows as "Custom".
    /// Storing the name instead would make it a seventh field that could disagree with the other six
    /// the moment any slider moved, and the document would then carry a lie about itself. Every one of
    /// the six is a continuous `Double` and keyable through the existing track machinery.
    struct CRTScreen: Equatable {
        /// How dark the dark row is, 0…1. 0 is no scanlines at all.
        var scanlines: Double = 0
        /// Rows between dark rows, in output pixels. Floored at 1 by `params`; 1 darkens every row.
        var scanlinePeriod: Double = CRTScreen.defaultScanlinePeriod
        /// How much the two off-columns of each RGB triplet are attenuated, 0…1.
        var apertureMask: Double = 0
        /// Barrel amount, 0…1 — `maxCurvature` at 1.
        var curvature: Double = 0
        /// Corner darkening, 0…1.
        var vignette: Double = 0
        /// Radial colour fringe, in pixels at the frame's edge. Negative swaps red and blue.
        var aberration: Double = 0

        static let defaultScanlinePeriod = 3.0

        /// `k` at `curvature == 1`. Lottes' CRT shader ships `1/32` and `1/24` as its two warps, so
        /// 0.25 puts a subtle tube at about a tenth of the slider and a fishbowl at the top of it.
        static let maxCurvature = 0.25

        /// The named looks. Four rather than five: the fifth candidate, "Off", is `CRTScreen()` and is
        /// what deleting the node does better.
        enum Preset: String, CaseIterable, Equatable {
            case crt = "CRT"
            case arcade = "Arcade"
            case lcd = "LCD"
            case portable = "Portable"
        }

        /// The six fields a preset name means. **The only place the numbers live**: `preset` reads
        /// back by comparing against these, so a tuned value here moves both directions at once.
        static func preset(_ preset: Preset) -> CRTScreen {
            switch preset {
            // A living-room tube: fine lines, a gentle curve, a soft fringe.
            case .crt:      return CRTScreen(scanlines: 0.45, scanlinePeriod: 3, apertureMask: 0.2,
                                             curvature: 0.12, vignette: 0.3, aberration: 1)
            // An arcade cabinet: heavy lines, the strongest curve, the widest fringe.
            case .arcade:   return CRTScreen(scanlines: 0.7, scanlinePeriod: 4, apertureMask: 0.4,
                                             curvature: 0.25, vignette: 0.45, aberration: 2)
            // A flat panel: a fine subpixel grid, faint lines, no curve, no fringe.
            case .lcd:      return CRTScreen(scanlines: 0.25, scanlinePeriod: 2, apertureMask: 0.35,
                                             curvature: 0, vignette: 0.1, aberration: 0)
            // A handheld: a coarse grid and heavy lines, dim toward the edges, flat.
            case .portable: return CRTScreen(scanlines: 0.5, scanlinePeriod: 5, apertureMask: 0.45,
                                             curvature: 0, vignette: 0.4, aberration: 0)
            }
        }

        /// Which preset these fields are, or nil — "Custom" — when they match none of them. Exact
        /// equality, deliberately: a slider nudged one tick off a preset is no longer that preset, and
        /// saying it still was would tell the artist a knob had not moved when it had.
        var preset: Preset? {
            Preset.allCases.first { CRTScreen.preset($0) == self }
        }

        /// Every strength at zero — the identity, whatever the period says.
        var isIdentity: Bool {
            scanlines == 0 && apertureMask == 0 && curvature == 0 && vignette == 0 && aberration == 0
        }
    }

    /// **A duplicate of the drawing, flattened to a colour, moved through a box and painted back
    /// inside the original** — TRANSFORM_LAYER.md §3.4's design, §5.6's surface, and the owner's own
    /// words in TODO (61): *"it duplicates whatever is underneath it, makes it a solid color, then you
    /// resize or offset it and blend it with whatever is underneath it. This is useful for rim
    /// lighting and shadows."*
    ///
    /// **The box is five scalars, and the box is the canvas frame.** The effect reads the ink beneath
    /// it (`Effect.input` is `.ink`, fixed) and has no geometry of its own, so the rect the copy is
    /// posed about is the frame — exactly `beginContainerPoseMove`'s argument for a transform layer —
    /// and its centre `c` is the frame's centre. The forward map from the original to the copy is
    /// `M(x) = c + (offsetX, offsetY) + R(θ)·diag(scaleX, scaleY)·(x − c)`, which is
    /// `FloatingTransform.affineTransform` with the box's local space centred on `c`: translate,
    /// rotate, scale, in that order. Distort is refused by kind (`FloatingPieceKind.effectBox`) —
    /// five scalars cannot hold a keystone, the same reason a placed image refuses it — per §2
    /// ruling 15. The kernel gathers through the *inverse* of `M`, bilinear, transparent outside the
    /// frame; the five are resolved once in `Effect.params` (cos, sin, the reciprocal scales) so the
    /// two backends receive the same floats rather than each evaluating a transcendental.
    ///
    /// **Coverage is correlated, not independent — `rim = max(orig − dup, 0)` and
    /// `intersection = min(orig, dup)`, never the products §3.4 first wrote.** Porter-Duff's `A out B`
    /// and `A in B` assume the two coverages are uncorrelated within a pixel; a copy of the *same
    /// drawing* is the most correlated case there is. At an anti-aliased edge a slid copy's partial
    /// coverage sits *inside* the original's partial coverage (the same edge, moved), and the
    /// product formula counts a rim there that does not exist: at zero offset and unit scale it paints
    /// `opacity · (1 − a)` of the colour along every soft edge of the drawing, so the identity is not
    /// the identity. `min`/`max` is exact at the identity (`testTheIdentityPaintsNothing` pins it on
    /// soft ink), agrees with the products wherever the alpha is binary, and inside the drawing the
    /// two are the same. `region` picks which; a rim at rest is empty and an intersection at rest is
    /// the whole drawing, which is why the type's default is rim.
    ///
    /// **The blend is a layer blend mode at an opacity, and that is the whole of it** (§2 ruling 16).
    /// The combine unpremultiplies the original, blends the colour onto it with `blendMode`'s formula
    /// — the same `blendChannels` `Composite.metal` composites layers with, and on the CPU the same
    /// `BlendMode` arithmetic `CoreGraphicsCompositor` hand-rolls, completed for the seven modes it
    /// used to reach only through `CGBlendMode` — and mixes the result back by `opacity` times the
    /// region's share of the pixel's coverage. Alpha is untouched, so it never paints outside the
    /// drawing and `reshapesCoverage` is false.
    ///
    /// **The type's default is the identity, and the catalogue hands the artist a visible rim.**
    /// `Blur`'s convention: `DuplicateOffset()` is zero offset, unit scale, no turn, rim — which
    /// paints nothing — and `EffectCatalog` starts at a white rim eight pixels up and to the right,
    /// so the pick shows something. `clipToBelow` is a `BlendMode` case and not a blend; the
    /// settings bar does not offer it and `params` composites it as Normal, as the layer panel does.
    struct DuplicateOffset: Equatable {
        /// Where the copy's centre sits relative to the original's, in output pixels — the same unit
        /// `ChromaticAberration.offsetX` and every other pixel knob in this file mean. The box's
        /// `position − frame centre`.
        var offsetX: Double = 0
        var offsetY: Double = 0
        /// The copy's size relative to the original, about the box centre. Negative mirrors — the
        /// Move bar's Mirror buttons write a negative scale here. `params` floors the magnitude at
        /// `minimumScale` so a collapsed copy is a thin copy rather than a division by zero.
        var scaleX: Double = 1
        var scaleY: Double = 1
        /// The copy's turn about the box centre, degrees, clockwise on screen — `FloatingTransform.
        /// rotation` in the artist's units.
        var rotationDegrees: Double = 0
        /// Which part of the original the colour lands on. Rim by default, per the owner.
        var region: Region = .rim
        /// How the colour combines with the original's own colour where it lands.
        var blendMode: BlendMode = .normal
        /// How much of the blend reaches the pixel — `EffectParams.mix`, every grade's "how much".
        var opacity: Double = 1
        /// The colour the copy is flattened to. `Outline.color`'s exact shape; alpha is ignored, as
        /// `Bloom.color`'s is — `opacity` already says how much, and two knobs for one quantity would
        /// fight.
        var color: CodableColor = CodableColor(red: 1, green: 1, blue: 1, alpha: 1)

        /// Rim or intersection — §2 ruling 14: *only* these two, both inside the drawing. **Codes
        /// must match `kDuplicateRegion…` in `Composite.metal`.**
        enum Region: String, Codable, Equatable, CaseIterable {
            /// Where the original is present and the copy is not — a highlight on the side the copy
            /// moved away from, which is what rim lighting is.
            case rim
            /// Where both are present — a shadow the copy casts onto the drawing.
            case intersection

            var code: UInt32 { self == .rim ? 0 : 1 }

            var displayName: String { self == .rim ? "Rim" : "Intersection" }
        }

        /// The smallest scale magnitude the kernel is handed. A scale of exactly zero collapses the
        /// copy to a line and its inverse to infinity; a thousandth is a copy one pixel wide on a
        /// thousand-pixel canvas, which reads as "gone" without dividing by nothing.
        static let minimumScale = 1e-3

        /// Whether this paints nothing whatever the colour: the copy lies exactly on the original
        /// and the region is the rim, or the opacity is zero.
        var isIdentity: Bool {
            opacity <= 0
                || (region == .rim && offsetX == 0 && offsetY == 0 && scaleX == 1 && scaleY == 1
                    && rotationDegrees == 0)
        }
    }

    /// **Blender's compositor Glare node** — TODO (63), the owner's *"Different types of glare, sort
    /// of like bloom"*. Three of Blender's four types shipped; see the note on `GlareType` for why the
    /// fourth (Ghosts) did not.
    ///
    /// 1. **Streaks and Simple Star share one kernel.** A streak is a directional gather of the
    ///    thresholded bright pass — the same bright pass Bloom's own threshold produces — summed
    ///    additively over `streaks` evenly-spaced directions spanning half a turn (a direction and its
    ///    mirror are the same line, so `π / streaks` covers the full circle with no direction drawn
    ///    twice) and faded tap by tap. Simple Star is not a second kernel: it is Streaks with
    ///    `streaks` fixed at 2, so its two directions already produce the type's "four fixed
    ///    directions" (each direction is drawn both ways) — `rotate45` turns the pair from 0°/90° to
    ///    45°/135°. `resolvedAsStreaks` states the mapping in code and both are pinned byte-for-byte
    ///    against it.
    /// 2. **Fog Glow is not a third kernel either — it *is* `Effect.bloom`.** Blender's own
    ///    description is "a wide, soft bloom", and `asBloom` builds the equivalent `Bloom` value
    ///    (`radius = size · fogGlowRadiusPerSize`) that `kindCode`/`params`/`passes`/`weights` all
    ///    delegate to literally, so the two are the same picture by construction rather than by
    ///    coincidence of tuned numbers.
    /// 3. **The multi-pass contract only hands a pass its predecessor's output and the effect's own
    ///    unchanged original** — never a *named* earlier pass. `N` independent directional blurs of
    ///    one shared bright pass cannot be chained as `N` separate blur-kind passes: pass 2 would
    ///    blur pass 1's *streak*, not the bright pass, compounding the directions into a blob instead
    ///    of summing them into a star. So Streaks is **three passes always** — Bloom's threshold, one
    ///    new gather kind that loops over every direction internally (`streaksGather` in
    ///    `EffectKernels.swift` and `Composite.metal`), then Bloom's own combine — never `N + 2`. See
    ///    `GlareEffectLogicTests` for the measurement this settled.
    /// 4. **No colour of its own.** Bloom's combine is reused unchanged, tinted white (its own
    ///    identity), because nothing in TODO (63)'s ask or in Blender's node asks a streak to glow a
    ///    colour other than the light it found.
    ///
    /// Every field is a continuous `Double` but `type` and `streaks`, keyable through
    /// `Effect.parameters` like every other effect; `input` is `.ink` fixed (`Effect.input`'s Glare
    /// case) and `reshapesCoverage` is true (`Effect.reshapesCoverage`'s Glare case).
    struct Glare: Equatable {
        /// **Three types shipped; Ghosts did not.** Blender's fourth type mirrors and scales copies of
        /// the bright pass about the frame centre — a resample gather in `DuplicateOffset`'s own
        /// shape, summed over `iterations`. It was left out of TODO (63)'s first pass: three types are
        /// the feature the owner asked for effort on, a fourth is a nicety the brief itself named
        /// optional, and each iteration is a full resample pass (unlike a streak direction, which
        /// shares one dispatch with every other direction) — `2…5` iterations is 2…5 more passes on
        /// top of the three below, a cost this pass did not spend budget measuring. Recorded here
        /// rather than silently dropped, per CLAUDE.md's "remove cleanly" rule read the other way:
        /// nothing named `ghosts` exists to be a half-built remnant of.
        enum GlareType: String, Codable, Equatable, CaseIterable {
            case streaks, simpleStar, fogGlow

            var displayName: String {
                switch self {
                case .streaks:    return "Streaks"
                case .simpleStar: return "Simple Star"
                case .fogGlow:    return "Fog Glow"
                }
            }
        }

        var type: GlareType = .streaks

        /// `Lum` above which a pixel starts to glow — `Bloom.threshold`'s own field and default,
        /// shared by every type through the same threshold pass.
        var threshold: Double = 0.75
        /// How much of the gathered glow is added back. 0 is the identity, for every type.
        var intensity: Double = 1

        // MARK: Streaks (and, through `resolvedAsStreaks`, Simple Star)

        /// How many directions the star has. Simple Star fixes this at 2 (`resolvedAsStreaks`); on
        /// Streaks itself it is the artist's own knob, floored at 2 and capped at
        /// `Effect.maxGlareStreaks` — a single direction is not a star, and the cap is `setBytes`'
        /// reason `Effect.maxRecolorEntries` already states, sized generously since a direction costs
        /// one inner loop iteration rather than a binding.
        var streaks: Int = 4
        /// Degrees. Turns every direction by the same amount — Blender's "Streaks Angle".
        var angleOffset: Double = 0
        /// Per-sample decay along one direction, 0…1. 1 never fades (a streak as long as `length`
        /// allows); 0 is only the centre tap, which is Bloom's own bright pixel with nothing spread.
        var fade: Double = 0.85
        /// Pixels — the same radius unit `Blur.radius` and `Bloom.radius` are, resolved the same way
        /// (`Effect.tapCount`), so a streak's reach is measured on the same ruler as every other
        /// convolution in this file.
        var length: Double = 32

        // MARK: Simple Star only

        /// Turns the two directions from 0°/90° to 45°/135° — Blender's own "Rotate 45°" checkbox on
        /// this type. Read only through `resolvedAsStreaks`; Streaks ignores it.
        var rotate45: Bool = false

        // MARK: Fog Glow only

        /// Blender's own "Size" scale, 2…9. Read only through `asBloom`; Streaks and Simple Star
        /// ignore it.
        var size: Double = 6

        /// `size · fogGlowRadiusPerSize` — chosen so the slider's 2…9 lands at 16…72 px, comfortably
        /// wider than Bloom's own 8 px default, since Fog Glow is described as *"a wide, soft bloom"*.
        static let fogGlowRadiusPerSize = 8.0

        /// The `Bloom` this type *is*, white and `.ink` like every Glare — `kindCode`, `params`,
        /// `passes` and `weights` all reach it by literally evaluating `Effect.bloom(asBloom)` rather
        /// than restating its four passes, which is what makes the two byte-identical by construction.
        var asBloom: Bloom {
            Bloom(threshold: threshold, radius: size * Self.fogGlowRadiusPerSize, intensity: intensity,
                  input: .ink, color: CodableColor(red: 1, green: 1, blue: 1, alpha: 1))
        }

        /// Simple Star, restated as the Streaks it is — two directions, 0°/90° or, `rotate45`,
        /// 45°/135°. The identity on Streaks itself, so every caller can ask this unconditionally.
        var resolvedAsStreaks: Glare {
            guard type == .simpleStar else { return self }
            return Glare(type: .streaks, threshold: threshold, intensity: intensity,
                        streaks: 2, angleOffset: rotate45 ? 45 : 0, fade: fade, length: length)
        }
    }

    /// **Colour Wheels — the four-way corrector every grading program has** — TODO (63), the owner's
    /// *"a color grading tool allowing the user to edit the luminance saturation and hue and strength
    /// … 4 of these, one for global, highlights, midtones, and shadows"*, designed 2026-09-13. Lumetri's
    /// set (Shadows / Midtones / Highlights / Global) rather than Resolve's Lift / Gamma / Gain /
    /// Offset, because it is the set the owner listed.
    ///
    /// **A wheel is a hue-and-saturation offset, and it is applied in Oklab.** The dot on a wheel is
    /// a point on a colour disc — `hue` is where round the disc it sits, `saturation` how far out —
    /// and the grade pushes every pixel's `a`/`b` toward that direction by `saturation · rimChroma`.
    /// An additive offset in Oklab rather than a multiply or an HSB rotation, for the reason the
    /// gradient map (TODO (10a)) and Recolour (TODO (60)) already took the space: equal steps look
    /// like equal steps there, so a wheel's rim means the same visible push whatever the pixel's own
    /// hue. Beside each wheel a **luminance** slider adds `luminance · luminanceReach` to `L` and a
    /// **strength** scales the whole wheel.
    ///
    /// **The three tonal ranges are weights on the pixel's own `L`, and they partition unity.**
    /// `rangeWeights(L:)` is the one statement of the shape — Shadows falls from 1 at `L = 0` to 0 at
    /// `L = 0.5`, Highlights rises from 0 at `0.5` to 1 at `1`, both by `smoothstep`, and Midtones is
    /// **what is left**, a hump peaking at exactly 1 at `L = 0.5`. Summing to one by construction
    /// rather than by tuning is what buys the property an artist can rely on: the same offset on all
    /// three wheels is the same picture as that offset on Global alone, byte for byte
    /// (`ColorWheelsEffectLogicTests` pins it). Global's weight is 1 everywhere. The weight is read
    /// off the pixel's lightness *before* the push, as every grading tool does.
    ///
    /// **The kernels are handed twelve resolved floats, not sixteen knobs** — per wheel the `a` and
    /// `b` offsets (`saturation · rimChroma · strength`, turned by `hue`) and the `L` offset, resolved
    /// once in `Effect.params` in `Double` so neither backend evaluates a cosine of a slider's own
    /// degrees (`Blur`'s step vector and the Duplicate Offset's box are the precedent). Both kernels
    /// then do the same weighted sum, and both return the pixel **untouched, byte for byte**, when the
    /// summed offset is exactly zero — so every wheel at rest is the identity on both backends without
    /// depending on a float32 Oklab round trip, and an untouched wheel layer costs no conversion at
    /// all. (MEASURED 2026-09-13: the shader's round trip is in fact byte-exact on the parity
    /// spectrum with the early-out removed, so today it buys the cost saving and a guarantee that does
    /// not rest on a fixture, not a visible difference.) A wheel at `strength` 0 is the identity for
    /// that wheel by the same arithmetic.
    ///
    /// **Hue is a number on a line, not a point on a circle, and a keyed hue tweens on the line.**
    /// `hue` is unbounded (`params` wraps it through `cos`/`sin`), so a key at 359° and one at 1°
    /// tween the long way round through 180°, exactly as `hsvShift.hue` and
    /// `duplicateOffset.rotation` do. What keeps that from being a trap in practice is
    /// `continuedHue(from:toward:)`: a drag round the disc stores the representative of the new angle
    /// nearest the value already stored, so crossing the top of the disc from 350° writes 370°, not
    /// 10°, and keys made by dragging tween the short way. Pinned both ways in
    /// `ColorWheelsEffectLogicTests`.
    ///
    /// Every field is a continuous `Double`, keyable through `Effect.parameters` like every other
    /// grade; `input` is `.backdrop` like every grade that reads colour, `reshapesCoverage` false.
    /// Bake carries it into the drawings beneath through `EffectReference.apply` like HSV Shift — the
    /// owner's *"pinch to merge … so I can bake them to the actual colors"* — and `BakeLogicTests`
    /// carries the row.
    struct ColorWheels: Equatable {

        /// One wheel: where its dot sits, and the two sliders beside it. The type's default is the
        /// identity — dot at the centre, no lift, full strength — so `ColorWheels()` grades nothing
        /// and the catalogue hands the artist exactly that, as it does every grade.
        struct Wheel: Equatable {
            /// Degrees round the disc, OKLCh's hue (0° is Oklab's `+a`, a red-magenta; 90° its `+b`,
            /// yellow; blue sits near 264°). Unbounded — see the type's note on tweening.
            var hue: Double = 0
            /// How far out the dot sits, 0…1. 0 is the centre and pushes nowhere whatever `hue` says.
            var saturation: Double = 0
            /// −1…1, added to `L` scaled by `luminanceReach` — +1 lifts a mid-grey to white, −1 sinks
            /// it to black, at full strength and full weight.
            var luminance: Double = 0
            /// 0…1, a multiply on the whole wheel. 0 switches the wheel off without losing where its
            /// dot was.
            var strength: Double = 1

            var isIdentity: Bool { (saturation == 0 && luminance == 0) || strength == 0 }
        }

        var shadows = Wheel()
        var midtones = Wheel()
        var highlights = Wheel()
        var global = Wheel()

        /// The Oklab chroma a wheel's rim pushes by, at full strength. Oklab's `a`/`b` run about
        /// ±0.4 for in-gamut colours and sRGB's own primaries sit at chroma 0.21…0.31, so 0.15 at the
        /// rim is a strong, clearly coloured shift on a grey and never an absurd one — and it is the
        /// chroma the settings bar draws the disc at, so the colour under the dot *is* the push.
        static let rimChroma = 0.15

        /// How much of `L` the luminance slider's full travel moves. Half: `+1` takes a mid-grey to
        /// white and `−1` to black, which is the whole useful range of a lift and no more.
        static let luminanceReach = 0.5

        /// **The three range weights at one lightness, summing to exactly one** — the one statement
        /// of the shape, transcribed by `EffectReference.colorWheelsPixel` and `wheelRangeWeights` in
        /// `Composite.metal`. Shadows is `1 − smoothstep(0, ½, L)`, Highlights `smoothstep(½, 1, L)`,
        /// Midtones the remainder; `L` outside 0…1 clamps through the smoothstep rather than being
        /// asked to mean anything.
        static func rangeWeights(L: Double) -> (shadows: Double, midtones: Double, highlights: Double) {
            func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
                let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
                return t * t * (3 - 2 * t)
            }
            let shadows = 1 - smoothstep(0, 0.5, L)
            let highlights = smoothstep(0.5, 1, L)
            return (shadows, 1 - shadows - highlights, highlights)
        }

        /// **The representative of `new` (any angle, degrees) nearest to `old`** — what a drag writes,
        /// so a dot carried round the disc stores a continuous number rather than one that jumps by
        /// 360 at the seam. `continuedHue(from: 350, toward: 10) == 370`; `continuedHue(from: 10,
        /// toward: 350) == −10`. A non-finite `old` is treated as 0.
        static func continuedHue(from old: Double, toward new: Double) -> Double {
            let base = old.isFinite ? old : 0
            guard new.isFinite else { return base }
            let turn = (new - base).truncatingRemainder(dividingBy: 360)
            let shortest = turn > 180 ? turn - 360 : (turn < -180 ? turn + 360 : turn)
            return base + shortest
        }

        /// Whether nothing here pushes anything — the four wheels each at rest.
        var isIdentity: Bool {
            shadows.isIdentity && midtones.isIdentity && highlights.isIdentity && global.isIdentity
        }
    }

    /// **A defocused lens** — TODO (74)'s *"simulates the type of blur an actual defocused lens
    /// would produce like bokeh"*, designed 2026-09-17. Four rulings, taken for the owner:
    ///
    /// 1. **A gather over a fixed disc of samples, not a separable pair — and then a second, small
    ///    one that fills it in.** A lens blur's kernel is the aperture's shape — a disc, or the
    ///    polygon the iris blades make — and a disc does not separate into two 1D passes the way a
    ///    Gaussian does. So every pixel gathers `Effect.lensBlurSampleCount` bilinear taps at the
    ///    offsets `lensBlurSampleOffsets` resolves once in Swift: a Vogel spiral (`r = √((i + ½)/N)`,
    ///    `θ = i · golden angle`), which fills a disc evenly with no rings, mapped onto the
    ///    `blades`-gon by scaling each point out to the polygon's radius in its own direction. Both
    ///    backends read the same offsets off the same float table (`weights`, which for this effect
    ///    carries offsets rather than kernel weights), so neither evaluates the spiral itself —
    ///    `Blur`'s Gaussian precedent, for the same parity reason.
    ///
    ///    **Sixty-four samples at the slider's end are sixty-four dots.** Driven on the simulator at
    ///    radius 63 with a 15 px highlight, one gather drew the highlight as its own sample pattern —
    ///    the spacing between samples is `r·√(π/N) ≈ 0.22 r`, fourteen pixels there, wider than the
    ///    highlight itself. The fix is not more samples (256 would be four times the cost and still
    ///    seven pixels apart) but a **second pass**: a plain disc of `lensBlurFillSampleCount` taps at
    ///    `lensBlurFillShare` of the radius, gathered from the first pass's output, so every dot of
    ///    the first becomes sixteen and the effective kernel is 1,024 samples for 80 taps' cost. The
    ///    first pass takes the remaining share of the radius, so the two together reach exactly `r`.
    ///    The counts are named constants rather than functions of the radius, so a keyed radius
    ///    tweens smoothly instead of changing the pattern mid-ramp; the cost is 320 texel reads a
    ///    pixel at every radius, the same order as a radius-64 Gaussian's two passes.
    /// 2. **The bokeh is a weight on the samples, not a pre-pass.** The textbook boost multiplies
    ///    bright pixels *before* the gather, which needs an HDR intermediate — an 8-bit one clips
    ///    white at 1.0 and the boost does nothing. Weighting instead: each sample's weight is
    ///    `1 + boost · saturate((Lum − threshold) / (1 − threshold))` and the result is the weighted
    ///    mean, so a highlight outweighs the dark pixels round it and a bright point comes out as a
    ///    bright disc rather than a faint smear. `boost` 0 is a plain disc average, and a convex
    ///    combination of premultiplied texels keeps `rgb ≤ a` with nothing to re-impose.
    /// 3. **`radius` is continuous**, unlike `Blur.radius` — the offsets are fractional and every
    ///    tap is bilinear, so a keyed ramp renders as a ramp. Capped at `Effect.maxBlurTaps` for
    ///    the apron's sake, not the cost's: the gather is the same 64 taps at any radius, but a
    ///    strip's apron is the radius itself (`verticalKernelRadius`), so an unbounded one would be
    ///    an unbounded band. 0 is the identity, exactly — the pass returns its input texel.
    /// 4. **`input` is the artist's stored choice, seeded `.ink`** — `Bloom.input`'s field and
    ///    reason (`Effect.input`'s Lens Blur bullet).
    struct LensBlur: Equatable {
        /// Pixels — the aperture's radius, the reach of both passes together. 0 is the identity.
        var radius: Double = 0
        /// How many sides the aperture polygon has. **0 is a circle**; below 3 there is no polygon
        /// to make, so 1 and 2 are circles too; 5…9 are what real irises have.
        var blades: Int = 0
        /// `Lum` above which a sample starts to count for more. 1 boosts nothing.
        var threshold: Double = 0.75
        /// How much extra weight a fully bright sample carries — a sample at `Lum` 1 weighs
        /// `1 + boost`. 0 is a plain disc blur.
        var boost: Double = 2
        /// What the blur sees — EFFECT_BACKDROP.md §4, `Bloom.input`'s shape and default.
        var input: Effect.Input = .ink
    }

    /// **A drawing guide over the picture** — TODO (88)'s *"make it as an effect in value layer.
    /// Include grid, isometric, perspective modes"*, designed 2026-09-17. One `mode` picker over
    /// three sets of lines, every one drawn in **frame pixels at full resolution** and composited
    /// over the composite the layer sits on at `color` and `opacity`:
    ///
    /// - **Grid**: verticals and horizontals every `spacing` pixels from the frame's top-left, with
    ///   `subdivisions` minor lines between each pair at half the opacity (0 is none).
    /// - **Isometric**: two families slanted `angleDegrees` above and below the horizontal (30° is
    ///   the isometric pair), plus verticals, each family `spacing` pixels apart measured across
    ///   the lines.
    /// - **Perspective**: a horizon at `horizon` of the frame's height, and `density` rays through
    ///   the half-turn from each vanishing point — one, or two when `twoPoint` — placed by
    ///   normalised frame coordinates (`0…1` across and down) typed into the settings bar. **No
    ///   on-canvas handles this pass**: the numbers are the whole interface, and a handle over a
    ///   value layer that holds no pixels is a Move-box question this pass did not open.
    ///
    /// **A line is a pixel-centred tent `lineWidth` wide**: a pixel's coverage is
    /// `saturate(lineWidth/2 + ½ − d)` for `d` its distance to the nearest line of the family, so a
    /// 1 px line on an integer spacing is exactly one column and a fractional spacing anti-aliases.
    /// Every family is computed in pixel-index coordinates (`gid + origin`), the same frame
    /// coordinate the dither and the grain read, so a strip (RENDER.md §3.8) draws the same lines
    /// the whole frame would. The families combine by `max`, and the line's alpha is
    /// `opacity · coverage` mixed into the pixel's own colour — a grade, so the pixel's alpha is
    /// untouched and the paper's margin, which is transparent, stays bare.
    ///
    /// A guide layer is normally hidden before export; nothing in export changes.
    struct Guide: Equatable {
        enum Mode: String, Codable, Equatable, CaseIterable {
            case grid, isometric, perspective

            var displayName: String {
                switch self {
                case .grid:        return "Grid"
                case .isometric:   return "Isometric"
                case .perspective: return "Perspective"
                }
            }

            /// **Must match `kGuide…` in `Composite.metal` and `EffectReference`.**
            var code: UInt32 {
                switch self {
                case .grid:        return 0
                case .isometric:   return 1
                case .perspective: return 2
                }
            }
        }

        var mode: Mode = .grid
        /// Pixels between lines of one family — Grid and Isometric. Floored at 2 by `params`.
        var spacing: Double = 64
        /// Grid only: minor lines between two majors, at half the opacity. 0 is none.
        var subdivisions: Int = 0
        /// Isometric only: the slant of the two families above and below the horizontal, degrees.
        var angleDegrees: Double = 30
        /// Pixels. 1 is one column or row on an integer spacing.
        var lineWidth: Double = 1.5
        var color: CodableColor = CodableColor(red: 0.2, green: 0.55, blue: 1, alpha: 1)
        /// 0…1 — how strongly a line covers the picture. The colour's own alpha is ignored.
        var opacity: Double = 0.5
        // MARK: Perspective only
        /// Rays through the half-turn from each vanishing point — a pitch of `180° / density`.
        var density: Int = 24
        /// The horizon's row, as a share of the frame's height (0 top, 1 bottom).
        var horizon: Double = 0.5
        /// Normalised frame coordinates, 0…1 across and down; a point outside the frame is legal
        /// and is what a distant vanishing point is.
        var vanishingPoint1X: Double = 0.3
        var vanishingPoint1Y: Double = 0.5
        var vanishingPoint2X: Double = 0.7
        var vanishingPoint2Y: Double = 0.5
        /// Whether the second vanishing point draws.
        var twoPoint: Bool = false
    }

    /// Which screen `Posterize` offsets its quantizer with. **Codes must match `kScreen…` in
    /// `Composite.metal`.**
    ///
    /// **No error-diffusion screen, and that is a ruling rather than an omission (TODO (60)'s
    /// Dither).** Floyd-Steinberg and its relatives spread each pixel's quantization error onto its
    /// not-yet-visited neighbours, which makes the pattern a function of every pixel that came before
    /// it in scan order — change one input pixel and the diffusion downstream of it changes too. That
    /// is invisible in a still image and is the opposite of invisible in an animated one: the exact
    /// same drawing, unposed one frame later by a millisecond of pose interpolation, re-diffuses from
    /// scratch and the whole dither pattern **crawls** across the frame rather than holding still with
    /// the ink it is dithering. Ordered dithering (`.ordered`, `.halftone`) has no such history — each
    /// pixel's threshold is a pure function of its own position (`screenValue`'s `gid & 3`), so two
    /// frames with the same ink read the same dither, which is the property an animated medium needs
    /// and a still-image editor never has to ask for.
    ///
    /// **The Bayer matrix size (2×2 / 4×4 / 8×8) is not exposed, and it is not a one-constant change**
    /// — `kBayer4`/`kClustered4` here and in `Composite.metal`'s `screenValue` are literal 16-entry
    /// tables addressed by a hard-coded `& 3` mask; an 8×8 Bayer matrix is a different recursive
    /// construction (not an extension of the 4×4 one) and a 2×2 is a distinct 4-entry table, so a size
    /// option would mean new tables in both languages and a mask that varies with the size, not a
    /// single number moving. Recorded here rather than built, per TODO (60)'s own instruction to do
    /// exactly that when the premise ("if it's a one-constant change") does not hold.
    enum Screen: String, Codable, Equatable, CaseIterable {
        case none
        case ordered
        case halftone

        var code: UInt32 {
            switch self {
            case .none:     return 0
            case .ordered:  return 1
            case .halftone: return 2
            }
        }
    }
}

/// One knot of a tone curve, both coordinates in `[0, 1]`.
///
/// The one type in this file with a synthesized `Codable`, and deliberately: a point with a missing
/// coordinate is not an older format to be defaulted, it is a corrupt one, so failing to decode is
/// the correct behaviour rather than the thing the `decodeIfPresent` recipe protects against.
struct CurvePoint: Equatable, Codable {
    var x: Double
    var y: Double
}

/// One stop of a gradient map. `CodableColor` rather than a new colour type because the manifest
/// already speaks it (`ProjectManifest.backgroundColor`).
struct GradientStop: Equatable, Codable {
    var position: Double
    var color: CodableColor
}

/// The source-colour criterion shared by Recolour and masks. Recolour preserves its established
/// flat file record through `key`; masks save this value directly.
struct ColourKey: Codable, Equatable, Hashable {
    var from: CodableColor
    var tolerance: Double = ColourKey.defaultTolerance
    var softness: Double = ColourKey.defaultSoftness
    static let defaultTolerance = 0.1
    static let defaultSoftness = 0.5

    func hash(into hasher: inout Hasher) {
        hasher.combine(from.red); hasher.combine(from.green); hasher.combine(from.blue)
        hasher.combine(from.alpha); hasher.combine(tolerance); hasher.combine(softness)
    }
}

/// Resolved colour and radii, once per edit. Both CPU consumers use Recolour's exact ramp.
struct ColourKeyTableEntry {
    let lab: SIMD3<Float>
    let tolerance: Float
    let inner: Float

    init(_ key: ColourKey) {
        let from = ColorMath.rgbToOklab(r: min(max(key.from.red, 0), 1),
                                        g: min(max(key.from.green, 0), 1),
                                        b: min(max(key.from.blue, 0), 1))
        lab = SIMD3(Float(from.L), Float(from.a), Float(from.b))
        let outer = key.tolerance.isFinite ? max(key.tolerance, 0) : 0
        let softness = key.softness.isFinite ? min(max(key.softness, 0), 1) : 0
        tolerance = Float(outer)
        inner = Float(outer * (1 - softness))
    }

    func weight(for pixel: SIMD3<Float>) -> Float {
        let delta = pixel - lab
        let distance = sqrt(delta.x * delta.x + delta.y * delta.y + delta.z * delta.z)
        return RecolorTableEntry.weight(distance: distance, tolerance: tolerance, inner: inner)
    }
}

/// One from→to pair of a recolour, with its own tolerance and softness. Alpha on both colours is
/// ignored: a grade never changes coverage, and the *from* is matched on colour alone.
struct RecolorEntry: Equatable {
    var key: ColourKey {
        get { ColourKey(from: from, tolerance: tolerance, softness: softness) }
        set { from = newValue.from; tolerance = newValue.tolerance; softness = newValue.softness }
    }
    var from: CodableColor
    var to: CodableColor
    /// The Oklab distance from `from` within which a pixel is claimed at all. Oklab's `L` spans
    /// 0...1 and `a`/`b` about ±0.4, so 0.1 is a generous "the same colour, shaded"; 0.02 is about
    /// one just-noticeable difference.
    var tolerance: Double = RecolorEntry.defaultTolerance
    /// What fraction of the tolerance is the soft ring. 0 is a hard edge, 1 eases from the centre.
    var softness: Double = RecolorEntry.defaultSoftness

    static let defaultTolerance = ColourKey.defaultTolerance
    static let defaultSoftness = ColourKey.defaultSoftness

    /// What Add hands the artist: mid-grey to mid-grey, which recolours nothing until a swatch is
    /// picked, at the two defaults above.
    static var blank: RecolorEntry {
        RecolorEntry(from: CodableColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1),
                     to: CodableColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
    }
}

/// One recolour entry as **both kernels receive it** — `from` and `to` already in Oklab, `to` in
/// RGB as well, the two radii resolved. Mirrored field for field by `RecolorTableEntry` in
/// `Composite.metal`, under the same all-scalar layout rule `EffectParams` states: twelve 4-byte
/// floats, so the two declarations agree if they list the same names in the same order.
///
/// **Resolved here, once, in `Double`, for the reason `Effect.lookupTable` is.** The alternative is
/// `ColorMath.rgbToOklab` on the *entry* in both kernels, and a cube root evaluated once by Metal
/// with fast math on and once by libm is exactly the disagreement a parity sweep would then report as
/// a recolour bug. Neither backend converts an entry; both convert the *pixel*, which they must.
///
/// **The weight ramp**, stated once so both kernels transcribe the same sentence. With `d` the
/// pixel's Oklab distance from `from`: weight is 0 at `d ≥ tolerance`, 1 at `d ≤ inner`, and in
/// between it is `smoothstep` of `(tolerance − d) / (tolerance − inner)` — monotone, and with a
/// zero slope at both ends so neither edge of the ring leaves a crease on anti-aliased ink. **The
/// outer test is asked first**, so at softness 0 — where the two radii coincide — a pixel exactly
/// at the tolerance is outside, and "within tolerance" means strictly within at every softness.
///
/// **How "first match wins" is applied**, and it is a refinement of the literal rule rather than a
/// departure from it. The literal reading — "take the first entry whose distance is within
/// tolerance, at its own weight" — puts a hard seam at every overlap boundary: a pixel just inside
/// entry 1's ring keeps most of its *original* colour, and the pixel beside it, just outside, is
/// fully entry 2's. That seam is exactly what softness exists to remove. So an entry takes its
/// weight out of whatever weight is **still unclaimed**, in list order, and what no entry claims
/// stays the original: inside an entry's inner radius it takes everything and nothing below it is
/// consulted, in its ring it takes its share and the rest falls through to the next entry, and the
/// result is continuous wherever each entry's own ramp is. Order still decides every contested pixel.
struct RecolorTableEntry: Equatable {
    var fromL: Float = 0
    var fromA: Float = 0
    var fromB: Float = 0
    var toL: Float = 0
    var toA: Float = 0
    var toB: Float = 0
    var toRed: Float = 0
    var toGreen: Float = 0
    var toBlue: Float = 0
    /// The outer radius, in Oklab distance. A pixel at or past it is not this entry's at all.
    var tolerance: Float = 0
    /// The inner radius, `tolerance · (1 − softness)`, inside which the weight is 1.
    var inner: Float = 0
    /// Padding to twelve floats, so a later field cannot shift the stride.
    var reserved: Float = 0

    init() {}

    init(_ entry: RecolorEntry) {
        let key = ColourKeyTableEntry(entry.key)
        let toRGB = (r: min(max(entry.to.red, 0), 1), g: min(max(entry.to.green, 0), 1),
                     b: min(max(entry.to.blue, 0), 1))
        let to = ColorMath.rgbToOklab(r: toRGB.r, g: toRGB.g, b: toRGB.b)
        fromL = key.lab.x; fromA = key.lab.y; fromB = key.lab.z
        toL = Float(to.L); toA = Float(to.a); toB = Float(to.b)
        toRed = Float(toRGB.r); toGreen = Float(toRGB.g); toBlue = Float(toRGB.b)
        tolerance = key.tolerance
        inner = key.inner
    }

    /// The ramp above, on one distance. Shared by `EffectReference` and by the tests that pin the
    /// ring; the shader spells the same three lines in `recolorWeight`.
    static func weight(distance d: Float, tolerance: Float, inner: Float) -> Float {
        if d >= tolerance { return 0 }
        if d <= inner { return 1 }
        let u = (tolerance - d) / (tolerance - inner)
        return u * u * (3 - 2 * u)
    }
}

// MARK: - What the kernels are given

/// The flat parameter block both backends receive, mirrored field for field by `EffectParams` in
/// `Composite.metal`.
///
/// **Every field is a 4-byte scalar, and that is the layout rule rather than an accident.** A
/// `float2` or a `packed_float3` in a Metal struct has alignment a Swift `SIMD2<Float>` matches only
/// by luck, and a silent padding disagreement between the two declarations shifts every field after
/// it — which does not fail to compile, it renders a different picture. All-scalar means the two
/// declarations agree if they list the same names in the same order, which is a property a reader can
/// check by eye.
///
/// One block for every effect rather than one per effect, for the reason §5.1 gives about blend modes:
/// a single `switch` in a single kernel means adding an effect is a case and a parameter, with no new
/// pipeline, no new binding, and nothing for the compositor to register.
struct EffectParams: Equatable {
    var brightness: Float = 1
    var contrast: Float = 1
    var hueTurns: Float = 0
    var saturation: Float = 1
    var value: Float = 1
    /// **A displacement in pixels, shared by the two effects that need one** — chromatic aberration's
    /// per-channel offset and a blur pass's per-tap step. One field rather than two that would mean the
    /// same thing, and the reason a blur pass needs no "which pass am I" flag at all: the step vector
    /// *is* the pass's identity.
    var offsetX: Float = 0
    var offsetY: Float = 0
    var mix: Float = 1
    var levels: Float = 2
    var screenStrength: Float = 0
    var amount: Float = 0
    /// The `Lum` above which a bloom's threshold pass starts letting light through.
    var threshold: Float = 0
    /// How much of the blurred bright pass a bloom's combine pass adds back.
    var intensity: Float = 0
    var screen: UInt32 = 0
    var seed: UInt32 = 0
    var isMonochrome: UInt32 = 0
    /// Half-kernel size for a blur pass: `taps` weights on each side of the centre, so `2 * taps + 1`
    /// samples. 0 is a single centre tap, which is the identity.
    var taps: UInt32 = 0
    /// **Appended at the end, deliberately** — Outline's stroke colour. The all-scalar layout rule
    /// (this struct's own doc) makes the end of the block the one position where adding fields cannot
    /// shift any existing one; anywhere else would silently corrupt every field after it, for every
    /// effect shipping today. No effect before this one has needed a colour of its own.
    var colorR: Float = 0
    var colorG: Float = 0
    var colorB: Float = 0
    /// **Where this buffer's top-left sits in the frame** — RENDER.md §3.8's strips, and 0 for every
    /// whole-frame composite, which is what every consumer but the strip driver mints.
    ///
    /// Read by exactly the two kernels that index by absolute position rather than by neighbourhood:
    /// `noiseValue` hashes the coordinate, and `screenValue` indexes a 4x4 screen by `gid & 3`. A
    /// strip is a *window* onto the frame, so without this its grain restarts and its dither screen
    /// jumps phase at every seam — a wrong picture with no error, and one no apron can pay for
    /// because it is not a neighbourhood read. Every other kernel keeps using the local `gid`, which
    /// is what makes the apron work at all.
    ///
    /// Appended at the end for the reason the colour triple above was: the all-scalar layout rule
    /// makes the end of the block the one position where adding fields cannot shift an existing one.
    var originX: UInt32 = 0
    var originY: UInt32 = 0
    /// **How many entries of the recolour table are live**, and whether the recolour keeps each
    /// pixel's lightness offset — TODO (60). Appended at the end for the reason every field since
    /// the colour triple was: the one position a new field cannot shift an existing one. The table
    /// itself is a separate binding (`Effect.recolorTable`), because a list does not fit a flat
    /// block and `setBytes` carries it as `weights` is carried.
    var recolorEntryCount: UInt32 = 0
    var preserveShading: UInt32 = 0
    /// **How big the whole frame is** — the second half of what `originX/originY` began. A strip
    /// (RENDER.md §3.8) is a window onto the frame, and an effect whose look is a function of *where
    /// in the frame* a pixel sits — the screen's centre for a curvature and a vignette — needs the
    /// frame's extent as well as the window's offset, and neither is something a smaller buffer can
    /// say about itself. Stamped by `passes(inFrameAt:frameSize:)` for every pass, on both backends,
    /// and equal to the buffer's own size for every whole-frame composite. Never zero by the time a
    /// kernel reads it: both dispatchers substitute the buffer's size when a caller has no frame to
    /// name, so the kernels have one code path and no fallback.
    var frameWidth: UInt32 = 0
    var frameHeight: UInt32 = 0
    /// **The Computer Screen's six knobs** (TODO (60)), resolved: the four strengths clamped to 0…1,
    /// the period floored at 1, `curvature` already multiplied by `CRTScreen.maxCurvature` so the
    /// kernel holds `k` and not the slider, and `aberration` in pixels at the frame's edge. Named
    /// fields rather than aliases of `amount`/`mix`/`threshold`, for the reader of the kernel: six
    /// borrowed names would be six comments explaining which knob each one is this time.
    var scanlines: Float = 0
    var scanlinePeriod: Float = 1
    var apertureMask: Float = 0
    var curvature: Float = 0
    var vignette: Float = 0
    var aberration: Float = 0
    /// **TODO (60) — which of HSV Shift's two readings `hueTurns`/`saturation`/`value` carry.** A
    /// `UInt32` flag rather than a fifth reused scalar, for the same reason `screen`/`isMonochrome`
    /// are their own fields: the kernel branches on it before it touches any of the three, so folding
    /// it into one of them would make "0" ambiguous between "shift by nothing" and "colorize toward
    /// hue 0". Appended at the end for the reason every field since the colour triple was.
    var isColorize: UInt32 = 0
    /// **Duplicate Offset's box, resolved** (TODO (61) stage 6). The offset rides `offsetX/offsetY`
    /// — literally "a displacement in pixels", which is what that pair is for — the opacity rides
    /// `mix` and the colour the trailing triple, so only what no other field means is new: the
    /// reciprocal scales and the turn's cosine and sine (resolved in Swift, `Blur`'s own precedent
    /// for a step vector, so neither backend evaluates a transcendental), the region's code and the
    /// blend mode's `shaderCode`. Appended at the end for the reason every field since the colour
    /// triple was.
    var dupInverseScaleX: Float = 1
    var dupInverseScaleY: Float = 1
    var dupCos: Float = 1
    var dupSin: Float = 0
    var dupRegion: UInt32 = 0
    var dupBlendMode: UInt32 = 0
    /// **Glare's star, resolved** (TODO (63)). `threshold` and `intensity` above are shared with
    /// Bloom's own fields; these three are what the gather pass needs and nothing else in this file
    /// does — how many directions to walk, and the first one's angle and the turn between successive
    /// ones, both in radians so the kernel evaluates no trigonometry on a slider's own degrees.
    /// Appended at the end for the reason every field since the colour triple was.
    var glareStreakCount: UInt32 = 0
    var glareAngle: Float = 0
    var glareAngleStep: Float = 0
    /// **The Colour Wheels, resolved** (TODO (63)): per wheel the Oklab `a` and `b` offsets it pushes
    /// by (`saturation · rimChroma · strength`, turned by `hue` — the cosine and sine taken in
    /// Swift, `Blur`'s precedent) and the `L` offset (`luminance · luminanceReach · strength`).
    /// Twelve floats for sixteen knobs, because the kernel never needs a knob, only what it resolves
    /// to; the four range weights it multiplies these by are its own, from the pixel's `L`. Appended
    /// at the end for the reason every field since the colour triple was.
    var wheelShadowsA: Float = 0
    var wheelShadowsB: Float = 0
    var wheelShadowsL: Float = 0
    var wheelMidtonesA: Float = 0
    var wheelMidtonesB: Float = 0
    var wheelMidtonesL: Float = 0
    var wheelHighlightsA: Float = 0
    var wheelHighlightsB: Float = 0
    var wheelHighlightsL: Float = 0
    var wheelGlobalA: Float = 0
    var wheelGlobalB: Float = 0
    var wheelGlobalL: Float = 0
    /// **Where a lens-blur pass's sample set begins in the float table** (TODO (74)) — 0 for the
    /// aperture pass, `Effect.lensBlurSampleCount` for the fill pass that follows it in the same
    /// `weights` binding. The pass's identity is data, as a blur pass's step vector is: the same
    /// kernel reads a different slice. Appended at the end for the reason every field since the
    /// colour triple was.
    var sampleBase: UInt32 = 0
    /// **The Guide, resolved** (TODO (88)): the mode's code, the spacing floored, the slant in
    /// radians, the width in pixels, the ray pitch in radians, the horizon and the two vanishing
    /// points still **normalised** — the kernel scales them by `frameWidth/frameHeight`, which
    /// `params` does not know and the stamp does — and how many points draw. Colour rides the
    /// trailing triple and opacity `mix`, the reuse `duplicateOffset` already makes. Named fields
    /// rather than aliases, for the reader of the kernel; appended at the end for the reason every
    /// field since the colour triple was.
    var guideMode: UInt32 = 0
    var guideSpacing: Float = 1
    /// Minor-line spacing divides `guideSpacing` by this, or is absent at 1. Resolve the stored
    /// Int before narrowing so neither backend needs a bounded integer count or an overflowing +1.
    var guideSubdivisionDivisor: Float = 1
    var guideAngle: Float = 0
    var guideLineWidth: Float = 1
    var guidePitch: Float = 0
    var guideHorizon: Float = 0
    var guideVanishing1X: Float = 0
    var guideVanishing1Y: Float = 0
    var guideVanishing2X: Float = 0
    var guideVanishing2Y: Float = 0
    var guideVanishingCount: UInt32 = 0
    /// **Which colour model HSV/HSL Shift's three scalars act in** (TODO 19): 0 HSV, 1 HSL. Appended at
    /// the end for the reason every field since the colour triple was.
    var colorModel: UInt32 = 0
}

/// One dispatch of `applyEffect` — **the unit both backends iterate, and the whole of what "multi-pass"
/// means here.**
///
/// A pass is a kernel branch and the parameters it runs with, and nothing else: no texture, no index,
/// no reference to the effect that produced it. That is deliberate and is what keeps the encode path
/// uniform — the backend, not the pass, decides which texture a pass reads and writes, by the fixed
/// rule that pass *n* reads pass *n−1*'s output. A pass that needs the effect's *original* input as
/// well (bloom's combine) gets it from a binding that is constant for the whole effect, so even that
/// case adds no field here.
///
/// **There is no pass index in this struct, on purpose.** The obvious design gives each pass an
/// ordinal and has the kernel switch on it; the two blur passes then differ by a branch rather than by
/// data, and every later multi-pass effect has to invent its own meaning for the same integer. Stating
/// the difference as the step vector the pass convolves along means the kernel has one blur case, the
/// horizontal and vertical passes are the same code with different numbers, and a directional blur —
/// which is neither of them — needs nothing new.
struct EffectPass: Equatable {
    var kind: UInt32
    var params: EffectParams
}

extension Effect {

    /// Which branch of `applyEffect`'s switch runs. **Must match the `kEffect…` constants in
    /// `Composite.metal`, case for case**, and is covered the way `BlendMode.shaderCode` is — by
    /// `EffectParityLogicTests` running every effect through both backends, where a wrong code shows
    /// up as one effect rendering as another rather than as a compile error.
    ///
    /// **Levels and Curves share a code.** Both resolve to the same per-channel table and the kernel
    /// has no way to tell them apart, which is the point of resolving them here: a third curve shape
    /// later is a new case in this file and no shader change at all.
    ///
    /// **For a multi-pass effect this is pass 0's kind**, not a summary of the whole thing —
    /// `passes[0] == EffectPass(kind: kindCode, params: params)` is an invariant, asserted by
    /// `EffectMultiPassLogicTests`. A one-pass effect is therefore still fully described by this and
    /// `params`, which is why neither had to change meaning when multi-pass arrived.
    var kindCode: UInt32 {
        switch self {
        case .levels, .curves:     return 0
        case .brightnessContrast:  return 1
        case .hsvShift:            return 2
        case .gradientMap:         return 3
        case .chromaticAberration: return 4
        case .posterize:           return 5
        case .noise:               return 6
        case .blur:                return 7
        // Pass 0 of a bloom is its threshold; the blur and combine codes are reached through `passes`.
        case .bloom:               return 8
        case .sobel:               return 10
        // Pass 0 of a sharpen is a blur pass — sharing blur's code precedented by Levels/Curves
        // sharing 0, and what makes `passes[0] == EffectPass(kind: kindCode, params: params)` (the
        // invariant this property exists to serve) hold without a wasted copy pass.
        case .sharpen:             return 7
        case .outline:             return 12
        case .recolor:             return 13
        case .crtScreen:           return 14
        // Pass 0 of a duplicate offset is the resample; the combine's code is reached through `passes`.
        case .duplicateOffset:     return 15
        // Fog Glow **is** a bloom (`Glare.asBloom`), reached by literal delegation rather than a
        // second copy of code 8; Streaks and Simple Star's pass 0 is the same threshold kernel bloom's
        // is, `Sharpen`'s precedent for sharing a code with no wasted pass.
        case .glare(let glare):
            if glare.type == .fogGlow { return Effect.bloom(glare.asBloom).kindCode }
            return 8
        case .colorWheels:         return 18
        case .lensBlur:            return 19
        case .guide:               return 20
        }
    }

    /// This effect's parameters, flattened — pass 0's, for an effect with more than one. Effects fully
    /// resolved into `lookupTable` contribute nothing here beyond what the kernel needs after the
    /// lookup.
    var params: EffectParams {
        var p = EffectParams()
        switch self {
        case .levels, .curves:
            break
        case .brightnessContrast(let bc):
            p.brightness = Float(bc.brightness)
            p.contrast = Float(bc.contrast)
        case .hsvShift(let hsv):
            // Turns rather than degrees, because that is the unit `ColorMath` works in and the
            // conversion belongs on the side that has a `Double` to do it in. The same two fields
            // carry the colorize reading too — `isColorize` is what tells the kernel which one it
            // is holding, not a different pair of scalars.
            p.hueTurns = Float(hsv.hueDegrees / 360)
            p.saturation = Float(hsv.saturation)
            p.value = Float(hsv.value)
            p.isColorize = hsv.colorize ? 1 : 0
            p.colorModel = hsv.colorModel == .hsl ? 1 : 0
        case .gradientMap(let map):
            p.mix = Float(map.mix)
        case .chromaticAberration(let ca):
            p.offsetX = Float(ca.offsetX)
            p.offsetY = Float(ca.offsetY)
        case .posterize(let post):
            p.levels = Float(max(2, post.levels))
            p.screen = post.screen.code
            p.screenStrength = Float(post.screenStrength)
        case .noise(let noise):
            p.amount = Float(noise.amount)
            p.seed = noise.seed
            p.isMonochrome = noise.isMonochrome ? 1 : 0
        case .blur(let blur):
            p.taps = UInt32(Self.tapCount(forRadius: blur.radius))
            let angle = Self.periodicRadians(blur.angleDegrees)
            let step = blur.isDirectional
                ? SIMD2<Double>(cos(angle), sin(angle))
                : SIMD2<Double>(1, 0)
            p.offsetX = Float(step.x)
            p.offsetY = Float(step.y)
        case .bloom(let bloom):
            p.threshold = Float(min(max(bloom.threshold, 0), 1))
            p.intensity = Float(max(bloom.intensity, 0))
            p.taps = UInt32(Self.tapCount(forRadius: bloom.radius))
            // The glow's tint — see `Bloom.color`'s doc for why alpha is ignored and white is the
            // identity. Reuses the same trailing scalars `Outline` binds its stroke colour to
            // (`EffectParams`'s own doc: appended at the end so a new field cannot shift another
            // effect's), which is safe because the two never run in the same pass: this is bloom's
            // combine pass and that is outline's one pass.
            p.colorR = Float(min(max(bloom.color.red, 0), 1))
            p.colorG = Float(min(max(bloom.color.green, 0), 1))
            p.colorB = Float(min(max(bloom.color.blue, 0), 1))
        case .sobel(let sobel):
            // The divisor that peak-normalizes the magnitude without ever clipping it. Max |Gx| = 4
            // for input in [0, 1], but the true maximum of sqrt(Gx² + Gy²) over all binary 3×3
            // patterns is sqrt(20) ≈ 4.4721 (attained at Gx = 2, Gy = 4, a diagonal step — enumerated
            // over all 512 patterns rather than assumed). Dividing by 4 instead would clip a diagonal
            // edge by up to 12%; dividing by 8 never clips but reads a straight edge at 0.5, dimmer
            // than it needs to be. This is exactly the kind of constant a backend parity sweep cannot
            // see — both backends receive whatever `amount` Swift resolved — so it is recorded here
            // rather than as a shader literal, and `testTheSobelImpulseMatchesTheKnownGradientKernels`
            // states the expected bytes this produces.
            //
            // **The divisor stays exactly this: `gain` multiplies it rather than replacing it.**
            // `amount` still carries their product into `EffectParams`, because both kernels apply it
            // with one multiply before the clamp to `rgb <= a` — `magnitude · (divisor · gain)` and
            // `magnitude · divisor · gain` are the same float either way, so folding the two into one
            // scalar here costs nothing and needs no new field. Floored at 0 rather than capped, the
            // same shape `bloom.intensity` takes two lines up: a negative gain would flip which side
            // of an edge reads bright, which is not a knob anything asked for.
            let divisor = Float(1.0 / 20.0.squareRoot())
            p.amount = divisor * Float(max(sobel.gain, 0))
        case .sharpen(let sharpen):
            p.taps = UInt32(Self.tapCount(forRadius: sharpen.radius))
            p.offsetX = 1
            p.offsetY = 0
            p.amount = Float(sharpen.amount)
        case .outline(let outline):
            // `amount` carries the (fractional) search radius rather than `taps`, which is a uint and
            // would truncate a non-integer width — the Euclidean comparison inside the kernel needs
            // the exact value, not its ceiling.
            p.amount = Float(min(max(outline.width, 0), Self.maxOutlineRadius))
            p.threshold = Float(min(max(outline.threshold, 0), 1))
            p.colorR = Float(min(max(outline.color.red, 0), 1))
            p.colorG = Float(min(max(outline.color.green, 0), 1))
            p.colorB = Float(min(max(outline.color.blue, 0), 1))
        case .recolor(let recolor):
            // The count the kernel walks is the *table's*, which is capped — see `recolorTable`.
            p.recolorEntryCount = UInt32(min(recolor.entries.count, Self.maxRecolorEntries))
            p.preserveShading = recolor.preserveShading ? 1 : 0
        case .crtScreen(let screen):
            // Resolved once here, `Effect.swift`'s own rule: the kernel is handed `k`, not the slider,
            // and a strength past 1 or below 0 means the end of the slider rather than a picture
            // neither backend was written for. A non-finite value is its identity.
            func unit(_ v: Double) -> Float { v.isFinite ? Float(min(max(v, 0), 1)) : 0 }
            p.scanlines = unit(screen.scanlines)
            p.scanlinePeriod = screen.scanlinePeriod.isFinite ? Float(max(screen.scanlinePeriod, 1)) : 1
            p.apertureMask = unit(screen.apertureMask)
            p.curvature = Float(Double(unit(screen.curvature)) * CRTScreen.maxCurvature)
            p.vignette = unit(screen.vignette)
            // Keep the payload finite when a valid saved Double exceeds Float's representation.
            // The stored knob stays unchanged; a zero radial component must still have zero fringe.
            let largestFringe = Double(Float.greatestFiniteMagnitude)
            p.aberration = screen.aberration.isFinite
                ? Float(min(max(screen.aberration, -largestFringe), largestFringe)) : 0
        case .duplicateOffset(let dup):
            // The box, resolved once for both backends — `DuplicateOffset`'s doc says which field
            // carries which. A non-finite scalar is its identity; a scale under `minimumScale` in
            // magnitude is floored there with its sign kept, so a mirrored copy stays mirrored.
            func finite(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
            func scale(_ v: Double) -> Double {
                let s = finite(v, 1)
                return abs(s) < DuplicateOffset.minimumScale
                    ? (s < 0 ? -DuplicateOffset.minimumScale : DuplicateOffset.minimumScale) : s
            }
            p.offsetX = Float(finite(dup.offsetX, 0))
            p.offsetY = Float(finite(dup.offsetY, 0))
            p.dupInverseScaleX = Float(1 / scale(dup.scaleX))
            p.dupInverseScaleY = Float(1 / scale(dup.scaleY))
            let radians = Self.periodicRadians(dup.rotationDegrees)
            p.dupCos = Float(cos(radians))
            p.dupSin = Float(sin(radians))
            p.dupRegion = dup.region.code
            // `compositedMode`, as the layer panel does: `clipToBelow` is not a blend and composites
            // as Normal wherever it reaches a backend.
            p.dupBlendMode = dup.blendMode.compositedMode.shaderCode
            p.mix = Float(min(max(finite(dup.opacity, 1), 0), 1))
            p.colorR = Float(min(max(dup.color.red, 0), 1))
            p.colorG = Float(min(max(dup.color.green, 0), 1))
            p.colorB = Float(min(max(dup.color.blue, 0), 1))
        case .glare(let glare):
            if glare.type == .fogGlow { return Effect.bloom(glare.asBloom).params }
            let s = glare.resolvedAsStreaks
            p.threshold = Float(min(max(s.threshold, 0), 1))
            p.intensity = Float(max(s.intensity, 0))
            p.taps = UInt32(Self.tapCount(forRadius: s.length))
            let count = Self.glareStreakCount(s)
            p.glareStreakCount = UInt32(count)
            p.glareAngleStep = count > 0 ? Float.pi / Float(count) : 0
            p.glareAngle = Float(Self.periodicRadians(s.angleOffset))
            // No colour of its own — white is `bloomCombine`'s identity, the reused kind's own rule.
            p.colorR = 1; p.colorG = 1; p.colorB = 1
        case .colorWheels(let wheels):
            // Each wheel resolved once, in `Double`, to the three offsets the kernel adds —
            // `ColorWheels`' doc. A non-finite knob is its identity; saturation and strength clamp
            // to their sliders and luminance to ±1, so a key past the slider means the end of the
            // slider rather than a push neither backend was written for. Hue is the one unbounded
            // input, and `cos`/`sin` are what wrap it.
            func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
            func resolve(_ w: ColorWheels.Wheel) -> (a: Float, b: Float, l: Float) {
                let strength = unit(w.strength)
                let chroma = unit(w.saturation) * ColorWheels.rimChroma * strength
                let radians = Self.periodicRadians(w.hue)
                let lift = (w.luminance.isFinite ? min(max(w.luminance, -1), 1) : 0)
                    * ColorWheels.luminanceReach * strength
                return (Float(chroma * cos(radians)), Float(chroma * sin(radians)), Float(lift))
            }
            let shadows = resolve(wheels.shadows), midtones = resolve(wheels.midtones)
            let highlights = resolve(wheels.highlights), global = resolve(wheels.global)
            p.wheelShadowsA = shadows.a; p.wheelShadowsB = shadows.b; p.wheelShadowsL = shadows.l
            p.wheelMidtonesA = midtones.a; p.wheelMidtonesB = midtones.b; p.wheelMidtonesL = midtones.l
            p.wheelHighlightsA = highlights.a; p.wheelHighlightsB = highlights.b; p.wheelHighlightsL = highlights.l
            p.wheelGlobalA = global.a; p.wheelGlobalB = global.b; p.wheelGlobalL = global.l
        case .lensBlur(let lens):
            // Pass 0's block: the aperture gather. `taps` is its sample count — every sample, or
            // none at all when the radius is 0 and the pass is the identity — and `sampleBase` is
            // where its offsets start in `weights` (0; the fill pass in `passes` starts after it).
            // The radius itself is already in the offsets, so the kernel never sees it; `threshold`
            // is Bloom's own field and `amount` carries the boost, the same trailing-scalar reuse
            // `sharpen.amount` and `outline.width` make.
            p.taps = Self.lensBlurRadius(lens.radius) > 0 ? UInt32(Self.lensBlurSampleCount) : 0
            p.sampleBase = 0
            p.threshold = Float(lens.threshold.isFinite ? min(max(lens.threshold, 0), 1) : 1)
            p.amount = Float(lens.boost.isFinite ? max(lens.boost, 0) : 0)
        case .guide(let guide):
            // Resolved once, `Effect.swift`'s own rule: a non-finite knob is its identity, the
            // spacing is floored at 2 so a line has a gap beside it, the density at 1, and the
            // width at 0 — a zero width draws nothing, which is how a family is switched off.
            func finite(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
            p.guideMode = guide.mode.code
            p.guideSpacing = Float(max(finite(guide.spacing, 64), 2))
            p.guideSubdivisionDivisor = Float(Double(max(guide.subdivisions, 0)) + 1)
            p.guideAngle = Float(Self.periodicRadians(finite(guide.angleDegrees, 30)))
            p.guideLineWidth = Float(max(finite(guide.lineWidth, 1), 0))
            p.guidePitch = Float(Double.pi / Double(max(guide.density, 1)))
            p.guideHorizon = Float(finite(guide.horizon, 0.5))
            p.guideVanishing1X = Float(finite(guide.vanishingPoint1X, 0.5))
            p.guideVanishing1Y = Float(finite(guide.vanishingPoint1Y, 0.5))
            p.guideVanishing2X = Float(finite(guide.vanishingPoint2X, 0.5))
            p.guideVanishing2Y = Float(finite(guide.vanishingPoint2Y, 0.5))
            p.guideVanishingCount = guide.twoPoint ? 2 : 1
            p.mix = Float(min(max(finite(guide.opacity, 0.5), 0), 1))
            p.colorR = Float(min(max(guide.color.red, 0), 1))
            p.colorG = Float(min(max(guide.color.green, 0), 1))
            p.colorB = Float(min(max(guide.color.blue, 0), 1))
        }
        return p
    }

    /// **The pass list — one entry per dispatch, run in order, each fed the previous one's output.**
    ///
    /// Every per-pixel effect returns exactly one entry, and that is what keeps a single-pass effect
    /// from paying for this: one pass means no intermediate texture is allocated and the encode path is
    /// the single dispatch it was before multi-pass existed.
    ///
    /// A Gaussian blur is two entries whose only difference is the step vector — `(1, 0)` then
    /// `(0, 1)`. A directional blur is one entry stepping along its angle. Bloom is four: threshold,
    /// the two blur passes, then a combine that reads the effect's *original* input alongside the
    /// blurred bright pass. The combine is the one pass that needs a second texture, and it is bound
    /// for every pass rather than declared per pass, so nothing here has to describe it.
    var passes: [EffectPass] {
        let first = EffectPass(kind: kindCode, params: params)
        switch self {
        case .blur(let blur):
            // A directional blur is genuinely one convolution along one line; only the Gaussian is
            // separable into two, and the second pass differs from the first by two floats.
            guard !blur.isDirectional else { return [first] }
            var vertical = first
            vertical.params.offsetX = 0
            vertical.params.offsetY = 1
            return [first, vertical]

        case .bloom:
            var horizontal = first
            horizontal.kind = Self.kBlur1D
            horizontal.params.offsetX = 1
            horizontal.params.offsetY = 0
            var vertical = horizontal
            vertical.params.offsetX = 0
            vertical.params.offsetY = 1
            var combine = first
            combine.kind = Self.kBloomCombine
            return [first, horizontal, vertical, combine]

        case .sharpen:
            // `first` already IS the horizontal blur pass — its kind is 7 (shared with blur) and its
            // params already carry the step (1, 0), unlike bloom's pass 0, which is a threshold and so
            // has to be rebuilt into a blur pass from scratch.
            var vertical = first
            vertical.params.offsetX = 0
            vertical.params.offsetY = 1
            var combine = first
            combine.kind = Self.kSharpenCombine
            return [first, vertical, combine]

        case .duplicateOffset:
            // The resample (pass 0, `kindCode`) gathers the copy's coverage through the box's inverse;
            // the combine reads that beside the effect's *original* — bloom's combine shape exactly,
            // with the same parameter block, since the combine reads the colour, the mode and the
            // region and the resample reads the box.
            var combine = first
            combine.kind = Self.kDuplicateCombine
            return [first, combine]

        case .lensBlur(let lens):
            // The aperture, then the fill — `LensBlur`'s ruling 1. The fill is the same kind over
            // the same table, differing in where its offsets start, how many there are, and that
            // it weights nothing: the first pass has already weighted the highlights, and a second
            // weighting would boost the boost. Two identities at a zero radius, byte for byte.
            var fill = first
            fill.params.taps = Self.lensBlurRadius(lens.radius) > 0 ? UInt32(Self.lensBlurFillSampleCount) : 0
            fill.params.sampleBase = UInt32(Self.lensBlurSampleCount)
            fill.params.amount = 0
            return [first, fill]

        case .glare(let glare):
            // Fog Glow is a bloom, not three passes of its own — `Glare.asBloom`'s doc.
            if glare.type == .fogGlow { return Effect.bloom(glare.asBloom).passes }
            // Streaks and Simple Star: `first` is already the threshold pass (`kindCode` is 8 for
            // this branch), so it is reused exactly as bloom's own `first` is — the gather in between
            // is the one new kind, and the combine is bloom's own, tinted white by `params` above.
            // **Always three passes, never `N + 2`**: the gather loops over every direction inside one
            // dispatch, because the contract hands a pass only its predecessor and the effect's
            // unchanged original — never a *named* earlier pass — so `N` chained blur-kind passes
            // would each blur the direction before it rather than the shared bright pass (`Glare`'s
            // own doc, point 3).
            var gather = first
            gather.kind = Self.kGlareStreaks
            var combine = first
            combine.kind = Self.kBloomCombine
            return [first, gather, combine]

        default:
            return [first]
        }
    }

    /// **`passes`, with every pass told where this buffer sits in the frame and how big the frame
    /// is** — RENDER.md §3.8.
    ///
    /// One place rather than two, because both backends need the same stamp and a pass built with a
    /// different origin on the GPU than on the CPU is a divergence a parity sweep would report as an
    /// effect bug. `frameSize` is the buffer's own size for every whole-frame composite — both
    /// dispatchers substitute it when a caller names no frame — so `passes` itself is unchanged for
    /// every existing caller and no kernel ever reads a zero frame.
    func passes(inFrameAt origin: (x: UInt32, y: UInt32),
                frameSize: (width: UInt32, height: UInt32)) -> [EffectPass] {
        passes.map {
            var stamped = $0
            stamped.params.originX = origin.x
            stamped.params.originY = origin.y
            stamped.params.frameWidth = frameSize.width
            stamped.params.frameHeight = frameSize.height
            return stamped
        }
    }

    /// The half-kernel weights a blur pass convolves with — `weights[0]` at the centre and
    /// `weights[i]` at `±i` steps, **normalized in `Double` so the full kernel sums to 1** before it is
    /// narrowed to `Float`.
    ///
    /// Resolved here for exactly the reason `lookupTable` is: the alternative is `exp` in both kernels,
    /// and a transcendental evaluated once by Metal with fast math on and once by libm is the kind of
    /// disagreement a parity sweep would then report as a blur bug. Neither backend computes a weight;
    /// both are handed the same floats and do a weighted sum. **Bound unconditionally**, one element
    /// long for the effects that do not convolve, so the binding contract does not vary by kind — the
    /// same rule `lookupTable` follows.
    var weights: [Float] {
        switch self {
        case .blur(let blur): return Self.gaussianHalfKernel(radius: blur.radius)
        case .bloom(let bloom): return Self.gaussianHalfKernel(radius: bloom.radius)
        // The exact same call `Effect.blur` makes at the same radius — not a re-derivation. Pinned by
        // `testSharpenSharesItsBlurKernelWithBlurAtTheSameRadius`, which is what would catch a copy
        // that quietly stopped being the same call.
        case .sharpen(let sharpen): return Self.gaussianHalfKernel(radius: sharpen.radius)
        case .glare(let glare):
            if glare.type == .fogGlow { return Effect.bloom(glare.asBloom).weights }
            let s = glare.resolvedAsStreaks
            return Self.fadeHalfKernel(fade: s.fade, taps: Self.tapCount(forRadius: s.length))
        // Offsets, not weights — `LensBlur`'s ruling 1. The one effect whose float table is a
        // sample set, read as `(weights[2i], weights[2i + 1])` pairs by both kernels.
        case .lensBlur(let lens):
            return Self.lensBlurSampleOffsets(radius: lens.radius, blades: lens.blades)
        default: return [1]
        }
    }

    /// **The lens blur's two sample sets, in pixels** — the aperture's `lensBlurSampleCount` `(dx, dy)`
    /// pairs at `(1 − lensBlurFillShare) · radius`, shaped by `blades`, then the fill's
    /// `lensBlurFillSampleCount` pairs at `lensBlurFillShare · radius`, always round — flattened one
    /// after the other, which is how `sampleBase` addresses them. `[0, 0]` at a zero radius (the
    /// kernels never read it then; `taps` is 0).
    ///
    /// A Vogel spiral: point `i` sits at radius `√((i + ½) / N)` and angle `i · 2.39996…` (the golden
    /// angle), which tiles a disc with even density and no concentric rings. For `blades ≥ 3` each
    /// point is scaled out to the regular `blades`-gon's radius in its own direction —
    /// `cos(π/n) / cos(φ)`, `φ` the angle to the nearest apothem, one vertex on +x — so the disc
    /// becomes the polygon with its density kept. Resolved in `Double` and narrowed once, `Blur`'s
    /// Gaussian precedent: neither backend evaluates a sine of a sample index.
    static func lensBlurSampleOffsets(radius: Double, blades: Int) -> [Float] {
        let r = lensBlurRadius(radius)
        guard r > 0 else { return [0, 0] }
        return vogelDisc(count: lensBlurSampleCount, radius: r * (1 - lensBlurFillShare), blades: blades)
            + vogelDisc(count: lensBlurFillSampleCount, radius: r * lensBlurFillShare, blades: 0)
    }

    private static func vogelDisc(count: Int, radius: Double, blades: Int) -> [Float] {
        let goldenAngle = Double.pi * (3 - 5.0.squareRoot())
        var offsets: [Float] = []
        offsets.reserveCapacity(count * 2)
        for i in 0..<count {
            let rho = ((Double(i) + 0.5) / Double(count)).squareRoot()
            let theta = Double(i) * goldenAngle
            var scale = rho * radius
            if blades >= 3 {
                let sector = 2 * Double.pi / Double(blades)
                let phi = theta.truncatingRemainder(dividingBy: sector) - sector / 2
                scale *= cos(Double.pi / Double(blades)) / cos(phi)
            }
            offsets.append(Float(scale * cos(theta)))
            offsets.append(Float(scale * sin(theta)))
        }
        return offsets
    }

    /// The samples the aperture gather takes — `LensBlur`'s ruling 1. With the fill's sixteen the
    /// cost at every radius is `4 · (64 + 16)` texel reads per pixel, bilinear.
    static let lensBlurSampleCount = 64

    /// The samples the fill gather takes, from the aperture pass's output.
    static let lensBlurFillSampleCount = 16

    /// The share of the radius the fill disc takes, the aperture taking the rest. 0.15 is a little
    /// under the aperture's own sample spacing (`0.85 · r · √(π/64) ≈ 0.19 r`), so each dot's fill
    /// meets its neighbours' and the effective 1,024-sample kernel is continuous to the eye.
    static let lensBlurFillShare = 0.15

    /// `LensBlur.radius`, clamped to the model's domain: non-negative, finite, and no further than
    /// `maxBlurTaps` for the apron's sake (ruling 3).
    private static func lensBlurRadius(_ radius: Double) -> Double {
        radius.isFinite ? min(max(radius, 0), Double(maxBlurTaps)) : 0
    }

    /// A streak's per-tap weight, `weights[i] = fade^i` — 1 at the centre, decaying geometrically
    /// outward, unnormalized (unlike a blur's Gaussian) because a streak is meant to carry real
    /// brightness outward rather than average it away; `intensity` is the artist's control over how
    /// much of the total reaches the combine. A zero radius, like a blur's, returns `[1]`.
    private static func fadeHalfKernel(fade: Double, taps: Int) -> [Float] {
        guard taps > 0 else { return [1] }
        let clamped = fade.isFinite ? min(max(fade, 0), 1) : 0
        return (0...taps).map { Float(pow(clamped, Double($0))) }
    }

    /// How many streak directions this Glare number-of-streaks resolves to: floored at 2 (one
    /// direction is not a star) and capped at `maxGlareStreaks`, the same "a real limit, not a
    /// defensive one" reasoning `maxRecolorEntries` states — a direction costs one inner-loop pass
    /// over the frame, so an unbounded count is an unbounded cost per pixel.
    private static func glareStreakCount(_ glare: Glare) -> Int {
        min(max(glare.streaks, 2), maxGlareStreaks)
    }

    /// The most directions a Streaks glare walks. Sized to the artist-facing slider (2…16), which is
    /// already generous next to `maxRecolorEntries`' 64 — a direction is an inner loop, not a binding.
    static let maxGlareStreaks = 16

    /// **The recolour's entries, resolved for the kernels** — one `RecolorTableEntry` per entry, in
    /// list order, and **bound unconditionally**, one zeroed element long for every other effect, so
    /// the binding contract does not vary by kind (the same rule `weights` and `lookupTable` follow).
    /// `EffectParams.recolorEntryCount` says how many of them are live; a zeroed entry has tolerance 0
    /// and so claims nothing even if it were walked.
    ///
    /// Capped at `maxRecolorEntries`: the table reaches the GPU through `setBytes`, whose limit is
    /// 4 KB, and 64 entries of 48 bytes is 3 KB. The settings bar stops offering Add at the cap.
    var recolorTable: [RecolorTableEntry] {
        guard case .recolor(let recolor) = self, !recolor.entries.isEmpty else { return [RecolorTableEntry()] }
        return recolor.entries.prefix(Self.maxRecolorEntries).map(RecolorTableEntry.init)
    }

    /// The most entries a recolour renders. **A real limit, not a defensive one**, for `maxBlurTaps`'
    /// reason: both backends have to agree on what an over-long list means, and here it means the
    /// first 64 are live. 4 KB is `setBytes`' ceiling and 64 × 48 bytes sits under it.
    static let maxRecolorEntries = 64

    /// `2 · maxBlurTaps + 1` samples per pass is the ceiling a blur's cost is measured against; see
    /// `Blur` for why the cap is a real limit rather than a defensive one.
    static let maxBlurTaps = 128

    /// The ceiling on `Outline.width`. **Bounds a quadratic-cost kernel, not a linear one** — a direct
    /// disc gather is `O((2r + 1)²)` reads per pixel, so `maxBlurTaps`'s 128 would be 66,049 reads per
    /// pixel here rather than 257. Chosen far more conservatively for that reason: at the ceiling this
    /// is still ~2,401 reads/pixel, already two orders of magnitude past a same-radius blur.
    static let maxOutlineRadius = 24.0

    /// **Whether every output pixel reads its own input pixel and no other** — no reach in any direction, so
    /// a picture cut in columns as well as rows is exact (`FrameTileKeys`). `verticalKernelRadius` cannot say
    /// it: a sideways offset reaches no row. Exhaustive, so a new effect is a compile error here.
    var readsOnlyItsOwnPixel: Bool {
        switch self {
        case .levels, .curves, .brightnessContrast, .hsvShift, .gradientMap, .posterize, .noise, .recolor,
             .colorWheels, .guide:
            return true
        case .blur, .bloom, .sharpen, .sobel, .outline, .chromaticAberration, .crtScreen, .duplicateOffset,
             .glare, .lensBlur:
            return false
        }
    }

    /// **How many rows above and below a pixel this effect's kernels reach** — the number RENDER.md
    /// §3.8's strip apron is summed from.
    ///
    /// Here rather than in the strip driver for this file's own stated rule: an effect's
    /// *interpretation* — which knob means what, how a radius becomes a set of taps — happens exactly
    /// once, in Swift, and both backends consume the result. A radius re-derived by the driver is a
    /// second reading of the same knob, and the way that fails is a strip whose apron is one row too
    /// short: a seam a few pixels wide, in one band of the picture, with no error anywhere.
    ///
    /// **Rows, not pixels, because a strip is cut horizontally.** A Gaussian blur's horizontal pass
    /// reaches sideways and a strip is full width, so only the vertical pass costs an apron.
    ///
    /// - `blur`, `bloom` and `sharpen` are `taps` — the same `tapCount` their weights are built from,
    ///   and the loop in `blur1D` steps `1...taps` along `(0, 1)`. A **directional** blur's single
    ///   pass steps along its own angle, whose vertical component is at most 1, so `taps` bounds it
    ///   too rather than needing its own trigonometry.
    /// - `sobel` is 1: a 3x3 gather.
    /// - `outline` is the ceiling of its clamped Euclidean search radius, which is what
    ///   `int searchRadius = int(ceil(radius))` in the kernel walks.
    /// - `chromaticAberration` is the ceiling of its vertical displacement **plus one**, because the
    ///   tap is bilinear: a sample at y + 2.5 reads rows 2 and 3 away.
    /// - `crtScreen` is **a reach that depends on the frame**, which is why this takes the frame's
    ///   size at all. Its curvature pulls a corner's source `k · H/2` rows inward
    ///   (`w.y = n.y · (1 + k·n.x²)`, at most `k` in normalised units, over a half-height of `H/2`),
    ///   and its fringe reaches `|aberration|` pixels more at the edge, bilinear, so plus one.
    /// - `duplicateOffset` is the second, and the one that needs the frame's **width** as well: its
    ///   gather is the box's inverse map, an affine of the frame coordinate, so the source row's
    ///   distance from the destination row is itself affine in `(x, y)` and takes its largest value
    ///   at one of the frame's four corners — which is where it is read, exactly, rather than bounded
    ///   by a guess. A turned copy on a wide canvas pulls further vertically at the far corners than
    ///   at the near ones, which is what a height-only bound would miss. Plus one for the bilinear
    ///   tap, capped at the frame's rows: holding the whole frame already supplies every nontransparent
    ///   source row. A large offset or a small scale needs no context beyond that.
    /// - Every per-pixel grade is 0. `noise` and a screened `posterize` are 0 *here* and are not
    ///   therefore free under a strip — they read absolute position rather than a neighbourhood, so
    ///   no apron can carry them and `EffectParams.originX/originY` is what does.
    /// The three source-coordinate gathers share one final bound: the whole frame already supplies
    /// every source row, whether exterior taps clamp to an edge or read transparent. Bound in Double
    /// before Int, since a finite saved displacement need not fit an integer.
    func verticalKernelRadius(frameSize: (width: Int, height: Int)) -> Int {
        let frameHeight = frameSize.height
        let sourceRows: Double
        switch self {
        case .blur(let blur): return Self.tapCount(forRadius: blur.radius)
        case .bloom(let bloom): return Self.tapCount(forRadius: bloom.radius)
        case .sharpen(let sharpen): return Self.tapCount(forRadius: sharpen.radius)
        case .sobel: return 1
        case .outline(let outline):
            return Int(min(max(outline.width, 0), Self.maxOutlineRadius).rounded(.up))
        case .chromaticAberration(let aberration):
            guard aberration.offsetY.isFinite else { return 0 }
            sourceRows = abs(aberration.offsetY).rounded(.up) + 1
        case .crtScreen:
            let p = params
            let pull = Double(p.curvature) * Double(max(frameHeight, 0)) / 2
            sourceRows = pull.rounded(.up) + abs(Double(p.aberration)).rounded(.up) + 1
        case .duplicateOffset:
            let width = Double(max(frameSize.width, 0)), height = Double(max(frameHeight, 0))
            var reach = 0.0
            for corner in [SIMD2<Double>(0, 0), SIMD2<Double>(width, 0),
                           SIMD2<Double>(0, height), SIMD2<Double>(width, height)] {
                let source = Self.duplicateSource(of: corner, params: params,
                                                  frame: SIMD2<Double>(width, height))
                reach = max(reach, abs(source.y - corner.y))
            }
            sourceRows = reach.rounded(.up) + 1
        case .glare(let glare):
            if glare.type == .fogGlow { return Effect.bloom(glare.asBloom).verticalKernelRadius(frameSize: frameSize) }
            // Every direction's own vertical reach, taken at its worst — `duplicateOffset`'s own
            // "read it, don't guess it" reasoning, over `maxGlareStreaks` directions rather than four
            // corners.
            let p = params
            let taps = Int(p.taps)
            guard taps > 0 else { return 0 }
            let count = Int(p.glareStreakCount)
            var maxSine = 0.0
            for i in 0..<count {
                // The CPU widens the payload before adding; Metal forms the angle in Float.
                // Inspect both bounded forms, with one row for bilinear/Float rounding.
                let cpuAngle = Double(p.glareAngle) + Double(i) * Double(p.glareAngleStep)
                let metalAngle = p.glareAngle + Float(i) * p.glareAngleStep
                maxSine = max(maxSine, abs(sin(cpuAngle)), abs(sin(Double(metalAngle))))
            }
            return Int((Double(taps) * maxSine).rounded(.up)) + 1
        // The reach is the radius — the two passes' discs sum to it (`lensBlurSampleOffsets` scales
        // the unit disc, and a polygon's radius never exceeds 1) — plus one bilinear tap per pass.
        case .lensBlur(let lens):
            return Int(Self.lensBlurRadius(lens.radius).rounded(.up)) + 2
        case .levels, .curves, .brightnessContrast, .hsvShift, .gradientMap, .posterize, .noise,
             .recolor, .colorWheels, .guide:
            return 0
        }
        let frameRows = max(frameHeight, 0)
        guard sourceRows.isFinite, sourceRows < Double(frameRows) else { return frameRows }
        return Int(sourceRows)
    }

    /// **Where a duplicate offset's copy reads from, for one frame position** — the box's inverse
    /// map, stated once in `Double` so the apron above and `DuplicateOffsetEffectLogicTests`' hand
    /// computations share it with the two kernels' `Float` transcriptions
    /// (`EffectReference.duplicateResample`, `duplicateResample` in `Composite.metal`).
    ///
    /// `M(x) = c + t + R(θ)·S·(x − c)`, so `M⁻¹(p) = c + S⁻¹·R(−θ)·(p − c − t)`, with `R(−θ)·v =
    /// (v.x·cos θ + v.y·sin θ, −v.x·sin θ + v.y·cos θ)` — `CGAffineTransform.rotated(by:)`'s
    /// convention, which is the Move box's. `params` already holds `cos`, `sin` and the reciprocal
    /// scales, so this reads the resolved block rather than the knobs.
    static func duplicateSource(of position: SIMD2<Double>, params: EffectParams,
                                frame: SIMD2<Double>) -> SIMD2<Double> {
        let centre = frame * 0.5
        let q = position - centre - SIMD2<Double>(Double(params.offsetX), Double(params.offsetY))
        let cosine = Double(params.dupCos), sine = Double(params.dupSin)
        let turned = SIMD2<Double>(cosine * q.x + sine * q.y, -sine * q.x + cosine * q.y)
        return centre + turned * SIMD2<Double>(Double(params.dupInverseScaleX), Double(params.dupInverseScaleY))
    }

    /// **Whether this effect's pixels depend on where in the frame they are**, rather than only on
    /// what is around them — the property no apron can pay for.
    ///
    /// `noiseValue(gid, …)` hashes the pixel's coordinates and `screenValue(kind, gid)` indexes a 4x4
    /// screen by `gid.y & 3`, so a buffer that is a *window* onto the frame reads a shifted field
    /// unless it is told where its window sits. `EffectParams.originX/originY` is what tells it, and
    /// this is the predicate a test asserts the two lists against so a sixteenth effect that reads
    /// `gid` cannot be added without one.
    var readsAbsolutePosition: Bool {
        switch self {
        case .noise: return true
        case .posterize(let posterize): return posterize.screen != .none
        // The third, and the first that reads a neighbourhood *as well*: its curvature and vignette
        // are about the frame's centre and its scanlines about the frame's rows, so it needs the
        // origin and the frame size, and its curvature needs an apron on top of both.
        case .crtScreen: return true
        // The fourth: the box is about the frame's centre, so the copy is gathered from a frame
        // coordinate, and a strip has to know where in the frame it sits to gather the right rows.
        case .duplicateOffset: return true
        // The fifth, and the purest: a guide is nothing *but* position — its lines are laid out on
        // the frame, and its horizon and vanishing points are shares of the frame's size.
        case .guide: return true
        // Glare's gather reaches sideways along an angle, like a directional blur, but never asks
        // where in the *frame* it is — no centre, no vignette, nothing keyed on absolute position.
        case .levels, .curves, .brightnessContrast, .hsvShift, .gradientMap, .chromaticAberration,
             .blur, .bloom, .sobel, .sharpen, .outline, .recolor, .glare, .colorWheels, .lensBlur:
            return false
        }
    }

    private static func tapCount(forRadius radius: Double) -> Int {
        guard radius.isFinite, radius > 0 else { return 0 }
        return Int(min(radius, Double(maxBlurTaps)).rounded())
    }

    /// Keep periodic knobs finite before radians or Float narrowing; stored degrees stay unchanged.
    static func periodicRadians(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        return degrees.truncatingRemainder(dividingBy: 360) * .pi / 180
    }

    /// `w[i] = exp(-i² / 2σ²)`, σ = radius/3, normalized so `w[0] + 2 Σ w[i] == 1`.
    ///
    /// A zero radius returns `[1]`, which makes the blur exactly the identity rather than nearly one —
    /// the single centre tap reproduces the texel it read, and the identity test can assert bytes.
    private static func gaussianHalfKernel(radius: Double) -> [Float] {
        let taps = tapCount(forRadius: radius)
        guard taps > 0 else { return [1] }
        let sigma = max(radius / 3, 1e-4)
        let denominator = 2 * sigma * sigma
        let unnormalized = (0...taps).map { exp(-Double($0 * $0) / denominator) }
        let total = unnormalized[0] + 2 * unnormalized.dropFirst().reduce(0, +)
        return unnormalized.map { Float($0 / total) }
    }

    /// **Must match the `kEffect…` constants in `Composite.metal` and `EffectReference`**, the same
    /// contract `kindCode` carries — named here because `passes` reaches two branches no `kindCode`
    /// ever returns.
    private static let kBlur1D: UInt32 = 7
    private static let kBloomCombine: UInt32 = 9
    private static let kSharpenCombine: UInt32 = 11
    private static let kDuplicateCombine: UInt32 = 16
    private static let kGlareStreaks: UInt32 = 17

    /// 256 RGBA entries, 1024 bytes — the resolved transfer table, and **the only form a curve reaches
    /// either backend in**.
    ///
    /// Bound unconditionally, with an identity ramp for the effects that do not read it, so the
    /// kernel's binding contract does not vary by kind. 1 KB per dispatch is inside `setBytes`' 4 KB
    /// limit and below the noise floor of a canvas-sized read.
    ///
    /// Indexed by channel for Levels and Curves (`out.r = lut[in.r].r`) and by luminance for Gradient
    /// Map (`out = lut[Lum(c)]`) — the same 1 KB serving two indexing rules, which is what makes
    /// per-channel curves a later parameter change rather than a later kernel.
    var lookupTable: [UInt8] {
        switch self {
        case .levels(let levels):
            return Self.table { levels.transfer($0) }
        case .curves(let curves):
            let interpolant = MonotoneCubic(points: curves.points)
            return Self.table { interpolant.value(at: $0) }
        case .gradientMap(let map):
            return Self.gradientTable(map.stops)
        default:
            return Self.identityTable
        }
    }

    /// A table whose three colour channels all carry `transfer`, sampled at `i / 255`.
    private static func table(_ transfer: (Double) -> Double) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: 1024)
        for i in 0..<256 {
            let value = UInt8((min(max(transfer(Double(i) / 255), 0), 1) * 255).rounded())
            bytes[i * 4] = value
            bytes[i * 4 + 1] = value
            bytes[i * 4 + 2] = value
        }
        return bytes
    }

    /// The gradient's colour at position `t`, on an already-sorted, non-empty stop list.
    ///
    /// **The one definition of what a stop list means.** `gradientTable` samples this at 256 evenly
    /// spaced positions to build the bytes both backends read, and `gradientRampStops` samples it
    /// wherever the settings-panel preview needs a stop, so the picture in the panel and the pixels
    /// on the canvas cannot drift apart the way they would if each had its own loop.
    ///
    /// **Between two stops the mix goes through Oklab, not through the RGB channels** — TODO item
    /// (10a), and the owner's complaint stated as code: *"RGB goes muddy through the middle between
    /// two saturated hues."* Lerping the three channels puts the middle of the ramp well below the
    /// lightness either end suggests, because the channel values are gamma-encoded. MEASURED on the
    /// 256 entries: orange-to-blue moves up to 60/255, green-to-magenta 70/255, red-to-cyan 79/255,
    /// and in every case the move is the middle of the ramp getting *lighter* — see
    /// `docs/oklab-ramps/`.
    ///
    /// **What it costs, stated because it is not free.** The default stop list is black to white, and
    /// a black-to-white gradient map used to be exactly "the pixel's own `Lum`, restated as a
    /// colour": entry 113 was (113, 113, 113). Through Oklab it is (83, 83, 83), because the entry
    /// whose *perceptual lightness* is 0.443 is darker than the byte 113. So a gradient map used to
    /// convert to greyscale now darkens the midtones by up to 31/255.
    ///
    /// **RULED BY THE OWNER 2026-08-30, shown `docs/oklab-ramps/02-the-cost.png`: apply it everywhere,
    /// greys included.** Offered the alternative — mix achromatic stop pairs the old way so a
    /// black-to-white gradient map stays an exact brightness conversion, one extra branch here — they
    /// took the uniform rule. **So the darkening is intended, not an oversight**; do not "fix" it, and
    /// do not add the special case back without asking. `EffectParityLogicTests`'
    /// `testGradientMapIndexesByTheSameLuminanceTheBlendModesUse` pins entry 113 at 83 and records the
    /// old value in its doc.
    private static func gradientColour(_ sorted: [GradientStop], at t: Double) -> CodableColor {
        guard let first = sorted.first else { return CodableColor(red: 0, green: 0, blue: 0, alpha: 1) }
        guard let upper = sorted.firstIndex(where: { $0.position >= t }) else {
            return sorted[sorted.count - 1].color
        }
        guard upper > 0 else { return first.color }

        let low = sorted[upper - 1].color, high = sorted[upper].color
        let span = sorted[upper].position - sorted[upper - 1].position
        let f = span > 0 ? (t - sorted[upper - 1].position) / span : 0
        let mixed = ColorMath.mixOklab((r: low.red, g: low.green, b: low.blue),
                                       (r: high.red, g: high.green, b: high.blue), f)
        return CodableColor(red: mixed.r, green: mixed.g, blue: mixed.b, alpha: 1)
    }

    /// The gradient sampled at 256 evenly spaced positions.
    ///
    /// An empty or single-stop gradient is a flat colour rather than an error, and an unsorted stop
    /// list is sorted here — both because a manifest is not a place to require an invariant that the
    /// UI could break and the document then fail to open (§6.6's "show the artwork" direction).
    ///
    /// **What the Oklab mix costs here, MEASURED** (`swiftc -O` on the host Mac, 20,000 builds):
    /// **34 µs** to build the whole table against 0.3 µs for the channel lerp it replaced. This runs
    /// once per effect encode, not per pixel, so at 24 fps with a gradient map on screen it is 0.8 ms
    /// of every second — no memo, and the reason (10a) is outside the performance conversation that
    /// (10b) is inside.
    private static func gradientTable(_ stops: [GradientStop]) -> [UInt8] {
        let sorted = stops.sorted { $0.position < $1.position }
        guard !sorted.isEmpty else { return identityTable }
        var bytes = [UInt8](repeating: 255, count: 1024)
        for i in 0..<256 {
            let colour = gradientColour(sorted, at: Double(i) / 255)
            bytes[i * 4] = UInt8((min(max(colour.red, 0), 1) * 255).rounded())
            bytes[i * 4 + 1] = UInt8((min(max(colour.green, 0), 1) * 255).rounded())
            bytes[i * 4 + 2] = UInt8((min(max(colour.blue, 0), 1) * 255).rounded())
        }
        return bytes
    }

    /// How many evenly spaced samples `gradientRampStops` lays down across the whole ramp.
    ///
    /// MEASURED over seven stop pairs, worst case, against the ramp `gradientColour` actually
    /// computes: 65 samples leave a UI gradient **7/255** away from the truth if it interpolates in
    /// sRGB components and 1/255 if it interpolates in linear light. Handing the two raw stops
    /// straight to `LinearGradient`, which is what the preview did before the ramp curved, is
    /// **85/255** away — a preview showing a muddy middle the canvas no longer has.
    static let gradientPreviewSampleCount = 65

    /// The stop list a straight-line UI gradient needs in order to draw the ramp these stops
    /// actually resolve to.
    ///
    /// A `LinearGradient` interpolates in a straight line between whatever stops it is given, so once
    /// the ramp between two stops stopped being a straight line the preview had to stop being two
    /// stops. This resamples: every position the artist placed a stop at (so the corners stay sharp
    /// exactly where the ramp bends) plus `sampleCount` evenly spaced positions across 0...1 (so each
    /// curved span is broken into pieces short enough for the straight lines to hide inside).
    ///
    /// Returns a single flat pair for the two degenerate lists, matching what `gradientTable`
    /// resolves them to — see `GradientStopsEditor.previewStops`, which used to own that rule.
    static func gradientRampStops(_ stops: [GradientStop],
                                  sampleCount: Int = gradientPreviewSampleCount) -> [GradientStop] {
        let sorted = stops.sorted { $0.position < $1.position }
        guard let first = sorted.first else {
            let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
            return [GradientStop(position: 0, color: black), GradientStop(position: 1, color: black)]
        }
        guard sorted.count > 1 else {
            return [GradientStop(position: 0, color: first.color),
                    GradientStop(position: 1, color: first.color)]
        }

        let n = max(sampleCount, 2)
        let grid = (0..<n).map { Double($0) / Double(n - 1) }
        let corners = sorted.map(\.position).filter { $0 > 0 && $0 < 1 }

        // The corners can land on the grid, and a duplicated location is a zero-width segment
        // SwiftUI has no use for.
        var positions: [Double] = []
        for p in (grid + corners).sorted() where positions.last.map({ p - $0 > 1e-9 }) ?? true {
            positions.append(p)
        }
        return positions.map { GradientStop(position: $0, color: gradientColour(sorted, at: $0)) }
    }

    /// `lut[i] == i` on every channel, so an effect that does not use the table cannot be changed by
    /// whatever happened to be bound.
    static let identityTable: [UInt8] = table { $0 }
}

extension Effect.Levels {

    /// The transfer function, on one channel. Guards rather than clamps: an inverted or collapsed
    /// input range and a non-positive gamma are all reachable from a UI that lets two sliders cross,
    /// and none of them should produce a NaN in a texture.
    func transfer(_ c: Double) -> Double {
        let span = inputWhite - inputBlack
        let normalized = span != 0 ? (c - inputBlack) / span : (c >= inputWhite ? 1 : 0)
        let clamped = min(max(normalized, 0), 1)
        let curved = gamma > 0 ? pow(clamped, 1 / gamma) : clamped
        return outputBlack + curved * (outputWhite - outputBlack)
    }
}

// MARK: - Monotone cubic interpolation

/// Fritsch–Carlson monotone cubic Hermite interpolation — see `Effect.Curves` for why a tone curve
/// needs the shape-preserving variant rather than a natural spline.
///
/// Not fileprivate: `EffectParityLogicTests` asserts monotonicity directly, which is the property the
/// whole choice of interpolant is about and is not observable through a 256-entry table alone.
struct MonotoneCubic {

    private let xs: [Double]
    private let ys: [Double]
    private let slopes: [Derivative]

    /// A derivative may exceed Double even when its knots and every Hermite value are finite.
    /// Keep that number on the existing slope seam, without rounding it to infinity or capping it.
    /// Ordinary arithmetic retains its original Double operation order and representation.
    private struct Derivative {
        private let coefficient: Double
        private let power: Int

        init(_ value: Double) { coefficient = value; power = 0 }

        private init(coefficient: Double, power: Int) {
            let value = Self.shift(coefficient, by: power)
            if value.isNormal || coefficient == 0 {
                self.coefficient = value
                self.power = 0
            } else {
                self.coefficient = Self.significand(coefficient)
                self.power = coefficient.exponent + power
            }
        }

        private static func significand(_ value: Double) -> Double {
            value.sign == .minus ? -abs(value.significand) : abs(value.significand)
        }

        private static func shift(_ value: Double, by power: Int) -> Double {
            guard value != 0 else { return value }
            return Double(sign: value.sign, exponent: value.exponent + power,
                          significand: abs(value.significand))
        }

        var isZero: Bool { coefficient == 0 }
        var isPositive: Bool { coefficient > 0 }
        var isNegative: Bool { coefficient < 0 }
        private var exponent: Int { coefficient.exponent + power }
        private var value: Double { Self.shift(coefficient, by: power) }
        private var magnitude: Derivative { Derivative(coefficient: abs(coefficient), power: power) }

        func divided(by other: Derivative) -> Derivative {
            guard !isZero else { return self }
            let quotient = coefficient / other.coefficient
            if power == 0, other.power == 0, quotient.isNormal {
                return Derivative(quotient)
            }
            return Derivative(coefficient: Self.significand(coefficient) / Self.significand(other.coefficient),
                              power: exponent - other.exponent)
        }

        func multiplied(by other: Derivative) -> Derivative {
            guard !isZero, !other.isZero else { return Derivative(0) }
            let product = coefficient * other.coefficient
            if power == 0, other.power == 0, product.isNormal { return Derivative(product) }
            return Derivative(coefficient: Self.significand(coefficient) * Self.significand(other.coefficient),
                              power: exponent + other.exponent)
        }

        static func mean(_ left: Derivative, _ right: Derivative) -> Derivative {
            let sum = left.coefficient + right.coefficient
            if left.power == 0, right.power == 0, (sum / 2).isNormal { return Derivative(sum / 2) }
            let common = max(left.exponent, right.exponent)
            let a = shift(left.coefficient, by: left.power - common)
            let b = shift(right.coefficient, by: right.power - common)
            return Derivative(coefficient: (a + b) / 2, power: common)
        }

        private func exceedsMagnitude(of other: Derivative) -> Bool {
            guard !isZero else { return false }
            guard !other.isZero else { return true }
            return exponent == other.exponent
                ? abs(coefficient.significand) > abs(other.coefficient.significand)
                : exponent > other.exponent
        }

        static func limited(_ left: Derivative, _ right: Derivative,
                            by secant: Derivative) -> (Derivative, Derivative) {
            // Preserve the exact established arithmetic whenever its intermediate values fit.
            if left.power == 0, right.power == 0, secant.power == 0 {
                let a = left.coefficient / secant.coefficient, b = right.coefficient / secant.coefficient
                let magnitude = a * a + b * b
                if magnitude.isFinite {
                    guard magnitude > 9 else { return (left, right) }
                    let tau = 3 / magnitude.squareRoot()
                    let u = tau * a, v = tau * b
                    let first = u * secant.coefficient, last = v * secant.coefficient
                    if first.isFinite, last.isFinite,
                       (first != 0 || left.isZero), (last != 0 || right.isZero) {
                        return (Derivative(first), Derivative(last))
                    }
                }
            }
            let largest = left.exceedsMagnitude(of: right) ? left.magnitude : right.magnitude
            // If both slopes are no larger than the secant, their norm cannot reach radius3.
            guard largest.exceedsMagnitude(of: secant) else { return (left, right) }
            let u = left.magnitude.divided(by: largest).value
            let v = right.magnitude.divided(by: largest).value
            let length = hypot(u, v) // u,v<=1; neither squaring nor this norm can overflow.
            let relative = secant.magnitude.divided(by: largest)
            guard length > 3 * relative.value else { return (left, right) }
            // A scaled factor also preserves a tiny component whose ratio to the largest would
            // underflow before multiplication. It is positive, preserving descending slopes too.
            let factor = relative.multiplied(by: Derivative(3 / length))
            return (left.multiplied(by: factor), right.multiplied(by: factor))
        }

        func hermiteTerm(basis: Double, width: Double) -> Double {
            guard basis != 0, !isZero else { return 0 }
            let front = basis * width, result = front * coefficient
            if power == 0, front != 0, result.isFinite, result != 0 { return result }
            return multiplied(by: Derivative(width)).multiplied(by: Derivative(basis)).value
        }
    }

    init(points: [CurvePoint]) {
        // Duplicate x values would divide by zero in the secant; the later one wins, which is what
        // dragging one control point onto another looks like in every curve UI.
        var sorted = points.sorted { $0.x < $1.x }
        sorted = sorted.enumerated().filter { $0.offset == sorted.count - 1 || sorted[$0.offset + 1].x != $0.element.x }
            .map(\.element)
        xs = sorted.map(\.x)
        ys = sorted.map(\.y)

        guard xs.count > 1 else {
            slopes = xs.isEmpty ? [] : [Derivative(0)]
            return
        }
        var secants: [Derivative] = []
        for k in 0..<(xs.count - 1) {
            secants.append(Derivative(ys[k + 1] - ys[k]).divided(by: Derivative(xs[k + 1] - xs[k])))
        }

        var m = [Derivative](repeating: Derivative(0), count: xs.count)
        m[0] = secants[0]
        m[xs.count - 1] = secants[secants.count - 1]
        for k in 1..<(xs.count - 1) {
            let before = secants[k - 1], after = secants[k]
            // A peak or trough has no tangent through it: retaining either neighbour's direction
            // would turn the next span back past the artist's knot before following that span.
            m[k] = (before.isPositive && after.isPositive) || (before.isNegative && after.isNegative)
                ? Derivative.mean(before, after) : Derivative(0)
        }

        // The Fritsch–Carlson limiter: a tangent longer than three times the secant is what produces
        // the overshoot, so the pair is scaled back onto the circle of radius 3.
        for k in 0..<secants.count {
            if secants[k].isZero {
                m[k] = Derivative(0)
                m[k + 1] = Derivative(0)
                continue
            }
            let limited = Derivative.limited(m[k], m[k + 1], by: secants[k])
            m[k] = limited.0
            m[k + 1] = limited.1
        }
        slopes = m
    }

    /// The curve at `x`, holding flat outside the control points' span.
    func value(at x: Double) -> Double {
        guard let firstX = xs.first, let lastX = xs.last else { return x }
        if x <= firstX { return ys[0] }
        if x >= lastX { return ys[ys.count - 1] }

        var k = 0
        while k < xs.count - 2 && xs[k + 1] < x { k += 1 }
        let h = xs[k + 1] - xs[k]
        let t = (x - xs[k]) / h
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * ys[k]
            + slopes[k].hermiteTerm(basis: t3 - 2 * t2 + t, width: h)
            + (-2 * t3 + 3 * t2) * ys[k + 1]
            + slopes[k + 1].hermiteTerm(basis: t3 - t2, width: h)
    }
}

// MARK: - Persistence
//
// §4.4's effects are not persisted by anything yet — the two wrappers are what own a stored effect,
// and neither exists. The format is settled here anyway, because the wrappers are what a later phase
// adds and a format decided under that deadline is the one that gets a migration written for it.
//
// **The recipe is `FolderManifest.alphaMask`'s, unchanged**: an owner declares `var effect: Effect?`,
// decodes it with `decodeIfPresent` (nil means "no effect", which is also what every project saved
// before effects existed says), and encodes it only when it is there — so a document with no effect in
// it is byte-for-byte the manifest it was. Nothing needs a migration and nothing reads an *absence* as
// a signal, which is the one thing `FolderManifest.opacity` does differently and the reason it has to
// keep being written unconditionally.

extension Effect: Codable {

    /// `{"kind": …, "params": {…}}`, hand-written for `MaskSource`'s reason: a synthesized payload case
    /// encodes as `{"levels":{"_0":{…}}}`, whose inner key is a compiler implementation detail rather
    /// than a format anyone would choose to migrate later.
    private enum CodingKeys: String, CodingKey { case kind, params }

    private enum Kind: String, Codable {
        case levels, curves, brightnessContrast, hsvShift, gradientMap, chromaticAberration,
             posterize, noise, blur, bloom, sobel, sharpen, outline, recolor, crtScreen,
             duplicateOffset, glare, colorWheels, lensBlur, guide
    }

    private var kind: Kind {
        switch self {
        case .levels:              return .levels
        case .curves:              return .curves
        case .brightnessContrast:  return .brightnessContrast
        case .hsvShift:            return .hsvShift
        case .gradientMap:         return .gradientMap
        case .chromaticAberration: return .chromaticAberration
        case .posterize:           return .posterize
        case .noise:               return .noise
        case .blur:                return .blur
        case .bloom:               return .bloom
        case .sobel:               return .sobel
        case .sharpen:             return .sharpen
        case .outline:             return .outline
        case .recolor:             return .recolor
        case .crtScreen:           return .crtScreen
        case .duplicateOffset:     return .duplicateOffset
        case .glare:               return .glare
        case .colorWheels:         return .colorWheels
        case .lensBlur:            return .lensBlur
        case .guide:               return .guide
        }
    }

    /// `params` is itself `decodeIfPresent`, so an effect written as `{"kind":"levels"}` — which is
    /// what an all-defaults effect could reasonably be encoded as by a later version — decodes into
    /// the defaults rather than failing. Each parameter struct then applies the same rule field by
    /// field, so a knob added in a future phase is absent, not fatal, in every document written before
    /// it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func params<T: Decodable>(_ type: T.Type, _ fallback: T) throws -> T {
            try container.decodeIfPresent(type, forKey: .params) ?? fallback
        }
        switch try container.decode(Kind.self, forKey: .kind) {
        case .levels:              self = .levels(try params(Levels.self, Levels()))
        case .curves:              self = .curves(try params(Curves.self, Curves()))
        case .brightnessContrast:  self = .brightnessContrast(try params(BrightnessContrast.self, BrightnessContrast()))
        case .hsvShift:            self = .hsvShift(try params(HSVShift.self, HSVShift()))
        case .gradientMap:         self = .gradientMap(try params(GradientMap.self, GradientMap()))
        case .chromaticAberration: self = .chromaticAberration(try params(ChromaticAberration.self, ChromaticAberration()))
        case .posterize:           self = .posterize(try params(Posterize.self, Posterize()))
        case .noise:               self = .noise(try params(Noise.self, Noise()))
        case .blur:                self = .blur(try params(Blur.self, Blur()))
        case .bloom:               self = .bloom(try params(Bloom.self, Bloom()))
        case .sobel:               self = .sobel(try params(Sobel.self, Sobel()))
        case .sharpen:             self = .sharpen(try params(Sharpen.self, Sharpen()))
        case .outline:             self = .outline(try params(Outline.self, Outline()))
        case .recolor:             self = .recolor(try params(Recolor.self, Recolor()))
        case .crtScreen:           self = .crtScreen(try params(CRTScreen.self, CRTScreen()))
        case .duplicateOffset:     self = .duplicateOffset(try params(DuplicateOffset.self, DuplicateOffset()))
        case .glare:               self = .glare(try params(Glare.self, Glare()))
        case .colorWheels:         self = .colorWheels(try params(ColorWheels.self, ColorWheels()))
        case .lensBlur:            self = .lensBlur(try params(LensBlur.self, LensBlur()))
        case .guide:               self = .guide(try params(Guide.self, Guide()))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        switch self {
        case .levels(let p):              try container.encode(p, forKey: .params)
        case .curves(let p):              try container.encode(p, forKey: .params)
        case .brightnessContrast(let p):  try container.encode(p, forKey: .params)
        case .hsvShift(let p):            try container.encode(p, forKey: .params)
        case .gradientMap(let p):         try container.encode(p, forKey: .params)
        case .chromaticAberration(let p): try container.encode(p, forKey: .params)
        case .posterize(let p):           try container.encode(p, forKey: .params)
        case .noise(let p):               try container.encode(p, forKey: .params)
        case .blur(let p):                try container.encode(p, forKey: .params)
        case .bloom(let p):               try container.encode(p, forKey: .params)
        case .sobel(let p):               try container.encode(p, forKey: .params)
        case .sharpen(let p):             try container.encode(p, forKey: .params)
        case .outline(let p):             try container.encode(p, forKey: .params)
        case .recolor(let p):             try container.encode(p, forKey: .params)
        case .crtScreen(let p):           try container.encode(p, forKey: .params)
        case .duplicateOffset(let p):     try container.encode(p, forKey: .params)
        case .glare(let p):               try container.encode(p, forKey: .params)
        case .colorWheels(let p):         try container.encode(p, forKey: .params)
        case .lensBlur(let p):            try container.encode(p, forKey: .params)
        case .guide(let p):               try container.encode(p, forKey: .params)
        }
    }
}

// Every parameter struct below decodes each field with `decodeIfPresent` and encodes synthesized —
// the asymmetry is the point. A synthesized *decoder* demands every key, so a property's default is
// not a fallback for a missing one (`LayerManifest`'s comment says the same); a synthesized *encoder*
// writes them all, which is what a reader of the file wants and costs a few dozen bytes per effect.

extension Effect.Levels: Codable {
    private enum CodingKeys: String, CodingKey { case inputBlack, inputWhite, gamma, outputBlack, outputWhite }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputBlack = try c.decodeIfPresent(Double.self, forKey: .inputBlack) ?? 0
        inputWhite = try c.decodeIfPresent(Double.self, forKey: .inputWhite) ?? 1
        gamma = try c.decodeIfPresent(Double.self, forKey: .gamma) ?? 1
        outputBlack = try c.decodeIfPresent(Double.self, forKey: .outputBlack) ?? 0
        outputWhite = try c.decodeIfPresent(Double.self, forKey: .outputWhite) ?? 1
    }
}

extension Effect.Curves: Codable {
    private enum CodingKeys: String, CodingKey { case points }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decodeIfPresent([CurvePoint].self, forKey: .points)
            ?? [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    }
}

extension Effect.BrightnessContrast: Codable {
    private enum CodingKeys: String, CodingKey { case brightness, contrast }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 1
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
    }
}

extension Effect.HSVShift: Codable {
    private enum CodingKeys: String, CodingKey { case hueDegrees, saturation, value, colorize, colorModel }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // TODO 19. Absent means "saved before HSL existed" — HSV, the only model there was. An
        // unknown value throws (the enum's own decode) rather than reading as HSV.
        colorModel = try c.decodeIfPresent(ColorModel.self, forKey: .colorModel) ?? .hsv
        hueDegrees = try c.decodeIfPresent(Double.self, forKey: .hueDegrees) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        value = try c.decodeIfPresent(Double.self, forKey: .value) ?? 1
        // TODO (60). Absent means "saved before this field existed" — decodes to false, the shift
        // this effect always was, so a document from before Hue Colorize shipped renders unchanged.
        colorize = try c.decodeIfPresent(Bool.self, forKey: .colorize) ?? false
    }
}

extension Effect.GradientMap: Codable {
    private enum CodingKeys: String, CodingKey { case stops, mix }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stops = try c.decodeIfPresent([GradientStop].self, forKey: .stops) ?? Effect.GradientMap().stops
        mix = try c.decodeIfPresent(Double.self, forKey: .mix) ?? 1
    }
}

extension Effect.ChromaticAberration: Codable {
    private enum CodingKeys: String, CodingKey { case offsetX, offsetY }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        offsetX = try c.decodeIfPresent(Double.self, forKey: .offsetX) ?? 0
        offsetY = try c.decodeIfPresent(Double.self, forKey: .offsetY) ?? 0
    }
}

extension Effect.Posterize: Codable {
    private enum CodingKeys: String, CodingKey { case levels, screen, screenStrength }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        levels = try c.decodeIfPresent(Int.self, forKey: .levels) ?? 4
        screen = try c.decodeIfPresent(Effect.Screen.self, forKey: .screen) ?? .none
        screenStrength = try c.decodeIfPresent(Double.self, forKey: .screenStrength) ?? 0
    }
}

extension Effect.Noise: Codable {
    private enum CodingKeys: String, CodingKey { case amount, isMonochrome, seed }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? 0
        isMonochrome = try c.decodeIfPresent(Bool.self, forKey: .isMonochrome) ?? true
        seed = try c.decodeIfPresent(UInt32.self, forKey: .seed) ?? 1
    }
}

extension Effect.Blur: Codable {
    private enum CodingKeys: String, CodingKey { case radius, angleDegrees, isDirectional }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0
        angleDegrees = try c.decodeIfPresent(Double.self, forKey: .angleDegrees) ?? 0
        isDirectional = try c.decodeIfPresent(Bool.self, forKey: .isDirectional) ?? false
    }
}

extension Effect.Bloom: Codable {
    private enum CodingKeys: String, CodingKey { case threshold, radius, intensity, input, color }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? 0.75
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 8
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 1
        // Absent means "saved before this field existed" — decodes to `.ink`, today's shipped look,
        // not the struct's own default literal repeated by coincidence (see `Sobel` below, where the
        // decode default and the ruled default are the same value for a different reason).
        input = try c.decodeIfPresent(Effect.Input.self, forKey: .input) ?? .ink
        // TODO (60). Absent means "saved before this field existed" — decodes to opaque white, the
        // identity, so a document from before this knob shipped renders the same picture it always did.
        color = try c.decodeIfPresent(CodableColor.self, forKey: .color)
            ?? CodableColor(red: 1, green: 1, blue: 1, alpha: 1)
    }
}

/// **Sobel had no keys at all until TODO (60), and the one it gains now is `gain` — never `input`.**
/// `Effect.Sobel.input` lived here for a few hours on 2026-08-27 and the owner deleted it the same
/// day; documents saved in that window hold `{"kind":"sobel","params":{"input":"ink"}}`. A keyed
/// container reads only the keys its `CodingKeys` names, and this one still does not name `input` —
/// so that stale key stays ignored exactly as it was when the struct was empty, and a document written
/// with this new `gain` key decodes it the ordinary way. `testASobelSavedWithTheDeletedInputKeyStillDecodes`
/// demonstrates the ignore in this file's own two-step decode path rather than trusting the language
/// rule, and `testASobelSavedBeforeTheGainControlExistedKeepsItsShippedLook` is `gain`'s half of the
/// same guarantee: absent means "saved before this knob existed" and decodes to 1, the identity, so
/// the picture such a document rendered does not change.
extension Effect.Sobel: Codable {
    private enum CodingKeys: String, CodingKey { case gain }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gain = try c.decodeIfPresent(Double.self, forKey: .gain) ?? 1
    }
}

extension Effect.Sharpen: Codable {
    private enum CodingKeys: String, CodingKey { case radius, amount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? 0
    }
}

extension Effect.Outline: Codable {
    private enum CodingKeys: String, CodingKey { case width, color, threshold }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 1
        color = try c.decodeIfPresent(CodableColor.self, forKey: .color)
            ?? CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? 0.5
    }
}

extension Effect.Recolor: Codable {
    private enum CodingKeys: String, CodingKey { case entries, preserveShading }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entries = try c.decodeIfPresent([RecolorEntry].self, forKey: .entries) ?? []
        preserveShading = try c.decodeIfPresent(Bool.self, forKey: .preserveShading) ?? true
    }
}

/// Every field defaulted, `Sharpen`'s recipe: a document written before a knob existed has the
/// knob's identity, and one written before the effect existed never names it at all. Encodes
/// synthesized. **The preset is not here**, because it is not stored — `CRTScreen`'s doc.
extension Effect.CRTScreen: Codable {
    private enum CodingKeys: String, CodingKey {
        case scanlines, scanlinePeriod, apertureMask, curvature, vignette, aberration
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scanlines = try c.decodeIfPresent(Double.self, forKey: .scanlines) ?? 0
        scanlinePeriod = try c.decodeIfPresent(Double.self, forKey: .scanlinePeriod)
            ?? Self.defaultScanlinePeriod
        apertureMask = try c.decodeIfPresent(Double.self, forKey: .apertureMask) ?? 0
        curvature = try c.decodeIfPresent(Double.self, forKey: .curvature) ?? 0
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? 0
        aberration = try c.decodeIfPresent(Double.self, forKey: .aberration) ?? 0
    }
}

/// Every field defaulted, `CRTScreen`'s recipe: a document written before a knob existed has the
/// knob's identity, and one written before the effect existed never names it at all. The region and
/// the blend mode decode by their raw names, so a mode this build does not know reads as the default
/// rather than as corrupt. Encodes synthesized.
extension Effect.DuplicateOffset: Codable {
    private enum CodingKeys: String, CodingKey {
        case offsetX, offsetY, scaleX, scaleY, rotationDegrees, region, blendMode, opacity, color
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        offsetX = try c.decodeIfPresent(Double.self, forKey: .offsetX) ?? 0
        offsetY = try c.decodeIfPresent(Double.self, forKey: .offsetY) ?? 0
        scaleX = try c.decodeIfPresent(Double.self, forKey: .scaleX) ?? 1
        scaleY = try c.decodeIfPresent(Double.self, forKey: .scaleY) ?? 1
        rotationDegrees = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0
        region = try c.decodeIfPresent(Region.self, forKey: .region) ?? .rim
        blendMode = try c.decodeIfPresent(BlendMode.self, forKey: .blendMode) ?? .normal
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        color = try c.decodeIfPresent(CodableColor.self, forKey: .color)
            ?? CodableColor(red: 1, green: 1, blue: 1, alpha: 1)
    }
}

/// Every field defaulted, `CRTScreen`'s recipe: a document written before a knob existed has the
/// knob's identity, and one written before the effect existed never names it at all. `type` decodes
/// by its raw name, so a type this build does not know (a future Ghosts) reads as Streaks rather than
/// as corrupt. Encodes synthesized.
extension Effect.Glare: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, threshold, intensity, streaks, angleOffset, fade, length, rotate45, size
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(GlareType.self, forKey: .type) ?? .streaks
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? 0.75
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 1
        streaks = try c.decodeIfPresent(Int.self, forKey: .streaks) ?? 4
        angleOffset = try c.decodeIfPresent(Double.self, forKey: .angleOffset) ?? 0
        fade = try c.decodeIfPresent(Double.self, forKey: .fade) ?? 0.85
        length = try c.decodeIfPresent(Double.self, forKey: .length) ?? 32
        rotate45 = try c.decodeIfPresent(Bool.self, forKey: .rotate45) ?? false
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? 6
    }
}

/// Every wheel defaulted, and every field of every wheel — `CRTScreen`'s recipe twice over: a
/// document written before a wheel existed has that wheel at rest, one written before a field
/// existed has the field's identity, and one written before the effect existed never names it at
/// all. Encodes synthesized, as a nested `{"shadows":{"hue":…},…}`, which is the shape a reader of
/// the file wants.
extension Effect.ColorWheels: Codable {
    private enum CodingKeys: String, CodingKey { case shadows, midtones, highlights, global }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shadows = try c.decodeIfPresent(Wheel.self, forKey: .shadows) ?? Wheel()
        midtones = try c.decodeIfPresent(Wheel.self, forKey: .midtones) ?? Wheel()
        highlights = try c.decodeIfPresent(Wheel.self, forKey: .highlights) ?? Wheel()
        global = try c.decodeIfPresent(Wheel.self, forKey: .global) ?? Wheel()
    }
}

extension Effect.ColorWheels.Wheel: Codable {
    private enum CodingKeys: String, CodingKey { case hue, saturation, luminance, strength }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hue = try c.decodeIfPresent(Double.self, forKey: .hue) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        luminance = try c.decodeIfPresent(Double.self, forKey: .luminance) ?? 0
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 1
    }
}

extension Effect.LensBlur: Codable {
    private enum CodingKeys: String, CodingKey { case radius, blades, threshold, boost, input }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0
        blades = try c.decodeIfPresent(Int.self, forKey: .blades) ?? 0
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? 0.75
        boost = try c.decodeIfPresent(Double.self, forKey: .boost) ?? 2
        input = try c.decodeIfPresent(Effect.Input.self, forKey: .input) ?? .ink
    }
}

extension Effect.Guide: Codable {
    private enum CodingKeys: String, CodingKey {
        case mode, spacing, subdivisions, angleDegrees, lineWidth, color, opacity,
             density, horizon, vanishingPoint1X, vanishingPoint1Y, vanishingPoint2X, vanishingPoint2Y, twoPoint
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Effect.Guide()
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? defaults.mode
        spacing = try c.decodeIfPresent(Double.self, forKey: .spacing) ?? defaults.spacing
        subdivisions = try c.decodeIfPresent(Int.self, forKey: .subdivisions) ?? defaults.subdivisions
        angleDegrees = try c.decodeIfPresent(Double.self, forKey: .angleDegrees) ?? defaults.angleDegrees
        lineWidth = try c.decodeIfPresent(Double.self, forKey: .lineWidth) ?? defaults.lineWidth
        color = try c.decodeIfPresent(CodableColor.self, forKey: .color) ?? defaults.color
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? defaults.opacity
        density = try c.decodeIfPresent(Int.self, forKey: .density) ?? defaults.density
        horizon = try c.decodeIfPresent(Double.self, forKey: .horizon) ?? defaults.horizon
        vanishingPoint1X = try c.decodeIfPresent(Double.self, forKey: .vanishingPoint1X) ?? defaults.vanishingPoint1X
        vanishingPoint1Y = try c.decodeIfPresent(Double.self, forKey: .vanishingPoint1Y) ?? defaults.vanishingPoint1Y
        vanishingPoint2X = try c.decodeIfPresent(Double.self, forKey: .vanishingPoint2X) ?? defaults.vanishingPoint2X
        vanishingPoint2Y = try c.decodeIfPresent(Double.self, forKey: .vanishingPoint2Y) ?? defaults.vanishingPoint2Y
        twoPoint = try c.decodeIfPresent(Bool.self, forKey: .twoPoint) ?? defaults.twoPoint
    }
}

/// **The two colours are required and the two radii are not**, and the split is `CurvePoint`'s
/// argument applied per field: an entry without a colour at either end is corrupt rather than old,
/// while a tolerance or softness added later is a knob a document written before it simply has the
/// default of. Encodes synthesized, like every payload above.
extension RecolorEntry: Codable {
    private enum CodingKeys: String, CodingKey { case from, to, tolerance, softness }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = try c.decode(CodableColor.self, forKey: .from)
        to = try c.decode(CodableColor.self, forKey: .to)
        tolerance = try c.decodeIfPresent(Double.self, forKey: .tolerance) ?? Self.defaultTolerance
        softness = try c.decodeIfPresent(Double.self, forKey: .softness) ?? Self.defaultSoftness
    }
}

// MARK: - The parameter table
//
// **KEYFRAMES.md §8 stage 1.** Until this table existed nothing in the app could *name* an effect
// parameter. Every knob lived as a literal inside `EffectSettingsBar.rows`' one `switch effect` —
// 25 `slider(...)` call sites, each hard-coding its own range, its own format and its own
// write-back — so "Bloom's intensity" was something an artist could drag and not something any
// other code could refer to. A keyframe track has to store *which* parameter it drives and a graph
// editor has to draw an axis for it, so both need an address. This is that address space, and
// `EffectSettingsBar.rows` now reads it rather than repeating it, so the two cannot drift.
//
// **The address is (effect case, field), and it is deliberately not `EffectParams`.** That struct
// looks like the flat parameter space this wants and cannot be it, for three separate reasons:
//
// * it is *derived* — a computed property with no setter, so there is nothing to write back through;
// * it is *lossy* — `case .levels, .curves: break`, so Levels' five sliders and the whole Curves
//   editor contribute nothing to it at all (they resolve into `lookupTable` instead) and Gradient
//   Map contributes only `mix`;
// * it is *aliased* — `offsetX`/`offsetY` are a per-channel displacement for Chromatic Aberration
//   and a per-tap step vector for a blur pass, and `amount` carries Noise's amount, Sharpen's
//   amount, Outline's *width* and Sobel's fixed `1/√20`. Four quantities, one name.
//
// Addressing through it would key the wrong thing, key nothing at all, or key two parameters at
// once depending on which effect happened to be under the playhead.

/// **How a keyframe curve carries one parameter between two keys.**
enum EffectParameterAnimation: String, Equatable {
    /// Tweened. Every value between the two keys is a value the model renders.
    case continuous
    /// **Held until the next key**, because there is no meaningful midpoint. Half a Bayer screen is
    /// not a screen and half of `true` is not a boolean.
    ///
    /// Two of the six are stepped for a stronger reason than "it is not a number": they change the
    /// *render shape* rather than a value. `Blur.isDirectional` rewrites `passes` from two entries
    /// to one, and `Bloom.input` decides whether the compositor performs an entire sub-walk into two
    /// borrowed textures (EFFECT_BACKDROP.md §3 option A). Neither is a quantity that could be
    /// blended even in principle.
    case stepped
    /// A variable-length list, tweened **element by element when the two keys have the same count
    /// and held when they do not** — the owner's ruling on KEYFRAMES.md §9 question 4. `Curves.points`
    /// and `GradientMap.stops` are the only two, and both are ordered lists whose *n*-th element has
    /// an obvious counterpart in another list of the same length and none at all otherwise.
    case componentwise
    /// Cannot be keyed at any step. **`recolor.entries` is the one answer today** — TODO (60)'s
    /// ruling that the from/to colours are not keyframeable in this version: a variable-length list
    /// of colours is a variable number of channels, which `TargetChannel`'s table does not describe
    /// and is not to be bent to. It is here rather than `.componentwise` so that a channel set is a
    /// decision someone makes later and not something the list inherits from the gradient stops by
    /// default.
    case notAnimatable
}

/// The shape of the value behind a parameter. `EffectParameter.read`/`write` bridge the first five
/// to `Double`; the last three need a channel of their own.
enum EffectParameterValue: String, Equatable {
    case double
    case integer
    case boolean
    /// `Noise.seed`, a `UInt32`.
    case unsignedInteger
    /// A `CaseIterable` enum, bridged to its index in `allCases`.
    case option
    /// `Outline.color`. Tweened per channel — four continuous numbers wearing one name — which is
    /// why it is `.continuous` above rather than `.componentwise`: the count is fixed at four.
    case colour
    case curvePoints
    case gradientStops
    /// `Recolor.entries` — a list of from→to pairs, and the one `.notAnimatable` value.
    case recolorEntries
}

/// Whether every value in `EffectParameter.modelDomain` renders distinctly.
enum EffectParameterQuantisation: String, Equatable {
    /// It does.
    case continuous
    /// The stored field is an `Int` or a `UInt32`, so the steps are the artist's own and the slider
    /// readout already shows them.
    case integral
    /// **The stored field is a `Double` and the render path rounds it anyway** — the trap this case
    /// exists to record. `Effect.tapCount` is `min(Int(radius.rounded()), maxBlurTaps)`, so radius
    /// 8.0 and radius 8.4 produce byte-identical output and a smoothly keyframed blur ramp renders
    /// as integer steps. It applies to all three radii that reach `tapCount` — `Blur.radius`,
    /// `Bloom.radius` and `Sharpen.radius` — not only the blur's.
    ///
    /// `Outline` sidesteps it and says so in `Effect.params`: it carries its fractional width in the
    /// `amount` float rather than in the `taps` uint, precisely because a uint would truncate it.
    /// A graph editor should say this about a channel rather than leave the artist to discover it.
    case roundedByTheRenderPath
}

/// **One addressable effect parameter.**
///
/// `EffectSettingsBar` builds its sliders from these, and a keyframe track stores `id`.
struct EffectParameter: Identifiable {

    /// **The persisted address, and the one field here that must never change.**
    ///
    /// `"<case>.<parameter>"`, lower-camel after the dot. A keyframe track stores this string and a
    /// saved document carries it, so it has to **survive a Swift rename**: renaming the enum case,
    /// the payload struct or the stored property must not change it, and if one of those renames
    /// makes this string look wrong, the string is what stays. It is decoupled from the field name
    /// on purpose and already differs from it twice — `hsvShift.hue` addresses `hueDegrees` and
    /// `blur.angle` addresses `angleDegrees` — which is the property working, not a mistake.
    let id: String

    /// The artist-facing label. The settings bar's row label for anything with a row.
    let name: String

    /// The suffix of this control's accessibility identifier in `EffectSettingsBar`, so the bar can
    /// take its `effectSettings.<x>` name from here rather than repeating it. Separate from `id`
    /// because the two answer different questions: `id` is what a saved document stores, this is
    /// what an XCUITest taps, and neither may be changed to make it match the other.
    ///
    /// Non-nil for every parameter that has a control today, which is all 35 of them.
    let controlIdentifier: String?

    let value: EffectParameterValue
    let animation: EffectParameterAnimation
    let quantisation: EffectParameterQuantisation

    /// **What the settings-bar slider offers, or nil where the control is not a slider.**
    /// Non-nil for exactly the 25 parameters `rows` draws a `Slider` for.
    let uiRange: ClosedRange<Double>?

    /// **Every value the model accepts and renders distinctly** — a different fact from `uiRange`,
    /// and wider than it far more often than not. `Effect.maxBlurTaps` is 128 while the radius
    /// slider stops at 64; `Sharpen.amount`'s slider starts at 0 while negative is deliberately
    /// reachable in the model and `amount: -1` is a pinned test identity (it reproduces a plain
    /// blur byte for byte). Most of the grades clamp nothing at all, and their domain is infinite.
    ///
    /// A graph editor should draw its Y axis over `uiRange` and *allow* a key anywhere in here.
    /// For a compound value these bound one component: one colour channel, one curve coordinate,
    /// one gradient stop's position.
    let modelDomain: ClosedRange<Double>

    /// The `String(format:)` the settings bar prints the live readout with, or nil for a
    /// non-slider. Carries the unit — `"%.1f px"`, `"%.0f°"`.
    let format: String?

    /// **The typed address**: a `WritableKeyPath<P, V>` where `P` is this case's payload struct.
    /// `read` and `write` below are built from it by the factories in `Effect.parameters`, so the
    /// two cannot disagree about which field this is.
    let keyPath: AnyKeyPath

    /// This parameter's value on `effect`, as a `Double` — nil if `effect` is a different case, or
    /// if the value is compound (`.colour`, `.curvePoints`, `.gradientStops`) and has no single
    /// number. An option reads as its index in `allCases`, a boolean as 0 or 1.
    let read: (Effect) -> Double?

    /// `effect` with this parameter set. Returns `effect` unchanged if it is a different case or
    /// the value is compound. Rounds and clamps the way the control does: an `Int` field takes
    /// `Int(v.rounded())`, an option index is clamped into `allCases`.
    let write: (Effect, Double) -> Effect
}

extension EffectParameter {
    /// The model clamps nothing, so the domain is every finite number. Used by the grades, whose
    /// transfer functions guard against degenerate values rather than restricting their inputs.
    static let unbounded: ClosedRange<Double> = (-.infinity)...(.infinity)
}

/// The pair that turns a key path *into a payload struct* into a read/write on a whole `Effect`.
///
/// An enum with associated values has no writable key paths of its own, which is the reason this
/// exists: `\Effect.Blur.radius` is a perfectly good `WritableKeyPath<Effect.Blur, Double>` and
/// there is no `\Effect.blur.radius`. One lens per case, built once inside that case's branch of
/// `Effect.parameters`, closes the gap for every parameter in it.
private struct EffectCaseLens<P> {
    let extract: (Effect) -> P?
    let embed: (P) -> Effect

    func parameter(_ id: String, _ name: String, _ control: String?,
                   value: EffectParameterValue,
                   animation: EffectParameterAnimation,
                   quantisation: EffectParameterQuantisation,
                   ui: ClosedRange<Double>?, model: ClosedRange<Double>, format: String?,
                   keyPath: AnyKeyPath,
                   read: @escaping (P) -> Double?,
                   write: @escaping (inout P, Double) -> Void) -> EffectParameter {
        EffectParameter(
            id: id, name: name, controlIdentifier: control, value: value,
            animation: animation, quantisation: quantisation,
            uiRange: ui, modelDomain: model, format: format, keyPath: keyPath,
            read: { extract($0).flatMap(read) },
            write: { effect, newValue in
                guard var payload = extract(effect) else { return effect }
                write(&payload, newValue)
                return embed(payload)
            })
    }

    /// A `Double` field — 25 of the 35, and every one of them `.continuous`.
    func double(_ id: String, _ name: String, _ control: String,
                _ keyPath: WritableKeyPath<P, Double>,
                ui: ClosedRange<Double>?, model: ClosedRange<Double>, format: String?,
                quantisation: EffectParameterQuantisation = .continuous) -> EffectParameter {
        parameter(id, name, control, value: .double, animation: .continuous,
                  quantisation: quantisation, ui: ui, model: model, format: format,
                  keyPath: keyPath,
                  read: { $0[keyPath: keyPath] },
                  write: { $0[keyPath: keyPath] = $1 })
    }

    /// An `Int` field. `Posterize.levels` is the only one, and it is `.stepped`: three levels and
    /// four levels are different pictures with nothing in between them.
    func integer(_ id: String, _ name: String, _ control: String,
                 _ keyPath: WritableKeyPath<P, Int>,
                 ui: ClosedRange<Double>?, model: ClosedRange<Double>, format: String?)
    -> EffectParameter {
        parameter(id, name, control, value: .integer, animation: .stepped,
                  quantisation: .integral, ui: ui, model: model, format: format,
                  keyPath: keyPath,
                  read: { Double($0[keyPath: keyPath]) },
                  // `Int(v.rounded())` is what the settings bar's Levels slider already does.
                  write: { $0[keyPath: keyPath] = Int($1.rounded()) })
    }

    func boolean(_ id: String, _ name: String, _ control: String,
                 _ keyPath: WritableKeyPath<P, Bool>) -> EffectParameter {
        parameter(id, name, control, value: .boolean, animation: .stepped,
                  quantisation: .integral, ui: nil, model: 0...1, format: nil,
                  keyPath: keyPath,
                  read: { $0[keyPath: keyPath] ? 1 : 0 },
                  write: { $0[keyPath: keyPath] = $1 >= 0.5 })
    }

    /// `Noise.seed`. The settings bar rerolls it with a button rather than a slider, and says why:
    /// *"A seed is not a quantity — nudging it by one is as different a grain as any other value"*.
    /// That is the same argument as `.stepped`, made about a number.
    func seed(_ id: String, _ name: String, _ control: String,
              _ keyPath: WritableKeyPath<P, UInt32>) -> EffectParameter {
        parameter(id, name, control, value: .unsignedInteger, animation: .stepped,
                  quantisation: .integral, ui: nil, model: 0...Double(UInt32.max), format: nil,
                  keyPath: keyPath,
                  read: { Double($0[keyPath: keyPath]) },
                  write: { $0[keyPath: keyPath] = UInt32(min(max($1.rounded(), 0),
                                                             Double(UInt32.max))) })
    }

    /// A `CaseIterable` enum, addressed by its index in `allCases`.
    func option<O>(_ id: String, _ name: String, _ control: String,
                   _ keyPath: WritableKeyPath<P, O>) -> EffectParameter
    where O: CaseIterable & Equatable, O.AllCases: RandomAccessCollection, O.AllCases.Index == Int {
        let cases = Array(O.allCases)
        assert(!cases.isEmpty, "An option parameter over an enum with no cases has no address space")
        return parameter(id, name, control, value: .option, animation: .stepped,
                         quantisation: .integral, ui: nil,
                         model: 0...Double(max(cases.count - 1, 0)), format: nil,
                         keyPath: keyPath,
                         read: { payload in
                             cases.firstIndex(of: payload[keyPath: keyPath]).map(Double.init)
                         },
                         write: { payload, newValue in
                             guard !cases.isEmpty else { return }
                             let index = Int(min(max(newValue.rounded(), 0),
                                                 Double(cases.count - 1)))
                             payload[keyPath: keyPath] = cases[index]
                         })
    }

    /// A value with no single number behind it — a colour, a list of curve points, a list of
    /// gradient stops. `read` returns nil and `write` is the identity, so a scalar channel cannot
    /// silently half-address one; these need a channel that speaks their own type.
    func compound(_ id: String, _ name: String, _ control: String,
                  value: EffectParameterValue,
                  animation: EffectParameterAnimation,
                  componentDomain: ClosedRange<Double>,
                  keyPath: AnyKeyPath) -> EffectParameter {
        parameter(id, name, control, value: value, animation: animation,
                  quantisation: .continuous, ui: nil, model: componentDomain, format: nil,
                  keyPath: keyPath,
                  read: { _ in nil },
                  write: { _, _ in })
    }
}

extension Effect {

    /// **Every parameter this effect has, in the order `EffectSettingsBar` shows them.**
    ///
    /// **Exhaustive, with no `default:`** — the same bargain `Effect.input` takes and the opposite
    /// of `reshapesCoverage`'s, and here it is load-bearing rather than stylistic. `Effect` cannot
    /// be `CaseIterable` (it has associated values) and every all-effects sweep in the suite is a
    /// hand-typed literal, so nothing else in this codebase would notice a sixteenth effect
    /// missing from this table. A `default:` would hand it an empty parameter list, its keyframe
    /// channels would silently not exist, and the first symptom would be an artist unable to
    /// animate a knob they can see.
    ///
    /// **Eighteen cases, twenty-one menu entries** (the count `EffectParameterCharacterizationTests`
    /// pins — twenty-two until TODO (65) folded Hue Colorize into HSV Shift's own entry). Gaussian
    /// and Directional Blur are one case split
    /// by `Blur.isDirectional`, so they share one branch here and `blur.directional` is itself a
    /// parameter — which is the honest shape, since an artist can flip a Gaussian blur into a
    /// directional one without changing effect.
    ///
    /// **Depends only on the case, never on the values in it.** Two Blurs return the same table,
    /// and `blur.angle` is listed whether or not the blur is directional right now — the settings
    /// bar hides that row when it is not, but the *address* has to exist for a channel to be
    /// authored on it. Nothing here reads an associated value, which is why the branches bind
    /// nothing.
    var parameters: [EffectParameter] {
        switch self {

        case .levels:
            let l = EffectCaseLens<Levels>(extract: { if case .levels(let p) = $0 { return p }; return nil },
                                           embed: { .levels($0) })
            // The four endpoints clamp nowhere: `Levels.transfer` guards against a collapsed or
            // inverted range rather than restricting the knobs, and `Effect.table` clamps the
            // *byte* it writes, not the value it was given. So a key outside 0...1 is meaningful.
            return [
                l.double("levels.inputBlack", "Input Black", "inputBlack", \.inputBlack,
                         ui: 0...1, model: EffectParameter.unbounded, format: "%.2f"),
                l.double("levels.inputWhite", "Input White", "inputWhite", \.inputWhite,
                         ui: 0...1, model: EffectParameter.unbounded, format: "%.2f"),
                // `transfer` skips the power entirely when gamma <= 0, so the domain stops at 0.
                l.double("levels.gamma", "Gamma", "gamma", \.gamma,
                         ui: 0.1...5, model: 0...(.infinity), format: "%.2f"),
                l.double("levels.outputBlack", "Output Black", "outputBlack", \.outputBlack,
                         ui: 0...1, model: EffectParameter.unbounded, format: "%.2f"),
                l.double("levels.outputWhite", "Output White", "outputWhite", \.outputWhite,
                         ui: 0...1, model: EffectParameter.unbounded, format: "%.2f"),
            ]

        case .curves:
            let l = EffectCaseLens<Curves>(extract: { if case .curves(let p) = $0 { return p }; return nil },
                                           embed: { .curves($0) })
            return [
                l.compound("curves.points", "Points", "curveGraph",
                           value: .curvePoints, animation: .componentwise,
                           componentDomain: 0...1, keyPath: \Curves.points),
            ]

        case .brightnessContrast:
            let l = EffectCaseLens<BrightnessContrast>(
                extract: { if case .brightnessContrast(let p) = $0 { return p }; return nil },
                embed: { .brightnessContrast($0) })
            return [
                l.double("brightnessContrast.brightness", "Brightness", "brightness", \.brightness,
                         ui: 0...2, model: EffectParameter.unbounded, format: "%.2f"),
                l.double("brightnessContrast.contrast", "Contrast", "contrast", \.contrast,
                         ui: 0...2, model: EffectParameter.unbounded, format: "%.2f"),
            ]

        case .hsvShift(let current):
            let lightnessLabel = current.colorModel == .hsl ? "Lightness" : "Value"
            let l = EffectCaseLens<HSVShift>(extract: { if case .hsvShift(let p) = $0 { return p }; return nil },
                                            embed: { .hsvShift($0) })
            return [
                // Wraps rather than clamps, so 200° is a real value and not an out-of-range one.
                l.double("hsvShift.hue", "Hue", "hue", \.hueDegrees,
                         ui: -180...180, model: EffectParameter.unbounded, format: "%.0f°"),
                l.double("hsvShift.saturation", "Saturation", "saturation", \.saturation,
                         ui: 0...2, model: EffectParameter.unbounded, format: "%.2f"),
                l.double("hsvShift.value", lightnessLabel, "value", \.value,
                         ui: 0...2, model: EffectParameter.unbounded, format: "%.2f"),
                // TODO (60). Structural, `blur.directional`'s shape exactly: it swaps what Hue and
                // Saturation above mean (a relative shift vs. an absolute target) and the effect's
                // own `displayName`, so a `Double` curve tweening it would tween between two
                // different readings of the other two knobs rather than any one quantity.
                l.boolean("hsvShift.colorize", "Colorize", "colorize", \.colorize),
            ]

        case .gradientMap:
            let l = EffectCaseLens<GradientMap>(extract: { if case .gradientMap(let p) = $0 { return p }; return nil },
                                               embed: { .gradientMap($0) })
            return [
                l.compound("gradientMap.stops", "Stops", "gradientPreview",
                           value: .gradientStops, animation: .componentwise,
                           componentDomain: 0...1, keyPath: \GradientMap.stops),
                l.double("gradientMap.mix", "Mix", "mix", \.mix,
                         ui: 0...1, model: EffectParameter.unbounded, format: "%.2f"),
            ]

        case .chromaticAberration:
            let l = EffectCaseLens<ChromaticAberration>(
                extract: { if case .chromaticAberration(let p) = $0 { return p }; return nil },
                embed: { .chromaticAberration($0) })
            return [
                l.double("chromaticAberration.offsetX", "Offset X", "offsetX", \.offsetX,
                         ui: -20...20, model: EffectParameter.unbounded, format: "%.1f px"),
                l.double("chromaticAberration.offsetY", "Offset Y", "offsetY", \.offsetY,
                         ui: -20...20, model: EffectParameter.unbounded, format: "%.1f px"),
            ]

        case .posterize:
            let l = EffectCaseLens<Posterize>(extract: { if case .posterize(let p) = $0 { return p }; return nil },
                                             embed: { .posterize($0) })
            return [
                // `params` reads `max(2, levels)`, so 2 is a floor the model enforces and the ceiling
                // is the slider's alone.
                l.integer("posterize.levels", "Levels", "levels", \.levels,
                          ui: 2...32, model: 2...(.infinity), format: "%.0f"),
                l.option("posterize.screen", "Screen", "screen", \.screen),
                l.double("posterize.screenStrength", "Screen Strength", "screenStrength",
                         \.screenStrength,
                         ui: 0...1, model: EffectParameter.unbounded, format: "%.2f"),
            ]

        case .noise:
            let l = EffectCaseLens<Noise>(extract: { if case .noise(let p) = $0 { return p }; return nil },
                                         embed: { .noise($0) })
            return [
                l.double("noise.amount", "Amount", "amount", \.amount,
                         ui: 0...0.5, model: EffectParameter.unbounded, format: "%.3f"),
                l.boolean("noise.monochrome", "Monochrome", "monochrome", \.isMonochrome),
                l.seed("noise.seed", "Grain Seed", "reseed", \.seed),
            ]

        case .blur:
            let l = EffectCaseLens<Blur>(extract: { if case .blur(let p) = $0 { return p }; return nil },
                                        embed: { .blur($0) })
            return [
                l.double("blur.radius", "Radius", "radius", \.radius,
                         ui: 0...64, model: 0...Double(Effect.maxBlurTaps), format: "%.1f px",
                         quantisation: .roundedByTheRenderPath),
                l.double("blur.angle", "Angle", "angle", \.angleDegrees,
                         ui: 0...360, model: EffectParameter.unbounded, format: "%.0f°"),
                // Rewrites the pass list from two entries to one. Not a quantity in any sense.
                l.boolean("blur.directional", "Directional", "directional", \.isDirectional),
            ]

        case .bloom:
            let l = EffectCaseLens<Bloom>(extract: { if case .bloom(let p) = $0 { return p }; return nil },
                                         embed: { .bloom($0) })
            return [
                l.double("bloom.threshold", "Threshold", "threshold", \.threshold,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                l.double("bloom.radius", "Radius", "radius", \.radius,
                         ui: 0...64, model: 0...Double(Effect.maxBlurTaps), format: "%.1f px",
                         quantisation: .roundedByTheRenderPath),
                l.double("bloom.intensity", "Intensity", "intensity", \.intensity,
                         ui: 0...4, model: 0...(.infinity), format: "%.2f"),
                // Decides whether the compositor re-walks everything below into a fresh transparent
                // buffer. The settings bar shows it as an inverted "Include Canvas Color" toggle.
                l.option("bloom.input", "Input", "includeCanvasColor", \.input),
                // TODO (60). Compound and continuous, `Outline.color`'s shape exactly: tweened per
                // channel with no single number behind it, so the scalar bridge refuses it the same
                // way (`EffectParameterTrackLogicTests.testTheWriterRefusesEveryTrackThisStageCouldNotRender`).
                l.compound("bloom.color", "Colour", "color",
                           value: .colour, animation: .continuous,
                           componentDomain: 0...1, keyPath: \Bloom.color),
            ]

        case .sobel:
            // TODO (60). Sobel's one knob, added beside the divisor rather than in place of it — see
            // `Sobel.gain`'s own doc. The domain is picked off the impulse fixture
            // (`EffectMultiPassLogicTests`'s Sobel section): at gain 1 an edge-centre reads 114/255 and
            // a corner 81/255, both well under the 255 ceiling, so 0.25 is a visibly fainter line and 8
            // is comfortably past where every edge in the fixture has clipped to solid white — 1 sits
            // in the middle of that useful range, which is also the identity.
            let l = EffectCaseLens<Sobel>(extract: { if case .sobel(let p) = $0 { return p }; return nil },
                                         embed: { .sobel($0) })
            return [
                l.double("sobel.gain", "Gain", "gain", \.gain,
                         ui: 0.25...8, model: 0...(.infinity), format: "%.2f"),
            ]

        case .sharpen:
            let l = EffectCaseLens<Sharpen>(extract: { if case .sharpen(let p) = $0 { return p }; return nil },
                                           embed: { .sharpen($0) })
            return [
                l.double("sharpen.radius", "Radius", "radius", \.radius,
                         ui: 0...32, model: 0...Double(Effect.maxBlurTaps), format: "%.1f px",
                         quantisation: .roundedByTheRenderPath),
                // **Negative is deliberately reachable and the slider does not admit it.**
                // `Sharpen`'s own doc: `amount: -1` reproduces a plain blur byte for byte, and
                // `EffectMultiPassLogicTests` pins that identity. A graph editor must let a key sit
                // below 0 even though the bar cannot drag one there.
                l.double("sharpen.amount", "Amount", "amount", \.amount,
                         ui: 0...4, model: EffectParameter.unbounded, format: "%.2f"),
            ]

        case .outline:
            let l = EffectCaseLens<Outline>(extract: { if case .outline(let p) = $0 { return p }; return nil },
                                           embed: { .outline($0) })
            return [
                // The one parameter whose slider and model agree exactly: `params` clamps width to
                // `maxOutlineRadius` and the slider's upper bound *is* `maxOutlineRadius`.
                l.double("outline.width", "Width", "width", \.width,
                         ui: 0...Effect.maxOutlineRadius, model: 0...Effect.maxOutlineRadius,
                         format: "%.1f px"),
                l.double("outline.threshold", "Alpha Threshold", "threshold", \.threshold,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                l.compound("outline.color", "Colour", "color",
                           value: .colour, animation: .continuous,
                           componentDomain: 0...1, keyPath: \Outline.color),
            ]

        case .recolor:
            let l = EffectCaseLens<Recolor>(extract: { if case .recolor(let p) = $0 { return p }; return nil },
                                           embed: { .recolor($0) })
            return [
                // **The first `.notAnimatable` parameter** — the owner's ruling that the colour list
                // is not keyframeable in this version (`Recolor`'s doc). The control is the list's
                // Add button, the one control that exists whatever the list holds; each entry's
                // swatches and sliders carry `effectSettings.recolorEntry.<n>.…` of their own.
                l.compound("recolor.entries", "Colours", "recolorAddEntry",
                           value: .recolorEntries, animation: .notAnimatable,
                           componentDomain: 0...1, keyPath: \Recolor.entries),
                l.boolean("recolor.preserveShading", "Preserve Shading", "preserveShading",
                          \.preserveShading),
            ]

        case .crtScreen:
            let l = EffectCaseLens<CRTScreen>(extract: { if case .crtScreen(let p) = $0 { return p }; return nil },
                                             embed: { .crtScreen($0) })
            // Six continuous `Double`s, every one keyable. The preset picker above them in the bar is
            // not a parameter: it writes these six and stores nothing (`CRTScreen`'s doc).
            return [
                // The four strengths clamp to exactly their slider in `params`, like `bloom.threshold`.
                l.double("crtScreen.scanlines", "Scanlines", "scanlines", \.scanlines,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                // Floored at 1 by `params` and capped by nothing; the slider's 16 is its own.
                l.double("crtScreen.scanlinePeriod", "Line Spacing", "scanlinePeriod", \.scanlinePeriod,
                         ui: 1...16, model: 1...(.infinity), format: "%.1f px"),
                l.double("crtScreen.apertureMask", "RGB Stripes", "apertureMask", \.apertureMask,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                l.double("crtScreen.curvature", "Curvature", "curvature", \.curvature,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                l.double("crtScreen.vignette", "Vignette", "vignette", \.vignette,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                // Negative swaps which channel goes outward, and is meaningful; the slider stops at 0.
                l.double("crtScreen.aberration", "Colour Fringe", "aberration", \.aberration,
                         ui: 0...8, model: EffectParameter.unbounded, format: "%.1f px"),
            ]

        case .duplicateOffset:
            let l = EffectCaseLens<DuplicateOffset>(
                extract: { if case .duplicateOffset(let p) = $0 { return p }; return nil },
                embed: { .duplicateOffset($0) })
            // **The box's five scalars first, every one a continuous `Double`, keyable** — the ids
            // the Move box writes through (`CanvasManager.effectBoxScalars` names them, so these five
            // strings are load-bearing twice: a saved track stores them and the box's commit
            // addresses them). The sliders are the precise way in; the box is the
            // gestural one, and both write the same address.
            return [
                l.double("duplicateOffset.offsetX", "Offset X", "offsetX", \.offsetX,
                         ui: -200...200, model: EffectParameter.unbounded, format: "%.1f px"),
                l.double("duplicateOffset.offsetY", "Offset Y", "offsetY", \.offsetY,
                         ui: -200...200, model: EffectParameter.unbounded, format: "%.1f px"),
                // The slider stops short of zero and of a mirror; `params` floors the magnitude at
                // `minimumScale` and keeps the sign, and the Move bar's Mirror is how a negative
                // scale is reached.
                l.double("duplicateOffset.scaleX", "Scale X", "scaleX", \.scaleX,
                         ui: 0.1...4, model: EffectParameter.unbounded, format: "%.2f×"),
                l.double("duplicateOffset.scaleY", "Scale Y", "scaleY", \.scaleY,
                         ui: 0.1...4, model: EffectParameter.unbounded, format: "%.2f×"),
                // Cyclic, so a key past ±180 is a real turn and not an out-of-range one.
                l.double("duplicateOffset.rotation", "Rotation", "rotation", \.rotationDegrees,
                         ui: -180...180, model: EffectParameter.unbounded, format: "%.0f°"),
                // Rim or intersection: two pictures with nothing between them.
                l.option("duplicateOffset.region", "Region", "region", \.region),
                // A blend mode is a formula, not a quantity — `posterize.screen`'s argument.
                l.option("duplicateOffset.blendMode", "Blend Mode", "blendMode", \.blendMode),
                // Clamped to exactly its slider in `params`, like `bloom.threshold`.
                l.double("duplicateOffset.opacity", "Opacity", "opacity", \.opacity,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                // `Outline.color`'s shape: compound, continuous, refused by the scalar bridge.
                l.compound("duplicateOffset.color", "Colour", "color",
                           value: .colour, animation: .continuous,
                           componentDomain: 0...1, keyPath: \DuplicateOffset.color),
            ]

        case .glare:
            let l = EffectCaseLens<Glare>(extract: { if case .glare(let p) = $0 { return p }; return nil },
                                          embed: { .glare($0) })
            // Every field, whatever `type` currently is — `parameters` depends only on the case,
            // never on the values in it (this file's own rule, stated on the property itself): the
            // settings bar hides the rows a type does not use, but the address exists on all three so
            // a channel can be authored on a knob before the artist has switched to the type that
            // shows it.
            return [
                l.option("glare.type", "Type", "type", \.type),
                l.double("glare.threshold", "Threshold", "threshold", \.threshold,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                l.double("glare.intensity", "Intensity", "intensity", \.intensity,
                         ui: 0...2, model: 0...(.infinity), format: "%.2f"),
                // `Posterize.levels`' shape exactly: an `Int`, so `.stepped`, and still drawn as a
                // slider — two streaks and three are different stars, nothing in between.
                l.integer("glare.streaks", "Streaks", "streaks", \.streaks,
                          ui: 2...16, model: 2...Double(Effect.maxGlareStreaks), format: "%.0f"),
                l.double("glare.angleOffset", "Angle", "angleOffset", \.angleOffset,
                         ui: 0...180, model: EffectParameter.unbounded, format: "%.0f°"),
                l.double("glare.fade", "Fade", "fade", \.fade,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                l.double("glare.length", "Length", "length", \.length,
                         ui: 0...64, model: 0...Double(Effect.maxBlurTaps), format: "%.1f px",
                         quantisation: .roundedByTheRenderPath),
                // Simple Star only — `Blur.isDirectional`'s shape: a toggle that changes which two
                // fixed directions the star has, not a quantity `resolvedAsStreaks` could tween.
                l.boolean("glare.rotate45", "Rotate 45°", "rotate45", \.rotate45),
                l.double("glare.size", "Size", "size", \.size,
                         ui: 2...9, model: 2...9, format: "%.1f"),
            ]

        case .colorWheels:
            let l = EffectCaseLens<ColorWheels>(extract: { if case .colorWheels(let p) = $0 { return p }; return nil },
                                                embed: { .colorWheels($0) })
            // **Sixteen continuous doubles, four per wheel, in the bar's own order** — Shadows,
            // Midtones, Highlights, Global, each hue / saturation / luminance / strength. The id
            // carries the wheel as a second segment (`colorWheels.shadows.hue`); the first dot is
            // still the only structural one (`TimelineGraphChannelList.groupID` splits there), and
            // the name carries the wheel too, since the channel list shows names and four rows
            // reading "Hue" would be four rows the artist could not tell apart. Hue is unbounded
            // and wraps through `params`, like `hsvShift.hue`; the other three clamp to their
            // sliders there, like `bloom.threshold`. The bar draws the dot from hue and saturation
            // and a compact slider for each of the other two, so every one of the sixteen has a
            // control and none is a `slider(...)` row of the bar's own.
            func wheel(_ key: String, _ title: String,
                       _ path: WritableKeyPath<ColorWheels, ColorWheels.Wheel>) -> [EffectParameter] {
                [
                    l.double("colorWheels.\(key).hue", "\(title) Hue", "colorWheels.\(key).hue",
                             path.appending(path: \.hue),
                             ui: 0...360, model: EffectParameter.unbounded, format: "%.0f°"),
                    l.double("colorWheels.\(key).saturation", "\(title) Saturation",
                             "colorWheels.\(key).saturation", path.appending(path: \.saturation),
                             ui: 0...1, model: 0...1, format: "%.2f"),
                    l.double("colorWheels.\(key).luminance", "\(title) Luminance",
                             "colorWheels.\(key).luminance", path.appending(path: \.luminance),
                             ui: -1...1, model: -1...1, format: "%.2f"),
                    l.double("colorWheels.\(key).strength", "\(title) Strength",
                             "colorWheels.\(key).strength", path.appending(path: \.strength),
                             ui: 0...1, model: 0...1, format: "%.2f"),
                ]
            }
            return wheel("shadows", "Shadows", \.shadows)
                + wheel("midtones", "Midtones", \.midtones)
                + wheel("highlights", "Highlights", \.highlights)
                + wheel("global", "Global", \.global)

        case .lensBlur:
            let l = EffectCaseLens<LensBlur>(extract: { if case .lensBlur(let p) = $0 { return p }; return nil },
                                             embed: { .lensBlur($0) })
            return [
                // Continuous, not `.roundedByTheRenderPath`: the offsets are fractional and every
                // tap bilinear (`LensBlur`'s ruling 3), so radius 8.4 and 8.0 are different pictures.
                l.double("lensBlur.radius", "Radius", "radius", \.radius,
                         ui: 0...64, model: 0...Double(Effect.maxBlurTaps), format: "%.1f px"),
                // `glare.streaks`' shape: an `Int`, `.stepped`, drawn as a slider. 0 is a circle.
                l.integer("lensBlur.blades", "Blades", "blades", \.blades,
                          ui: 0...9, model: 0...9, format: "%.0f"),
                l.double("lensBlur.threshold", "Highlight Threshold", "threshold", \.threshold,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                l.double("lensBlur.boost", "Highlight Boost", "boost", \.boost,
                         ui: 0...8, model: 0...(.infinity), format: "%.2f"),
                // `bloom.input`'s row: the bar shows it as an inverted "Include Canvas Color" toggle.
                l.option("lensBlur.input", "Input", "includeCanvasColor", \.input),
            ]

        case .guide:
            let l = EffectCaseLens<Guide>(extract: { if case .guide(let p) = $0 { return p }; return nil },
                                          embed: { .guide($0) })
            // Every field, whatever `mode` is — `glare`'s rule: the bar hides the rows a mode does
            // not read, but the address exists on all three. The vanishing points and the horizon
            // are shares of the frame, so their sliders and domains are 0…1 with a little past
            // each end for a point off the canvas.
            return [
                l.option("guide.mode", "Mode", "guideMode", \.mode),
                l.double("guide.spacing", "Spacing", "spacing", \.spacing,
                         ui: 8...256, model: 2...(.infinity), format: "%.0f px"),
                l.integer("guide.subdivisions", "Subdivisions", "subdivisions", \.subdivisions,
                          ui: 0...8, model: 0...(.infinity), format: "%.0f"),
                l.double("guide.angle", "Angle", "angle", \.angleDegrees,
                         ui: 5...85, model: EffectParameter.unbounded, format: "%.0f°"),
                l.double("guide.lineWidth", "Line Width", "lineWidth", \.lineWidth,
                         ui: 0.5...8, model: 0...(.infinity), format: "%.1f px"),
                l.compound("guide.color", "Colour", "color",
                           value: .colour, animation: .continuous,
                           componentDomain: 0...1, keyPath: \Guide.color),
                l.double("guide.opacity", "Opacity", "opacity", \.opacity,
                         ui: 0...1, model: 0...1, format: "%.2f"),
                l.integer("guide.density", "Line Density", "density", \.density,
                          ui: 2...72, model: 1...(.infinity), format: "%.0f"),
                l.double("guide.horizon", "Horizon", "horizon", \.horizon,
                         ui: 0...1, model: EffectParameter.unbounded, format: "%.2f"),
                l.double("guide.vanishingPoint1X", "Point 1 X", "vanishingPoint1X", \.vanishingPoint1X,
                         ui: -0.5...1.5, model: EffectParameter.unbounded, format: "%.2f"),
                l.double("guide.vanishingPoint1Y", "Point 1 Y", "vanishingPoint1Y", \.vanishingPoint1Y,
                         ui: -0.5...1.5, model: EffectParameter.unbounded, format: "%.2f"),
                l.boolean("guide.twoPoint", "Two Points", "twoPoint", \.twoPoint),
                l.double("guide.vanishingPoint2X", "Point 2 X", "vanishingPoint2X", \.vanishingPoint2X,
                         ui: -0.5...1.5, model: EffectParameter.unbounded, format: "%.2f"),
                l.double("guide.vanishingPoint2Y", "Point 2 Y", "vanishingPoint2Y", \.vanishingPoint2Y,
                         ui: -0.5...1.5, model: EffectParameter.unbounded, format: "%.2f"),
            ]
        }
    }
}

// MARK: - §4.1's resolution: one effect, at one frame
//
// KEYFRAMES.md §8 stage 2. Stage 0 threaded the frame down to `Layer.layerEffect(atFrame:)` and
// `LayerFolder.resolvedEffect(atFrame:)` and left both returning the stored constant; stage 1 gave
// every parameter an address and a lens. This is the body those two were left waiting for.

extension EffectParameter {

    /// **Whether a `Double`-valued `AnimationCurve` may drive this parameter** — which is exactly the
    /// scope stage 2 takes, and it is narrower than "animatable".
    ///
    /// `.continuous` **and** backed by a single `Double`. Three kinds are excluded, and each is
    /// refused for a reason of its own rather than for want of time — the point of naming them here
    /// is that a track pointed at one of them must not be quietly stored and quietly do nothing.
    ///
    /// * **`.stepped` (six parameters).** `posterize.levels` is an `Int`, `noise.seed` a `UInt32`,
    ///   `blur.directional` and `noise.monochrome` `Bool`s, `posterize.screen` and `bloom.input`
    ///   indices into an enum. A curve is `Double`-valued and would hand 2.5 to every one of them;
    ///   the lens would round it, and the artist would get a staircase the graph editor never drew.
    ///   Two of the six are worse than merely non-numeric — `blur.directional` rewrites the pass list
    ///   from two entries to one and `bloom.input` decides whether the compositor performs an entire
    ///   sub-walk — so there is no midpoint to render even in principle.
    ///   `EffectParameterAnimation.stepped` already names what these want: evaluate, then **hold**
    ///   until the next key. That is a channel of its own, not this one with a rounding step bolted
    ///   on, and it is a later stage.
    /// * **`.componentwise` (two).** `curves.points` and `gradientMap.stops` are variable-length
    ///   lists. One curve cannot address a list at all: each element needs its own, plus the
    ///   same-count-tweens / different-counts-hold rule the owner settled on §9 question 4. That is a
    ///   channel *set*, and it is a later stage too.
    /// * **`.continuous` but compound (one, and it is the trap).** `outline.color` is `.continuous`
    ///   because four colour channels genuinely do tween — but its descriptor comes from
    ///   `EffectCaseLens.compound`, whose `read` returns nil and whose `write` is the **identity**. A
    ///   scalar track pointed at it would store, evaluate, write nothing and render exactly as
    ///   before: green everywhere, wrong on screen, and nothing in the model to point at. It wants
    ///   four curves and a decision about which colour space they interpolate in, neither of which
    ///   falls out for free.
    ///
    ///   **The colour-space half now has an answer to reuse rather than to re-derive.** TODO (10a)
    ///   put `ColorMath.mixOklab` in the tree and `gradientColour` above already tweens two colours
    ///   through it, for the reason recorded there. Note what that does to the *other* half: a colour
    ///   tween through Oklab is **not** four independent channel curves, because mixing the channels
    ///   separately is exactly the muddy middle (10a) removed. It is one curve driving a position
    ///   between two colours, plus alpha — which is a smaller change than "four curves", and a
    ///   different one.
    var isScalarAnimatable: Bool { animation == .continuous && value == .double }

    /// **Whether this is a length in the buffer's own pixels** — the unit its readout prints (`"%.1f
    /// px"`), which is what every pixel-unit knob in `Effect` means (`CRTScreen.scanlinePeriod`'s doc):
    /// a blur's radius, an outline's width, an offset, a guide's spacing. One place says what the unit
    /// is, so a new knob in pixels is one with no second list to join.
    var isPixelLength: Bool { format?.hasSuffix(" px") ?? false }
}

extension Effect {

    /// **This effect as a buffer `detail` of the size a side must draw it** — every pixel length
    /// (`EffectParameter.isPixelLength`) scaled by `detail` and written the way its control writes it,
    /// so the composite is the same picture at fewer pixels rather than one whose blur is wider. The
    /// drag preview's (`[RenderNode].drawingPixelLengths(at:)`). What reads the buffer per pixel and
    /// has no length — a noise's grain, a posterize screen, an edge filter's 3×3 — is simply softer.
    func drawingPixelLengths(at detail: Double) -> Effect {
        // Fog Glow's Size is dimensionless; its derived Bloom radius is the pixel length.
        // Scale the equivalent render effect, without clamping that radius to Size's UI range.
        if detail != 1, case .glare(let glare) = self, glare.type == .fogGlow {
            return Effect.bloom(glare.asBloom).drawingPixelLengths(at: detail)
        }
        return parameters.reduce(self) { effect, parameter in
            guard parameter.isPixelLength, let length = parameter.read(effect) else { return effect }
            return parameter.write(effect, length * detail)
        }
    }
}

extension Effect {

    /// **This effect with every keyed parameter evaluated at `frame`** — KEYFRAMES.md §4.1's
    /// `Effect.resolved(atFrame:)`, and the whole of stage 2's evaluation half.
    ///
    /// `tracks` is keyed by `EffectParameter.id`, and its keys are read in whatever time base the
    /// caller's tracks use — **absolute document frames** for the layer channel §2.4 rules on, which
    /// is the only caller today (`Layer.layerEffect(atFrame:)`). Nothing here knows or cares which;
    /// the frame arrives already resolved, which is what will let a cel-local object channel reuse
    /// this method unchanged.
    ///
    /// **The walk is over `parameters`, never over `tracks`, and both of the properties that matter
    /// come from that direction rather than from the other one:**
    ///
    ///  * **The order is the table's, so it is deterministic.** A dictionary's is not, and while no
    ///    two descriptors in one effect write the same field today, "it happens not to matter" is not
    ///    a property worth resting on.
    ///  * **The `isScalarAnimatable` refusal above lives in one place.** Every write site could
    ///    otherwise store a track that renders as nothing, and each would have to remember not to.
    ///
    /// **Presence is never touched, and that is load-bearing rather than incidental.** This takes an
    /// `Effect` and returns an `Effect`; there is no arm that returns nil. So a track can change what
    /// a grade *does* at a frame and can never change whether there *is* one — which is precisely
    /// what `RenderTree.peakCompositeTextures` and the panel-versus-rendering division in
    /// `Layer.layerEffect(atFrame:)` each rest on, at length, and each say expires the day a track can
    /// turn an effect on or off. Stage 2 did not spend either.
    ///
    /// **The empty-`tracks` guard is not merely an optimisation.** `parameters` builds its descriptor
    /// list — thirty-seven closures at the largest — on every call, and this method is reached once
    /// per graded layer per tree derivation, which is several times a frame. The overwhelming
    /// majority of documents have no track at all, and for those this is one dictionary
    /// `isEmpty` and a return.
    func resolved(atFrame frame: Int, through tracks: [String: AnimationCurve]) -> Effect {
        guard !tracks.isEmpty else { return self }
        var resolved = self
        for parameter in parameters {
            guard parameter.isScalarAnimatable,
                  let curve = tracks[parameter.id], !curve.isEmpty else { continue }
            // `evaluate` holds flat outside the outermost keys (`AnimationCurve` decision 2), so a
            // frame before the first key or after the last is that key's value rather than an
            // extrapolation — which is what makes a layer channel safe to ask at *any* document
            // frame, including ones this layer has no cel on.
            resolved = parameter.write(resolved, curve.evaluate(at: Double(frame)))
        }
        return resolved
    }

    /// **Which of `tracks` the grade `effect` can drive** — the filter every writer of `Layer.effect`
    /// and `LayerFolder.effect` runs over the tracks stored beside it, so that a grade's channels do
    /// not outlive the grade.
    ///
    /// A track the current effect has no parameter for renders nothing and can be reached by nothing:
    /// the timeline builds its channel list from that effect's own descriptors
    /// (`CanvasManager.curvedEffectChannelIDs`), so such a curve is invisible, uneditable and
    /// undeletable, and is nevertheless written into every saved copy of the document. It is storage
    /// with no way in and no way out, and the artist meets it only by accident. So it goes.
    ///
    /// **By parameter id, never by comparing effect cases**, which is what makes the answer exact in
    /// both directions and a no-op for free when nothing really changed. The two case-shaped tests
    /// this tree offers are each wrong for it, in opposite ways:
    ///
    ///  * `kindCode` is a GPU dispatch code that **merges** distinct cases — `.levels` and `.curves`
    ///    both answer 0, `.blur` and `.sharpen` both answer 7 — so a "did the kind change" test on it
    ///    keeps every track across Levels → Curves.
    ///  * `EffectCatalog.isCurrent` compares `displayName`, which is **finer** than the case: Gaussian
    ///    Blur and Directional Blur are one `.blur` split by `Blur.isDirectional`, so a test on it
    ///    would throw away `blur.radius` and `blur.angle` when the artist merely flips that toggle.
    ///    The ids do not, because `parameters` lists all three of `.blur`'s under either spelling.
    ///
    /// Ids are `"<case>.<field>"` (`EffectParameter.id`), so `blur.radius`, `bloom.radius` and
    /// `sharpen.radius` are three addresses rather than one name three effects share. A nil effect
    /// therefore keeps nothing, which is what "this layer is not grading" means; and re-picking the
    /// effect that is already set keeps everything, with no early-out anywhere needed to arrange it.
    static func tracksAddressed(by effect: Effect?,
                                from tracks: [String: AnimationCurve]) -> [String: AnimationCurve] {
        channelEntriesAddressed(by: effect, from: tracks)
    }

    /// **The same rule for any dictionary keyed by `EffectParameter.id`.**
    ///
    /// A curve is not the only per-channel thing a grade owns: `Layer.pendingBaselines` holds the value
    /// each channel had before the artist's first edit since their last keyframe, under the same ids.
    /// A held value the new grade cannot address is exactly what a track it cannot address is —
    /// storage nothing can reach, written into every saved copy of the document, and met again only by
    /// accident. One rule, applied wherever those ids are the key, so the two cannot answer differently.
    static func channelEntriesAddressed<Value>(by effect: Effect?,
                                               from entries: [String: Value]) -> [String: Value] {
        guard !entries.isEmpty else { return entries }
        guard let effect else { return [:] }
        // `parameters` builds up to thirty-seven closures per call, which is why `resolved` above
        // guards against paying it on every render. Here it is once per discrete pick — the price a
        // mode picker can afford, and the reason this is not folded into the resolver.
        let addressable = Set(effect.parameters.map(\.id))
        return entries.filter { addressable.contains($0.key) }
    }
}
