import Foundation

nonisolated extension Engine3D {
    /// A linear-light colour, each channel 0…1.
    struct RGB: Equatable, Codable, Sendable {
        var r: Float, g: Float, b: Float

        static let white = RGB(r: 1, g: 1, b: 1)
        static let black = RGB(r: 0, g: 0, b: 0)
    }

    /// How a surface is drawn (§5.5). A *style* is one shading model applied to every part, so an
    /// imported model gets the same styles as the figure.
    enum ShadingModel: String, Codable, Sendable, CaseIterable {
        /// Two or three tones from the sun (light, mid, shadow) plus an outline.
        case toon
        /// One flat colour: the silhouette.
        case flat
        /// Soft smooth shading, for reading form.
        case shaded
        /// The outline and inner contours only, no fill.
        case lineOnly
    }

    /// A surface's look. Materials are numbers, saved with the scene and part of the picture's identity.
    struct Material: Equatable, Codable, Sendable {
        var shading: ShadingModel
        var base: RGB
        /// The toon model's shadow tone; the other models ignore it.
        var shadow: RGB
        var line: RGB
        /// Outline width in the canvas's pixels (a render at one pixel a canvas point); a render at another
    /// `pixelsPerPoint` scales it, so the line weighs the same at any camera distance or lens and every
    /// tile of a frame matches the whole (§5.5). 0 draws none.
        var lineWidthPixels: Float
        /// The toon model's tone count, 2 or 3.
        var toonBands: Int

        init(shading: ShadingModel, base: RGB, shadow: RGB = .black, line: RGB = .black,
             lineWidthPixels: Float = 0, toonBands: Int = 2) {
            self.shading = shading
            self.base = base
            self.shadow = shadow
            self.line = line
            self.lineWidthPixels = lineWidthPixels
            self.toonBands = toonBands
        }
    }
}
