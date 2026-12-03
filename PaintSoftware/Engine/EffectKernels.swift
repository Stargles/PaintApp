import UIKit

// MARK: - The CPU reference for Tier 3 effects
//
// LAYER_COMPOSITING.md §4.4/§7. The counterpart to `applyEffect` in `Composite.metal`, and the same
// relationship `CoreGraphicsCompositor` has to `compositeOver`: this is the definition, the shader is
// measured against it, and a device with no Metal renders through it.
//
// **What "reference" can and cannot mean here, stated up front, because this is where the project has
// been burned.** For the blend modes, eleven of fourteen Tier 1 cases are Apple's own `CGBlendMode`
// implementations, so a GPU-versus-CPU delta crosses a real framework boundary. **No effect in this
// file has a CoreGraphics primitive at all.** CoreGraphics composites and draws; it does not grade.
// So a parity sweep over these seven compares the app's Metal against the app's Swift — two
// implementations of the same formulas by the same hand — and it is worth exactly what that is worth:
// it catches transcription slips, layout mismatches between `EffectParams` here and in the shader, and
// wrong kind codes, and it says nothing whatever about whether the formula itself is right.
//
// What says that is the other half of `EffectParityLogicTests`: values computed from the published
// definitions and asserted against this file directly. Every effect with a spec (§7's list is mostly
// specless, but Levels, CSS's brightness/contrast, W3C's Lum and the standard Bayer screen are not)
// gets one. Read the two kinds of test as answering two different questions, and never read a green
// sweep as evidence about the third.
//
// One genuine exception, and it is deliberate: **HSV goes through `ColorMath.rgbToHSB`/`hsbToRGB`**,
// the conversion the colour picker already ships, written by someone else before effects existed and
// in `Double` rather than `Float`. That makes HSV's delta the one number in the sweep that compares
// two independently authored implementations.

enum EffectReference {

    /// One effect over one premultiplied RGBA8 buffer, in the app's byte layout — device RGB,
    /// premultiplied last, 8 bits per component, row-major, top-left origin.
    ///
    /// **Every pass in `effect.passes`, in order, each fed the previous one's output** — the same rule
    /// `EffectPipelines.encode` follows on the GPU, and the reason the two can be compared at all. An
    /// effect with one pass runs this loop once and allocates nothing extra, which is the whole of what
    /// "a single-pass effect does not pay for multi-pass" means on this side.
    ///
    /// **A grade copies alpha through unchanged**, and that is the contract rather than an
    /// implementation detail: one that could alter coverage would reshape the artwork it is applied to,
    /// and neither §4.4 wrapper — a stack layer grading the backdrop, or a node grading its slot — has
    /// any business doing that. Blur and bloom are the two effects that *do* reshape coverage, because
    /// that is what they are (`Effect.reshapesCoverage` names them, and `Effect.swift`'s header argues
    /// it); they convolve premultiplied values, so colour and coverage move together.
    ///
    /// Fully transparent pixels come out fully transparent, with colour zeroed, matching the kernel's
    /// early-out. Unpremultiplying at `a == 0` has no answer, and the two backends have to give the
    /// same non-answer.
    /// **`origin` is where this buffer's top-left sits in the frame** — RENDER.md §3.8's strip, and
    /// `(0, 0)` for every whole-frame composite, which is every caller but the strip driver. It is
    /// stamped into every pass rather than read separately so that `EffectPass` stays a kind and a
    /// parameter block, and so that this and `EffectPipelines.encode` read one field between them.
    /// **`frameSize` is the whole frame's**, nil meaning "this buffer is the frame" — resolved to
    /// `(width, height)` here, so the kernels never read a zero frame and have no fallback to agree on.
    static func apply(_ effect: Effect, to bytes: [UInt8], width: Int, height: Int,
                      origin: (x: UInt32, y: UInt32) = (0, 0),
                      frameSize: (width: UInt32, height: UInt32)? = nil) -> [UInt8] {
        guard width > 0, height > 0, bytes.count >= width * height * 4 else { return bytes }
        let lut = effect.lookupTable
        let weights = effect.weights
        let recolor = effect.recolorTable
        let frame = frameSize ?? (UInt32(width), UInt32(height))

        var current = bytes
        for pass in effect.passes(inFrameAt: origin, frameSize: frame) {
            current = apply(pass, to: current, original: bytes, lut: lut, weights: weights,
                            recolor: recolor, width: width, height: height)
        }
        return current
    }

    /// One pass over one buffer. `original` is the effect's own input, unchanged by any earlier pass —
    /// the three combines (bloom's, sharpen's and the duplicate offset's) are the kernels that read
    /// it, and it is passed to every pass rather than declared per pass so that `EffectPass` stays a
    /// kind and a parameter block. `recolor` is the
    /// same shape of thing as `lut` and `weights`: a derived value bound for every pass and read by
    /// one kind.
    private static func apply(_ pass: EffectPass, to bytes: [UInt8], original: [UInt8],
                              lut: [UInt8], weights: [Float], recolor: [RecolorTableEntry],
                              width: Int, height: Int) -> [UInt8] {
        let kind = pass.kind, params = pass.params

        // The gather and multi-pass kernels answer for the whole premultiplied pixel — they need the
        // alpha of texels other than this one — so they sit outside the unpremultiply wrapper below
        // rather than inside it.
        switch kind {
        case kChromaticAberration:
            return chromaticAberration(bytes, params: params, width: width, height: height)
        case kBlur1D:
            return blur1D(bytes, params: params, weights: weights, width: width, height: height)
        case kBloomThreshold:
            return bloomThreshold(bytes, params: params, width: width, height: height)
        case kBloomCombine:
            return bloomCombine(bytes, original: original, params: params, width: width, height: height)
        case kSobel:
            return sobel(bytes, params: params, width: width, height: height)
        case kSharpenCombine:
            return sharpenCombine(bytes, original: original, params: params, width: width, height: height)
        case kOutline:
            return outline(bytes, params: params, width: width, height: height)
        case kCRTScreen:
            return crtScreen(bytes, params: params, width: width, height: height)
        case kDuplicateResample:
            return duplicateResample(bytes, params: params, width: width, height: height)
        case kDuplicateCombine:
            return duplicateCombine(bytes, original: original, params: params, width: width, height: height)
        case kGlareStreaks:
            return glareStreaks(bytes, params: params, weights: weights, width: width, height: height)
        case kLensBlur:
            return lensBlur(bytes, params: params, offsets: weights, width: width, height: height)
        default:
            break
        }

        var result = bytes
        for y in 0..<height {
            for x in 0..<width {
                let pixel = (x + y * width) * 4
                let alpha = Float(bytes[pixel + 3]) / 255
                guard alpha > 0 else {
                    for channel in 0..<4 { result[pixel + channel] = 0 }
                    continue
                }
                let source = SIMD3<Float>(Float(bytes[pixel]) / 255,
                                          Float(bytes[pixel + 1]) / 255,
                                          Float(bytes[pixel + 2]) / 255)
                let colour = clamp(source / alpha)
                // **The frame coordinate, not this buffer's** — `applyEffect`'s
                // `gid + uint2(originX, originY)`, transcribed. A strip is a window onto the frame
                // (RENDER.md §3.8), and noise and a dithered posterize are functions of absolute
                // position, so passing the local `x, y` would restart the grain at every seam.
                // `originX/originY` are 0 for every whole-frame composite, which is what keeps this
                // the identity everywhere else.
                let graded = clamp(transform(kind, params, lut, recolor, colour,
                                             x: x + Int(params.originX), y: y + Int(params.originY)))
                for channel in 0..<3 {
                    result[pixel + channel] = quantize(graded[channel] * alpha)
                }
                result[pixel + 3] = bytes[pixel + 3]
            }
        }
        return result
    }

