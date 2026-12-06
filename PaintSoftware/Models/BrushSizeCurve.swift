import Foundation

/// TODO items (79) and (194) — the map between the side toolbar's vertical slider position and a brush
/// size expressed as a fraction of the canvas's shorter side (`CanvasManager.brushSizeReferenceExtent`
/// says why the shorter side and not the diagonal or the longer one).
///
/// **The ends (owner, Dec 6, TODO 194):** the bottom is **one canvas pixel on every canvas**, the top is
/// the shorter side. A fraction floor (it was 0.1 %) is 5 px at 5000² and 16 px at 16k, which is too
/// coarse where fine line work is drawn, so the floor is absolute and the *fraction* it works out to
/// depends on the canvas: a curve is built from the extent it serves (`CanvasManager.brushSizeCurve`),
/// never a second copy per canvas.
///
/// **The owner's own words (TODO 79): *"Experiment with making it logarithmic to its actual size to
/// offer finer control on smaller brushes, though I probably have to experience it to decide if I like
/// it or a simple linear scale."*** They may ask for linear instead, so the whole of that decision lives
/// in `percent(forSliderPosition:)` below and nowhere else — `CanvasManager.sizeSliderPosition` and the
/// side toolbar never see a slider position and a percentage in the same expression. Swapping to linear
/// is one line: replace the `pow` below with `minPercent + (maxPercent - minPercent) * t`, and its
/// inverse in `sliderPosition(forPercent:)` with the matching `(percent - minPercent) / (maxPercent -
/// minPercent)`. **Do not add a toggle between the two** — the owner asked for a one-line change, not a
/// setting.
struct BrushSizeCurve: Equatable {
    /// The slider's bottom, in canvas points — one canvas pixel (the buffer is 1:1 with canvas points).
    /// `BrushStamper` draws a dab down to 0.5 pt wide and spaces dabs at least 1 pt apart, so a brush
    /// this small still lays a continuous line.
    static let floorSize: CGFloat = 1
    /// The slider's top — **100%** of the canvas's shorter side, i.e. a brush as wide as the canvas
    /// is short. TODO (79)'s definition of "100%."
    static let maxPercent: Double = 1.0

    /// The slider's bottom as a fraction of the shorter side. Never above `maxPercent`: a canvas no
    /// larger than the floor has one size, and the slider sits at its bottom.
    let minPercent: Double

    /// A curve for a canvas whose shorter side is `extent` canvas points.
    init(extent: CGFloat) {
        minPercent = min(Double(Self.floorSize / max(extent, Self.floorSize)), Self.maxPercent)
    }

    /// Slider position `t` (0...1, clamped) to a fraction of the canvas's shorter side
    /// (`minPercent...1`).
    ///
    /// `size = min · (max/min)^t` — the owner's own formula from the TODO 79 brief. At `t == 0` this is
    /// `minPercent`; at `t == 1` it is `maxPercent`; in between, equal *steps* of `t` are equal
    /// *ratios* of size rather than equal differences, which is what spends most of the slider's
    /// travel on the small end.
    func percent(forSliderPosition t: Double) -> Double {
        let clamped = t.clamped(to: 0...1)
        return minPercent * pow(Self.maxPercent / minPercent, clamped)
    }

    /// The inverse of `percent(forSliderPosition:)` — a fraction of the canvas's shorter side back
    /// to the slider position that would produce it. Clamps into range first, so a `brushSize` set
    /// from outside the slider (a brush preset, a persisted document) that lands below the floor or
    /// above the ceiling still gives the slider a position to sit at rather than a NaN from `log` of
    /// a non-positive number — it just cannot itself express anything finer or larger until dragged.
    /// A canvas with no range (`minPercent == maxPercent`) rests at the bottom.
    func sliderPosition(forPercent percent: Double) -> Double {
        guard minPercent < Self.maxPercent else { return 0 }
        let clamped = percent.clamped(to: minPercent...Self.maxPercent)
        return log(clamped / minPercent) / log(Self.maxPercent / minPercent)
    }
}

extension Comparable {
    /// Small, local, and deliberately not `Swift.clamp` (there is no such stdlib function) — used
    /// only by the two functions above, which both need "clamp into a `ClosedRange`" and neither
    /// wanted to spell `Swift.min(Swift.max(x, range.lowerBound), range.upperBound)` twice.
    func clamped(to range: ClosedRange<Self>) -> Self {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
