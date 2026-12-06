import XCTest

/// Small scenes the `Engine3D*LogicTests` share. Every number is chosen so the expected answers can be
/// worked by hand.
enum Engine3DFixtures {
    typealias E = Engine3D

    static let figure = E.NodeID("fig1")
    static let cameraNode = E.NodeID("cam")
    static let sunNode = E.NodeID("sun")
    static let ambientNode = E.NodeID("amb")
    static let canvas = E.CanvasSize(width: 1000, height: 500)

    static let toon = E.Material(shading: .toon, base: E.RGB(r: 0.8, g: 0.8, b: 0.8),
                                 shadow: E.RGB(r: 0.4, g: 0.4, b: 0.45), lineWidthPixels: 2)

    /// A two-joint arm on `fig1`: `upper` at the node's origin with free angles, and an elbow hinge one
    /// unit up it (Bend 0…150, the rest fixed).
    static var armSkeleton: E.Skeleton {
        E.Skeleton(joints: [
            E.Joint(name: "upper", parent: nil, rest: .identity, role: .upperArmL),
            E.Joint(name: "elbow", parent: 0, rest: E.RigidTransform(translation: E.Vec3(0, 1, 0), rotation: .identity),
                    limits: E.LimitBox(bend: .range(lower: 0, upper: 150), side: .fixed, twist: .fixed),
                    role: .lowerArmL),
        ])
    }

    /// A unit square in the XY plane at z = 0, facing +Z, rigidly on joint `joint`.
    static func square(joint: UInt16? = nil, size: Float = 1, centre: E.Vec3 = .zero) -> E.Mesh {
        let h = size / 2
        let positions = [E.Vec3(-h, -h, 0), E.Vec3(h, -h, 0), E.Vec3(h, h, 0), E.Vec3(-h, h, 0)].map { $0 + centre }
        return E.Mesh(positions: positions, normals: Array(repeating: E.Vec3(0, 0, 1), count: 4),
                      indices: [0, 1, 2, 0, 2, 3],
                      skin: joint.map { .rigid(joints: Array(repeating: $0, count: 4)) } ?? .none)
    }

    /// The figure (the arm, a forearm square skinned to the elbow, a free square on the node), the shot
    /// camera, a sun and an ambient light.
    static func scene() -> E.Scene {
        E.Scene(nodes: [
            E.Node(id: cameraNode, camera: E.Camera(pivot: E.Vec3(0, 1, 0), yaw: 20, pitch: 10, distance: 6, lens: 50)),
            E.Node(id: sunNode, light: .sun(E.Light.Sun(azimuth: 30, elevation: 45))),
            E.Node(id: ambientNode, light: .ambient(E.Light.Ambient(strength: 0.25))),
            E.Node(id: figure, placement: E.Placement(position: E.Vec3(0.5, 0, 0)),
                   meshes: [E.MeshInstance(mesh: E.MeshID("forearm.v1"), material: toon, skin: figure),
                            E.MeshInstance(mesh: E.MeshID("plate.v1"), material: toon)],
                   skeleton: E.SkeletonInstance(skeleton: armSkeleton,
                                                pose: [E.JointAngles(bend: 10, side: 5, twist: 0), E.JointAngles(bend: 40)])),
        ], camera: cameraNode)
    }

    static var meshes: [E.MeshID: E.Mesh] {
        [E.MeshID("forearm.v1"): square(joint: 1, centre: E.Vec3(0, 1.5, 0)),
         E.MeshID("plate.v1"): square(size: 0.5)]
    }

    // MARK: Renderer fixtures (E2, E4)

    /// A cube of half-size `h` at the origin: six faces with their own normals, counter-clockwise outside.
    static func cube(_ h: Float) -> E.Mesh {
        var positions = [E.Vec3](), normals = [E.Vec3](), indices = [UInt32]()
        let faces: [(n: E.Vec3, u: E.Vec3, v: E.Vec3)] = [
            (E.Vec3(1, 0, 0), E.Vec3(0, 1, 0), E.Vec3(0, 0, 1)), (E.Vec3(-1, 0, 0), E.Vec3(0, 0, 1), E.Vec3(0, 1, 0)),
            (E.Vec3(0, 1, 0), E.Vec3(0, 0, 1), E.Vec3(1, 0, 0)), (E.Vec3(0, -1, 0), E.Vec3(1, 0, 0), E.Vec3(0, 0, 1)),
            (E.Vec3(0, 0, 1), E.Vec3(1, 0, 0), E.Vec3(0, 1, 0)), (E.Vec3(0, 0, -1), E.Vec3(0, 1, 0), E.Vec3(1, 0, 0)),
        ]
        for face in faces {
            let base = UInt32(positions.count)
            for (su, sv) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                positions.append(h * (face.n + su * face.u + sv * face.v))
                normals.append(face.n)
            }
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        return E.Mesh(positions: positions, normals: normals, indices: indices)
    }

