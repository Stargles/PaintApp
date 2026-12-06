// Renders FIGURE_3D.md's pictures through the engine's CPU renderer (E2) at the owner's 1080×810, on white
// paper as the canvas shows them. A macOS tool — CoreGraphics only writes the PNGs; every pixel comes from
// Engine3D.
//   looks (default)  Q1/Q2: the three looks and the three draw styles, a contact sheet, the four bodies (Q8)
//   rig              E3: the mannequin posed by the rig, each limb dragged past its reach, for tuning §5.2's limits
//   hands            H1: each hand preset on a hand of its own, smooth and blocks, and on the figure
//   csp              Q1/Q2 as answered (Clip Studio's look): the smooth man, Shaded and Toon, each with and
//                    without an outline, standing, running and from above — q12-csp-style.png
//   metal            E4: the csp sheet through the Metal backend beside E2's (q12-csp-e2-vs-e4.png, the two sheets
//                    and an amplified difference), with each cell's parity and timing printed. Run from the
//                    repository root: the shaders are compiled from PaintSoftware/Engine3D/Metal/Engine3D.metal
//   handfit          H2: hands photographed synthetically (21 noisy points) and fitted by HandFit, each beside
//                    its source — from the photo's camera with the points, and from the side
//
//   swiftc -O -parse-as-library $(find PaintSoftware/Engine3D -name '*.swift' ! -name 'MetalRenderJob.swift') \
//     tools/figure3d-pictures.swift -o /tmp/figure3d-pictures && /tmp/figure3d-pictures ~/PaintWork/<folder> [looks|rig|hands|csp|metal|handfit]

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

@main
struct Figure3DPictures {
    static let canvas = Engine3D.CanvasSize(width: 1080, height: 810)

