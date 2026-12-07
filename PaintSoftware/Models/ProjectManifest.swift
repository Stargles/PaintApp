import SwiftUI

struct ProjectManifest: Codable {
    /// The current package boundary is readable without opening its cels; unreadable metadata
    /// belongs to backup recovery.
    struct GeometryVersion: Decodable {
        private enum Key: String, CodingKey { case geometryVersion }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            guard try c.decode(Int.self, forKey: .geometryVersion) == VectorCanvasData.currentGeometryVersion else {
                throw DecodingError.dataCorruptedError(forKey: .geometryVersion, in: c,
                    debugDescription: "Unsupported project geometry version")
            }
        }
    }

    var id: UUID
    var name: String
    var canvasWidth: Double
    var canvasHeight: Double
    /// Light-grey drawable margin around the artwork. Folded into canvasWidth/Height (buffers save
    /// at the full padded size); restoring it just redraws the paper inset — no resize on load.
    var canvasPadding: Double
    /// `CanvasManager.isPaddingOnTop` (TODO (133)). Absent means on — the default, and what every
    /// package written before the setting existed opens as.
    var isPaddingOnTop: Bool = true
    var fps: Int
    /// **There is no `sceneFrameCount` here and there must not be one.** It was a stored
    /// high-water mark that only ever rose, so a document carried a wrong end across save and
    /// reload with nothing on screen saying where the number came from — TODO (50). The end of the
    /// scene is `CanvasManager.contentEndFrame`, recomputed from the cels below, which are the only
    /// thing that can say where the drawing stops. A document written before this key was dropped
    /// simply loses it on load, which is the fix applying itself.
    var layers: [LayerManifest]
    var modifiedAt: Date
    var backgroundColor: CodableColor
    var isBackgroundVisible: Bool
    /// Custom (imported) brushes associated with this project. Their stamp texture files are copied
    /// into the project's own `brushes/` folder alongside the manifest — with those of every tool's
    /// selected preset (`editorState.tools.profiles`) — so a saved project stays self-contained even if
    /// the shared brush-library entry (`BrushStorage`) is later renamed or deleted, or the project moves
    /// to another device.
    var customBrushes: [Brush]
    var folders: [FolderManifest] = []
    var viewPresets: [ViewPresetManifest] = []
    /// The keyframe feature's group registry — KEYFRAMES.md §2.11. Lives in the manifest rather than
    /// beside a cel because a group spans layers; written only when non-empty, the same
    /// absence-is-the-migration idiom every field here follows.
    var animationGroups: [AnimationGroup] = []
    /// The interpolation guides (INTERPOLATION_V2 §12 R4) — document-level because each belongs to a span
    /// between two keys, which may be on several layers; written only when non-empty, as the groups are.
    var interpolationGuides: [InterpolationGuide] = []
    /// **The document's brush table** — BRUSH.md §5.4, and the file every stroke's `brush` number is
    /// redeemed against. A sidecar in the package root beside `brushes/` rather than a key here, for
    /// the reason `CelManifest` pulls per-cel vector data out: this manifest is decoded in full for
    /// every gallery tile, and §2.10 makes the table grow with every brush the artist edits and draws
    /// with. Named here rather than assumed by filename so `ProjectBackupManager.validateProject` can
    /// refuse a package whose ink has lost the only thing that says what it was drawn with.
    ///
    /// Nil for a document with no vector ink at all, which is the one case where there is nothing to
    /// redeem.
    var brushTableFileName: String? = nil
    /// **The document's sound rows** — FILM_AND_SOUND.md §2.6, F4a. Each clip names a file in the package's
    /// `audio/` folder (`ProjectPackageLayout.Role.sound`). Written only when non-empty: absent is "no sound",
    /// which is what every package written before F4a says, so none needs a repair.
    var soundTracks: [SoundTrack] = []
    /// Where the editor was — frame, layer, zoom, onion skin, loop — and the tools in the artist's hand
    /// in this scene: TODO (77), then TODO (176). Required by the current saved format.
    var editorState: EditorStateManifest

    init(id: UUID, name: String, canvasWidth: Double, canvasHeight: Double, canvasPadding: Double = 0, isPaddingOnTop: Bool = true,
         fps: Int, layers: [LayerManifest], modifiedAt: Date,
         backgroundColor: CodableColor = CodableColor(red: 1, green: 1, blue: 1, alpha: 1), isBackgroundVisible: Bool = true,
         customBrushes: [Brush] = [],
         folders: [FolderManifest] = [], viewPresets: [ViewPresetManifest] = [],
         animationGroups: [AnimationGroup] = [], interpolationGuides: [InterpolationGuide] = [],
         brushTableFileName: String? = nil, soundTracks: [SoundTrack] = [],
         editorState: EditorStateManifest = EditorStateManifest()) {
        self.id = id
        self.name = name
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.canvasPadding = canvasPadding
        self.isPaddingOnTop = isPaddingOnTop
        self.fps = fps
        self.layers = layers
        self.modifiedAt = modifiedAt
        self.backgroundColor = backgroundColor
        self.isBackgroundVisible = isBackgroundVisible
        self.customBrushes = customBrushes
        self.folders = folders
        self.viewPresets = viewPresets
        self.animationGroups = animationGroups
        self.interpolationGuides = interpolationGuides
        self.brushTableFileName = brushTableFileName
        self.soundTracks = soundTracks
        self.editorState = editorState
    }

    // The current package boundary is required. Optional current fields retain their documented
    // defaults; empty registries may be omitted by the current writer.
    init(from decoder: Decoder) throws {
        _ = try GeometryVersion(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func decodeArrayOrEmpty<Element: Decodable>(forKey key: CodingKeys,
                                                     as element: Element.Type) throws -> [Element] {
            guard container.contains(key) else { return [] }
            return try container.decode([Element].self, forKey: key)
        }
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        canvasWidth = try container.decode(Double.self, forKey: .canvasWidth)
        canvasHeight = try container.decode(Double.self, forKey: .canvasHeight)
        canvasPadding = try container.decodeIfPresent(Double.self, forKey: .canvasPadding) ?? 0
        isPaddingOnTop = try container.decodeIfPresent(Bool.self, forKey: .isPaddingOnTop) ?? true
        fps = try container.decode(Int.self, forKey: .fps)
        layers = try container.decode([LayerManifest].self, forKey: .layers)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        backgroundColor = try container.decodeIfPresent(CodableColor.self, forKey: .backgroundColor)
            ?? CodableColor(red: 1, green: 1, blue: 1, alpha: 1)
        isBackgroundVisible = try container.decodeIfPresent(Bool.self, forKey: .isBackgroundVisible) ?? true
        // Older packages may omit these nonoptional collections; present values must be arrays.
        // A JSON null is malformed metadata, not another spelling of an empty collection.
        customBrushes = try decodeArrayOrEmpty(forKey: .customBrushes, as: Brush.self)
        folders = try decodeArrayOrEmpty(forKey: .folders, as: FolderManifest.self)
        viewPresets = try decodeArrayOrEmpty(forKey: .viewPresets, as: ViewPresetManifest.self)
        animationGroups = try decodeArrayOrEmpty(forKey: .animationGroups, as: AnimationGroup.self)
        interpolationGuides = try decodeArrayOrEmpty(forKey: .interpolationGuides, as: InterpolationGuide.self)
        brushTableFileName = try container.decodeIfPresent(String.self, forKey: .brushTableFileName)
        soundTracks = try decodeArrayOrEmpty(forKey: .soundTracks, as: SoundTrack.self)
        editorState = try container.decode(EditorStateManifest.self, forKey: .editorState)
    }

    /// Written explicitly so the group registry can be *omitted* when empty — a synthesized encoder
    /// would write `"animationGroups":[]` into every manifest in the world.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(VectorCanvasData.currentGeometryVersion, forKey: .geometryVersion)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(canvasWidth, forKey: .canvasWidth)
        try container.encode(canvasHeight, forKey: .canvasHeight)
        try container.encode(canvasPadding, forKey: .canvasPadding)
        try container.encode(isPaddingOnTop, forKey: .isPaddingOnTop)
        try container.encode(fps, forKey: .fps)
        try container.encode(layers, forKey: .layers)
        try container.encode(modifiedAt, forKey: .modifiedAt)
        try container.encode(backgroundColor, forKey: .backgroundColor)
        try container.encode(isBackgroundVisible, forKey: .isBackgroundVisible)
        try container.encode(customBrushes, forKey: .customBrushes)
        try container.encode(folders, forKey: .folders)
        try container.encode(viewPresets, forKey: .viewPresets)
        if !animationGroups.isEmpty { try container.encode(animationGroups, forKey: .animationGroups) }
        if !interpolationGuides.isEmpty { try container.encode(interpolationGuides, forKey: .interpolationGuides) }
        // Absent means "this document has no vector ink", the same absence-is-the-meaning idiom every
        // optional key here follows.
        try container.encodeIfPresent(brushTableFileName, forKey: .brushTableFileName)
        if !soundTracks.isEmpty { try container.encode(soundTracks, forKey: .soundTracks) }
        try container.encode(editorState, forKey: .editorState)
    }

    private enum CodingKeys: String, CodingKey {
        case geometryVersion, id, name, canvasWidth, canvasHeight, canvasPadding, isPaddingOnTop, fps, layers,
             modifiedAt, backgroundColor, isBackgroundVisible, customBrushes, folders, viewPresets,
             animationGroups, interpolationGuides, brushTableFileName, soundTracks, editorState
    }
}

