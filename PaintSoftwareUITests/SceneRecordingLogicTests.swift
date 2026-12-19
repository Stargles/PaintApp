import XCTest

/// **A recording holds the scene, and holds all of it** (TODO 21, owner Dec 3: *"please let this be the
/// last recorder fix. If i hear anything again on the recorder not containing critical information im
/// gonna crash out."*).
///
/// The recorder's scene is **derived from the model by reflection** (`SceneReflection`), so these tests
/// are the guard against its two ways of rotting: a stored property the reflection silently skips, and a
/// piece of state added to the document that nobody told the recorder about. Both fail here, by name.
///
/// The independent walk below (`Model.flatten`) shares no code with the reflection: it flattens a model
/// value to `path → leaf` pairs, the JSON side flattens a parsed recording the same way, and the two must
/// be equal — on a scene whose every property is set to a non-default value.
final class SceneRecordingLogicTests: XCTestCase {

    // MARK: - The independent walk

    /// Everything of the artist's own pixels and strokes: a class instance is a leaf named by its type.
    private enum Model {
        /// `Type.label` pairs the reflection reports as a count or marker; the model side reports the same
        /// so the comparison is exact (the table or tools they stand for are compared on their own).
        static let elided: [String: String] = ["Layer.cels": "count", "EditorStateManifest.tools": "elided",
                                               "VectorFloatPart.insideIDs": "count", "VectorFloatPart.liftedInside": "count",
                                               "VectorFloatPart.elementsBeforeLift": "count", "VectorFloatPart.poses": "count",
                                               "MoveBoxInk.clusters": "count", "Selection.path": "elided"]

        static func flatten(_ value: Any, _ path: String, _ out: inout [String: String], _ classes: inout Set<String>) {
            func text(_ n: Double) -> String { "n:" + String(describing: n) }
            switch value {
            case let v as Bool: out[path] = "b:\(v)"; return
            case let v as String: out[path] = "s:" + v; return
            case let v as UUID: out[path] = "s:" + v.uuidString; return
            case let v as Date: out[path] = text(v.timeIntervalSinceReferenceDate); return
            case let v as Data: out[path] = "d:\(v.count)"; return
            case let v as CGFloat: out[path] = text(Double(v)); return
            case let v as Double: out[path] = text(v); return
            case let v as Float: out[path] = text(Double(String(describing: v)) ?? .nan); return
            case let v as any BinaryInteger: out[path] = text(Double(v)); return
            case let v as any SIMD:
                for (index, lane) in SceneReflection.lanes(v).enumerated() {
                    flatten(lane, "\(path)[\(index)]", &out, &classes)
                }
                return
            default: break
            }
            let mirror = Mirror(reflecting: value)
            let type = String(describing: Swift.type(of: value))
            switch mirror.displayStyle {
            case .optional:
                if let child = mirror.children.first { flatten(child.value, path, &out, &classes) } else { out[path] = "nil" }
            case .struct:
                if mirror.children.isEmpty { out[path] = "empty" }
                for (index, child) in mirror.children.enumerated() {
                    let label = child.label ?? "_\(index)"
                    switch elided["\(type).\(label)"] {
                    case "count": out["\(path).\(label)"] = "count:\(Mirror(reflecting: child.value).children.count)"
                    case "elided": out["\(path).\(label)"] = "elided:\(type).\(label)"
                    default: flatten(child.value, "\(path).\(label)", &out, &classes)
                    }
                }
            case .class:
                classes.insert(type)
                out[path] = "class:\(type)"
            case .enum:
                guard let child = mirror.children.first else { out[path] = "s:\(value)"; return }
                flatten(child.value, "\(path).\(child.label ?? "_")", &out, &classes)
            case .tuple:
                // A labelled tuple (an enum case's named payload, `.attached(clip:offset:)`) by its labels, an
                // unlabelled one by position — the recorder's own rule (`SceneReflection`).
                for (index, child) in mirror.children.enumerated() {
                    let named = child.label.map { !$0.hasPrefix(".") } ?? false
                    flatten(child.value, named ? "\(path).\(child.label!)" : "\(path)[\(index)]", &out, &classes)
                }
            case .collection:
                if mirror.children.isEmpty { out[path] = "empty" }
                for (index, child) in mirror.children.enumerated() {
                    flatten(child.value, "\(path)[\(index)]", &out, &classes)
                }
            case .set:
                let members = mirror.children.map { child -> [String: String] in
                    var one: [String: String] = [:]
                    flatten(child.value, "", &one, &classes)
                    return one
                }.sorted { "\($0.sorted { $0.key < $1.key })" < "\($1.sorted { $0.key < $1.key })" }
                if members.isEmpty { out[path] = "empty" }
                for (index, member) in members.enumerated() {
                    for (suffix, leaf) in member { out["\(path)[\(index)]\(suffix)"] = leaf }
                }
            case .dictionary:
                if mirror.children.isEmpty { out[path] = "empty" }
                for child in mirror.children {
                    let pair = Array(Mirror(reflecting: child.value).children)
                    guard pair.count == 2 else { continue }
                    let key = (pair[0].value as? UUID)?.uuidString ?? (pair[0].value as? String) ?? "\(pair[0].value)"
                    flatten(pair[1].value, "\(path).\(key)", &out, &classes)
                }
            default:
                out[path] = "opaque:\(type)"
            }
        }

        /// The same flattening, of what a recording holds.
        static func flatten(json value: Any, _ path: String, _ out: inout [String: String]) {
            switch value {
            case let v as NSNumber:
                if CFGetTypeID(v) == CFBooleanGetTypeID() { out[path] = "b:\(v.boolValue)" }
                else { out[path] = "n:" + String(describing: v.doubleValue) }
            case let v as String: out[path] = "s:" + v
            case is NSNull: out[path] = "nil"
            case let v as [String: Any]:
                if let marker = v["$class"] as? String { out[path] = "class:\(marker)"; return }
                if let count = v["$data"] as? Int { out[path] = "d:\(count)"; return }
                if let count = v["$count"] as? Int { out[path] = "count:\(count)"; return }
                if let name = v["$elided"] as? String { out[path] = "elided:\(name)"; return }
                if v.isEmpty { out[path] = "empty" }
                for (key, child) in v { flatten(json: child, "\(path).\(key)", &out) }
            case let v as [Any]:
                if v.isEmpty { out[path] = "empty" }
                for (index, child) in v.enumerated() { flatten(json: child, "\(path)[\(index)]", &out) }
            default:
                out[path] = "unknown:\(value)"
            }
        }
    }

    // MARK: - Fixtures

