import XCTest
import UIKit
import CoreGraphics

/// Pure-logic tests for **the way an artist reaches the transformation layer** — since 2026-09-11 a
/// kind of its own with its own `+` entry (TRANSFORM_LAYER.md §2 ruling 2, `addTransformLayer`),
/// and §4.4's *"a writer that commits a Move box into `LayerPose.pose` / keys the track"*.
///
/// `TransformLayerLogicTests` beside this one pins what a container pose *does* once it is there —
/// scope, the three cache keys, which tier moves in which currency. This one pins how it gets there,
/// and every assertion is written against the accessor the render path actually reads
/// (`Layer.layerTransform`, `CanvasManager.layerPoses(atFrame:)`) rather than against
/// `Layer.transform`, because that field is inert on a layer that is not `.transform` and a table
/// written against it is the forty-rows-that-set-nothing trap one payload over.
///
/// Five things are pinned, ordered by how expensive each is to discover later.
///
/// 1. **The kind**: a transform layer arrives posing, at rest, and nothing a value layer's setters
///    write can reach it.
/// 2. **The Move box's commit**, through all four of `KeyframeControl.write`'s live arms, including
///    that the stored base is written on every one of them — which is where a container pose differs
///    from a cel's and is the easiest thing here to get backwards.
/// 3. **§2.28's biconditional at the two funnels a container pose reaches**, both of which were blind
///    to it before this pass: Remove Keys took the mark and left the key, and placing a keyframe
///    let an animated container drift straight through it.
/// 4. **Undo**, because the preview writes the document on every tick of the drag and the step the
///    commit records has to restore the pose the drag *started* from.
/// 5. **The span** — TRANSFORM_LAYER.md §2 ruling 1: the bar means "only here", so the box is
///    refused with a notice at a frame the bar does not cover, the render poses nothing there, and a
///    new layer's bar reaches the scene's end so that a layer made early still works late.
///
/// `@MainActor` because `ProjectStore.save`/`load` are.
@MainActor
final class TransformLayerEntryLogicTests: XCTestCase {

    private var size: CGSize { CanvasFixture.canvasSize }
    private var canvasBox: CGRect { CGRect(origin: .zero, size: CanvasFixture.canvasSize) }
    private var canvasCentre: CGPoint { CGPoint(x: canvasBox.midX, y: canvasBox.midY) }

    // MARK: - Fixtures

    /// The stack `TransformLayerLogicTests` uses, built the same way and for its reason: `mover` has
    /// one entry beneath it inside its own container, one above it, one beneath it in an *outer*
    /// container and one that is neither, so every wrong scope rule picks up at least one of them.
    ///
    /// **The pose is not assigned here.** That is the difference from that file's fixture and the
    /// point of this one: `mover` is created through the artist's own entry — `addTransformLayer`,
    /// the `+` menu's "Transform Layer" — and arrives resting, so every pose a test reads was put
    /// there by the Move box.
    private struct Stack {
        let manager: CanvasManager
        let folder: UUID
        let floor: Int, inner: Int, mover: Int, above: Int, outside: Int
        var moverID: UUID { manager.layers[mover].id }
    }

    private func makeStack() throws -> Stack {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addVectorLayer(name: "floor")
        manager.addVectorLayer(name: "inner")
        manager.addTransformLayer(name: "mover")
        manager.addVectorLayer(name: "above")
        manager.addVectorLayer(name: "outside")
        XCTAssertEqual(manager.layers.map(\.name), ["floor", "inner", "mover", "above", "outside"],
                       "The fixture's own premise: layers are created bottom to top")
        let ids = manager.layers.map(\.id)
        let folder = try XCTUnwrap(manager.addFolder(name: "F"))
        for name in ["inner", "mover", "above"] {
            guard let at = manager.layers.firstIndex(where: { $0.name == name }) else { continue }
            manager.layers[at].parentFolderID = folder
        }
        func index(_ id: UUID) -> Int { manager.layers.firstIndex { $0.id == id } ?? -1 }
        return Stack(manager: manager, folder: folder,
                     floor: index(ids[0]), inner: index(ids[1]), mover: index(ids[2]),
                     above: index(ids[3]), outside: index(ids[4]))
    }

    /// A bare transform layer on its own, active, for the tests that only care about the payload —
    /// the two calls the `+` menu's entry makes, in the order it makes them.
    ///
    /// **Created with no name**, unlike `makeStack`'s, and that is load-bearing rather than tidy:
    /// `addTransformLayer(name:)` sets `hasCustomName` from whether a name was passed, so a naming
    /// assertion over a named fixture would measure the suppression rather than the default.
    private func makeTransformLayer() -> CanvasManager {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addTransformLayer()
        manager.currentLayerIndex = manager.layers.count - 1
        return manager
    }

    /// A bare value layer on its own, active — the layer that is *not* a transform layer, for the
    /// tests about what refuses on one.
    private func makeValueLayer() -> CanvasManager {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addValueLayer()
        manager.currentLayerIndex = manager.layers.count - 1
        return manager
    }

    /// **One Move box gesture, end to end**: raise it on the current layer, drag it by `delta`, let
    /// go. The three calls the canvas makes, in the order it makes them.
    @discardableResult
    private func moveBox(_ manager: CanvasManager, by delta: CGVector,
                         scale: CGFloat = 1) -> Bool {
        guard manager.beginContainerPoseMove() else { return false }
        manager.updateFloatingPose(
            transform: FloatingTransform(position: CGPoint(x: canvasCentre.x + delta.dx,
                                                           y: canvasCentre.y + delta.dy),
                                         scaleX: scale, scaleY: scale, rotation: 0),
            distortQuad: nil)
        return manager.commitFloatingPieceIfNeeded()
    }

