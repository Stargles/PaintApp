import Foundation

nonisolated extension Engine3D {
    /// Names a mesh's geometry **completely**: a content builder's id carries its `geometryVersion`, an
    /// imported asset's its content hash (§2 rulings 4 and 6). Meshes are never saved — the scene stores
    /// only this id — so it is what the picture's identity hashes in place of the triangles.
    struct MeshID: Hashable, Codable, Sendable {
        var rawValue: String

        init(_ rawValue: String) { self.rawValue = rawValue }
    }

    /// Triangles with their vertex streams, in the space of the node that draws them (for a skinned mesh,
    /// the skeleton node's space at the bind pose). Built by content or decoded from an asset while the
    /// engine is awake; never stored.
    struct Mesh: Equatable, Sendable {
        var positions: [Vec3]
        var normals: [Vec3]
        /// Empty, or one per vertex.
        var uvs: [Vec2]
        /// Three indices per triangle, counter-clockwise seen from the front.
        var indices: [UInt32]
        var skin: SkinWeights

        init(positions: [Vec3], normals: [Vec3], uvs: [Vec2] = [], indices: [UInt32], skin: SkinWeights = .none) {
            self.positions = positions
            self.normals = normals
            self.uvs = uvs
            self.indices = indices
            self.skin = skin
        }

        var bounds: Bounds { Bounds(points: positions) }

        var triangleCount: Int { indices.count / 3 }

        /// Every stream the right length, every index in range, every weight set summing to 1.
        func validate() throws {
            let n = positions.count
            guard normals.count == n, uvs.isEmpty || uvs.count == n else { throw EngineError.meshStreamLength }
            guard indices.count % 3 == 0, indices.allSatisfy({ Int($0) < n }) else { throw EngineError.meshIndex }
            switch skin {
            case .none:
                break
            case .rigid(let joints):
                guard joints.count == n else { throw EngineError.meshStreamLength }
            case .weighted(let joints, let weights):
                guard joints.count == n, weights.count == n else { throw EngineError.meshStreamLength }
                guard weights.allSatisfy({ $0.min() >= 0 && abs($0.sum() - 1) <= 1e-4 }) else {
                    throw EngineError.skinWeights
                }
            }
        }

        /// The highest joint index the skin names, or nil for an unskinned mesh.
        var highestJoint: Int? {
            switch skin {
            case .none: return nil
            case .rigid(let joints): return joints.max().map(Int.init)
            case .weighted(let joints, _): return joints.map { Int($0.max()) }.max()
            }
        }
    }

    /// How a mesh's vertices follow a skeleton (§3.1 `Skin`).
    enum SkinWeights: Equatable, Sendable {
        /// Not skinned: the mesh moves with its node.
        case none
        /// One joint a vertex, wholly — a part on one bone, which cannot crease (§5.1).
        case rigid(joints: [UInt16])
        /// Up to four joints a vertex, weights summing to 1 (unused slots weigh 0).
        case weighted(joints: [SIMD4<UInt16>], weights: [SIMD4<Float>])
    }

    /// Why the engine refused its input. Every refusal is loud: no input is read as empty.
    enum EngineError: Error, Equatable {
        case badID(String)
        case duplicateNode(String)
        case missingNode(String)
        case parentOrder(String)
        case componentConflict(String)
        case lightOrCameraPlacement(String)
        case badJointName(String)
        case duplicateJointName(String)
        case jointParentOrder(String)
        case duplicateRole(String)
        case poseCount(String)
        case skinWithoutSkeleton(String)
        case skinJointRange(String)
        case missingMesh(String)
        case meshStreamLength
        case meshIndex
        case skinWeights
        case notFinite
    }
}
