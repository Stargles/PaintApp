import Foundation

/// What kind of thing one `UndoHistory.Action` represents, in the artist's own words rather than
/// the function that recorded it.
///
/// **A case per action, not a `String`.** Every undo/redo registration site already carried a
/// `name`/`actionName` string (`"Merge Layers"`, `"Stroke"`, ...) — that was enough to label a step
/// for a human reading code, but it is not enough to *guarantee* one: a `String` parameter can be
/// mistyped, reused for the wrong action, or simply left off a new call site with a default, and
/// nothing catches it. Replacing that parameter's type with this enum everywhere it was threaded
/// (`CanvasManager.recordUndo`, `withStructureUndo`, `commitStructureGesture`,
/// `withInterpolationUndo`, and the handful of private `register*Undo` helpers) turns every one of
/// those old string literals into a compile error until it names a case here — which is what made
/// this file's case list a reliable inventory of every registration site in the app rather than a
/// guess at one. Adding a new mutating action and forgetting to give it a label is now a build
/// failure, not a banner that silently reads "Undid something".
///
/// `phrase` below is the other half: an exhaustive `switch` with no `default:`, so a case added
/// here without a phrase is *also* a build failure. `HistoryNoticeLogicTests` asserts every case's
/// phrase is non-empty and free of placeholder text, which is the test that would have caught a
/// missed registration site before this existed.
enum HistoryActionLabel: CaseIterable, Equatable {

    // MARK: Pixel/vector content edits

