import Foundation

nonisolated extension Engine3D {
    /// Pixels, 8 bits a channel, **premultiplied** RGBA, rows top-down: what a renderer hands back. The
    /// app wraps it at the picture-table boundary (§7).
    struct RGBA8Image: Equatable, Sendable {
        var width: Int
        var height: Int
        var bytes: [UInt8]
    }

    /// Renders a posed scene for one window of the canvas (§2 ruling 8, §7) at `pixelsPerPoint`. The
    /// CPU reference (E2) and the Metal backend (E4) implement it; `cancel` is polled at each checkpoint.
    protocol Renderer {
        func render(_ scene: RenderScene, window: CanvasWindow, pixelsPerPoint: Float,
                    cancel: () -> Bool) throws -> RGBA8Image
    }

    /// The name of one picture (§2 ruling 4): a hash over everything drawn — each mesh's geometry id and
    /// material, the matrices that place it (its node's world transform, or its skeleton's skinning
    /// transforms, which carry every joint angle resolved at the frame), the camera, the lights, the
    /// canvas size and the render resolution. Nothing else: not the frame number (a hold is one
    /// picture), not node or joint names, not limits or roles. It needs no meshes, so it is computed with
    /// the engine asleep.
    ///
    /// It is stable across launches (FNV-1a over the numbers' bits, not Swift's seeded `Hasher`) because
    /// the picture table keys files with it; `rendererVersion` changes it when a renderer's output does.
    struct RenderIdentity: Hashable, Codable, Sendable, CustomStringConvertible {
        var high: UInt64
        var low: UInt64

        static let rendererVersion: UInt64 = 1

        init(posed: PosedScene, canvas: CanvasSize, pixelsPerPoint: Float) {
            var h = StableHasher()
            h.combine(Self.rendererVersion)
            h.combine(canvas.width); h.combine(canvas.height); h.combine(pixelsPerPoint)

            let camera = posed.camera
            h.combine(camera.projection.rawValue)
            h.combine(camera.pivot); h.combine(camera.yaw); h.combine(camera.pitch); h.combine(camera.roll)
            h.combine(camera.distance); h.combine(camera.lens)

            for (i, node) in posed.scene.nodes.enumerated() {
                switch node.light {
                case .ambient(let a)?:
                    h.combine("ambient"); h.combine(a.color); h.combine(a.strength)
                case .sun(let s)?:
                    h.combine("sun"); h.combine(s.azimuth); h.combine(s.elevation); h.combine(s.color); h.combine(s.strength)
                case nil:
                    break
                }
                for instance in node.meshes {
                    h.combine("mesh"); h.combine(instance.mesh.rawValue)
                    let m = instance.material
                    h.combine(m.shading.rawValue); h.combine(m.base); h.combine(m.shadow); h.combine(m.line)
                    h.combine(m.lineWidthPixels); h.combine(UInt64(bitPattern: Int64(m.toonBands)))
                    if let skin = instance.skin {
                        posed.skinMatrices(node: posed.scene.index(of: skin)!).forEach { h.combine($0) }
                    } else {
                        h.combine(posed.world[i])
                    }
                }
            }
            (high, low) = (h.high, h.low)
        }

        var description: String { String(format: "%016llx%016llx", high, low) }
    }

    /// 128-bit FNV-1a, written with two 64-bit words so it builds on any Swift toolchain.
    struct StableHasher {
        private(set) var high: UInt64 = 0x6c62_272e_07bb_0142
        private(set) var low: UInt64 = 0x62b8_2175_6295_c58d

        mutating func combine(byte: UInt8) {
            low ^= UInt64(byte)
            // × the FNV-128 prime 2^88 + 0x13B.
            let (carry, product) = low.multipliedFullWidth(by: 0x13B)
            high = carry &+ high &* 0x13B &+ (low << 24)
            low = product
        }

        mutating func combine(_ value: UInt64) {
            for shift in stride(from: 0, to: 64, by: 8) { combine(byte: UInt8(truncatingIfNeeded: value >> UInt64(shift))) }
        }

        /// −0 and +0 hash alike: they draw alike.
        mutating func combine(_ value: Float) { combine(UInt64((value + 0).bitPattern)) }

        mutating func combine(_ value: String) {
            combine(UInt64(value.utf8.count))
            for byte in value.utf8 { combine(byte: byte) }
        }

        mutating func combine(_ v: Vec3) { combine(v.x); combine(v.y); combine(v.z) }

        mutating func combine(_ c: RGB) { combine(c.r); combine(c.g); combine(c.b) }

        mutating func combine(_ m: Mat4) {
            for column in [m.c0, m.c1, m.c2, m.c3] { for k in 0..<4 { combine(column[k]) } }
        }
    }
}
