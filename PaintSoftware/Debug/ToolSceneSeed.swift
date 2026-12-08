import CoreGraphics
import Foundation

/// **The timed tool sweep's scene: the owner's Test1 as his Dec 7 recording holds it** —
/// `-uiTestSeedToolScene`, read by `ToolLatencyUITests` (whose `Scene` mirrors `ToolScene`).
///
/// One Normal folder holding, bottom to top: the **active** layer; a **graded** vector layer (HSV Shift,
/// the hue turned half way round) over the band's left end; and two **heavy** layers of grey scribbles
/// with the owner's per-frame counts — his Vector 3 (536, 240, 1,224, 646, 267 strokes on five cels) and
/// Layer 6 (569 on frame 1, one cel of 3,418 held over frames 2–4, and frame 5 bare), 6,900 strokes in
/// all. The scribbles keep to the paper's top and bottom thirds; the middle is the probes' room.
///
/// The active layer draws on every frame a red band across the middle (densely sampled, so an eraser
/// can cut it anywhere) and a red **flag** whose place
/// says the frame; on the current frame (3) also the things the tools act on — a closed ring to fill, a
/// short block to lasso and move, and a short stroke whose end Liquify grabs. The lower heavy layer draws
/// a green mark across the band, the upper a blue post (both on every cel). The test's probes read those
/// marks, so every picture a tool leaves on screen is checked against the one it should leave.
///
/// The test target does not compile app sources, so the layout lives twice: keep `ToolScene` and the
/// test's `Scene` in step.
enum ToolSceneSeed {

    enum ToolScene {
        static let frames = 5
        static let currentFrame = 2
        static let lowerStrokes = [536, 240, 1_224, 646, 267]
        /// Frame 1's cel, then one cel over frames 2–4; frame 5 has the post alone.
        static let upperStrokes = (first: 569, held: 3_418)
        static let bandY: CGFloat = 0.5
        static let bandWidth: CGFloat = 0.06
        static let gradeSpan: (CGFloat, CGFloat) = (0.12, 0.26)
        static let postX: CGFloat = 0.38
        static let markX: CGFloat = 0.5
        static let flagY: CGFloat = 0.40
        static func flagX(_ frame: Int) -> CGFloat { 0.06 + 0.05 * CGFloat(frame) }
        static let ring = (x: CGFloat(0.80), y: CGFloat(0.60), radius: CGFloat(0.025))
        /// Above the band: Select's panel stands over the paper below it while a loop is drawn.
        static let block = (from: CGFloat(0.60), to: CGFloat(0.62), y: CGFloat(0.42))
        static let grab = (from: CGFloat(0.06), to: CGFloat(0.30), y: CGFloat(0.60))
    }