    private func parse(_ event: SceneCapture.Event) throws -> [String: Any] {
        let line = ActionRecorder.line(event.name, event.fields, at: 0)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], line)
    }

    /// A scene whose every layer, folder, cel, effect and mask property is set to something other than its
    /// default, so a reflection that dropped any of them cannot match the model walk.
    private func richScene() -> CanvasManager {
        let manager = CanvasManager()
        manager.canvasSize = CGSize(width: 640, height: 480)
        _ = manager.addVectorLayer()
        _ = manager.addVectorLayer()
        _ = manager.addValueLayer()
        let box = CGRect(x: 0, y: 0, width: 64, height: 48)
        let curve = AnimationCurve(keys: [.init(frame: 0, value: 40), .init(frame: 12, value: 3)])
        let folderID = manager.addFolder(name: "Group") ?? UUID()
        let blur = Effect.blur(Effect.Blur(radius: 7, angleDegrees: 33, isDirectional: true))
        var mask = AlphaMask(sources: [.layer(manager.layers[1].id), .ink(UUID())],
                             colours: [ColourKey(from: .init(red: 1, green: 0.5, blue: 0.25, alpha: 1), tolerance: 0.2, softness: 0.5)])
        mask.isEnabled = false
        mask.invert = true
        mask.setTuning(threshold: 0.4, antialiasHalfWidth: 0.07)

        manager.layers[0].name = "Ink"
        manager.layers[0].hasCustomName = true
        manager.layers[0].opacity = 0.37
        manager.layers[0].isVisible = false
        manager.layers[0].fillReferenceOverride = true
        manager.layers[0].blendMode = .multiply
        manager.layers[0].alphaMask = mask
        manager.layers[0].effect = blur
        manager.layers[0].effectTracks = ["blur.radius": curve]
        manager.layers[0].channelTracks = ["opacity": curve]
        manager.layers[0].channelBaselines = ["opacity": 0.9]
        manager.layers[0].keyframeMarks = [4, 9]
        manager.layers[0].pendingBaselines = ["blur.radius": 2.5]
        manager.layers[0].rotateSpeed = 3
        manager.layers[0].parallaxShare = 0.5
        // The 3D layer's scene (FIGURE_3D.md §2 ruling 12): recorded by reflection with no edit to the recorder.
        var scene3D = Scene3DLayer.standingFigure(canvas: Engine3D.CanvasSize(width: 64, height: 64))
        scene3D.figures[0].toon = true
        manager.layers[0].scene3D = scene3D
        manager.layers[0].shakeX = 1
        manager.layers[0].shakeY = 2
        manager.layers[0].shakeRotation = 3
        manager.layers[0].fill = ValueFill(color: PaletteColor(hex: "123456"))
        manager.layers[0].transform = LayerPose(pose: PoseQuad(restingIn: box), mode: .repeat, repeatPeriod: 12)
        manager.layers[0].parentFolderID = folderID
        manager.layers[0].cels[0].interpolation = InterpolationRecipe(references: [], t: 0.5)
        manager.layers[0].cels[0].transformTracks["cel"] = TransformTrack(box: box, curves: [.x: curve])
        manager.layers[0].cels[0].pendingPoseBaselines["cel"] = PoseQuad(restingIn: box)
        manager.layers[0].cels[0].startFrame = 5
        manager.layers[0].cels[0].frameCount = 7
        manager.layers[0].cels.append(Cel(id: UUID(), startFrame: 12, frameCount: 3, raster: RasterLayerTexture(size: CGSize(width: 8, height: 8))))
        manager.layers[2].name = "Grade"
        manager.layers[2].blendMode = .screen
        manager.layers[2].opacity = 0.5

        if let index = manager.folders.firstIndex(where: { $0.id == folderID }) {
            manager.folders[index].hasCustomName = true
            manager.folders[index].isExpanded = false
            manager.folders[index].isVisible = false
            manager.folders[index].opacity = 0.6
            manager.folders[index].blendMode = .multiply
            manager.folders[index].isIsolated = false
            manager.folders[index].alphaMask = mask
            manager.folders[index].effect = blur
            manager.folders[index].effectTracks = ["blur.radius": curve]
            manager.folders[index].channelTracks = ["opacity": curve]
            manager.folders[index].channelBaselines = ["opacity": 0.9]
            manager.folders[index].keyframeMarks = [2]
            manager.folders[index].pendingBaselines = ["blur.radius": 1]
            manager.folders[index].parallaxShare = 0.25
        }
        manager.currentLayerIndex = 1
        manager.animationGroups = [AnimationGroup(displayName: "Red group", tagColor: CodableColor(red: 1, green: 0, blue: 0, alpha: 1))]
        manager.interpolationGuides = [InterpolationGuide(
            keyA: [CelRef(layerID: manager.layers[0].id, celID: UUID())], keyC: [CelRef(layerID: manager.layers[0].id, celID: UUID())],
            points: [CGPoint(x: 10, y: 20), CGPoint(x: 40, y: 5), CGPoint(x: 70, y: 30)], times: [0, 0.25, 0.75])]
        // The sound rows (F4a), every field off its default; a fake device and decoder, so nothing is played.
        manager.sound = SoundTransport(makeOutput: { FakeSoundOutput(format: SoundFormat(sampleRate: 48_000, channels: 2),
                                                                     maximumFramesPerRender: 512) },
                                       decoder: FakeSoundDecoder(files: [:]),
                                       scheduler: Scheduler(executor: VirtualExecutor(),
                                                            machine: VirtualExecutor.Machine(fastCores: 2, efficientCores: 4)))
        manager.soundTracks = [SoundTrack(name: "Dialogue", volume: -3, isMuted: true, isSolo: true, clips: [
            SoundClip(asset: SoundAssetID("line.wav"), start: SourceTime(value: 37, timescale: 2),
                      sourceIn: SourceTime(value: 1, timescale: 4), sourceOut: SourceTime(value: 3, timescale: 1),
                      gain: -6, fadeIn: SourceTime(value: 1, timescale: 10), fadeOut: SourceTime(value: 1, timescale: 5),
                      anchor: .attached(clip: UUID(), offset: SourceTime(value: 1, timescale: 3)))])]
        manager.canvasBackgroundColor = .orange
        manager.isCanvasBackgroundVisible = false
        manager.canvasPadding = 12
        return manager
    }

    // MARK: - Completeness

    /// **Every stored property of the layers, folders, cels, effects and masks is in the recording** —
    /// an independent walk of the model and a walk of the parsed `scene`, `celTable`, `editor` and `tools`
    /// events give the same `path → value` pairs, on a scene that sets everything.
    func testEveryStoredPropertyOfTheModelIsInTheSceneEvents() throws {
        let manager = richScene()
        let events = manager.sceneCapture().events()
        var classes = Set<String>()

        let scene = try parse(try XCTUnwrap(events.first { $0.name == "scene" }))
        let rows = try XCTUnwrap(scene["layers"] as? [[String: Any]])
        XCTAssertEqual(rows.count, manager.layers.count)
        var expected: [String: String] = [:]
        var actual: [String: String] = [:]
        for (index, layer) in manager.layers.enumerated() {
            Model.flatten(layer, "layers[\(index)]", &expected, &classes)
            var row = rows[index]
            XCTAssertEqual(row["index"] as? Int, index)
            XCTAssertEqual(row["active"] as? Bool, index == manager.currentLayerIndex)
            row["index"] = nil
            row["active"] = nil
            Model.flatten(json: row, "layers[\(index)]", &actual)
        }
        Model.flatten(manager.folders, "folders", &expected, &classes)
        Model.flatten(json: scene["folders"] as Any, "folders", &actual)
        Model.flatten(manager.animationGroups, "animationGroups", &expected, &classes)
        Model.flatten(json: scene["animationGroups"] as Any, "animationGroups", &actual)
        Model.flatten(manager.interpolationGuides, "interpolationGuides", &expected, &classes)
        Model.flatten(json: scene["interpolationGuides"] as Any, "interpolationGuides", &actual)
        Model.flatten(manager.viewPresets, "viewPresets", &expected, &classes)
        Model.flatten(json: scene["viewPresets"] as Any, "viewPresets", &actual)
        Model.flatten(manager.soundTracks, "soundTracks", &expected, &classes)
        Model.flatten(json: scene["soundTracks"] as Any, "soundTracks", &actual)

        for layer in manager.layers {
            let table = try parse(try XCTUnwrap(events.first { $0.key == "celTable:" + layer.id.uuidString }))
            XCTAssertEqual(table["layer"] as? String, layer.id.uuidString)
            Model.flatten(layer.cels, "cels:\(layer.id)", &expected, &classes)
            Model.flatten(json: table["cels"] as Any, "cels:\(layer.id)", &actual)
        }
        let editor = try parse(try XCTUnwrap(events.first { $0.name == "editor" }))
        Model.flatten(manager.editorState, "editor", &expected, &classes)
        Model.flatten(json: editor["state"] as Any, "editor", &actual)
        let tools = try parse(try XCTUnwrap(events.first { $0.name == "tools" }))
        Model.flatten(manager.editorState.tools, "tools", &expected, &classes)
        Model.flatten(json: tools["tools"] as Any, "tools", &actual)

        let missing = expected.keys.filter { actual[$0] == nil }.sorted()
        let extra = actual.keys.filter { expected[$0] == nil }.sorted()
        let different = expected.keys.filter { actual[$0] != nil && actual[$0] != expected[$0] }.sorted()
        XCTAssertEqual(missing, [], "properties of the model the recording does not hold")
        XCTAssertEqual(extra, [], "paths the recording holds that the model does not have")
        XCTAssertEqual(different.map { "\($0): model \(expected[$0] ?? "-") recorded \(actual[$0] ?? "-")" }, [])
        // The fixture really did set them: a scene of defaults would make the equality cheap.
        for probe in ["layers[0].opacity", "layers[0].blendMode", "layers[0].alphaMask.sources[1].ink",
                      "layers[0].effect.blur.radius", "layers[0].effectTracks.blur.radius.keys[1].value",
                      "layers[0].transform.mode", "layers[0].scene3D.figures[0].toon", "layers[0].scene3D.camera.lens", "layers[0].scene3D.camera.pivot[2]", "layers[0].fill.color.hex", "layers[0].parentFolderID",
                      "folders[0].opacity", "folders[0].isIsolated", "folders[0].alphaMask.invert",
                      "soundTracks[0].clips[0].fadeOut", "soundTracks[0].isSolo"] {
            XCTAssertNotNil(actual[probe] ?? actual.first { $0.key.hasPrefix(probe) }?.value, "PREMISE: the fixture sets \(probe)")
        }
        XCTAssertGreaterThan(actual.count, 150, "a scene this full is hundreds of leaves")

        // **The only class instances in the model are the artist's pixels and strokes.** A new class-typed
        // property must be reflected or ruled payload (`SceneReflection.payloadClasses`) before this passes.
        XCTAssertEqual(classes.subtracting(SceneReflection.payloadClasses), [],
                       "a class-typed property that is neither reflected nor ruled pixel or stroke payload")
        XCTAssertTrue(classes.isSuperset(of: ["RasterLayerTexture", "ThumbnailTile"]), "PREMISE: the walk reached the cels' payloads: \(classes)")
    }

    /// **A field added to the saved document fails here until the recorder holds it or says why not.**
    /// Every stored property of `ProjectManifest` is either a key of the `scene` event, held by one of the
    /// other events, or excluded with its reason.
    func testEveryFieldOfTheSavedDocumentIsRecordedOrExcludedWithAReason() throws {
        let manifest = ProjectManifest(id: UUID(), name: "x", canvasWidth: 1, canvasHeight: 1, fps: 12, layers: [], modifiedAt: Date())
        let manager = richScene()
        let scene = try parse(try XCTUnwrap(manager.sceneCapture().events().first { $0.name == "scene" }))
        let recorded: [String: String] = [
            "id": "projectID", "name": "project", "canvasWidth": "canvasSize", "canvasHeight": "canvasSize",
            "canvasPadding": "canvasPadding", "isPaddingOnTop": "isPaddingOnTop", "fps": "fps", "layers": "layers",
            "backgroundColor": "backgroundColor", "isBackgroundVisible": "isBackgroundVisible", "folders": "folders",
            "viewPresets": "viewPresets", "animationGroups": "animationGroups",
            "interpolationGuides": "interpolationGuides", "soundTracks": "soundTracks"
        ]
        let elsewhere: [String: String] = [
            "editorState": "the `editor` and `tools` events (EditorStateManifest, the manifest's own type)"
        ]
        let excluded: [String: String] = [
            "modifiedAt": "a save timestamp, not scene state",
            "customBrushes": "the brush library (a file of its own, and each tool's preset is in `tools`)",
            "brushTableFileName": "the name of a file in the package"
        ]
        for child in Mirror(reflecting: manifest).children {
            let label = try XCTUnwrap(child.label)
            if let key = recorded[label] {
                XCTAssertNotNil(scene[key], "ProjectManifest.\(label) is recorded as `scene.\(key)`")
            } else {
                XCTAssertTrue(elsewhere[label] != nil || excluded[label] != nil,
                              "ProjectManifest.\(label) is neither recorded nor excluded with a reason — add it to the scene")
            }
        }
        let keys = Set(Mirror(reflecting: manifest).children.compactMap(\.label))
        for label in Set(recorded.keys).union(elsewhere.keys).union(excluded.keys) {
            XCTAssertTrue(keys.contains(label), "stale entry for \(label): the manifest no longer has it")
        }
    }

    /// The document scalars the scene event carries are the ones the manager holds.
    func testTheSceneEventCarriesTheDocumentAndTheActiveLayer() throws {
        let manager = richScene()
        let scene = try parse(try XCTUnwrap(manager.sceneCapture().events().first { $0.name == "scene" }))
        XCTAssertEqual(scene["currentLayerIndex"] as? Int, 1)
        XCTAssertEqual(scene["activeLayerID"] as? String, manager.layers[1].id.uuidString)
        XCTAssertEqual(scene["layerCount"] as? Int, 3)
        XCTAssertEqual(scene["canvasSize"] as? [Double], [640, 480])
        XCTAssertEqual(scene["canvasPadding"] as? Double, 12)
        XCTAssertEqual(scene["isBackgroundVisible"] as? Bool, false)
        XCTAssertEqual(scene["fps"] as? Int, manager.fps)
        XCTAssertEqual(scene["isPlaying"] as? Bool, false)
        XCTAssertTrue(scene["pendingMergeConfirmation"] is NSNull, "no Merge Layers? prompt is up")
        XCTAssertTrue(scene["pendingBake"] is NSNull, "no Bake? prompt is up")
    }

    // MARK: - The four things a recording held no trace of (TODO 21b)

    private func stroke(y: CGFloat) -> VectorStroke {
        VectorStroke(id: UUID(), brush: TestBrushes.hardRound, color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                     size: 4, opacity: 1,
                     samples: [VectorSample(x: 6, y: y, pressure: 1), VectorSample(x: 58, y: y, pressure: 1)],
                     composite: .paint)
    }

    /// A manager with a raster layer under an active vector layer holding two strokes and a fill.
    private func drawnScene() throws -> (CanvasManager, VectorCanvas) {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.addVectorLayer()
        let vector = try XCTUnwrap(manager.layers[manager.currentLayerIndex].cels[0].vector)
        vector.addStroke(stroke(y: 18))
        vector.addStroke(stroke(y: 46))
        vector.addFill(VectorFillElement(path: CGPath(rect: CGRect(x: 10, y: 26, width: 40, height: 10), transform: nil),
                                         color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1), opacity: 1))
        return (manager, vector)
    }

    private func event(_ manager: CanvasManager, _ name: String) throws -> [String: Any] {
        try parse(try XCTUnwrap(manager.sceneCapture().events().first { $0.name == name }, "a `\(name)` event"))
    }

    /// **Per-layer element counts** — each vector cel's strokes, fills and the rest, by kind.
    func testEachVectorCelsElementCountsAreRecorded() throws {
        let (manager, _) = try drawnScene()
        let layer = manager.layers[manager.currentLayerIndex]
        let record = try event(manager, "elements")
        XCTAssertEqual(record["layer"] as? String, layer.id.uuidString)
        let cel = try XCTUnwrap((record["cels"] as? [[String: Any]])?.first)
        XCTAssertEqual(cel["cel"] as? String, layer.cels[0].id.uuidString)
        XCTAssertEqual(cel["strokes"] as? Int, 2)
        XCTAssertEqual(cel["fills"] as? Int, 1)
        for kind in ["images", "texts", "videos", "streams"] { XCTAssertEqual(cel[kind] as? Int, 0, kind) }
        XCTAssertEqual(manager.sceneCapture().events().filter { $0.name == "elements" }.count, 1,
                       "the raster layer has no vector cel and no counts")
    }

    /// **A loop and the Move it becomes**: bounds, modes, the layers taken and the element counts, and
    /// every stored property of the loop and the float.
    func testALassoAndItsMoveAreRecordedWithBoundsLayersAndElementCounts() throws {
        let (manager, _) = try drawnScene()
        let layerID = manager.layers[manager.currentLayerIndex].id
        var empty = try event(manager, "selection")
        XCTAssertTrue(empty["selection"] is NSNull && empty["move"] is NSNull && empty["piece"] is NSNull, "nothing up yet")

        let box = CGRect(x: 2, y: 10, width: 60, height: 44)
        manager.selectionMembership = .touching
        manager.selection = Selection(path: CGPath(rect: box, transform: nil), bounds: box)
        let looped = try event(manager, "selection")
        XCTAssertEqual(looped["membership"] as? String, "touching")
        XCTAssertEqual(looped["selectionMode"] as? String, "lasso")
        let loop = try XCTUnwrap(looped["selection"] as? [String: Any])
        XCTAssertNotNil(loop["bounds"], "the loop's bounds")
        let takes = try XCTUnwrap(looped["takes"] as? [[String: Any]])
        XCTAssertEqual(takes.compactMap { $0["layer"] as? String }, [layerID.uuidString], "the layers the loop takes")
        XCTAssertEqual(takes.first?["elements"] as? Int, 3, "two strokes and a fill are touched")

        XCTAssertTrue(manager.beginVectorLassoMove())
        let moving = try event(manager, "selection")
        let float = try XCTUnwrap(manager.vectorFloat)
        XCTAssertEqual((moving["moveBounds"] as? [Double])?.count, 4)
        let parts = try XCTUnwrap(moving["moveTakes"] as? [[String: Any]])
        XCTAssertEqual(parts.compactMap { $0["layer"] as? String }, [layerID.uuidString])
        XCTAssertEqual(moving["moveElements"] as? Int, float.parts[0].insideIDs.count)
        XCTAssertEqual(parts.first?["elements"] as? Int, float.parts[0].insideIDs.count)
        XCTAssertGreaterThan(float.parts[0].insideIDs.count, 0)

        var classes = Set<String>()
        var expected: [String: String] = [:]
        var actual: [String: String] = [:]
        Model.flatten(float, "move", &expected, &classes)
        Model.flatten(json: moving["move"] as Any, "move", &actual)
        Model.flatten(manager.selection as Any, "selection", &expected, &classes)
        Model.flatten(json: moving["selection"] as Any, "selection", &actual)
        XCTAssertEqual(expected.keys.filter { actual[$0] == nil }.sorted(), [], "Move state the recording lacks")
        XCTAssertEqual(expected.keys.filter { actual[$0] != nil && actual[$0] != expected[$0] }.sorted(), [])
        XCTAssertEqual(classes.subtracting(SceneReflection.payloadClasses), [], "a new class-typed property of the Move")
        empty = moving
    }

    /// **A floating raster piece** is recorded whole: bounds and every stored property.
    /// **A selected 3D figure and its free view are in the `selection` event** (FIGURE_3D.md §2 ruling 12): null
    /// while the engine is offloaded, the layer, the figure, the free view's numbers, the Move tool's mode and the
    /// handle in hand (§5.8) while it is live.
    ///
    /// Mutation: dropping the `scene3D` switch from `recordedSelection` fails the first read.
    @MainActor func testASelected3DFigureAndItsFreeViewAreRecorded() throws {
        let manager = CanvasManager()
        manager.canvasSize = CGSize(width: 96, height: 72)
        XCTAssertTrue(manager.addScene3DLayer())
        XCTAssertTrue(try event(manager, "selection")["scene3D"] is NSNull, "offloaded: nothing selected")
        manager.toggleMove()
        let deadline = Date().addingTimeInterval(20)
        while manager.scene3DSession == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertNotNil(manager.scene3DSession, "PREMISE: the figure is selected")
        manager.orbitScene3D(by: CGVector(dx: 50, dy: 0))
        let live = try XCTUnwrap(try event(manager, "selection")["scene3D"] as? [String: Any], "live: recorded")
        XCTAssertNotNil(live["layerID"], "which layer")
        XCTAssertNotNil(live["figure"], "which figure")
        let view = try XCTUnwrap(live["freeView"] as? [String: Any], "the free view")
        XCTAssertEqual((view["yaw"] as? NSNumber)?.floatValue ?? .nan, manager.scene3DSession?.editor.freeView.yaw ?? 0,
                       accuracy: 1e-3, "…its numbers as they stand")
        // The Move tool's mode and the handle in hand (FIGURE_3D.md §5.8).
        XCTAssertEqual(live["mode"] as? String, "moveRotate", "the mode: Move and Rotate by default")
        XCTAssertTrue(live["handle"] is NSNull, "no handle in hand between drags")
        manager.setScene3DMode(.pose)
        let posing = try XCTUnwrap(try event(manager, "selection")["scene3D"] as? [String: Any])
        XCTAssertEqual(posing["mode"] as? String, "pose", "…and Pose once switched")
        manager.leaveScene3D(.deselect)
        XCTAssertTrue(try event(manager, "selection")["scene3D"] is NSNull, "put down: offloaded again")
    }

    func testAFloatingPieceIsRecorded() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        let id = manager.layers[0].id
        manager.floatingPiece = FloatingPiece(
            kind: .move, sourceLayerID: id, sourceCelID: manager.layers[0].cels[0].id, targetLayerID: id,
            targetCelID: manager.layers[0].cels[0].id, pieceImage: UIImage(), baseSize: CGSize(width: 10, height: 8),
            transform: .identity, liftTransform: .identity, mode: .distort)
        let record = try event(manager, "selection")
        XCTAssertEqual((record["pieceBounds"] as? [Double])?.count, 4)
        var classes = Set<String>()
        var expected: [String: String] = [:]
        var actual: [String: String] = [:]
        Model.flatten(try XCTUnwrap(manager.floatingPiece), "piece", &expected, &classes)
        Model.flatten(json: record["piece"] as Any, "piece", &actual)
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(classes.subtracting(SceneReflection.payloadClasses), [])
    }

    /// **Every undo and redo step's kind and bytes**, and no contents.
    func testTheUndoStacksAreRecordedStepByStep() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.history.removeAll()
        manager.history.record(.init(label: .brushStroke, cost: 1000, undo: {}, redo: {}))
        manager.history.record(.init(label: .fill, cost: 2000, undo: {}, redo: {}))
        manager.history.record(.init(label: .erase, cost: 3000, undo: {}, redo: {}))
        manager.history.undo()
        let record = try event(manager, "undo")
        XCTAssertEqual(record["undoCount"] as? Int, 2)
        XCTAssertEqual(record["redoCount"] as? Int, 1)
        let undo = try XCTUnwrap(record["undo"] as? [[String: Any]])
        XCTAssertEqual(undo.compactMap { $0["label"] as? String }, ["brushStroke", "fill"], "oldest first")
        XCTAssertEqual(undo.compactMap { $0["cost"] as? Int }, [1000, 2000])
        XCTAssertEqual((record["redo"] as? [[String: Any]])?.first?["label"] as? String, "erase")
        XCTAssertEqual((record["redo"] as? [[String: Any]])?.first?["cost"] as? Int, 3000)
        XCTAssertEqual(Set(undo[0].keys), ["label", "cost", "pictures", "disk"], "kind and bytes, no contents")
    }

    /// **Every frame's bake state**: the bar's spans and why each frame is marked. A manager with no
    /// baker says so rather than make one.
    @MainActor
    func testTheBakeBarHoldsEveryFramesState() throws {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.canvasSize = CGSize(width: 64, height: 64)
        let none = try event(manager, "bakeBar")
        XCTAssertEqual(none["baker"] as? String, "none")
        XCTAssertNil(manager.madeFrameBaker, "asking for the bar makes no baker")

        manager.layers[0].cels[0].frameCount = 6
        manager.syncFrameBake(suspended: true)
        defer { manager.closeFrameBaker() }
        let bar = try event(manager, "bakeBar")
        let baker = try XCTUnwrap(manager.madeFrameBaker)
        XCTAssertEqual(bar["baker"] as? String, "live")
        XCTAssertEqual(bar["suspended"] as? Bool, true)
        XCTAssertEqual(bar["frames"] as? Int, manager.contentEndFrame)
        XCTAssertEqual(bar["unbaked"] as? String,
                       TimelineBakeBar.encode(TimelineBakeBar.unbakedSpans(frameCount: manager.contentEndFrame) { baker.isBaked(atFrame: $0) }),
                       "the spans the ruler draws")
        XCTAssertEqual(bar["queued"] as? String, "0-5", "all six frames are owed while the loop is suspended")
        XCTAssertEqual(bar["noKey"] as? String, "")
        XCTAssertEqual(bar["noFile"] as? String, "")
    }

    /// The "Rasterize this block?" alert is a view's own state, told to the recorder.
    @MainActor
    func testTheRasterizeBlockPromptIsAModelEvent() throws {
        let manager = CanvasManager()
        manager.canvasSize = CGSize(width: 64, height: 64)
        _ = manager.addVectorLayer()
        let drop = CanvasManager.CelDropRequest(celID: UUID(), sourceLayerID: UUID(), targetLayerID: UUID(), startFrame: 7)
        let (file, _) = try record(manager) {
            ActionRecorder.shared.rasterizePrompt("asked", drop)
            ActionRecorder.shared.rasterizePrompt("cancelled", drop)
        }
        let values = file.events("model").filter { $0["key"] as? String == "rasterizeBlockPrompt" }.compactMap { $0["value"] as? String }
        XCTAssertEqual(values.count, 2)
        XCTAssertTrue(values.first?.hasPrefix("asked cel=\(drop.celID)") == true && values.first?.hasSuffix("frame=7") == true, "\(values)")
        XCTAssertTrue(values.last?.hasPrefix("cancelled") == true)
    }

    // MARK: - A recording file

    private struct Recorded {
        var lines: [[String: Any]]
        func events(_ name: String) -> [[String: Any]] { lines.filter { $0["event"] as? String == name } }
    }

    /// Records `body` against `manager` and reads the saved file back, line by line.
    @MainActor
    private func record(_ manager: CanvasManager, _ body: () -> Void) throws -> (Recorded, bytes: Int) {
        let recorder = ActionRecorder.shared
        try XCTSkipIf(recorder.isRecording, "an existing recording owns the recorder")
        recorder.refreshRecordings()
        let known = Set(recorder.recordings.map(\.url))
        recorder.watchScene(of: manager)
        defer {
            recorder.stop()
            recorder.sceneProvider = nil
            recorder.refreshRecordings()
        }
        recorder.start(canvasSize: manager.canvasSize, projectName: "scene-test")
        body()
        recorder.stop()
        recorder.refreshRecordings()
        // A failure notice saves the flight ring a second later, as a `flight-` file: only the take is ours.
        let url = try XCTUnwrap(Set(recorder.recordings.map(\.url)).subtracting(known)
            .first { $0.lastPathComponent.hasPrefix("recording-") })
        defer { try? FileManager.default.removeItem(at: url) }
        var data = Data()
        for _ in 0..<100 {
            data = (try? Data(contentsOf: url)) ?? Data()
            if recorder.savingProjects.isEmpty && String(decoding: data, as: UTF8.self).contains("recordingStopped") { break }
            spin(0.05)
        }
        let lines = try String(decoding: data, as: UTF8.self).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any], String($0))
        }
        return (Recorded(lines: lines), data.count)
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// **The replay**: a recording of a session that adds a layer, changes a blend mode, changes the
    /// selection and the opacity is read back, and the stack rebuilt from its last `scene` and `celTable`
    /// events is the one the manager ended with — every property, by the independent walk — and each step
    /// of the session is a snapshot of its own.
    @MainActor
    func testTheStackRebuildsFromTheSavedRecordingEqualToTheOriginal() throws {
        let manager = CanvasManager()
        manager.canvasSize = CGSize(width: 640, height: 480)
        _ = manager.addVectorLayer()
        let (file, _) = try record(manager) {
            _ = manager.addVectorLayer()
            spin(0.5)
            manager.setLayerBlendMode(layerIndex: 1, to: .multiply)
            spin(0.5)
            manager.currentLayerIndex = 0
            spin(0.5)
            manager.layers[0].opacity = 0.42
            spin(0.5)
        }
        let scenes = file.events("scene")
        XCTAssertGreaterThanOrEqual(scenes.count, 5, "the header's snapshot and one for each of the four changes: \(scenes.count)")
        func rows(_ scene: [String: Any]) -> [[String: Any]] { scene["layers"] as? [[String: Any]] ?? [] }
        XCTAssertEqual(rows(scenes[0]).count, 1, "the header's snapshot is the stack the recording started with")
        XCTAssertEqual(scenes[0]["cause"] as? String, "start")
        XCTAssertEqual(rows(scenes[1]).count, 2, "the added layer")
        XCTAssertEqual(rows(scenes[1])[1]["active"] as? Bool, true, "…is the active one")
        let blend = scenes.map { rows($0).last?["blendMode"] as? String }
        XCTAssertTrue(blend.contains("multiply") && blend.first == "normal", "the blend mode change is a snapshot: \(blend)")
        let active = scenes.map { $0["currentLayerIndex"] as? Int }
        XCTAssertEqual(active.compactMap { $0 }.last, 0, "the selection change is a snapshot")
        XCTAssertEqual(rows(scenes.last!)[0]["opacity"] as? Double, 0.42)

        // Rebuild from the file and compare with the model, by the independent walk.
        var rebuilt: [String: String] = [:]
        var expected: [String: String] = [:]
        var classes = Set<String>()
        let last = try XCTUnwrap(scenes.last)
        for (index, var row) in rows(last).enumerated() {
            row["index"] = nil
            row["active"] = nil
            Model.flatten(json: row, "layers[\(index)]", &rebuilt)
            Model.flatten(manager.layers[index], "layers[\(index)]", &expected, &classes)
        }
        XCTAssertEqual(rebuilt, expected, "the stack rebuilt from the recording equals the original, property for property")
        for layer in manager.layers {
            let table = file.events("celTable").last { $0["layer"] as? String == layer.id.uuidString }
            XCTAssertNotNil(table, "a cel table for \(layer.name)")
            var fromFile: [String: String] = [:]
            var original: [String: String] = [:]
            Model.flatten(json: table?["cels"] as Any, "c", &fromFile)
            Model.flatten(layer.cels, "c", &original, &classes)
            XCTAssertEqual(fromFile, original, "the cel table of \(layer.name)")
        }
        XCTAssertEqual(last["currentLayerIndex"] as? Int, manager.currentLayerIndex)
        XCTAssertFalse(file.events("editor").isEmpty)
        XCTAssertFalse(file.events("tools").isEmpty)
    }

    /// **The header says what machine and build this is**, and a recording says what the artist was told
    /// and what the memory manager refused, with the time of each.
    @MainActor
    func testTheHeaderNamesTheBuildAndTheMachineAndNoticesAndRefusalsAreEvents() throws {
        let manager = CanvasManager()
        manager.canvasSize = CGSize(width: 64, height: 64)
        _ = manager.addVectorLayer()
        let budget = MemoryBudget.shared
        let (file, _) = try record(manager) {
            manager.raise(.hiddenLayer)
            manager.raise(.fillNeedsMoreMemory)
            _ = budget.refusals
            ActionRecorder.shared.noteCanvasState(.init(presentation: "rest", bakeCurrent: true, frameBaked: true, playing: false), frame: 3)
            ActionRecorder.shared.noteCanvasState(.init(presentation: "live", bakeCurrent: false, frameBaked: false, playing: false), frame: 3)
            ActionRecorder.shared.noteCanvasState(.init(presentation: "live", bakeCurrent: false, frameBaked: false, playing: false), frame: 4)
        }
        // The failure notice saves the flight ring a second on; take that file out of the simulator again.
        spin(1.5)
        ActionRecorder.shared.refreshRecordings()
        for recording in ActionRecorder.shared.recordings where recording.name.hasPrefix("flight-") && recording.created > Date().addingTimeInterval(-30) {
            try? FileManager.default.removeItem(at: recording.url)
        }
        let header = try XCTUnwrap(file.events("header").first)
        XCTAssertEqual(header["git"] as? String, AppVersion.commit, "the header names the commit the build was made from")
        XCTAssertNotEqual(header["git"] as? String, "unavailable — see ActionRecorder.headerLine")
        for key in ["device", "os", "physicalMemoryMiB", "appLimitMiB", "memoryBudgetMiB", "cores", "canvasW", "canvasH"] {
            XCTAssertNotNil(header[key], "the header carries \(key)")
        }
        XCTAssertGreaterThan(header["appLimitMiB"] as? Int ?? 0, 0)
        let notices = file.events("notice")
        XCTAssertEqual(notices.compactMap { $0["code"] as? String }.count, 2)
        XCTAssertEqual(notices.first?["message"] as? String, "This layer is hidden.", "the words the artist read")
        XCTAssertEqual(notices.first?["failure"] as? Bool, false)
        XCTAssertEqual(notices.last?["failure"] as? Bool, true)
        XCTAssertNotNil(notices.first?["t"], "…and when")
        XCTAssertFalse(file.events("memory").isEmpty, "the memory manager's state at the start")
        XCTAssertNotNil(file.events("memory").first?["bySite"])
        let states = file.events("canvasState")
        XCTAssertEqual(states.count, 2, "presentation changes are written, a repeat of the same state is not: \(states)")
        XCTAssertEqual(states.first?["presentation"] as? String, "rest")
        XCTAssertEqual(states.last?["bakeCurrent"] as? Bool, false)
    }

    /// **Snapshots are on change, and a burst is one.** A hundred opacity writes inside a quarter second are
    /// one snapshot carrying the last value; an unchanged scene writes nothing more.
    @MainActor
    func testABurstOfChangesIsOneSnapshotAndAnUnchangedSceneWritesNothing() throws {
        let manager = CanvasManager()
        manager.canvasSize = CGSize(width: 64, height: 64)
        _ = manager.addVectorLayer()
        let (file, _) = try record(manager) {
            for step in 1...100 { manager.layers[0].opacity = Double(step) / 200 }
            spin(0.6)
            manager.layers[0].opacity = 0.5   // the same value again
            spin(0.6)
            manager.layers[0].name = "last change before the stop"   // no time to be coalesced: stop owes it
        }
        let scenes = file.events("scene")
        XCTAssertEqual(scenes.count, 3, "the header's, the burst's and the one stop owes the last change: \(scenes.count)")
        XCTAssertEqual((scenes.last?["layers"] as? [[String: Any]])?.first?["name"] as? String, "last change before the stop")
        XCTAssertEqual(scenes.last?["cause"] as? String, "stop")
        XCTAssertEqual((scenes[1]["layers"] as? [[String: Any]])?.first?["opacity"] as? Double, 0.5)
        XCTAssertEqual(file.events("celTable").count, 1, "the cel table did not change, so it is written once")
    }

    // MARK: - Size and cost

    /// **What a snapshot costs.** Ten layers — five with an effect, a mask and keyframe tracks, three cels
    /// each — are one `scene` line of a few kilobytes; the bytes are printed so the report can quote them,
    /// and bounded so a property that explodes the line is caught.
    func testATenLayerSnapshotIsBoundedAndCheapToTakeOnMain() throws {
        let manager = CanvasManager()
        manager.canvasSize = CGSize(width: 640, height: 480)
        let curve = AnimationCurve(keys: [.init(frame: 0, value: 40), .init(frame: 12, value: 3)])
        for index in 0..<10 {
            _ = manager.addVectorLayer()
            manager.layers[index].cels.append(Cel(id: UUID(), startFrame: 12, frameCount: 12, raster: RasterLayerTexture(size: CGSize(width: 8, height: 8))))
            manager.layers[index].cels.append(Cel(id: UUID(), startFrame: 24, frameCount: 12, raster: RasterLayerTexture(size: CGSize(width: 8, height: 8))))
            if index % 2 == 0 {
                manager.layers[index].effect = .blur(Effect.Blur(radius: 7, angleDegrees: 33, isDirectional: true))
                manager.layers[index].effectTracks = ["blur.radius": curve]
                manager.layers[index].alphaMask = AlphaMask(sources: [.layer(manager.layers[0].id)])
                manager.layers[index].blendMode = .multiply
            }
        }
        let start = CACurrentMediaTime()
        var capture = manager.sceneCapture()
        for _ in 0..<99 { capture = manager.sceneCapture() }
        let captureMicros = (CACurrentMediaTime() - start) / 100 * 1_000_000
        let walkStart = CACurrentMediaTime()
        let events = capture.events()
        let walkMillis = (CACurrentMediaTime() - walkStart) * 1000
        func bytes(_ name: String) -> Int {
            events.filter { $0.name == name }.map { ActionRecorder.line($0.name, $0.fields, at: 0).utf8.count }.reduce(0, +)
        }
        print("SCENE-SIZE ten layers: scene=\(bytes("scene")) B, celTables=\(bytes("celTable")) B, editor=\(bytes("editor")) B, tools=\(bytes("tools")) B; capture on main \(Int(captureMicros)) us; walk off main \(walkMillis) ms")
        XCTAssertLessThan(bytes("scene"), 40_000, "the stack of ten layers")
        XCTAssertLessThan(bytes("celTable"), 40_000, "thirty cels")
        XCTAssertLessThan(bytes("editor"), 4_000)
        XCTAssertLessThan(bytes("tools"), 60_000)
    }

    /// **What one 2 s tick costs the main thread** (SCHEDULER.md), on a 5000² scene of five vector layers
    /// with 300 frames, 200 undo steps and a loop up, at two stroke counts. Printed, never asserted: the
    /// shape is what matters — the main thread's share must not grow with the strokes or samples.
    @MainActor
    func testWhatATickCostsTheMainThread() throws {
        for strokes in [400, 1600] {
            let manager = CanvasManager()
            manager.canvasSize = CGSize(width: 5000, height: 5000)
            for _ in 0..<5 { manager.addVectorLayer() }
            for (index, layer) in manager.layers.enumerated() {
                manager.layers[index].cels[0].frameCount = 300
                guard let vector = layer.cels[0].vector else { continue }
                vector.elements = (0..<strokes).map { n in
                    let y = CGFloat(n % 500) * 10
                    return .stroke(VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                                                color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 4, opacity: 1,
                                                samples: StrokeSamples((0..<100).map { VectorSample(x: CGFloat($0) * 50, y: y, pressure: 1) }, channels: .pressureOnly),
                                                composite: .paint))
                }
                vector.bumpVersion()
            }
            for _ in 0..<200 { manager.history.record(.init(label: .brushStroke, cost: 2000, undo: {}, redo: {})) }
            let box = CGRect(x: 500, y: 500, width: 3000, height: 3000)
            manager.selection = Selection(path: CGPath(ellipseIn: box, transform: nil), bounds: box)
            manager.syncFrameBake(suspended: true)
            defer { manager.closeFrameBaker() }
            func median(_ body: () -> Void) -> Double {
                let times = (0..<21).map { _ -> Double in
                    let start = CACurrentMediaTime()
                    autoreleasepool { body() }
                    return (CACurrentMediaTime() - start) * 1000
                }.sorted()
                return times[10]
            }
            for _ in 0..<(strokes - 200) { manager.history.record(.init(label: .brushStroke, cost: 2000, undo: {}, redo: {})) }
            var capture = manager.sceneCapture()
            let main = median { capture = manager.sceneCapture() }
            var events: [SceneCapture.Event] = []
            let walk = median { events = capture.events() }
            // What a changed event still costs main: its line built once more to be written.
            let write = median { for event in events where event.name == "undo" || event.name == "elements" || event.name == "bakeBar" {
                _ = ActionRecorder.line(event.name, event.fields, at: 0)
            } }
            print("SCENE-TICK strokes/layer=\(strokes) undoSteps=\(strokes): main capture \(main) ms, main write of changed events \(write) ms; off-main events \(walk) ms")
        }
    }

    /// A flight dump holds the scene as it stands, so a stack that changed before its ninety seconds is
    /// not missing from it.
    func testAFlightDumpCarriesTheSceneAsItStands() throws {
        let manager = richScene()
        let text = ActionRecorder.flightText(header: "{\"event\":\"header\"}", tool: [], scene: manager.sceneCapture().events(),
                                             entries: [], base: 0)
        let lines = text.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines.contains { $0.contains("\"event\":\"scene\"") && $0.contains("\"cause\":\"flight\"") && $0.contains("\"name\":\"Ink\"") })
        XCTAssertEqual(lines.filter { $0.contains("\"event\":\"celTable\"") }.count, manager.layers.count)
    }
}

