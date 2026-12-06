#include <metal_stdlib>
using namespace metal;

// Compositing kernels for MetalCompositor — LAYER_COMPOSITING.md §5.1.
//
// Coordinate and pixel conventions match the rest of the app exactly, which is what makes a
// byte-identical comparison against the CoreGraphics path meaningful: index 0 is the top-left pixel,
// y increases downward, and every texture is `rgba8Unorm` — **not** `rgba8Unorm_srgb`. That
// distinction is load-bearing. The sRGB variants linearize on read and re-encode on write, so the
// same arithmetic through them lands nowhere near the CPU reference; the app's bytes are device-RGB
// premultiplied-last and these kernels move them without colour management, as `PixelOps` and
// `MetalFillEngine` already do.
//
// Alpha is premultiplied throughout, which is why applying a layer's opacity is a scale of all four
// channels rather than of `a` alone: premultiplied `(r,g,b,a) * o` is the same colour at `o` times
// the coverage, whereas scaling only `a` would brighten the colour as it faded.
//
// **The blend math, by contrast, runs unpremultiplied and re-premultiplies on write** — see
// `blendOver`. Blending premultiplied channels directly is the single most likely way to get this
// file wrong, and it fails in a way that is easy to miss: solid interiors look right and only
// antialiased edges, where alpha is fractional, come out dark. §5.1's "blend modes are one switch in
// one shader" is true of the switch; the wrapper around it is where the care goes.

// MARK: - Mode codes
//
// **These must match `BlendMode.shaderCode` in MetalCompositor.swift, case for case.** The pair is
// two literals in two languages with nothing but this comment between them, so it is deliberately
// covered by a test rather than by a convention: `CompositorParityLogicTests` composites every one
// of the modes through both backends, and a code that disagreed would show up there as one mode
// rendering as another rather than as a compile error.
constant uint kBlendNormal      = 0;
constant uint kBlendMultiply    = 1;
constant uint kBlendScreen      = 2;
constant uint kBlendOverlay     = 3;
constant uint kBlendAdd         = 4;
constant uint kBlendSubtract    = 5;
constant uint kBlendDarken      = 6;
constant uint kBlendLighten     = 7;
constant uint kBlendColorDodge  = 8;
constant uint kBlendColorBurn   = 9;
constant uint kBlendSoftLight   = 10;
constant uint kBlendHardLight   = 11;
constant uint kBlendLinearLight = 12;
constant uint kBlendDifference  = 13;
// Tier 2 (§7). Vivid Light, Pin Light, Linear Burn, Divide and Exclusion are separable, like
// everything above; Hue, Saturation, Color, Luminosity, Lighter Color and Darker Color are not, but
// need no new plumbing here — see the note above `blendHue` for why `blendChannels` covers both
// shapes through the one `float3 -> float3` call already.
constant uint kBlendVividLight   = 14;
constant uint kBlendPinLight     = 15;
constant uint kBlendLinearBurn   = 16;
constant uint kBlendHue          = 17;
constant uint kBlendSaturation   = 18;
constant uint kBlendColor        = 19;
constant uint kBlendLuminosity   = 20;
constant uint kBlendDivide       = 21;
constant uint kBlendExclusion    = 22;
constant uint kBlendLighterColor = 23;
constant uint kBlendDarkerColor  = 24;

// MARK: - The separable blend functions
//
// W3C Compositing and Blending Level 1, which is the same set of formulas the PDF imaging model
// specifies and therefore the same ones CoreGraphics' `CGBlendMode` implements. That is not a
// coincidence to be relied on quietly: eleven of the fourteen modes below are compared directly
// against Apple's implementation of the same formula (see `BlendMode.coreGraphicsBlendMode`), so
// writing anything else here — a "close enough" soft light, say — turns a rounding measurement into
// a correctness failure with a rounding-shaped error bar.

static inline float3 blendMultiply(float3 cb, float3 cs) { return cb * cs; }
static inline float3 blendScreen(float3 cb, float3 cs)   { return cb + cs - cb * cs; }

static inline float3 blendHardLight(float3 cb, float3 cs) {
    return select(blendScreen(cb, 2.0f * cs - 1.0f), blendMultiply(cb, 2.0f * cs), cs <= 0.5f);
}

static inline float3 blendColorDodge(float3 cb, float3 cs) {
    // The two guards are the spec's, not defensive clamping: `cb == 0` stays black however hard it
    // is dodged, and `cs == 1` saturates rather than dividing by zero.
    float3 dodged = min(float3(1.0f), cb / max(1.0f - cs, 1e-6f));
    dodged = select(dodged, float3(1.0f), cs >= 1.0f);
    return select(dodged, float3(0.0f), cb <= 0.0f);
}

static inline float3 blendColorBurn(float3 cb, float3 cs) {
    float3 burned = 1.0f - min(float3(1.0f), (1.0f - cb) / max(cs, 1e-6f));
    burned = select(burned, float3(0.0f), cs <= 0.0f);
    return select(burned, float3(1.0f), cb >= 1.0f);
}

static inline float3 blendSoftLight(float3 cb, float3 cs) {
    // The spec's D(cb): a cubic below a quarter, a square root above it. The cubic exists to keep
    // the curve's slope finite at zero, where `sqrt` is vertical and would band on dark backdrops.
    float3 d = select(sqrt(cb), ((16.0f * cb - 12.0f) * cb + 4.0f) * cb, cb <= 0.25f);
    float3 darker  = cb - (1.0f - 2.0f * cs) * cb * (1.0f - cb);
    float3 lighter = cb + (2.0f * cs - 1.0f) * (d - cb);
    return select(lighter, darker, cs <= 0.5f);
}

// MARK: - Tier 2's separable additions (§7)

static inline float3 blendLinearBurn(float3 cb, float3 cs) {
    // Linear Dodge (`kBlendAdd`) is `cb + cs`, clamped above at 1; this is its mirror, clamped below
    // at 0 instead, since `cb + cs - 1` is the term that can go negative rather than over 1.
    return max(float3(0.0f), cb + cs - 1.0f);
}

static inline float3 blendVividLight(float3 cb, float3 cs) {
    // Color Burn below mid-grey, Color Dodge above it, each fed the doubled, re-centred source — the
    // same split `blendHardLight` makes between Multiply and Screen.
    float3 burned = blendColorBurn(cb, 2.0f * cs);
    float3 dodged = blendColorDodge(cb, 2.0f * cs - 1.0f);
    return select(dodged, burned, cs <= 0.5f);
}

static inline float3 blendPinLight(float3 cb, float3 cs) {
    // Darken below mid-grey, Lighten above it — Vivid Light's family, with the ordinary pair instead
    // of the dodge/burn pair.
    float3 darkened = min(cb, 2.0f * cs);
    float3 lightened = max(cb, 2.0f * cs - 1.0f);
    return select(lightened, darkened, cs <= 0.5f);
}

static inline float3 blendDivide(float3 cb, float3 cs) {
    // Mirrors `blendColorDodge`'s guard order exactly, with the pole moved from `1 - cs` to `cs`
    // itself: a black backdrop stays black regardless of the source (applied last, so it wins), and
    // a near-zero source saturates to white rather than dividing by it.
    float3 divided = min(float3(1.0f), cb / max(cs, 1e-6f));
    divided = select(divided, float3(1.0f), cs <= 0.0f);
    return select(divided, float3(0.0f), cb <= 0.0f);
}

static inline float3 blendExclusion(float3 cb, float3 cs) { return cb + cs - 2.0f * cb * cs; }

// MARK: - Tier 2's non-separable additions (§7)
//
// W3C Compositing and Blending Level 1's `Lum`/`Sat`/`ClipColor`/`SetLum`/`SetSat`, which
// Hue/Saturation/Color/Luminosity are built from. Unlike every function above, these read or write
// all three channels of one pixel together — which a `float3` already does, so they need no
// different calling convention from the separable functions, only a different body. That is the
// whole reason Tier 2's "non-separable" trap (see `Compositor.swift`'s `handRolledTriple`) is
// CPU-only: `blendChannels` below hands every mode, separable or not, the same `(cb, cs) -> float3`
// shape it always has.

static inline float lum(float3 c) { return 0.3f * c.r + 0.59f * c.g + 0.11f * c.b; }
static inline float sat(float3 c) { return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)); }

/// Pulls an out-of-gamut colour back into `[0, 1]` along the line through it and its own `Lum`. The
/// `max(_, 1e-6f)` guards matter only where both branches meet — a colour whose `Lum` equals its
/// `min`/`max` has all three channels equal, so `c - l` is exactly zero there and the guard turns a
/// `0 / 0` into a `0 / epsilon` rather than changing the result.
static inline float3 clipColor(float3 c) {
    float l = lum(c);
    float n = min(c.r, min(c.g, c.b));
    float x = max(c.r, max(c.g, c.b));
    if (n < 0.0f) { c = l + (c - l) * (l / max(l - n, 1e-6f)); }
    if (x > 1.0f) { c = l + (c - l) * ((1.0f - l) / max(x - l, 1e-6f)); }
    return c;
}

static inline float3 setLum(float3 c, float l) { return clipColor(c + (l - lum(c))); }

/// The spec states `SetSat` as a sort into min/mid/max followed by a per-slot rewrite. This is the
/// same function stated as one affine remap of the whole triple: `(c - cMin) * s / (cMax - cMin)`
/// sends `cMin` to 0 and `cMax` to `s` by construction, and the value in between lands exactly on the
/// spec's `Cmid` formula — so there is no sort and no per-channel branch, on either backend.
static inline float3 setSat(float3 c, float s) {
    float cMax = max(c.r, max(c.g, c.b));
    float cMin = min(c.r, min(c.g, c.b));
    if (cMax <= cMin) { return float3(0.0f); }
    return (c - cMin) * (s / (cMax - cMin));
}

/// Hue keeps the source's hue and saturation but the backdrop's luminosity.
static inline float3 blendHue(float3 cb, float3 cs) { return setLum(setSat(cs, sat(cb)), lum(cb)); }
/// Saturation keeps the backdrop's hue and luminosity but the source's saturation.
static inline float3 blendSaturation(float3 cb, float3 cs) { return setLum(setSat(cb, sat(cs)), lum(cb)); }
/// Color keeps the source's hue and saturation and the backdrop's luminosity, in one step.
static inline float3 blendColor(float3 cb, float3 cs) { return setLum(cs, lum(cb)); }
/// Luminosity is Color with backdrop and source swapped.
static inline float3 blendLuminosity(float3 cb, float3 cs) { return setLum(cb, lum(cs)); }

/// Whole-triple luminosity picks the whole-triple winner — not a per-channel max, which is what
/// `kBlendLighten` already is and would not need a new mode to express.
static inline float3 blendLighterColor(float3 cb, float3 cs) { return lum(cs) >= lum(cb) ? cs : cb; }
static inline float3 blendDarkerColor(float3 cb, float3 cs) { return lum(cs) <= lum(cb) ? cs : cb; }

/// The per-channel blend, unpremultiplied on both sides. `cb`/`cs` are backdrop and source colour.
static inline float3 blendChannels(uint mode, float3 cb, float3 cs) {
    switch (mode) {
        case kBlendMultiply:   return blendMultiply(cb, cs);
        case kBlendScreen:     return blendScreen(cb, cs);
        // Overlay is hard light with the operands swapped — the same curve applied by the backdrop
        // to the source instead of the other way round. Written as the swap rather than as a second
        // copy of the formula so the two can never drift apart.
        case kBlendOverlay:    return blendHardLight(cs, cb);
        case kBlendAdd:        return min(float3(1.0f), cb + cs);
        case kBlendSubtract:   return max(float3(0.0f), cb - cs);
        case kBlendDarken:     return min(cb, cs);
        case kBlendLighten:    return max(cb, cs);
        case kBlendColorDodge: return blendColorDodge(cb, cs);
        case kBlendColorBurn:  return blendColorBurn(cb, cs);
        case kBlendSoftLight:  return blendSoftLight(cb, cs);
        case kBlendHardLight:  return blendHardLight(cb, cs);
        // Linear light is linear burn below mid-grey and linear dodge above it, which collapses to
        // one clamped add of the doubled, re-centred source.
        case kBlendLinearLight: return saturate(cb + 2.0f * cs - 1.0f);
        case kBlendDifference: return abs(cb - cs);
        case kBlendVividLight:   return blendVividLight(cb, cs);
        case kBlendPinLight:     return blendPinLight(cb, cs);
        case kBlendLinearBurn:   return blendLinearBurn(cb, cs);
        case kBlendHue:          return blendHue(cb, cs);
        case kBlendSaturation:   return blendSaturation(cb, cs);
        case kBlendColor:        return blendColor(cb, cs);
        case kBlendLuminosity:   return blendLuminosity(cb, cs);
        case kBlendDivide:       return blendDivide(cb, cs);
        case kBlendExclusion:    return blendExclusion(cb, cs);
        case kBlendLighterColor: return blendLighterColor(cb, cs);
        case kBlendDarkerColor:  return blendDarkerColor(cb, cs);
        default:               return cs;
    }
}

