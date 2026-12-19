import Foundation

/// A transient message shown across the top of the canvas — the owner's replacement for the modal
/// alerts that used to interrupt drawing.
///
/// **The whole point is that it does not take a tap to get rid of.** A brush stroke that has nowhere
/// to land is a thing the artist needs *told*, not a thing they need to acknowledge: the old
/// `.alert("No Drawing Surface")` stole the keyboard focus, dimmed the canvas and demanded an OK
/// before the next stroke could even be attempted, which is three interruptions to deliver one
/// sentence. This is one sentence, at the top, gone on its own.
///
/// A value type with an `id` rather than a bare `String?`: re-raising the *same* message has to
/// restart the dismissal timer and re-run the transition, and two equal strings are indistinguishable
/// to `onChange`. Minting an id per raise is what makes "tap again, see it again" work.
struct CanvasNotice: Identifiable, Equatable {
    let id: UUID
    let kind: Kind

    /// Which message this is. An enum rather than the text itself so the wording lives in one place
    /// (`message` below), so a UI test can assert on a code that survives a rewording, and so the
    /// optional action stays attached to the case that offers it rather than to a closure the model
    /// would have to store (closures are not `Equatable`, and this type has to be).
    ///
    /// **Not `String`-backed.** `historyUndo`/`historyRedo` carry a `HistoryActionLabel`, and Swift
    /// won't synthesise a raw value for an enum with associated data — see `code` below for the
    /// banner's `accessibilityValue` in its place.
    enum Kind: Equatable {
        /// The artist tried to draw with no layers at all.
        case noLayers
        /// The active layer is hidden — by its own eye or by an enclosing group's (§4.1).
        case hiddenLayer
        /// The active layer holds no pixels: a value layer, in either of its two modes, or a
        /// transform layer.
        case noDrawingSurface
        /// A brush on a 3D layer (FIGURE_3D.md §2 ruling 2): its picture is computed, so the way to draw over the
        /// figure is a layer above it, as in Clip Studio Paint.
        case scene3DNotDrawable
        /// A structural edit would add an input beyond this node's current capacity.
        case nodeInputLimit(Int)
        /// An undo just reverted `HistoryActionLabel`. Raised only when one actually fired —
        /// `CanvasManager.undo()` checks `UndoHistory.undo()`'s return before calling `raise`, so an
        /// undo against an empty stack stays silent rather than announcing nothing happened.
        case historyUndo(HistoryActionLabel)
        /// The redo twin of `historyUndo`, same silence-on-empty-stack rule.
        case historyRedo(HistoryActionLabel)
        /// The eyedropper was tapped somewhere with no colour: off the paper's edge, or on a fully
        /// transparent pixel with the canvas background hidden. Raised rather than left silent
        /// because the tool reverts on a miss as well as a hit (`applyEyedropperResult`), so without
        /// a word the artist sees only their tool changing under them for no stated reason.
        case nothingToPick
        /// `nothingToPick` in `Eyedropper.Mode.layer`, where the miss has a second cause the first
        /// sentence cannot name: the point may be plainly *coloured* — by the paper, a flat-colour layer
        /// or a grade — and simply have no painted object under it on any layer. Said apart so the
        /// artist is pointed at the switch that would read the picture, rather than left to wonder why
        /// a visible colour is "nothing".
        case nothingPaintedThere
        /// A lasso fill's loop held nothing out: the collar leaked through a gap in the line art,
        /// there was no enclosed shape inside the loop at all, or Edge Overlap ate what little there
        /// was.
        ///
        /// **The third cause is a later arrival and is genuinely distinguishable from the first
        /// two** — the count is taken after `lassoEdgeErode`, so a fill that existed and was then
        /// eroded away is a different path from one that never existed. It is named in the same
        /// sentence anyway, because the artist's next move is the same whichever it was (look at the
        /// slider, look at the line) and a fourth branch of UI for a one-line difference is not
        /// worth its weight. It became reachable when Edge Overlap started defaulting to something
        /// other than 0 on this tool: lasso a 3 px hatch line with the slider low and every painted
        /// pixel legitimately goes.
        ///
        /// **Both causes, in one message, because the algorithm genuinely cannot tell them apart**
        /// (LASSO_FILL.md §4 case 11): each is "the collar reached everything inside the fence". Made
        /// the tool guess between them and the blank-paper branch would have to paint the loop's own
        /// shape — which on the leak case means a slab of colour dumped over the artist's drawing.
        ///
        /// Raised rather than left silent for the reason §7 opens with: Krita ships this same
        /// algorithm with no diagnostic, and its users report only that "it just won't fill
        /// anything". A tool that does nothing and says nothing reads as broken.
        case nothingEnclosed
        /// A lasso **move** under the `Enclosed` membership rule caught nothing, on a loop that has
        /// ink in it — TODO item (20), and the owner's ruling of 2026-08-28 that this case must say
        /// so.
        ///
        /// **It is deliberately not the same silence LASSO_MOVE.md §5.9 rules for an empty lasso.**
        /// There the paper inside the loop was blank and the artist can see the reason; here the loop
        /// is full of ink and the *rule they just picked* is what excluded it, so a Move that did
        /// nothing and said nothing reads as a broken button. `CanvasManager.beginVectorLassoMove`
        /// tells the two apart by asking the `.touching` predicate whether a laxer rule would have
        /// caught anything, and stays silent when it would not.
        ///
        /// Named for the rule rather than for the tool because that is what the artist has to change:
        /// the fix is one tap on the picker that is already on screen, or a wider loop.
        case nothingWhollyInside
        /// A loop was drawn under the Select panel's **Subtract** switch with no selection up to
        /// take it from — TODO (95). Nothing composed, so nothing changed, and a tool that does
        /// nothing and says nothing reads as broken (§5.24's rule, one switch over). The fix is one
        /// tap on the switch the artist is already looking at, or a first loop under Add.
        case nothingToSubtractFrom
        /// A tap was made under the Select panel's **Subtract** with no tapped objects selected to take
        /// it from — Tap's counterpart of `nothingToSubtractFrom`, which says the same of a loop.
        /// Subtract acts on the objects earlier taps selected; a region drawn with a loop holds none, so
        /// that is refused too, and the fix is one tap on the picker already on screen, then the
        /// objects to take from.
        case nothingTappedToSubtractFrom
        /// Move was tapped on an **interpolated in-between** — a frame whose picture is derived from
        /// the two cels either side of it rather than stored.
        ///
        /// It has always been refused, in two places, and until 2026-09-03 it was refused **in
        /// silence**: `activeVectorMoveTarget` returned nil and `beginVectorLassoMove` returned false,
        /// so the artist tapped Move and the app did nothing and said nothing. That is the same
        /// "reads as a broken button" case §5.24 ruled on for `nothingWhollyInside`, and it arrived
        /// through the owner's report of a *different* silent refusal beside it — Move at a posed
        /// frame, which is no longer refused at all.
        ///
        /// The fix is to move to one of the drawn cels either side, which is a decision the artist
        /// makes at the timeline rather than a button this banner could press.
        case cannotMoveDerivedFrame
        /// Fill, selection Clear or Cut was asked to rewrite a linked generated picture. The
        /// recipe stays linked; the artist chooses a hand-drawn frame in the timeline instead.
        case cannotEditDerivedSelection
        /// Liquify was started on an **interpolated in-between** — refused (owner, Dec 4, LIQUIFY.md §1:
        /// *"Liquify is not allowed on interpolated in-betweens"*); the artist liquifies a keyframe instead.
        case cannotLiquifyDerivedFrame
        /// **A live Colour, Size, Opacity or gradient edit has no picture to show on this frame** —
        /// TODO (173). The edit's window draws the cel's ink in the layer's own space, shown through
        /// the one pose the layer carries; where an animation group's pose moves part of the cel
        /// somewhere that pose does not, the picture would sit in the wrong place. The edit is held
        /// all the same and lands when the artist lets go, and the banner says so, rather than the
        /// control moving and drawing nothing — CLAUDE.md's "a refusal with no notice".
        case editShownOnRelease
        /// A Move caught **some but not all** of an animation group's members — the owner's ruling of
        /// 2026-09-03: *"Lets say animation A is a movement of a selection to a location. Now if you
        /// select half of the selection, then it shouldn't allow you to move it because that would
        /// break things."*
        ///
        /// **What it was before the refusal existed.** A group is a set of elements one pose channel
        /// carries, so a key written for it moves every one of them. `commitPoseFromFloat` reused an
        /// existing group whenever the lassoed elements all shared one — *without* asking whether the
        /// group had members the loop had missed — and the `.key` arm then put the pre-lift
        /// display list back and keyed the channel. So lassoing half of an animated group and dragging
        /// it moved **all** of it, and said nothing.
        ///
        /// **Named for the ink rather than for the tool**, `nothingWhollyInside`'s rule: what the
        /// artist has to change is the loop, and the message says so.
        case onlyPartOfAnAnimationGroup
        /// A Move caught an animation group **whole, but not on its own** — a second group's ink, or
        /// ink in no group at all, came with it. The other half of the same 2026-09-03 ruling, and
        /// the same rule reaching a second case: *if a Move would damage an existing animation, it
        /// does not happen, and it says why.*
        ///
        /// **What it was before the refusal existed.** `existingAnimationChannel` reuses a group only
        /// when every carried element shares one, so a mixed selection answered nil and
        /// `commitPoseFromFloat` fell through to `mintAnimationChannel` — which **overwrites**
        /// `animationGroupID` on every carried element with the fresh group's id. From that moment
        /// the tracks still sitting on the cel claimed no elements and posed nothing, so two
        /// animations silently stopped existing. Nothing looked wrong at the frame the Move was made
        /// on; the loss showed up only when the artist scrubbed.
        ///
        /// **A separate sentence from `onlyPartOfAnAnimationGroup` because the way out is opposite.**
        /// That one is fixed by widening the loop until it holds all of the group; this one by
        /// narrowing it until it holds nothing else. One rule, two instructions, and a notice that
        /// cannot say which is worth less than no notice.
        case animationGroupNotAlone
        /// The save could not land a package or settle a held picture. `ContentView` raises this
        /// when completion has no landed URL, keeps the document open and restores autosave eligibility.
        case saveFailed
        /// A canvas resize declined to run because `M` could not carry every element — a damaged
        /// archived fill path is the one reachable cause (`VectorCanvas.canBeMapped`).
        /// CANVAS_RESIZE.md §5 rule 11: **never a partial resize**. The alternative the rule refuses
        /// is not an error at all but a silent one — `mapping(_:throughSimilarity:)` hands back an
        /// element it could not map, so the fill would stay at coordinates the rest of the document
        /// no longer uses, looking for all the world like the artist had moved it.
        ///
        /// Carries the refusal rather than a rendered sentence for `Kind`'s stated reason: the
        /// wording lives in `message`, and a test asserts on the case.
        case resizeRefused(CanvasResizeRefusal)
        case flipRefused(CanvasResizeRefusal)
        /// A canvas resize ran, and undoing it will not bring the *pixels* back exactly —
        /// CANVAS_RESIZE.md §5 rule 10 and §6 Q2, which the owner settled as *undo it anyway, and
        /// say so*.
        ///
        /// **Raised when the resize happens, not when undo is pressed.** The artist is deciding
        /// whether to keep the resize now; telling them at the moment they reach for undo is telling
        /// them after the only decision it could have informed. Both halves of the condition are
        /// required — the map has to actually resample or crop (`losesRasterFidelity`) *and* there
        /// have to be raster pixels in the document to lose. A vector-only document, which is what
        /// the owner's own packages measure as (PERFORMANCE.md item 14), resizes exactly in both
        /// directions and is told nothing.
        case resizeResampled
        /// **Two vector layers merged, and the survivor came out as pixels** — TODO item (43).
        ///
        /// Concatenating two display lists is the same picture for plain strokes, and that is the
        /// merge the artist gets. `CanvasManager.vectorMergeIsExact` is the list of shapes where it is
        /// *not*, and each of them falls back to the pixel bake that has always run. This is that
        /// fallback announced, because the artist's next act depends on it: a vector survivor can
        /// still be erased stroke-wise, recoloured, interpolated and resized exactly, and a raster one
        /// cannot, so silently handing back pixels is a capability disappearing with nothing said.
        ///
        /// **Raised only when both layers were `.vector`.** Merging anything into a raster layer, or a
        /// raster layer into anything, produces pixels because one side already is pixels; saying so
        /// would be a banner on every ordinary merge in the app.
        case mergedAsPixels

