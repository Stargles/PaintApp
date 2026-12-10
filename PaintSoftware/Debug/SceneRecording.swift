import Foundation
import CoreGraphics

/// **What a recording knows about the scene — derived from the model, never listed.**
///
/// The owner's rule (Dec 3, TODO 21): a recording must let a worker rebuild what he saw without asking
/// him, and a recording that is missing a critical fact is *"again a big failure"*. A hand-written list
/// of fields rots the day someone adds a property to `Layer`, so this file contains **no list of layer,
/// folder, cel, effect, mask or tool properties**. `SceneReflection` walks the model's own value types
/// with `Mirror`; a property added to any of them, at any depth, is in the next recording with nobody
/// touching the recorder.
///
/// What is *not* reflected is exactly the artist's pixel and stroke content — a class instance (a layer's
/// raster texture, a cel's vector canvas, a thumbnail) is written as `{"$class":"Name"}`, and any array
/// longer than the cap as `{"$count":n}`. `SceneRecordingLogicTests` walks the model independently and
/// fails if a stored property is missing, if a *new* class-typed property appears that nobody has ruled
/// payload, or if a document field exists that is neither recorded nor excluded with a reason.
///
/// **These events carry the scene**, each written only when its text changed (never per frame):
/// - `scene` — the document: every layer (index first, `cels` as a count), every folder, view presets,
///   animation groups, the active layer, project, canvas, fps, background,
///   playback.
/// - `celTable` — one layer's cels, by layer id, apart from `scene` so a 1000-cel scene does not
///   rewrite its whole timeline each time an opacity slider moves.
/// - `editor` / `tools` — `EditorStateManifest` (frame, selected layer and folder, onion skin, loop,
///   view, active preset) and `SceneTools` (every tool's profile, colour, fill, text, colour panel).
/// - `elements` — one layer's per-cel vector element counts by kind, never the elements (TODO 21b).
/// - `bakeBar` — which frames the timeline's bar marks as not ready, and why each (TODO 21b).
/// - `selection` — the loop, the open lasso, the Move float or floating piece: bounds, modes, layers
///   taken and element counts (TODO 21b).
/// - `undo` — every undo and redo step's kind and bytes, never its contents (TODO 21b).
/// - `keyDrawing` — the strokes of each key an in-between is made from, in the saved format (TODO 40, Dec 9):
///   the one place a recording carries the artist's ink, because an in-between cannot be rebuilt without it.
///
/// **Cost.** The main thread only copies values (copy-on-write: retains, no walk): the document, the
/// layers, the undo stacks, what the bake bar is made of and the selection's inputs — nothing that grows
/// with strokes, samples, undo steps or baked frames. `Mirror`, the element counting, the bar and undo
/// walks, the string building and the dedupe fingerprint run on a utility queue, and the writer's own
/// queue does the disk (`testWhatATickCostsTheMainThread` prints the main thread's share).
nonisolated enum SceneReflection {

    /// A stored property the reflection reports as a count or a marker instead of walking, named
    /// `"Type.label"`. Each is covered by the completeness test: the thing it stands for is recorded
    /// elsewhere (`Layer.cels` in `celTable`, `EditorStateManifest.tools` in `tools`).
    static let elided: Set<String> = ["Layer.cels", "EditorStateManifest.tools",
                                      // The Move float's lifted ink and lift lists are the artist's strokes
                                      // (and ids of them): counted. A loop's path is a drawn outline, its
                                      // `bounds` beside it.
                                      "VectorFloatPart.insideIDs", "VectorFloatPart.liftedInside",
                                      "VectorFloatPart.elementsBeforeLift", "VectorFloatPart.poses",
                                      "MoveBoxInk.clusters", "Selection.path"]

    /// Class types that are the artist's pixels or strokes. A class-typed stored property of any other
    /// type fails `SceneRecordingLogicTests` until it is either reflected or added here with a reason.
    static let payloadClasses: Set<String> = ["RasterLayerTexture", "RasterSource", "VectorCanvas", "ThumbnailTile", "UIImage"]

    /// Arrays longer than this are written as `{"$count":n}` — a long stroke's samples, a lookup table.
    static let arrayCap = 512
    /// A cel table's cap: a real scene is 300–1000 cels a layer (AGENTS.md).
    static let celCap = 100_000

    /// The reflection of `value` as JSON text. Deterministic (dictionary keys and set members sorted),
    /// full precision for numbers (the recording must rebuild what it describes).
    static func json(_ value: Any, arrayCap: Int = SceneReflection.arrayCap) -> String {
        var out = ""
        out.reserveCapacity(512)
        write(value, arrayCap, 0, &out)
        return out
    }

    private static func write(_ value: Any, _ cap: Int, _ depth: Int, _ out: inout String) {
        if depth > 48 { out += "{\"$deep\":true}"; return }
        switch value {
        case let v as Bool: out += v ? "true" : "false"; return
        case let v as String: quoted(v, &out); return
        case let v as Character: quoted(String(v), &out); return
        case let v as Substring: quoted(String(v), &out); return
        case let v as UUID: quoted(v.uuidString, &out); return
        case let v as URL: quoted(v.absoluteString, &out); return
        case let v as Date: out += number(v.timeIntervalSinceReferenceDate); return
        case let v as Data: out += "{\"$data\":\(v.count)}"; return
        case let v as CGFloat: out += number(Double(v)); return
        case let v as Double: out += number(v); return
        case let v as Float:
            out += v.isFinite ? String(describing: v) : "\"\(v)\""
            return
        case let v as any BinaryInteger: out += String(v); return
        case let v as any SIMD:
            // A SIMD vector (a 3D layer's positions) reflects as one opaque builtin: write its lanes.
            out += "["
            for (index, lane) in lanes(v).enumerated() {
                if index > 0 { out += "," }
                write(lane, cap, depth + 1, &out)
            }
            out += "]"
            return
        default: break
        }
        let mirror = Mirror(reflecting: value)
        switch mirror.displayStyle {
        case .optional:
            if let child = mirror.children.first { write(child.value, cap, depth + 1, &out) } else { out += "null" }
        case .struct:
            let type = String(describing: Swift.type(of: value))
            out += "{"
            var first = true
            for (index, child) in mirror.children.enumerated() {
                let label = child.label ?? "_\(index)"
                if !first { out += "," }
                first = false
                quoted(label, &out)
                out += ":"
                if elided.contains("\(type).\(label)") {
                    let counted: [Mirror.DisplayStyle] = [.collection, .set, .dictionary]
                    let contents = Mirror(reflecting: child.value)
                    if let count = contents.displayStyle.map({ counted.contains($0) }) == true
                        ? contents.children.count : nil {
                        out += "{\"$count\":\(count)}"
                    } else {
                        out += "{\"$elided\":\"\(type).\(label)\"}"
                    }
                } else {
                    write(child.value, cap, depth + 1, &out)
                }
            }
            out += "}"
        case .class:
            out += "{\"$class\":"
            quoted(String(describing: Swift.type(of: value)), &out)
            out += "}"
        case .enum:
            guard let child = mirror.children.first else { quoted(String(describing: value), &out); return }
            out += "{"
            quoted(child.label ?? "_", &out)
            out += ":"
            write(child.value, cap, depth + 1, &out)
            out += "}"
        case .tuple:
            let children = Array(mirror.children)
            if children.allSatisfy({ $0.label == nil || $0.label!.hasPrefix(".") }) {
                out += "["
                for (index, child) in children.enumerated() {
                    if index > 0 { out += "," }
                    write(child.value, cap, depth + 1, &out)
                }
                out += "]"
            } else {
                out += "{"
                for (index, child) in children.enumerated() {
                    if index > 0 { out += "," }
                    quoted(child.label ?? "_\(index)", &out)
                    out += ":"
                    write(child.value, cap, depth + 1, &out)
                }
                out += "}"
            }
        case .collection:
            let count = mirror.children.count
            guard count <= cap else { out += "{\"$count\":\(count)}"; return }
            out += "["
            for (index, child) in mirror.children.enumerated() {
                if index > 0 { out += "," }
                write(child.value, cap, depth + 1, &out)
            }
            out += "]"
        case .set:
            let count = mirror.children.count
            guard count <= cap else { out += "{\"$count\":\(count)}"; return }
            var members: [String] = []
            for child in mirror.children {
                var text = ""
                write(child.value, cap, depth + 1, &text)
                members.append(text)
            }
            out += "[" + members.sorted().joined(separator: ",") + "]"
        case .dictionary:
            let count = mirror.children.count
            guard count <= cap else { out += "{\"$count\":\(count)}"; return }
            var entries: [(String, String)] = []
            for child in mirror.children {
                let pair = Array(Mirror(reflecting: child.value).children)
                guard pair.count == 2 else { continue }
                var text = ""
                write(pair[1].value, cap, depth + 1, &text)
                entries.append((keyText(pair[0].value), text))
            }
            out += "{"
            for (index, entry) in entries.sorted(by: { $0.0 < $1.0 }).enumerated() {
                if index > 0 { out += "," }
                quoted(entry.0, &out)
                out += ":" + entry.1
            }
            out += "}"
        default:
            out += "{\"$opaque\":"
            quoted(String(describing: Swift.type(of: value)), &out)
            out += "}"
        }
    }

    /// The lanes of a SIMD vector, in order (opened from the existential by the generic call).
    static func lanes<V: SIMD>(_ vector: V) -> [Any] { vector.indices.map { vector[$0] } }

    private static func keyText(_ key: Any) -> String {
        switch key {
        case let v as UUID: return v.uuidString
        case let v as String: return v
        default: return String(describing: key)
        }
    }

    private static func number(_ value: Double) -> String {
        value.isFinite ? String(describing: value) : "\"\(value)\""
    }

    private static func quoted(_ text: String, _ out: inout String) {
        out += "\"" + ActionRecorder.escape(text) + "\""
    }
}