/// One premultiplied source over one premultiplied backdrop, blended per `mode`.
///
/// The shape is W3C's, and every term of it earns its place:
///
///     Cr = (1 - ab) * Cs + ab * B(Cb, Cs)     — the blend only applies where there is a backdrop
///     co = as * Cr + (1 - as) * Cb * ab       — and the result composites source-over as usual
///     ao = as + ab * (1 - as)
///
/// The first line is why a `multiply` layer at the bottom of an isolated group reads as normal
/// (§4.2): with `ab == 0` the blend term vanishes and `Cr` is just the source. That behaviour is not
/// special-cased anywhere, in either backend — it falls out of this interpolation, which is the
/// reason to write it this way rather than branching on an empty backdrop.
static inline float4 blendOver(float4 dst, float4 src, uint mode) {
    // Normal keeps the exact expression phase 2 shipped, not the general path specialised. `as * (Cs
    // / as)` is not bit-identical to `Cs` in float, and phase 2's GPU-vs-CPU gate holds at delta 0
    // for source-over — a value worth more than the four lines it costs to keep.
    if (mode == kBlendNormal) { return fma(dst, 1.0f - src.a, src); }

    float sa = src.a, da = dst.a;
    // `saturate` guards against a premultiplied byte pair like (r=3, a=2) that 8-bit rounding can
    // produce upstream; it is not a licence to feed this function unpremultiplied input.
    float3 cs = sa > 0.0f ? saturate(src.rgb / sa) : float3(0.0f);
    float3 cb = da > 0.0f ? saturate(dst.rgb / da) : float3(0.0f);

    float3 cr = mix(cs, blendChannels(mode, cb, cs), da);
    return float4(fma(dst.rgb, 1.0f - sa, sa * cr), fma(da, 1.0f - sa, sa));
}

/// One layer or one group's assembled composite, onto a backdrop, at `opacity` and in `mode`.
///
/// Dispatched with `dispatchThreads`, so out-of-bounds threads are never launched and the kernel
/// needs no bounds check — the same assumption `Fill.metal`'s kernels make.
kernel void compositeOver(texture2d<float, access::read>  backdrop [[texture(0)]],
                          texture2d<float, access::read>  layer    [[texture(1)]],
                          texture2d<float, access::write> result   [[texture(2)]],
                          constant float                 &opacity  [[buffer(0)]],
                          constant uint                  &mode     [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]])
{
    float4 dst = backdrop.read(gid);
    float4 src = layer.read(gid) * opacity;
    result.write(blendOver(dst, src, mode), gid);
}

/// Fills a rectangle of a texture with a constant premultiplied colour — the canvas background, the
/// initial clear when there is none, and the transparent start of every buffered group's scratch
/// texture.
///
/// `origin` exists because a compute grid always starts at zero and the paper does not: the canvas
/// background covers the artwork rect, which is the canvas inset by its padding margin (see
/// `RenderBackground.rect`). Every other caller passes `(0, 0)` and dispatches the whole texture,
/// which is the same single write it always was.
kernel void compositeFill(texture2d<float, access::write> result [[texture(0)]],
                          constant float4                &color  [[buffer(0)]],
                          constant uint2                 &origin [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]])
{
    result.write(color, gid + origin);
}

/// One layer's pixels, or one group's assembled composite, clipped by a resolved alpha mask
/// (LAYER_COMPOSITING.md §6.1 — at render time, never baked into the layer).
///
/// All four channels scale, for the reason this file's header gives about opacity: the input is
/// premultiplied, so a pixel at half coverage is the same colour at half the coverage, while scaling
/// `a` alone would brighten it as it faded.
///
/// **The mask itself is not computed here.** §6.3's threshold is a step function, so a source alpha
/// that differed between the backends by the one channel step the blend modes are allowed would land
/// on opposite sides of it — `MaskResolver` resolves through the CPU reference for both backends and
/// this kernel receives the finished coverage. What is left is one multiply, and
/// `MaskResolver.apply` performs the same one in the same order in Swift so the two round to the
/// same byte.
kernel void compositeMask(texture2d<float, access::read>  layer  [[texture(0)]],
                          texture2d<float, access::read>  mask   [[texture(1)]],
                          texture2d<float, access::write> result [[texture(2)]],
                          uint2 gid [[thread_position_in_grid]])
{
    result.write(layer.read(gid) * mask.read(gid).r, gid);
}

/// **A graded backdrop rejoining the stack it was graded from** — §4.4's stack-layer wrapper, phase 9a.
///
/// Not `compositeOver`, and the difference is the whole of what an adjustment layer is. An effect
/// preserves alpha exactly (`applyEffect`), so the graded texture has the backdrop's own coverage —
/// and compositing a texture source-over a backdrop of the same alpha would inflate it to
/// `2a - a²`, thickening every antialiased edge in the document a grade passed over. The graded
/// pixels are not a new source to lay on top; they are the same pixels, regraded, so they *replace*
/// what they came from and `mix` is the only operator that says that.
///
/// That is also what makes `opacity` and the mask read as an *amount* here rather than as coverage:
/// half opacity is half-way between the ungraded and graded backdrop, which is what an artist means
/// by a 50% adjustment layer, and outside the mask the amount is 0 and the backdrop comes through
/// byte for byte. `CoreGraphicsCompositor.grade` computes `b + (g - b) * amount` in that order for
/// the same reason `MaskResolver.apply` mirrors `compositeMask` term for term.
///
/// `coverage` is bound even when the node has no mask, because a declared texture argument has to be;
/// `hasCoverage` is what keeps it unread, and the caller binds `base` again rather than allocating
/// something to ignore.
kernel void compositeEffectMix(texture2d<float, access::read>  base        [[texture(0)]],
                               texture2d<float, access::read>  graded      [[texture(1)]],
                               texture2d<float, access::read>  coverage    [[texture(2)]],
                               texture2d<float, access::write> result      [[texture(3)]],
                               constant float                 &opacity     [[buffer(0)]],
                               constant uint                  &hasCoverage [[buffer(1)]],
                               uint2 gid [[thread_position_in_grid]])
{
    float amount = opacity * (hasCoverage != 0u ? coverage.read(gid).r : 1.0f);
    float4 b = base.read(gid);
    result.write(mix(b, graded.read(gid), amount), gid);
}

// MARK: - Tier 3 effects (§4.4, §7)
//
// **One kernel with one switch, the shape §5.1 describes for blend modes and for the same reason.**
// Ten pipelines would be ten registrations in whichever object ends up owning the compositor's
// pipeline states, and adding the eleventh effect would touch that object again; one pipeline means an
// effect is a case here and a case in `Effect.kindCode`, with nothing to register.
//
// **The multi-pass effects did not need a second entry point, and that is the finding worth recording
// here.** An earlier note in this file said the neighbourhood filters "will not fit this kernel". They
// fit. A separable blur is two dispatches of *this* kernel differing only in the step vector in
// `params`, and bloom is four; what changed is not the kernel but the thing driving it —
// `EffectPipelines` now runs a list of passes rather than one, and `Effect.passes` in Swift decides how
// long that list is. Nothing here is told which pass it is running, because a pass is fully described
// by the numbers it carries.
//
// **Every kernel below is bound to the same values `EffectReference` reads**: a kind code, a flat
// parameter block, a 256-entry table, and a half-kernel of convolution weights. Neither backend
// interprets an `Effect`; `Effect.swift` does that once, in Swift, and hands both the result. See that
// file's header for what this buys and what it costs.
//
// Alpha is preserved by construction *for the grades* — the wrapper unpremultiplies, hands the
// *colour* to the switch, and re-premultiplies with the alpha it read, so a grade sits anywhere in a
// tree without changing what a mask beneath it resolves to. **Blur and bloom sit outside that wrapper
// and do change coverage**, because a blur that left the silhouette sharp is not a blur; they convolve
// premultiplied values so colour and coverage move together.

// **Must match `Effect.kindCode` in Effect.swift and `EffectReference`'s constants, case for case** —
// three literals in three places, covered by `EffectParityLogicTests` running every effect through
// both backends rather than by a convention, exactly as the `kBlend…` codes above are.
constant uint kEffectLookupTable         = 0;
constant uint kEffectBrightnessContrast  = 1;
constant uint kEffectHSVShift            = 2;
constant uint kEffectGradientMap         = 3;
constant uint kEffectChromaticAberration = 4;
constant uint kEffectPosterize           = 5;
constant uint kEffectNoise               = 6;
constant uint kEffectBlur1D              = 7;
constant uint kEffectBloomThreshold      = 8;
constant uint kEffectBloomCombine        = 9;
constant uint kEffectSobel               = 10;
constant uint kEffectSharpenCombine      = 11;
constant uint kEffectOutline             = 12;
constant uint kEffectRecolor             = 13;
constant uint kEffectCRTScreen           = 14;
constant uint kEffectDuplicateResample   = 15;
constant uint kEffectDuplicateCombine    = 16;
constant uint kEffectGlareStreaks        = 17;
constant uint kEffectColorWheels         = 18;
constant uint kEffectLensBlur            = 19;
constant uint kEffectGuide               = 20;

/// `Effect.Guide.Mode.code`, restated — the codes `guideChannels` switches on.
constant uint kGuideGrid        = 0;
constant uint kGuideIsometric   = 1;
constant uint kGuidePerspective = 2;

/// Duplicate Offset's rim code — mirrors `Effect.DuplicateOffset.Region.code`.
constant uint kDuplicateRegionRim = 0;

/// Mirrors `EffectParams` in Effect.swift field for field. **All-scalar, deliberately**: a `float2`
/// here has an alignment a Swift `SIMD2<Float>` matches only by luck, and a padding disagreement
/// between the two declarations shifts every field after it — which does not fail to compile, it
/// renders a different picture.
struct EffectParams {
    float brightness;
    float contrast;
    float hueTurns;
    float saturation;
    float value;
    // A displacement in pixels, shared by chromatic aberration's per-channel offset and a blur pass's
    // per-tap step — and the reason a blur pass carries no "which pass am I" flag: the step is it.
    float offsetX;
    float offsetY;
    float mix;
    float levels;
    float screenStrength;
    float amount;
    float threshold;
    float intensity;
    uint  screen;
    uint  seed;
    uint  isMonochrome;
    uint  taps;
    // Appended at the end, deliberately — see the Swift declaration this mirrors for why that
    // position is the only one a mismatch cannot silently corrupt.
    float colorR;
    float colorG;
    float colorB;
    // Where this buffer's top-left sits in the frame — RENDER.md §3.8's strips, 0 for a whole frame.
    // Read only by `noiseValue` and `screenValue`, the two kernels that index by absolute position;
    // every neighbourhood kernel keeps using the local `gid`, which is what the apron pays for.
    uint  originX;
    uint  originY;
    // How many entries of the recolour table are live, and whether it keeps each pixel's lightness
    // offset — TODO (60). Appended at the end, like everything since the colour triple.
    uint  recolorEntryCount;
    uint  preserveShading;
    // How big the whole frame is — the other half of `originX/originY`, for the one effect whose
    // look is about the frame's centre. The buffer's own size for a whole-frame composite; never 0.
    uint  frameWidth;
    uint  frameHeight;
    // The Computer Screen's six knobs, resolved in Swift: strengths in 0…1, the period floored at 1,
    // `curvature` already `k`, `aberration` in pixels at the frame's edge.
    float scanlines;
    float scanlinePeriod;
    float apertureMask;
    float curvature;
    float vignette;
    float aberration;
    // TODO (60) — which of HSV Shift's two readings hueTurns/saturation/value carry. See the Swift
    // declaration this mirrors.
    uint  isColorize;
    // Duplicate Offset's box, resolved (TODO (61) stage 6): the reciprocal scales, the turn's cosine
    // and sine, the region's code and the blend mode's code. Its offset rides `offsetX/offsetY`, its
    // opacity `mix` and its colour the triple above. Appended at the end, like everything since the
    // colour triple.
    float dupInverseScaleX;
    float dupInverseScaleY;
    float dupCos;
    float dupSin;
    uint  dupRegion;
    uint  dupBlendMode;
    // Glare's star, resolved in Swift (TODO (63)): how many directions to walk, and the first one's
    // angle and the turn between successive ones, both already in radians.
    uint  glareStreakCount;
    float glareAngle;
    float glareAngleStep;
    // The Colour Wheels, resolved in Swift (TODO (63)): per wheel the Oklab a/b offset it pushes by
    // and its L offset, strength and hue already folded in. See the Swift declaration this mirrors.
    float wheelShadowsA;
    float wheelShadowsB;
    float wheelShadowsL;
    float wheelMidtonesA;
    float wheelMidtonesB;
    float wheelMidtonesL;
    float wheelHighlightsA;
    float wheelHighlightsB;
    float wheelHighlightsL;
    float wheelGlobalA;
    float wheelGlobalB;
    float wheelGlobalL;
    // Where a lens-blur pass's sample set begins in the float table (TODO (74)).
    uint  sampleBase;
    // The Guide, resolved (TODO (88)) — `EffectParams`' doc in Effect.swift names each.
    uint  guideMode;
    float guideSpacing;
    float guideSubdivisionDivisor;
    float guideAngle;
    float guideLineWidth;
    float guidePitch;
    float guideHorizon;
    float guideVanishing1X;
    float guideVanishing1Y;
    float guideVanishing2X;
    float guideVanishing2Y;
    uint  guideVanishingCount;
    // Which colour model HSV/HSL Shift acts in (TODO 19): 0 HSV, 1 HSL.
    uint  colorModel;
};

