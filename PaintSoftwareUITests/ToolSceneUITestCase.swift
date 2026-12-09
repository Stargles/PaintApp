import XCTest

/// **The Test1-shaped scene, read off the screen, and the stopwatch that times an action to its correct picture** —
/// shared by the timed tool sweep (`ToolLatencyUITests`) and the owner's first five minutes
/// (`FirstFiveMinutesUITests`), so both judge a picture and a time the same way.
///
/// The scene is `ToolSceneSeed` (`-uiTestSeedToolScene`; `Scene` mirrors its layout): 5000², one folder of the
/// active layer, an HSV-graded layer over it and two heavy layers with the owner's per-frame stroke counts (6,900
/// in all), five frames. Each action is made the artist's way and the screen is then read at the probes the scene
/// draws; the action is **shown** at the first screenshot where every probe reads as the action leaves it, and
/// **settled** once the canvas is at rest on the frame's bake. `act` is how long the gesture itself took to return
/// (XCUITest waits for the app's main thread, so a main-thread stall inside the gesture shows there). A reading
/// with the post red or the bare band not red is **wrong** (the active layer drawn over the layers above it, or
/// missing) unless the step says otherwise; one that is neither the picture before nor the one expected is
/// **odd** (a half-made picture). Each action prints one line with the app's own counters before and after, and
/// the run's table is attached to the xcresult as `<tag>.csv` — what `tools/ship-gate.sh` reads.
class ToolSceneUITestCase: PaintUITestCase {

    /// `ToolSceneSeed.ToolScene`, which this target does not compile.
    enum Scene {
        static let canvasSize = CGSize(width: 5000, height: 5000)
        static let frames = 5
        /// 0-based, as the seed and the bake bar count.
        static let currentFrame = 2
        static let activeLayer = 0
        static let gradedLayer = 1
        static let upperLayer = 3
        static func flagX(_ frame: Int) -> Double { 0.07 + 0.05 * Double(frame) }
        static let flagY = 0.40
    }

    enum Ink: String { case red, graded, grey, blue, green, dark, white, other }

    func ink(_ pixel: ScreenshotPixels.RGBA?) -> Ink {
        guard let p = pixel else { return .other }
        let (r, g, b) = (Int(p.r), Int(p.g), Int(p.b))
        if r > 235 && g > 235 && b > 235 { return .white }
        if r > 150 && g < 90 && b < 90 { return .red }
        if b > 150 && r < 90 && g < 90 { return .blue }
        if g > 120 && r < 90 && b < 90 { return .green }
        if r < 70 && g < 70 && b < 70 { return .dark }
        if abs(r - g) < 25 && abs(g - b) < 25 && r > 70 && r < 200 { return .grey }
        if r < 120 && (g > 120 || b > 120) { return .graded }
        return .other
    }

    /// A point of the paper the scene draws something known at. `thin`: a pen line of the default nib,
    /// read as dark if any of seven screen rows around the point is.
    struct Probe { let name: String; let x: Double; let y: Double; var thin = false }

    static let probes: [Probe] = [
        Probe(name: "grade", x: 0.19, y: 0.5), Probe(name: "post", x: 0.38, y: 0.5),
        Probe(name: "mark", x: 0.5, y: 0.5), Probe(name: "bare", x: 0.45, y: 0.5),
        Probe(name: "erase", x: 0.70, y: 0.5),
        Probe(name: "pen", x: 0.71, y: 0.37, thin: true), Probe(name: "pen2", x: 0.65, y: 0.56, thin: true),
        Probe(name: "fill", x: 0.80, y: 0.60),
        Probe(name: "blockOld", x: 0.61, y: 0.42), Probe(name: "blockNew", x: 0.69, y: 0.42),
        Probe(name: "liquify", x: 0.30, y: 0.575),
    ] + (0..<Scene.frames).map { Probe(name: "flag\($0)", x: Scene.flagX($0), y: Scene.flagY) }

    /// The probes above Select's panel and the Move bar, which stand over the band while they are up
    /// (the first frame's flag is under the left rail Select's sliders stand on).
    static let aboveTheBand = Set(["pen", "blockOld", "blockNew"] + (1..<Scene.frames).map { "flag\($0)" })

    /// The probes clear of the layer rail, for an action made with it open.
    static let leftProbes = Set(probes.filter { $0.x <= 0.5 }.map(\.name))