    /// The `CGImage` convenience, through exactly the conversions both compositor backends use — the
    /// image is redrawn into the app's byte layout rather than read out of whatever backing store it
    /// arrived with, for the reason `CoreGraphicsCompositor.premultipliedBytes` gives.
    static func apply(_ effect: Effect, to image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let bytes = CoreGraphicsCompositor.premultipliedBytes(image, width: width, height: height) else {
            return nil
        }
        return CoreGraphicsCompositor.makeImage(fromPremultiplied: apply(effect, to: bytes, width: width, height: height),
                                                width: width, height: height)
    }

    // MARK: - Kind codes
    //
    // **These must match the `kEffect…` constants in `Composite.metal` and `Effect.kindCode`, case for
    // case.** Three literals in three places with nothing but this comment between them, covered the
    // way the blend-mode codes are: `EffectParityLogicTests` runs every effect through both backends,
    // where a code that disagreed renders as some *other* real effect rather than failing to compile.

    private static let kLookupTable: UInt32 = 0
    private static let kBrightnessContrast: UInt32 = 1
    private static let kHSVShift: UInt32 = 2
    private static let kGradientMap: UInt32 = 3
    private static let kChromaticAberration: UInt32 = 4
    private static let kPosterize: UInt32 = 5
    private static let kNoise: UInt32 = 6
    private static let kBlur1D: UInt32 = 7
    private static let kBloomThreshold: UInt32 = 8
    private static let kBloomCombine: UInt32 = 9
    private static let kSobel: UInt32 = 10
    private static let kSharpenCombine: UInt32 = 11
    private static let kOutline: UInt32 = 12
    private static let kRecolor: UInt32 = 13
    private static let kCRTScreen: UInt32 = 14
    private static let kDuplicateResample: UInt32 = 15
    private static let kDuplicateCombine: UInt32 = 16
    private static let kGlareStreaks: UInt32 = 17
    private static let kColorWheels: UInt32 = 18
    private static let kLensBlur: UInt32 = 19
    private static let kGuide: UInt32 = 20

    /// `Effect.Guide.Mode.code`, restated — the codes the kernel switches on.
    private static let kGuideGrid: UInt32 = 0
    private static let kGuideIsometric: UInt32 = 1
    private static let kGuidePerspective: UInt32 = 2

    // MARK: - The per-pixel transforms
    //
    // Unpremultiplied in, unpremultiplied out, `[0, 1]` on both sides — the same contract
    // `BlendMode.handRolledChannel` has, and for the same reason: it is the only shape in which the
    // arithmetic can be compared with the shader's line for line.

    private static func transform(_ kind: UInt32, _ params: EffectParams, _ lut: [UInt8],
                                  _ recolor: [RecolorTableEntry],
                                  _ c: SIMD3<Float>, x: Int, y: Int) -> SIMD3<Float> {
        switch kind {
        case kLookupTable:
            return SIMD3<Float>(entry(lut, index(c.x), 0), entry(lut, index(c.y), 1), entry(lut, index(c.z), 2))

        case kBrightnessContrast:
            // Contrast then brightness, clamped once at the end — see `Effect.BrightnessContrast`.
            let contrasted = c * params.contrast + (0.5 - 0.5 * params.contrast)
            return contrasted * params.brightness

        case kHSVShift:
            // TODO (60) — Hue Colorize. `hueTurns`/`saturation` stop being a shift on the pixel's own
            // HSB and become the constant hue/saturation every pixel is pushed toward; `value` stays
            // a multiplier, but on the pixel's own `Lum` rather than on its own `V` — solved back
            // through `V` so the picture keeps its own light and dark. See `Effect.HSVShift.colorize`
            // for the reason (a naive `hsb.v * value` cannot reach a mid pixel's `Lum` at every hue
            // once saturation is past about a half) and `Composite.metal`'s mirror of this branch.
            if params.colorModel == 1 {
                // TODO 19 — HSL. Hue and saturation read as for HSV; the third knob moves the pixel's
                // own HSL lightness toward black (below 1) or white (above 1). Colorize takes the
                // hue and saturation as absolutes and keeps that lightness.
                let hsl = ColorMath.rgbToHSL(r: Double(c.x), g: Double(c.y), b: Double(c.z))
                let amount = Double(params.value)
                let l = min(max(amount <= 1 ? hsl.l * amount : hsl.l + (1 - hsl.l) * (amount - 1), 0), 1)
                let rgb: (r: Double, g: Double, b: Double)
                if params.isColorize != 0 {
                    rgb = ColorMath.hslToRGB(h: Double(params.hueTurns), s: min(max(Double(params.saturation), 0), 1), l: l)
                } else {
                    rgb = ColorMath.hslToRGB(h: hsl.h + Double(params.hueTurns),
                                             s: min(max(hsl.s * Double(params.saturation), 0), 1), l: l)
                }
                return SIMD3<Float>(Float(rgb.r), Float(rgb.g), Float(rgb.b))
            }
            if params.isColorize != 0 {
                let hue = Double(params.hueTurns)
                let sat = min(max(Double(params.saturation), 0), 1)
                let targetLum = min(max(Double(luminance(c)) * Double(params.value), 0), 1)
                let full = ColorMath.hsbToRGB(h: hue, s: sat, v: 1)
                // `k` is this hue/saturation's own `Lum` at full brightness — the ceiling `V` can
                // reach. Solving `v = targetLum / k` and clamping is what turns "keep the lightness"
                // into a number: exact whenever the target is inside the ceiling, and held at the
                // ceiling (never above, never below) on the rest, which is a gamut limit rather than
                // an approximation this kernel could tighten.
                let k = Double(luminance(SIMD3<Float>(Float(full.r), Float(full.g), Float(full.b))))
                let v = k > 0 ? min(max(targetLum / k, 0), 1) : 0
                let rgb = ColorMath.hsbToRGB(h: hue, s: sat, v: v)
                return SIMD3<Float>(Float(rgb.r), Float(rgb.g), Float(rgb.b))
            }
            let hsb = ColorMath.rgbToHSB(r: Double(c.x), g: Double(c.y), b: Double(c.z))
            let saturation = min(max(hsb.s * Double(params.saturation), 0), 1)
            let value = min(max(hsb.v * Double(params.value), 0), 1)
            let rgb = ColorMath.hsbToRGB(h: hsb.h + Double(params.hueTurns), s: saturation, v: value)
            return SIMD3<Float>(Float(rgb.r), Float(rgb.g), Float(rgb.b))

        case kGradientMap:
            let stop = index(luminance(c))
            let mapped = SIMD3<Float>(entry(lut, stop, 0), entry(lut, stop, 1), entry(lut, stop, 2))
            return c + (mapped - c) * params.mix

        case kPosterize:
            let steps = max(params.levels - 1, 1)
            let dither = 0.5 + params.screenStrength * (screen(params.screen, x: x, y: y) - 0.5)
            return SIMD3<Float>((c.x * steps + dither).rounded(.down) / steps,
                                (c.y * steps + dither).rounded(.down) / steps,
                                (c.z * steps + dither).rounded(.down) / steps)

        case kNoise:
            let deviation = params.isMonochrome != 0
                ? SIMD3<Float>(repeating: (noiseValue(x, y, params.seed, 0) - 0.5) * 2 * params.amount)
                : SIMD3<Float>((noiseValue(x, y, params.seed, 0) - 0.5) * 2 * params.amount,
                               (noiseValue(x, y, params.seed, 1) - 0.5) * 2 * params.amount,
                               (noiseValue(x, y, params.seed, 2) - 0.5) * 2 * params.amount)
            return c + deviation

        case kRecolor:
            return recolorPixel(c, params: params, entries: recolor)

        case kColorWheels:
            return colorWheelsPixel(c, params: params)

        case kGuide:
            return guidePixel(c, params: params, x: x, y: y)

        default:
            return c
        }
    }