struct CodableColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    var color: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }
}

extension Color {
    /// Through `rgbaComponents`, which resolves against a fixed trait collection first — see
    /// ColorConversion.swift's header for the two bugs that reading `UIColor` directly caused.
    var codable: CodableColor {
        let c = rgbaComponents
        return CodableColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
}

struct FolderManifest: Codable {
    var id: UUID
    var name: String
    /// `LayerFolder.hasCustomName` — `LayerManifest.hasCustomName`'s twin, argued there.
    var hasCustomName: Bool = false
    var isExpanded: Bool
    var isVisible: Bool
    /// Set when this folder is nested inside another. Optional so projects saved before folders
    /// could nest still decode.
    var parentFolderID: UUID? = nil

    /// The §4.1 group properties, each defaulted to its identity so a project saved before phase 4
    /// decodes into folders that composite exactly as they did.
    var opacity: Double = 1
    var blendMode: BlendMode = .normal
    var isIsolated: Bool = true

    /// The group's own alpha mask (§6.2). Absent for every project saved before phase 6 and for
    /// every group nobody has masked, which is the same thing as far as decoding is concerned: nil
    /// means "no mask". Written only when it exists, so an unmasked document's manifest is byte-for
    /// byte what it was — unlike `opacity`, which has to be written unconditionally because the
    /// §10.3 migration reads its *absence* as a signal.
    var alphaMask: AlphaMask? = nil