// MARK: - The document, captured

/// The document scalars the stack sits in. The only hand-written list in this feature, and the one that
/// `SceneRecordingLogicTests` holds against `ProjectManifest`'s own stored properties: a field added to
/// the saved format fails that test until it is recorded here or excluded there with a reason.
nonisolated struct RecordedDocument {
    var project: String
    var projectID: UUID
    var canvasSize: CGSize?
    var canvasPadding: Double
    var isPaddingOnTop: Bool
    var fps: Int
    var backgroundColor: CodableColor
    var isBackgroundVisible: Bool
    var isPlaying: Bool
    var renderResolution: String
}

/// **One snapshot of the scene, taken on the main thread and read anywhere.** Everything in it is a
/// value (a class reference inside a `Layer` is only ever named, never read), so building the JSON on
/// another queue is safe. `held` keeps the capture alive until the main thread releases it, so the last
/// reference to a deleted layer's texture is never dropped off-main (`check-offmain-deinit.py`).
nonisolated struct SceneCapture: @unchecked Sendable {
    var document: RecordedDocument
    var layers: [Layer]
    var folders: [LayerFolder]
    var viewPresets: [ViewPreset]
    var activeViewPresetIndex: Int
    var currentLayerIndex: Int
    var animationGroups: [AnimationGroup]
    var interpolationGuides: [InterpolationGuide]
    /// The sound rows (FILM_AND_SOUND.md §2.6) — clips, files, gains, fades, mute and solo, by reflection.
    var soundTracks: [SoundTrack]
    var editor: EditorStateManifest
    var tools: SceneTools
    /// The two confirmation prompts the model holds (Merge Layers?, Bake?) — what the artist was asked.
    var pendingMergeConfirmation: CanvasManager.PendingMergeConfirmation?
    var pendingBake: CanvasManager.PendingBake?
    var bake: RecordedBakeBar
    var selection: RecordedSelection
    var undo: UndoHistory.StackSnapshot

    /// Which half of the scene a change concerns, so a tool change does not walk a thousand cels.
    nonisolated enum Part: Hashable {
        /// The document, the layers and their cel tables.
        case stack
        /// The editor state and the tools.
        case editor
        /// The timeline's baked-frame bar.
        case bake
        /// The loop, the Move float and the floating piece.
        case selection
        /// The undo and redo stacks.
        case undo

        static let all: Set<Part> = [.stack, .editor, .bake, .selection, .undo]
    }

    /// One event the scene writes: `key` is what a changed-or-not comparison is kept under (`celTable`
    /// is one per layer).
    nonisolated struct Event {
        var key: String
        var name: String
        var fields: [(String, ActionRecorder.JSONValue)]
    }

    /// The events this capture is, in file order. Heavy (a walk of the model): call it off the main
    /// thread.
    func events(_ parts: Set<Part> = Part.all) -> [Event] {
        var events: [Event] = []
        if parts.contains(.stack) { events += stackEvents() }
        if parts.contains(.editor) { events += editorEvents() }
        if parts.contains(.bake) { events.append(bake.event) }
        if parts.contains(.selection) { events.append(selection.event) }
        if parts.contains(.undo) { events.append(undo.rows().event) }
        return events
    }

    private func editorEvents() -> [Event] {
        [Event(key: "editor", name: "editor", fields: [("state", .raw(SceneReflection.json(editor)))]),
         Event(key: "tools", name: "tools", fields: [("tools", .raw(SceneReflection.json(tools)))])]
    }

    private func stackEvents() -> [Event] {
        typealias J = ActionRecorder.JSONValue
        var rows = "["
        for (index, layer) in layers.enumerated() {
            if index > 0 { rows += "," }
            rows += "{\"index\":\(index),\"active\":\(index == currentLayerIndex),"
                + String(SceneReflection.json(layer).dropFirst())
        }
        rows += "]"
        let folderRows = SceneReflection.json(folders)
        let sizeText = document.canvasSize.map { "[\(Double($0.width)),\(Double($0.height))]" } ?? "null"
        let scene: [(String, J)] = [
            ("project", .str(document.project)),
            ("projectID", .str(document.projectID.uuidString)),
            ("canvasSize", .raw(sizeText)),
            ("canvasPadding", .raw(SceneReflection.json(document.canvasPadding))),
            ("isPaddingOnTop", .bool(document.isPaddingOnTop)),
            ("fps", .int(document.fps)),
            ("backgroundColor", .raw(SceneReflection.json(document.backgroundColor))),
            ("isBackgroundVisible", .bool(document.isBackgroundVisible)),
            ("renderResolution", .str(document.renderResolution)),
            ("isPlaying", .bool(document.isPlaying)),
            ("currentLayerIndex", .int(currentLayerIndex)),
            ("activeLayerID", layers.indices.contains(currentLayerIndex)
                ? .str(layers[currentLayerIndex].id.uuidString) : .null),
            ("layerCount", .int(layers.count)),
            ("layers", .raw(rows)),
            ("folders", .raw(folderRows)),
            ("viewPresets", .raw(SceneReflection.json(viewPresets))),
            ("activeViewPresetIndex", .int(activeViewPresetIndex)),
            ("animationGroups", .raw(SceneReflection.json(animationGroups))),
            ("interpolationGuides", .raw(SceneReflection.json(interpolationGuides))),
            ("soundTracks", .raw(SceneReflection.json(soundTracks))),
            ("pendingMergeConfirmation", .raw(SceneReflection.json(pendingMergeConfirmation as Any))),
            ("pendingBake", .raw(SceneReflection.json(pendingBake as Any)))
        ]
        var events = [Event(key: "scene", name: "scene", fields: scene)]
        for layer in layers {
            events.append(Event(key: "celTable:" + layer.id.uuidString, name: "celTable", fields: [
                ("layer", .str(layer.id.uuidString)),
                ("cels", .raw(SceneReflection.json(layer.cels, arrayCap: SceneReflection.celCap)))
            ]))
            if let counts = Self.elementCounts(of: layer) {
                events.append(Event(key: "elements:" + layer.id.uuidString, name: "elements", fields: [
                    ("layer", .str(layer.id.uuidString)), ("cels", .raw(counts))
                ]))
            }
        }
        return events + keyDrawingEvents()
    }

    /// **The key drawings the in-betweens are made from, stroke for stroke** (owner, Dec 9: five
    /// interpolation recordings could not be rebuilt, because a key is a `VectorCanvas`, which the
    /// reflection names and never walks). One `keyDrawing` event per cel an interpolation recipe references,
    /// rewritten only when that key changes (`KeyDrawingText`).
    private func keyDrawingEvents() -> [Event] {
        var wanted: [CelRef] = []
        for layer in layers {
            for cel in layer.cels {
                for reference in cel.interpolation?.references ?? [] {
                    for ref in reference.cels where !wanted.contains(ref) { wanted.append(ref) }
                }
            }
        }
        var events: [Event] = []
        for ref in wanted {
            guard let cel = layers.first(where: { $0.id == ref.layerID })?.cels.first(where: { $0.id == ref.celID }),
                  let vector = cel.vector else { continue }
            let text = KeyDrawingText.shared.json(vector)
            events.append(Event(key: "keyDrawing:" + ref.celID.uuidString, name: "keyDrawing", fields: [
                ("layer", .str(ref.layerID.uuidString)), ("cel", .str(ref.celID.uuidString)),
                ("version", .int(text.version)), ("ink", .raw(text.json))
            ]))
        }
        return events
    }

    /// **How many elements of each kind each of a layer's vector cels holds** — counts, never the
    /// elements. Nil for a layer with no vector cel. The list is taken under the canvas's own lock (a
    /// retain, no copy) and counted outside it.
    private static func elementCounts(of layer: Layer) -> String? {
        var rows: [String] = []
        for cel in layer.cels {
            guard let vector = cel.vector else { continue }
            var strokes = 0, fills = 0, images = 0, texts = 0, videos = 0, streams = 0
            for element in vector.elements {
                switch element {
                case .stroke: strokes += 1
                case .fill: fills += 1
                case .image: images += 1
                case .text: texts += 1
                case .video: videos += 1
                case .stream: streams += 1
                }
            }
            rows.append("{\"cel\":\"\(cel.id.uuidString)\",\"strokes\":\(strokes),\"fills\":\(fills),\"images\":\(images),"
                + "\"texts\":\(texts),\"videos\":\(videos),\"streams\":\(streams)}")
        }
        return rows.isEmpty ? nil : "[" + rows.joined(separator: ",") + "]"
    }
}