        /// **The system itself would not make the fill's buffers** — `MetalFillSession` came back nil
        /// from Metal (`MetalFillEngine.SessionOutcome.unavailable`), which used to be a tap that did
        /// nothing at all. The memory manager never refuses a fill (`MemoryBudget.makeRoomLocked`,
        /// TODO.md queue (13)), so this is the device failing after the manager made room — a bug to
        /// find, which is why raising it saves a recording (`CanvasManager.raise`).
        case fillNeedsMoreMemory
        /// **A Liquify stroke was refused for memory** (LIQUIFY.md §8 L4): the live picture over the screen, or the
        /// lift's new cel picture, could not be admitted. Nothing moved and the drawing is as it was.
        case liquifyNeedsMemory

        /// Results of the vector layer's single, undoable Mend All Fills edit.
        case fillsMended(Int)
        case noFillGapsToMend
        case fillMendingExceedsBudget

        /// A required raster source or edit allocation is temporarily unavailable. The complete
        /// previous picture/edit is retained; absence and a refused read never share a blank value.
        case drawingSourceUnavailable
        case rasterStorageFull

        /// FILM_AND_SOUND.md §4.2: the document's sound cannot play — the sound device would not start,
        /// or a sound file cannot be read (the reason, said once). The picture plays on without it.
        case soundUnavailable(String)

