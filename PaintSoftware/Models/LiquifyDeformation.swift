import CoreGraphics
import Foundation
import UIKit

enum LiquifyMode: String, Codable, CaseIterable, Identifiable {
    case push, pinch, expand, twirl
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .push: return "Push"
        case .pinch: return "Pinch"
        case .expand: return "Expand"
        case .twirl: return "Twirl"
        }
    }
}

/// The compact definition of a brush displacement field. It keeps the same walk, channels and
/// seed the brush renderer consumes, rather than an eight-byte displacement at every canvas pixel.
struct LiquifyDeformation: Codable, Equatable {
    var id = UUID()
    var brush: Brush
    var size: CGFloat
    var power: Double
    var mode: LiquifyMode
    var seed: UInt64
    var path: PackedSampleRun
    /// The selection is captured with the gesture, using the fill's existing secure path archive.
    var selection: Data?
    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.brush == b.brush && a.size == b.size && a.power == b.power &&
        a.mode == b.mode && a.seed == b.seed && a.path.origin == b.path.origin && a.path.channels == b.path.channels && a.path.bytes == b.path.bytes &&
        a.selection == b.selection
    }

    init(brush: Brush, size: CGFloat, power: Double, mode: LiquifyMode, seed: UInt64,
         samples: StrokeSamples, selection: CGPath? = nil) {
        self.brush = brush; self.size = size; self.power = power; self.mode = mode; self.seed = seed
        path = PackedSampleRun(samples, about: samples.positions.first ?? .zero, precise: true)
        self.selection = selection.map { VectorFillElement(path: $0, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1)).pathData }
    }

    private enum CodingKeys: String, CodingKey {
        case id, brush, size, power, mode, seed, path, selection
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        brush = try c.decode(Brush.self, forKey: .brush)
        size = try c.decode(CGFloat.self, forKey: .size)
        power = try c.decode(Double.self, forKey: .power)
        mode = try c.decode(LiquifyMode.self, forKey: .mode)
        seed = try c.decode(UInt64.self, forKey: .seed)
        path = try c.decode(PackedSampleRun.self, forKey: .path)
        selection = try c.decodeIfPresent(Data.self, forKey: .selection)
        if let selection, VectorFillElement.decodePath(selection) == nil {
            throw DecodingError.dataCorruptedError(forKey: .selection, in: c,
                debugDescription: "unreadable Liquify selection path archive")
        }
    }

    var selectionPath: CGPath? {
        guard let selection else { return nil }
        return VectorFillElement.decodePath(selection)
    }
}