    /// **The Guide, one pixel** — TODO (88), `Effect.Guide`'s doc is the specification and this its
    /// transcription; `guideChannels` in `Composite.metal` is the other one. `x, y` is the pixel's
    /// index in the *frame* (the wrapper adds the strip's origin), and every family below is laid
    /// out on that index: a line's coverage is the tent `saturate(lineWidth/2 + ½ − d)` on the
    /// distance `d` to the family's nearest line, the families combine by `max`, and the line's
    /// colour is mixed into the pixel's own by `opacity · coverage`. Alpha is the wrapper's, untouched.
    private static func guidePixel(_ c: SIMD3<Float>, params: EffectParams, x: Int, y: Int) -> SIMD3<Float> {
        let q = SIMD2<Float>(Float(x), Float(y))
        let half = params.guideLineWidth / 2 + 0.5
        func coverage(_ distance: Float) -> Float {
            params.guideLineWidth > 0 ? min(max(half - distance, 0), 1) : 0
        }
        // The distance from `v` to the nearest multiple of `spacing`, folded — `v − ⌊v/s⌋·s` and
        // then the shorter way round, written the same way on both backends so a negative `v`
        // (a slanted family's dot product) folds identically.
        func nearest(_ v: Float, _ spacing: Float) -> Float {
            let m = v - (v / spacing).rounded(.down) * spacing
            return min(m, spacing - m)
        }
        var cover: Float = 0
        switch params.guideMode {
        case kGuideGrid:
            let s = params.guideSpacing
            cover = max(coverage(nearest(q.x, s)), coverage(nearest(q.y, s)))
            if params.guideSubdivisionDivisor > 1 {
                let minor = s / params.guideSubdivisionDivisor
                cover = max(cover, 0.5 * max(coverage(nearest(q.x, minor)), coverage(nearest(q.y, minor))))
            }
        case kGuideIsometric:
            let s = params.guideSpacing
            let a = params.guideAngle
            let rising = SIMD2<Float>(-sin(a), cos(a)), falling = SIMD2<Float>(sin(a), cos(a))
            cover = max(coverage(nearest(q.x, s)),
                        max(coverage(nearest(rising.x * q.x + rising.y * q.y, s)),
                            coverage(nearest(falling.x * q.x + falling.y * q.y, s))))
        case kGuidePerspective:
            let frame = SIMD2<Float>(Float(params.frameWidth), Float(params.frameHeight))
            cover = coverage(abs(q.y - params.guideHorizon * frame.y))
            let points = [SIMD2<Float>(params.guideVanishing1X, params.guideVanishing1Y),
                          SIMD2<Float>(params.guideVanishing2X, params.guideVanishing2Y)]
            for point in points.prefix(Int(params.guideVanishingCount)) {
                let d = q - point * frame
                let r = (d.x * d.x + d.y * d.y).squareRoot()
                guard r > 0 else { cover = 1; continue }
                let turn = nearest(atan2(d.y, d.x), params.guidePitch)
                cover = max(cover, coverage(r * sin(turn)))
            }
        default:
            break
        }
        let amount = params.mix * cover
        let colour = SIMD3<Float>(params.colorR, params.colorG, params.colorB)
        return c + (colour - c) * amount
    }

    /// **Colour Wheels, one pixel** — `Effect.ColorWheels`' doc is the specification and this is its
    /// transcription; `colorWheelsChannels` in `Composite.metal` is the other one.
    ///
    /// The pixel goes to Oklab **once**, in `Double` through `ColorMath` (the recolour's own reason:
    /// this side is the reference the shader's float transcription is measured against). Its `L`
    /// picks the three range weights through `Effect.ColorWheels.rangeWeights` — the one statement
    /// of the shape — and the twelve resolved offsets in `params` are summed under them, Global at
    /// weight 1. **A summed offset of exactly zero returns the pixel it was handed**, so a wheel at
    /// rest, a wheel at strength 0 and a range whose weight is 0 at this lightness are each the
    /// identity byte for byte rather than a Double round trip that happens to land; the same test is
    /// in the shader, which is what makes "leaves a highlight alone" exact on both backends.
    private static func colorWheelsPixel(_ c: SIMD3<Float>, params: EffectParams) -> SIMD3<Float> {
        let lab = ColorMath.rgbToOklab(r: Double(c.x), g: Double(c.y), b: Double(c.z))
        let w = Effect.ColorWheels.rangeWeights(L: lab.L)
        let dL = w.shadows * Double(params.wheelShadowsL) + w.midtones * Double(params.wheelMidtonesL)
            + w.highlights * Double(params.wheelHighlightsL) + Double(params.wheelGlobalL)
        let dA = w.shadows * Double(params.wheelShadowsA) + w.midtones * Double(params.wheelMidtonesA)
            + w.highlights * Double(params.wheelHighlightsA) + Double(params.wheelGlobalA)
        let dB = w.shadows * Double(params.wheelShadowsB) + w.midtones * Double(params.wheelMidtonesB)
            + w.highlights * Double(params.wheelHighlightsB) + Double(params.wheelGlobalB)
        guard dL != 0 || dA != 0 || dB != 0 else { return c }
        let rgb = ColorMath.oklabToRGB(L: min(max(lab.L + dL, 0), 1), a: lab.a + dA, b: lab.b + dB)
        return SIMD3<Float>(Float(rgb.r), Float(rgb.g), Float(rgb.b))
    }