    struct Shot {
        var file: String
        var label: String
        var figure: Mannequin.Figure
    }

    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        switch CommandLine.arguments.dropFirst(2).first ?? "looks" {
        case "rig": try rigPoses(folder)
        case "hands": try handPresets(folder)
        case "csp": try clipStudioLook(folder)
        case "metal": try clipStudioLookThroughMetal(folder)
        case "handfit": try handFits(folder)
        default: try looksAndStyles(folder)
        }
    }

    /// The owner's Q1/Q2 pictures: three looks and three draw styles, a contact sheet, the four bodies.
    static func looksAndStyles(_ folder: URL) throws {
        let poses: [(Mannequin.PosePreset, Float, Hand.Preset)] = [(.stand, -28, .relaxed), (.run, 38, .fist)]
        let looks: [(Mannequin.Look, String)] = [(.wooden, "Wooden mannequin"), (.smooth, "Smooth body"), (.blocks, "Blocks")]
        let styles: [(Mannequin.Style, String)] = [(.twoTone, "Grey two-tone + outline"), (.blueLine, "Blue outline only"),
                                                   (.silhouette, "Flat silhouette")]
        var shots = [Shot]()
        for (look, name) in looks {
            for (pose, yaw, hands) in poses {
                shots.append(Shot(file: "q1-\(look.rawValue)-\(pose.rawValue).png", label: "Q1 look: \(name) — \(pose.rawValue)",
                                  figure: figure(look: look, style: .twoTone, pose: pose, yaw: yaw, hands: hands)))
            }
        }
        for (style, name) in styles {
            for (pose, yaw, hands) in poses {
                shots.append(Shot(file: "q2-\(style.rawValue)-\(pose.rawValue).png", label: "Q2 style: \(name) — \(pose.rawValue)",
                                  figure: figure(look: .wooden, style: style, pose: pose, yaw: yaw, hands: hands)))
            }
        }
        var images = [CGImage]()
        for shot in shots {
            let start = Date()
            let (scene, meshes) = Mannequin.shot([(Engine3D.NodeID("fig1"), shot.figure)], canvas: canvas)
            let render = try Engine3D.RenderScene(posed: scene.posed(atFrame: 0, channels: Engine3D.ChannelValues()),
                                                  canvas: canvas, meshes: meshes)
            let picture = try Engine3D.CPURenderer(sampling: .four).render(render, window: .whole(canvas), pixelsPerPoint: 1,
                                                                            cancel: { false })
            let image = onPaper(picture)
            try write(image, to: folder.appendingPathComponent(shot.file))
            images.append(image)
            print(shot.file, String(format: "%.2f s", Date().timeIntervalSince(start)),
                  "\(render.draws.map { $0.indices.count / 3 }.reduce(0, +)) triangles")
        }
        // Q1's two poses in the left two columns, Q2's in the right two.
        let order = (0..<3).flatMap { row in (0..<4).map { column in (column / 2) * 6 + row * 2 + column % 2 } }
        try write(grid(order.map { images[$0] }, labels: order.map { shots[$0].label }, columns: 4,
                       title: "Q1 — which look?  (left two columns)          Q2 — which draw style?  (right two columns)"),
                  to: folder.appendingPathComponent("contact-sheet.png"))
        try write(onPaper(bodies()), to: folder.appendingPathComponent("q8-four-bodies.png"))
    }

    /// The four ready-made bodies (Q8) side by side in one 3D layer (Q10), wooden, two-tone.
    static func bodies() throws -> Engine3D.RGBA8Image {
        let figures = Mannequin.Body.allCases.enumerated().map { i, body in
            (id: Engine3D.NodeID("fig\(i + 1)"),
             figure: Mannequin.Figure(body: body, placement: Engine3D.Placement(position: Engine3D.Vec3(Float(i) - 1.5, 0, 0), yaw: -15)))
        }
        let (scene, meshes) = Mannequin.shot(figures, canvas: canvas)
        let render = try Engine3D.RenderScene(posed: scene.posed(atFrame: 0, channels: Engine3D.ChannelValues()),
                                              canvas: canvas, meshes: meshes)
        return try Engine3D.CPURenderer(sampling: .four).render(render, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false })
    }

    static func figure(look: Mannequin.Look, style: Mannequin.Style, pose: Mannequin.PosePreset, yaw: Float,
                       hands: Hand.Preset) -> Mannequin.Figure {
        Mannequin.Figure(look: look, style: style, pose: pose, hands: hands, placement: Engine3D.Placement(yaw: yaw))
    }

    /// The premultiplied picture over white paper.
    static func onPaper(_ picture: Engine3D.RGBA8Image) -> CGImage {
        var bytes = picture.bytes
        for p in stride(from: 0, to: bytes.count, by: 4) {
            let clear = 255 - Int(bytes[p + 3])
            for c in 0..<3 { bytes[p + c] = UInt8(min(255, Int(bytes[p + c]) + clear)) }
            bytes[p + 3] = 255
        }
        let data = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: picture.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// The pictures in rows of `columns`, each at half size under its label, under a title.
    static func grid(_ images: [CGImage], labels: [String], columns: Int, title: String) -> CGImage {
        let cellW = 540, cellH = 405, labelH = 34, gap = 12, header = 56
        let rows = (images.count + columns - 1) / columns
        let width = columns * cellW + (columns + 1) * gap, height = header + rows * (cellH + labelH) + (rows + 1) * gap
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.93, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        text(title, at: CGPoint(x: gap, y: height - 38), size: 22, in: context)
        for (i, image) in images.enumerated() {
            let x = gap + (i % columns) * (cellW + gap)
            let top = height - header - (i / columns) * (cellH + labelH + gap)
            context.draw(image, in: CGRect(x: x, y: top - labelH - cellH, width: cellW, height: cellH))
            text(labels[i], at: CGPoint(x: x + 4, y: top - labelH + 10), size: 15, in: context)
        }
        return context.makeImage()!
    }

    // MARK: E3 — the rig at its limits

    /// One IK-driven pose: the figure's angles and placement after the rig's solves, and the view.
    struct RigPose {
        var file: String
        var label: String
        var placement = Engine3D.Placement.identity
        var angles: [Engine3D.JointAngles]
        var yaw: Float
    }

    /// FIGURE_3D E3: the man posed by `Engine3D.Rig` alone — targets dragged past what each limb can
    /// reach, so every picture shows §5.2's limit boxes doing the stopping — for tuning those boxes by eye.
    static func rigPoses(_ folder: URL) throws {
        typealias E = Engine3D
        let skeleton = Mannequin.skeleton(.man), rig = E.Rig(skeleton)
        let stand = Mannequin.Figure(pose: .stand).angles(for: skeleton)
        func chain(_ role: E.RoleChain) -> E.Chain { rig.chain(role)! }
        func joint(_ name: String) -> E.Vec3 { skeleton.forwardKinematics(stand)[skeleton.index(named: name)!].transformPoint(.zero) }
        let J = Mannequin.J.self
        let shoulderR = joint(J.shoulder(.right)), shoulderL = joint(J.shoulder(.left)), hipR = joint(J.hip(.right))
        let headJoint = joint(J.head)

        var poses = [RigPose]()
        // 1. The right hand dragged far overhead: full stretch, the shoulder at its 180° raise.
        poses.append(RigPose(file: "e3-1-reach-up.png", label: "1  Right hand dragged far overhead",
                             angles: rig.solve(chain(.armR), to: shoulderR + E.Vec3(0, 3, 0.2), from: stand), yaw: -30))
        // 2. The left hand dragged behind the back, past the small of the back.
        poses.append(RigPose(file: "e3-2-behind-back.png", label: "2  Left hand dragged behind the back",
                             angles: rig.solve(chain(.armL), to: shoulderL + E.Vec3(-0.25, -0.55, -0.6), from: stand), yaw: 125))
        // 3. The right hand dragged across to the far side of the left shoulder.
        poses.append(RigPose(file: "e3-3-across.png", label: "3  Right hand dragged across past the left shoulder",
                             angles: rig.solve(chain(.armR), to: shoulderL + E.Vec3(0.5, 0, 0.15), from: stand), yaw: -20))
        // 4. A kick: the right foot dragged far forward and up.
        poses.append(RigPose(file: "e3-4-kick.png", label: "4  Right foot dragged far forward and up",
                             angles: rig.solve(chain(.legR), to: hipR + E.Vec3(0, 1.2, 1.5), from: stand), yaw: -80))
        // 5. The left knee to the chest: the ankle dragged up to the hip.
        let kneeUp = rig.solve(chain(.legL), to: joint(J.hip(.left)) + E.Vec3(0, 0.05, 0.12), from: stand)
        poses.append(RigPose(file: "e3-5-knee-up.png", label: "5  Left ankle dragged up to the hip", angles: kneeUp, yaw: 70))
        // 6. A bow: the head dot dragged far forward and down.
        poses.append(RigPose(file: "e3-6-bow.png", label: "6  Head dragged far forward and down",
                             angles: rig.solve(chain(.head), to: headJoint + E.Vec3(0, -1, 1.2), from: stand), yaw: -85))
        // 7. A lean back: the head dot dragged far back.
        poses.append(RigPose(file: "e3-7-lean-back.png", label: "7  Head dragged far back",
                             angles: rig.solve(chain(.head), to: headJoint + E.Vec3(0, -0.4, -1.2), from: stand), yaw: -85))
        // 8. A side bend: the chest dot dragged far to the figure's right, the head with it.
        let sideBend = rig.solve(chain(.head), to: headJoint + E.Vec3(-1.2, -0.4, 0), from: stand)
        poses.append(RigPose(file: "e3-8-side-bend.png", label: "8  Head dragged far to the right", angles: sideBend, yaw: 0))
        // 9. A crouch: both feet pinned, the pelvis dragged down 0.45 m, the hands reaching forward.
        let feet = [chain(.legL), chain(.legR)].map { E.Pin(chain: $0, point: rig.effector($0, stand)) }
        var (low, crouch) = rig.movingRoot(.identity, to: E.Vec3(0, -0.45, 0), pose: stand, pins: feet)
        for side in [E.RoleChain.armL, .armR] {
            let base = skeleton.forwardKinematics(crouch)[chain(side).joints[0]].transformPoint(.zero)
            crouch = rig.solve(chain(side), to: base + E.Vec3(0, -0.1, 0.6), from: crouch)
        }
        poses.append(RigPose(file: "e3-9-crouch.png", label: "9  Feet pinned, pelvis dragged down 45 cm", placement: low,
                             angles: crouch, yaw: -60))
        // 10. The same pins, the pelvis dragged up a metre: it stops when a leg is straight.
        let bent = rig.solve(feet.map { E.Goal(chain: $0.chain, target: $0.point - E.Vec3(0, 0.2, 0)) }, from: stand)
        let (high, stretched) = rig.movingRoot(E.Placement(position: E.Vec3(0, -0.2, 0)), to: E.Vec3(0, 0.8, 0), pose: bent, pins: feet)
        poses.append(RigPose(file: "e3-10-full-stretch.png",
                             label: String(format: "10  Feet pinned, pelvis dragged up 1 m: stops after %.0f cm", (high.position.y + 0.2) * 100),
                             placement: high, angles: stretched, yaw: -60))

        var images = [CGImage]()
        for pose in poses {
            let figure = Mannequin.Figure(placement: E.Placement(yaw: pose.yaw))
            var (scene, meshes) = Mannequin.shot([(E.NodeID("fig1"), figure)], canvas: canvas, fill: 0.62)
            let i = scene.index(of: E.NodeID("fig1"))!
            scene.nodes[i].skeleton!.pose = pose.angles
            scene.nodes[i].placement.position = pose.placement.position
            let render = try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas, meshes: meshes)
            let image = onPaper(try E.CPURenderer(sampling: .four).render(render, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false }))
            try write(image, to: folder.appendingPathComponent(pose.file))
            images.append(image)
            print(pose.file, describe(pose.angles, skeleton))
        }
        try write(grid(images, labels: poses.map(\.label), columns: 4, title: "E3 — the rig at its limits (man, wooden, two-tone)"),
                  to: folder.appendingPathComponent("e3-contact-sheet.png"))
    }

    /// The owner's Q1/Q2 answer (Dec 6, §13): "look at how clip studio paint does the 3d look" — a light grey
    /// smooth body, Shaded by default, Toon and an outline as switches: `clipStudioCells`, the man in the
    /// smooth look on white, through E2.
    static func clipStudioLook(_ folder: URL) throws {
        let cells = try clipStudioCells()
        let images = try cells.map { onPaper(try Engine3D.CPURenderer(sampling: .four).render($0.scene, window: .whole(canvas),
                                                                                                pixelsPerPoint: 1, cancel: { false })) }
        try write(grid(images, labels: cells.map(\.label), columns: 4, title: clipStudioTitle),
                  to: folder.appendingPathComponent("q12-csp-style.png"))
        print("q12-csp-style.png")
    }

    static let clipStudioTitle = "Q1/Q2 as answered: Clip Studio's look — smooth body, light grey"

    /// The csp sheet's twelve cells: four columns (Shaded; Shaded with a thin outline; Toon with an
    /// outline; Toon without) by three rows (standing, running, three-quarter from above).
    static func clipStudioCells() throws -> [(label: String, scene: Engine3D.RenderScene)] {
        typealias E = Engine3D
        let srgb = E.linearRGB, line = srgb(38, 38, 44)
        let shaded = Mannequin.Style.shaded.material(lineWidth: 0)
        var shadedLined = shaded
        shadedLined.line = line; shadedLined.lineWidthPixels = 1.5
        let toonLined = Mannequin.Style.twoTone.material(lineWidth: 2.5)
        var toon = toonLined
        toon.lineWidthPixels = 0
        let columns: [(String, E.Material)] = [("Shaded", shaded), ("Shaded + thin outline", shadedLined),
                                                ("Toon + outline", toonLined), ("Toon, no outline", toon)]
        let rows: [(String, Mannequin.PosePreset, Float, Float)] = [("stand", .stand, -28, 4), ("run", .run, 38, 4),
                                                                    ("¾ from above", .stand, -40, 32)]
        var cells = [(label: String, scene: E.RenderScene)]()
        for (row, pose, yaw, pitch) in rows {
            for (column, material) in columns {
                let figure = Mannequin.Figure(look: .smooth, style: .shaded, pose: pose, hands: .relaxed, placement: E.Placement(yaw: yaw))
                var (scene, meshes) = Mannequin.shot([(E.NodeID("fig1"), figure)], canvas: canvas)
                let i = scene.index(of: E.NodeID("fig1"))!
                scene.nodes[i].meshes[0].material = material
                if pitch > 10 {
                    let c = scene.index(of: scene.camera)!
                    scene.nodes[c].camera!.pitch = pitch
                    scene.nodes[c].camera!.distance *= 1.12
                }
                cells.append(("\(column) — \(row)",
                              try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas, meshes: meshes)))
            }
        }
        return cells
    }

    /// FIGURE_3D E4: the csp sheet through E2 and through the Metal backend, side by side, and their
    /// difference amplified eight times (white where they agree). Prints each cell's largest difference,
    /// how many pixels differ by more than a level, and both renders' times on this Mac.
    static func clipStudioLookThroughMetal(_ folder: URL) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw CocoaError(.featureUnsupported) }
        let source = try String(contentsOfFile: "PaintSoftware/Engine3D/Metal/Engine3D.metal", encoding: .utf8)
        guard let metal = Engine3D.MetalRenderer(device: device, library: try device.makeLibrary(source: source, options: nil)) else {
            throw CocoaError(.featureUnsupported)
        }
        print("\(device.name): \(metal.sampleCount) samples, memoryless \(metal.memoryless), tile \(metal.tileEdge)²")
        let cells = try clipStudioCells()
        var cpuImages = [CGImage](), gpuImages = [CGImage](), diffImages = [CGImage]()
        for cell in cells {
            var start = Date()
            let cpu = try Engine3D.CPURenderer(sampling: .four).render(cell.scene, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false })
            let cpuTime = Date().timeIntervalSince(start)
            _ = try metal.render(cell.scene, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false })
            start = Date()
            let gpu = try metal.render(cell.scene, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false })
            let gpuTime = Date().timeIntervalSince(start)
            var diff = Engine3D.RGBA8Image(width: cpu.width, height: cpu.height, bytes: [UInt8](repeating: 0, count: cpu.bytes.count))
            var worst = 0, overOne = 0
            for p in 0..<(cpu.width * cpu.height) {
                var d = 0
                for c in 0..<4 { d = max(d, abs(Int(cpu.bytes[p * 4 + c]) - Int(gpu.bytes[p * 4 + c]))) }
                worst = max(worst, d)
                if d > 1 { overOne += 1 }
                let shade = UInt8(min(255, d * 8))
                diff.bytes[p * 4] = shade; diff.bytes[p * 4 + 3] = shade
            }
            cpuImages.append(onPaper(cpu)); gpuImages.append(onPaper(gpu)); diffImages.append(onPaper(diff))
            print(String(format: "%@: worst %d, %d px over a level of %d; E2 %.1f ms, E4 %.1f ms", cell.label, worst, overOne,
                         cpu.width * cpu.height, cpuTime * 1000, gpuTime * 1000))
        }
        let labels = cells.map(\.label)
        let e2 = grid(cpuImages, labels: labels, columns: 4, title: "E2 (CPU reference) — " + clipStudioTitle)
        let e4 = grid(gpuImages, labels: labels, columns: 4, title: "E4 (Metal) — " + clipStudioTitle)
        try write(e2, to: folder.appendingPathComponent("q12-csp-style-e2.png"))
        try write(e4, to: folder.appendingPathComponent("q12-csp-style-e4.png"))
        try write(grid(diffImages, labels: labels, columns: 4, title: "E2 vs E4: difference × 8 (white = equal)"),
                  to: folder.appendingPathComponent("q12-csp-e2-e4-difference.png"))
        let both = CGContext(data: nil, width: e2.width * 2 + 12, height: e2.height, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        both.setFillColor(CGColor(gray: 1, alpha: 1))
        both.fill(CGRect(x: 0, y: 0, width: both.width, height: both.height))
        both.draw(e2, in: CGRect(x: 0, y: 0, width: e2.width, height: e2.height))
        both.draw(e4, in: CGRect(x: e2.width + 12, y: 0, width: e4.width, height: e4.height))
        try write(both.makeImage()!, to: folder.appendingPathComponent("q12-csp-e2-vs-e4.png"))
        print("q12-csp-e2-vs-e4.png, q12-csp-style-e2.png, q12-csp-style-e4.png, q12-csp-e2-e4-difference.png")
    }

    /// FIGURE_3D H1: each preset (§5.3, owner Q7) on a left hand standing alone — smooth and blocks side
    /// by side, seen from the thumb side and straight at the palm — then the man's own hands in it, close
    /// up, so the figure is seen to hold the same hand.
    static func handPresets(_ folder: URL) throws {
        typealias E = Engine3D
        let size = Mannequin.Body.man.proportions.hand
        let material = Mannequin.Style.twoTone.material(lineWidth: 2.5)
        let lights = [E.Node(id: E.NodeID("sun"), light: .sun(E.Light.Sun(azimuth: -60, elevation: 40))),
                      E.Node(id: E.NodeID("amb"), light: .ambient(E.Light.Ambient(strength: 0.35)))]
        var meshes = [E.MeshID: E.Mesh]()
        for blocky in [false, true] { meshes[Hand.meshID(size, .left, blocky: blocky)] = Hand.mesh(size, .left, blocky: blocky) }
        var images = [CGImage](), labels = [String]()
        // Each preset twice: from the thumb side, smooth and blocks; then straight at the palm, so the
        // thumb's root and splay can be judged.
        for (view, yaw, pitch) in [("thumb side", Float(-40), Float(8)), ("palm", -90, 0)] {
            for preset in Hand.Preset.allCases {
                let shape = Hand.Shape(preset)
                var nodes = lights
                let across = E.Vec3(cos(yaw * .pi / 180), 0, -sin(yaw * .pi / 180))
                nodes.append(E.Node(id: E.NodeID("cam"), camera: E.Camera(pivot: E.Vec3(0, -0.1, 0), yaw: yaw, pitch: pitch, distance: 0.8, lens: 50)))
                for (k, blocky) in [false, true].enumerated() {
                    nodes.append(Hand.node(E.NodeID("hand\(k)"), size, .left, shape: shape, blocky: blocky, material: material,
                                           placement: E.Placement(position: across * (k == 0 ? -0.1 : 0.1))))
                }
                let scene = E.Scene(nodes: nodes, camera: E.NodeID("cam"))
                let render = try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas, meshes: meshes)
                let image = onPaper(try E.CPURenderer(sampling: .four).render(render, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false }))
                let file = "h1-\(preset.rawValue)\(view == "palm" ? "-palm" : "").png"
                try write(image, to: folder.appendingPathComponent(file))
                images.append(image)
                labels.append("\(preset.rawValue), \(view) — smooth (left), blocks (right)")
                print(file)
            }
        }
        // The man's hands in point and fist, framed on the right hand from the front.
        for (preset, look) in [(Hand.Preset.point, Mannequin.Look.wooden), (.fist, .smooth)] {
            let figure = Mannequin.Figure(look: look, style: .twoTone, pose: .stand, hands: preset, placement: E.Placement(yaw: 20))
            var (scene, figureMeshes) = Mannequin.shot([(E.NodeID("fig1"), figure)], canvas: canvas)
            let i = scene.index(of: E.NodeID("fig1"))!
            let model = scene.nodes[i].skeleton!.skeleton.forwardKinematics(scene.nodes[i].skeleton!.pose)
            let wrist = model[scene.nodes[i].skeleton!.skeleton.index(named: Hand.wrist(.right))!].transformPoint(.zero)
            let c = scene.index(of: scene.camera)!
            scene.nodes[c].camera = E.Camera(pivot: figure.placement.matrix.transformPoint(wrist - E.Vec3(0, 0.08, 0)), yaw: 20, pitch: 5,
                                              distance: 0.9, lens: 50)
            let render = try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas, meshes: figureMeshes)
            let image = onPaper(try E.CPURenderer(sampling: .four).render(render, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false }))
            let file = "h1-figure-\(preset.rawValue)-\(look.rawValue).png"
            try write(image, to: folder.appendingPathComponent(file))
            images.append(image)
            labels.append("the man's right hand: \(preset.rawValue), \(look.rawValue)")
            print(file)
        }
        try write(grid(images, labels: labels, columns: 5, title: "H1 — the hand presets (two-tone): thumb side, then palm, then on the figure"),
                  to: folder.appendingPathComponent("h1-contact-sheet.png"))
    }

    /// The body joints whose angles sit on a limit, for the picture's log.
    static func describe(_ angles: [Engine3D.JointAngles], _ skeleton: Engine3D.Skeleton) -> String {
        var notes = [String]()
        for (joint, a) in zip(skeleton.joints, angles) where !joint.name.contains("1") && !joint.name.contains("2") && !joint.name.contains("3") {
            for (axis, value, limit) in [("bend", a.bend, joint.limits.bend), ("side", a.side, joint.limits.side), ("twist", a.twist, joint.limits.twist)] {
                if case .range(let lower, let upper) = limit, lower != upper, abs(value - lower) < 0.05 || abs(value - upper) < 0.05 {
                    notes.append("\(joint.name).\(axis)=\(Int(value.rounded()))")
                }
            }
        }
        return notes.isEmpty ? "(no limit reached)" : "at limits: " + notes.joined(separator: " ")
    }

    // MARK: H2 — the hand from 21 points

    /// FIGURE_3D H2: a few hands posed, photographed as a recognizer would report them (21 points, noise of
    /// 0.001 image heights, a 4:3 photo whose focal length is one image height) and fitted by `HandFit`.
    /// Each row: the source and the fit from the photo's camera — the photo's points red, the fit's joints
    /// blue — then both from the side, where depth shows.
    static func handFits(_ folder: URL) throws {
        typealias E = Engine3D
        let size = Mannequin.Body.man.proportions.hand, aspect = canvas.width / canvas.height
        let material = Mannequin.Style.twoTone.material(lineWidth: 2.5)
        var seeded = UInt64(11)
        func uniform(_ range: ClosedRange<Float>) -> Float {
            seeded = seeded &* 6364136223846793005 &+ 1442695040888963407
            return range.lowerBound + Float(seeded >> 40) / Float(1 << 24) * (range.upperBound - range.lowerBound)
        }
        func gaussian() -> Float { (-2 * log(max(uniform(0...1), 1e-7))).squareRoot() * cos(2 * .pi * uniform(0...1)) }
        struct Case { var label: String; var side: Content3D.Side; var angles: [E.JointAngles]; var rotation: E.Quat; var lowIndex = false }
        func shape(_ preset: Hand.Preset, _ side: Content3D.Side) -> [E.JointAngles] {
            let named = Hand.Shape(preset).angles(side)
            return Hand.skeleton(size, side).joints.map { named[$0.name] ?? .zero }
        }
        func random(_ side: Content3D.Side) -> [E.JointAngles] {
            let skeleton = Hand.skeleton(size, side)
            func value(_ l: E.AxisLimit) -> Float { if case .range(let a, let b) = l, a < b { return uniform(a...b) }; return 0 }
            var a = skeleton.joints.enumerated().map { i, j in i == 0 ? E.JointAngles.zero : E.JointAngles(bend: value(j.limits.bend), side: value(j.limits.side)) }
            for f in Hand.Finger.allCases where f != .thumb {
                let pip = skeleton.index(named: Hand.joint(f, 2, side))!, dip = skeleton.index(named: Hand.joint(f, 3, side))!
                a[dip].bend = skeleton.joints[dip].limits.bend.clamp(a[pip].bend * 2 / 3 + uniform(-10...10))
            }
            return a
        }
        let turn = { (yaw: Float, pitch: Float, roll: Float) in E.Quat.yawPitchRoll(yaw, pitch, roll) }
        let cases = [
            Case(label: "grip, left, thumb side", side: .left, angles: shape(.grip, .left), rotation: turn(35, -20, 160)),
            Case(label: "point, right, palm toward the camera", side: .right, angles: shape(.point, .right), rotation: turn(-80, 10, 175)),
            Case(label: "random legal pose, left", side: .left, angles: random(.left), rotation: turn(-30, 25, 150)),
            Case(label: "random legal pose, right", side: .right, angles: random(.right), rotation: turn(120, -15, -160)),
            Case(label: "fist, right; the index tip below the floor", side: .right, angles: shape(.fist, .right), rotation: turn(20, 0, 170), lowIndex: true),
        ]
        var images = [CGImage](), labels = [String]()
        for (n, c) in cases.enumerated() {
            let skeleton = Hand.skeleton(size, c.side), layout = Hand.layout(size, c.side, wrist: .zero, parent: nil)
            func joints(_ angles: [E.JointAngles]) -> [E.Vec3] {
                let model = skeleton.forwardKinematics(angles)
                var points = [model[0].transformPoint(.zero)]
                for f in Hand.Finger.allCases {
                    let ids = (1...3).map { skeleton.index(named: Hand.joint(f, $0, c.side))! }
                    points += ids.map { model[$0].transformPoint(.zero) }
                    let d = layout[ids[2]]
                    points.append(model[ids[2]].transformPoint(E.Vec3(0, E.length(d.end - d.frame.transformPoint(.zero)), 0)))
                }
                return points
            }
            let source = joints(c.angles)
            let position = E.Vec3(0, 0, -0.45) - c.rotation.rotate(source[HandFit.landmark(.middle, 0)])
            func image(_ p: E.Vec3, _ rotation: E.Quat, _ at: E.Vec3) -> E.Vec2 {
                let q = rotation.rotate(p) + at
                return E.Vec2(q.x, q.y) / -q.z
            }
            var observation = HandObservation(
                points: source.map { let u = image($0, c.rotation, position); return E.Vec2((u.x + 0.001 * gaussian()) / aspect + 0.5, u.y + 0.001 * gaussian() + 0.5) },
                confidence: Array(repeating: 0.9, count: 21), chirality: c.side, imageAspect: aspect, focalLength: 1)
            if c.lowIndex { observation.confidence[HandFit.landmark(.index, 3)] = 0.1 }
            guard let fit = HandFit.fit(observation, size: size) else { print("no fit:", c.label); continue }
            let errors = (1..<16).map { i -> Float in
                let a = c.angles[i].rotation, b = fit.angles[i].rotation
                return 2 * acos(min(abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w), 1)) * 180 / .pi
            }
            let fitted = joints(fit.angles).map { image($0, fit.rotation, fit.position) }
            let meshes = [Hand.meshID(size, c.side, blocky: false): Hand.mesh(size, c.side, blocky: false)]
            func render(_ angles: [E.JointAngles], _ placement: E.Placement, yaw: Float, dots: [(E.Vec2, CGColor)]) throws -> CGImage {
                let camera = E.Camera(pivot: E.Vec3(0, 0, -0.45), yaw: yaw, pitch: 0, distance: 0.45, lens: 24)
                let nodes = [E.Node(id: E.NodeID("cam"), camera: camera),
                             E.Node(id: E.NodeID("sun"), light: .sun(E.Light.Sun(azimuth: -40, elevation: 40))),
                             E.Node(id: E.NodeID("amb"), light: .ambient(E.Light.Ambient(strength: 0.35))),
                             E.Node(id: E.NodeID("hand"), placement: placement,
                                    meshes: [E.MeshInstance(mesh: Hand.meshID(size, c.side, blocky: false), material: material, skin: E.NodeID("hand"))],
                                    skeleton: E.SkeletonInstance(skeleton: skeleton, pose: angles))]
                let scene = E.Scene(nodes: nodes, camera: E.NodeID("cam"))
                let render = try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas, meshes: meshes)
                let picture = onPaper(try E.CPURenderer(sampling: .four).render(render, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false }))
                let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
                for (u, colour) in dots {
                    context.setFillColor(colour)
                    let x = CGFloat((u.x / aspect + 0.5) * canvas.width), y = CGFloat((u.y + 0.5) * canvas.height)
                    context.fillEllipse(in: CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
                }
                return context.makeImage()!
            }
            let red = CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1), blue = CGColor(red: 0.1, green: 0.3, blue: 0.95, alpha: 1)
            let photo = observation.points.enumerated().filter { observation.confidence[$0.offset] >= HandFit.confidenceFloor }
                .map { (E.Vec2(($0.element.x - 0.5) * aspect, $0.element.y - 0.5), red) }
            let sourcePlacement = E.Placement(position: position, rotation: c.rotation)
            let row = [try render(c.angles, sourcePlacement, yaw: 0, dots: photo),
                       try render(fit.angles, fit.placement, yaw: 0, dots: photo + fitted.map { ($0, blue) }),
                       try render(c.angles, sourcePlacement, yaw: 90, dots: []),
                       try render(fit.angles, fit.placement, yaw: 90, dots: [])]
            let summary = String(format: "worst joint %.1f°, mean %.1f°", errors.max()!, errors.reduce(0, +) / 15)
            for (k, image) in row.enumerated() {
                let file = "h2-\(n + 1)-\(["source", "fit", "source-side", "fit-side"][k]).png"
                try write(image, to: folder.appendingPathComponent(file))
                images.append(image)
            }
            labels += ["\(n + 1). \(c.label) — source, photo's points",
                       "fit (\(fit.side.rawValue)\(fit.relaxed.isEmpty ? "" : ", relaxed: " + fit.relaxed.map(\.rawValue).joined(separator: ","))) — \(summary)",
                       "source from the side", "fit from the side"]
            print(c.label, summary, String(format: "error %.4f palm lengths", fit.error))
        }
        try write(grid(images, labels: labels, columns: 4,
                       title: "H2 — HandFit: synthetic photos (red points) and the fitted hand (blue joints); right, both from the side"),
                  to: folder.appendingPathComponent("h2-contact-sheet.png"))
    }

    static func text(_ string: String, at point: CGPoint, size: CGFloat, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: 0.1, alpha: 1)] as CFDictionary
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attributes)!)
        context.textPosition = point
        CTLineDraw(line, context)
    }

    static func write(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