    /// A brush stroke, on a raster or vector layer. Named apart from `.erase` even though both are
    /// the same drag-a-brush gesture (`StrokeCanvasView`'s `strokeTool` is the only difference) — an
    /// artist who erased something undone as "brush stroke" would read the banner as wrong.
    case brushStroke
    case erase
    case liquify
    case shape
    case fill
    case mendAllFills
    /// The fill tool's lasso mode. Named apart from `.fill` for the same reason `.erase` is named
    /// apart from `.brushStroke`: the two are a tap and a drawn loop, and an artist who wants the
    /// loop back reads "undo fill" as the wrong thing having gone.
    case lassoFill
    case clearSelection
    /// A loop that makes the selection where none was up (TODO (187)), and the Deselect that puts it down.
    /// Apart from the two below because the banner says which way the selection just moved: an artist
    /// who pressed Undo after a Deselect and reads "undid add to selection" has the wrong picture.
    case makeSelection
    case deselect
    /// A second loop joining the selection already up, or the Subtract switch taking one away from it —
    /// TODO (182). Two cases, as `.erase` is apart from `.brushStroke`: the banner says which of the two
    /// is coming back, and an artist who added a loop and reads "undid subtract" has the wrong picture.
    case addToSelection
    case subtractFromSelection
    /// Change Colour on a selection — every stroke, fill and text object the loop caught takes the
    /// picked colour, whole. Named apart from `.fill` for the reason `.lassoFill` is: an artist who
    /// wants their old colours back reads "undo fill" as the wrong thing having gone.
    case recolorSelection
    /// BRUSH.md §2.10's apply-to-existing verb on a selection — every stroke the loop caught is
    /// re-pointed at the brush now selected. Named apart from `.recolorSelection` because the two
    /// change different things about the same strokes and an artist reaching for undo needs to see
    /// which one is coming back.
    case applyBrushToSelection
    /// The Select panel's Size slider — every stroke the loop caught takes the dragged width, as one
    /// step for the whole drag (TODO (42)). "Strokes" is in the name because size reaches only
    /// strokes; a fill or a text box in the same loop is untouched, and an artist reading "undo
    /// resize selection" would expect the loop's *extent* to change back.
    case resizeSelectionStrokes
    /// The Select panel's Opacity slider — one step for the whole drag (TODO (42)).
    case changeSelectionOpacity
    /// Baking a floating Move piece into its target cel.
    case move
    /// A Move's Puppet bend, committed — every pin dropped, dragged or removed is this one step
    /// (TODO 12, PUPPET_WARP.md §3.8).
    case puppetWarp
    /// Baking a floating Duplicate piece — distinct from `.duplicateLayer`/`.duplicateFrame`, which
    /// duplicate a different kind of thing entirely.
    case duplicatePiece
    case pasteSelection
    /// The Select panel's "To New Layer" — TODO (93): the selection leaves its layer for a new one
    /// above it, the insertion and the removal one step.
    case moveToNewLayer
    case insertImage
    /// Importing a video — VIDEO.md §2.1, its own vector layer. Distinct from `.insertImage`
    /// because it is what the history row says and a video is not a photo to the artist.
    case insertVideo
    /// Add → Import Sound — FILM_AND_SOUND.md §3.2: a sound file placed on a track of its own at the playhead.
    case importSound
    /// A sound clip dragged along its row, or an edge of it cropped — F4b, one step per drag.
    case moveSound
    case cropSound
    /// The sound clip menu's Split at Playhead and Delete.
    case splitSound
    case deleteSound
    /// The sound card's Volume and Fade sliders, one step per slider drag.
    case soundVolume
    case soundFades
    /// Actions → Stream Screen — STREAM.md §5.7, its own vector layer like a video.
    case insertStream
    /// Convert to Drawing on a stream cel — STREAM.md §2.4: the cel split at the frame and the stream on the
    /// one-frame cel swapped for a placed image of what it was showing. One step, like the video bake.
    case bakeStreamFrame
    /// The stream bar's address row — STREAM.md §5.7: the element pointed at a different laptop.
    case retargetStream
    /// Adjust Speed on a video block — VIDEO.md §2.5, which rewrites the block's length as well as
    /// the element's speed, so it is one step covering both.
    case adjustVideoSpeed
    /// Convert to Drawings on a video block — VIDEO.md §2.9 and §8 stage 8. One step however many cels
    /// the block became, exactly as `.bakePrecision` is one step however many cels it touched.
    case bakeVideoToImages
    /// Bake on an animated block — KEYFRAMES.md §2.9 and §6. One step however many drawings the
    /// animation became, for `.bakeVideoToImages`' reason.
    case bakePoseToCels
    /// Bake on an effect, flat-colour or transformation layer — TODO (131). One step however many
    /// layers and drawings it rewrote, and the layer's removal.
    case bakeLayer
    /// A whole text session baking down — **one step per session, never one per keystroke.**
    /// `UndoHistory`'s `cost` accounting was never sized for 200 entries out of one sentence, and
    /// `UITextView` supplies within-session undo for free (`ADD_TEXT.md` §2, and §5.1 for the
    /// behaviour the artist sees).
    case addText
    /// Re-opening a text object that is already on a vector layer and committing it again —
    /// retyped, restyled, moved, or emptied out (which deletes it). Distinct from `.addText` so the
    /// history reads as what the artist did; both are still one step for the whole session.
    /// `ADD_TEXT.md` stage 3.
    case editText
    /// Add → Rectangle and Add → Ellipse: a solid shape dragged out with the pen, laid down as the fill
    /// tool's own kind of object. Two cases rather than one "add shape" because the history row says what the artist
    /// asked for, as `.insertImage` and `.insertVideo` do.
    case addRectangle
    case addEllipse
    /// Add → Linear Gradient: a gradient fill dragged out as a band from the press to the lift.
    case addGradient
    /// A gradient panel session — the two colours and the direction, however many times each was
    /// changed while the panel was open. One step for the whole session, as a text session is.
    case editGradient

    // MARK: Layer/folder structure