        /// VIDEO.md §8 stage 8: "Convert to Drawings" refused. In practice this is always an unreadable
        /// asset or a crop with nothing decodable in it — the menu row itself hides `.noVideo`, the
        /// third `VideoBakeRefusal` case, so a real artist never sees that one's sentence, only a
        /// direct caller or a test does.
        case videoBakeRefused(CanvasManager.VideoBakeRefusal)
        /// A video crop or speed cannot be represented on the source clock; the edit is unchanged.
        case videoTimingRefused

        /// Repeat's required prefill cannot fit a period, even though its bar and drawings fit.
        case repeatPeriodRefused

        /// STREAM.md §5.5: Convert to Drawing on a stream cel refused. `.noFrameYet` is the one an artist
        /// meets — the bar is up before the laptop has sent a picture; `.notOnStreamCel` is a direct
        /// caller's or a test's, since the bar shows only on a cel that holds a stream.
        case streamBakeRefused(CanvasManager.StreamBakeRefusal)

        /// KEYFRAMES.md §6: Bake on an animated block refused. The menu row shows only on a block
        /// that carries a pose channel, so an artist never meets `.notAnimated`; `.noDrawing` is a
        /// cel with channels and no vector tier, which nothing in the app writes today.
        case poseBakeRefused(CanvasManager.PoseBakeRefusal)

        /// TODO (131): Bake on an effect, flat-colour or transformation layer refused — the layer is
        /// kept, and the sentence says why in the artist's own terms.
        case bakeRefused(CanvasManager.BakeRefusal)

        /// **A bake ran and left some of what was beneath it exactly as it was** — TODO (131), the
        /// owner's *"left as it was, the rest bakes, and a notice says so."* The layer that carried
        /// the effect is gone, so a drawing that did not take it will no longer match the rest, and
        /// the artist is told which and why rather than finding out by eye.
        case bakedWithLeftovers([CanvasManager.BakeLeftover])

        /// Merge Down on a drawing laid onto a layer that holds no pixels — nothing to merge into. The
        /// row is hidden there; this is the pinch's answer, which would otherwise do nothing silently.
        case mergeNeedsADrawingBelow

        /// A live take could not start, or ended having caught nothing — KEYFRAMES.md §5, stage 7.
        ///
        /// **The refused-with-nothing case is why this exists at all.** A recorder that runs for
        /// three seconds and then puts nothing on the timeline, silently, is the worst instance of
        /// the "a refusal with no notice" defect this file already carries three cases of: the
        /// artist has *spent the take*, and nothing on screen says whether the feature is broken or
        /// they simply forgot to touch a control. Each `RecordingRefusal` names its own way out.
        case recordingRefused(CanvasManager.RecordingRefusal)

