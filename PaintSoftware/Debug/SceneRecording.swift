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
/// **Three events carry the scene**, each written only when its text changed (never per frame):
/// - `scene` — the document: every layer (index first, `cels` as a count), every folder, view presets,
///   motion and animation groups, guide strokes, the active layer, project, canvas, fps, background,
///   playback.
/// - `celTable` — one layer's cels, by layer id, apart from `scene` so a 1000-cel scene does not
///   rewrite its whole timeline each time an opacity slider moves.
/// - `editor` / `tools` — `EditorStateManifest` (frame, selected layer and folder, onion skin, loop,
///   view, active preset) and `SceneTools` (every tool's profile, colour, fill, text, colour panel).
///
/// **Cost.** The main thread copies value-type arrays (copy-on-write: retains, no walk) and the
/// document scalars; `Mirror`, the string building and the dedupe compare run on a utility queue, and
/// the writer's own queue does the disk. Nothing here is canvas-sized.
nonisolated enum SceneReflection {

    /// A stored property the reflection reports as a count or a marker instead of walking, named
    /// `"Type.label"`. Each is covered by the completeness test: the thing it stands for is recorded
    /// elsewhere (`Layer.cels` in `celTable`, `EditorStateManifest.tools` in `tools`).
    static let elided: Set<String> = ["Layer.cels", "EditorStateManifest.tools"]

    /// Class types that are the artist's pixels or strokes. A class-typed stored property of any other
    /// type fails `SceneRecordingLogicTests` until it is either reflected or added here with a reason.
    static let payloadClasses: Set<String> = ["RasterLayerTexture", "RasterSource", "VectorCanvas", "ThumbnailTile"]

    /// Arrays longer than this are written as `{"$count":n}` — a guide stroke's samples, a lookup table.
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
                    if let count = Mirror(reflecting: child.value).displayStyle == .collection
                        ? Mirror(reflecting: child.value).children.count : nil {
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
    var motionGroups: [MotionGroup]
    var guideStrokes: [GuideStroke]
    var animationGroups: [AnimationGroup]
    var editor: EditorStateManifest
    var tools: SceneTools
    /// The two confirmation prompts the model holds (Merge Layers?, Bake?) — what the artist was asked.
    var pendingMergeConfirmation: CanvasManager.PendingMergeConfirmation?
    var pendingBake: CanvasManager.PendingBake?

    /// Which half of the scene a change concerns, so a tool change does not walk a thousand cels.
    nonisolated enum Part: Hashable {
        /// The document, the layers and their cel tables.
        case stack
        /// The editor state and the tools.
        case editor

        static let all: Set<Part> = [.stack, .editor]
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
            ("motionGroups", .raw(SceneReflection.json(motionGroups))),
            ("animationGroups", .raw(SceneReflection.json(animationGroups))),
            ("guideStrokes", .raw(SceneReflection.json(guideStrokes))),
            ("pendingMergeConfirmation", .raw(SceneReflection.json(pendingMergeConfirmation as Any))),
            ("pendingBake", .raw(SceneReflection.json(pendingBake as Any)))
        ]
        var events = [Event(key: "scene", name: "scene", fields: scene)]
        for layer in layers {
            events.append(Event(key: "celTable:" + layer.id.uuidString, name: "celTable", fields: [
                ("layer", .str(layer.id.uuidString)),
                ("cels", .raw(SceneReflection.json(layer.cels, arrayCap: SceneReflection.celCap)))
            ]))
        }
        return events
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
            motionGroups: motionGroups, guideStrokes: guideStrokes, animationGroups: animationGroups,
            editor: state, tools: state.tools,
            pendingMergeConfirmation: pendingMergeConfirmation, pendingBake: pendingBake)
    }
}