/// **A key drawing in the saved format**: `{"brushes": BrushTable, "drawing": VectorCanvasData}`, encoded as
/// the clipboard encodes a copy, so `elements(from:)` gives back exactly the strokes a save would hold — a
/// test fixture of the artist's own key. Remembered per canvas and version: the stack is captured on every
/// change, a key is re-encoded only when it changes.
nonisolated final class KeyDrawingText: @unchecked Sendable {
    static let shared = KeyDrawingText()
    private let lock = NSLock()
    private var held: [UUID: (version: Int, json: String)] = [:]

    func json(_ vector: VectorCanvas) -> (version: Int, json: String) {
        let version = vector.version
        lock.lock()
        if let known = held[vector.residencyID], known.version == version { lock.unlock(); return known }
        lock.unlock()
        let canvas = VectorCanvas(size: vector.size, elements: vector.elements)
        var collector = BrushTable.Collector()
        collector.add(elements: canvas.elements)
        let table = collector.table
        let encoder = JSONEncoder()
        encoder.userInfo[.brushTable] = table.identityRemap
        let text: String
        if let brushes = try? JSONEncoder().encode(table),
           let drawing = try? encoder.encode(VectorCanvasData(from: canvas, imageFileNames: [:])) {
            text = "{\"size\":[\(Double(vector.size.width)),\(Double(vector.size.height))],\"brushes\":"
                + String(decoding: brushes, as: UTF8.self) + ",\"drawing\":" + String(decoding: drawing, as: UTF8.self) + "}"
        } else {
            text = "null"
        }
        lock.lock(); defer { lock.unlock() }
        if held.count >= 16 { held.removeAll() }
        held[vector.residencyID] = (version, text)
        return (version, text)
    }

    /// The elements a recorded `keyDrawing`'s `ink` holds, with its brushes interned in this process.
    static func elements(from ink: Data) throws -> [VectorElement] {
        struct Brushes: Decodable { let brushes: BrushTable }
        struct Drawing: Decodable { let drawing: VectorCanvasData }
        let decoder = JSONDecoder()
        decoder.userInfo[.brushTable] = try JSONDecoder().decode(Brushes.self, from: ink).brushes.resolvingIntoPool()
        return try decoder.decode(Drawing.self, from: ink).drawing.elements.compactMap { slot in
            switch slot {
            case .stroke(let stroke): return .stroke(stroke)
            case .fill(let fill): return .fill(fill)
            default: return nil
            }
        }
    }
}