    /// **A folder raises no container box** — TODO (71): a folder poses nothing, and its Move is the
    /// Move tool over its contents (`beginVectorFolderMove`, pinned in `FolderMoveLogicTests`). This
    /// is the model saying so where a caller could still ask through the general address.
    func testAFolderRaisesNoContainerPoseBox() throws {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addVectorLayer(name: "ink")
        let folder = try XCTUnwrap(manager.addFolder(name: "F"))
        XCTAssertNil(manager.containerPose(of: .folder(id: folder)), "A folder poses nothing")
        XCTAssertFalse(manager.beginContainerPoseMove(for: .folder(id: folder)))
        XCTAssertNil(manager.floatingPiece, "…and nothing came up")
    }

    // MARK: - The kind (TRANSFORM_LAYER.md §2 ruling 2)

    /// **Adding the layer reaches the accessor the renderer asks, not merely the field.**
    ///
    /// `Layer.layerTransform` is `kind == .transform ? transform : nil`, so a constructor that stored
    /// the pose on the wrong kind would set a field nothing reads — which is exactly the shape that
    /// made forty rows of an effect table measure nothing. The answers are asserted together because
    /// they are one question: what is this layer. Watched failing with `kind: .value` in
    /// `addTransformLayer`'s `Layer(...)` (`layerTransform` nil, `valueFill` nil, name right — a layer
    /// that is nothing at all).
    func testAddingATransformLayerMakesItPoseThroughTheAccessorTheRenderReads() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        XCTAssertEqual(manager.layers[at].kind, .transform)
        XCTAssertNotNil(manager.layers[at].layerTransform, "It arrives posing — at rest, but posing")
        XCTAssertEqual(manager.layers[at].layerTransform?.pose, manager.restingContainerPose?.pose)
        XCTAssertNil(manager.layers[at].layerEffect)
        XCTAssertNil(manager.layers[at].valueFill,
                     "Not a flat colour and not a grade — the kind is the whole answer, and the panel "
                     + "and the renderer read the same one")
        XCTAssertTrue(manager.layers[at].name.hasPrefix("Transform "),
                      "The row an artist reads their stack on has to say what the layer is")
        XCTAssertFalse(manager.layers[at].hasCustomName, "…and it is the model's name, not theirs")
        XCTAssertTrue(manager.layers[at].hasNoDrawingSurface)
        XCTAssertEqual(manager.layers[at].cels.count, 1, "One blank cel, like every pixel-less layer")
    }

    /// **A pose on a layer that is not `.transform` is not read**, which is `layerEffect`'s kind
    /// clause one payload over: a raster or value layer carrying the field poses nothing, so nothing
    /// a kind change or a hand-edited manifest leaves behind can silently move the stack.
    func testAPoseOnALayerThatIsNotATransformLayerIsNotRead() {
        for kind in [LayerKind.raster, .vector, .value] {
            let manager = CanvasManager()
            manager.canvasSize = size
            manager.addLayer(name: "paint")
            let at = manager.layers.count - 1
            manager.layers[at].kind = kind
            manager.layers[at].transform = manager.restingContainerPose
            XCTAssertNil(manager.layers[at].layerTransform, "a pose on a \(kind) layer is inert storage")
            XCTAssertTrue(manager.layerPoses(atFrame: 0).isEmpty, "…and reaches no leaf")
        }
    }

    /// **A value layer's setters refuse a transform layer**, `setLayerEffect`'s own rule for the wrong
    /// kind reached from the new kind's side. There is no mode to flip: a grade, a fill or a blend
    /// written here would be a value the render never reads (the leaf is elided, its mode pinned),
    /// with a tick beside it in a panel that does not offer the control. Watched failing with the
    /// `kind != .transform` guard removed from `setLayerBlendMode` (the mode was written).
    func testAValueLayersSettersRefuseATransformLayerAndWriteNothing() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let before = manager.layers[at]
        let steps = manager.history.undoStack.count

        manager.setLayerEffect(layerIndex: at, to: .blur(Effect.Blur()))
        manager.setLayerFill(layerIndex: at, to: ValueFill(color: PaletteColor(hex: "ff0000")))
        manager.setLayerBlendMode(layerIndex: at, to: .multiply)

        XCTAssertNil(manager.layers[at].effect, "No grade")
        XCTAssertNil(manager.layers[at].fill, "No fill")
        XCTAssertEqual(manager.layers[at].blendMode, .normal, "No mode — the render pins it anyway")
        XCTAssertEqual(manager.layers[at].transform, before.transform, "…and the pose is untouched")
        XCTAssertEqual(manager.layers[at].name, before.name)
        XCTAssertEqual(manager.history.undoStack.count, steps, "Nothing was written, so no step was recorded")
    }

    // MARK: - The Move box (§4.4, §2.5)

    /// **The whole feature in one assertion: create a transformation layer, drag its box, and the
    /// leaves beneath it inside its own container move — and nothing else does.**
    ///
    /// §4.4: *"A pose applied at rasterisation has no buffer to be bounded by, so the scope must be
    /// computed structurally… get it wrong and the pose silently leaves its folder with nothing
    /// downstream to stop it."* The four layers that must not move are four different wrong rules:
    /// `above` is "everything in the folder", `floor` is "everything beneath it anywhere", `outside`
    /// is "everything in the document", and `mover` itself holds no pixels to pose.
    ///
    /// **Driven through the artist's own path**, which is what distinguishes this from
    /// `TransformLayerLogicTests`' scope test: the pose is not assigned, it is committed by the box.
    /// A writer that put the pose on the wrong layer, or wrote a field the accessor does not read,
    /// goes red here and nowhere else.
    func testAMoveBoxOnATransformationLayerPosesItsContainerAndNothingOutsideIt() throws {
        let stack = try makeStack()
        stack.manager.currentLayerIndex = stack.mover
        XCTAssertTrue(stack.manager.layerPoses(atFrame: 0).isEmpty,
                      "A transformation layer nobody has moved costs the document nothing")

        XCTAssertTrue(moveBox(stack.manager, by: CGVector(dx: 12, dy: 0)))

        let poses = stack.manager.layerPoses(atFrame: 0)
        XCTAssertEqual(Set(poses.keys), [stack.inner],
                       "Everything beneath it inside its own container, and only that")
        let map = try XCTUnwrap(poses[stack.inner]?.affine)
        XCTAssertEqual(Double(map.tx), 12, accuracy: 1e-9)
        XCTAssertEqual(Double(map.ty), 0, accuracy: 1e-9)
    }

    /// **A second Move composes onto the first rather than replacing it.**
    ///
    /// The box lifts at rest every time — `FloatingTransform` cannot express a skew, so seeding it
    /// from an existing pose would mean writing `distortQuad`, which every other path treats as a
    /// live gesture's projective residue. So the delta has to be composed onto the pose the gesture
    /// found, and `CanvasManager.boxNudge` is what carries it.
    ///
    /// If this went red the second drag would throw the first away, which is the "content teleports
    /// back" shape the rest of this file's Move paths are shaped to avoid.
    func testASecondMoveComposesOntoTheFirst() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1

        moveBox(manager, by: CGVector(dx: 10, dy: 0))
        moveBox(manager, by: CGVector(dx: 0, dy: 7))

        let map = manager.layers[at].layerTransform?.pose.affine ?? .identity
        XCTAssertEqual(Double(map.tx), 10, accuracy: 1e-9)
        XCTAssertEqual(Double(map.ty), 7, accuracy: 1e-9)
    }

    /// **A box let go where it was picked up writes nothing, including no undo step.**
    ///
    /// The raster arm's behaviour reached by comparing poses rather than pixels. Without it, tapping
    /// Move twice on a transformation layer would cost the artist a press of Undo that puts nothing
    /// back.
    func testAMoveThatEndedWhereItBeganRecordsNothing() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let before = manager.layers[at].transform
        let undoWas = manager.canUndo

        XCTAssertTrue(manager.beginContainerPoseMove())
        XCTAssertTrue(manager.commitFloatingPieceIfNeeded())
        manager.settleMove()

        XCTAssertEqual(manager.layers[at].transform, before)
        XCTAssertEqual(manager.canUndo, undoWas, "No step for a gesture that changed nothing")
    }

    /// **Undo after a Move puts the pose back where the drag found it — not where it left it.**
    ///
    /// `commitContainerPose` reads the *stored* pose to take its undo baseline from, so a preview that
    /// wrote `Layer.transform` on every tick would make the baseline the drag, and one press of Undo
    /// would leave the drawing exactly where the artist had just dragged it. The preview is held off the
    /// document since TODO (164); this pins that nothing reaches the baseline either way.
    ///
    /// If this went red, Undo would appear not to work on this layer alone.
    func testUndoAfterAMovePutsThePoseBackWhereTheDragFoundIt() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        moveBox(manager, by: CGVector(dx: 10, dy: 0))
        let afterFirst = manager.layers[at].transform

        moveBox(manager, by: CGVector(dx: 25, dy: 0))
        XCTAssertNotEqual(manager.layers[at].transform, afterFirst, "The premise: the second move landed")

        manager.undo()
        XCTAssertEqual(manager.layers[at].transform, afterFirst,
                       "One press takes back the second drag and no more")
    }

    /// **Every control on the Move bar carries the container's pose with the box, not just the drag.**
    ///
    /// The content moves with the pose rather than with the overlay, so *each* site that moves a piece
    /// has to carry it: `updateFloatingPose` for the drag, and `mirrorFloating`, `rotateFloating` and
    /// `resetFloating`, which are presses. A missed one is a box that turns with the content standing
    /// still, and it would go unnoticed until the commit put the content somewhere the artist never saw
    /// it.
    ///
    /// Reset is the assertion that could not pass by accident: it is the only one whose *correct*
    /// answer is the pose the layer started at, so a `resetFloating` that forgot the preview would
    /// leave the rotation on screen and this would go red. **Each press is a gesture of its own**
    /// (`BoxNudge`, TODO (153)) — it lands when pressed, as one undo step — so Reset composes the box's
    /// way back onto the mirror that landed before it, and the commit's rest tolerance is what makes
    /// that land on the resting pose to the bit rather than an inverse's rounding away from it.
    func testTheMoveBarsOwnControlsCarryTheContainerPoseWithTheBox() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let rest = manager.layers[at].transform
        XCTAssertTrue(manager.beginContainerPoseMove())

        manager.rotateFloating(eighths: 2)
        XCTAssertNotEqual(manager.layers[at].transform, rest, "The turn reached the document")

        manager.mirrorFloating(horizontal: true)
        let mirrored = manager.layers[at].transform
        XCTAssertNotEqual(mirrored, rest)

        manager.resetFloating()
        XCTAssertEqual(manager.layers[at].transform, rest,
                       "Snapping the box back snaps the content back — the preview is the document")
        XCTAssertEqual(manager.layers[at].transform?.pose.isIdentity, true,
                       "…exactly, so a layer turned and reset costs the frames beneath it no derivation")

        XCTAssertTrue(manager.commitFloatingPieceIfNeeded())
        manager.settleMove()
        XCTAssertEqual(manager.layers[at].transform, rest,
                       "…and taking the box down writes nothing more, every press having landed")

        manager.undo()
        XCTAssertEqual(manager.layers[at].transform, mirrored, "One press of Undo takes back the Reset alone")
    }

    // MARK: - Routing (§2.27)

    /// **Every arm writes the stored base, and that is where a container pose differs from a cel's.**
    ///
    /// `commitTransformPose`'s `.key` arm *takes the bake back*, because a cel channel has no stored
    /// base and the render composes geometry × pose. A container has one, and
    /// `LayerPose.resolvedPose(atFrame:)` is a **precedence** — the track when it holds keys, the base
    /// otherwise — so nothing is doubled and §2.27's *"the edit still writes the stored base, exactly
    /// as it always did"* applies unchanged.
    ///
    /// If this went red, deleting every key from an animated transformation layer would snap it back
    /// to rest instead of leaving it where the artist last saw it.
    func testTheAutoKeyArmWritesTheKeyAndTheStoredBaseTogether() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        // Two keys already on the channel, so `channelHasCurve` is true and the write routes to `.key`.
        manager.layers[at].transform?.track = CanvasFixture.poseTrack(box: canvasBox, [
            (0, PoseQuad(restingIn: canvasBox)),
            (8, PoseQuad(box: canvasBox, mappedBy: CGAffineTransform(translationX: 30, y: 0))),
        ])
        manager.currentFrame = 4

        XCTAssertEqual(manager.containerPoseWrite(.layer(id: manager.layers[at].id), atFrame: 4), .key)
        moveBox(manager, by: CGVector(dx: 6, dy: 0))

        let pose = manager.layers[at].transform
        XCTAssertNotNil(pose?.track.curve(.x)?.key(atFrame: 4), "The auto-key arm keys at the playhead")
        XCTAssertEqual(Set(pose?.track.curves.keys.map { $0 } ?? []), [.x],
                       "…on X alone, the one component the sideways drag changed (TODO (139))")
        XCTAssertNotEqual(pose?.pose, PoseQuad(restingIn: canvasBox),
                          "…and the stored base moved with it, which is the value-channel rule")
    }

    /// **`.storedValueHoldingBaseline`: the base moves and the pose the container *was* showing is
    /// held for the next keyframe press to commit.**
    ///
    /// §2.27's *"keyframe A is added, nothing is saved. A slider is then adjusted. The previous value
    /// is held."* There was nowhere on `LayerPose` to hold it before this pass — `Layer.pendingBaselines`
    /// is `[String: Double]` keyed by `EffectParameter.id`, which a pose is neither — so this arm wrote
    /// the base and dropped the previous value on the floor, and the owner's canonical A-then-B
    /// workflow produced two identical keys and no animation.
    func testAMoveBetweenTwoMarksHoldsThePoseTheContainerWasShowing() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let layerID = manager.layers[at].id
        manager.currentFrame = 0
        XCTAssertTrue(manager.addKeys(.layer(id: layerID), atFrame: 0))
        manager.currentFrame = 4

        XCTAssertEqual(manager.containerPoseWrite(.layer(id: layerID), atFrame: 4),
                       .storedValueHoldingBaseline,
                       "One mark and the playhead off it: hold, because there is no neighbour to seed")
        moveBox(manager, by: CGVector(dx: 9, dy: 0))

        XCTAssertEqual(manager.layers[at].transform?.baseline, PoseQuad(restingIn: canvasBox),
                       "Where it was, held for keyframe B")
        XCTAssertTrue(manager.layers[at].transform?.track.isEmpty ?? false,
                      "Nothing is keyed yet — that is the whole of §2.27's first step")
    }

    /// **And the next keyframe press commits it: the held pose lands on A, the current one on B.**
    ///
    /// The pair above and this one are one workflow, and only together do they say the animation was
    /// actually made. `poseDeltaForKeyframe` walked the layer's *cels* and nothing else, so a
    /// container's held pose was never committed by any keyframe press — the baseline stayed held
    /// forever and no curve ever appeared.
    func testTheNextKeyframeCommitsTheHeldPoseOntoTheMarkAndTheNewOneHere() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let layerID = manager.layers[at].id
        manager.currentFrame = 0
        manager.addKeys(.layer(id: layerID), atFrame: 0)
        manager.currentFrame = 4
        moveBox(manager, by: CGVector(dx: 9, dy: 0))

        XCTAssertTrue(manager.addKeys(.layer(id: layerID), atFrame: 4))

        let track = manager.layers[at].transform?.track
        XCTAssertEqual(track?.curve(.x)?.key(atFrame: 0)?.value ?? 0, Double(canvasBox.midX), accuracy: 1e-9,
                       "The held pose reached keyframe A")
        XCTAssertEqual(track?.curve(.x)?.key(atFrame: 4)?.value ?? 0, Double(canvasBox.midX) + 9, accuracy: 1e-9,
                       "…and the new one is on B")
        XCTAssertEqual(Set(track?.curves.keys.map { $0 } ?? []), [.x],
                       "…and nothing but X: TODO (139)'s *only the things that changed*")
        XCTAssertNil(manager.layers[at].transform?.baseline, "The held value is discarded once spent")
        XCTAssertTrue(manager.layers[at].transform?.isAnimated ?? false,
                      "Two keys holding different poses is an animation by the channel list's own rule")
    }

    // MARK: - §2.28's biconditional, at the funnels a container pose reaches

    /// **Remove Keys drops a container pose key, and until this pass it did not.**
    ///
    /// `keyedFrames(of:)` folds `poseKeyframeFrames(inLayer:)`, which folds the container's own track,
    /// so the timeline drew a keyframe indicator for a container pose key. `poseDeltaClearing` walked
    /// only the layer's cels, so the artist's tap took the mark it did not have and left the key it
    /// did — the drawing kept moving with the marker gone, which is a control that appears not to
    /// work and is one of the two device reports §2.28 was written from.
    func testRemoveKeysDropsTheContainerPoseKeyItDrewAnIndicatorFor() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let target = KeyframeTarget.layer(id: manager.layers[at].id)
        manager.layers[at].transform?.track = CanvasFixture.poseTrack(box: canvasBox, [
            (0, PoseQuad(restingIn: canvasBox)),
            (6, PoseQuad(box: canvasBox, mappedBy: CGAffineTransform(translationX: 20, y: 0))),
        ])
        XCTAssertTrue(manager.hasKeyframe(target, atFrame: 6),
                      "The premise: the timeline draws one here")

        XCTAssertTrue(manager.removeKeys(target, atFrame: 6))

        XCTAssertFalse(manager.layers[at].transform?.track.keyedFrames.contains(6) ?? true,
                       "The key goes, not just the marker")
        XCTAssertFalse(manager.hasKeyframe(target, atFrame: 6))
        XCTAssertEqual(manager.layers[at].transform?.track.keyedFrames, [0],
                       "…and only the one the artist pointed at")
    }

    /// **Add Keys on an animated container primes it and keys nothing; the next Move made past it
    /// holds the primed frame, on what it changed** — TODO (139). The press used to key the container
    /// on the frame it marked (§2.24's surviving half), which keyed components nobody touched; the
    /// hold is made at the edit now (`AnimationCurve.keyed`). A container sliding 0 → 80 over frames
    /// 0–8, frame 4 primed, a further slide at 6: X takes what it showed at 4 and the new value at 6.
    func testAddKeysOnAnAnimatedContainerKeysNothingAndTheNextMoveHoldsTheFrameItPrimed() throws {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let target = KeyframeTarget.layer(id: manager.layers[at].id)
        manager.layers[at].transform?.track = CanvasFixture.poseTrack(box: canvasBox, [
            (0, PoseQuad(restingIn: canvasBox)),
            (8, PoseQuad(box: canvasBox, mappedBy: CGAffineTransform(translationX: 80, y: 0))),
        ])
        let before = try XCTUnwrap(manager.layers[at].transform?.track)
        let shownAtFour = try XCTUnwrap(manager.layers[at].transform?.resolvedValues(atFrame: 4)).x
        XCTAssertNotEqual(shownAtFour, Double(canvasBox.midX), accuracy: 1,
                          "The premise: the channel is moving at frame 4")

        XCTAssertTrue(manager.addKeys(target, atFrame: 4), "the press primes frame 4")
        XCTAssertEqual(manager.layers[at].transform?.track, before, "…and keys nothing")
        XCTAssertEqual(manager.layers[at].keyframeMarks, [4])

        let shownAtSix = try XCTUnwrap(manager.layers[at].transform?.resolvedValues(atFrame: 6)).x
        let slid = PoseQuad(box: canvasBox, mappedBy: CGAffineTransform(
            translationX: shownAtSix - Double(canvasBox.midX) + 10, y: 0))
        XCTAssertEqual(manager.commitContainerPose(target, restingAt: PoseQuad(restingIn: canvasBox),
                                                   movedTo: slid, atFrame: 6), .key)
        let track = try XCTUnwrap(manager.layers[at].transform?.track)
        XCTAssertEqual(Set(track.curves.keys), [.x], "a slide keys X and no other component")
        XCTAssertEqual(track.curve(.x)?.keys.map(\.frame), [0, 4, 6, 8])
        XCTAssertEqual(track.curve(.x)?.key(atFrame: 4)?.value ?? .nan, shownAtFour, accuracy: 1e-9,
                       "Held at exactly what it was showing, so nothing on screen moved there")
        XCTAssertFalse(manager.layers[at].keyframeMarks.contains(4), """
            And the mark is dropped, because a channel now keys that frame — the one rule that keeps \
            a node and an indicator from coming apart
            """)
    }

    /// **A key written by the Move box onto a marked frame takes the mark with it.**
    ///
    /// The owner's rule of 2026-09-03, applied at the container writer because it is a third writer
    /// that changes `keyedFrames(of:)` — `commitKeyframeState` and `setEffectParameterTrack` are the
    /// other two and each spells it. Left out, a marked frame would carry both a mark and a key and
    /// the graph editor could not repair the pair, which is the divergence three device reports were.
    func testAContainerPoseKeyLandingOnAMarkedFrameDropsTheMark() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let layerID = manager.layers[at].id
        // Two marks, so a Move standing on one routes to `.seedAndKey` and writes a key here.
        manager.addKeys(.layer(id: layerID), atFrame: 0)
        manager.addKeys(.layer(id: layerID), atFrame: 8)
        manager.currentFrame = 8
        XCTAssertTrue(manager.layers[at].keyframeMarks.contains(8), "The premise: a bare mark at 8")

        XCTAssertEqual(manager.containerPoseWrite(.layer(id: layerID), atFrame: 8), .seedAndKey)
        moveBox(manager, by: CGVector(dx: 14, dy: 0))

        XCTAssertNotNil(manager.layers[at].transform?.track.curve(.x)?.key(atFrame: 8), "A key landed here")
        XCTAssertFalse(manager.layers[at].keyframeMarks.contains(8),
                       "…so the mark it landed on is gone, and the union is a partition")
        XCTAssertTrue(manager.hasKeyframe(.layer(id: layerID), atFrame: 8),
                      "The artist still sees a keyframe — it is the key that draws it now")
        XCTAssertEqual(manager.layers[at].transform?.track.curve(.x)?.key(atFrame: 0)?.value ?? 0,
                       Double(canvasBox.midX), accuracy: 1e-9,
                       "…and the neighbouring mark was seeded with where it was")
    }

    // MARK: - The graph editor's node delete and tap-to-add on a container pose

    /// **The node menu's Delete on a transformation layer's own pose** — the `.container` arm of the
    /// whole-curve funnel, which `PoseBandLogicTests`' cel-side tests cannot reach.
    func testDeletingAContainerNodeDropsThatKeyAndOnlyIt() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let layerID = manager.layers[at].id
        manager.addKeys(.layer(id: layerID), atFrame: 0)
        manager.addKeys(.layer(id: layerID), atFrame: 8)
        manager.currentFrame = 8
        moveBox(manager, by: CGVector(dx: 14, dy: 0))
        XCTAssertEqual(manager.layers[at].transform?.track.curve(.x)?.keys.map(\.frame), [0, 8],
                       "Sanity: the seedAndKey arm above left two keys on X")

        let containerX = PoseChannelID.container.parameterID(.x)
        // **A frame the container does not key is refused** — the state a menu left up while an undo
        // removed the node underneath it reaches. Only the returned Bool can tell a refusal from a
        // write that changed nothing.
        XCTAssertFalse(manager.removeGraphNodeKey(target: .layer(id: layerID), parameterID: containerX, frame: 3),
                       "Frame 3 carries no container key, so there is nothing to delete there")
        XCTAssertTrue(manager.removeGraphNodeKey(target: .layer(id: layerID), parameterID: containerX, frame: 8))
        XCTAssertEqual(manager.layers[at].transform?.track.curve(.x)?.keys.map(\.frame), [0],
                       "The key at 8 is gone, the one at 0 is not")

        manager.undo()
        XCTAssertEqual(manager.layers[at].transform?.track.curve(.x)?.keys.map(\.frame), [0, 8],
                       "Undo brings the container's deleted key back")
    }

    /// **A key added on a container's X row is an X key and nothing else** — the row is one curve, so
    /// there is no other component to hold or invent (TODO (139)).
    func testAddingOnAContainerRowKeysThatComponentAlone() throws {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1
        let layerID = manager.layers[at].id
        manager.addKeys(.layer(id: layerID), atFrame: 0)
        manager.addKeys(.layer(id: layerID), atFrame: 8)
        manager.currentFrame = 8
        moveBox(manager, by: CGVector(dx: 14, dy: 0))

        var x = try XCTUnwrap(manager.layers[at].transform?.track.curve(.x))
        x.setKey(AnimationCurve.Key(frame: 4, value: Double(canvasBox.midX) + 30))
        XCTAssertTrue(manager.setPoseChannelTrack(.layer(id: layerID),
                                                  parameterID: PoseChannelID.container.parameterID(.x), to: x))
        let track = try XCTUnwrap(manager.layers[at].transform?.track)
        XCTAssertEqual(track.curve(.x)?.keys.map(\.frame), [0, 4, 8])
        XCTAssertEqual(Set(track.curves.keys), [.x], "no other component took a key")
    }

    // MARK: - Persistence (§2.27, §3.5)

    /// **An artist-made transformation layer survives a save and a reload with its pose, its track
    /// and its held baseline.**
    ///
    /// `TransformLayerLogicTests` already pins the pose and the track for a hand-assigned payload.
    /// What is new here is the **baseline**, and §2.27 rules its persistence rather than leaving it to
    /// taste: the gap between keyframe A and keyframe B can span a save, and a baseline lost across a
    /// reopen makes placing B write two identical keys and produce no animation — a wrong result with
    /// nothing on screen to explain it.
    func testAnAuthoredTransformationLayerSurvivesSaveAndLoadWithItsHeldBaseline() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("transform-entry-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
        defer {
            ProjectBackupManager.rootDirectoryOverride = nil
            try? FileManager.default.removeItem(at: root)
        }

        let stack = try makeStack()
        stack.manager.currentLayerIndex = stack.mover
        let layerID = stack.moverID
        stack.manager.currentFrame = 0
        stack.manager.addKeys(.layer(id: layerID), atFrame: 0)
        stack.manager.currentFrame = 4
        moveBox(stack.manager, by: CGVector(dx: 9, dy: 3))
        XCTAssertNotNil(stack.manager.layers[stack.mover].transform?.baseline,
                        "The premise: there is a held pose to lose")

        let url = root.appendingPathComponent("round-trip.paintproj", isDirectory: true)
        let finished = expectation(description: "ProjectStore.save completion")
        ProjectStore.save(stack.manager, to: url) { _ in finished.fulfill() }
        wait(for: [finished], timeout: 30)

        let reloaded = try XCTUnwrap(ProjectStore.load(from: url))
        let mover = try XCTUnwrap(reloaded.layers.first { $0.id == layerID })
        XCTAssertEqual(mover.transform, stack.manager.layers[stack.mover].transform,
                       "Pose, track and baseline, to the field")
        XCTAssertNotNil(mover.layerTransform, "…and still in force, which needs the kind as well")
        XCTAssertEqual(Set(reloaded.layerPoses(atFrame: 4).keys),
                       Set(stack.manager.layerPoses(atFrame: 4).keys),
                       "The reloaded document poses the same leaves, which is the only part of this "
                       + "the artist can see")
    }

    /// **A pose written before `baseline` existed still loads**, which is the persistence idiom every
    /// field in this tree follows and the one thing a hand-written `init(from:)` can get wrong
    /// silently.
    func testALayerPoseSavedBeforeTheBaselineFieldExistedStillDecodes() throws {
        let json = Data("""
        {"pose":{"boxX":0,"boxY":0,"boxW":32,"boxH":24,
                 "x0":0,"y0":0,"x1":32,"y1":0,"x2":32,"y2":24,"x3":0,"y3":24}}
        """.utf8)
        let decoded = try JSONDecoder().decode(LayerPose.self, from: json)
        XCTAssertNil(decoded.baseline)
        XCTAssertTrue(decoded.track.isEmpty)
        XCTAssertTrue(decoded.pose.isIdentity)
    }

    // MARK: - The channel list's click (§11.7)

    /// **A container row's body now raises a Move box, which is the line `raisesMoveBox` promised.**
    ///
    /// It read *"the day that Move exists, this returns true and nothing else changes"*, and returning
    /// true is only half of keeping it: `revealPoseChannel` routed every channel through
    /// `beginVectorChannelMove`, which lifts vector geometry and has none to lift here.
    func testClickingAContainerPoseRowRaisesTheMoveBoxOnTheTransformationLayer() {
        let manager = makeTransformLayer()
        let at = manager.layers.count - 1

        XCTAssertTrue(PoseChannelID.container.raisesMoveBox)
        XCTAssertTrue(manager.revealPoseChannel(.container))
        XCTAssertEqual(manager.floatingPiece?.kind, .containerPose)
        XCTAssertEqual(manager.floatingPiece?.targetLayerID, manager.layers[at].id)
    }

    /// **And it refuses on a layer that is not posing**, rather than raising a box that writes
    /// nowhere. A filter carries ids across bands (`TimelineGraphChannelList.Filter` says so), so a
    /// `.container` row can be asked of a layer that has no container pose.
    func testAContainerRowRefusesOnALayerThatIsNotPosing() {
        let manager = makeValueLayer()
        XCTAssertFalse(manager.revealPoseChannel(.container))
        XCTAssertNil(manager.floatingPiece)
    }

    // MARK: - Cold start: can an artist who has read nothing reach this feature?
    //
    // **Every other test in this file starts from a fixture that has already been told the answer.**
    // `makeStack` and `makeTransformLayer` both create their layers into an empty document, so the
    // block `addTransformLayer` stamps is a new scene's full twelve frames and covers every frame
    // those tests ever visit. That is the right shape for pinning what the pose *does* — and it is
    // exactly why nothing here caught the feature being unreachable when it was a mode. The owner
    // installed a build and asked *"i selected the transform mode, now how do i use it?"*, and the
    // answer was that they could not: the graph editor's channel row is the only affordance the app
    // drew, `listedAnimationChannelIDs` lists a channel only once it has two differing keys, and only
    // a Move can put those there. The tests below start from a document in the state the app
    // actually creates and walk the route an artist walks.

    /// **A brand-new document, nothing arranged by hand: add the layer, get a box.**
    ///
    /// The scene is left as a new document's own twelve frames rather than arranged for the fixture's
    /// convenience, and the layer is created through `addTransformLayer` — the one call the `+`
    /// menu's entry makes. There is no second step: the layer arrives posing.
    ///
    /// The box is raised through **`beginMove`**, not `beginContainerPoseMove`, because that is what
    /// both artist-facing controls reach: the toolbar's move button goes through `TopToolbar.
    /// toggleMove`, and `LayerPanel.transformMoveRow` calls the router's destination directly. A test
    /// written against the inner call would pass with the router unhooked.
    func testAColdDocumentReachesTheMoveBoxWithNothingArrangedByHand() {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addVectorLayer(name: "floor")
        manager.addTransformLayer()
        let mover = manager.layers.count - 1
        manager.currentLayerIndex = mover

        XCTAssertNotNil(manager.layers[mover].layerTransform,
                        "The premise: a transform layer arrives as one — through the accessor the "
                        + "render reads, with nothing to pick first")

        manager.beginMove()
        manager.settleMove()
        XCTAssertEqual(manager.floatingPiece?.kind, .containerPose,
                       "Move is the verb for a transformation layer, and it must work on the very "
                       + "first attempt from a document nobody has arranged")
        XCTAssertEqual(manager.floatingPiece?.targetLayerID, manager.layers[mover].id)
    }

    // MARK: - The span (TRANSFORM_LAYER.md §2 ruling 1: the bar means "only here")

    /// **A new transform layer's bar reaches the scene's end**, so a layer added to a long scene works
    /// on every frame of it until the artist shortens the bar. `newLayerBlockLength` is
    /// `contentEndFrame` for every layer, and this pins that the pixel-less kind gets it too — the
    /// owner's report of a layer *"made early and used late"* was about a 12-frame block on a 31-frame
    /// scene, and under ruling 1 that layer would have stopped at 12 and said so; the default is what
    /// keeps that from being the common case. Watched failing with `frameCount: 12` in
    /// `addTransformLayer` (no block at 30, refused).
    func testANewTransformLayersBlockIsStampedToTheScenesEnd() {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addVectorLayer(name: "floor")
        manager.currentFrame = 30
        XCTAssertNotNil(manager.ensureCelAtCurrentFrame(layerIndex: 0),
                        "The premise: the scene has grown to 31 frames before the layer is added")
        XCTAssertEqual(manager.contentEndFrame, 31)

        manager.addTransformLayer()
        let mover = manager.layers.count - 1
        XCTAssertEqual(manager.layers[mover].cels.map { $0.startFrame ..< $0.endFrame }, [0 ..< 31],
                       "One bar, from the start to the scene's end")
        XCTAssertNotNil(manager.activeCelIndex(inLayer: mover, atFrame: 30))

        manager.currentLayerIndex = mover
        XCTAssertTrue(moveBox(manager, by: CGVector(dx: 40, dy: 0)), "…so Move works at frame 30")
        XCTAssertEqual(manager.layerPoses(atFrame: 30)[0]?.affine?.tx ?? 0, 40, accuracy: 0.5)
    }

    /// **The owner's report, under the ruling: the layer is made early and used late, and now it says
    /// so.** A transform layer added to a fresh 12-frame document, on a scene that later reaches
    /// frame 30, has no bar of its own from frame 12 on — and the bar means "only here", so Move at
    /// frame 20 is refused. What is new against the pre-ruling refusal the owner reported is that it
    /// is *not silent*: `beginContainerPoseMove` raises `CanvasNotice.moveOutsideTransformBlock`,
    /// naming the frame in the ruler's numbering and both ways out. Watched failing with the
    /// `activeCelIndex` guard removed (the box came up).
    func testTheMoveBoxIsRefusedPastTheEndOfTheBarAndSaysSo() {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addVectorLayer(name: "floor")
        manager.addTransformLayer()
        let mover = manager.layers.count - 1

        // The artist draws out to frame 30 on the drawing layer — which is what raises the scene's
        // length, and the one thing that never touches the transformation layer's own block.
        manager.currentLayerIndex = 0
        manager.currentFrame = 30
        XCTAssertNotNil(manager.ensureCelAtCurrentFrame(layerIndex: 0),
                        "The premise: drawing on an empty frame mints a block there")
        XCTAssertGreaterThan(manager.contentEndFrame, 20, "…and the scene grew to hold it")

        manager.currentLayerIndex = mover
        manager.currentFrame = 20
        XCTAssertNil(manager.activeCelIndex(inLayer: mover, atFrame: 20),
                     "The premise this whole test stands on: the transformation layer has no block at "
                     + "frame 20, because it was created when the scene was 12 frames long")
        let steps = manager.history.undoStack.count

        manager.beginMove()
        manager.settleMove()
        XCTAssertNil(manager.floatingPiece, "No box outside the bar — the bar means only here")
        XCTAssertEqual(manager.notice?.code, "moveOutsideTransformBlock",
                       "…and it is said, not swallowed: the pre-ruling gate was reported for its silence")
        XCTAssertTrue(manager.notice?.message.contains("Frame 21") == true,
                      "The sentence names the frame the artist is on, in the ruler's numbering: "
                      + "\(manager.notice?.message ?? "nil")")
        XCTAssertTrue(manager.notice?.message.contains("bar") == true,
                      "…and the bar, which is what they have to lengthen or scrub inside")
        XCTAssertEqual(manager.history.undoStack.count, steps, "Nothing was written")
    }

    /// **The refusal and the render, on one document, at one frame** — the pairing that makes this a
    /// rule rather than a gate: the box is refused exactly where the render poses nothing. Here the
    /// artist has *already* moved the layer once, so the pose is in force inside the bar; at frame 20,
    /// past it, `layerPoses(atFrame:)` reports the leaf beneath as unposed and the box is refused,
    /// and at frame 5, inside it, both are the other way. A build that posed at 20 and refused at 20
    /// would be refusing to edit a transform it is simultaneously drawing with — the pre-ruling
    /// defect; a build that refused at 5 would be the ruling over-applied. Watched failing with the
    /// accumulator's `activeCelIndex` clause removed from `renderNodes` (posed at 20).
    func testTheFrameThatRefusesTheBoxIsAFrameTheRenderIsNotPosingAt() throws {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addVectorLayer(name: "floor")
        manager.addTransformLayer()
        let mover = manager.layers.count - 1
        manager.currentLayerIndex = mover
        XCTAssertTrue(moveBox(manager, by: CGVector(dx: 40, dy: 0)),
                      "The first Move, made at frame 0 where the block does cover the playhead")

        manager.currentLayerIndex = 0
        manager.currentFrame = 30
        manager.ensureCelAtCurrentFrame(layerIndex: 0)
        manager.currentLayerIndex = mover

        manager.currentFrame = 20
        XCTAssertNil(manager.activeCelIndex(inLayer: mover, atFrame: 20), "The premise, again")
        XCTAssertNil(manager.layerPoses(atFrame: 20)[0],
                     "Outside the bar the render poses nothing beneath the transform layer")
        manager.beginMove()
        manager.settleMove()
        XCTAssertNil(manager.floatingPiece, "…so the box is refused there")
        XCTAssertEqual(manager.notice?.code, "moveOutsideTransformBlock")

        manager.currentFrame = 5
        let inside = try XCTUnwrap(manager.layerPoses(atFrame: 5)[0], "Inside the bar the pose is in force")
        XCTAssertEqual(inside.affine?.tx ?? 0, 40, accuracy: 0.5, "…and it is the pose the Move wrote")
        manager.beginMove()
        manager.settleMove()
        XCTAssertEqual(manager.floatingPiece?.kind, .containerPose, "…so the box comes up there")
    }

    /// **The graph editor's row, at the same frame** — §11.7's affordance goes through the identical
    /// gate, and refuses with the identical notice rather than raising a box the render would not
    /// show. It is reachable only *after* a Move has keyed the channel (`listedAnimationChannelIDs`
    /// needs two differing keys), and the row is drawn across the whole track — but the bar is the
    /// bar, and a row cannot make a frame the bar does not cover into one it does.
    func testTheChannelListRowAlsoRefusesPastTheBarsEndAndSaysSo() {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addVectorLayer(name: "floor")
        manager.addTransformLayer()
        let mover = manager.layers.count - 1
        manager.currentLayerIndex = mover

        manager.currentLayerIndex = 0
        manager.currentFrame = 30
        manager.ensureCelAtCurrentFrame(layerIndex: 0)
        manager.currentLayerIndex = mover
        manager.currentFrame = 20
        XCTAssertNil(manager.activeCelIndex(inLayer: mover, atFrame: 20), "The premise, again")

        XCTAssertFalse(manager.revealPoseChannel(.container),
                       "A container row refuses where the Move button refuses")
        XCTAssertNil(manager.floatingPiece)
        XCTAssertEqual(manager.notice?.code, "moveOutsideTransformBlock")
    }

    /// **Lengthen the bar and the same frame takes the box**, which is the way out the notice names.
    /// This never shrinks the bar, so it exercises neither ruling 17 as it stood nor its 2026-09-11
    /// reversal (`TransformLayerLogicTests` pins the shortening half, both against the render and
    /// against the crop, since the fix): `moveBox` here writes only `LayerPose.pose`, the stored base,
    /// with no track key at all, and lengthening never touches that field either way. Dragging the
    /// edge out to frame 30 puts the pose back in force at 20 with nothing re-authored.
    func testLengtheningTheBarPutsTheFrameBackInsideAndTheBoxComesUp() throws {
        let manager = CanvasManager()
        manager.canvasSize = size
        manager.addVectorLayer(name: "floor")
        manager.addTransformLayer()
        let mover = manager.layers.count - 1
        manager.currentLayerIndex = mover
        XCTAssertTrue(moveBox(manager, by: CGVector(dx: 40, dy: 0)))
        let authored = manager.layers[mover].transform

        manager.currentLayerIndex = 0
        manager.currentFrame = 30
        manager.ensureCelAtCurrentFrame(layerIndex: 0)
        manager.currentLayerIndex = mover
        manager.currentFrame = 20
        manager.beginMove()
        manager.settleMove()
        XCTAssertNil(manager.floatingPiece, "The premise: refused while the bar ends at 12")

        // The timeline's own Extend to End — the right-edge drag's destination.
        manager.resizeCelRightEdge(layerIndex: mover, celIndex: 0, newEndFrame: 31)
        XCTAssertNotNil(manager.activeCelIndex(inLayer: mover, atFrame: 20), "The bar now covers 20")
        XCTAssertEqual(manager.layers[mover].transform, authored, "…and the keys were never touched")
        let posed = try XCTUnwrap(manager.layerPoses(atFrame: 20)[0], "…so the pose is back in force")
        XCTAssertEqual(posed.affine?.tx ?? 0, 40, accuracy: 0.5)
        manager.beginMove()
        manager.settleMove()
        XCTAssertEqual(manager.floatingPiece?.kind, .containerPose, "…and the box comes up")
    }
}
