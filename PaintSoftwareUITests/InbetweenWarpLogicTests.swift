import XCTest
import UIKit

@MainActor
final class InbetweenWarpLogicTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("warp-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
    }

    override func tearDownWithError() throws {
        ProjectBackupManager.rootDirectoryOverride = nil
        try FileManager.default.removeItem(at: root)
    }

    private func line(_ x: CGFloat) -> VectorStroke {
        let samples = (0...24).map { VectorSample(x: x + CGFloat($0), y: 32, pressure: 1) }
        return VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                            color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                            size: 4, opacity: 1, samples: StrokeSamples(samples, channels: .pressureOnly))
    }

    private func drawing() -> CanvasManager {
        let m = CanvasFixture.manager(layerCount: 1)
        m.addVectorLayer()
        let size = CanvasFixture.canvasSize
        let cels = (0..<3).map {
            Cel(id: UUID(), startFrame: $0 * 4, frameCount: 4, raster: .empty(size: size), vector: .empty(size: size))
        }
        m.layers[1].cels = cels
        cels[0].vector?.addStroke(line(12))
        cels[2].vector?.addStroke(line(28))
        m.enterInterpolateMode()
        for cel in [cels[0], cels[2]] { m.toggleInterpolationReference(celID: cel.id, inLayer: m.layers[1].id) }
        XCTAssertNil(m.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))
        m.currentFrame = 4
        XCTAssertTrue(m.settleInbetweens())
        m.history.removeAll()
        return m
    }

    private func save(_ m: CanvasManager) -> URL {
        let url = ProjectStore.createNewProjectURL(name: "Warp")
        let saved = expectation(description: "saved")
        ProjectStore.save(m, to: url) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 30)
        return url
    }

    private func verify(_ m: CanvasManager, _ label: HistoryActionLabel) throws {
        let layer = m.layers[1]
        let cel = layer.cels[1]
        let corrected = try XCTUnwrap(cel.interpolation)
        XCTAssertEqual(m.history.undoStack.map(\.label), [label])
        XCTAssertTrue(cel.vector?.elements.isEmpty == true)
        let id = try XCTUnwrap(m.derivedCelContent(for: cel, atFrame: 4)?.identity)
        func bake(_ quality: RenderQuality) throws -> String {
            let picture = try XCTUnwrap(m.makeFrameRecipe(atFrame: 4, quality: quality, includeBackground: true))
            return FrameBakeKey(recipe: picture, renderResolution: .full, backend: .coreGraphics,
                                formatVersion: FrameBakeStore.formatVersion).fileName
        }
        let full = try bake(.full), preview = try bake(.preview)
        func picture(_ recipe: InterpolationRecipe, at t: CGFloat, in manager: CanvasManager) throws -> [VectorElement] {
            try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe, at: t,
                content: manager.interpolationContentProvider)).displayList
        }
        func checkBend(_ recipe: InterpolationRecipe, at t: CGFloat, in manager: CanvasManager,
                      file: StaticString = #filePath, line: UInt = #line) throws {
            let points = try picture(recipe, at: t, in: manager).flatMap { $0.stroke?.samples.positions ?? [] }
            let target = CGPoint(x: 24 + 16 * t, y: 44)
            XCTAssertLessThan(points.map { Inbetween.dist($0, target) }.min() ?? .infinity, 2,
                              "the smile must follow Timing at \(t)", file: file, line: line)
        }
        try checkBend(corrected, at: 0.5, in: m)
        m.undo()
        let plain = m.layers[1].cels[1]
        let unbent = try XCTUnwrap(plain.interpolation)
        XCTAssertNotEqual(m.derivedCelContent(for: plain, atFrame: 4)?.identity, id)
        XCTAssertNotEqual(corrected.contentFingerprint, unbent.contentFingerprint)
        XCTAssertNotEqual(try bake(.full), full)
        XCTAssertNotEqual(try bake(.preview), preview)
        let points = try picture(unbent, at: 0.5, in: m).flatMap { $0.stroke?.samples.positions ?? [] }
        XCTAssertTrue(points.allSatisfy { abs($0.y - 32) < 0.1 })
        m.redo()
        XCTAssertEqual(m.derivedCelContent(for: m.layers[1].cels[1], atFrame: 4)?.identity, id)
        XCTAssertEqual(try bake(.full), full)
        XCTAssertEqual(try bake(.preview), preview)
        for t: CGFloat in [0.15, 0.48, 0.52, 0.85] { try checkBend(corrected, at: t, in: m) }
        XCTAssertEqual(layer.cels[0].vector?.strokes.first?.samples, line(12).samples)
        XCTAssertEqual(layer.cels[2].vector?.strokes.first?.samples, line(28).samples)
        m.setInterpolationT(0.8, forCel: cel.id, inLayer: layer.id)
        let saved = save(m)
        let reopened = try XCTUnwrap(ProjectStore.load(from: saved))
        let index = try XCTUnwrap(reopened.layers.firstIndex { $0.id == layer.id })
        let recipe = try XCTUnwrap(reopened.layers[index].cels[1].interpolation)
        XCTAssertEqual(recipe.t, 0.8)
        try checkBend(recipe, at: recipe.t, in: reopened)
        _ = reopened.inbetweenSpans(of: recipe, jobClass: .answer)
        XCTAssertTrue(reopened.settleInbetweens())
        let live = try picture(recipe, at: recipe.t, in: reopened)
        XCTAssertNil(reopened.commitInterpolation(layerIndex: index, celIndex: 1))
        waitFor { reopened.layers[index].cels[1].interpolation == nil }
        XCTAssertEqual(reopened.layers[index].cels[1].vector?.elements, live)
    }

    /// Real packages and all their sidecars, with just the recipe written as a version-1 writer
    /// wrote it. The launch repair has to retain copies in history as well as live artwork.
    func testPreviousPackageUpgradeAndDamagedCurrentRecipe() throws {
        let m = drawing()
        let live = save(m)
        let sidecar = try XCTUnwrap(ProjectRecipeMetadata.reader(in: live).urls.first)
        var old = try ProjectRecipeMetadata.object(at: sidecar)
        old["geometryVersion"] = 1
        old.removeValue(forKey: "correction")
        try JSONSerialization.data(withJSONObject: old).write(to: sidecar, options: .atomic)
        let backup = ProjectBackupManager.backupsDirectory(projectID: m.projectID)
            .appendingPathComponent("before.paintproj")
        let trash = ProjectBackupManager.trashDirectory.appendingPathComponent("discarded.paintproj")
        for version in [backup, trash] { try FileManager.default.copyItem(at: live, to: version) }
        XCTAssertFalse(ProjectBackupManager.validateProject(at: live), "current decoding requires the upgrade")
        let savedSettings = ProjectBackupManager.settings
        let suite = "drawing-upgrade-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        ProjectBackupManager.settings = AppSettings(defaults: defaults)
        defer {
            ProjectBackupManager.settings = savedSettings
            defaults.removePersistentDomain(forName: suite)
        }
        try ProjectBackupManager.upgradeDrawingCorrections()
        for version in [live, backup, trash] {
            let loaded = try XCTUnwrap(ProjectStore.load(from: version))
            let cels = try XCTUnwrap(loaded.layers.first { $0.cels.count == 3 }?.cels)
            let recipe = try XCTUnwrap(cels[1].interpolation)
            XCTAssertEqual(recipe.t, 0.5)
            XCTAssertTrue(recipe.correction.lines.isEmpty)
            XCTAssertEqual(cels[0].vector?.strokes.first?.samples.positions, line(12).samples.positions)
        }
        // Loss of the mandatory field on current art is damage, never an old version.
        var damaged = try ProjectRecipeMetadata.object(at: sidecar)
        damaged.removeValue(forKey: "correction")
        let data = try JSONSerialization.data(withJSONObject: damaged)
        try data.write(to: sidecar, options: .atomic)
        try ProjectRecipeMetadata.upgradeRecipes(in: live) {}
        XCTAssertEqual(try Data(contentsOf: sidecar), data)
        XCTAssertFalse(ProjectBackupManager.validateProject(at: live))
        XCTAssertNil(ProjectStore.load(from: live))
    }

    func testLiquifiedSmileFollowsFaceAndLeavesNewInkAlone() throws { try smile(using: .liquify) }
    func testPuppetSmileFollowsFaceAndLeavesNewInkAlone() throws { try smile(using: .puppetWarp) }

    func testRedrawnSmileKeepsItsBendWith128UnrelatedBlackArcs() throws {
        try smile(using: .liquify, detailed: true)
    }

    private func smile(using tool: HistoryActionLabel, detailed: Bool = false) throws {
        let size = CGSize(width: 512, height: 512)
        let m = CanvasFixture.manager(layerCount: 1)
        m.canvasSize = size
        m.addVectorLayer()
        let cels = (0..<4).map { Cel(id: UUID(), startFrame: $0 * 3, frameCount: 3,
                                     raster: .empty(size: size), vector: .empty(size: size)) }
        let layer = m.layers[1].id
        m.layers[1].cels = cels
        func line(_ points: [CGPoint]) -> VectorElement {
            .stroke(VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 5, opacity: 1,
                samples: StrokeSamples(points.map { VectorSample(point: $0) }, channels: .pressureOnly)))
        }
        // A pattern across the lower half of the paper, untouched when the face is redrawn.
        var pattern: [VectorElement] = []
        if detailed {
            for i in 0..<128 {
                let x = 16 + 32 * (i % 16), y = 290 + 26 * (i / 16)
                pattern.append(line([CGPoint(x: x - 10, y: y), CGPoint(x: x, y: y + 9), CGPoint(x: x + 10, y: y)]))
            }
        }
        func draw(_ x: CGFloat, in index: Int, redrawn: Bool) throws {
            let canvas = try XCTUnwrap(cels[index].vector)
            var points = InbetweenBenchScenes.faceForWarp(x: x, canvas: size)
            if redrawn { points[3].reverse() }
            var elements = points.map(line)
            if redrawn {
                elements.append(line((0...40).map { CGPoint(x: 236 + $0, y: 159 + $0) }))
            }
            canvas.elements = elements + pattern
            canvas.bumpVersion()
        }
        try draw(0.4, in: 0, redrawn: false)
        try draw(0.6, in: 3, redrawn: false)
        m.enterInterpolateMode()
        for i in [0, 3] { m.toggleInterpolationReference(celID: cels[i].id, inLayer: layer) }
        for i in [1, 2] {
            XCTAssertNil(m.interpolate(mode: .generate, layerIndex: 1, celIndex: i))
            m.layers[1].cels[i].interpolation?.t = 0.5
        }
        m.currentFrame = 3
        XCTAssertTrue(m.settleInbetweens())
        func image(_ index: Int = 1) throws -> UIImage {
            try XCTUnwrap(m.interpolatedImage(forCel: cels[index].id, inLayer: layer))
        }
        let original = try image()
        let sourceBytes = try JSONEncoder().encode([cels[0], cels[3]].flatMap { $0.vector?.strokes ?? [] }).count
        let centre = CGPoint(x: 256, y: 179.2), end = CGPoint(x: 256, y: 210)
        if tool == .liquify {
            let profile = ToolProfile(preset: BrushLibrary.roundSoft, size: 84, opacity: 1)
            var s = try XCTUnwrap(m.beginLiquify(layerID: layer, profile: profile, size: 84, seed: 10))
            s.samples = StrokeSamples([VectorSample(point: centre), VectorSample(point: end)], channels: .pressureOnly)
            s.window = CGRect(origin: .zero, size: size)
            m.holdLiquify(&s)
            m.commitLiquify(s)
            waitFor { !m.liquifyLiftPending }
        } else {
            XCTAssertTrue(m.beginDrawingPuppet())
            for p in [CGPoint(x: 223, y: 127), CGPoint(x: 289, y: 127),
                      CGPoint(x: 215, y: 169), CGPoint(x: 297, y: 169)] {
                XCTAssertTrue(m.puppetGestureBegan())
                _ = m.dropPuppetPin(at: p)
                m.puppetGestureEnded()
            }
            XCTAssertTrue(m.puppetGestureBegan())
            let pin = try XCTUnwrap(m.dropPuppetPin(at: centre))
            m.dragPuppetPin(pin, to: end)
            m.puppetGestureEnded()
            m.commitPuppet()
            waitFor { m.puppet == nil }
        }
        let smile = try image()
        XCTAssertEqual(try image(2).pngData(), original.pngData(), "neighbouring drawing")
        XCTAssertNotEqual(smile.pngData(), original.pngData())
        try draw(0.66, in: 0, redrawn: true)
        try draw(0.86, in: 3, redrawn: true)
        let recipe = try XCTUnwrap(m.layers[1].cels[1].interpolation)
        _ = m.inbetweenSpans(of: recipe, jobClass: .answer)
        XCTAssertTrue(m.settleInbetweens())
        let spans = m.inbetweenSpans(of: recipe, jobClass: .answer)
        let moved = try image()
        let drawing = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe, at: 0.5,
            content: m.interpolationContentProvider, spans: spans.spans))
        let bytes = try JSONEncoder().encode(recipe.correction).count
        print("Smile-\(tool): \(bytes) correction bytes for \(recipe.correction.lines.count) lines, \(sourceBytes) bytes for both source drawings")
        XCTAssertLessThan(bytes, sourceBytes)
        let restored = try JSONDecoder().decode(DrawingCorrection.self, from: JSONEncoder().encode(recipe.correction))
        var decoded = recipe
        decoded.correction = restored
        let loaded = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: decoded, at: 0.5,
            content: m.interpolationContentProvider, spans: spans.spans))
        XCTAssertEqual(loaded.displayList, drawing.displayList)
        let mouth = try XCTUnwrap(drawing.ink[3].element.stroke)
        XCTAssertLessThan(Inbetween.dist(mouth.samples[40].point, CGPoint(x: 389.12, y: 210)), 4,
                          "the corrected mouth followed the face, even drawn backwards")
        XCTAssertEqual(drawing.ink[4].element.stroke?.samples.positions,
                       cels[0].vector?.elements[4].stroke?.samples.positions, "new line through old mouth remains straight")
        if detailed {
            // Scrub back and forth across the handover using the span the live tool actually holds.
            let span = try XCTUnwrap(spans.spans.first ?? nil)
            let start = CACurrentMediaTime()
            for step in 0..<32 {
                let t = CGFloat(step < 16 ? step : 31 - step) / 15
                let picture = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe, at: t,
                    content: m.interpolationContentProvider, spans: spans.spans))
                let point = try XCTUnwrap(picture.ink[t < 0.5 ? 3 : span.keyA.count + 3].element.stroke?.samples[40].point)
                XCTAssertEqual(point.y, 210, accuracy: 4, "smile through Timing at \(t)")
                XCTAssertEqual(picture.ink[4].element, span.keyA[4], "new stroke through the old position")
                _ = span.matches(for: recipe.correction.id, segment: 0) {
                    XCTFail("Timing lost its resolved drawing positions")
                    return [:]
                }
            }
            print("DENSE 32 Timing pictures in \(CACurrentMediaTime() - start) s")
        }
        let strip = UIGraphicsImageRenderer(size: CGSize(width: 1536, height: detailed ? 492 : 300)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1536, height: detailed ? 492 : 300))
            for (i, frame) in [original, smile, moved].enumerated() {
                frame.draw(in: CGRect(x: i * 512, y: -20, width: 512, height: 512))
            }
        }
        let attachment = XCTAttachment(image: strip)
        attachment.name = detailed ? "detailed-smile" : (tool == .liquify ? "liquify-smile" : "puppet-smile")
        attachment.lifetime = .keepAlways
        add(attachment)
    }


    func testCorrectionFollowsPathAndVerticalReflection() throws {
        let m = drawing()
        try liquify(m)
        XCTAssertTrue(m.recordGuide(points: [CGPoint(x: 24, y: 32), CGPoint(x: 32, y: 20), CGPoint(x: 40, y: 32)],
                                    times: [0, 1, 2]))
        XCTAssertTrue(m.settleInbetweens())
        let recipe = try XCTUnwrap(m.layers[1].cels[1].interpolation)
        let spans = m.inbetweenSpans(of: recipe).spans
        func centre(_ r: InterpolationRecipe) throws -> CGPoint {
            let ink = try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: r, at: 0.5,
                content: m.interpolationContentProvider, spans: spans))
            return try XCTUnwrap(ink.ink.first?.element.stroke?.samples[12].point)
        }
        var plain = recipe
        plain.correction = DrawingCorrection()
        let guided = try centre(plain)
        XCTAssertLessThan(guided.y, 25, "the Path carried the drawing")
        XCTAssertEqual(try centre(recipe).y, guided.y + 12, accuracy: 0.5)
        let reflected = recipe.correction.mapped(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 64))
        var changed = recipe
        changed.correction = reflected
        XCTAssertEqual(try centre(changed).y, guided.y - 12, accuracy: 0.5, "the correction is a vector")
        changed.correction = recipe.correction.mapped(by: CGAffineTransform(scaleX: 2, y: 2))
        XCTAssertEqual(try centre(changed).y, guided.y + 24, accuracy: 1)
    }

    func testOverlappingDuplicateIDsAbstainAndStillRoundTrip() throws {
        struct Bend: PointWarp {
            var changedBounds: CGRect { CGRect(x: 0, y: 0, width: 64, height: 64) }
            var isIdentity: Bool { false }
            func map(_ p: CGPoint) -> CGPoint { p + CGPoint(x: 0, y: 2) }
        }
        let source = VectorElement.stroke(line(12))
        let span = InbetweenSpan(keyA: [source, source], keyC: [source, source])
        let frame = DrawingCorrection.Frame(.init(ink: span.ink(at: 0.5), localEdits: []), segment: 0, span: span)
        var recipe = InterpolationRecipe()
        if let correction = frame.correcting(recipe.correction, through: Bend()) {
            recipe.correction = correction
        }
        XCTAssertTrue(recipe.correction.lines.isEmpty, "never guess between matching identities in one source")
        let encoded = try JSONEncoder().encode(recipe)
        XCTAssertNoThrow(try JSONDecoder().decode(InterpolationRecipe.self, from: encoded))
    }

    func testUnreadableCorrectionCannotPassAsAnUnchangedDrawing() throws {
        let m = drawing()
        try liquify(m)
        let recipe = try XCTUnwrap(m.layers[1].cels[1].interpolation)
        let line = try XCTUnwrap(recipe.correction.lines.first)
        var damaged = recipe
        damaged.correction.lines = [line, line]
        let duplicate = try JSONEncoder().encode(damaged)
        XCTAssertThrowsError(try JSONDecoder().decode(InterpolationRecipe.self, from: duplicate))
        damaged.correction.lines = [line]
        damaged.correction.lines[0].knots = []
        let empty = try JSONEncoder().encode(damaged)
        XCTAssertThrowsError(try JSONDecoder().decode(InterpolationRecipe.self, from: empty))
        var wire = try ProjectRecipeMetadata.object(from: JSONEncoder().encode(line))
        wire["knots"] = Data([1, 2, 3]).base64EncodedString()
        let truncated = try JSONSerialization.data(withJSONObject: wire)
        XCTAssertThrowsError(try JSONDecoder().decode(DrawingCorrection.Line.self, from: truncated))
    }

    func testFolderAdoptionUpgradesExistingDrawingsBeforeOpening() throws {
        let live = save(drawing())
        let external = root.appendingPathComponent("External")
        let other = external.appendingPathComponent("Projects/Outside.paintproj")
        let fm = FileManager.default
        try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: live, to: other)
        let sidecar = try XCTUnwrap(ProjectRecipeMetadata.reader(in: other).urls.first)
        var old = try ProjectRecipeMetadata.object(at: sidecar)
        old["geometryVersion"] = 1
        old.removeValue(forKey: "correction")
        try JSONSerialization.data(withJSONObject: old).write(to: sidecar, options: .atomic)
        let suite = "adoption-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previous = ProjectBackupManager.settings
        ProjectLocation.settings = AppSettings(defaults: defaults)
        ProjectBackupManager.settings = ProjectLocation.settings
        ProjectLocation.appFolderOverride = root
        ProjectLocation.resetForTesting()
        ProjectBackupManager.rootDirectoryOverride = nil
        defer {
            ProjectBackupManager.rootDirectoryOverride = root
            ProjectLocation.resetForTesting()
            ProjectLocation.appFolderOverride = nil
            ProjectLocation.settings = .standard
            ProjectBackupManager.settings = previous
            defaults.removePersistentDomain(forName: suite)
        }
        try ProjectBackupManager.upgradeDrawingCorrections()
        // A previous launch failed partway through. The destination already has a marker.
        let oldData = try JSONSerialization.data(withJSONObject: old)
        try oldData.write(to: XCTUnwrap(ProjectRecipeMetadata.reader(in: live).urls.first), options: .atomic)
        try Data().write(to: external.appendingPathComponent(".drawing-corrections-v2"))
        try ProjectLocation.adopt(external)
        let moved = other.deletingLastPathComponent().appendingPathComponent(live.lastPathComponent)
        XCTAssertTrue(ProjectBackupManager.validateProject(at: moved), "check the source before copying")
        XCTAssertTrue(ProjectBackupManager.validateProject(at: other), "upgrade before returning control to the gallery")
        try ProjectBackupManager.upgradeDrawingCorrections()
        XCTAssertNotNil(ProjectStore.load(from: other))
        let returning = root.appendingPathComponent("Projects/Old.paintproj")
        try fm.copyItem(at: other, to: returning)
        let oldFile = try XCTUnwrap(ProjectRecipeMetadata.reader(in: returning).urls.first)
        try JSONSerialization.data(withJSONObject: old).write(to: oldFile, options: .atomic)
        try oldData.write(to: sidecar, options: .atomic)
        ProjectLocation.revertToAppFolder()
        XCTAssertNotNil(ProjectStore.load(from: returning))
        XCTAssertTrue(ProjectBackupManager.validateProject(at: returning.deletingLastPathComponent()
            .appendingPathComponent(other.lastPathComponent)), "check the chosen source when returning too")
    }

    func testFailedFolderReadDoesNotFinishUpgrade() throws {
        let suite = "interrupted-upgrade-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let old = ProjectBackupManager.settings
        ProjectBackupManager.settings = AppSettings(defaults: defaults)
        defer {
            ProjectBackupManager.settings = old
            defaults.removePersistentDomain(forName: suite)
        }
        let folder = root.appendingPathComponent("Projects")
        try Data().write(to: folder)
        XCTAssertThrowsError(try ProjectBackupManager.upgradeDrawingCorrections())
        try FileManager.default.removeItem(at: folder)
        let live = save(drawing())
        try ProjectBackupManager.upgradeDrawingCorrections()
        XCTAssertTrue(ProjectBackupManager.validateProject(at: live))
        let backups = ProjectBackupManager.allProjectPackages(in: ProjectBackupManager.backupsRootDirectory)
        XCTAssertEqual(backups.filter { $0.lastPathComponent.hasPrefix("preupdate-") }.count, 1,
                       "a failed scan cannot have completed the pre-update backup")
    }

    func testDeletingACorrectedArcDoesNotBendItsUnrelatedTwin() throws {
        struct Bend: PointWarp {
            var changedBounds: CGRect { CGRect(x: 0, y: 0, width: 32, height: 64) }
            var isIdentity: Bool { false }
            func map(_ p: CGPoint) -> CGPoint { p.x < 32 ? p + CGPoint(x: 0, y: 6) : p }
        }
        func arc(_ x: CGFloat) -> VectorElement {
            var stroke = line(x)
            stroke.samples = stroke.samples.replacingPositions({ p in
                let u = (p.x - x - 12) / 12
                return CGPoint(x: p.x, y: p.y - 7 * u * u)
            }, angleRotation: 0)
            return .stroke(stroke)
        }
        let a = arc(4), b = arc(36)
        let span = InbetweenSpan(keyA: [a, b], keyC: [a, b])
        let frame = DrawingCorrection.Frame(.init(ink: span.ink(at: 0), localEdits: []), segment: 0, span: span)
        let correction = try XCTUnwrap(frame.correcting(DrawingCorrection(), through: Bend()))
        XCTAssertNotEqual(frame.applying(correction).ink[0].element, a)
        let after = InbetweenSpan(keyA: [b], keyC: [a, b])
        let remaining = DrawingCorrection.Frame(.init(ink: after.ink(at: 0), localEdits: []), segment: 0, span: after)
        XCTAssertEqual(remaining.applying(correction).ink[0].element, b, "B always existed. It was never the corrected line.")
    }

    /// A stroke left by an eraser split or a lasso cut is a piece drawn from its parent's walk
    /// (`DabLattice`). Bent with Liquify or Puppet on the in-between, it keeps the bend at Timing 0 and
    /// 1 as an uncut stroke does; bent at an end, it keeps it through the middle.
    func testABendOnACutStrokeHoldsAcrossTheWholeTiming() throws {
        struct Lower: PointWarp {
            var changedBounds: CGRect { CGRect(x: -100, y: -100, width: 400, height: 400) }
            var isIdentity: Bool { false }
            func map(_ p: CGPoint) -> CGPoint { p + CGPoint(x: 0, y: 6) }
        }
        func piece(_ dx: CGFloat) -> VectorElement {
            let parent = (0...48).map { VectorSample(x: 20 + dx + CGFloat($0) * 2, y: 32, pressure: 1) }
            var stroke = line(0)
            stroke.samples = StrokeSamples(Array(parent[12...36]), channels: .pressureOnly)
            stroke.lattice = DabLattice(samples: StrokeSamples(parent, channels: .pressureOnly),
                                        parameters: (12...36).map { CGFloat($0) })
            return .stroke(stroke)
        }
        let a = [piece(0)], c = [piece(40)]
        let span = InbetweenSpan(keyA: a, keyC: c)
        let size = CGSize(width: 160, height: 64)
        func frame(_ t: CGFloat, bending: Bool) -> DrawingCorrection.Frame {
            .init(.init(ink: span.ink(at: t), localEdits: []), segment: 0, span: span, bendingAt: bending ? t : nil)
        }
        for (made, read) in [(0.5, 0.0), (0.5, 1.0), (0.0, 0.3), (1.0, 0.7), (0.5, 0.5)] as [(CGFloat, CGFloat)] {
            let correction = try XCTUnwrap(frame(made, bending: true).correcting(DrawingCorrection(), through: Lower()))
            let drawn = frame(read, bending: false).applying(correction)
            let image = try XCTUnwrap(InterpolationEvaluator.composite(drawn, size: size))
            let bytes = try XCTUnwrap(image.cgImage.flatMap(CanvasFixture.rgbaBytes))
            func alpha(_ y: Int) -> Int {
                let x = Int((68 + 40 * read).rounded())
                return (-1...1).map { Int(bytes[((y) * Int(size.width) + x + $0) * 4 + 3]) }.max()!
            }
            XCTAssertGreaterThan(alpha(38), 200, "bent at \(made), the piece is lowered at \(read)")
            XCTAssertLessThan(alpha(31), 40, "bent at \(made), nothing is left where the piece was at \(read)")
        }
    }

    func testReproENG4ACopyMadeAfterTheBendStaysStraightWhenTheOriginalGoes() throws {
        struct Bend: PointWarp {
            var changedBounds: CGRect { CGRect(x: 0, y: 0, width: 32, height: 64) }
            var isIdentity: Bool { false }
            func map(_ p: CGPoint) -> CGPoint { p.x < 32 ? p + CGPoint(x: 0, y: 6) : p }
        }
        func arc(_ x: CGFloat) -> VectorElement {
            var stroke = line(x)
            stroke.samples = stroke.samples.replacingPositions({ p in
                let u = (p.x - x - 12) / 12
                return CGPoint(x: p.x, y: p.y - 7 * u * u)
            }, angleRotation: 0)
            return .stroke(stroke)
        }
        let a = arc(4), b = arc(36)
        let span = InbetweenSpan(keyA: [a], keyC: [a])
        let frame = DrawingCorrection.Frame(.init(ink: span.ink(at: 0), localEdits: []), segment: 0, span: span)
        let correction = try XCTUnwrap(frame.correcting(DrawingCorrection(), through: Bend()))
        let both = InbetweenSpan(keyA: [a, b], keyC: [a])
        let copied = DrawingCorrection.Frame(.init(ink: both.ink(at: 0), localEdits: []), segment: 0, span: both)
        XCTAssertEqual(copied.applying(correction).ink[1].element, b, "while both exist the copy is left alone")
        let after = InbetweenSpan(keyA: [b], keyC: [a])
        let remaining = DrawingCorrection.Frame(.init(ink: after.ink(at: 0), localEdits: []), segment: 0, span: after)
        XCTAssertEqual(remaining.applying(correction).ink[0].element, b, "ENG-4: the copy takes the deleted line's bend")
    }

    func testInvisibleUnmatchedLineAtTheSamePointDoesNotInheritABend() throws {
        struct Bend: PointWarp {
            var changedBounds: CGRect { CGRect(x: 0, y: 0, width: 32, height: 64) }
            var isIdentity: Bool { false }
            func map(_ p: CGPoint) -> CGPoint { p.x < 32 ? p + CGPoint(x: 0, y: 6) : p }
        }
        var red = line(4)
        red.color = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        let span = InbetweenSpan(keyA: [.stroke(line(4))], keyC: [.stroke(line(36)), .stroke(red)])
        func frame(_ t: CGFloat) -> DrawingCorrection.Frame {
            .init(.init(ink: span.ink(at: t), localEdits: []), segment: 0, span: span, bendingAt: t)
        }
        let first = frame(0)
        XCTAssertEqual(first.original.displayList.count, 1)
        let correction = try XCTUnwrap(first.correcting(DrawingCorrection(), through: Bend()))
        XCTAssertEqual(first.applying(correction).ink[0].element.stroke?.samples[12].point.y, 38)
        let last = frame(1).applying(correction).displayList
        XCTAssertEqual(last[1].stroke?.samples, red.samples, "red was invisible when the artist bent black")
        XCTAssertEqual(last[0].stroke?.samples[12].point.y, 38, "black follows its matched partner")
    }

    func testOneRedrawnCurveAmongThousandsAndItsLastPossibleTwin() throws {
        struct Nudge: PointWarp {
            var changedBounds: CGRect { CGRect(x: 0, y: 0, width: 32, height: 64) }
            var isIdentity: Bool { false }
            func map(_ p: CGPoint) -> CGPoint { p.x < 32 ? p + CGPoint(x: 0, y: 6) : p }
        }
        func arc(_ x: CGFloat, _ height: CGFloat) -> VectorElement {
            var stroke = line(x)
            stroke.samples = stroke.samples.replacingPositions({ p in
                let u = (p.x - x - 12) / 12
                return CGPoint(x: p.x, y: p.y - height * u * u)
            }, angleRotation: 0)
            return .stroke(stroke)
        }
        func frame(_ elements: [VectorElement]) -> DrawingCorrection.Frame {
            let span = InbetweenSpan(keyA: elements, keyC: [])
            return .init(.init(ink: span.ink(at: 0), localEdits: []), segment: 0, span: span)
        }
        let pattern = (1..<7000).map { arc(CGFloat($0 * 32), -18) }
        let before = frame([arc(4, 7)] + pattern)
        let correction = try XCTUnwrap(before.correcting(DrawingCorrection(), through: Nudge()))
        let replacement = arc(44, 7.5)
        let after = frame(pattern + [replacement])
        let moved = after.applying(correction)
        XCTAssertEqual(moved.ink.last?.element.stroke?.samples[12].point.y, 38)
        XCTAssertTrue(zip(moved.ink, pattern).allSatisfy { $0.element == $1 }, "surrounding ink changed")
        let bytes = try JSONEncoder().encode(correction).count
        print("Redrawn curve among 7000: \(bytes) correction bytes")
        XCTAssertLessThan(bytes, 512)

        // A late second candidate must rule out the earlier one, even if a prior frame matched.
        let ambiguous = frame([replacement] + pattern + [arc(88, 7)])
        XCTAssertEqual(ambiguous.applying(correction).ink.first?.element, replacement)
    }

    func testOneChangedLineAmidSevenThousandStaysSmallAcrossRepeatedLifts() throws {
        struct Nudge: PointWarp {
            var changedBounds: CGRect { CGRect(x: 0, y: 0, width: 32, height: 64) }
            var isIdentity: Bool { false }
            func map(_ p: CGPoint) -> CGPoint { p.x < 32 ? p + CGPoint(x: 0, y: 1) : p }
        }
        let source = (0..<7000).map { VectorElement.stroke(line(CGFloat($0 * 32))) }
        let span = InbetweenSpan(keyA: source, keyC: [])
        let frame = DrawingCorrection.Frame(.init(ink: span.ink(at: 0), localEdits: []), segment: 0, span: span)
        var correction = DrawingCorrection()
        for _ in 0..<3 { correction = try XCTUnwrap(frame.correcting(correction, through: Nudge())) }
        XCTAssertEqual(correction.lines.count, 1)
        XCTAssertEqual(correction.lines.first?.knots.count, 1)
        let bytes = try JSONEncoder().encode(correction).count
        XCTAssertLessThan(bytes, 512)
        let drawingBytes = try JSONEncoder().encode(line(0)).count * source.count
        print("One of 7000 strokes: \(bytes) correction bytes, ~\(drawingBytes) drawing bytes")
        let shown = frame.applying(correction)
        XCTAssertEqual(shown.ink[0].element.stroke?.samples[12].point.y, 35)
        XCTAssertEqual(shown.ink.last?.element, source.last)
    }

    func testReprojectCanStillReplaceGenerateOnAnAlreadyDrawnCel() throws {
        let m = drawing()
        m.layers[1].cels[1].vector?.addStroke(line(12))
        XCTAssertNil(m.interpolateAtPlayhead(mode: .reproject))
        XCTAssertEqual(m.layers[1].cels[1].interpolation?.mode, .reproject)
    }

    func testReprojectAgainKeepsSubjectAndLocalCorrections() throws {
        let m = drawing()
        let id = m.layers[1].cels[1].id, layer = m.layers[1].id
        m.removeInterpolation(layerIndex: 1, celIndex: 1)
        m.layers[1].cels[1].vector?.addStroke(line(12))
        XCTAssertNil(m.interpolateAtPlayhead(mode: .reproject))
        XCTAssertTrue(m.settleInbetweens())
        XCTAssertTrue(m.recordLocalEdit(canvasSpaceStroke: line(20), forCel: id, inLayer: layer))
        try liquify(m)
        func picture() throws -> [VectorElement] {
            let cel = m.layers[1].cels[1]
            let recipe = try XCTUnwrap(cel.interpolation)
            return try XCTUnwrap(InterpolationEvaluator.evaluate(recipe: recipe, at: recipe.t,
                content: m.interpolationContentProvider, subject: cel.vector?.elements ?? [])).displayList
        }
        let before = try picture()
        XCTAssertEqual(before.count, 2)
        for line in before { XCTAssertGreaterThan(line.stroke?.samples.positions.map(\.y).max() ?? 0, 39) }
        XCTAssertNil(m.interpolateAtPlayhead(mode: .reproject))
        XCTAssertTrue(m.settleInbetweens())
        XCTAssertTrue(try picture() == before, "Reproject lost the correction or the local stroke")
    }

    func testBadTrashDoesNotBlockUpgradeOrRepeatUpdateSnapshot() throws {
        let live = save(drawing())
        let suite = "damaged-trash-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let old = ProjectBackupManager.settings
        ProjectBackupManager.settings = AppSettings(defaults: defaults)
        defer {
            ProjectBackupManager.settings = old
            defaults.removePersistentDomain(forName: suite)
        }
        let fm = FileManager.default
        for name in ["Missing", "Malformed"] {
            let folder = ProjectBackupManager.trashDirectory.appendingPathComponent(name + ".paintproj")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if name == "Malformed" { try Data("broken".utf8).write(to: folder.appendingPathComponent("manifest.json")) }
        }
        let missing = ProjectBackupManager.trashDirectory.appendingPathComponent("MissingRecipe.paintproj")
        try fm.copyItem(at: live, to: missing)
        let recipe = try XCTUnwrap(ProjectRecipeMetadata.reader(in: missing).urls.first)
        try fm.removeItem(at: recipe)
        for _ in 0..<2 { XCTAssertNoThrow(try ProjectBackupManager.upgradeDrawingCorrections()) }
        XCTAssertFalse(ProjectBackupManager.validateProject(at: missing))
        let backups = ProjectBackupManager.allProjectPackages(in: ProjectBackupManager.backupsRootDirectory)
        XCTAssertEqual(backups.filter { $0.lastPathComponent.hasPrefix("preupdate-") }.count, 1)
        XCTAssertTrue(ProjectBackupManager.validateProject(at: live))
    }

    func testLiquify() throws {
        let m = drawing()
        try liquify(m)
        try verify(m, .liquify)
    }

    private func liquify(_ m: CanvasManager) throws {
        let profile = ToolProfile(preset: TestBrushes.hardRound, size: 20, opacity: 1)
        var session = try XCTUnwrap(m.beginLiquify(layerID: m.layers[1].id, profile: profile, size: 20, seed: 7))
        session.samples = StrokeSamples([VectorSample(x: 32, y: 32), VectorSample(x: 32, y: 44)], channels: .pressureOnly)
        session.window = CGRect(x: 0, y: 0, width: 64, height: 64)
        m.holdLiquify(&session)
        m.commitLiquify(session)
        waitFor { !m.liquifyLiftPending }
    }

    func testRedoCannotReinstateAnUndonePinAfterDone() throws {
        let m = drawing()
        XCTAssertTrue(m.beginDrawingPuppet())
        XCTAssertTrue(m.puppetGestureBegan())
        let pin = try XCTUnwrap(m.dropPuppetPin(at: CGPoint(x: 32, y: 32)))
        m.dragPuppetPin(pin, to: CGPoint(x: 32, y: 44))
        m.puppetGestureEnded()
        m.undo()
        XCTAssertTrue(m.canRedo)
        m.commitPuppet()
        XCTAssertFalse(m.canRedo)
        m.redo()
        XCTAssertEqual(m.puppet?.pins.count, 0)
        waitFor { m.puppet == nil }
        XCTAssertTrue(m.history.undoStack.isEmpty)
    }

    func testPuppet() throws {
        let m = drawing()
        XCTAssertTrue(m.beginDrawingPuppet())
        guard m.puppetGestureBegan() else { return XCTFail("Puppet should accept a live drawing in-between") }
        let pin = try XCTUnwrap(m.dropPuppetPin(at: CGPoint(x: 32, y: 32)))
        m.dragPuppetPin(pin, to: CGPoint(x: 32, y: 44))
        m.puppetGestureEnded()
        m.commitPuppet()
        XCTAssertFalse(m.canUndo, "Undo must not remove just one pin after Done")
        m.undo() // a keyboard or two-finger Undo racing Done must not undo the last pin.
        XCTAssertTrue(m.puppet?.committing == true)
        waitFor { m.puppet == nil }
        try verify(m, .puppetWarp)
    }

    private func waitFor(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), "the worker didn't land")
    }
}