    /// **Recolour, one pixel** — `RecolorTableEntry`'s doc is the specification and this is its
    /// transcription; `recolorChannels` in `Composite.metal` is the other one.
    ///
    /// The pixel is converted to Oklab **once**, in `Double` through `ColorMath` — the conversion
    /// the gradient map's table is built with, so this side is the reference the shader's float
    /// transcription is measured against, exactly as HSV's is. The entries arrive already converted.
    ///
    /// `remaining` is the weight no entry has claimed yet, and it is what makes list order the
    /// whole of "first match wins": an entry can only take what the entries above it left. Under
    /// `preserveShading` the replacement is the target colour at the *pixel's* lightness offset from
    /// the matched centre, clamped to Oklab's `L ∈ [0, 1]`; otherwise it is the flat target.
    private static func recolorPixel(_ c: SIMD3<Float>, params: EffectParams,
                                     entries: [RecolorTableEntry]) -> SIMD3<Float> {
        let count = min(Int(params.recolorEntryCount), entries.count)
        guard count > 0 else { return c }
        let lab = ColorMath.rgbToOklab(r: Double(c.x), g: Double(c.y), b: Double(c.z))
        let pixel = SIMD3<Float>(Float(lab.L), Float(lab.a), Float(lab.b))
        let preserveShading = params.preserveShading != 0

        var remaining: Float = 1
        var claimed = SIMD3<Float>(repeating: 0)
        for entry in entries.prefix(count) where remaining > 0 {
            let from = SIMD3<Float>(entry.fromL, entry.fromA, entry.fromB)
            let distance = ((pixel - from) * (pixel - from)).sum().squareRoot()
            let weight = RecolorTableEntry.weight(distance: distance,
                                                  tolerance: entry.tolerance, inner: entry.inner)
            guard weight > 0 else { continue }
            let take = weight * remaining
            let replacement: SIMD3<Float>
            if preserveShading {
                let lightness = min(max(entry.toL + (pixel.x - entry.fromL), 0), 1)
                let rgb = ColorMath.oklabToRGB(L: Double(lightness), a: Double(entry.toA),
                                               b: Double(entry.toB))
                replacement = SIMD3<Float>(Float(rgb.r), Float(rgb.g), Float(rgb.b))
            } else {
                replacement = SIMD3<Float>(entry.toRed, entry.toGreen, entry.toBlue)
            }
            claimed += replacement * take
            remaining -= take
        }
        return claimed + c * remaining
    }

    /// W3C Compositing and Blending Level 1's `Lum`, which `Compositor.swift` and `Composite.metal`
    /// both already state — see `Effect.GradientMap` for why the gradient is indexed by this and not by
    /// some other brightness.
    private static func luminance(_ c: SIMD3<Float>) -> Float { 0.3 * c.x + 0.59 * c.y + 0.11 * c.z }

    /// The table index for one channel value. `floor(v * 255 + 0.5)` rather than any of Swift's
    /// rounding rules, because half-up is the one expression that can be written identically in both
    /// languages — Metal's `round` is half-away-from-zero and Swift's default is half-to-even, and a
    /// table lookup that disagreed by one index would step by however steep the curve is there rather
    /// than by a channel step.
    private static func index(_ value: Float) -> Int {
        Int(min(max(value, 0), 1) * 255 + 0.5)
    }

    private static func entry(_ lut: [UInt8], _ index: Int, _ channel: Int) -> Float {
        Float(lut[min(max(index, 0), 255) * 4 + channel]) / 255
    }

    /// The screen's value at one pixel, in `[0, 1)` and averaging 0.5 — see `Effect.Posterize` for why
    /// the mean matters (it is what makes `screenStrength == 0` exactly plain rounding).
    private static func screen(_ kind: UInt32, x: Int, y: Int) -> Float {
        let cell = (y & 3) * 4 + (x & 3)
        switch kind {
        case 1:  return (Float(bayer4[cell]) + 0.5) / 16
        case 2:  return (Float(clustered4[cell]) + 0.5) / 16
        default: return 0.5
        }
    }

    /// The standard 4×4 Bayer (recursive dispersed-dot) matrix.
    private static let bayer4: [Int] = [
         0,  8,  2, 10,
        12,  4, 14,  6,
         3, 11,  1,  9,
        15,  7, 13,  5,
    ]

    /// The classic 4×4 clustered-dot screen: the thresholds spiral outward from one cell, so growing
    /// coverage grows a dot rather than scattering pixels. That clustering is the whole difference
    /// between a halftone and a dither.
    private static let clustered4: [Int] = [
        12,  5,  6, 13,
         4,  0,  1,  7,
        11,  3,  2,  8,
        15, 10,  9, 14,
    ]