// MARK: - The bar, the selection and the undo stack

/// The timeline's baked-frame bar as the model holds it, and why each marked frame is marked: `queued`
/// (the baker still owes it), `noKey` (never visited), `noFile` (visited, nothing stored).
nonisolated struct RecordedBakeBar {
    var frames: Int
    /// `live`, `closed` or `none` (no canvas has made a baker).
    var baker: String
    var suspended = false
    var baking = false
    /// Nil with no baker. The frame walk over these is `event`'s, off main.
    var inputs: FrameBaker.BarInputs?

    var event: SceneCapture.Event {
        var reasons: [FrameBaker.UnbakedReason?] = []
        if let inputs { for frame in 0..<max(0, frames) { reasons.append(inputs.unbakedReason(atFrame: frame)) } }
        func spans(_ marked: (FrameBaker.UnbakedReason?) -> Bool) -> String {
            inputs == nil ? "" : TimelineBakeBar.encode(TimelineBakeBar.unbakedSpans(frameCount: frames) { !marked(reasons[$0]) })
        }
        return .init(key: "bakeBar", name: "bakeBar", fields: [
            ("frames", .int(frames)), ("baker", .str(baker)), ("suspended", .bool(suspended)), ("baking", .bool(baking)),
            ("unbaked", .str(spans { $0 != nil })), ("queued", .str(spans { $0 == .queued })),
            ("noKey", .str(spans { $0 == .noKey })), ("noFile", .str(spans { $0 == .noFile }))])
    }
}

