import Foundation

nonisolated extension Engine3D {
    /// Moves a mesh's vertices by its skeleton's joints (linear blend skinning).
    enum Skin {
        /// The mesh's positions and normals carried by `matrices` — one per joint, each the joint's
        /// current transform times its inverse bind transform, so a joint at its bind pose leaves its
        /// vertices where they are. A weighted vertex lands at the weighted sum of where each of its
        /// joints would carry it; normals are blended the same way and renormalised.
        static func deform(_ mesh: Mesh, matrices: [Mat4]) throws -> (positions: [Vec3], normals: [Vec3]) {
            if let top = mesh.highestJoint, top >= matrices.count {
                throw EngineError.skinJointRange("joint \(top) of \(matrices.count)")
            }
            switch mesh.skin {
            case .none:
                return (mesh.positions, mesh.normals)
            case .rigid(let joints):
                var positions = [Vec3](), normals = [Vec3]()
                positions.reserveCapacity(mesh.positions.count)
                normals.reserveCapacity(mesh.normals.count)
                for i in mesh.positions.indices {
                    let m = matrices[Int(joints[i])]
                    positions.append(m.transformPoint(mesh.positions[i]))
                    normals.append(normalize(m.transformDirection(mesh.normals[i])))
                }
                return (positions, normals)
            case .weighted(let joints, let weights):
                var positions = [Vec3](), normals = [Vec3]()
                positions.reserveCapacity(mesh.positions.count)
                normals.reserveCapacity(mesh.normals.count)
                for i in mesh.positions.indices {
                    var p = Vec3.zero, n = Vec3.zero
                    for k in 0..<4 where weights[i][k] > 0 {
                        let m = matrices[Int(joints[i][k])]
                        p += weights[i][k] * m.transformPoint(mesh.positions[i])
                        n += weights[i][k] * m.transformDirection(mesh.normals[i])
                    }
                    positions.append(p)
                    normals.append(normalize(n))
                }
                return (positions, normals)
            }
        }
    }
}