    typealias Reading = [String: Ink]

    func code(_ reading: Reading, _ names: Set<String>? = nil) -> String {
        Self.probes.filter { names?.contains($0.name) ?? true }.compactMap { probe in
            reading[probe.name].map { "\(probe.name)=\($0.rawValue.prefix(2))" }
        }.joined(separator: ",")
    }

    /// The scene at rest on `frame`: what every probe reads with no tool's mark on it.
    func rest(frame: Int = Scene.currentFrame) -> Reading {
        var reading: Reading = ["grade": .graded, "post": .blue, "mark": .green, "bare": .red, "erase": .red,
                                "pen": .white, "pen2": .white, "fill": .white, "blockOld": .red,
                                "blockNew": .white, "liquify": .white]
        for f in 0..<Scene.frames { reading["flag\(f)"] = f == frame ? .red : .white }
        if frame != Scene.currentFrame {
            // The ring, the block and the grab's stroke are the current frame's alone.
            reading["blockOld"] = .white
        }
        return reading
    }

    func with(_ base: Reading, _ changes: [String: Ink]) -> Reading { base.merging(changes) { $1 } }

    /// The canvas view's transform as `xform:` publishes it — the display scale, the rotation in radians and the
    /// offset in points about the host's centre — or identity where the field is missing.
    typealias View = (scale: Double, rotation: Double, dx: Double, dy: Double)

    func viewTransform(_ app: XCUIApplication) -> View {
        let parts = readField(app, "xform:").split(separator: ",").compactMap { Double($0) }
        return parts.count == 4 && parts[0] > 0 ? (parts[0], parts[1], parts[2], parts[3]) : (1, 0, 0, 0)
    }

    /// One screenshot, read at every probe that is on the visible canvas. `host` is the canvas host's frame,
    /// taken once: the host may be gone (the gallery) while a step waits for it.
    func readScene(host: CGRect, paper: CGRect, view: View, band: ClosedRange<Double>) -> (Reading, Double) {
        let pixels = ScreenshotPixels(XCUIScreen.main.screenshot().image)
        let (c, s) = (cos(view.rotation), sin(view.rotation))
        func screen(_ x: Double, _ y: Double) -> CGPoint? {
            let p = onHost(paper, x, y)
            let ux = (Double(p.dx) - 0.5) * Double(host.width), uy = (Double(p.dy) - 0.5) * Double(host.height)
            let sx = Double(host.midX) + view.scale * (ux * c - uy * s) + view.dx
            let sy = Double(host.midY) + view.scale * (ux * s + uy * c) + view.dy
            let fx = (sx - Double(host.minX)) / Double(host.width), fy = (sy - Double(host.minY)) / Double(host.height)
            guard fx > 0.06, fx < 0.90, band.contains(fy) else { return nil }
            return CGPoint(x: sx, y: sy)
        }
        var reading: Reading = [:]
        for probe in Self.probes {
            guard let point = screen(probe.x, probe.y) else { continue }
            if probe.thin {
                // The default nib at fit is about a point wide and reads anti-aliased grey.
                let inks = (-3...3).map { ink(pixels?.pixel(at: CGPoint(x: point.x, y: point.y + CGFloat($0)))) }
                reading[probe.name] = inks.contains(where: { $0 == .dark || $0 == .grey }) ? .dark : inks[3]
            } else {
                reading[probe.name] = ink(pixels?.pixel(at: point))
            }
        }
        // The blank edge: two rows of bare paper above and below the probes, white wherever on screen.
        var blank = 0, seen = 0
        for y in [0.37, 0.63] {
            for column in 0...18 {
                guard let point = screen(0.05 + 0.05 * Double(column), y) else { continue }
                seen += 1
                if ink(pixels?.pixel(at: point)) != .white { blank += 1 }
            }
        }
        return (reading, seen == 0 ? 0 : Double(blank) / Double(seen))
    }

    /// Whether the bake bar (`TimelineBakeBar.encode`: `a|b-c`) still marks `frame` unbaked.
    func barCovers(_ value: String, _ frame: Int) -> Bool {
        value.split(separator: "|").contains { span in
            let ends = span.split(separator: "-").compactMap { Int($0.filter(\.isNumber)) }
            guard let first = ends.first else { return false }
            return (first ... (ends.last ?? first)).contains(frame)
        }
    }