    /// The folder's compositor role (§4.3) — node, or absent for an ordinary group. Absent is what
    /// every project saved before phase 8 carries and what every folder nobody has built a node out
    /// of carries, which is one meaning rather than two: see `alphaMask` above for the same argument,
    /// and `opacity` below for the one field that cannot be written this way. A third meaning — the
    /// retired `"slot"` tag — joins them at decode time; see `CompositorRole.decodeIfSupported`.
    var compositorRole: CompositorRole? = nil

    /// The folder's grade (§4.4's second wrapper, phase 9b), written only when there is one —
    /// `LayerManifest.effect` above settles the recipe (`Effect`'s persistence note), and it is
    /// `alphaMask`'s: nil is what every project saved before 9b says, so absence is the whole
    /// migration this field needs.
    var effect: Effect? = nil

    /// `LayerFolder.effectTracks` — KEYFRAMES.md §2.21's folder-scoped tracks on that grade, **written
    /// only when there are any**, keyed by `EffectParameter.id` and in absolute document frames.
    ///
    /// `LayerManifest.effectTracks` carries the whole argument for the optional-here /
    /// non-optional-in-the-model shape and for absence being the entire migration; this is that field
    /// on the other of the two grade homes, and the two must stay the same shape or a document would
    /// answer "is anything animated" differently depending on which one the artist reached for.
    var effectTracks: [String: AnimationCurve]? = nil

    /// `LayerFolder.channelTracks` — TODO (21)'s second channel kind on the folder, keyed by
    /// `TargetChannel.id`. `LayerManifest.channelTracks` carries the whole argument; the two must
    /// stay the same shape or a document would answer "is opacity animated" differently depending
    /// on which of the two homes the artist reached for.
    var channelTracks: [String: AnimationCurve]? = nil
    /// `LayerFolder.channelBaselines`, the held pre-edit values for those channels.
    var channelBaselines: [String: Double]? = nil

    /// `LayerFolder.keyframeMarks` — §2.26's marks that no channel keys, **written only when there
    /// are any**.
    /// `LayerManifest.keyframeMarks` carries the argument for the optional-here / non-optional-in-the-
    /// model shape; this is that field on the folder.
    var keyframeMarks: [Int]? = nil

    /// `LayerFolder.pendingBaselines` — the held pre-edit values, **written only when there are any**.
    /// `LayerManifest.pendingBaselines` carries the argument for persisting them at all.
    var pendingBaselines: [String: Double]? = nil

    /// **Not persisted, and derived at decode time.** True when this folder arrived without the
    /// group-property keys — which is to say it was written while `toggleFolderVisibility` still
    /// wrote through to every descendant. `ProjectStore.load` is the only reader; see the §10.3
    /// migration there for what it does with it.
    var wasSavedBeforeGroupProperties = false