/// **The loop, the open lasso, the Move float and the floating piece**, with the switches that say how
/// they act. `selection`, `float` and `piece` are reflected, so a property added to any of them is
/// recorded with no edit here; the lists of lifted ink are counts (`SceneReflection.elided`).
nonisolated struct RecordedSelection {
    /// A layer a loop that is not yet a Move would act on, and what is needed to count what it takes.
    nonisolated struct Target {
        var layer: UUID
        var cel: UUID
        /// Nil for a raster cel, which has no elements to count.
        var vector: VectorCanvas?
        /// How the cel's elements are posed on the frame the loop is on.
        var mappings: [(TransformChannelID, PoseMap)] = []
        var inheritedPose: PoseMap?
    }

    var switches: [(String, ActionRecorder.JSONValue)]
    var selection: Selection?
    var openLassoPoints: Int?
    var targets: [Target]
    var membership: LassoMembership
    var float: VectorFloat?
    var piece: FloatingPiece?
    /// Taken on main with the rest: a few corners, and the loop's identity for `TakenCounts`.
    var moveBounds: CGRect?
    var pieceBounds: CGRect?

    var event: SceneCapture.Event {
        typealias J = ActionRecorder.JSONValue
        func rect(_ r: CGRect) -> String {
            "[\(Double(r.minX)),\(Double(r.minY)),\(Double(r.width)),\(Double(r.height))]"
        }
        var fields = switches
        fields.append(("openLassoPoints", openLassoPoints.map { J.int($0) } ?? .null))
        fields.append(("selection", .raw(selection.map { SceneReflection.json($0) } ?? "null")))
        var taken: [String] = []
        for target in targets {
            // Counted on a canvas of its own over the same elements: the live canvas's lock is held only to
            // retain the list, never across the geometry, which grows with the strokes.
            let count = target.vector.flatMap { vector in
                selection.map { TakenCounts.shared.count(vector, target: target, selection: $0, membership: membership) }
            }
            taken.append("{\"layer\":\"\(target.layer.uuidString)\",\"cel\":\"\(target.cel.uuidString)\","
                + "\"elements\":\(count.map(String.init) ?? "null")}")
        }
        fields.append(("takes", .raw("[" + taken.joined(separator: ",") + "]")))
        if let float {
            var parts = float.parts.map {
                "{\"layer\":\"\($0.layerID.uuidString)\",\"cel\":\"\($0.celID.uuidString)\",\"elements\":\($0.insideIDs.count)}"
            }
            parts += float.rasterParts.map {
                "{\"layer\":\"\($0.layerID.uuidString)\",\"cel\":\"\($0.celID.uuidString)\",\"elements\":null}"
            }
            if let moveBounds { fields.append(("moveBounds", .raw(rect(moveBounds)))) }
            fields.append(("moveTakes", .raw("[" + parts.joined(separator: ",") + "]")))
            fields.append(("moveElements", .int(float.parts.reduce(0) { $0 + $1.insideIDs.count })))
        }
        fields.append(("move", .raw(float.map { SceneReflection.json($0) } ?? "null")))
        if let pieceBounds { fields.append(("pieceBounds", .raw(rect(pieceBounds)))) }
        fields.append(("piece", .raw(piece.map { SceneReflection.json($0) } ?? "null")))
        return .init(key: "selection", name: "selection", fields: fields)
    }
}