    func frameSettled(_ app: XCUIApplication, _ frame: Int) -> Bool {
        sandwichState(app) == "rest" && !barCovers(bakeBarValue(app), frame)
    }

    /// 0-based, from the timeline's frame label.
    func currentFrameIndex(_ app: XCUIApplication) -> Int { (readFrameLabel(app)?.current ?? Scene.currentFrame + 1) - 1 }

    func waitForFrameSettled(_ app: XCUIApplication, _ timeout: TimeInterval = 40) {
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.frameSettled(app, self.currentFrameIndex(app)) }, object: nil)], timeout: timeout)
    }

    /// The layer-order rule: the active layer over the layers above it (the post red), or missing (the bare band, or
    /// `flag` — this frame's — not red).
    func layerOrderWrong(_ looked: Reading, flag: String?) -> Bool {
        looked["post"] == .red || (looked["bare"].map { $0 != .red } ?? false)
            || (flag.flatMap { looked[$0] }.map { $0 != .red } ?? false)
    }

    /// A counter field, or `-` on a build that does not publish it or with no canvas on screen (the gallery).
    func counterField(_ app: XCUIApplication, _ prefix: String) -> String {
        guard app.otherElements["canvas.host"].exists else { return "-" }
        let value = readField(app, prefix)
        return value.hasPrefix("?(") ? "-" : value
    }

    /// The launch arguments that put the Test1-shaped scene in a new document. The iPad 9's texture budget is
    /// imposed on a simulator only: on a device the app reads its own, as the artist's does.
    func toolSceneArguments() -> [String] {
        var arguments = ["-resetGallery", "-uiTestSeedToolScene", "-uiTestContentsCensus"]
        #if targetEnvironment(simulator)
        arguments += ["-uiTestTextureBudgetBytes", String(OwnersScene.iPad9BudgetBytes)]
        #endif
        return arguments
    }

    /// The owner's Test1 has the onion skin off (his Dec 7 recording); a new document has it on.
    func turnTheOnionSkinOff(_ app: XCUIApplication) {
        let onion = app.buttons["timeline.onionSkinToggle"]
        if onion.waitForExistence(timeout: 5), (onion.value as? String) == "on" { onion.tap() }
    }

    /// One timed action's outcome. `bound`: the seconds the right picture had to show within. `refused`: the app
    /// refused the action (its memory notice) — the step never reached its picture (`tools/ship-gate.sh` (d)).
    struct Step {
        let name: String; let act: Double; let shown: Double?; let settled: Double?
        let wrong: [String]; let odd: Int; let bound: TimeInterval
        var refused = false
    }

    /// Times actions on one editor screen: `time` makes an action and watches the screen until the right picture
    /// shows and the frame settles. Built once the scene is on screen at fit; `host`, `paper` and `band` hold while
    /// the window keeps its orientation.
    final class Stopwatch {
        unowned let test: ToolSceneUITestCase
        let app: XCUIApplication
        let tag: String
        let host: CGRect, paper: CGRect, band: ClosedRange<Double>
        /// The view at fit, which a step that follows the view reads its transform against.
        var fit: View
        var previous: Reading
        private(set) var steps: [Step] = []
        private var finished = false

        init(_ test: ToolSceneUITestCase, _ app: XCUIApplication, canvas: XCUIElement, tag: String, previous: Reading) {
            self.test = test
            self.app = app
            self.tag = tag
            host = canvas.frame
            paper = test.paperRect(in: canvas, canvasSize: Scene.canvasSize)
            band = Double(test.toolbarBottom(app, canvas)) + 0.01 ... Double(test.dockTop(app, canvas)) - 0.01
            fit = test.viewTransform(app)
            self.previous = previous
            // A run a failure stops still attaches the rows it timed, so the gate reads what the build reached.
            test.addTeardownBlock { [self] in
                guard !finished, !steps.isEmpty else { return }
                ToolSceneUITestCase.attachSweepTable(test, tag: tag, build: "unfinished", steps: steps)
            }
        }

        func read(_ view: View = (1, 0, 0, 0)) -> (Reading, Double) {
            test.readScene(host: host, paper: paper, view: view, band: band)
        }

        /// The view now, relative to the view at fit.
        func viewFromFit() -> View {
            let now = test.viewTransform(app)
            return (now.scale / fit.scale, now.rotation - fit.rotation, now.dx - fit.dx, now.dy - fit.dy)
        }

        func time(_ name: String, _ expect: Reading, only names: Set<String>? = nil, limit: TimeInterval = 30,
                  frameChanges: Bool = false, followsView: Bool = false, blankEdge: Bool = false,
                  waitsToSettle: Bool = true, wrongIf: ((Reading) -> Bool)? = nil, then: (() -> Void)? = nil,
                  _ act: () -> Void) {
            time(name, anyOf: { [expect] }, only: names, limit: limit, frameChanges: frameChanges,
                 followsView: followsView, blankEdge: blankEdge, waitsToSettle: waitsToSettle, wrongIf: wrongIf,
                 then: then, act)
        }

        /// Makes one action (`act` ends with the touch that makes it; the clock starts as it returns) and watches
        /// the screen until one of the pictures `anyOf` gives (asked once the action returns) shows and the frame
        /// settles, or `limit` seconds. `waitsToSettle: false` stops at the picture (playback never settles).
        /// `wrongIf` replaces the layer-order rule for a step that hides the active layer; `then` runs once the clock
        /// has started (a tap that only clears a settings bar off the probes).
        func time(_ name: String, anyOf expected: () -> [Reading], only names: Set<String>? = nil,
                  limit: TimeInterval = 30, frameChanges: Bool = false, followsView: Bool = false,
                  blankEdge: Bool = false, waitsToSettle: Bool = true, wrongIf: ((Reading) -> Bool)? = nil,
                  then: (() -> Void)? = nil, _ act: () -> Void) {
            let counters = ["rasterizes:", "walks:", "rebuilds:", "r1late:", "presented:", "fillsQueued:"]
            let countersBefore = counters.map { test.counterField(app, $0) }
            let frameBefore = test.currentFrameIndex(app)
            let started = Date()
            act()
            let tapped = Date()
            let actSeconds = tapped.timeIntervalSince(started)
            // A tap that only clears the screen for the probes, once the clock has started.
            then?()
            let pictures = expected()
            let viewNow = followsView ? viewFromFit() : (1, 0, 0, 0)
            let wanted = names ?? Set(pictures.flatMap(\.keys))
            var shown: Double?, settled: Double?
            var wrong: [String] = [], samples: [String] = []
            var odd = 0, lastAt = 0.0, maxGap = 0.0
            var reading = previous
            while Date().timeIntervalSince(tapped) < limit {
                let (now, blank) = read(viewNow)
                reading = now
                let seconds = Date().timeIntervalSince(tapped)
                maxGap = max(maxGap, seconds - lastAt)
                lastAt = seconds
                let state = test.sandwichState(app)
                let looked = now.filter { wanted.contains($0.key) }
                let right = !looked.isEmpty && (!blankEdge || blank == 0)
                    && pictures.contains { picture in looked.allSatisfy { picture[$0.key] == $0.value } }
                samples.append(String(format: "%.2f:%@:%@%@", seconds, state, right ? "ok" : test.code(now, wanted),
                                      blankEdge ? String(format: ":b%.2f", blank) : ""))
                // Wrong: the active layer over the layers above it (the post red), or missing (the bare band, or
                // this frame's flag, not red).
                let isWrong = wrongIf.map { $0(looked) }
                    ?? test.layerOrderWrong(looked, flag: frameChanges ? nil : "flag\(frameBefore)")
                if isWrong {
                    wrong.append(String(format: "%.2f s %@ %@", seconds, state, test.code(now, wanted)))
                    if wrong.count <= 2 {
                        test.attachScreenshot(XCUIScreen.main, String(format: "%@-wrong-%.2f", name, seconds))
                    }
                } else if !right, looked.contains(where: { previous[$0.key] != $0.value }) {
                    odd += 1
                }
                if shown == nil, right {
                    shown = seconds
                    if !waitsToSettle { break }
                }
                if shown != nil, test.frameSettled(app, test.currentFrameIndex(app)) {
                    settled = Date().timeIntervalSince(tapped)
                    break
                }
            }
            let after = counters.map { test.counterField(app, $0) }
            print(String(format: "%@ %@ act %.2f s shown %@ s settled %@ s wrong %d odd %d maxGap %.2f s; %@; r1last %@ r1lateBy %@ budget %@ refusedBy %@; samples %@",
                         tag, name, actSeconds, shown.map { String(format: "%.2f", $0) } ?? "never",
                         settled.map { String(format: "%.2f", $0) } ?? "never", wrong.count, odd, maxGap,
                         zip(counters, zip(countersBefore, after)).map { "\($0.0)\($0.1.0)->\($0.1.1)" }.joined(separator: " "),
                         test.counterField(app, "r1last:"), test.counterField(app, "r1lateBy:"),
                         test.counterField(app, "budget:"), test.counterField(app, "refusedBy:"),
                         samples.joined(separator: " ")))
            test.attachScreenshot(XCUIScreen.main, "\(name)-end")
            record(Step(name: name, act: actSeconds, shown: shown, settled: settled, wrong: wrong, odd: odd, bound: limit))
            previous = reading
        }

        /// A step with no picture to judge (closing to the gallery): its act alone, bounded.
        func record(_ step: Step) { steps.append(step) }

        /// The app refused the action (`canvasNotice` says there is not enough memory): `name`'s row, timed or not,
        /// is `refused`. False, and nothing recorded, when no such notice is on screen.
        func refusedForMemory(_ names: [String]) -> Bool {
            let notice = app.staticTexts["canvasNotice"]
            guard notice.exists, notice.label.hasPrefix("Not enough memory") else { return false }
            print("\(tag) refused for memory: \(names.joined(separator: " ")) — \(notice.label)")
            for name in names {
                if let index = steps.firstIndex(where: { $0.name == name }) {
                    steps[index].refused = true
                } else {
                    steps.append(Step(name: name, act: 0, shown: nil, settled: nil, wrong: [], odd: 0, bound: 0, refused: true))
                }
            }
            return true
        }

        /// Prints the table, attaches it (`attachSweepTable`) and asserts every step: no wrong picture, and the
        /// right one shown within its bound.
        func finish(build: String = ToolSceneUITestCase.stampedBuild) {
            finished = true
            ToolSceneUITestCase.attachSweepTable(test, tag: tag, build: build, steps: steps)
            for s in steps {
                if s.refused {
                    XCTFail("\(s.name): the app refused it (not enough memory)")
                    continue
                }
                XCTAssertEqual(s.wrong, [], "\(s.name): a wrong picture on screen (the active layer over the layers above it, or missing)")
                XCTAssertNotNil(s.shown, "\(s.name): the right picture did not show within \(Int(s.bound)) s")
            }
        }
    }

    /// A timed run's table, printed and attached to the xcresult as `<tag>.csv` — what `tools/ship-gate.sh` reads.
    /// One row a step: `step,act_s,shown_s,settled_s,total_s,bound_s,wrong,odd,result`, where `total` is the touch
    /// to the right picture (act + shown) and `result` is `ok`, `wrong`, `never` or `refused`; the first line names the build
    /// the run drove (`stampedBuild`), for the gate to match its sha.
    static func attachSweepTable(_ test: XCTestCase, tag: String, build: String = stampedBuild, steps: [Step]) {
        func seconds(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "never" }
        let rows = steps.map { s -> String in
            let result = s.refused ? "refused" : (!s.wrong.isEmpty ? "wrong" : (s.shown == nil ? "never" : "ok"))
            return [s.name, String(format: "%.2f", s.act), seconds(s.shown), seconds(s.settled),
                    seconds(s.shown.map { s.act + $0 }), String(format: "%.0f", s.bound), String(s.wrong.count),
                    String(s.odd), result].joined(separator: ",")
        }
        let table = (["# \(tag) build: \(build)", "step,act_s,shown_s,settled_s,total_s,bound_s,wrong,odd,result"] + rows)
            .joined(separator: "\n") + "\n"
        print("\(tag) table:\n\(table)")
        let attachment = XCTAttachment(string: table)
        attachment.name = "\(tag).csv"
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    /// The commit this test bundle was built from (`tools/stamp-build.sh` stamps it and the app in the same build:
    /// `BuildLabelUITests`), `+` when the tree was dirty — the first line of every attached table.
    static var stampedBuild: String {
        Bundle(for: ToolSceneUITestCase.self).object(forInfoDictionaryKey: "PaintBuildCommit") as? String ?? "unknown"
    }
}
