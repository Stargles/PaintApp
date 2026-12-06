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