    /// `LayerFolder.parallaxShare` — TRANSFORM_LAYER.md §5.2's typed share, optional on both sides:
    /// absent is *the positional default*, which is one meaning in the model and on disk.
    ///
    /// **A folder's own pose and its pose-mode scalars were keys here until TODO (71)** — `transform`,
    /// `rotateSpeed`, `shakeX`, `shakeY`, `shakeRotation` — and are not read: a folder poses nothing
    /// now, and TODO.md's standing permission (no document written so far has to survive) is what
    /// lets a document that carried them open with the keys ignored rather than migrated.
    var parallaxShare: Double? = nil

    init(id: UUID, name: String, hasCustomName: Bool = false, isExpanded: Bool, isVisible: Bool,
         parentFolderID: UUID? = nil,
         opacity: Double = 1, blendMode: BlendMode = .normal, isIsolated: Bool = true,
         alphaMask: AlphaMask? = nil, compositorRole: CompositorRole? = nil, effect: Effect? = nil,
         effectTracks: [String: AnimationCurve]? = nil,
         channelTracks: [String: AnimationCurve]? = nil,
         channelBaselines: [String: Double]? = nil,
         keyframeMarks: [Int]? = nil, pendingBaselines: [String: Double]? = nil,
         parallaxShare: Double? = nil) {
        self.id = id
        self.name = name
        self.hasCustomName = hasCustomName
        self.isExpanded = isExpanded
        self.isVisible = isVisible
        self.parentFolderID = parentFolderID
        self.opacity = opacity
        self.blendMode = blendMode
        self.isIsolated = isIsolated
        self.alphaMask = alphaMask
        self.compositorRole = compositorRole
        self.effect = effect
        self.effectTracks = effectTracks
        self.channelTracks = channelTracks
        self.channelBaselines = channelBaselines
        self.keyframeMarks = keyframeMarks
        self.pendingBaselines = pendingBaselines
        self.parallaxShare = parallaxShare
    }

    // Custom decoding for the same reason `LayerManifest` has one: a synthesized decoder demands
    // every non-optional key, so a property's default value is not a fallback for a missing one.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        hasCustomName = try container.decodeIfPresent(Bool.self, forKey: .hasCustomName) ?? false
        isExpanded = try container.decode(Bool.self, forKey: .isExpanded)
        isVisible = try container.decode(Bool.self, forKey: .isVisible)
        parentFolderID = try container.decodeIfPresent(UUID.self, forKey: .parentFolderID)
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        blendMode = try container.decodeIfPresent(BlendMode.self, forKey: .blendMode) ?? .normal
        isIsolated = try container.decodeIfPresent(Bool.self, forKey: .isIsolated) ?? true
        alphaMask = try container.decodeIfPresent(AlphaMask.self, forKey: .alphaMask)
        // Absent roles and recognized retired slots are ordinary folders. Malformed current role
        // payloads fail the manifest read so the existing damaged-package recovery can preserve it.
        compositorRole = try CompositorRole.decodeIfSupported(from: container, forKey: .compositorRole)
        effect = try container.decodeIfPresent(Effect.self, forKey: .effect)
        effectTracks = try container.decodeIfPresent([String: AnimationCurve].self, forKey: .effectTracks)
        channelTracks = try container.decodeIfPresent([String: AnimationCurve].self, forKey: .channelTracks)
        channelBaselines = try container.decodeIfPresent([String: Double].self, forKey: .channelBaselines)
        keyframeMarks = try container.decodeIfPresent([Int].self, forKey: .keyframeMarks)
        pendingBaselines = try container.decodeIfPresent([String: Double].self, forKey: .pendingBaselines)
        parallaxShare = try container.decodeIfPresent(Double.self, forKey: .parallaxShare)
        // `opacity` stands in for the whole group-property set, so **it must keep being written
        // unconditionally**. Omitting it when it happens to be 1 — the trick `ProjectManifest.encode`
        // plays with the interpolation registries — would make every untouched folder in every
        // future save look pre-phase-4 and re-arm a one-time migration.
        wasSavedBeforeGroupProperties = !container.contains(.opacity)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, hasCustomName, isExpanded, isVisible, parentFolderID, opacity, blendMode
        case isIsolated, alphaMask, compositorRole, effect, effectTracks
        case channelTracks, channelBaselines
        case keyframeMarks, pendingBaselines, parallaxShare
    }
}

struct ViewPresetManifest: Codable {
    var id: UUID
    var name: String
    /// UUID string -> isVisible, because JSON dictionaries require String keys.
    var layerVisibility: [String: Bool]
    /// Folder UUID string -> isVisible. Defaults to empty so presets saved before folders had
    /// their own visibility snapshot still decode.
    var folderVisibility: [String: Bool] = [:]
}