        /// **The recorder armed, and this is the only thing that says what to do next** —
        /// KEYFRAMES.md §5 and the owner's 2026-09-09 ruling, which made arming and starting two
        /// separate acts.
        ///
        /// Informational rather than a refusal, like `historyUndo` and `resizeResampled`: nothing
        /// went wrong. It exists because the trigger the ruling introduces — *put the pencil on a
        /// slider* — is not on the button that arms it and could not be: the slider is in another
        /// panel, raised from another menu. Without this sentence the feature is the closed loop the
        /// owner found three of in a minute, where the model is right at every step and the artist
        /// cannot get from one step to the next. The blue button is the state; this is the road.
        case recordingArmed

        /// **A selection joined, left, or changed animation group** — TODO (21)'s membership editing,
        /// ruled 2026-09-10.
        ///
        /// Informational, like `recordingArmed` and `resizeResampled`, and it is **not optional
        /// politeness**. The whole design of the edit is that the drawing stays exactly where it looks
        /// on the frame the artist is standing on, so the only thing they can see happen is *nothing*
        /// — which is indistinguishable from a control that does not work. That is the "a refusal with
        /// no notice" defect this file carries four cases of, wearing its positive costume: an action
        /// whose entire visible effect is deferred to another frame has to say what it did.
        case animationGroupMembershipChanged(AnimationGroupEdit)

        /// **The membership edit could not keep the drawing where it looks, so it did not happen.**
        ///
        /// Both arms are whole-edit refusals rather than per-element ones, and that is the requirement
        /// rather than caution: every key on both tracks changes meaning at once, so a membership edit
        /// applied to some of the loop's ink and not the rest is a corrupted document.
        case animationGroupEditRefused(AnimationGroupEditRefusal)

        /// **A change to a block's length removed the pose keys that fell outside it** — TODO (62),
        /// settled 2026-09-10: *keys beyond a cel's span are deleted, and shortening a cel crops the
        /// keys past its new end*. The owner chose that rule with its objection in front of them, on
        /// condition that the crop is one undo step and says what it discarded; this is the saying.
        ///
        /// **The same case, reused verbatim, for a `.transform` layer's own tracks** — reversed
        /// 2026-09-11 (TRANSFORM_LAYER.md §2 ruling 17, worktree `txcrop`): shortening a transform
        /// layer's block now crops its `transform.track`, its mode scalars and its `keyframeMarks` to
        /// the union of its own blocks, exactly as a cel's keys crop to its span, and this is the same
        /// notice saying so — same wording, same one undo step, same doors
        /// (`CanvasManager.cropTransformLayerKeysToBlocks`).
        ///
        /// Raised once, when the step that owns the crop reaches the undo stack — not on every
        /// `.changed` of a handle drag, and not at all for a drag that went past a key and came back
        /// (`CanvasManager.pendingKeyframeCrop`). Carries the crop rather than a rendered sentence for
        /// `Kind`'s stated reason: the wording lives in `message`, and a test asserts on the case.
        case keyframesCropped(KeyframeCrop)

        /// **Move was tapped on a transform layer at a frame its bar does not cover** —
        /// TRANSFORM_LAYER.md §2 ruling 1 (2026-09-11): *the bar means "only here"*. A transform
        /// layer poses nothing outside its blocks, so a box raised there would be editing a pose the
        /// canvas is not showing, and the pre-ruling behaviour — the box came up anywhere, because
        /// the render posed everywhere — is gone with the rule that produced it.
        ///
        /// Carries the frame the artist is standing on, in the model's numbering (`message` shows it
        /// 1-based like the ruler), so the sentence can name where they are rather than what a bar
        /// is. Two ways out and both are named: scrub inside the bar, or drag its edge out to here —
        /// the second is what a layer made early and used late wants, and it is the timeline's own
        /// Extend to End rather than anything this banner could press.
        case moveOutsideTransformBlock(frame: Int)

        /// **Adjust Box was tapped on a Duplicate Offset at a frame the layer's bar does not cover**
        /// — the same ruling one home over (TODO (61) stage 6). Stage 1 made an adjustment layer's
        /// bar mean "only here" too: past it the grade is the ungraded floor, so a box raised there
        /// would be dragging a copy the canvas is not drawing, and the drag would appear to do
        /// nothing. Carries the frame for `moveOutsideTransformBlock`'s reason and names the same
        /// two ways out.
        case effectBoxOutsideBlock(frame: Int)
    }

    /// Which of the three operations happened, in the artist's own nouns — the group's display name,
    /// never an id.
    ///
    /// **Three cases and not one with two optionals**, because the sentence differs in what the artist
    /// needs told: joining says what it will follow, leaving says that it has stopped following
    /// anything, and moving has to name both ends or the artist cannot tell a move from a join.
    enum AnimationGroupEdit: Equatable {
        case joined(String)
        case moved(from: String, to: String)
        case left(String)
        /// **The destination carries no pose channel on this cel**, so the ink has joined a group that
        /// is not animating anything yet — which is *every* use of New Group, and the state an artist
        /// most needs a next step from.
        ///
        /// It is a fourth case rather than a flag on the first two because the sentence it wants is
        /// not a variation on theirs: those two end by saying what the drawing will do on the other
        /// frames, and here the honest answer is that it will do nothing until the artist keyframes a
        /// Move. Saying *"it follows Group 3 on the others"* of a group that goes nowhere is true and
        /// useless, which is the shape of an answer that sends a reader to the source.
        case joinedGroupThatIsNotAnimatedHere(String)
    }