/// Mirrors `RecolorTableEntry` in Effect.swift field for field — twelve floats, all-scalar, under the
/// same layout rule as `EffectParams`. `from` and `to` arrive already in Oklab (and `to` in RGB as
/// well), resolved once in Swift; only the *pixel* is converted here.
struct RecolorTableEntry {
    float fromL, fromA, fromB;
    float toL, toA, toB;
    float toRed, toGreen, toBlue;
    float tolerance;
    float inner;
    float reserved;
};

/// One entry of the resolved transfer table.
///
/// `floor(v * 255 + 0.5)` rather than `round`, because half-up is the one rounding rule that can be
/// written identically in Metal and Swift — `round` is half-away-from-zero and Swift's default is
/// half-to-even, and an index that disagreed by one would step by however steep the curve is at that
/// point rather than by the channel step the blend modes are allowed.
static inline float3 lutEntry(constant uchar4 *lut, float value) {
    uint index = min(uint(floor(saturate(value) * 255.0f + 0.5f)), 255u);
    return float3(lut[index].rgb) / 255.0f;
}

// The two screens `Posterize` offsets its quantizer with: Bayer's recursive dispersed dot, and the
// classic clustered dot whose thresholds spiral outward from one cell so that growing coverage grows a
// dot instead of scattering pixels. That clustering is the whole difference between a halftone and a
// dither.
constant uint kBayer4[16]     = {  0,  8,  2, 10, 12,  4, 14,  6,  3, 11,  1,  9, 15,  7, 13,  5 };
constant uint kClustered4[16] = { 12,  5,  6, 13,  4,  0,  1,  7, 11,  3,  2,  8, 15, 10,  9, 14 };

/// The screen's value at one pixel, in `[0, 1)` and averaging 0.5 — the mean is what makes
/// `screenStrength == 0` exactly plain rounding, so posterize is the faded case of the same formula
/// rather than a branch of its own.
static inline float screenValue(uint kind, uint2 gid) {
    uint cell = (gid.y & 3u) * 4u + (gid.x & 3u);
    if (kind == 1u) { return (float(kBayer4[cell]) + 0.5f) / 16.0f; }
    if (kind == 2u) { return (float(kClustered4[cell]) + 0.5f) / 16.0f; }
    return 0.5f;
}

/// A hash of position and seed, in `[0, 1)`.
///
/// **Integer arithmetic, then a 24-bit truncation, and both halves are load-bearing.** `uint` wraps by
/// definition here and Swift's `&*`/`&+` are the same operation, so this is bit-identical across the
/// two languages — where the usual shader idiom (`fract(sin(dot(…)) * 43758.5)`) would depend on
/// `sin`'s last bit and on whether fast math rewrote the multiply. Truncating to the top 24 bits before
/// the conversion keeps the result exactly representable in `float`, so neither side has a rounding
/// decision to make either.
static inline float noiseValue(uint2 gid, uint seed, uint salt) {
    uint h = gid.x * 374761393u;
    h = h + gid.y * 668265263u;
    h = h + seed * 2246822519u + salt * 3266489917u;
    h = (h ^ (h >> 13)) * 1274126177u;
    h ^= h >> 16;
    return float(h >> 8) / 16777216.0f;
}

// The app's existing HSV conversion (`ColorMath.rgbToHSB`/`hsbToRGB`), transcribed — including its
// hue-in-turns convention and its achromatic answer of hue 0. Transcribed rather than replaced because
// the CPU reference calls the original: that makes HSV the one effect whose measured GPU-versus-CPU
// delta compares two implementations that were not written together, and the value of that depends on
// this being the same function rather than a better one.

static inline float3 rgbToHSB(float3 c) {
    float maxC = max(c.r, max(c.g, c.b));
    float minC = min(c.r, min(c.g, c.b));
    float delta = maxC - minC;
    float v = maxC;
    float s = maxC == 0.0f ? 0.0f : delta / maxC;
    if (!(delta > 0.0f)) { return float3(0.0f, s, v); }

    float h;
    if (maxC == c.r)      { h = fmod((c.g - c.b) / delta, 6.0f); }
    else if (maxC == c.g) { h = (c.b - c.r) / delta + 2.0f; }
    else                  { h = (c.r - c.g) / delta + 4.0f; }
    h /= 6.0f;
    if (h < 0.0f) { h += 1.0f; }
    return float3(h, s, v);
}

static inline float3 hsbToRGB(float3 hsb) {
    float v = hsb.z, s = hsb.y;
    if (!(s > 0.0f)) { return float3(v); }
    float wrapped = fmod(fmod(hsb.x, 1.0f) + 1.0f, 1.0f);
    float hh = wrapped * 6.0f;
    int sector = int(hh) % 6;
    float f = hh - float(int(hh));
    float p = v * (1.0f - s);
    float q = v * (1.0f - s * f);
    float t = v * (1.0f - s * (1.0f - f));
    switch (sector) {
        case 0:  return float3(v, t, p);
        case 1:  return float3(q, v, p);
        case 2:  return float3(p, v, t);
        case 3:  return float3(p, q, v);
        case 4:  return float3(t, p, v);
        default: return float3(v, p, q);
    }
}

// HSL, the same colours as `ColorMath.rgbToHSL`/`hslToRGB` (the Triangle picker's, which the CPU
// reference calls) but written through the HSV conversion above, so the shader carries one hue sector
// table: hue is the HSB hue, lightness the midpoint of the largest and smallest component. The CPU
// side is the independent implementation, as it is for HSV.

static inline float3 rgbToHSL(float3 c) {
    float maxC = max(c.r, max(c.g, c.b));
    float minC = min(c.r, min(c.g, c.b));
    float l = (maxC + minC) * 0.5f;
    float delta = maxC - minC;
    if (!(delta > 0.0f)) { return float3(0.0f, 0.0f, l); }
    float s = delta / (1.0f - fabs(2.0f * l - 1.0f));
    return float3(rgbToHSB(c).x, s, l);
}

static inline float3 hslToRGB(float3 hsl) {
    float l = hsl.z;
    float v = l + hsl.y * min(l, 1.0f - l);
    float sv = v > 0.0f ? 2.0f * (1.0f - l / v) : 0.0f;
    return hsbToRGB(float3(hsl.x, sv, v));
}

// HSL's third knob on the shared 0…2 travel, identity 1: toward black below, toward white above.
static inline float lightnessShift(float l, float amount) {
    return amount <= 1.0f ? l * amount : l + (1.0f - l) * (amount - 1.0f);
}

// MARK: Oklab
//
// Björn Ottosson's Oklab (https://bottosson.github.io/posts/oklab/), transcribed digit for digit
// from `ColorMath.rgbToOklab`/`oklabToRGB` — the CPU reference calls those, in `Double`, so this is
// the second transcription of a published listing and the recolour's GPU-versus-CPU delta measures
// float32 against `Double` on the same matrices. Metal has no `cbrt`; `pow(x, 1/3)` on a clamped
// non-negative cone response is the same number to well inside a channel step.

static inline float srgbToLinear(float c) {
    float x = saturate(c);
    return x <= 0.04045f ? x / 12.92f : pow((x + 0.055f) / 1.055f, 2.4f);
}

static inline float linearToSRGB(float c) {
    float x = saturate(c);
    return x <= 0.0031308f ? x * 12.92f : 1.055f * pow(x, 1.0f / 2.4f) - 0.055f;
}

static inline float3 rgbToOklab(float3 c) {
    float lr = srgbToLinear(c.r), lg = srgbToLinear(c.g), lb = srgbToLinear(c.b);
    float l = 0.4122214708f * lr + 0.5363325363f * lg + 0.0514459929f * lb;
    float m = 0.2119034982f * lr + 0.6806995451f * lg + 0.1073969566f * lb;
    float s = 0.0883024619f * lr + 0.2817188376f * lg + 0.6299787005f * lb;
    float l_ = pow(max(l, 0.0f), 1.0f / 3.0f);
    float m_ = pow(max(m, 0.0f), 1.0f / 3.0f);
    float s_ = pow(max(s, 0.0f), 1.0f / 3.0f);
    return float3(0.2104542553f * l_ + 0.7936177850f * m_ - 0.0040720468f * s_,
                  1.9779984951f * l_ - 2.4285922050f * m_ + 0.4505937099f * s_,
                  0.0259040371f * l_ + 0.7827717662f * m_ - 0.8086757660f * s_);
}

static inline float3 oklabToRGB(float3 lab) {
    float l_ = lab.x + 0.3963377774f * lab.y + 0.2158037573f * lab.z;
    float m_ = lab.x - 0.1055613458f * lab.y - 0.0638541728f * lab.z;
    float s_ = lab.x - 0.0894841775f * lab.y - 1.2914855480f * lab.z;
    float l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_;
    return float3(linearToSRGB( 4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s),
                  linearToSRGB(-1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s),
                  linearToSRGB(-0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s));
}

/// `RecolorTableEntry.weight` in Effect.swift, transcribed: 0 at and past `tolerance` (asked first,
/// so a hard edge excludes its own boundary), 1 inside `inner`, smoothstep between.
static inline float recolorWeight(float d, float tolerance, float inner) {
    if (d >= tolerance) { return 0.0f; }
    if (d <= inner) { return 1.0f; }
    float u = (tolerance - d) / (tolerance - inner);
    return u * u * (3.0f - 2.0f * u);
}

/// Recolour, one pixel — `EffectReference.recolorPixel`'s twin, and `RecolorTableEntry`'s doc in
/// Effect.swift is the sentence both transcribe. The pixel goes to Oklab once; each entry in list
/// order takes its weight out of what is still unclaimed; what nothing claims stays the original.
static inline float3 recolorChannels(float3 c, constant EffectParams &params,
                                     constant RecolorTableEntry *entries) {
    uint count = params.recolorEntryCount;
    if (count == 0u) { return c; }
    float3 pixel = rgbToOklab(c);
    float remaining = 1.0f;
    float3 claimed = float3(0.0f);
    for (uint i = 0u; i < count && remaining > 0.0f; ++i) {
        constant RecolorTableEntry &entry = entries[i];
        float3 from = float3(entry.fromL, entry.fromA, entry.fromB);
        float d = length(pixel - from);
        float weight = recolorWeight(d, entry.tolerance, entry.inner);
        if (!(weight > 0.0f)) { continue; }
        float take = weight * remaining;
        float3 replacement;
        if (params.preserveShading != 0u) {
            float lightness = saturate(entry.toL + (pixel.x - entry.fromL));
            replacement = oklabToRGB(float3(lightness, entry.toA, entry.toB));
        } else {
            replacement = float3(entry.toRed, entry.toGreen, entry.toBlue);
        }
        claimed += replacement * take;
        remaining -= take;
    }
    return claimed + c * remaining;
}