/// **How many elements a loop takes of a cel**, remembered until the drawing, the loop or the rule
/// changes: the 2 s tick asks again and the answer is a walk of every stroke. Counted on a canvas of its
/// own over the same elements, so the live canvas's lock is held only to retain the list.
nonisolated private final class TakenCounts: @unchecked Sendable {
    static let shared = TakenCounts()
    private struct Key: Hashable {
        var canvas: UUID
        var version: Int
        var path: ObjectIdentifier
        var membership: String
        var poses: [String]
    }
    private let lock = NSLock()
    /// The path is held so a new one cannot take its address and its answer.
    private var held: [Key: (count: Int, path: CGPath)] = [:]

    func count(_ vector: VectorCanvas, target: RecordedSelection.Target, selection: Selection,
               membership: LassoMembership) -> Int {
        let key = Key(canvas: vector.residencyID, version: vector.version, path: ObjectIdentifier(selection.path),
                      membership: "\(membership)",
                      poses: target.mappings.map { "\($0.0.id)\($0.1.encoded)" } + ["\(target.inheritedPose?.encoded ?? [])"])
        lock.lock(); defer { lock.unlock() }
        if let known = held[key] { return known.count }
        let elements = vector.elements
        let loops = CanvasManager.lassoLoops(of: selection, posedBy: CanvasManager.poseMaps(
            elements, through: target.mappings, inheriting: target.inheritedPose))
        let count = VectorCanvas(size: vector.size, elements: elements)
            .elementIDs(insideLoops: loops, membership: membership).count
        if held.count >= 16 { held.removeAll() }
        held[key] = (count, selection.path)
        return count
    }
}