    /// A hash of position and seed, in `[0, 1)`.
    ///
    /// **Integer arithmetic, then a 24-bit truncation, and both halves are load-bearing.** Metal's
    /// `uint` wraps by definition and Swift's `&*`/`&+` are the same operation, so the mix below is
    /// bit-identical across the two languages where a float-based hash (`fract(sin(dot(…)) * 43758.5)`,
    /// the usual shader idiom) would depend on `sin`'s last bit and on whether fast math rewrote the
    /// multiply. Truncating to the top 24 bits before the conversion keeps the result exactly
    /// representable in `Float`, so neither side has a rounding decision to make either.
    private static func noiseValue(_ x: Int, _ y: Int, _ seed: UInt32, _ salt: UInt32) -> Float {
        var h = UInt32(truncatingIfNeeded: x) &* 374_761_393
        h = h &+ UInt32(truncatingIfNeeded: y) &* 668_265_263
        h = h &+ seed &* 2_246_822_519 &+ salt &* 3_266_489_917
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h >> 8) / 16_777_216
    }

    // MARK: - The one gather effect

    /// Red sampled at `+offset`, blue at `-offset`, green where it is, each unpremultiplied by the
    /// alpha it was sampled with and the triple re-premultiplied by the alpha at the pixel itself.
    ///
    /// That last part is what keeps the contract: the shape of the artwork is the green channel's
    /// alpha, so the fringe appears in colour and never in coverage. Where a displaced sample lands on
    /// transparency its channel contributes nothing, which is the dark fringe real lateral aberration
    /// shows at a hard edge.
    private static func chromaticAberration(_ bytes: [UInt8], params: EffectParams,
                                            width: Int, height: Int) -> [UInt8] {
        var result = bytes
        let offset = SIMD2<Float>(params.offsetX, params.offsetY)
        for y in 0..<height {
            for x in 0..<width {
                let position = SIMD2<Float>(Float(x), Float(y))
                let centre = sample(bytes, position, width: width, height: height)
                let alpha = centre.w
                let pixel = (x + y * width) * 4
                guard alpha > 0 else {
                    for channel in 0..<4 { result[pixel + channel] = 0 }
                    continue
                }
                let shiftedRed = sample(bytes, position + offset, width: width, height: height)
                let shiftedBlue = sample(bytes, position - offset, width: width, height: height)
                let colour = clamp(SIMD3<Float>(shiftedRed.w > 0 ? shiftedRed.x / shiftedRed.w : 0,
                                                centre.y / alpha,
                                                shiftedBlue.w > 0 ? shiftedBlue.z / shiftedBlue.w : 0))
                for channel in 0..<3 { result[pixel + channel] = quantize(colour[channel] * alpha) }
                result[pixel + 3] = quantize(alpha)
            }
        }
        return result
    }

    // MARK: - The computer screen

    /// **Computer Screen, one pixel** — `Effect.CRTScreen`'s doc is the specification and this is its
    /// transcription; `crtScreen` in `Composite.metal` is the other one, and the two are held to a
    /// channel step by `CRTScreenEffectLogicTests`.
    ///
    /// The order is the order light takes through a monitor, read backwards from the eye:
    /// 1. **Where on the tube this pixel is** — the *frame* coordinate (`originX/originY` plus the
    ///    local one, a strip being a window onto the frame), normalised to `n ∈ [−1, 1]²` about the
    ///    frame's centre, which is why `frameWidth/frameHeight` had to exist.
    /// 2. **Curvature** bends it to the source position `w = n · (1 + k·n.yx²)`. Outside the unit
    ///    square there is no picture, and the pixel is transparent — the one place this effect
    ///    reshapes coverage.
    /// 3. **Three taps**: green at `w`, red `aberration · w` pixels outward and blue the same inward,
    ///    each unpremultiplied by the alpha it was sampled with and the triple re-premultiplied by the
    ///    green tap's alpha — `chromaticAberration`'s convention, so the fringe is in colour and never
    ///    in coverage.
    /// 4. **Scanlines and the RGB mask** on the *picture's* rows and columns — `q`, the warped frame
    ///    coordinate — so they bend with the tube like the phosphor they stand for; the **vignette** on
    ///    the unwarped `n`, because it is the room's light on the glass and not the picture.
    ///
    /// **Every profile is a tent rather than a step**, and that is a parity decision, not a taste.
    /// Which row is "the dark one" is `fmod` of a float the two backends compute a last bit apart
    /// under curvature; a step there is a whole row's darkening on one pixel and a tent is two ulps.
    /// On integer pixel centres with no curvature the tents are exactly 0 and 1 — one dark row in
    /// every `period`, one full channel per column — which is what the row-and-column tests pin.
    private static func crtScreen(_ bytes: [UInt8], params: EffectParams, width: Int, height: Int) -> [UInt8] {
        var result = bytes
        let frame = SIMD2<Float>(Float(params.frameWidth), Float(params.frameHeight))
        let origin = SIMD2<Float>(Float(params.originX), Float(params.originY))
        let k = params.curvature
        for y in 0..<height {
            for x in 0..<width {
                let pixel = (x + y * width) * 4
                // 1.
                let centre = SIMD2<Float>(Float(x), Float(y)) + origin + 0.5
                let n = centre / frame * 2 - 1
                // 2.
                let w = n * (1 + k * SIMD2<Float>(n.y * n.y, n.x * n.x))
                guard abs(w.x) <= 1, abs(w.y) <= 1 else {
                    for channel in 0..<4 { result[pixel + channel] = 0 }
                    continue
                }
                let q = (w * 0.5 + 0.5) * frame
                // `sample`'s coordinate is texel-centred (`position == gid` reads texel `gid`), so
                // the half-pixel that made `centre` comes back off, and the strip's offset with it.
                let position = q - 0.5 - origin
                // 3.
                let green = sample(bytes, position, width: width, height: height)
                let alpha = green.w
                guard alpha > 0 else {
                    for channel in 0..<4 { result[pixel + channel] = 0 }
                    continue
                }
                let fringe = w * params.aberration
                let red = sample(bytes, position + fringe, width: width, height: height)
                let blue = sample(bytes, position - fringe, width: width, height: height)
                var colour = clamp(SIMD3<Float>(red.w > 0 ? red.x / red.w : 0,
                                                green.y / alpha,
                                                blue.w > 0 ? blue.z / blue.w : 0))
                // 4.
                colour *= crtScanline(q.y, params) * crtVignette(n, params)
                colour *= crtMask(q.x, params)
                for channel in 0..<3 { result[pixel + channel] = quantize(clamp(colour)[channel] * alpha) }
                result[pixel + 3] = quantize(alpha)
            }
        }
        return result
    }

    /// One dark row in every `scanlinePeriod`: a tent one pixel wide centred on the last row of each
    /// period — `fmod(y, period)` at `period − 0.5` — so a row's pixel centre reads exactly 1 there
    /// and exactly 0 on every other row. `y` is the warped frame row, `q.y`, never negative.
    private static func crtScanline(_ y: Float, _ params: EffectParams) -> Float {
        let period = params.scanlinePeriod
        let d = fmod(y, period)
        let tent = 1 - min(abs(d - (period - 0.5)), 0.5) * 2
        return 1 - params.scanlines * tent
    }

    /// The RGB grille: a three-column repeat where column `c` passes channel `c` in full and the
    /// other two at `1 − apertureMask`. Each channel's weight is a tent centred on its own column
    /// (`c + 0.5` in `fmod(x, 3)`), one column wide, wrapped — so a pixel centre reads 1 in its
    /// column and 0 in the other two.
    private static func crtMask(_ x: Float, _ params: EffectParams) -> SIMD3<Float> {
        let phase = fmod(x, 3)
        func weight(_ column: Float) -> Float {
            let distance = abs(phase - (column + 0.5))
            return 1 - min(min(distance, 3 - distance), 1)
        }
        let off = params.apertureMask
        return SIMD3<Float>(1 - off * (1 - weight(0)), 1 - off * (1 - weight(1)), 1 - off * (1 - weight(2)))
    }

    /// `1 − vignette · smoothstep(|n|² / 2)`: flat at the centre, full at the corners, half at the
    /// middle of an edge.
    private static func crtVignette(_ n: SIMD2<Float>, _ params: EffectParams) -> Float {
        let r = min(max((n.x * n.x + n.y * n.y) * 0.5, 0), 1)
        return 1 - params.vignette * (r * r * (3 - 2 * r))
    }

    // MARK: - Duplicate offset

    /// **The copy, gathered through the box's inverse** — Duplicate Offset's first pass, and the
    /// transcription of `Effect.duplicateSource` (Effect.swift) that `duplicateResample` in
    /// `Composite.metal` also is. For each destination pixel: its centre in the *frame* (a strip is a
    /// window, so the origin is added and a half), the inverse map about the frame's centre, and a
    /// bilinear tap that is **transparent** outside the buffer rather than clamped — a copy slid past
    /// the edge has nothing there, and a clamped tap would smear the edge column across the whole
    /// displaced region. The whole premultiplied texel is carried so the pass is a picture of the copy;
    /// the combine reads only its alpha.
    private static func duplicateResample(_ bytes: [UInt8], params: EffectParams,
                                          width: Int, height: Int) -> [UInt8] {
        var result = bytes
        let frame = SIMD2<Float>(Float(params.frameWidth), Float(params.frameHeight))
        let origin = SIMD2<Float>(Float(params.originX), Float(params.originY))
        let centre = frame * 0.5
        let offset = SIMD2<Float>(params.offsetX, params.offsetY)
        let inverseScale = SIMD2<Float>(params.dupInverseScaleX, params.dupInverseScaleY)
        for y in 0..<height {
            for x in 0..<width {
                let p = SIMD2<Float>(Float(x), Float(y)) + origin + 0.5
                let q = p - centre - offset
                let turned = SIMD2<Float>(params.dupCos * q.x + params.dupSin * q.y,
                                          -params.dupSin * q.x + params.dupCos * q.y)
                let source = centre + turned * inverseScale
                // Texel-centred, so the half-pixel comes back off, and the strip's offset with it.
                let texel = sampleTransparent(bytes, source - 0.5 - origin, width: width, height: height)
                let pixel = (x + y * width) * 4
                for channel in 0..<4 { result[pixel + channel] = quantize(texel[channel]) }
            }
        }
        return result
    }

    /// **The colour, blended onto the original where the region is** — Duplicate Offset's second
    /// pass, `duplicateCombine` in `Composite.metal`'s twin. `original` is the effect's own input and
    /// `bytes` the first pass. The region's share of the pixel's coverage is correlated, not a product
    /// (`Effect.DuplicateOffset`'s doc says why): rim is `max(oa − da, 0) / oa`, intersection
    /// `min(oa, da) / oa`. The blend is `BlendMode.blendUnpremultiplied` — the twenty-five formulas
    /// `CoreGraphicsCompositor` hand-rolls, completed for the seven it used to reach only through
    /// `CGBlendMode` — on the unpremultiplied original and the flat colour, mixed back by `mix` times
    /// that share. **The alpha byte is copied through**, not requantized: the effect never paints
    /// outside the drawing, and `testNoEffectChangesAlpha` reads it byte for byte.
    private static func duplicateCombine(_ bytes: [UInt8], original: [UInt8], params: EffectParams,
                                         width: Int, height: Int) -> [UInt8] {
        var result = bytes
        let mode = BlendMode.allCases.first { $0.compositedMode.shaderCode == params.dupBlendMode
                                              && $0.compositedMode == $0 } ?? .normal
        let colour = SIMD3<Float>(params.colorR, params.colorG, params.colorB)
        let isRim = params.dupRegion == 0
        for y in 0..<height {
            for x in 0..<width {
                let pixel = (x + y * width) * 4
                let oa = Float(original[pixel + 3]) / 255
                guard oa > 0 else {
                    for channel in 0..<4 { result[pixel + channel] = 0 }
                    continue
                }
                let da = Float(bytes[pixel + 3]) / 255
                let share = isRim ? max(oa - da, 0) / oa : min(oa, da) / oa
                let amount = params.mix * min(max(share, 0), 1)
                let cb = clamp(SIMD3<Float>(Float(original[pixel]), Float(original[pixel + 1]),
                                            Float(original[pixel + 2])) / 255 / oa)
                let blended = mode.blendUnpremultiplied(backdrop: cb, source: colour)
                let mixed = cb + (blended - cb) * amount
                for channel in 0..<3 { result[pixel + channel] = quantize(clamp(mixed)[channel] * oa) }
                result[pixel + 3] = original[pixel + 3]
            }
        }
        return result
    }

    // MARK: - Glare

    /// **Every streak direction, gathered from the bright pass and summed** — TODO (63), `Effect.
    /// Glare`'s point 3: the multi-pass contract hands a pass only its predecessor and the effect's
    /// unchanged original, never a *named* earlier pass, so `N` directions cannot be `N` chained
    /// blur-kind passes without each one blurring the direction before it instead of the shared bright
    /// texture. One dispatch instead: the centre tap is read once, and each of `glareStreakCount`
    /// directions contributes its own forward/backward taps, weighted by `weights` (the fade decay) —
    /// `blur1D`'s own loop, run `count` times into one running sum rather than once into a fresh pass.
    /// `duplicateCombine` in `Composite.metal` is this function's twin.
    private static func glareStreaks(_ bytes: [UInt8], params: EffectParams, weights: [Float],
                                     width: Int, height: Int) -> [UInt8] {
        let taps = min(Int(params.taps), max(weights.count - 1, 0))
        let count = Int(params.glareStreakCount)
        var result = bytes
        for y in 0..<height {
            for x in 0..<width {
                let position = SIMD2<Float>(Float(x), Float(y))
                var sum = texel(bytes, x, y, width: width, height: height) * weights[0]
                if taps > 0 && count > 0 {
                    for i in 0..<count {
                        let angle = Double(params.glareAngle) + Double(i) * Double(params.glareAngleStep)
                        let step = SIMD2<Float>(Float(cos(angle)), Float(sin(angle)))
                        for tap in 1...taps {
                            let delta = step * Float(tap)
                            let forward = sample(bytes, position + delta, width: width, height: height)
                            let backward = sample(bytes, position - delta, width: width, height: height)
                            sum += (forward + backward) * weights[tap]
                        }
                    }
                }
                let pixel = (x + y * width) * 4
                for channel in 0..<4 { result[pixel + channel] = quantize(sum[channel]) }
            }
        }
        return result
    }

    /// **The lens blur's gather, either pass** — TODO (74), `Effect.LensBlur`'s rulings 1 and 2
    /// transcribed, and `lensBlur` in `Composite.metal` is this function's twin. `offsets` is both
    /// sample sets `Effect.lensBlurSampleOffsets` resolved (`(dx, dy)` pairs, pixels), `sampleBase`
    /// where this pass's begins and `taps` how many of them are live — 0 at a zero radius, which is
    /// the identity exactly. Each sample is a bilinear clamp-to-edge tap on the premultiplied texel,
    /// weighted `1 + boost · saturate((Lum − threshold) / (1 − threshold))` on its own premultiplied
    /// brightness — so a transparent sample weighs 1 and contributes nothing, and a highlight
    /// outweighs the dark round it (the fill pass carries `amount` 0 and weighs nothing) — and the
    /// pixel is the weighted mean. A convex combination, so `rgb ≤ a` survives with nothing to
    /// re-impose.
    private static func lensBlur(_ bytes: [UInt8], params: EffectParams, offsets: [Float],
                                 width: Int, height: Int) -> [UInt8] {
        let base = Int(params.sampleBase)
        let samples = min(Int(params.taps), max(offsets.count / 2 - base, 0))
        guard samples > 0 else { return bytes }
        let span = max(1 - params.threshold, 1e-4)
        var result = bytes
        for y in 0..<height {
            for x in 0..<width {
                let position = SIMD2<Float>(Float(x), Float(y))
                var sum = SIMD4<Float>(repeating: 0)
                var total: Float = 0
                for i in 0..<samples {
                    let offset = SIMD2<Float>(offsets[2 * (base + i)], offsets[2 * (base + i) + 1])
                    let s = sample(bytes, position + offset, width: width, height: height)
                    let brightness = luminance(SIMD3<Float>(s.x, s.y, s.z))
                    let w = 1 + params.amount * min(max((brightness - params.threshold) / span, 0), 1)
                    sum += s * w
                    total += w
                }
                let mean = sum / total
                let pixel = (x + y * width) * 4
                for channel in 0..<4 { result[pixel + channel] = quantize(mean[channel]) }
            }
        }
        return result
    }

    /// Bilinear, **transparent** outside the buffer, on premultiplied values — `sampleBilinear\
    /// Transparent` in `Composite.metal`, transcribed: a tap whose four texels are all outside reads
    /// zero, one straddling the edge reads the inside texels weighted and zero for the rest.
    private static func sampleTransparent(_ bytes: [UInt8], _ position: SIMD2<Float>,
                                          width: Int, height: Int) -> SIMD4<Float> {
        // Reject in Float before floor/Int; positive bounds reject NaN too. Between -1 and 0 a
        // fractional tap still reaches the first texel, as one below width reaches the last.
        guard position.x > -1, position.x < Float(width),
              position.y > -1, position.y < Float(height) else { return SIMD4<Float>(repeating: 0) }
        let base = SIMD2<Float>(position.x.rounded(.down), position.y.rounded(.down))
        let fraction = position - base
        let x0 = Int(base.x), y0 = Int(base.y)
        func texelOrClear(_ x: Int, _ y: Int) -> SIMD4<Float> {
            guard x >= 0, x < width, y >= 0, y < height else { return SIMD4<Float>(repeating: 0) }
            return texel(bytes, x, y, width: width, height: height)
        }
        let c00 = texelOrClear(x0, y0), c10 = texelOrClear(x0 + 1, y0)
        let c01 = texelOrClear(x0, y0 + 1), c11 = texelOrClear(x0 + 1, y0 + 1)
        let top = c00 + (c10 - c00) * fraction.x
        let bottom = c01 + (c11 - c01) * fraction.x
        return top + (bottom - top) * fraction.y
    }

    /// Bilinear, clamp-to-edge, on premultiplied values — see `Effect.ChromaticAberration` for why the
    /// interpolation is premultiplied and not unpremultiplied.
    private static func sample(_ bytes: [UInt8], _ position: SIMD2<Float>,
                               width: Int, height: Int) -> SIMD4<Float> {
        // Outside taps already read the same edge texel. Resolve that edge before integer
        // conversion so distant saved displacements cannot exceed Int's domain.
        let clamped = SIMD2<Float>(min(max(position.x, 0), Float(width - 1)),
                                   min(max(position.y, 0), Float(height - 1)))
        let base = SIMD2<Float>(clamped.x.rounded(.down), clamped.y.rounded(.down))
        let fraction = clamped - base
        let x0 = Int(base.x), y0 = Int(base.y)
        let c00 = texel(bytes, x0, y0, width: width, height: height)
        let c10 = texel(bytes, x0 + 1, y0, width: width, height: height)
        let c01 = texel(bytes, x0, y0 + 1, width: width, height: height)
        let c11 = texel(bytes, x0 + 1, y0 + 1, width: width, height: height)
        let top = c00 + (c10 - c00) * fraction.x
        let bottom = c01 + (c11 - c01) * fraction.x
        return top + (bottom - top) * fraction.y
    }

    private static func texel(_ bytes: [UInt8], _ x: Int, _ y: Int, width: Int, height: Int) -> SIMD4<Float> {
        let cx = min(max(x, 0), width - 1), cy = min(max(y, 0), height - 1)
        let pixel = (cx + cy * width) * 4
        return SIMD4<Float>(Float(bytes[pixel]), Float(bytes[pixel + 1]),
                            Float(bytes[pixel + 2]), Float(bytes[pixel + 3])) / 255
    }

    // MARK: - The multi-pass kernels

    /// One separable pass: a weighted sum of `2 * taps + 1` samples along `(offsetX, offsetY)`.
    ///
    /// **Premultiplied throughout, and never unpremultiplied.** Convolution is a weighted average, and
    /// averaging premultiplied values is the only form of it that is correct across an alpha edge — the
    /// same argument `chromaticAberration` makes about its bilinear tap, applied to every tap here.
    /// Because the weights are non-negative and sum to 1, the result of a valid premultiplied input is
    /// still valid (`rgb <= a` survives a convex combination), so there is nothing to re-impose
    /// afterwards.
    ///
    /// **The step is checked once for whether it lands on the pixel grid**, which the Gaussian's two
    /// axis-aligned passes always do and a directional blur's angle generally does not. On-grid taps
    /// read one texel; off-grid taps interpolate four. The check is uniform across the buffer — it is a
    /// property of the parameters, not of the pixel — so it costs nothing and saves the common case
    /// four reads a tap.
    private static func blur1D(_ bytes: [UInt8], params: EffectParams, weights: [Float],
                               width: Int, height: Int) -> [UInt8] {
        let taps = min(Int(params.taps), weights.count - 1)
        guard taps > 0 else { return bytes }

        let step = SIMD2<Float>(params.offsetX, params.offsetY)
        let onGrid = step.x == step.x.rounded() && step.y == step.y.rounded()
        var result = bytes
        for y in 0..<height {
            for x in 0..<width {
                let position = SIMD2<Float>(Float(x), Float(y))
                var sum = texel(bytes, x, y, width: width, height: height) * weights[0]
                for tap in 1...taps {
                    let delta = step * Float(tap)
                    let forward: SIMD4<Float>, backward: SIMD4<Float>
                    if onGrid {
                        let dx = Int(delta.x.rounded()), dy = Int(delta.y.rounded())
                        forward = texel(bytes, x + dx, y + dy, width: width, height: height)
                        backward = texel(bytes, x - dx, y - dy, width: width, height: height)
                    } else {
                        forward = sample(bytes, position + delta, width: width, height: height)
                        backward = sample(bytes, position - delta, width: width, height: height)
                    }
                    sum += (forward + backward) * weights[tap]
                }
                let pixel = (x + y * width) * 4
                for channel in 0..<4 { result[pixel + channel] = quantize(sum[channel]) }
            }
        }
        return result
    }

    /// Bloom's bright pass: the whole premultiplied texel scaled by how far its `Lum` sits above the
    /// threshold.
    ///
    /// Scaling the premultiplied vector — rather than the colour — is what puts the brightness into
    /// *coverage*, so the blur that follows spreads a dim pixel less than a bright one without either
    /// kernel knowing that is what it is doing. `Lum` is read from the unpremultiplied colour, because
    /// "how bright is this pixel" is a question about its colour and not about how much of it is there.
    private static func bloomThreshold(_ bytes: [UInt8], params: EffectParams,
                                       width: Int, height: Int) -> [UInt8] {
        let span = max(1 - params.threshold, 1e-4)
        var result = bytes
        for y in 0..<height {
            for x in 0..<width {
                let pixel = (x + y * width) * 4
                let source = texel(bytes, x, y, width: width, height: height)
                guard source.w > 0 else {
                    for channel in 0..<4 { result[pixel + channel] = 0 }
                    continue
                }
                let colour = clamp(SIMD3<Float>(source.x, source.y, source.z) / source.w)
                let weight = min(max((luminance(colour) - params.threshold) / span, 0), 1)
                for channel in 0..<4 { result[pixel + channel] = quantize(source[channel] * weight) }
            }
        }
        return result
    }

    /// Bloom's combine: the original image plus the blurred bright pass, additively, in premultiplied
    /// space.
    ///
    /// `rgb` is re-clamped against the summed alpha afterwards. Addition can push a channel above the
    /// coverage that carries it, which is not a representable premultiplied colour and would surface
    /// much later as an unpremultiply above 1 in whatever read the texture next.
    ///
    /// **TODO (60) — the glow is tinted before it is scaled by `intensity` and added.** `colorR/G/B`
    /// ride the same trailing scalars `outline` binds its stroke colour to (`EffectParams`'s own doc:
    /// appended at the end so a new field cannot shift another effect's), safe because bloom's combine
    /// and outline's one pass never run in the same dispatch. Only `rgb` is tinted — `glow.w` (coverage)
    /// is untouched by colour, which is `Bloom.color`'s alpha-is-ignored rule paid out here: a glow's
    /// *reach* is `intensity`'s question, tint only recolours what was already going to glow. White
    /// `(1,1,1)` multiplies every channel by 1, which is why an untinted bloom is unchanged by this.
    private static func bloomCombine(_ bytes: [UInt8], original: [UInt8], params: EffectParams,
                                     width: Int, height: Int) -> [UInt8] {
        var result = bytes
        let tint = SIMD3<Float>(params.colorR, params.colorG, params.colorB)
        for y in 0..<height {
            for x in 0..<width {
                let base = texel(original, x, y, width: width, height: height)
                let glow = texel(bytes, x, y, width: width, height: height)
                let tintedGlow = SIMD3<Float>(glow.x, glow.y, glow.z) * tint
                let alpha = min(max(base.w + glow.w * params.intensity, 0), 1)
                let pixel = (x + y * width) * 4
                for channel in 0..<3 {
                    let value = min(max(base[channel] + tintedGlow[channel] * params.intensity, 0), 1)
                    result[pixel + channel] = quantize(min(value, alpha))
                }
                result[pixel + 3] = quantize(alpha)
            }
        }
        return result
    }

    /// The 3×3 Sobel gradient magnitude of `Lum`, read on the **premultiplied** texel — never
    /// unpremultiplied, matching `blur1D`'s convention — so a coverage edge and a colour edge are the
    /// same kind of gradient to this kernel. Clamp-to-edge at the border, the same convention every
    /// other gather kernel in this file uses.
    ///
    /// **The alpha is the coverage the kernel was handed** — the Metal twin's doc comment carries the
    /// full account and the report that produced it. In short: the output was `(m, m, m, m)`
    /// unconditionally, so a flat region came out fully transparent whatever the backdrop was, and
    /// EFFECT_BACKDROP.md §2.2's "with an opaque backdrop flat regions become opaque black" was false.
    /// Sobel now writes `src.a` straight back and is an opaque edge map over an opaque image, with
    /// `rgb` clamped to that alpha so the result is a representable premultiplied colour.
    private static func sobel(_ bytes: [UInt8], params: EffectParams, width: Int, height: Int) -> [UInt8] {
        func lum(_ x: Int, _ y: Int) -> Float {
            let t = texel(bytes, x, y, width: width, height: height)
            return 0.3 * t.x + 0.59 * t.y + 0.11 * t.z
        }
        var result = bytes
        for y in 0..<height {
            for x in 0..<width {
                let tl = lum(x - 1, y - 1), tc = lum(x, y - 1), tr = lum(x + 1, y - 1)
                let ml = lum(x - 1, y),                         mr = lum(x + 1, y)
                let bl = lum(x - 1, y + 1), bc = lum(x, y + 1), br = lum(x + 1, y + 1)
                // Gx = [[-1,0,1],[-2,0,2],[-1,0,1]], Gy = [[-1,-2,-1],[0,0,0],[1,2,1]] (y downward).
                let gx = (tr - tl) + 2 * (mr - ml) + (br - bl)
                let gy = (bl + 2 * bc + br) - (tl + 2 * tc + tr)
                let magnitude = (gx * gx + gy * gy).squareRoot()
                let m = min(max(magnitude * params.amount, 0), 1)
                let pixel = (x + y * width) * 4
                let alpha = Float(bytes[pixel + 3]) / 255
                let colour = quantize(min(m, alpha))
                for channel in 0..<3 { result[pixel + channel] = colour }
                result[pixel + 3] = quantize(alpha)
            }
        }
        return result
    }

    /// Sharpen's combine: `original + amount · (original − blur)`, on the full premultiplied vector —
    /// **exactly `bloomCombine`'s shape**, with the blurred pass standing in for bloom's glow and
    /// `amount` for its intensity. Clamped and re-imposed the same way, for the same reason: the
    /// difference can be negative as well as positive, so the sum can overshoot `[0, 1]` in either
    /// direction — the halo — and a violation would otherwise surface much later as an unpremultiply
    /// above 1.
    private static func sharpenCombine(_ bytes: [UInt8], original: [UInt8], params: EffectParams,
                                       width: Int, height: Int) -> [UInt8] {
        var result = bytes
        for y in 0..<height {
            for x in 0..<width {
                let base = texel(original, x, y, width: width, height: height)
                let blurred = texel(bytes, x, y, width: width, height: height)
                let alpha = min(max(base.w + (base.w - blurred.w) * params.amount, 0), 1)
                let pixel = (x + y * width) * 4
                for channel in 0..<3 {
                    let value = min(max(base[channel] + (base[channel] - blurred[channel]) * params.amount, 0), 1)
                    result[pixel + channel] = quantize(min(value, alpha))
                }
                result[pixel + 3] = quantize(alpha)
            }
        }
        return result
    }

    /// Outline, outside mode: a pixel already part of the shape (`alpha > threshold`) is left
    /// byte-for-byte unchanged — the containment rule. A pixel outside it becomes fully opaque
    /// `(colorR, colorG, colorB, 1)` if some in-shape pixel lies within `amount` (the resolved,
    /// fractional width, carried here rather than in `taps` so the Euclidean comparison keeps its
    /// precision) Euclidean pixels away, and is left unchanged otherwise.
    ///
    /// A direct `O((2r+1)²)` search rather than a distance transform — see `Effect.maxOutlineRadius`
    /// for why that cost is bounded separately from a blur's.
    private static func outline(_ bytes: [UInt8], params: EffectParams, width: Int, height: Int) -> [UInt8] {
        let radius = Double(params.amount)
        let radiusSquared = radius * radius
        let searchRadius = Int(radius.rounded(.up))
        let threshold = params.threshold
        let strokeColor: [UInt8] = [quantize(params.colorR), quantize(params.colorG), quantize(params.colorB)]

        var result = bytes
        for y in 0..<height {
            for x in 0..<width {
                let pixel = (x + y * width) * 4
                let alpha = Float(bytes[pixel + 3]) / 255
                guard alpha <= threshold else { continue } // in the shape already: unchanged.

                var found = false
                searchLoop: for dy in -searchRadius...searchRadius {
                    for dx in -searchRadius...searchRadius {
                        guard Double(dx * dx + dy * dy) <= radiusSquared else { continue }
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                        let neighbourAlpha = Float(bytes[(nx + ny * width) * 4 + 3]) / 255
                        if neighbourAlpha > threshold { found = true; break searchLoop }
                    }
                }
                guard found else { continue } // outside the stroke's reach: unchanged.
                result[pixel] = strokeColor[0]
                result[pixel + 1] = strokeColor[1]
                result[pixel + 2] = strokeColor[2]
                result[pixel + 3] = 255
            }
        }
        return result
    }

    // MARK: - Shared arithmetic

    private static func clamp(_ v: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(min(max(v.x, 0), 1), min(max(v.y, 0), 1), min(max(v.z, 0), 1))
    }

    /// **`.toNearestOrEven` because that is the rule Metal's float→unorm8 write uses**, the same
    /// reasoning `CoreGraphicsCompositor.drawHandRolled` records: a half-way value rounded the other
    /// way is a delta of 1 on a channel that should have been exact.
    private static func quantize(_ value: Float) -> UInt8 {
        UInt8((min(max(value, 0), 1) * 255).rounded(.toNearestOrEven))
    }
}