/// `Effect.ColorWheels.rangeWeights(L:)` in Effect.swift, transcribed: Shadows falls from 1 at L = 0
/// to 0 at L = ½, Highlights rises from 0 at ½ to 1 at 1, both by `smoothstep`, Midtones is what is
/// left — so the three sum to exactly one at every L. `(shadows, midtones, highlights)`.
static inline float3 wheelRangeWeights(float L) {
    float shadows = 1.0f - smoothstep(0.0f, 0.5f, L);
    float highlights = smoothstep(0.5f, 1.0f, L);
    return float3(shadows, 1.0f - shadows - highlights, highlights);
}

/// Colour Wheels, one pixel — `EffectReference.colorWheelsPixel`'s twin, and `Effect.ColorWheels`'
/// doc in Effect.swift is the sentence both transcribe. The pixel goes to Oklab once; its L picks the
/// three range weights; the twelve resolved offsets are summed under them, Global at weight 1; and a
/// summed offset of exactly zero returns the pixel untouched, so a wheel at rest is the identity
/// byte for byte here as on the CPU.
static inline float3 colorWheelsChannels(float3 c, constant EffectParams &params) {
    float3 lab = rgbToOklab(c);
    float3 w = wheelRangeWeights(lab.x);
    float dL = w.x * params.wheelShadowsL + w.y * params.wheelMidtonesL
             + w.z * params.wheelHighlightsL + params.wheelGlobalL;
    float dA = w.x * params.wheelShadowsA + w.y * params.wheelMidtonesA
             + w.z * params.wheelHighlightsA + params.wheelGlobalA;
    float dB = w.x * params.wheelShadowsB + w.y * params.wheelMidtonesB
             + w.z * params.wheelHighlightsB + params.wheelGlobalB;
    if (dL == 0.0f && dA == 0.0f && dB == 0.0f) { return c; }
    return oklabToRGB(float3(saturate(lab.x + dL), lab.y + dA, lab.z + dB));
}

/// The per-pixel colour transform, unpremultiplied in and out — the same contract `blendChannels` has,
/// and the shape `EffectReference.transform` mirrors line for line.
///
/// **`position` is the pixel's coordinate in the *frame*, not in this dispatch's buffer** — `gid`
/// plus `params.originX/originY`, which is zero for every whole-frame composite and a strip's
/// top-left under RENDER.md §3.8. Only the two branches below that index by absolute position read
/// it; a neighbourhood kernel is passed the local `gid` and must keep being, or its taps would run
/// off the texture.
// MARK: The guide

/// A pixel's coverage by a line `params.guideLineWidth` wide at distance `d` — the tent
/// `Effect.Guide`'s doc states, `EffectReference.guidePixel`'s `coverage` transcribed.
static inline float guideCoverage(float d, constant EffectParams &params) {
    return params.guideLineWidth > 0.0f ? saturate(params.guideLineWidth * 0.5f + 0.5f - d) : 0.0f;
}

/// The distance from `v` to the nearest multiple of `spacing` — `v − ⌊v/s⌋·s`, then the shorter way
/// round, written the same way on both backends so a negative `v` folds identically.
static inline float guideNearest(float v, float spacing) {
    float m = v - floor(v / spacing) * spacing;
    return min(m, spacing - m);
}

/// **The Guide, one pixel** — `EffectReference.guidePixel`'s twin; `Effect.Guide`'s doc is the
/// sentence both transcribe. `position` is the pixel's index in the frame (the caller adds the
/// strip's origin); each family's coverage is the tent on its nearest line, the families combine by
/// `max`, and the colour is mixed in by `opacity · coverage`. Alpha is the caller's, untouched.
static inline float3 guideChannels(float3 c, constant EffectParams &params, uint2 position) {
    float2 q = float2(position);
    float cover = 0.0f;
    switch (params.guideMode) {
        case kGuideGrid: {
            float s = params.guideSpacing;
            cover = max(guideCoverage(guideNearest(q.x, s), params), guideCoverage(guideNearest(q.y, s), params));
            if (params.guideSubdivisionDivisor > 1.0f) {
                float minor = s / params.guideSubdivisionDivisor;
                cover = max(cover, 0.5f * max(guideCoverage(guideNearest(q.x, minor), params),
                                              guideCoverage(guideNearest(q.y, minor), params)));
            }
            break;
        }
        case kGuideIsometric: {
            float s = params.guideSpacing;
            float a = params.guideAngle;
            float2 rising = float2(-sin(a), cos(a)), falling = float2(sin(a), cos(a));
            cover = max(guideCoverage(guideNearest(q.x, s), params),
                        max(guideCoverage(guideNearest(dot(rising, q), s), params),
                            guideCoverage(guideNearest(dot(falling, q), s), params)));
            break;
        }
        case kGuidePerspective: {
            float2 frame = float2(float(params.frameWidth), float(params.frameHeight));
            cover = guideCoverage(fabs(q.y - params.guideHorizon * frame.y), params);
            float2 points[2] = { float2(params.guideVanishing1X, params.guideVanishing1Y),
                                 float2(params.guideVanishing2X, params.guideVanishing2Y) };
            for (uint i = 0u; i < params.guideVanishingCount && i < 2u; ++i) {
                float2 d = q - points[i] * frame;
                float r = length(d);
                if (!(r > 0.0f)) { cover = 1.0f; continue; }
                float turn = guideNearest(atan2(d.y, d.x), params.guidePitch);
                cover = max(cover, guideCoverage(r * sin(turn), params));
            }
            break;
        }
        default:
            break;
    }
    float amount = params.mix * cover;
    float3 colour = float3(params.colorR, params.colorG, params.colorB);
    return c + (colour - c) * amount;
}

static inline float3 effectChannels(uint kind, constant EffectParams &params, constant uchar4 *lut,
                                    constant RecolorTableEntry *recolor,
                                    float3 c, uint2 position) {
    switch (kind) {
        case kEffectLookupTable:
            // Each channel indexes the table with its own value, which is what makes per-channel
            // levels and curves a parameter change in Swift rather than a change here.
            return float3(lutEntry(lut, c.r).r, lutEntry(lut, c.g).g, lutEntry(lut, c.b).b);

        case kEffectBrightnessContrast:
            // Contrast then brightness, clamped once by the caller — CSS Filter Effects Level 1's two
            // linear transfers, in the order the two names are always written.
            return (c * params.contrast + (0.5f - 0.5f * params.contrast)) * params.brightness;

        case kEffectHSVShift: {
            // TODO (60) — Hue Colorize. Mirrors `EffectReference`'s Swift branch line for line: see
            // that file's comment for what `k` is and why the solve clamps rather than overshoots.
            if (params.colorModel == 1u) {
                float3 hsl = rgbToHSL(c);
                float l = saturate(lightnessShift(hsl.z, params.value));
                if (params.isColorize != 0u) {
                    return hslToRGB(float3(params.hueTurns, saturate(params.saturation), l));
                }
                return hslToRGB(float3(hsl.x + params.hueTurns, saturate(hsl.y * params.saturation), l));
            }
            if (params.isColorize != 0u) {
                float hue = params.hueTurns;
                float s = saturate(params.saturation);
                float targetLum = saturate(lum(c) * params.value);
                float3 full = hsbToRGB(float3(hue, s, 1.0f));
                float k = lum(full);
                float v = k > 0.0f ? saturate(targetLum / k) : 0.0f;
                return hsbToRGB(float3(hue, s, v));
            }
            float3 hsb = rgbToHSB(c);
            float s = saturate(hsb.y * params.saturation);
            float v = saturate(hsb.z * params.value);
            return hsbToRGB(float3(hsb.x + params.hueTurns, s, v));
        }

        case kEffectGradientMap: {
            // W3C Compositing Level 1's `Lum`, which `lum` above already states — one definition of
            // "how bright is this colour" in this file, not two that nearly agree.
            float3 mapped = lutEntry(lut, lum(c));
            return c + (mapped - c) * params.mix;
        }

        case kEffectPosterize: {
            float steps = max(params.levels - 1.0f, 1.0f);
            float dither = 0.5f + params.screenStrength * (screenValue(params.screen, position) - 0.5f);
            return floor(c * steps + dither) / steps;
        }

        case kEffectNoise: {
            float3 deviation;
            if (params.isMonochrome != 0u) {
                deviation = float3((noiseValue(position, params.seed, 0u) - 0.5f) * 2.0f * params.amount);
            } else {
                deviation = float3((noiseValue(position, params.seed, 0u) - 0.5f) * 2.0f * params.amount,
                                   (noiseValue(position, params.seed, 1u) - 0.5f) * 2.0f * params.amount,
                                   (noiseValue(position, params.seed, 2u) - 0.5f) * 2.0f * params.amount);
            }
            return c + deviation;
        }

        case kEffectRecolor:
            return recolorChannels(c, params, recolor);

        case kEffectColorWheels:
            return colorWheelsChannels(c, params);

        case kEffectGuide:
            return guideChannels(c, params, position);

        default:
            return c;
    }
}

static inline float4 texelClamped(texture2d<float, access::read> source, int x, int y) {
    int width = int(source.get_width()), height = int(source.get_height());
    return source.read(uint2(uint(clamp(x, 0, width - 1)), uint(clamp(y, 0, height - 1))));
}

/// Bilinear, clamp-to-edge, on **premultiplied** texels — which is the whole reason premultiplied
/// storage exists, since interpolating unpremultiplied colour across an alpha edge pulls in the colour
/// of pixels that are not there.
static inline float4 sampleBilinear(texture2d<float, access::read> source, float2 position) {
    // Match the existing edge-tap semantics while keeping distant coordinates out of int conversion.
    float2 edge = float2(float(source.get_width() - 1u), float(source.get_height() - 1u));
    float2 clamped = clamp(position, float2(0.0f), edge);
    float2 base = floor(clamped);
    float2 fraction = clamped - base;
    int x = int(base.x), y = int(base.y);
    float4 top = mix(texelClamped(source, x, y), texelClamped(source, x + 1, y), fraction.x);
    float4 bottom = mix(texelClamped(source, x, y + 1), texelClamped(source, x + 1, y + 1), fraction.x);
    return mix(top, bottom, fraction.y);
}

/// Bilinear, **transparent** outside the source rather than clamped to its edge, on premultiplied
/// texels.
///
/// The one place this departs from `sampleBilinear` above, and it is not a preference: the source of
/// a text warp is a glyph bitmap that a sized box has clipped, so its edge texels can be opaque ink.
/// Clamping would smear that ink outwards as an infinite skirt across the whole destination. A sprite
/// warp wants nothing at all outside its own rectangle.
///
/// `position` is already offset by −0.5, i.e. it is in "texel index" space where index `i` sits at
/// the centre of texel `i`.
///
/// Declared here rather than beside the warp it was written for because `duplicateResample` below
/// reads through it too: a copy of the drawing slid past the frame's edge has nothing there, and a
/// clamped tap would smear the edge column across the whole displaced region.
static inline float4 sampleBilinearTransparent(texture2d<float, access::read> source, float2 position) {
    int width = int(source.get_width()), height = int(source.get_height());
    // Test floating coordinates before floor/int. Positive bounds also reject NaN; fractional
    // exterior taps in (-1, 0) and (size - 1, size) still carry the edge texel's share.
    if (!(position.x > -1.0f && position.x < float(width)
          && position.y > -1.0f && position.y < float(height))) { return float4(0.0f); }
    float2 base = floor(position);
    float2 fraction = position - base;
    int x = int(base.x), y = int(base.y);

    float4 t00 = float4(0.0f), t10 = float4(0.0f), t01 = float4(0.0f), t11 = float4(0.0f);
    bool x0 = x >= 0 && x < width, x1 = (x + 1) >= 0 && (x + 1) < width;
    bool y0 = y >= 0 && y < height, y1 = (y + 1) >= 0 && (y + 1) < height;
    if (x0 && y0) { t00 = source.read(uint2(uint(x), uint(y))); }
    if (x1 && y0) { t10 = source.read(uint2(uint(x + 1), uint(y))); }
    if (x0 && y1) { t01 = source.read(uint2(uint(x), uint(y + 1))); }
    if (x1 && y1) { t11 = source.read(uint2(uint(x + 1), uint(y + 1))); }

    float4 top = mix(t00, t10, fraction.x);
    float4 bottom = mix(t01, t11, fraction.x);
    return mix(top, bottom, fraction.y);
}