    case addLayer
    case addVectorLayer
    case addValueLayer
    case addEffectLayer
    /// A transformation layer added (`addTransformLayer`) — TRANSFORM_LAYER.md §2 ruling 2's kind of
    /// its own. It replaced `.valueLayerTransform`, the label for a value layer flipping into or out
    /// of transform mode, which is no longer a thing a layer can do.
    case addTransformLayer
    /// A 3D layer added (`addScene3DLayer`) — the layer panel's "3D Layer" (FIGURE_3D.md §2 ruling 27).
    case addScene3DLayer
    /// A figure added into the active 3D layer — Add → Figure (FIGURE_3D.md §2 ruling 27), one step.
    case addScene3DFigure
    /// A 3D object moved, turned or mirrored with the Move tool's gizmo or Mirror (FIGURE_3D.md §5.8), one step.
    case scene3DMoveObject
    /// The shot camera made the free view (FIGURE_3D.md §5.4's Camera to View), one step.
    case scene3DCameraToView
    /// A figure posed (FIGURE_3D.md §5.3): one joint dot's drag, one joint or curl slider's, a pose or hand preset
    /// or Reset Pose — each one step.
    case scene3DPose
    /// A 3D layer's curves put on ones, twos or threes (FIGURE_3D.md §6, KEYFRAMES §2.10), one step.
    case scene3DStep
    /// A 3D layer's curve written whole from the graph band (FIGURE_3D.md §6).
    case scene3DKeys
    /// A value layer's flat colour changing (`setLayerFill`).
    case valueLayerColor
    /// A value layer's grade changing, including the live drag of one of its parameters
    /// (`setLayerEffect`, and the panel's `commitStructureGesture(label: .valueLayerEffect)`).
    case valueLayerEffect
    /// One curve on one effect parameter being written, replaced or removed
    /// (`setEffectParameterTrack`) — KEYFRAMES.md stage 2. Named apart from `.valueLayerEffect`
    /// because the two are different things to want back: that one is the grade the artist picked,
    /// this one is the animation on it, and an artist who deletes a curve by mistake reads "undo
    /// adjust layer effect" as the wrong thing having gone.
    case effectKeys
    /// One curve on one of the scalars a layer or folder owns itself being written,
    /// replaced or removed (`setTargetChannelTrack`) — `TargetChannel`, TODO (21)'s second channel
    /// kind. Apart from `.effectKeys` because they name different things: that one is an
    /// animation on the grade, this one is an animation on the layer, and an artist who deletes an
    /// opacity curve by mistake reads "undo edit effect keys" as a grade having changed.
    /// Apart from `.opacity` for `.effectKeys`' own reason — the value is what the artist
    /// picked and the curve is the animation on it.
    case opacityKeys
    /// An item's parallax share changing (`setParallaxShare`), and its keys —
    /// `TargetChannel.parallaxShare`'s two labels, TRANSFORM_LAYER.md §5.2. Two cases for
    /// `.opacity` / `.opacityKeys`' reason: the number and the animation on it are different
    /// things to want back.
    case parallaxShare
    case parallaxShareKeys
    /// A rotate layer's speed changing (`setRotateSpeed`), and its keys —
    /// `TargetChannel.rotateSpeed`'s two labels, TRANSFORM_LAYER.md §5.3.
    case rotateSpeed
    case rotateSpeedKeys
    /// A shake layer's three amplitudes changing, and their keys — `TargetChannel.shakeX`'s,
    /// `shakeY`'s and `shakeRotation`'s two labels each, TRANSFORM_LAYER.md §5.4.
    case shakeX
    case shakeXKeys
    case shakeY
    case shakeYKeys
    case shakeRotation
    case shakeRotationKeys
    /// A shake layer's period (`setShakePeriod`) — how many frames one jolt lasts — and its seed
    /// being re-rolled (`rerollShakeSeed`), §2 rulings 10 and 9. Neither is keyable, so one label
    /// each and no keys twin.
    case shakePeriod
    case shakeSeed
    /// A repeat layer's period changing (`setRepeatPeriod`), TRANSFORM_LAYER.md §5.5 — typed, not
    /// keyable, one label.
    case repeatPeriod
    /// A transform layer's mode being switched (`setTransformLayerMode`),
    /// TRANSFORM_LAYER.md §5: Move, Parallax or Rotate.
    case transformLayerMode
    /// A frame being primed with Add Keys (`CanvasManager.addKeys`) — TODO (139), KEYFRAMES.md
    /// §2.31: the bare mark, and whatever held edits the press commits. Named apart from
    /// `.effectKeys` because they are different things to want back: that one is an adjustment to
    /// an animation that already exists, this one is the press that *made* one, and an artist who
    /// pressed the button by mistake reads "undo edit effect keys" as the animation itself having
    /// been altered.
    case addKeys
    /// One frame's keys being taken off, every channel's, with the frame's priming (`removeKeys`).
    case removeKeys
    /// Every key and primed frame in a span going at once (`clearKeys(_:inFrames:)`) — the cel
    /// menu's Clear Keys. Apart from `.removeKeys` because the two undo very different amounts of
    /// work and the banner is the only thing that says which one just happened.
    case clearKeys
    /// One live take, however many channels it caught (`CanvasManager.stopRecording`) — KEYFRAMES.md
    /// §5. Apart from `.effectKeys` because a take is the animation rather than an adjustment
    /// to one, and an artist who records three seconds and presses undo is taking back a
    /// performance, not an edit.
    case recordAnimation
    case renameLayer
    case deleteLayer
    case fillReference
    /// A layer's or a folder's eye toggle.
    case toggleVisibility
    case isolateGroup
    case passThrough
    /// A layer's or a folder's blend mode.
    case blendMode
    case mixMode
    case clearEffect
    case mask
    case addFolder
    case addNode
    case deleteFolder
    case renameFolder
    /// An animation group's display name changing (`CanvasManager.renameAnimationGroup`) —
    /// KEYFRAMES.md §3.4. Named apart from `.renameLayer` because a group is not a layer and an
    /// artist reading the history has to be able to tell which of the two they renamed.
    case renameAnimationGroup
    /// **A selection joining, leaving, or changing animation group** (`setAnimationGroupOfSelection`)
    /// — TODO (21)'s membership editing, ruled 2026-09-10. One label for all three operations, which
    /// is the `.recolorSelection` precedent rather than a shortcut: the artist's question when they
    /// read the history is *which edit am I putting back*, and all three are the same edit with the
    /// destination filled in differently. Named apart from `.renameAnimationGroup` because renaming a
    /// group and moving a drawing between groups are two entirely different things to want back.
    case animationGroupMembership
    case rasterize
    /// TODO item (9): "Resize Canvas". **One step for the whole document**, whose undo is the
    /// inverse resize rather than a restoration of captured pixels — CANVAS_RESIZE.md §5 rule 10.
    /// Distinct from `.resizeFrame`, which is a *timeline* duration op: an artist who wants their
    /// canvas back would read "undo resize frame" as the wrong thing having gone.
    case resizeCanvas
    /// TODO item (14): snapping every full-precision stroke in the document back onto the
    /// quarter-pixel storage grid. One step, however many cels it touched.
    case bakePrecision
    case reorderLayer
    case reorderFolder
    case groupLayers
    case mergeLayers
    case duplicateLayer
    case opacity

