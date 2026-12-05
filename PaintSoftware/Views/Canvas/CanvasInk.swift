import ObjectiveC
import UIKit

/// **How ink at canvas resolution reaches Core Animation: by `CanvasFilter`'s rule, run by the render
/// server** — the stroke under the pen (`StrokeCanvasView.scratchView`), the strokes held until their
/// base lands (`UnlandedInk`) and a take's trail (`CanvasView.updateTimingInk`). Each is shown over a
/// picture `BakedFrameWindow.draw` made by the same rule, and is replaced by it when the base or the
/// bake lands, so the two must be the same pixels (`CanvasFilter`'s comment has the measurement).
///
/// The layer samples bilinearly (`.linear`), never trilinearly: Core Animation's mipmap blend is a
/// third resampler no picture path can reproduce, and was the 20-of-255 edge every stroke changed by
/// at its landing on the iPad 9. Shrunk past half, bilinear alone would read one texel in four and
/// thin ink would vanish at fit zoom — so the layer is handed the ink's box level instead
/// (`CanvasFilter.LevelTiles`), cut on the canvas's grid and made again only where the ink changed.
/// (Main-actor by the app's default isolation; not marked, so the logic tests can compile
/// `UnlandedInk`, which uses it, in their nonisolated target.)
enum CanvasInk {

    /// The filters every ink layer carries: crisp magnified, bilinear shrunk.
    static func configure(_ layer: CALayer) {
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .linear
    }

    /// **Canvas points per screen pixel where `view`'s own points are on screen now**, through every
    /// transform above it; nil off screen.
    static func canvasPointsPerScreenPixel(in view: UIView) -> CGFloat? {
        guard let window = view.window else { return nil }
        let origin = view.convert(CGPoint.zero, from: window)
        let x = view.convert(CGPoint(x: 1, y: 0), from: window)
        let y = view.convert(CGPoint(x: 0, y: 1), from: window)
        let determinant = (x.x - origin.x) * (y.y - origin.y) - (x.y - origin.y) * (y.x - origin.x)
        let scale = window.traitCollection.displayScale
        guard determinant.isFinite, determinant != 0, scale > 0 else { return nil }
        return sqrt(abs(determinant)) / scale
    }

    /// The box level ink at one pixel a point is shown from in `view` now — 0 when it is not shrunk
    /// past half, the same answer `BakedFrameWindow.draw` reaches for the picture under it.
    static func level(in view: UIView) -> Int {
        canvasPointsPerScreenPixel(in: view).flatMap { CanvasFilter.level(sourcePixelsPerScreenPixel: $0) } ?? 0
    }

    /// **Shows `image` — ink covering `rect`, in the points of `view`'s superview — at box level
    /// `level`**: the image itself in `rect` at level 0; past it, the image's level in tiles cut on
    /// the canvas's grid (`CanvasFilter.LevelTiles`), each a layer clipped to its own square.
    ///
    /// **Nothing here is canvas-sized work on the main thread** (SCHEDULER.md rule 2). A stroke's
    /// every touch-move hands the view a new image of a window that can grow to the canvas: the image
    /// says what changed since the one before it (`StrokeScratch.change(of:)`), and only the tiles
    /// over that change are made again. A picture already shown at this level elsewhere is shown from
    /// the same tiles — the stroke under the pen becomes held ink at its lift without a pixel boxed.
    /// Any other image (a picture drawn off main, a new zoom level) has its level made off main, an R1
    /// job, latest wins; meanwhile the view keeps the tiles it has, or shows the image mipmapped.
    static func show(_ image: UIImage?, in rect: CGRect, level: Int, on view: UIImageView) {
        guard let image, let cgImage = image.cgImage, !rect.isNull, rect.width > 0, rect.height > 0,
              cgImage.width > 0 else {
            if let state = shownState(of: view) { state.wanted = nil; state.clear() }
            view.image = nil
            return
        }
        let state = shownState(of: view) ?? {
            let state = Shown(view: view)
            setShown(state, on: view)
            return state
        }()
        guard state.wanted?.image !== image || state.wanted?.level != level || state.wanted?.rect != rect else { return }
        state.wanted = (image, rect, level)
        guard level > 0 else {
            state.showWhole(image, in: rect, mipmapped: false)
            return
        }
        // The image's own pixels a point; the grid is the canvas's at that density.
        let density = CGFloat(cgImage.width) / rect.width
        let key = Grid(level: level, density: density)
        let origin = (x: Int((rect.minX * density).rounded()), y: Int((rect.minY * density).rounded()))
        if let published = published(image, on: key) {
            state.showTiles(published, in: rect, made: nil)
            return
        }
        // Back along the images this one was changed from, to tiles at hand for one of them.
        var changed: [CGRect] = []
        var current = image
        for _ in 0..<maximumLineage {
            guard let change = StrokeScratch.change(of: current), let basis = change.basis else { break }
            changed += change.changed
            if let published = state.published?.source === basis && state.published?.grid == key
                ? state.published : published(basis, on: key) {
                var tiles = published.tiles
                var made: [CanvasFilter.LevelTiles.Key] = []
                var refused = false
                for rect in changed {
                    let x0 = Int((rect.minX * density).rounded(.down)), y0 = Int((rect.minY * density).rounded(.down))
                    let x1 = Int((rect.maxX * density).rounded(.up)), y1 = Int((rect.maxY * density).rounded(.up))
                    guard let keys = tiles.update(from: cgImage, at: origin, changed: (x0, y0, x1 - x0, y1 - y0)) else {
                        refused = true
                        break
                    }
                    made += keys
                }
                guard !refused else { break }
                state.showTiles(publish(Published(source: image, grid: key, tiles: tiles)), in: rect, made: made)
                return
            }
            current = basis
        }
        state.build(image, cgImage, at: origin, on: key, in: rect)
    }