/// The one gather effect in the set: red sampled at `+offset`, blue at `-offset`, green where it is.
///
/// Each channel is unpremultiplied by the alpha it was sampled with, and the triple is re-premultiplied
/// by the alpha at the pixel itself — so the shape of the artwork is the *green* channel's alpha and
/// the fringe appears in colour, never in coverage. Where a displaced sample lands on transparency its
/// channel contributes nothing, which is the dark fringe real lateral aberration shows at a hard edge.
static inline float4 chromaticAberration(texture2d<float, access::read> source,
                                         constant EffectParams &params, uint2 gid) {
    float2 position = float2(gid);
    float2 offset = float2(params.offsetX, params.offsetY);
    float4 centre = sampleBilinear(source, position);
    float alpha = centre.a;
    if (!(alpha > 0.0f)) { return float4(0.0f); }

    float4 shiftedRed = sampleBilinear(source, position + offset);
    float4 shiftedBlue = sampleBilinear(source, position - offset);
    float3 colour = saturate(float3(shiftedRed.a > 0.0f ? shiftedRed.r / shiftedRed.a : 0.0f,
                                    centre.g / alpha,
                                    shiftedBlue.a > 0.0f ? shiftedBlue.b / shiftedBlue.a : 0.0f));
    return float4(colour * alpha, alpha);
}

// MARK: The computer screen

/// One dark row in every `scanlinePeriod` — `EffectReference.crtScanline`, transcribed: a tent one
/// pixel wide centred on the last row of each period, exactly 1 on that row's pixel centre and
/// exactly 0 on every other's.
static inline float crtScanline(float y, constant EffectParams &params) {
    float period = params.scanlinePeriod;
    float d = fmod(y, period);
    float tent = 1.0f - min(fabs(d - (period - 0.5f)), 0.5f) * 2.0f;
    return 1.0f - params.scanlines * tent;
}

/// The RGB grille — `EffectReference.crtMask`, transcribed: column `c` of every three passes channel
/// `c` in full and the other two at `1 − apertureMask`, each channel's weight a wrapped tent on its
/// own column.
static inline float3 crtMask(float x, constant EffectParams &params) {
    float phase = fmod(x, 3.0f);
    float3 distance = fabs(float3(phase) - float3(0.5f, 1.5f, 2.5f));
    float3 weight = 1.0f - min(min(distance, 3.0f - distance), 1.0f);
    return 1.0f - params.apertureMask * (1.0f - weight);
}

/// `1 − vignette · smoothstep(|n|² / 2)` — `EffectReference.crtVignette`, transcribed.
static inline float crtVignette(float2 n, constant EffectParams &params) {
    float r = saturate(dot(n, n) * 0.5f);
    return 1.0f - params.vignette * (r * r * (3.0f - 2.0f * r));
}

/// Computer Screen, one pixel — `EffectReference.crtScreen`'s twin, and `Effect.CRTScreen`'s doc in
/// Effect.swift is the sentence both transcribe. The frame coordinate normalised about the frame's
/// centre; curvature bends it, and outside the unit square the pixel is transparent; three taps under
/// `chromaticAberration`'s convention, coverage from the green one; then the scanlines and the mask on
/// the picture's own rows and columns, and the vignette on the glass.
static inline float4 crtScreen(texture2d<float, access::read> source, constant EffectParams &params,
                               uint2 gid) {
    float2 frame = float2(float(params.frameWidth), float(params.frameHeight));
    float2 origin = float2(float(params.originX), float(params.originY));
    float k = params.curvature;
    // 1.
    float2 centre = float2(gid) + origin + 0.5f;
    float2 n = precise::divide(centre * 2.0f - frame, frame);
    // 2.
    float2 w = n * (1.0f + k * float2(n.y * n.y, n.x * n.x));
    if (fabs(w.x) > 1.0f || fabs(w.y) > 1.0f) { return float4(0.0f); }
    float2 q = (w * 0.5f + 0.5f) * frame;
    // `sampleBilinear`'s coordinate is texel-centred, so the half-pixel comes back off, and the
    // strip's offset with it.
    float2 position = q - 0.5f - origin;
    // 3.
    float4 green = sampleBilinear(source, position);
    float alpha = green.a;
    if (!(alpha > 0.0f)) { return float4(0.0f); }
    float2 fringe = w * params.aberration;
    float4 red = sampleBilinear(source, position + fringe);
    float4 blue = sampleBilinear(source, position - fringe);
    float3 colour = saturate(float3(red.a > 0.0f ? red.r / red.a : 0.0f,
                                    green.g / alpha,
                                    blue.a > 0.0f ? blue.b / blue.a : 0.0f));
    // 4.
    colour *= crtScanline(q.y, params) * crtVignette(n, params);
    colour *= crtMask(q.x, params);
    return float4(saturate(colour) * alpha, alpha);
}

// MARK: Duplicate offset

/// Duplicate Offset's first pass: **the copy, gathered through the box's inverse** —
/// `EffectReference.duplicateResample`'s twin, and `Effect.duplicateSource` in Effect.swift is the
/// `Double` statement both transcribe. The destination pixel's centre in the *frame* (origin plus the
/// local `gid`, plus a half), the box's inverse map about the frame's centre, then a bilinear tap that
/// is transparent outside the buffer. The whole premultiplied texel is carried, so the pass is a
/// picture of the copy in its own right; the combine reads only its alpha.
static inline float4 duplicateResample(texture2d<float, access::read> source,
                                       constant EffectParams &params, uint2 gid) {
    float2 frame = float2(float(params.frameWidth), float(params.frameHeight));
    float2 origin = float2(float(params.originX), float(params.originY));
    float2 centre = frame * 0.5f;
    float2 p = float2(gid) + origin + 0.5f;
    float2 q = p - centre - float2(params.offsetX, params.offsetY);
    float2 turned = float2(params.dupCos * q.x + params.dupSin * q.y,
                           -params.dupSin * q.x + params.dupCos * q.y);
    float2 s = centre + turned * float2(params.dupInverseScaleX, params.dupInverseScaleY);
    // Texel-centred, so the half-pixel comes back off, and the strip's offset with it.
    return sampleBilinearTransparent(source, s - 0.5f - origin);
}

/// Duplicate Offset's second pass: **the colour, blended onto the original where the region is** —
/// `EffectReference.duplicateCombine`'s twin. `original` is the effect's own input (the ink) and
/// `copy` is the first pass. The region's share of the pixel's coverage is correlated, not a product
/// (`Effect.DuplicateOffset`'s doc): rim is `max(oa − da, 0) / oa`, intersection `min(oa, da) / oa`.
/// The blend is `blendChannels`' — the same formula a layer in that mode composites with — on the
/// unpremultiplied original and the flat colour, mixed back by `mix` times that share, and the alpha
/// is written back untouched: the effect never paints outside the drawing.
static inline float4 duplicateCombine(texture2d<float, access::read> copy,
                                      texture2d<float, access::read> original,
                                      constant EffectParams &params, uint2 gid) {
    float4 base = original.read(gid);
    float oa = base.a;
    if (!(oa > 0.0f)) { return float4(0.0f); }
    float da = copy.read(gid).a;
    float share = params.dupRegion == kDuplicateRegionRim ? max(oa - da, 0.0f) / oa : min(oa, da) / oa;
    float amount = params.mix * saturate(share);
    float3 cb = saturate(base.rgb / oa);
    float3 cs = float3(params.colorR, params.colorG, params.colorB);
    float3 blended = blendChannels(params.dupBlendMode, cb, cs);
    float3 colour = mix(cb, blended, amount);
    return float4(saturate(colour) * oa, oa);
}

/// One separable pass: a weighted sum of `2 * taps + 1` samples along `(offsetX, offsetY)`.
///
/// **Premultiplied throughout, and never unpremultiplied.** A convolution is a weighted average, and
/// averaging premultiplied values is the only form of it that is correct across an alpha edge — the
/// argument `sampleBilinear` above already makes for one tap, applied to every tap here. The weights
/// are non-negative and sum to 1, so a valid premultiplied input stays valid (`rgb <= a` survives a
/// convex combination) and there is nothing to re-impose afterwards.
///
/// **The step is checked once for whether it lands on the pixel grid.** The Gaussian's two axis-aligned
/// passes always do; a directional blur's angle generally does not. On-grid taps read one texel,
/// off-grid taps interpolate four. The branch is uniform across the dispatch — it is a property of the
/// parameters, not of the pixel — so it costs nothing and saves the common case four reads a tap.
static inline float4 blur1D(texture2d<float, access::read> source, constant EffectParams &params,
                            constant float *weights, uint2 gid) {
    uint taps = params.taps;
    if (taps == 0u) { return source.read(gid); }

    float2 step = float2(params.offsetX, params.offsetY);
    bool onGrid = step.x == round(step.x) && step.y == round(step.y);
    int2 position = int2(gid);
    float4 sum = source.read(gid) * weights[0];
    for (uint tap = 1u; tap <= taps; ++tap) {
        float2 delta = step * float(tap);
        float4 forward, backward;
        if (onGrid) {
            int2 offset = int2(round(delta));
            forward = texelClamped(source, position.x + offset.x, position.y + offset.y);
            backward = texelClamped(source, position.x - offset.x, position.y - offset.y);
        } else {
            forward = sampleBilinear(source, float2(position) + delta);
            backward = sampleBilinear(source, float2(position) - delta);
        }
        sum += (forward + backward) * weights[tap];
    }
    return sum;
}

/// Bloom's bright pass: the whole premultiplied texel scaled by how far its `Lum` sits above the
/// threshold.
///
/// Scaling the premultiplied vector — rather than the colour — is what puts the brightness into
/// *coverage*, so the blur that follows spreads a dim pixel less than a bright one without either
/// kernel knowing that is what it is doing. `Lum` is read from the unpremultiplied colour, because how
/// bright a pixel is, is a question about its colour and not about how much of it is there.
static inline float4 bloomThreshold(texture2d<float, access::read> source,
                                    constant EffectParams &params, uint2 gid) {
    float4 texel = source.read(gid);
    if (!(texel.a > 0.0f)) { return float4(0.0f); }
    float weight = saturate((lum(saturate(texel.rgb / texel.a)) - params.threshold)
                            / max(1.0f - params.threshold, 1e-4f));
    return texel * weight;
}

/// Bloom's combine: the original image plus the blurred bright pass, additively, in premultiplied space.
///
/// `rgb` is re-clamped against the summed alpha afterwards. Addition can push a channel above the
/// coverage carrying it, which is not a representable premultiplied colour and would surface much later
/// as an unpremultiply above 1 in whatever read the texture next.
///
/// **TODO (60) — the glow is tinted before it is scaled by `intensity` and added.** `colorR/G/B` are
/// the same trailing scalars `outline` binds its stroke colour to, safe to share because the two never
/// run in the same dispatch. Alpha is untouched by the tint — `light.a` is coverage, and `Bloom.color`'s
/// own alpha is ignored by design (`intensity` already says how much glow reaches, tint only recolours
/// it). White `(1,1,1)` is the identity, which is why an untinted bloom renders exactly as it always has.
static inline float4 bloomCombine(texture2d<float, access::read> glow,
                                  texture2d<float, access::read> original,
                                  constant EffectParams &params, uint2 gid) {
    float4 base = original.read(gid);
    float4 light = glow.read(gid);
    float3 tint = float3(params.colorR, params.colorG, params.colorB);
    float alpha = saturate(base.a + light.a * params.intensity);
    return float4(min(saturate(base.rgb + light.rgb * tint * params.intensity), alpha), alpha);
}

