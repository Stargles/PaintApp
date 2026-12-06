import Foundation

nonisolated extension Engine3D {
    /// A light component (§2 ruling 11, §9). A node carrying one is a root with the identity placement:
    /// a light's numbers are its own, in world space, and every one is a channel.
    enum Light: Equatable, Codable, Sendable {
        /// Light from everywhere, lifting the shadow side.
        case ambient(Ambient)
        /// A directional light from infinitely far away, placed by azimuth and elevation.
        case sun(Sun)

        struct Ambient: Equatable, Codable, Sendable {
            var color: RGB = .white
            var strength: Float = 0.3
        }

        struct Sun: Equatable, Codable, Sendable {
            /// Degrees about +Y, measured from +Z (the default camera's side of the scene) toward +X.
            var azimuth: Float = 30
            /// Degrees above the horizon.
            var elevation: Float = 45
            var color: RGB = .white
            var strength: Float = 1

            /// The unit vector from the scene **toward** the sun.
            var direction: Vec3 {
                let az = radians(azimuth), el = radians(elevation)
                return Vec3(cos(el) * sin(az), sin(el), cos(el) * cos(az))
            }
        }
    }
}