    // MARK: Cel timeline

    case shuffleFrame
    case moveFrameToLayer
    case addFrame
    case duplicateFrame
    case pasteFrame
    case deleteFrame
    case extendFrame
    case clearFrame
    case splitFrame
    case moveFrame
    case resizeFrame

    // MARK: View presets

    case addView
    case switchView
    case deleteView
    case renameView

    // MARK: Interpolation (in-betweens)

    case interpolate
    case removeInterpolation
    case adjustTiming
    case eraseAtInBetween
    case drawAtInBetween
    case reproject
    case commitInterpolation
    case drawGuide
    case clearGuides

    /// The artist-facing phrase for this action, lowercase and short enough to follow "Undid "/
    /// "Redid " without sounding like a log line — see `CanvasNotice.Kind.historyUndo`/`.historyRedo`.
    ///
    /// Exhaustive, deliberately: a case added above with no arm here fails to build rather than
    /// falling through to a placeholder, which is the whole point of this type existing.
    var phrase: String {
        switch self {
        case .brushStroke: return "brush stroke"
        case .liquify: return "liquify stroke"
        case .erase: return "erase"
        case .shape: return "shape"
        case .fill: return "fill"
        case .mendAllFills: return "mend all fills"
        case .lassoFill: return "lasso fill"
        case .clearSelection: return "clear selection"
        case .makeSelection: return "make selection"
        case .deselect: return "deselect"
        case .addToSelection: return "add to selection"
        case .subtractFromSelection: return "subtract from selection"
        case .recolorSelection: return "recolour selection"
        case .applyBrushToSelection: return "apply brush to selection"
        case .resizeSelectionStrokes: return "resize strokes in selection"
        case .changeSelectionOpacity: return "change selection opacity"
        case .move: return "move"
        case .puppetWarp: return "puppet warp"
        case .pasteSelection: return "paste selection"
        case .duplicatePiece: return "duplicate"
        case .moveToNewLayer: return "move to new layer"
        case .insertImage: return "insert image"
        case .insertVideo: return "insert video"
        case .importSound: return "import sound"
        case .moveSound: return "move sound"
        case .cropSound: return "crop sound"
        case .splitSound: return "split sound"
        case .deleteSound: return "delete sound"
        case .soundVolume: return "sound volume"
        case .soundFades: return "sound fades"
        case .insertStream: return "stream screen"
        case .bakeStreamFrame: return "convert stream frame to drawing"
        case .retargetStream: return "change stream computer"
        case .adjustVideoSpeed: return "adjust video speed"
        case .bakeVideoToImages: return "convert video to drawings"
        case .bakePoseToCels: return "convert animation to drawings"
        case .bakeLayer: return "convert layer to drawings"
        case .addText: return "add text"
        case .editText: return "edit text"
        case .addRectangle: return "add rectangle"
        case .addEllipse: return "add ellipse"
        case .addGradient: return "add gradient"
        case .editGradient: return "edit gradient"

        case .addLayer: return "add layer"
        case .addVectorLayer: return "add vector layer"
        case .addValueLayer: return "add value layer"
        case .addEffectLayer: return "add effect layer"
        case .addTransformLayer: return "add transform layer"
        case .addScene3DLayer: return "add 3D layer"
        case .addScene3DFigure: return "add figure"
        case .scene3DMoveObject: return "move 3D object"
        case .scene3DCameraToView: return "camera to view"
        case .scene3DPose: return "pose figure"
        case .scene3DStep: return "change 3D step"
        case .scene3DKeys: return "edit 3D keys"
        case .valueLayerColor: return "change layer colour"
        case .valueLayerEffect: return "adjust layer effect"
        case .effectKeys: return "edit effect keys"
        case .opacityKeys: return "edit opacity keys"
        case .parallaxShare: return "change parallax share"
        case .parallaxShareKeys: return "edit parallax keys"
        case .rotateSpeed: return "change rotate speed"
        case .rotateSpeedKeys: return "edit rotate speed keys"
        case .shakeX: return "change shake x"
        case .shakeXKeys: return "edit shake x keys"
        case .shakeY: return "change shake y"
        case .shakeYKeys: return "edit shake y keys"
        case .shakeRotation: return "change rotate shake"
        case .shakeRotationKeys: return "edit rotate shake keys"
        case .shakePeriod: return "change shake speed"
        case .shakeSeed: return "re-roll shake"
        case .repeatPeriod: return "change repeat length"
        case .transformLayerMode: return "change transform mode"
        case .addKeys: return "add keys"
        case .removeKeys: return "remove keys"
        case .clearKeys: return "clear keys"
        case .recordAnimation: return "record animation"
        case .renameLayer: return "rename layer"
        case .deleteLayer: return "delete layer"
        case .fillReference: return "fill reference"
        case .toggleVisibility: return "toggle visibility"
        case .isolateGroup: return "isolate group"
        case .passThrough: return "pass through"
        case .blendMode: return "change blend mode"
        case .mixMode: return "change mix mode"
        case .clearEffect: return "clear effect"
        case .mask: return "edit mask"
        case .addFolder: return "add folder"
        case .addNode: return "add mix node"
        case .deleteFolder: return "delete folder"
        case .renameFolder: return "rename folder"
        case .renameAnimationGroup: return "rename animation group"
        case .animationGroupMembership: return "animation group change"
        case .rasterize: return "rasterize layer"
        case .resizeCanvas: return "resize canvas"
        case .bakePrecision: return "bake precision"
        case .reorderLayer: return "reorder layer"
        case .reorderFolder: return "reorder folder"
        case .groupLayers: return "group layers"
        case .mergeLayers: return "merge layers"
        case .duplicateLayer: return "duplicate layer"
        case .opacity: return "change opacity"

        case .shuffleFrame: return "reorder frame"
        case .moveFrameToLayer: return "move frame to layer"
        case .addFrame: return "add frame"
        case .duplicateFrame: return "duplicate frame"
        case .pasteFrame: return "paste frame"
        case .deleteFrame: return "delete frame"
        case .extendFrame: return "extend frame"
        case .clearFrame: return "clear frame"
        case .splitFrame: return "split frame"
        case .moveFrame: return "move frame"
        case .resizeFrame: return "resize frame"

        case .addView: return "add view"
        case .switchView: return "switch view"
        case .deleteView: return "delete view"
        case .renameView: return "rename view"

        case .interpolate: return "interpolate"
        case .removeInterpolation: return "remove interpolation"
        case .adjustTiming: return "adjust timing"
        case .eraseAtInBetween: return "erase at in-between"
        case .drawAtInBetween: return "draw at in-between"
        case .reproject: return "reproject"
        case .commitInterpolation: return "convert in-between to drawing"
        case .drawGuide: return "draw path"
        case .clearGuides: return "clear paths"
        }
    }
}