nonisolated extension UndoHistory.RecordedStacks {
    var event: SceneCapture.Event {
        func rows(_ steps: [UndoHistory.RecordedStep]) -> ActionRecorder.JSONValue {
            .raw("[" + steps.map {
                "{\"label\":\"\(ActionRecorder.escape($0.label))\",\"cost\":\($0.cost),\"pictures\":\($0.pictureBytes),\"disk\":\($0.diskBytes)}"
            }.joined(separator: ",") + "]")
        }
        return .init(key: "undo", name: "undo", fields: [
            ("undoCount", .int(undo.count)), ("redoCount", .int(redo.count)),
            ("undo", rows(undo)), ("redo", rows(redo))])
    }
}

extension CanvasManager {
    /// The timeline's bar's inputs, for `RecordedBakeBar.event`. Never makes a baker: a manager whose canvas
    /// was never shown has none.
    func recordedBakeBar() -> RecordedBakeBar {
        MainActor.assumeIsolated {
            let frames = contentEndFrame
            guard let baker = madeFrameBaker else { return RecordedBakeBar(frames: frames, baker: "none") }
            return RecordedBakeBar(frames: frames, baker: baker.isClosed ? "closed" : "live",
                                   suspended: baker.isSuspended, baking: baker.isBaking, inputs: baker.barInputs)
        }
    }