struct LayerManifest: Codable {
    var id: UUID
    var name: String
    /// `Layer.hasCustomName` — **persisted, and that is the whole reason the field is worth having.**
    /// A name the artist chose that survived a save and then started being auto-clobbered after the
    /// reload would be worse than never renaming at all: the loss would arrive later, detached from
    /// anything they did. Absent decodes to false, which is what every project saved before this key
    /// says and what a layer nobody has renamed says — one meaning, `alphaMask`'s argument.
    var hasCustomName: Bool = false
    var opacity: Double
    var isVisible: Bool
    /// Mirrors `Layer.kind` (raster/vector/value/transform). Persisted (defaulting missing values to `.raster`)
    /// so *added* layer kinds need no migration of already-saved projects — which is exactly what
    /// `.value` needed on arrival, since no document written before it contains the string and every
    /// one of them still decodes to the raster layer it was.
    ///
    /// A **removed** kind is the other half of that bargain and does need one: documents already
    /// contain the retired `"compositing"` string. `LayerKind.decodeMigratingEffectLayers`, used
    /// below, is the whole of it.
    var kind: LayerKind
    /// The folder this layer belongs to, if any. Stored as a UUID string for forward compat.
    var parentFolderID: String? = nil
    /// Defaulted like `kind`, so a project saved before layers could blend loads as all-normal.
    var blendMode: BlendMode = .normal
    /// The layer's alpha mask (§6.2), written only when there is one — see `FolderManifest.alphaMask`
    /// for why absence is the whole migration this field needs.
    var alphaMask: AlphaMask? = nil
    /// A `.value` layer's grade — §4.4's effect mode — written only when there is one. `Effect`'s
    /// persistence note settles the recipe, and it is `alphaMask`'s: nil is what every project saved
    /// before effects existed says, so absence is the whole migration this field needs.
    ///
    /// **Unchanged by the retirement of the `.compositing` kind, and that is what makes that
    /// migration one line.** An effect layer's grade was always written here, decoded here
    /// unconditionally by `init(from:)` below regardless of `kind`, and non-nil on a `.value` layer
    /// now *means* effect mode — so remapping the kind string is the only thing left to do.
    var effect: Effect? = nil
    /// `Layer.effectTracks` — KEYFRAMES.md §3.5's layer-scoped tracks, **written only when there are
    /// any**, keyed by `EffectParameter.id` and in absolute document frames.
    ///
    /// Optional here where the model's is a plain (possibly empty) dictionary, and the two shapes are
    /// answering different questions. In the model "no tracks" and "an empty dictionary of tracks" are
    /// the same state and there is no third one to distinguish, so a non-optional field with an empty
    /// default keeps every `Layer(...)` call site unchanged. On disk the question is whether to write
    /// a key at all: §3.5's idiom is that the format is versioned **by field presence**, so a document
    /// with nothing animated must be byte-for-byte the manifest it was before this key existed, and
    /// `{"effectTracks":{}}` would not be. `ProjectStore` maps empty to nil on the way out and the
    /// synthesized encoder then omits it, exactly as `alphaMask`, `effect` and `fill` are omitted.
    ///
    /// Absence is the whole migration this field needs, in both directions: it is what every project
    /// saved before keyframes says, and an older build reading a manifest that *does* carry it ignores
    /// the unknown key and opens the document with its grades static.
    var effectTracks: [String: AnimationCurve]? = nil
    /// `Layer.channelTracks` — TODO (21)'s second channel kind, keyed by `TargetChannel.id` and in
    /// absolute document frames, **written only when there are any**.
    ///
    /// `effectTracks` above carries the whole argument for the optional-here /
    /// non-optional-in-the-model shape and for absence being the entire migration. **Its closing
    /// sentence is what decided this to be a key of its own rather than more entries in
    /// `effectTracks`**: an older build ignores an unknown key and opens the document with opacity
    /// static, which is the graceful half. Had these curves ridden `effectTracks`, that build would
    /// have found ids no `EffectParameter` claims — counted their keys into §2.28's union and drawn
    /// keyframe diamonds for a channel it cannot render, then destroyed them at the next grade
    /// change through `Effect.tracksAddressed(by:from:)`.
    var channelTracks: [String: AnimationCurve]? = nil
    /// `Layer.channelBaselines` — the held pre-edit value for those channels, **written only when
    /// there are any**. `pendingBaselines` carries the argument for persisting an authoring
    /// transient at all; this is that field for the channels the grade's writers do not prune.
    var channelBaselines: [String: Double]? = nil
    /// `Layer.keyframeMarks` — §2.26's keyframe marks no channel keys, in absolute document frames, **written only
    /// when there are any**.
    ///
    /// Optional here and non-optional in the model for `effectTracks`' reason above, which applies
    /// word for word: "no marks" and "an empty array of marks" are one state in the model and there is
    /// no third, while on disk the question is whether to write a key at all — and §3.5's idiom is that
    /// the format is versioned by field presence, so a document nobody has keyframed must stay
    /// byte-for-byte the manifest it was.
    var keyframeMarks: [Int]? = nil
    /// `Layer.pendingBaselines` — the pre-edit value each channel is holding, **written only when
    /// there are any**.
    ///
    /// **Why an authoring transient is on disk at all.** It is the state between keyframe A and
    /// keyframe B, and that gap can span a save: an artist who marks A, moves a slider, and closes the
    /// document would come back with the old value gone, so placing B would write two identical keys
    /// and produce no animation — a wrong result with nothing on screen to explain it. `effectTracks`'
    /// field-presence rule covers the cost: a document in no such gap writes no key.
    var pendingBaselines: [String: Double]? = nil
    /// A `.value` layer's flat colour (§4.5), written only when there is one — `ValueFill`'s
    /// persistence note settles the recipe, and it is `effect`'s and `alphaMask`'s: nil is what every
    /// project saved before value layers existed says, so absence is the whole migration this field
    /// needs.
    var fill: ValueFill? = nil
    /// `Layer.fillReferenceOverride` (§6.6), written only when the artist has actually answered.
    /// Absence is the whole point rather than a gap: it is what "follow the default" *is*, so every
    /// project saved before this key — where fill reference was derived from visibility at load —
    /// decodes to exactly the behaviour it had.
    var fillReferenceOverride: Bool? = nil
    /// `Layer.transform` — KEYFRAMES.md §4.4's transformation layer, **written only when there is
    /// one**. `effect`'s recipe one field up. Since 2026-09-11 it is the payload of `kind ==
    /// .transform` rather than a mode of `.value`, and a manifest that still says `"value"` beside it
    /// is read as `.transform` by `init(from:)` below — `LayerKind.migratingTransformModeValueLayers`.
    var transform: LayerPose? = nil
    /// `Layer.scene3D` — the 3D layer's numbers (FIGURE_3D.md §2 ruling 13), **written only on a 3D layer**: the
    /// synthesized encoder skips a nil, so a manifest without a 3D layer is byte-for-byte what it was. A `"scene3D"`
    /// kind without it does not decode — `init(from:)` throws rather than read a 3D layer as empty.
    var scene3D: Scene3DLayer? = nil
    /// `Layer.rotateSpeed` — TRANSFORM_LAYER.md §5.3's degrees per frame, **written only when
    /// non-zero**. Absent decodes to 0, which is what every document written before the modes says
    /// and what every layer that is not a Rotate transform layer says — one meaning.
    var rotateSpeed: Double? = nil
    /// `Layer.parallaxShare` — §5.2's typed share, optional on both sides: absent is *the positional
    /// default*, which is the one meaning nil has in the model, so there is no empty-to-absent line.
    var parallaxShare: Double? = nil
    /// `Layer.shakeX` / `shakeY` / `shakeRotation` — §5.4's three amplitudes, **written only when
    /// non-zero**, `rotateSpeed`'s rule. The shake's seed and period ride inside `transform`.
    var shakeX: Double? = nil
    var shakeY: Double? = nil
    var shakeRotation: Double? = nil
    var cels: [CelManifest]