    /// How many images back `show` looks for tiles to change: a touch-move whose image was never
    /// shown (two between one show and the next) is still a change, not a rebuild.
    private static let maximumLineage = 8

    /// A level's texels on screen: the level and the image pixels a canvas point.
    struct Grid: Equatable {
        let level: Int
        let density: CGFloat
    }

    /// **The tiles of one image at one grid**, immutable, kept by every view showing them and found
    /// by the image while one does.
    final class Published {
        weak var source: UIImage?
        let grid: Grid
        let tiles: CanvasFilter.LevelTiles

        init(source: UIImage, grid: Grid, tiles: CanvasFilter.LevelTiles) {
            self.source = source
            self.grid = grid
            self.tiles = tiles
        }
    }

    /// Image → its tiles while a view shows them; both sides weak.
    private static let registry = NSMapTable<UIImage, Published>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .weakMemory)

    private static func published(_ image: UIImage, on grid: Grid) -> Published? {
        guard let published = registry.object(forKey: image), published.grid == grid else { return nil }
        return published
    }

    @discardableResult
    fileprivate static func publish(_ published: Published) -> Published {
        if let source = published.source { registry.setObject(published, forKey: source) }
        return published
    }

    /// Levels made off main so far — a picture `show` could neither find nor change into place.
    private(set) static var levelsBuiltOffMain = 0

    /// What one view was last asked to show and shows: the image, or its tiles as layers.
    fileprivate final class Shown {
        weak var view: UIImageView?
        var wanted: (image: UIImage, rect: CGRect, level: Int)?
        /// The tiles the view's layers show, nil while it shows an image whole.
        var published: Published?
        /// Each tile's layer (a clipping square) and the tile it shows.
        private var layers: [CanvasFilter.LevelTiles.Key: (clip: CALayer, tile: CanvasFilter.LevelTiles.Tile)] = [:]
        private var builds: LatestWins?

        init(view: UIImageView) { self.view = view }

        func clear() {
            published = nil
            for (_, layer) in layers { layer.clip.removeFromSuperlayer() }
            layers.removeAll()
            cancelBuild()
            guard let view else { return }
            view.bounds.origin = .zero
            CanvasInk.configure(view.layer)
        }

        /// The image itself in `rect`: at level 0, or mipmapped while its level is being made.
        func showWhole(_ image: UIImage, in rect: CGRect, mipmapped: Bool) {
            guard let view else { return }
            if published != nil || !layers.isEmpty || view.bounds.origin != .zero { clear() }
            cancelBuild()
            if mipmapped { view.layer.minificationFilter = .trilinear }
            if view.frame != rect { view.frame = rect }
            view.image = image
        }

        /// **`published`'s tiles as layers** — every one of them, or only those in `made` when the
        /// rest are already up. The view's bounds start at `rect`'s origin, so a tile's layer is
        /// placed in its superview's points and stays put when the window grows under it.
        func showTiles(_ shown: Published, in rect: CGRect, made: [CanvasFilter.LevelTiles.Key]?) {
            guard let view else { return }
            cancelBuild()
            let sameGrid = published?.grid == shown.grid && !layers.isEmpty
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.image = nil
            view.layer.minificationFilter = .linear
            if view.frame.size != rect.size || view.frame.origin != rect.origin { view.frame = rect }
            if view.bounds.origin != rect.origin { view.bounds.origin = rect.origin }
            let cell = CGFloat(1 << shown.grid.level) / shown.grid.density
            let side = CanvasFilter.LevelTiles.side
            let keys = sameGrid ? (made ?? Array(shown.tiles.tiles.keys)) : Array(shown.tiles.tiles.keys)
            if !sameGrid {
                for (_, layer) in layers { layer.clip.removeFromSuperlayer() }
                layers.removeAll()
            }
            for key in keys {
                guard let tile = shown.tiles.tiles[key] else { continue }
                if let existing = layers[key] {
                    guard existing.tile !== tile else { continue }
                    existing.clip.sublayers?.first?.contents = tile.image
                    layers[key] = (existing.clip, tile)
                    continue
                }
                let inner = CanvasFilter.LevelTiles.inner(of: key)
                let x = CGFloat(inner.x) * cell, y = CGFloat(inner.y) * cell
                let clip = CALayer()
                clip.masksToBounds = true
                clip.frame = CGRect(x: x, y: y, width: CGFloat(inner.x + inner.width) * cell - x,
                                    height: CGFloat(inner.y + inner.height) * cell - y)
                let texels = CALayer()
                CanvasInk.configure(texels)
                texels.contentsGravity = .resize
                texels.frame = CGRect(x: -cell, y: -cell, width: CGFloat(side + 2) * cell, height: CGFloat(side + 2) * cell)
                texels.contents = tile.image
                clip.addSublayer(texels)
                view.layer.addSublayer(clip)
                layers[key] = (clip, tile)
            }
            if made == nil, sameGrid {
                for key in layers.keys where shown.tiles.tiles[key] == nil {
                    layers.removeValue(forKey: key)?.clip.removeFromSuperlayer()
                }
            }
            CATransaction.commit()
            published = shown
        }

        /// The level of `image` made off main; the view keeps the tiles it shows at this grid, or
        /// shows the image mipmapped, until it lands.
        func build(_ image: UIImage, _ cgImage: CGImage, at origin: (x: Int, y: Int), on grid: Grid, in rect: CGRect) {
            if published?.grid != grid { showWhole(image, in: rect, mipmapped: true) }
            // `LatestWins` is main-actor; so is this, but not where the logic tests compile it.
            let builds = self.builds ?? MainActor.assumeIsolated {
                LatestWins(scheduler: .shared, key: JobKey("CanvasInk.level", ObjectIdentifier(self)), name: "ink level")
            }
            self.builds = builds
            MainActor.assumeIsolated { builds.request { [weak self] in
                guard self != nil else { return nil }
                return Shown.work(cgImage, at: origin, level: grid.level) { [weak self, weak image] tiles in
                    guard let self, let image else { return }
                    CanvasInk.levelsBuiltOffMain += 1
                    let built = Published(source: image, grid: grid, tiles: tiles)
                    self.published = nil   // what the layers show is replaced whole
                    guard let wanted = self.wanted else { return }
                    if wanted.image === image, wanted.level == grid.level, wanted.rect == rect {
                        self.showTiles(CanvasInk.publish(built), in: rect, made: nil)
                    } else if let view = self.view {
                        // Asked for something newer meanwhile: shown from these tiles if it changed from them.
                        CanvasInk.publish(built)
                        self.wanted = nil
                        withExtendedLifetime(built) {
                            CanvasInk.show(wanted.image, in: wanted.rect, level: wanted.level, on: view)
                        }
                    }
                }
            } }
        }

        private func cancelBuild() {
            guard let builds else { return }
            MainActor.assumeIsolated { builds.cancel() }
        }

        /// The off-main half: the level boxed whole, handed to `land` on main.
        nonisolated private static func work(_ image: CGImage, at origin: (x: Int, y: Int), level: Int,
                                             land: @escaping (CanvasFilter.LevelTiles) -> Void) -> LatestWins.Work {
            {
                let tiles = CanvasFilter.LevelTiles.built(level: level, of: image, at: origin)
                return { land(tiles) }
            }
        }
    }

    private static var shownKey: UInt8 = 0

    private static func shownState(of view: UIView) -> Shown? {
        withUnsafePointer(to: &shownKey) { objc_getAssociatedObject(view, $0) as? Shown }
    }

    private static func setShown(_ state: Shown?, on view: UIView) {
        withUnsafePointer(to: &shownKey) { objc_setAssociatedObject(view, $0, state, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}