    /// Why a membership edit was refused. Both are properties of the *pose at this frame* rather than
    /// of the drawing, which is why both sentences name a frame or a kind and neither says "can't".
    enum AnimationGroupEditRefusal: Equatable {
        /// The destination group's pose at this frame is singular — it has collapsed its members to a
        /// line — so there is no geometry that reproduces where the drawing looks. Reachable only from
        /// a pose an artist authored by dragging a box onto itself, and scrubbing one frame clears it.
        case destinationIsFlatOnThisFrame
        /// The compensation is **projective** and the loop caught a placed image or a video. Their
        /// whole placement is six numbers and a mirror bit where a homography needs eight, so there is
        /// nowhere for the perspective residue to live — `VectorCanvas.posing(_:through:)`'s two
        /// declining kinds, and `distortUnavailableReason` refuses the same pair one tier over.
        case aPlacedImageCannotFollowAKeystone
    }

    init(_ kind: Kind) {
        self.id = UUID()
        self.kind = kind
    }

    var message: String {
        switch kind {
        case .noLayers:         return "No layers — add one to start drawing."
        case .hiddenLayer:      return "This layer is hidden."
        case .noDrawingSurface: return "This layer has no drawing surface."
        case .scene3DNotDrawable: return "3D layers can't be drawn on — add a layer above to trace."
        case .nodeInputLimit(let maximum):
            return "This node takes \(maximum) \(maximum == 1 ? "input" : "inputs"). Move an input out first."
        case .historyUndo(let label):  return "Undid \(label.phrase)."
        case .historyRedo(let label):  return "Redid \(label.phrase)."
        case .nothingToPick:    return "Nothing to pick up there."
        case .nothingPaintedThere:
            return "Nothing is painted there. The colour panel's switch picks from the whole picture instead."
        case .nothingWhollyInside: return "Nothing is completely inside the loop — try Cut or Touching, or draw a wider loop."
        case .nothingToSubtractFrom: return "There is no selection to subtract from — switch to Add, or draw a selection first."
        case .nothingTappedToSubtractFrom: return "No tapped objects are selected to subtract from — switch to Add, or tap an object first."
        case .cannotEditDerivedSelection: return "This frame is a linked in-between — choose a hand-drawn frame to change the selected drawing."
        case .cannotMoveDerivedFrame: return "This frame is an in-between — move the drawing on one of the keyframes either side."
        case .cannotLiquifyDerivedFrame: return "Liquify isn't available on an in-between — liquify the keyframes either side instead."
        case .editShownOnRelease: return "A pose moves part of this drawing, so the change shows when you let go."
        // **Each now names the second way out as well**, and that is TODO (21)'s membership editing
        // rather than a rewording. Until 2026-09-10 the only fix either sentence could offer was to
        // redraw the loop, because membership was unreachable; an artist who wanted *this ink out of
        // that group* had nowhere to go and the app said nothing about it. The loop fix stays first in
        // both, since it is what an artist who meant to move the whole group wants.
        //
        // **And each names the step that reveals the control** — TODO (59). The Animation Group band
        // is up only while the graph editor is (`SelectPanel.animationGroupBand`), so *"under Select
        // ▸ Animation Group"* on its own sends the artist to a panel that does not have it. Two steps
        // stated is the repair; the alternative was an exception to the hiding rule, and that band's
        // own doc records why each version of it is worse. `AnimationGroupMembershipLogicTests`
        // pins both sentences against the door they name.
        case .onlyPartOfAnAnimationGroup: return "Only part of an animated group is inside the loop — it moves as one piece, so loop around all of it, or open the graph editor and change what it belongs to under Select ▸ Animation Group."
        case .animationGroupNotAlone: return "The loop holds an animated group and ink that isn't part of it — a group moves on its own, so loop around just one group, or open the graph editor and put them in the same one under Select ▸ Animation Group."
        case .nothingEnclosed:  return "Nothing enclosed — the fill leaked through a gap in the line, there was no shape inside the loop, or Edge Overlap pulled the colour back past everything there was to paint."
        case .saveFailed:       return "Couldn't save — your changes are still open, but not on disk yet."
        case .resizeRefused(let refusal):
            return "Couldn't resize — \(refusal.phrase) on this canvas can't be moved. Nothing was changed."
        case .flipRefused(let refusal):
            return "Couldn't flip the canvas. Some artwork couldn't be reflected (\(refusal.phrase))."
        case .resizeResampled:  return "Resized. Undo puts it back — drawn strokes exactly, painted layers approximately."
        case .mergedAsPixels:   return "Merged as pixels — the upper layer's blend mode, opacity, mask or eraser marks can't be carried as strokes."
        case .fillNeedsMoreMemory: return "Not enough memory to fill right now — close other apps and try again."
        case .liquifyNeedsMemory: return "Not enough memory for Liquify on this screen — nothing was changed. Close other apps and try again."
        case .fillsMended(let count): return "Mended \(count) \(count == 1 ? "fill" : "fills")."
        case .noFillGapsToMend: return "No fill gaps could be mended with the current settings and reference layers."
        case .fillMendingExceedsBudget: return "Couldn't mend all fills — this layer is too large for one edit. Nothing was changed."
        case .rasterStorageFull: return "Not enough space for this edit. Your drawing is intact. Free some storage and try again."
        case .drawingSourceUnavailable: return "This picture couldn't be prepared right now. Your drawing was kept — try again."
        case .soundUnavailable(let reason): return "Sound can't play — \(reason) The animation plays on without it."
        case .videoBakeRefused(let refusal): return "Couldn't convert to drawings — \(refusal.phrase)."
        case .videoTimingRefused: return "Couldn't change the video timing — try a shorter crop or a different speed. Nothing was changed."
        case .repeatPeriodRefused: return "Couldn't choose Repeat — the distance from this bar's start to the drawings' end is too long. Move the bar's start closer, or shorten the drawings beneath it. Nothing was changed."
        case .streamBakeRefused(let refusal): return refusal.phrase
        case .poseBakeRefused(let refusal): return "Couldn't convert to drawings — \(refusal.phrase)."
        case .bakeRefused(let refusal): return "Couldn't convert to drawings — \(refusal.phrase)."
        case .bakedWithLeftovers(let leftovers):
            return "Converted to drawings. Left as they were: \(leftovers.map(\.phrase).joined(separator: ", "))."
        case .mergeNeedsADrawingBelow: return "Can't merge into this layer — it holds no drawing."
        case .recordingRefused(let refusal): return refusal.message
        // **The canvas is named first and the slider second** — KEYFRAMES.md §7, stage 10. The order
        // is the ranking an artist reads as "the usual thing": drawing the timing is what the
        // recorder is mostly for, and the sentence has to reach the surface the artist is already
        // looking at. A sentence that named only the slider is what shipped before stage 10, and it
        // would have sent an artist who armed the recorder to draw into a settings panel instead.
        case .recordingArmed:   return "Recorder armed — draw on the canvas, drag a transformation layer's Move box, or put your pencil on a layer's opacity or effect slider, and playback starts with it."
        // **Each sentence says the invisible half out loud**: that nothing moved on this frame is the
        // *design*, and that the change shows up when the artist scrubs is the thing they have to be
        // told or they will read the edit as having failed.
        case .animationGroupMembershipChanged(let edit):
            switch edit {
            case .joined(let group):
                return "Added to \(group) — it hasn't moved on this frame, and it follows \(group) on the others."
            case .moved(let from, let to):
                return "Moved from \(from) to \(to) — it hasn't moved on this frame, and it follows \(to) on the others."
            case .left(let group):
                return "Taken out of \(group) — it stays where it is now and stops moving with the group."
            case .joinedGroupThatIsNotAnimatedHere(let group):
                return "Now in \(group) — nothing is animating it yet. Add Keys, scrub, and Move it, and this comes along."
            }
        case .animationGroupEditRefused(let refusal):
            switch refusal {
            case .destinationIsFlatOnThisFrame:
                return "That group's animation flattens to nothing on this frame, so there's no way to keep the drawing where it looks — scrub a frame and try again."
            case .aPlacedImageCannotFollowAKeystone:
                return "A placed image or video can't follow an animation that keystones — leave those out of the loop."
            }
        // **The count, the frames, and the way back — in that order.** The count is what happened;
        // the frames are where, in the ruler's own numbers, so the artist can look at the timeline and
        // see the diamonds that are not there any more; and "Undo brings them back" is the mitigation
        // the owner asked for in place of the bare rule, said where it can be acted on. The frames are
        // spelled out rather than summarised because a crop is usually one or two of them, and an
        // artist who reads "3 keys" wants to know *which* three before deciding.
        case .keyframesCropped(let crop):
            let one = crop.count == 1
            let where_ = crop.frames.count == 1 ? "frame" : "frames"
            return "\(crop.count) \(one ? "key" : "keys") outside the block's new length \(one ? "was" : "were") removed (\(where_) \(Self.list(crop.frames))). Undo brings \(one ? "it" : "them") back."
        case .moveOutsideTransformBlock(let frame):
            return "Frame \(frame + 1) is outside this transform layer's bar, and it only moves things where its bar is — scrub to a frame inside the bar, or drag the bar's edge out to here."
        case .effectBoxOutsideBlock(let frame):
            return "Frame \(frame + 1) is outside this layer's bar, and the effect only applies where its bar is — scrub to a frame inside the bar, or drag the bar's edge out to here."
        }
    }

