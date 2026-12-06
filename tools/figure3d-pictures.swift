// Renders FIGURE_3D.md's Q1/Q2 pictures for the owner through the engine's CPU renderer (E2): the three
// looks and the three draw styles at his 1080×810, on white paper as the canvas shows them, a contact
// sheet of those, and the four bodies (Q8) side by side. A macOS tool — CoreGraphics only writes the PNGs; every pixel comes from Engine3D.
//
//   swiftc -O -parse-as-library $(find PaintSoftware/Engine3D -name '*.swift') tools/figure3d-pictures.swift \
//     -o /tmp/figure3d-pictures && /tmp/figure3d-pictures ~/PaintWork/<folder>

import CoreGraphics
import CoreText
import Foundation
import ImageIO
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
        let poses: [(Mannequin.PosePreset, Float, Mannequin.HandPreset)] = [(.stand, -28, .relaxed), (.run, 38, .fist)]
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
        try write(contactSheet(images, labels: shots.map(\.label)), to: folder.appendingPathComponent("contact-sheet.png"))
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
                       hands: Mannequin.HandPreset) -> Mannequin.Figure {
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

    /// Four columns (Q1's two poses, then Q2's) by three rows, each at half size under its label.
    static func contactSheet(_ images: [CGImage], labels: [String]) -> CGImage {
        let cellW = 540, cellH = 405, labelH = 34, gap = 12, header = 56
        let width = 4 * cellW + 5 * gap, height = header + 3 * (cellH + labelH) + 4 * gap
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.93, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        text("Q1 — which look?  (left two columns)          Q2 — which draw style?  (right two columns)",
             at: CGPoint(x: gap, y: height - 38), size: 22, in: context)
        for (i, image) in images.enumerated() {
            let section = i / 6, row = (i % 6) / 2, pose = i % 2
            let column = section * 2 + pose
            let x = gap + column * (cellW + gap)
            let top = height - header - row * (cellH + labelH + gap)
            context.draw(image, in: CGRect(x: x, y: top - labelH - cellH, width: cellW, height: cellH))
            text(labels[i], at: CGPoint(x: x + 4, y: top - labelH + 10), size: 15, in: context)
        }
        return context.makeImage()!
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
