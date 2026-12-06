import Foundation

nonisolated extension Engine3D {
    /// The flattened draw list every backend draws (§3.1): each mesh instance skinned and carried into
    /// world space, with its material; the lights resolved; the shot camera. Built from a posed scene and
    /// the meshes the content or importer produced while the engine is awake.
    struct RenderScene: Sendable {
        struct Draw: Sendable {
            var node: NodeID
            /// World space.
            var positions: [Vec3]
            var normals: [Vec3]
            var indices: [UInt32]
            var material: Material
            var bounds: Bounds
        }

        enum Lighting: Equatable, Sendable {
            case ambient(radiance: RGB)
            /// `direction` points from the scene toward the light.
            case directional(direction: Vec3, radiance: RGB)
        }

        var draws: [Draw]
        var lights: [Lighting]
        var camera: Camera
        var canvas: CanvasSize

        /// Refuses a mesh that is missing or invalid, or whose skin names joints its skeleton lacks.
        init(posed: PosedScene, canvas: CanvasSize, meshes: [MeshID: Mesh]) throws {
            var draws = [Draw](), lights = [Lighting]()
            var skinCache = [Int: [Mat4]]()
            for (i, node) in posed.scene.nodes.enumerated() {
                for instance in node.meshes {
                    guard let mesh = meshes[instance.mesh] else { throw EngineError.missingMesh(instance.mesh.rawValue) }
                    try mesh.validate()
                    let positions: [Vec3], normals: [Vec3]
                    if let skin = instance.skin {
                        let s = posed.scene.index(of: skin)!
                        let matrices = skinCache[s] ?? posed.skinMatrices(node: s)
                        skinCache[s] = matrices
                        (positions, normals) = try Skin.deform(mesh, matrices: matrices)
                    } else {
                        let m = posed.world[i]
                        positions = mesh.positions.map(m.transformPoint)
                        normals = mesh.normals.map { normalize(m.transformDirection($0)) }
                    }
                    draws.append(Draw(node: node.id, positions: positions, normals: normals, indices: mesh.indices,
                                      material: instance.material, bounds: Bounds(points: positions)))
                }
                switch node.light {
                case .ambient(let a)?:
                    lights.append(.ambient(radiance: Self.scaled(a.color, a.strength)))
                case .sun(let s)?:
                    lights.append(.directional(direction: s.direction, radiance: Self.scaled(s.color, s.strength)))
                case nil:
                    break
                }
            }
            self.draws = draws
            self.lights = lights
            self.camera = posed.camera
            self.canvas = canvas
        }

        private static func scaled(_ c: RGB, _ s: Float) -> RGB { RGB(r: c.r * s, g: c.g * s, b: c.b * s) }
    }
}