    /// `[9]` → "9"; `[4, 9]` → "4 and 9"; `[4, 9, 12]` → "4, 9 and 12". Frames are shown 1-based, as
    /// the ruler and the "Frame N/M" label show them — the model's frame 0 is the artist's frame 1.
    private static func list(_ frames: [Int]) -> String {
        let shown = frames.map { String($0 + 1) }
        switch shown.count {
        case 0: return ""
        case 1: return shown[0]
        default: return shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
        }
    }

    /// The one-tap fix, where the blocker has one. Both surviving actions are the ones the modal
    /// alerts offered; losing them to the banner would have made the new presentation strictly worse
    /// than the old one for exactly the artists who needed the message.
    ///
    /// **`noDrawingSurface` has none, and deliberately.** Its alert never offered an action either:
    /// switching layers is the only way forward and the artist can already see and do that behind the
    /// banner — which is now literally true rather than nearly true, since the banner does not dim
    /// the panel it is telling you to use.
    ///
    /// **The history notices have none either.** They report what already happened rather than
    /// asking the artist to decide something — the undo/redo *is* the action, and there is nothing
    /// left for a button to do once the banner is up.
    var actionTitle: String? {
        switch kind {
        case .noLayers:         return "Add Layer"
        case .hiddenLayer:      return "Show"
        case .noDrawingSurface, .scene3DNotDrawable: return nil
        case .historyUndo, .historyRedo: return nil
        // Nor this one, for the same reason: the fix is to tap somewhere with paint on it, which the
        // artist can already see and do behind the banner.
        case .nothingToPick:    return nil
        case .nothingPaintedThere: return nil
        // Nor this one, and here the reason is that the fix is a *choice* the artist has to make with
        // the canvas in front of them — patch the gap, redraw the loop, or raise Gap Closing on the
        // slider that is already on screen. None of the three is a button this banner could press.
        case .nothingEnclosed:  return nil
        // Nor this one, and for the neighbouring reason: the fix is a choice between three rules the
        // artist is already looking at, or a loop only they can redraw.
        case .nothingWhollyInside: return nil
        // Nor this one: the fix is a switch the artist is already looking at.
        case .nothingToSubtractFrom: return nil
        // Nor this one, for its twin's reason: the picker is already on screen.
        case .nothingTappedToSubtractFrom: return nil
        // Nor this one, and for the same reason once more: the fix is to scrub to a drawn cel, which
        // is a move on the timeline the artist can already see.
        case .cannotEditDerivedSelection, .cannotMoveDerivedFrame, .cannotLiquifyDerivedFrame: return nil
        // Nor this one: nothing is wrong, and the change lands on its own.
        case .editShownOnRelease: return nil
        // Nor this one. "Select the rest of the group" is a loop only the artist can draw, and the
        // alternative a button could offer — widen the selection to the whole group for them — is a
        // Move they did not ask for on ink they did not point at.
        case .onlyPartOfAnAnimationGroup: return nil
        // Nor this one, and the same argument once more from the other side. "Drop the rest of the
        // loop" is a loop only the artist can redraw, and the button that would do it for them —
        // narrow the Move to one of the groups — is a Move on ink they did not choose, and there is
        // no way for a button to know which group they meant.
        case .animationGroupNotAlone: return nil
        // Nor this one: the artist's next stroke or the next backgrounding will retry the save on its
        // own, and there is no button here that would do anything a retry doesn't already do.
        case .saveFailed:       return nil
        // Nor either resize notice. The refusal's fix is to find the damaged fill, which is a look
        // rather than a tap; the resample one reports what already happened, and undo is on the top
        // toolbar where it always is.
        case .resizeRefused, .flipRefused, .resizeResampled: return nil
        // Nor this one. It reports what already happened, and the one thing a button could offer —
        // undo — is on the top toolbar where it always is.
        case .mergedAsPixels:   return nil
        // Nor this one. Neither of the two fixes it names is a button: "a smaller canvas" is a
        // decision about the document the artist has to make with it in front of them, and "close
        // other apps" is not this app's to do.
        case .fillNeedsMoreMemory, .liquifyNeedsMemory: return nil
        case .fillsMended, .noFillGapsToMend, .fillMendingExceedsBudget: return nil
        case .drawingSourceUnavailable, .rasterStorageFull, .nodeInputLimit, .soundUnavailable: return nil
        // Nor this one. An unreadable file has no fix this app can offer, and a crop with nothing
        // decodable in it is undone from the block's own edge handles or Adjust Speed row, neither
        // of which is a button this banner could press on the artist's behalf.
        case .videoBakeRefused, .videoTimingRefused: return nil
        case .repeatPeriodRefused: return nil
        // Nor this one: "no picture yet" is fixed by waiting for the laptop, which is not a button.
        case .streamBakeRefused: return nil
        // Nor this one, for the same reason: neither of its cases names a thing a button could do.
        case .poseBakeRefused: return nil
        // Nor these three. A refusal names a state of the layer, not a tap; the leftover list reports
        // what already happened (undo is on the top toolbar); and a drawing laid onto a layer with no
        // drawing has no other layer to be offered.
        case .bakeRefused, .bakedWithLeftovers, .mergeNeedsADrawingBelow: return nil
        // Nor this one, and each of its six cases fails the button test for its own reason. Two
        // name a thing to do *while recording* — open a layer's effect settings, move the slider —
        // which is not an action after the fact; one says the take was too short, whose fix is to
        // record for longer; `notRecordable` asks for a pencil somewhere else, which is not a tap
        // anything here could make; and `noTarget` could offer "Add Layer", except that an artist
        // with no layer at all is not mid-take and the layer panel is already on screen.
        case .recordingRefused: return nil
        // Nor this one, and here it is the sentence itself that rules the button out: what it asks
        // for is a pencil on a slider, which is the one thing in this app no button can do.
        case .recordingArmed:   return nil
        // Nor either of the membership notices. The success one reports what already happened and the
        // only thing a button could offer — undo — is on the top toolbar where it always is; both
        // refusals name a frame to scrub to or ink to leave out of the loop, and neither is a tap this
        // banner could make on the artist's behalf.
        case .animationGroupMembershipChanged, .animationGroupEditRefused: return nil
        // Nor this one, for `.mergedAsPixels`' reason: it reports what already happened, and the one
        // thing a button could offer — undo — is on the toolbar where it always is. The sentence
        // says so.
        case .keyframesCropped: return nil
        // Nor this one. Both ways out are on the timeline the artist is already looking at — a scrub
        // or a handle drag — and neither is a tap this banner could make for them without deciding
        // which of the two they meant.
        case .moveOutsideTransformBlock: return nil
        case .effectBoxOutsideBlock: return nil
        }
    }