    /// Tells `owner` each time a frame is baked, so the bar's change is recorded when it happens.
    func observeBakes(_ owner: AnyObject, _ body: @escaping () -> Void) {
        MainActor.assumeIsolated {
            madeFrameBaker?.observeFrameFinished(owner) { _, readiness in
                if readiness == .baked { body() }
            }
        }
    }

    /// Value copies of the selection state; the element counts are taken off-main from them.
    func recordedSelection() -> RecordedSelection {
        var targets: [RecordedSelection.Target] = []
        if let selection, vectorFloat == nil, layers.indices.contains(currentLayerIndex) {
            let walk = renderTreeAndPoses(atFrame: currentFrame)
            for target in selectionTargets(actedOnBy: selection, in: walk) {
                let cel = layers[target.layerIndex].cels[target.shown.index]
                targets.append(.init(layer: layers[target.layerIndex].id, cel: cel.id, vector: cel.vector,
                                     mappings: Self.poseMappings(cel.transformTracks,
                                                                 atCelLocalFrame: target.shown.frame - cel.startFrame),
                                     inheritedPose: target.shown.inheritedPose))
            }
        }
        return RecordedSelection(
            switches: [
                ("selectionMode", .str(selectionMode.rawValue)), ("membership", .str("\(selectionMembership)")),
                ("tapComposition", .str(tapComposition.rawValue)), ("subtracts", .bool(subtractsSelection)),
                ("layerScope", .str("\(selectionLayerScope)")),
                ("paintOutside", .bool(allowsPaintingOutsideSelection)),
                ("transformMode", .str(transformMode.rawValue)), ("folderMoveScope", .str(folderMoveScope.rawValue)),
                ("preserveMovePrecision", .bool(preserveMovePrecision)),
                ("keepsStrokeWidthOnMove", .bool(keepsStrokeWidthOnMove)),
                // The sound clip picked on the timeline (F4b), whose card is on the dock.
                ("soundClip", selectedSoundClipID.map { .str($0.uuidString) } ?? .null),
                // FIGURE_3D.md §2 ruling 12: the selected figure and its free view while the engine is live, else
                // null (the engine is offloaded).
                ("scene3D", .raw(scene3DSession.map { SceneReflection.json($0.editor) } ?? "null"))],
            selection: selection, openLassoPoints: openLasso?.points.count, targets: targets,
            membership: selectionMembership, float: vectorFloat, piece: floatingPiece,
            moveBounds: vectorFloat.map { float in
                let corners = float.frame.corners
                let xs = corners.map(\.x), ys = corners.map(\.y)
                return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0),
                              height: (ys.max() ?? 0) - (ys.min() ?? 0))
            }, pieceBounds: floatingPiece?.transformedBounds)
    }
}

extension CanvasManager {
    /// **The scene as the model holds it, right now** — value copies only, safe to call on every
    /// coalesced change. `editorState` is the manifest's own builder, so the editor and tools recorded
    /// are exactly the ones a save would write.
    func sceneCapture() -> SceneCapture {
        let state = editorState
        return SceneCapture(
            document: RecordedDocument(
                project: projectName, projectID: projectID, canvasSize: canvasSize,
                canvasPadding: Double(canvasPadding), isPaddingOnTop: isPaddingOnTop, fps: fps,
                backgroundColor: canvasBackgroundColor.codable, isBackgroundVisible: isCanvasBackgroundVisible,
                isPlaying: isPlaying, renderResolution: renderResolution.rawValue),
            layers: layers, folders: folders, viewPresets: viewPresets,
            activeViewPresetIndex: activeViewPresetIndex, currentLayerIndex: currentLayerIndex,
            animationGroups: animationGroups, interpolationGuides: interpolationGuides,
            soundTracks: soundTracks, editor: state, tools: state.tools,
            pendingMergeConfirmation: pendingMergeConfirmation, pendingBake: pendingBake,
            bake: recordedBakeBar(), selection: recordedSelection(), undo: history.stackSnapshot())
    }
}