extension SceneRecordingLogicTests {
    /// Dec 9. A cel count alone cannot recreate either key drawing. Use the production reader
    /// after every revision, including two commits too close together for a scene tick.
    @MainActor
    func testManualRecordingRestoresTheOpeningDrawingsAndEachCommit() throws {
        let (manager, drawing) = try drawnScene()
        let index = manager.currentLayerIndex
        let size = try XCTUnwrap(manager.canvasSize)
        let neighbours = (1..<300).map { frame -> Cel in
            let other = VectorCanvas.empty(size: size)
            other.addStroke(stroke(y: 32))
            return Cel(id: UUID(), startFrame: frame, frameCount: 1, raster: .empty(size: size), vector: other)
        }
        manager.layers[index].cels[0].frameCount = 1
        manager.layers[index].cels.append(contentsOf: neighbours)
        var expected = [manager.layers[index].cels.map { $0.vector!.strokes }]
        let (file, bytes) = try record(manager) {
            for y: CGFloat in [24, 36] {
                drawing.addStroke(stroke(y: y))
                manager.documentEdited.send()
                expected.append(manager.layers[index].cels.map { $0.vector!.strokes })
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ProjectBackupManager.projectExtension)
        defer { try? FileManager.default.removeItem(at: root) }
        var drawings = Set<String>()
        var counts = [Int]()
        for row in file.lines {
            switch row["event"] as? String {
            case "projectChunk":
                let name = try XCTUnwrap(row["path"] as? String)
                if name.hasPrefix("drawings/") { drawings.insert(name) }
                let target = root.appendingPathComponent(name)
                let bytes = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(row["bytes"] as? String)))
                if row["offset"] as? Int == 0 {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try bytes.write(to: target)
                } else {
                    let handle = try FileHandle(forWritingTo: target)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: bytes)
                }
            case "projectRevision":
                let loaded = try XCTUnwrap(ProjectStore.load(from: root))
                let wanted = try XCTUnwrap(expected.dropFirst(counts.count).first)
                let cels = try XCTUnwrap(loaded.layers.first(where: { $0.id == manager.layers[index].id })?.cels)
                XCTAssertTrue(cels.map { $0.vector?.strokes } == wanted, "stroke mismatch in revision \(counts.count)")
                counts.append(drawings.count)
                drawings.removeAll()
            default: break
            }
        }
        let sizes = Dictionary(grouping: file.events("projectChunk"), by: { $0["revision"] as? Int ?? -1 })
            .mapValues { $0.compactMap { $0["bytes"] as? String }.reduce(0) { $0 + $1.utf8.count } }
        print("RECORDING 300 cels: total JSONL bytes=\(bytes), base64 bytes by revision=\(sizes)")
        XCTAssertEqual(counts, [300, 1, 1], "missing initial drawing data or unchanged drawings were rewritten")
    }

    @MainActor
    func testSlowProjectWriterMarksTheFirstMissingCommitAndKeepsThePrefix() throws {
        let (manager, _) = try drawnScene()
        let gate = DispatchSemaphore(value: 0)
        ProjectStore.enqueueRasterCheckpoint { _ = gate.wait(timeout: .now() + 5) }
        let (file, _) = try record(manager) {
            for _ in 0..<32 { manager.documentEdited.send() }
            gate.signal()
        }
        XCTAssertEqual(file.events("projectRevision").count, 4)
        XCTAssertEqual(file.events("projectIncomplete").compactMap { $0["revision"] as? Int }, [4])
    }
}