/// The 3×3 Sobel gradient magnitude of `Lum`, read on the **premultiplied** texel — never
/// unpremultiplied, the same convention `blur1D` follows — so a coverage edge and a colour edge are the
/// same kind of gradient to this kernel. Clamp-to-edge at the border, matching every other gather here.
///
/// **The alpha is the coverage the kernel was handed, and getting that wrong is what shipped on
/// 2026-08-27.** The output used to be `(m, m, m, m)` unconditionally, so a flat region was `m = 0` —
/// fully transparent, **whatever the backdrop was**. EFFECT_BACKDROP.md §2.2 claimed the opposite
/// (*"with an opaque backdrop flat regions become opaque black"*) and the owner's ruling that Sobel
/// grade the paper was made on that claim; what an artist actually got was a transparent canvas with
/// `paperView` already stood down behind it, which reads as `paddingBackdrop`'s grey.
///
/// So the alpha is `src.a` and the result is an opaque edge map over an opaque image — bright edges on
/// black, which is what an edge detector conventionally is. **`src.a` rather than a literal 1**,
/// because the padding margin is not paper (`testThePaperIsTheArtworkRectAndThePaddingMarginIsNotPaper`)
/// and the accumulator is transparent out there; an opaque literal would paint canvas colour across a
/// margin already ruled not to be canvas. `rgb` is clamped to the alpha that carries it, the same
/// premultiplied re-imposition `bloomCombine` and `sharpenCombine` make.
///
/// For a few hours on 2026-08-27 this was a per-mode choice carried by `params.preserveAlpha`, with
/// `.ink` keeping `(m, m, m, m)`. The owner deleted the mode the same day; see `Effect.input`'s Sobel
/// bullet for the two measurements that killed it.
static inline float4 sobel(texture2d<float, access::read> source, constant EffectParams &params, uint2 gid) {
    int x = int(gid.x), y = int(gid.y);
    float tl = lum(texelClamped(source, x - 1, y - 1).rgb);
    float tc = lum(texelClamped(source, x,     y - 1).rgb);
    float tr = lum(texelClamped(source, x + 1, y - 1).rgb);
    float ml = lum(texelClamped(source, x - 1, y    ).rgb);
    float mr = lum(texelClamped(source, x + 1, y    ).rgb);
    float bl = lum(texelClamped(source, x - 1, y + 1).rgb);
    float bc = lum(texelClamped(source, x,     y + 1).rgb);
    float br = lum(texelClamped(source, x + 1, y + 1).rgb);
    // Gx = [[-1,0,1],[-2,0,2],[-1,0,1]], Gy = [[-1,-2,-1],[0,0,0],[1,2,1]] (y downward).
    float gx = (tr - tl) + 2.0f * (mr - ml) + (br - bl);
    float gy = (bl + 2.0f * bc + br) - (tl + 2.0f * tc + tr);
    float magnitude = sqrt(gx * gx + gy * gy);
    float m = saturate(magnitude * params.amount);
    float alpha = texelClamped(source, x, y).a;
    return float4(float3(min(m, alpha)), alpha);
}

/// Sharpen's combine: `original + amount · (original − blur)`, on the full premultiplied vector —
/// **exactly `bloomCombine`'s shape**, with the blurred pass standing in for the glow and `amount` for
/// the intensity. The difference can be negative as well as positive, so — like an additive bloom — the
/// sum can overshoot `[0, 1]` in either direction (the halo), and is clamped and re-imposed the same way.
static inline float4 sharpenCombine(texture2d<float, access::read> blurred,
                                    texture2d<float, access::read> original,
                                    constant EffectParams &params, uint2 gid) {
    float4 base = original.read(gid);
    float4 blur = blurred.read(gid);
    float4 diff = base - blur;
    float4 out = base + diff * params.amount;
    float alpha = saturate(out.a);
    return float4(min(saturate(out.rgb), alpha), alpha);
}

/// Outline, outside mode: a pixel already in the shape (`alpha > threshold`) is returned unchanged —
/// the containment rule. A pixel outside it becomes fully opaque `(colorR, colorG, colorB, 1)` if some
/// in-shape pixel lies within `amount` (the resolved fractional width — carried here rather than in
/// `taps`, which is a uint and would truncate it) Euclidean pixels away, and is returned unchanged
/// otherwise.
///
/// A direct `O((2r+1)²)` search, not a distance transform — see `Effect.maxOutlineRadius` for why its
/// cost is capped separately from a blur's.
static inline float4 outline(texture2d<float, access::read> source, constant EffectParams &params, uint2 gid) {
    float4 src = source.read(gid);
    if (src.a > params.threshold) { return src; }

    int width = int(source.get_width()), height = int(source.get_height());
    int x = int(gid.x), y = int(gid.y);
    float radius = params.amount;
    float radiusSquared = radius * radius;
    int searchRadius = int(ceil(radius));

    bool found = false;
    for (int dy = -searchRadius; dy <= searchRadius && !found; ++dy) {
        for (int dx = -searchRadius; dx <= searchRadius; ++dx) {
            if (float(dx * dx + dy * dy) > radiusSquared) { continue; }
            int nx = x + dx, ny = y + dy;
            if (nx < 0 || nx >= width || ny < 0 || ny >= height) { continue; }
            if (source.read(uint2(uint(nx), uint(ny))).a > params.threshold) { found = true; break; }
        }
    }
    if (!found) { return src; }
    return float4(params.colorR, params.colorG, params.colorB, 1.0f);
}

// MARK: Glare

/// **Every streak direction, gathered from the bright pass and summed** — `EffectReference.
/// glareStreaks`'s twin, and `Effect.Glare`'s doc (point 3) is the sentence both transcribe: the
/// contract hands a pass only its predecessor and the effect's unchanged original, never a *named*
/// earlier pass, so this loops over every direction inside one dispatch rather than chaining `N`
/// blur-kind passes, which would each blur the direction before it instead of the shared bright
/// texture. The centre tap is read once; each of `glareStreakCount` directions adds its own
/// forward/backward taps, weighted by the fade decay in `weights` — `blur1D`'s own loop, run `count`
/// times into one running sum.
static inline float4 glareStreaks(texture2d<float, access::read> source, constant EffectParams &params,
                                  constant float *weights, uint2 gid) {
    uint taps = params.taps;
    uint count = params.glareStreakCount;
    float4 sum = source.read(gid) * weights[0];
    if (taps > 0u && count > 0u) {
        float2 position = float2(gid);
        for (uint i = 0u; i < count; ++i) {
            float angle = params.glareAngle + float(i) * params.glareAngleStep;
            float2 step = float2(cos(angle), sin(angle));
            for (uint tap = 1u; tap <= taps; ++tap) {
                float2 delta = step * float(tap);
                float4 forward = sampleBilinear(source, position + delta);
                float4 backward = sampleBilinear(source, position - delta);
                sum += (forward + backward) * weights[tap];
            }
        }
    }
    return sum;
}

// MARK: Lens blur

/// **The lens blur's gather, either pass** — `EffectReference.lensBlur`'s twin; `Effect.LensBlur`'s
/// rulings 1 and 2 are the sentences both transcribe. `offsets` is both sample sets resolved in Swift
/// (`(dx, dy)` pairs, pixels, riding the `weights` binding), `sampleBase` where this pass's begins and
/// `taps` how many are live — 0 at a zero radius, which is the identity exactly. Each sample is a
/// bilinear clamp-to-edge tap, weighted `1 + boost · saturate((Lum − threshold) / (1 − threshold))` on
/// its own premultiplied brightness (the fill pass carries `amount` 0 and weighs nothing), and the
/// pixel is the weighted mean: a highlight outweighs the dark round it, which is what makes a bright
/// point a bright disc. A convex combination, so `rgb ≤ a` survives with nothing to re-impose.
static inline float4 lensBlur(texture2d<float, access::read> source, constant EffectParams &params,
                              constant float *offsets, uint2 gid) {
    uint samples = params.taps;
    if (samples == 0u) { return source.read(gid); }
    uint base = params.sampleBase;
    float span = max(1.0f - params.threshold, 1e-4f);
    float2 position = float2(gid);
    float4 sum = float4(0.0f);
    float total = 0.0f;
    for (uint i = 0u; i < samples; ++i) {
        float2 offset = float2(offsets[2u * (base + i)], offsets[2u * (base + i) + 1u]);
        float4 s = sampleBilinear(source, position + offset);
        float w = 1.0f + params.amount * saturate((lum(s.rgb) - params.threshold) / span);
        sum += s * w;
        total += w;
    }
    return sum / total;
}

/// One pass of one effect over one texture — the kernel both §4.4 wrappers reach, and the only one they
/// need whether the effect runs once or four times.
///
/// `original` is the effect's own input, unchanged by any earlier pass, and equals `source` on pass 0.
/// Only the three combines (`kEffectBloomCombine`, `kEffectSharpenCombine`, `kEffectDuplicateCombine`)
/// read it, but it is bound for every pass so the binding contract does not vary by kind — the same rule `lut` follows, and `recolor` (one zeroed entry for every effect but
/// the recolour) follows it too.
///
/// Dispatched with `dispatchThreads` like every kernel above, so out-of-bounds threads are never
/// launched and there is no bounds check to pay for.
kernel void applyEffect(texture2d<float, access::read>  source   [[texture(0)]],
                        texture2d<float, access::write> result   [[texture(1)]],
                        texture2d<float, access::read>  original [[texture(2)]],
                        constant uint                  &kind     [[buffer(0)]],
                        constant EffectParams          &params   [[buffer(1)]],
                        constant uchar4                *lut      [[buffer(2)]],
                        constant float                 *weights  [[buffer(3)]],
                        constant RecolorTableEntry     *recolor  [[buffer(4)]],
                        uint2 gid [[thread_position_in_grid]])
{
    // The kernels that read a neighbourhood, or a second texture, need the alpha of texels other than
    // this one — so they answer for the whole pixel rather than fitting the unpremultiply / regrade /
    // re-premultiply wrapper below.
    if (kind == kEffectChromaticAberration) {
        result.write(chromaticAberration(source, params, gid), gid);
        return;
    }
    if (kind == kEffectBlur1D) {
        result.write(blur1D(source, params, weights, gid), gid);
        return;
    }
    if (kind == kEffectBloomThreshold) {
        result.write(bloomThreshold(source, params, gid), gid);
        return;
    }
    if (kind == kEffectBloomCombine) {
        result.write(bloomCombine(source, original, params, gid), gid);
        return;
    }
    if (kind == kEffectSobel) {
        result.write(sobel(source, params, gid), gid);
        return;
    }
    if (kind == kEffectSharpenCombine) {
        result.write(sharpenCombine(source, original, params, gid), gid);
        return;
    }
    if (kind == kEffectOutline) {
        result.write(outline(source, params, gid), gid);
        return;
    }
    if (kind == kEffectCRTScreen) {
        result.write(crtScreen(source, params, gid), gid);
        return;
    }
    if (kind == kEffectDuplicateResample) {
        result.write(duplicateResample(source, params, gid), gid);
        return;
    }
    if (kind == kEffectDuplicateCombine) {
        result.write(duplicateCombine(source, original, params, gid), gid);
        return;
    }
    if (kind == kEffectGlareStreaks) {
        result.write(glareStreaks(source, params, weights, gid), gid);
        return;
    }
    if (kind == kEffectLensBlur) {
        result.write(lensBlur(source, params, weights, gid), gid);
        return;
    }

    float4 src = source.read(gid);
    float alpha = src.a;
    // A fully transparent pixel has no colour to unpremultiply, and both backends have to give the
    // same non-answer.
    if (!(alpha > 0.0f)) { result.write(float4(0.0f), gid); return; }

    float3 colour = saturate(src.rgb / alpha);
    // **The frame coordinate, not this buffer's.** A strip is a window onto the frame (RENDER.md
    // §3.8) and `originX/originY` is where it sits; noise and a dithered posterize are functions of
    // absolute position, so a strip that passed `gid` would restart its grain at every seam.
    float3 graded = saturate(effectChannels(kind, params, lut, recolor, colour,
                                            gid + uint2(params.originX, params.originY)));
    result.write(float4(graded * alpha, alpha), gid);
}