    init(id: UUID, name: String, hasCustomName: Bool = false, opacity: Double, isVisible: Bool,
         kind: LayerKind = .raster,
         parentFolderID: String? = nil, blendMode: BlendMode = .normal,
         alphaMask: AlphaMask? = nil, effect: Effect? = nil,
         effectTracks: [String: AnimationCurve]? = nil,
         channelTracks: [String: AnimationCurve]? = nil,
         channelBaselines: [String: Double]? = nil,
         keyframeMarks: [Int]? = nil, pendingBaselines: [String: Double]? = nil,
         fill: ValueFill? = nil,
         fillReferenceOverride: Bool? = nil, transform: LayerPose? = nil, scene3D: Scene3DLayer? = nil,
         rotateSpeed: Double? = nil, parallaxShare: Double? = nil,
         shakeX: Double? = nil, shakeY: Double? = nil, shakeRotation: Double? = nil,
         cels: [CelManifest]) {
        self.id = id
        self.name = name
        self.hasCustomName = hasCustomName
        self.opacity = opacity
        self.isVisible = isVisible
        self.kind = kind
        self.parentFolderID = parentFolderID
        self.blendMode = blendMode
        self.alphaMask = alphaMask
        self.effect = effect
        self.effectTracks = effectTracks
        self.channelTracks = channelTracks
        self.channelBaselines = channelBaselines
        self.keyframeMarks = keyframeMarks
        self.pendingBaselines = pendingBaselines
        self.fill = fill
        self.fillReferenceOverride = fillReferenceOverride
        self.transform = transform
        self.scene3D = scene3D
        self.rotateSpeed = rotateSpeed
        self.parallaxShare = parallaxShare
        self.shakeX = shakeX
        self.shakeY = shakeY
        self.shakeRotation = shakeRotation
        self.cels = cels
    }