    /// **Something went wrong** — the notices `CanvasNoticeBanner` marks with the warning triangle, as
    /// against guidance about what the artist's own gesture caught or reports of what an action did.
    /// Every one raised saves the flight recorder's last 90 seconds (`CanvasManager.raise`; TODO.md
    /// queue (13), owner, Dec 2: a recording every time an error notice appears), so the report is on
    /// the iPad before anyone asks for it.
    var isFailure: Bool {
        switch kind {
        case .saveFailed, .resizeRefused, .flipRefused, .fillNeedsMoreMemory, .liquifyNeedsMemory, .fillMendingExceedsBudget,
             .drawingSourceUnavailable, .rasterStorageFull, .videoBakeRefused, .videoTimingRefused,
             .repeatPeriodRefused, .poseBakeRefused, .bakeRefused, .mergeNeedsADrawingBelow, .soundUnavailable:
            return true
        case .noLayers, .hiddenLayer, .noDrawingSurface, .scene3DNotDrawable, .historyUndo, .historyRedo, .nothingToPick,
             .nothingPaintedThere, .nothingEnclosed, .nothingWhollyInside, .nothingToSubtractFrom,
             .nothingTappedToSubtractFrom, .cannotEditDerivedSelection, .cannotMoveDerivedFrame, .cannotLiquifyDerivedFrame,
             .editShownOnRelease, .onlyPartOfAnAnimationGroup, .animationGroupNotAlone, .resizeResampled,
             .mergedAsPixels, .fillsMended, .noFillGapsToMend, .nodeInputLimit, .streamBakeRefused,
             .bakedWithLeftovers, .recordingRefused, .recordingArmed, .animationGroupMembershipChanged,
             .animationGroupEditRefused, .keyframesCropped, .moveOutsideTransformBlock, .effectBoxOutsideBlock:
            return false
        }
    }