// MARK: - The projective warp
//
// ADD_TEXT.md §3 stage 5's bake. One dispatch, one destination pixel per thread, the inverse
// homography and a `1/w` divide — "the same function shape as the existing `sampleBilinear()` /
// `texelClamped()` helpers".
//
// **A compute kernel doing its own perspective divide is the only thing that fits this codebase, and
// it fits cleanly.** ADD_TEXT.md §1: there are zero `MTLRenderPipelineState` and zero
// `drawPrimitives` in the tree and 29 `MTLComputePipelineState` hits, so there is no rasteriser to
// hand a quad to and no vertex stage to interpolate `1/w` for us. §2 records why Core Image's
// `CIPerspectiveTransform` was rejected rather than adopted: it would bring a `CIContext` with its
// own device, queue, kernel cache and intermediate pool, unbudgeted and invisible to
// `CompositorBudget.hasHeadroom`, into a process sized against 192 MiB on a 3 GB device where jetsam
// rather than `makeTexture` is the failure mode.

/// The nine floats of the inverse homography, destination texels to source texels.
///
/// The destination's origin and its scale are folded in on the Swift side (`ImageWarp.inverseTexelMap`)
/// rather than passed separately, so there is exactly one place the composition can be wrong and both
/// backends read the same nine numbers. Layout must match `WarpParams` in `Engine/ImageWarp.swift`.
struct WarpParams {
    float m0, m1, m2;
    float m3, m4, m5;
    float m6, m7, m8;
};

/// One destination pixel of a projective warp.
///
/// The rule, stated identically in `ImageWarp.warp`'s doc comment so the two implementations can be
/// checked against one sentence rather than against each other's code:
///
/// 1. The destination pixel's **centre** is `(x + 0.5, y + 0.5)`.
/// 2. `w = m6·x + m7·y + m8`; **discard where `w <= 0`** — the far side of the vanishing line, which
///    has no source at all. Writing transparent there rather than sampling something is what keeps a
///    corner dragged past the horizon from producing plausible-looking garbage.
/// 3. `(u, v)` is the numerator over `w`, in source texel coordinates.
/// 4. Bilinear over the four texels around `(u − 0.5, v − 0.5)`, transparent outside.
kernel void warpHomography(texture2d<float, access::read>  source [[texture(0)]],
                           texture2d<float, access::write> result [[texture(1)]],
                           constant WarpParams &params [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= result.get_width() || gid.y >= result.get_height()) { return; }
    float2 p = float2(gid) + 0.5f;
    float w = params.m6 * p.x + params.m7 * p.y + params.m8;
    if (!(w > 0.0f)) { result.write(float4(0.0f), gid); return; }
    float inv = 1.0f / w;
    float u = (params.m0 * p.x + params.m1 * p.y + params.m2) * inv;
    float v = (params.m3 * p.x + params.m4 * p.y + params.m5) * inv;
    result.write(sampleBilinearTransparent(source, float2(u, v) - 0.5f), gid);
}

// Raster backing uses one explicit Lanczos3 filter in full images and cropped previews. Core
// Graphics' high filter depends on the full input extent; the extent here only bounds reads.
struct RasterWarpParams {
    WarpParams map;
    int sourceX, sourceY, destinationX, destinationY;
};

static inline float rasterLanczos(float x) {
    x = abs(x);
    if (x < 1e-6f) { return 1.0f; }
    if (x >= 3.0f) { return 0.0f; }
    float p = M_PI_F * x;
    return sin(p) * sin(p / 3.0f) / (p * p / 3.0f);
}

// Poisson summation bounds this integral normalization's two-axis error below 0.009 of an
// RGBA8 step at scale <= 1/32. Above it, at most 192 weights are summed. See PERFORMANCE §36.
static inline float rasterNormalization(float uv, float scale, int lo, int hi) {
    if (scale <= 1.0f / 32.0f) { return 0.9970553459543397f / scale; }
    float sum = 0;
    for (int i = lo; i <= hi; ++i) { sum += rasterLanczos((uv - i) * scale); }
    return sum;
}

/// The Lanczos3 sum over source texels `start`…`end` (global source coordinates; the texture's first texel
/// is `origin`), unnormalised — one pixel's whole footprint on one thread. `warpRasterLanczos` and
/// `warpThroughMap`'s Lanczos filter both sum through this.
static inline float4 rasterLanczosSum(texture2d<float, access::read> source, float2 uv, float2 scale,
                                      int2 start, int2 end, int2 origin) {
    float4 value = 0;
    for (int y = start.y; y <= end.y; ++y) {
        float wy = rasterLanczos((uv.y - y) * scale.y);
        for (int x = start.x; x <= end.x; ++x) {
            value += source.read(uint2(int2(x, y) - origin)) * (rasterLanczos((uv.x - x) * scale.x) * wy);
        }
    }
    return value;
}

static inline float4 rasterQuantize(float4 value, float norm) {
    value = clamp(round(value / norm * 255.0f) / 255.0f, float4(0), float4(1));
    value.xyz = min(value.xyz, float3(value.w));
    return value;
}

kernel void warpRasterLanczos(texture2d<float, access::read> source [[texture(0)]],
                              texture2d<float, access::write> result [[texture(1)]],
                              constant RasterWarpParams &params [[buffer(0)]],
                              uint2 gid [[thread_position_in_grid]],
                              uint lane [[thread_index_in_simdgroup]],
                              uint lanes [[threads_per_simdgroup]]) {
    // The dispatch fills complete SIMD groups, including a masked tail. Every lane must reach
    // the cooperative reduction even when its own pixel is outside the output or behind a horizon.
    bool output = gid.x < result.get_width() && gid.y < result.get_height();
    float2 p = float2(int2(gid) + int2(params.destinationX, params.destinationY)) + 0.5f;
    constant WarpParams &m = params.map;
    float w = m.m6 * p.x + m.m7 * p.y + m.m8;
    bool valid = output && w > 0;
    float2 q = valid ? float2(m.m0 * p.x + m.m1 * p.y + m.m2, m.m3 * p.x + m.m4 * p.y + m.m5) / w : float2(0);
    float2 dx = valid ? (float2(m.m0, m.m3) - q * m.m6) / w : float2(0);
    float2 dy = valid ? (float2(m.m1, m.m4) - q * m.m7) / w : float2(0);
    // Each source-axis footprint follows the local inverse Jacobian, including perspective.
    float2 scale = 1.0f / max(float2(1), float2(length(float2(dx.x, dy.x)), length(float2(dx.y, dy.y))));
    float2 uv = q - 0.5f, radius = 3.0f / scale;
    int2 lo = int2(ceil(uv - radius)), hi = int2(floor(uv + radius));
    int2 origin(params.sourceX, params.sourceY);
    int2 start = max(lo, origin), end = min(hi, origin + int2(source.get_width(), source.get_height()) - 1);
    bool ink = valid && all(start <= end);
    float norm = ink ? rasterNormalization(uv.x, scale.x, lo.x, hi.x)
                    * rasterNormalization(uv.y, scale.y, lo.y, hi.y) : 1;
    int row = max(0, end.x - start.x + 1), count = row * max(0, end.y - start.y + 1);
    // This changes work distribution only, never support or quality. Bounds are global source
    // coordinates, so a full image and every crop choose the same summation for the same pixel.
    bool wide = ink && count > 1024;
    float4 value = (ink && !wide) ? rasterLanczosSum(source, uv, scale, start, end, origin) : float4(0);
    if (output && !wide) { result.write(rasterQuantize(value, norm), gid); }
    if (simd_any(wide)) {
        for (uint owner = 0; owner < lanes; ++owner) {
            if (!simd_shuffle(uint(wide), owner)) { continue; }
            float2 u = simd_shuffle(uv, owner), s = simd_shuffle(scale, owner);
            int2 first = simd_shuffle(start, owner);
            int2 last = simd_shuffle(end, owner);
            float4 sum = 0;
            for (int y = first.y; y <= last.y; ++y) {
                float wy = rasterLanczos((u.y - y) * s.y);
                for (int x = first.x + int(lane); x <= last.x; x += int(lanes)) {
                    sum += source.read(uint2(int2(x, y) - origin)) * (rasterLanczos((u.x - x) * s.x) * wy);
                }
            }
            sum = simd_sum(sum);
            if (lane == owner) { result.write(rasterQuantize(sum, norm), gid); }
        }
    }
}

// MARK: - The shared warp stage (LIQUIFY.md §4, `Engine/Warp/`)
//
// One destination texel per thread, its source read from an inverse map instead of a matrix: Liquify's
// dabs and Puppet's lattice write the map, this resamples the picture through it once. The sampler is
// `sampleBilinearTransparent`, the one `warpHomography` uses, or — Puppet's choice (PUPPET_WARP.md §3.5) — the
// Move's Lanczos3 (`rasterLanczosSum`, the one `warpRasterLanczos` sums through) with its footprint from the
// map's own per-texel Jacobian. A filter parameter, not a second kernel or sampler.

/// One map tile's worth of a dispatch. Layout must match `MapWarpParams` in `Engine/Warp/WarpThroughMap.swift`.
struct MapWarpParams {
    int regionX, regionY;       // the region's first destination texel
    int width, height;          // the region's size
    int tileX, tileY;           // the map tile's first destination texel
    int outputX, outputY;       // where the region's first texel lands in `result`
    int sourceX, sourceY;       // the source texture's first texel, in source texel space
    int hasTile;                // 0: an unwritten tile, the base alone
    int tileSide;
    float scaleX, scaleY, offsetX, offsetY;  // the map's base
    int filter;                 // 0: bilinear (Liquify); 1: Lanczos3 with the map's footprint (Puppet)
};

/// Whether a displacement is a producer's "no source here" (`WarpMap.noSource`): the texel stays clear.
static inline bool mapHasNoSource(float2 d) { return d.x < -1.0e8f; }