    static func seedIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedToolScene"),
              let size = canvasManager.canvasSize, let folder = canvasManager.addFolder(name: "Folder") else { return }
        for _ in 1..<4 { _ = canvasManager.addVectorLayer() }
        var brush = canvasManager.toolProfiles.brush.preset
        brush.size = size.height / 400
        func line(_ points: [CGPoint], _ colour: CodableColor, width: CGFloat) -> VectorStroke {
            VectorStroke(id: UUID(), brush: brush, color: colour, size: width, opacity: 1,
                         samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                                channels: .pressureOnly))
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: size.width * x, y: size.height * y) }
        // A fixed generator: every run and every build draws the same scribbles.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
        }
        let grey = CodableColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1)
        let red = CodableColor(red: 0.9, green: 0, blue: 0, alpha: 1)
        func scribbles(_ count: Int) -> [VectorStroke] {
            (0..<count).map { _ in
                let top = random() < 0.5
                let (low, high): (CGFloat, CGFloat) = top ? (0.03, 0.33) : (0.67, 0.97)
                var x = 0.05 + random() * 0.9, y = low + random() * (high - low)
                let points = (0..<12).map { _ -> CGPoint in
                    x = min(0.98, max(0.02, x + (random() - 0.5) * 0.02))
                    y = min(high, max(low, y + (random() - 0.5) * 0.02))
                    return at(x, y)
                }
                return line(points, grey, width: brush.size)
            }
        }
        let band = size.height * ToolScene.bandWidth
        func vertical(_ x: CGFloat, _ colour: CodableColor) -> VectorStroke {
            line([at(x, ToolScene.bandY - 0.1), at(x, ToolScene.bandY + 0.1)], colour, width: band / 2)
        }
        func cel(_ start: Int, _ length: Int, _ strokes: [VectorStroke]) -> Cel {
            let cel = Cel(id: UUID(), startFrame: start, frameCount: length,
                          raster: .empty(size: size), vector: .empty(size: size))
            for stroke in strokes { cel.vector?.addStroke(stroke) }
            return cel
        }
        for layerIndex in 0..<4 { canvasManager.layers[layerIndex].parentFolderID = folder }
        // The active layer.
        canvasManager.layers[0].cels = (0..<ToolScene.frames).map { frame in
            let flag = ToolScene.flagX(frame)
            // Sampled every 0.5 % of the paper: an eraser acts where a sample lands within its nib.
            let bandLine = (0...160).map { at(0.1 + 0.8 * CGFloat($0) / 160, ToolScene.bandY) }
            var strokes = [line(bandLine, red, width: band),
                           line([at(flag, ToolScene.flagY), at(flag + 0.02, ToolScene.flagY)], red, width: band / 2)]
            if frame == ToolScene.currentFrame {
                let ring = ToolScene.ring
                strokes.append(line((0...48).map { step in
                    let angle = CGFloat(step) / 48 * 2 * .pi
                    return at(ring.x + ring.radius * cos(angle), ring.y + ring.radius * sin(angle))
                }, red, width: brush.size * 2))
                strokes.append(line([at(ToolScene.block.from, ToolScene.block.y), at(ToolScene.block.to, ToolScene.block.y)],
                                    red, width: band / 2))
                strokes.append(line([at(ToolScene.grab.from, ToolScene.grab.y), at(ToolScene.grab.to, ToolScene.grab.y)],
                                    red, width: band / 2))
            }
            return cel(frame, 1, strokes)
        }
        // The graded layer.
        canvasManager.layers[1].cels = (0..<ToolScene.frames).map { frame in
            cel(frame, 1, [line([at(ToolScene.gradeSpan.0, ToolScene.bandY), at(ToolScene.gradeSpan.1, ToolScene.bandY)],
                                grey, width: band * 2)])
        }
        canvasManager.layers[1].effect = .hsvShift(Effect.HSVShift(hueDegrees: 180))
        // The owner's Vector 3.
        let green = CodableColor(red: 0, green: 0.8, blue: 0, alpha: 1)
        canvasManager.layers[2].cels = ToolScene.lowerStrokes.enumerated().map { frame, count in
            cel(frame, 1, scribbles(count) + [vertical(ToolScene.markX, green)])
        }
        // The owner's Layer 6.
        let blue = CodableColor(red: 0, green: 0, blue: 0.9, alpha: 1)
        let held = ToolScene.frames - 2
        canvasManager.layers[3].cels = [cel(0, 1, scribbles(ToolScene.upperStrokes.first) + [vertical(ToolScene.postX, blue)]),
                                        cel(1, held, scribbles(ToolScene.upperStrokes.held) + [vertical(ToolScene.postX, blue)]),
                                        cel(1 + held, 1, [vertical(ToolScene.postX, blue)])]
        canvasManager.currentLayerIndex = 0
        canvasManager.currentFrame = ToolScene.currentFrame
        // The folder and layers above were added through the verbs the artist's taps call, each an undo
        // step: the owner's document opens with none, and an Undo must never take the scene apart.
        canvasManager.history.removeAll()
        canvasManager.refreshUndoRedoState()
    }
}