extension SceneRecordingLogicTests {
    @MainActor
    func testRecordingOmitsUndoOnlySoundAndDoesNotCertifyAMissingClip() throws {
        let (manager, _) = try drawnScene()
        let removed = SoundAssetID("removed.wav")
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sound-sine440-1s", withExtension: "wav"))
        manager.adoptSoundFile(fixture, as: removed)
        manager.recordUndo(label: .importSound, soundAssets: [removed], undo: {}, redo: {})
        let (file, _) = try record(manager) {
            manager.soundTracks = [SoundTrack(name: "Sound", clips: [
                SoundClip(asset: SoundAssetID("missing.wav"), start: .zero, sourceIn: .zero,
                          sourceOut: SourceTime(value: 1, timescale: 1))])]
            manager.documentEdited.send()
        }
        XCTAssertFalse(file.events("projectChunk").contains { $0["path"] as? String == "audio/removed.wav" })
        XCTAssertEqual(file.events("projectRevision").compactMap { $0["revision"] as? Int }, [0])
        XCTAssertEqual(file.events("projectIncomplete").compactMap { $0["revision"] as? Int }, [1])
    }
}

extension SceneRecordingLogicTests {
    @MainActor
    func testRecordingReadsEachSoundAssetOnlyOnceAndCertifiesItsRevisionCount() throws {
        let (manager, _) = try drawnScene()
        let asset = SoundAssetID("first.wav")
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sound-sine440-1s", withExtension: "wav"))
        manager.adoptSoundFile(fixture, as: asset)
        manager.soundTracks = [SoundTrack(name: "Sound", clips: [
            SoundClip(asset: asset, start: .zero, sourceIn: .zero, sourceOut: SourceTime(value: 1, timescale: 1))])]
        let (file, _) = try record(manager) {
            // Stage a different source under the same immutable ID. Reading it again leaks
            // these unrelated bytes into a recording which already holds this clip.
            manager.adoptSoundFile(fixture.deletingLastPathComponent().appendingPathComponent("Info.plist"), as: asset)
            manager.documentEdited.send()
        }
        let clips = file.events("projectChunk").filter { $0["path"] as? String == "audio/first.wav" }
        XCTAssertEqual(Set(clips.compactMap { $0["revision"] as? Int }), [0])
        XCTAssertEqual(file.events("recordingStopped").first?["projectRevisions"] as? Int, 2)
    }

    @MainActor
    func testStopThenRecordCannotQueueASecondDocumentBehindAStalledWriter() throws {
        let (manager, _) = try drawnScene()
        let recorder = ActionRecorder.shared
        let gate = DispatchSemaphore(value: 0)
        ProjectStore.enqueueRasterCheckpoint { _ = gate.wait(timeout: .now() + 5) }
        _ = try record(manager) {
            recorder.stop()
            recorder.start(canvasSize: manager.canvasSize, projectName: "second")
            XCTAssertFalse(recorder.isRecording, "one recorder owns the write budget until its file closes")
            gate.signal()
        }
    }
}