/// The rule, stated as `WarpMap.source(at:)` states it: the destination texel's centre `p`, its source
/// `s = fma(scale, p, offset) + d` in Float, then bilinear around `s − sourceOrigin − 0.5`, transparent
/// outside the source.
kernel void warpThroughMap(texture2d<float, access::read>  source [[texture(0)]],
                           texture2d<float, access::write> result [[texture(1)]],
                           constant MapWarpParams &params [[buffer(0)]],
                           device const float2 *tile [[buffer(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (int(gid.x) >= params.width || int(gid.y) >= params.height) { return; }
    int2 texel = int2(gid) + int2(params.regionX, params.regionY);
    float2 p = float2(texel) + 0.5f;
    float2 s = fma(float2(params.scaleX, params.scaleY), p, float2(params.offsetX, params.offsetY));
    if (params.hasTile != 0) {
        int2 t = texel - int2(params.tileX, params.tileY);
        s += tile[t.y * params.tileSide + t.x];
    }
    uint2 out = uint2(int2(gid) + int2(params.outputX, params.outputY));
    if (params.filter == 0) {
        float2 local = s - float2(float(params.sourceX), float(params.sourceY));
        result.write(sampleBilinearTransparent(source, local - 0.5f), out);
        return;
    }
    // Lanczos3. The footprint per source axis follows the map's local Jacobian — its neighbours' sources,
    // read in the same tile (one-sided at the tile's edge and beside a texel with no source).
    int2 t = texel - int2(params.tileX, params.tileY);
    if (params.hasTile != 0 && mapHasNoSource(tile[t.y * params.tileSide + t.x])) { result.write(float4(0), out); return; }
    float2 dx = float2(params.scaleX, 0), dy = float2(0, params.scaleY);
    if (params.hasTile != 0) {
        int side = params.tileSide;
        int2 step = int2(t.x + 1 < side ? 1 : -1, t.y + 1 < side ? 1 : -1);
        for (int axis = 0; axis < 2; ++axis) {
            int2 o = axis == 0 ? int2(step.x, 0) : int2(0, step.y);
            float2 n = tile[(t.y + o.y) * side + (t.x + o.x)];
            if (mapHasNoSource(n)) {
                int2 back = t - o;
                if (back.x < 0 || back.y < 0 || back.x >= side || back.y >= side) { continue; }
                n = tile[back.y * side + back.x];
                if (mapHasNoSource(n)) { continue; }
                o = -o;
            }
            float2 base = fma(float2(params.scaleX, params.scaleY), p + float2(o), float2(params.offsetX, params.offsetY));
            float2 derivative = (base + n - s) / float(o.x + o.y);
            if (axis == 0) { dx = derivative; } else { dy = derivative; }
        }
    }
    float2 scale = 1.0f / max(float2(1), float2(length(float2(dx.x, dy.x)), length(float2(dx.y, dy.y))));
    float2 uv = s - 0.5f, radius = 3.0f / scale;
    int2 lo = int2(ceil(uv - radius)), hi = int2(floor(uv + radius));
    int2 origin(params.sourceX, params.sourceY);
    int2 start = max(lo, origin), end = min(hi, origin + int2(source.get_width(), source.get_height()) - 1);
    if (!all(start <= end)) { result.write(float4(0), out); return; }
    float norm = rasterNormalization(uv.x, scale.x, lo.x, hi.x) * rasterNormalization(uv.y, scale.y, lo.y, hi.y);
    result.write(rasterQuantize(rasterLanczosSum(source, uv, scale, start, end, origin), norm), out);
}

// MARK: - liquifyDabs: Liquify's map producer (LIQUIFY.md §3 rule 4, §4)

/// One Liquify gesture's global terms, in `LiquifyDabs.Params`' layout (scalars only, so Swift and Metal agree
/// without padding rules). Field points are relative to the batch's field origin; pixel points to the scratch.
struct LiquifyDabsParams {
    int mode;              // 0 push, 1 pinch, 2 expand, 3 twirl
    float power;
    int hasBridge;
    float f0, f1, f2, f3, f4, f5, f6, f7, f8;   // scratch pixel → field, a…i
    float p0, p1, p2, p3, p4, p5, p6, p7, p8;   // field → scratch pixel
    int hasPaper;
    float paperSide, paperDepth, paperPhaseX, paperPhaseY;
    int hasSelection;
    float selectionX, selectionY;              // the selection texture's first texel corner, field
};

/// One dab, in `LiquifyDabs.Dab`'s layout — `LiquifyField.Step` in Float (its region fields are unused by `liquifyBatch`).
struct LiquifyDab {
    float centreX, centreY, travelX, travelY;
    float boxMinX, boxMinY, boxMaxX, boxMaxY;
    float radius, alpha, hardness, cosine, sine, tipCentre, grabCore;
    int kind;              // 0 no tip, 1 round, 2 image
    int substeps;
    int regionX, regionY, regionWidth, regionHeight;
};

static inline float2 liquifyProject(float a, float b, float c, float d, float e, float f,
                                    float g, float h, float i, float2 p) {
    float w = g * p.x + h * p.y + i;
    return float2(a * p.x + b * p.y + c, d * p.x + e * p.y + f) / w;
}

/// `LiquifyField.AlphaMask.sample(x:y:repeating:)` in Float.
static inline float liquifyMask(texture2d<float, access::read> mask, float u, float v, bool repeating) {
    if (!(u >= 0.0f && v >= 0.0f && u <= 1.0f && v <= 1.0f)) { return 0.0f; }
    int width = int(mask.get_width()), height = int(mask.get_height());
    float px = u * float(width) - 0.5f, py = v * float(height) - 0.5f;
    float bx = floor(px), by = floor(py);
    float fx = px - bx, fy = py - by;
    int ix = int(bx), iy = int(by);
    float t[4];
    for (int k = 0; k < 4; k++) {
        int x = ix + (k & 1), y = iy + (k >> 1);
        if (repeating) {
            x = (x % width + width) % width; y = (y % height + height) % height;
            t[k] = mask.read(uint2(uint(x), uint(y))).r;
        } else {
            t[k] = (x >= 0 && x < width && y >= 0 && y < height) ? mask.read(uint2(uint(x), uint(y))).r : 0.0f;
        }
    }
    return (t[0] * (1.0f - fx) + t[1] * fx) * (1.0f - fy) + (t[2] * (1.0f - fx) + t[3] * fx) * fy;
}

static inline float liquifyTip(constant LiquifyDab &dab, texture2d<float, access::read> tipMask, float2 radial) {
    if (dab.kind == 1) {
        float fraction = length(radial) / dab.radius;
        if (fraction >= 1.0f) { return 0.0f; }
        float core = clamp(dab.hardness, 0.0f, 1.0f);
        return fraction <= core ? 1.0f : (1.0f - fraction) / (1.0f - core);
    }
    if (dab.kind == 2) {
        float x = dab.cosine * radial.x + dab.sine * radial.y;
        float y = -dab.sine * radial.x + dab.cosine * radial.y;
        float u = x / (dab.radius * 2.0f) + 0.5f, v = y / (dab.radius * 2.0f) + 0.5f;
        float edge = clamp(min(min(u, 1.0f - u), min(v, 1.0f - v)) * dab.radius * 2.0f, 0.0f, 1.0f);
        return liquifyMask(tipMask, u, v, false) * edge;
    }
    return 0.0f;
}

/// What substep `j` of `dab` moves the field point `z` by — `LiquifyField.displacement(_:substep:at:)` in Float.
/// The selection's wall is its rasterised coverage (`LiquifyDabs.selectionCoverage`), zero outside.
static inline float2 liquifyDisplacement(constant LiquifyDabsParams &params, constant LiquifyDab &dab,
                                         texture2d<float, access::read> tipMask,
                                         texture2d<float, access::read> paper,
                                         texture2d<float, access::read> selection, int j, float2 z) {
    float n = float(dab.substeps);
    float2 centre = float2(dab.centreX, dab.centreY);
    float2 offset = float2(0.0f);
    if (params.mode == 0) { offset = float2(dab.travelX, dab.travelY) * (float(j) / n); }
    float2 boxMin = float2(dab.boxMinX, dab.boxMinY) + offset, boxMax = float2(dab.boxMaxX, dab.boxMaxY) + offset;
    if (!(z.x >= boxMin.x && z.x < boxMax.x && z.y >= boxMin.y && z.y < boxMax.y)) { return float2(0.0f); }
    float wall = 1.0f;
    if (params.hasSelection != 0) {
        wall = sampleBilinearTransparent(selection, z - float2(params.selectionX, params.selectionY) - 0.5f).r;
        if (wall <= 0.0f) { return float2(0.0f); }
    }
    float grain = 1.0f;
    if (params.hasPaper != 0) {
        float u = params.paperPhaseX + z.x / params.paperSide, v = params.paperPhaseY + z.y / params.paperSide;
        grain = 1.0f - params.paperDepth * (1.0f - liquifyMask(paper, u - floor(u), v - floor(v), true));
    }
    float2 radial = z - (centre + offset);
    float tip = liquifyTip(dab, tipMask, radial);
    if (params.mode == 0) {
        if (dab.kind == 2) { tip = dab.tipCentre > 0.0f ? min(1.0f, tip / dab.tipCentre) : 0.0f; }
        tip += (1.0f - tip) * clamp(2.0f - length(radial) / dab.grabCore, 0.0f, 1.0f);
        if (tip <= 0.0f) { return float2(0.0f); }
        float w = tip * (1.0f - (1.0f - grain) * (1.0f - tip)) * wall;
        return float2(dab.travelX, dab.travelY) * (w / n);
    }
    float strength = tip * dab.alpha * grain * params.power * wall;
    if (strength <= 0.0f) { return float2(0.0f); }
    float2 raw = params.mode == 1 ? -radial * 0.08f
               : params.mode == 2 ? radial * 0.08f
               : float2(-radial.y, radial.x) * 0.08f;
    float rawLength = length(raw);
    float scale = rawLength > 0.0f ? min(1.0f, dab.radius * 0.08f / rawLength) * strength / n : 0.0f;
    return raw * scale;
}

/// One batch's dispatch, in `LiquifyDabs.BatchShape`'s layout.
struct LiquifyBatchShape {
    int regionX, regionY, width, height;   // scratch texels written
    int count;                             // dabs in the buffer
};

/// **`M ← M ∘ D₁⁻¹ ∘ … ∘ Dₙ⁻¹` for one batch of dabs** over the texels of its region (LIQUIFY.md §3 rule 4). For
/// each scratch texel: carry its centre into the field, undo every dab of the batch whose reach holds the point,
/// last first — each dab's substeps last first, each by fixed-point iteration, which rule 3's substep bound makes
/// contracting — carry the result back, and read the old map there once. A texel no dab moves copies its old value
/// exactly. `LiquifyDabs.referenceApply` is this in double precision, and says why the read is once a batch.
kernel void liquifyBatch(texture2d<float, access::read>  source [[texture(0)]],
                         texture2d<float, access::write> result [[texture(1)]],
                         texture2d<float, access::read>  tipMask [[texture(2)]],
                         texture2d<float, access::read>  paper [[texture(3)]],
                         texture2d<float, access::read>  selection [[texture(4)]],
                         constant LiquifyDabsParams &params [[buffer(0)]],
                         constant LiquifyDab *dabs [[buffer(1)]],
                         constant LiquifyBatchShape &shape [[buffer(2)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (int(gid.x) >= shape.width || int(gid.y) >= shape.height) { return; }
    int2 texel = int2(gid) + int2(shape.regionX, shape.regionY);
    float2 p = float2(texel) + 0.5f;
    float2 z = params.hasBridge != 0
        ? liquifyProject(params.f0, params.f1, params.f2, params.f3, params.f4, params.f5, params.f6, params.f7, params.f8, p)
        : p;
    float2 x = z;
    for (int i = shape.count - 1; i >= 0; i--) {
        constant LiquifyDab &dab = dabs[i];
        float2 boxMin = float2(dab.boxMinX, dab.boxMinY), boxMax = float2(dab.boxMaxX, dab.boxMaxY);
        if (params.mode == 0) {
            float2 travel = float2(dab.travelX, dab.travelY);
            boxMin = min(boxMin, boxMin + travel); boxMax = max(boxMax, boxMax + travel);
        }
        if (!(x.x >= boxMin.x - 1.0f && x.x <= boxMax.x + 1.0f && x.y >= boxMin.y - 1.0f && x.y <= boxMax.y + 1.0f)) { continue; }
        for (int j = dab.substeps - 1; j >= 0; j--) {
            float2 target = x;
            for (int k = 0; k < 32; k++) {
                float2 next = target - liquifyDisplacement(params, dab, tipMask, paper, selection, j, x);
                float2 change = next - x;
                x = next;
                if (dot(change, change) < 1e-10f) { break; }
            }
        }
    }
    float2 value;
    if (all(x == z)) {
        value = source.read(uint2(texel)).xy;
    } else {
        float2 q = params.hasBridge != 0
            ? liquifyProject(params.p0, params.p1, params.p2, params.p3, params.p4, params.p5, params.p6, params.p7, params.p8, x)
            : x;
        value = sampleBilinearTransparent(source, q - 0.5f).xy + (q - p);
    }
    result.write(float4(value, 0.0f, 0.0f), uint2(texel));
}

/// One map tile cell's part of a region, between the tile's displacements and a scratch texture.
struct WarpMapCopyParams {
    int regionX, regionY, width, height;   // map texels
    int tileX, tileY, tileSide, hasTile;
    int scratchX, scratchY;                // the scratch's first texel, map texels
};

/// Copies a tile's displacements (zero for an unwritten cell) into both ping-pong scratches.
kernel void warpMapGather(texture2d<float, access::write> first [[texture(0)]],
                          texture2d<float, access::write> second [[texture(1)]],
                          constant WarpMapCopyParams &params [[buffer(0)]],
                          device const float2 *tile [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (int(gid.x) >= params.width || int(gid.y) >= params.height) { return; }
    int2 texel = int2(gid) + int2(params.regionX, params.regionY);
    float2 d = float2(0.0f);
    if (params.hasTile != 0) {
        int2 t = texel - int2(params.tileX, params.tileY);
        d = tile[t.y * params.tileSide + t.x];
    }
    uint2 at = uint2(texel - int2(params.scratchX, params.scratchY));
    first.write(float4(d, 0.0f, 0.0f), at);
    second.write(float4(d, 0.0f, 0.0f), at);
}

/// Writes a scratch's displacements back into a tile.
kernel void warpMapScatter(texture2d<float, access::read> scratch [[texture(0)]],
                           constant WarpMapCopyParams &params [[buffer(0)]],
                           device float2 *tile [[buffer(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (int(gid.x) >= params.width || int(gid.y) >= params.height) { return; }
    int2 texel = int2(gid) + int2(params.regionX, params.regionY);
    int2 t = texel - int2(params.tileX, params.tileY);
    tile[t.y * params.tileSide + t.x] = scratch.read(uint2(texel - int2(params.scratchX, params.scratchY))).xy;
}