    // Custom decoding so projects saved before `kind` existed still load: a missing key just means
    // "saved before layer kinds existed", i.e. an ordinary raster layer.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        hasCustomName = try container.decodeIfPresent(Bool.self, forKey: .hasCustomName) ?? false
        opacity = try container.decode(Double.self, forKey: .opacity)
        isVisible = try container.decode(Bool.self, forKey: .isVisible)
        // Not `decodeIfPresent(LayerKind.self, …)`: that substitutes `.raster` only for an *absent*
        // key and throws on the retired `"compositing"` one, taking the whole project down with it.
        // See `LayerKind.decodeMigratingEffectLayers`, which carries the argument.
        kind = try LayerKind.decodeMigratingEffectLayers(from: container, forKey: .kind) ?? .raster
        cels = try container.decode([CelManifest].self, forKey: .cels)
        parentFolderID = try container.decodeIfPresent(String.self, forKey: .parentFolderID)
        blendMode = try container.decodeIfPresent(BlendMode.self, forKey: .blendMode) ?? .normal
        alphaMask = try container.decodeIfPresent(AlphaMask.self, forKey: .alphaMask)
        effect = try container.decodeIfPresent(Effect.self, forKey: .effect)
        effectTracks = try container.decodeIfPresent([String: AnimationCurve].self, forKey: .effectTracks)
        channelTracks = try container.decodeIfPresent([String: AnimationCurve].self, forKey: .channelTracks)
        channelBaselines = try container.decodeIfPresent([String: Double].self, forKey: .channelBaselines)
        keyframeMarks = try container.decodeIfPresent([Int].self, forKey: .keyframeMarks)
        pendingBaselines = try container.decodeIfPresent([String: Double].self, forKey: .pendingBaselines)
        fill = try container.decodeIfPresent(ValueFill.self, forKey: .fill)
        fillReferenceOverride = try container.decodeIfPresent(Bool.self, forKey: .fillReferenceOverride)
        transform = try container.decodeIfPresent(LayerPose.self, forKey: .transform)
        scene3D = try container.decodeIfPresent(Scene3DLayer.self, forKey: .scene3D)
        // A 3D layer is its scene: one without it is a damaged manifest, failed loudly (AGENTS: never read as empty).
        if kind == .scene3D, scene3D == nil {
            throw DecodingError.dataCorruptedError(forKey: .scene3D, in: container,
                                                   debugDescription: "A 3D layer without its scene")
        }
        rotateSpeed = try container.decodeIfPresent(Double.self, forKey: .rotateSpeed)
        parallaxShare = try container.decodeIfPresent(Double.self, forKey: .parallaxShare)
        shakeX = try container.decodeIfPresent(Double.self, forKey: .shakeX)
        shakeY = try container.decodeIfPresent(Double.self, forKey: .shakeY)
        shakeRotation = try container.decodeIfPresent(Double.self, forKey: .shakeRotation)
        // **The transform-layer migration, TRANSFORM_LAYER.md §2 ruling 2** — the one place a document
        // written while a transformation layer was a *mode* of `.value` is read as the kind it is now.
        // `LayerKind.migratingTransformModeValueLayers` carries the argument; what is done here beside
        // it is to leave the migrated layer with exactly the payload its kind reads: a transform layer
        // holds no fill, and a value layer that kept its grade holds no pose.
        let migrated = LayerKind.migratingTransformModeValueLayers(kind, effect: effect, transform: transform)
        if migrated == .transform {
            kind = .transform
            fill = nil
        } else if kind == .value, transform != nil {
            transform = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, hasCustomName, opacity, isVisible, kind, parentFolderID, blendMode, alphaMask
        case effect, effectTracks, channelTracks, channelBaselines
        case keyframeMarks, pendingBaselines, fill, fillReferenceOverride
        case transform, scene3D, rotateSpeed, parallaxShare, shakeX, shakeY, shakeRotation, cels
    }
}