    /// The banner's `accessibilityValue` — what `CanvasNoticeBanner` puts on the identifier instead
    /// of the sentence, so a test can assert on the case rather than the wording (see `Kind`'s doc).
    /// Matches the three blocker cases' old `String`-enum `rawValue` verbatim, so the existing
    /// `LayerUITests` assertion against `"noDrawingSurface"` still passes unchanged.
    var code: String {
        switch kind {
        case .noLayers:         return "noLayers"
        case .hiddenLayer:      return "hiddenLayer"
        case .noDrawingSurface: return "noDrawingSurface"
        case .scene3DNotDrawable: return "scene3DNotDrawable"
        case .historyUndo:      return "historyUndo"
        case .historyRedo:      return "historyRedo"
        case .nothingToPick:    return "nothingToPick"
        case .nothingPaintedThere: return "nothingPaintedThere"
        case .nothingEnclosed:  return "nothingEnclosed"
        case .nothingWhollyInside: return "nothingWhollyInside"
        case .nothingToSubtractFrom: return "nothingToSubtractFrom"
        case .nothingTappedToSubtractFrom: return "nothingTappedToSubtractFrom"
        case .cannotEditDerivedSelection: return "cannotEditDerivedSelection"
        case .cannotMoveDerivedFrame: return "cannotMoveDerivedFrame"
        case .cannotLiquifyDerivedFrame: return "cannotLiquifyDerivedFrame"
        case .editShownOnRelease: return "editShownOnRelease"
        case .onlyPartOfAnAnimationGroup: return "onlyPartOfAnAnimationGroup"
        case .animationGroupNotAlone: return "animationGroupNotAlone"
        case .saveFailed:       return "saveFailed"
        case .resizeRefused:    return "resizeRefused"
        case .flipRefused:      return "flipRefused"
        case .resizeResampled:  return "resizeResampled"
        case .mergedAsPixels:   return "mergedAsPixels"
        case .fillNeedsMoreMemory: return "fillNeedsMoreMemory"
        case .liquifyNeedsMemory: return "liquifyNeedsMemory"
        case .fillsMended: return "fillsMended"
        case .noFillGapsToMend: return "noFillGapsToMend"
        case .fillMendingExceedsBudget: return "fillMendingExceedsBudget"
        case .drawingSourceUnavailable: return "drawingSourceUnavailable"
        case .rasterStorageFull: return "rasterStorageFull"
        case .soundUnavailable: return "soundUnavailable"
        case .nodeInputLimit: return "nodeInputLimit"
        case .videoBakeRefused: return "videoBakeRefused"
        case .videoTimingRefused: return "videoTimingRefused"
        case .repeatPeriodRefused: return "repeatPeriodRefused"
        case .streamBakeRefused: return "streamBakeRefused"
        case .poseBakeRefused: return "poseBakeRefused"
        case .bakeRefused: return "bakeRefused"
        case .bakedWithLeftovers: return "bakedWithLeftovers"
        case .mergeNeedsADrawingBelow: return "mergeNeedsADrawingBelow"
        // One code for all four, matching `videoBakeRefused`'s precedent: a test asserting a take was
        // refused reads this, and a test that cares *which* refusal reads `RecordingRefusal` off the
        // model, where the fast tier can compare the case itself rather than a string.
        case .recordingRefused: return "recordingRefused"
        case .recordingArmed:   return "recordingArmed"
        // **Three codes rather than one, and one of them is the *kind* of edit.** `videoBakeRefused`'s
        // precedent says a refusal gets one code and a test that cares which reads the model — that
        // holds for the refusal here. The success one is different: an add, a remove and a move are
        // three different things to have happened, and the whole reason the notice exists is that the
        // canvas looks identical after all three, so a test with only `"…Changed"` to read could not
        // tell them apart at all.
        case .animationGroupMembershipChanged(let edit):
            switch edit {
            case .joined: return "animationGroupJoined"
            case .moved:  return "animationGroupMoved"
            case .left:   return "animationGroupLeft"
            case .joinedGroupThatIsNotAnimatedHere: return "animationGroupJoinedStaticGroup"
            }
        case .animationGroupEditRefused: return "animationGroupEditRefused"
        case .keyframesCropped: return "keyframesCropped"
        case .moveOutsideTransformBlock: return "moveOutsideTransformBlock"
        case .effectBoxOutsideBlock: return "effectBoxOutsideBlock"
        }
    }

    /// How long the banner stays up before dismissing itself.
    ///
    /// Long enough to read a short sentence twice at a glance, short enough that it is gone before an
    /// artist who ignored it reaches for the next stroke. A notice carrying an action gets longer:
    /// the artist has to notice it, read it, and decide to reach for a button, and a banner that
    /// vanishes mid-reach is worse than no button at all.
    var duration: TimeInterval { actionTitle == nil ? 2.6 : 4.0 }
}