    /// A smooth sphere of radius `r` about `centre`.
    static func sphere(_ r: Float, centre: E.Vec3 = .zero, rings: Int = 48, segments: Int = 96) -> E.Mesh {
        var positions = [E.Vec3](), normals = [E.Vec3](), indices = [UInt32]()
        for i in 0...rings {
            let theta = Float.pi * Float(i) / Float(rings)
            for j in 0..<segments {
                let phi = 2 * Float.pi * Float(j) / Float(segments)
                let n = E.Vec3(sin(theta) * cos(phi), -cos(theta), sin(theta) * sin(phi))
                positions.append(centre + r * n)
                normals.append(n)
            }
        }
        for i in 0..<rings {
            for j in 0..<segments {
                let a = UInt32(i * segments + j), b = UInt32(i * segments + (j + 1) % segments)
                let c = a + UInt32(segments), d = b + UInt32(segments)
                indices += [a, c, d, a, d, b]
            }
        }
        return E.Mesh(positions: positions, normals: normals, indices: indices)
    }

    /// An orange material of `shading` with a blue-grey shadow tone and a dark line `line` pixels wide.
    static func material(_ shading: E.ShadingModel, line: Float = 0, bands: Int = 2,
                         base: E.RGB = E.linearRGB(sRGB: 200, 120, 60)) -> E.Material {
        E.Material(shading: shading, base: base, shadow: E.linearRGB(sRGB: 60, 70, 110),
                   line: E.linearRGB(sRGB: 20, 30, 40), lineWidthPixels: line, toonBands: bands)
    }

    /// A scene of `meshes` (each on its own node, drawn in this order) under `camera`, lit by `lights`.
    static func renderScene(_ meshes: [(E.Mesh, E.Material)], camera: E.Camera, canvas: E.CanvasSize,
                            lights: [E.Light] = [.ambient(E.Light.Ambient(strength: 0.2)), .sun(E.Light.Sun())]) throws -> E.RenderScene {
        var nodes = [E.Node(id: E.NodeID("cam"), camera: camera)]
        for (i, light) in lights.enumerated() { nodes.append(E.Node(id: E.NodeID("light\(i)"), light: light)) }
        var table = [E.MeshID: E.Mesh]()
        for (i, (mesh, material)) in meshes.enumerated() {
            table[E.MeshID("m\(i)")] = mesh
            nodes.append(E.Node(id: E.NodeID("n\(i)"), meshes: [E.MeshInstance(mesh: E.MeshID("m\(i)"), material: material)]))
        }
        let posed = try E.Scene(nodes: nodes, camera: E.NodeID("cam")).posed(atFrame: 0, channels: E.ChannelValues())
        return try E.RenderScene(posed: posed, canvas: canvas, meshes: table)
    }

    /// SplitMix64: the same sample on every run.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64

        init(seed: UInt64) { state = seed }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static func posed(_ scene: E.Scene = scene(), frame: Double = 0,
                      _ values: [E.ChannelID: Float] = [:]) throws -> E.PosedScene {
        try scene.posed(atFrame: frame, channels: E.ChannelValues(values))
    }
}

extension XCTestCase {
    /// Each component of two engine vectors within `accuracy`.
    func assertNear(_ a: Engine3D.Vec3, _ b: Engine3D.Vec3, accuracy: Float, _ message: String = "",
                    file: StaticString = #filePath, line: UInt = #line) {
        for k in 0..<3 {
            XCTAssertEqual(a[k], b[k], accuracy: accuracy, "component \(k) of \(a) vs \(b) \(message)", file: file, line: line)
        }
    }
}