struct CelManifest: Codable {
    var id: UUID
    var startFrame: Int
    var frameCount: Int
    /// PNG file holding this cel's live-stroke raster (`Cel.raster`, native canvas resolution).
    /// Projects from the previous PencilKit engine have no `rasterFileName` key and fail to decode
    /// gracefully (skipped in the gallery list) rather than crash.
    var rasterFileName: String
    /// `true` when no raster PNG was written because the cel's `RasterLayerTexture` held no backing
    /// bitmap at all — see `RasterLayerTexture.hasContent`. The overwhelmingly common case on a
    /// vector document, where every cel's raster tier is untouched and the PNG is a canvas-sized
    /// image of nothing (73,558 bytes and a 16 MiB `CGContext` on load, per cel, measured on the
    /// owner's own 2048² project).
    ///
    /// **`rasterFileName` still carries the name the file *would* have had, and that is deliberate
    /// rather than sloppy.** Making it optional would change how the app treats packages from the
    /// previous PencilKit engine: they have no `rasterFileName` key, the non-optional field is what
    /// makes their manifests fail to decode, and failing to decode is what makes the gallery skip
    /// them instead of opening them as blank documents. That behaviour is documented above and is not
    /// this key's business to retire. Keeping the name also means the file's identity is unchanged if
    /// the cel is ever drawn into and saved again.
    ///
    /// **An older build reading a package that sets this still opens it correctly.** `Decodable`
    /// ignores keys it does not know, so the old build decodes the manifest, looks for the named
    /// raster PNG, does not find it, and falls through `decodeCel`'s existing
    /// `?? .empty(size: canvasSize)` — which is exactly the blank texture the new build would have
    /// built. (`ProjectBackupManager.validateProject` on that older build would report the package
    /// damaged; there is no forward-compatibility story for the validator, and none is claimed.)
    var rasterOmitted: Bool? = nil
    /// Raster content baked into this cel by a select/move/fill/clear operation (`Cel.bakedImage`).
    var bakedImageFileName: String? = nil
    /// JSON file holding this cel's vector content (`Cel.vector` → `VectorCanvasData`) for
    /// `.vector` layers. Optional so raster-only and pre-vector saves load unchanged.
    var vectorFileName: String? = nil
    /// JSON file holding this cel's `InterpolationRecipe`, when it has one. Its own file rather
    /// than inline in the manifest because a recipe carries its local edits (strokes, unbounded in
    /// size) and `manifest.json` is read in full for every gallery tile.
    var interpolationFileName: String? = nil
    /// JSON file holding this cel's pose channels (`Cel.transformTracks` and
    /// `Cel.pendingPoseBaselines`), when it has any — KEYFRAMES.md §3.5.
    ///
    /// **Its own sidecar for `interpolationFileName`'s reason verbatim**: a pose track is unbounded
    /// (a recorded shake is dozens of keys a channel, and a channel per group), and `manifest.json`
    /// is read in full for every gallery tile. A missing or unreadable sidecar costs the *animation*,
    /// not the drawing — the cel loads with its ink where it stores it.
    ///
    /// **In `ProjectBackupManager.ManifestSkeleton.Cel` from day one**, unlike
    /// `interpolationFileName`, which §3.5 records as a real existing gap: a cel whose recipe sidecar
    /// is missing still validates and the atomic save proceeds. Not inheriting that is the whole of
    /// what "add it to the validator on day one" asks.
    var animationFileName: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id, startFrame, frameCount, rasterFileName, rasterOmitted
        case bakedImageFileName, vectorFileName, interpolationFileName, animationFileName
    }
}

extension CelManifest {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        startFrame = try c.decode(Int.self, forKey: .startFrame)
        frameCount = try c.decode(Int.self, forKey: .frameCount)
        guard Cel.checkedEndFrame(startFrame: startFrame, frameCount: frameCount) != nil else {
            throw DecodingError.dataCorruptedError(forKey: .frameCount, in: c,
                debugDescription: "A cel requires a positive duration and a representable exclusive end frame.")
        }
        rasterFileName = try c.decode(String.self, forKey: .rasterFileName)
        rasterOmitted = try c.decodeIfPresent(Bool.self, forKey: .rasterOmitted)
        bakedImageFileName = try c.decodeIfPresent(String.self, forKey: .bakedImageFileName)
        vectorFileName = try c.decodeIfPresent(String.self, forKey: .vectorFileName)
        interpolationFileName = try c.decodeIfPresent(String.self, forKey: .interpolationFileName)
        animationFileName = try c.decodeIfPresent(String.self, forKey: .animationFileName)
    }
}
