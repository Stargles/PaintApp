# Film and sound — TODO (28) audio and (30) the film editor, designed together

Status: **design (2026-12-06), §8 answered by the owner Dec 6; F1, the headless sound core, built on `tmp/dec6-f1`; F5,
the film model and package, built on `tmp/dec6-f5`; F2, the Apple media answers, built on `tmp/dec6-f2`; F3, the sound transport, built on `tmp/dec7-f3`; F4a, shot sound saved and imported, built on `tmp/dec7-f4a`; F4b, shot sound rows on the timeline, built on `tmp/dec7-f4b`; F6, shot previews, built on `tmp/dec7-f6`** (§6).
Nothing here re-opens a ruling in RENDER.md, SCHEDULER.md, KEYFRAMES.md §2 or VIDEO.md §2 — where this design leans on
one, it names it.

## 0. The recommendation in one paragraph

**A drawing document is a shot. A gallery folder has a film.** Opening a folder's *Film* shows an edit screen: the
shots as clips on one picture track, in order, each trimmable, and any number of sound tracks under them where sound
can run across cuts. Each shot can also carry its own **sound rows** on its own timeline, below its layers — never in
the Layers panel — and those travel with the shot wherever the film puts it. The film plays in real time from a small
preview render each shot keeps inside its own file, with the **sound card's clock driving the picture** so they cannot
drift, and exports one MP4 with sound at a delivery size the artist picks. Every Apple media call (play sound, decode
sound, write a movie) sits behind three small interfaces in `Platform/`, the way the scheduler's `Executor` already
does; the film and sound model is plain Swift. Nothing about existing documents or folders changes until the artist
opens a Film.

---

## 1. What exists

### 1.1 Gallery, folders and documents

- **A document is a package** `<Name>.paintproj` with `manifest.json` (`Models/ProjectManifest.swift`) and content
  directories `drawings/`, `images/`, `videos/` (`Services/ProjectPackageLayout.swift`, `Role`). It is identified by
  `ProjectManifest.id: UUID`; `ProjectBackupManager.manifestID(at:)` reads it and `PackageRenameGate.currentLocation(of:projectID:)`
  follows a rename.
- **The library root** is `ProjectLocation.currentRoot` (the app folder, or a folder the artist chose in Files —
  TODO (36)), holding `Projects/`, `Backups/` and `Trash/`. Saves are atomic (stage → validate → swap,
  `ProjectBackupManager`), with versions (`VersionRetention`) and Recently Deleted.
- **A gallery folder is a plain directory and carries no data of its own.** `ProjectStore.ProjectFolder` is
  `url`, `name`, `projectCount`; `listFolders`, `createFolder`, `renameFolder`, `deleteFolder` (trashes each project
  then `rmdir`s the shell), `moveProject(at:into:)`. `ProjectBackupManager.subfolders(of:)` lists every non-dot
  directory whose extension is not `paintproj` — **so any new package type would show up as a folder tile unless it is
  excluded there.** The gallery remembers the folder it was in (`AppSettings.galleryFolder`).
- `ContentView` holds **one** `CanvasManager` in `@State`; `openProject` replaces it, `returnToGallery` saves and
  calls `closeFrameBaker()`. Only one document is ever open. `ProjectStore.load(from:)` / `loadInBackground(from:)`
  build a `CanvasManager` from a package without any view.
- **Naming trap:** in the code and the docs, "scene" means *one document* (`SceneRecording`, "a Test1-shaped scene",
  "scene length"). In the owner's film vocabulary a scene is a *folder of shots*. New code below never says "scene"
  for a document or for a folder; the artist's words appear only in UI strings.

### 1.2 The document's length, rate and timeline

- `CanvasManager.fps` (clamped to `fpsRange` 1…60, saved as `ProjectManifest.fps`). **There is no stored scene
  length**: `contentEndFrame` is the last cel's end, recomputed (TODO (50)); playback runs
  `playbackStartFrame…playbackEndFrame` (the loop markers, else the content).
- `AnimationTimeline` (SwiftUI, 1.6k lines) hosts the transport, onion/loop/record/fps/graph/interpolate buttons
  (written out twice: `collapsedBar` and `miniToolbar`, KEYFRAMES §2.22's warning), the pinned name column and
  `TimelineTrackView` (UIKit, 3k lines, draws rows with `UIRectFill`). Rows come from
  `CanvasManager.layerStackRows` (`LayerStackRow`: `.folder`, `.layer`) and their heights from `TimelineRowLayout` —
  the one place both columns agree. Block edge drags crop (`resizeCelLeftEdge`/`resizeCelRightEdge`, VIDEO §2.2);
  the block menu is a popover (`TimelineMenu`). `TimelineBakeBar` marks **unbaked** frames in amber (RENDER §3.7:
  ink marks what is not ready).
- **The bottom dock** (`Views/BottomDock.swift`, `DrawingView`'s `.bottomDockCard`) is where Move, Select, text and
  effect settings dock above the timeline; TODO 191 moves `InterpolateBar` (today mounted in `AnimationTimeline`)
  onto it, with the replace-not-stack rule.
- `CanvasManager.isRecording` / the record button are **KEYFRAMES §5's value takes**, not sound. A future "record
  voice" must not reuse that name.

### 1.3 Playback

`PlaybackClock` (`Engine/PlaybackClock.swift`) derives frames from elapsed time (`framesDue`, `take`, `rebase`), so a
late tick skips and nothing drifts. It is Foundation-only and is handed every time by its caller:
`CanvasManager.playbackNow` is an injectable closure (`Date.timeIntervalSinceReferenceDate` today), ticked by a
main-run-loop `Timer` at 3× the frame rate (`playbackTickOversample`). `play()`, `stopPlayback()`, `holdPlayback()` /
`releasePlaybackHold()` (a finger on the canvas pauses, then stops for a stroke), `tickPlayback()`,
`advancePlayback(by:)`. RENDER §3.7 already says the hoist was made for TODO (28). **That closure is the whole seam
audio sync needs** (§4.2).

### 1.4 Frame store, baker, kept bakes

- `FrameBaker` (owned by `CanvasManager`, lazy) composites frames on the scheduler to `FrameBakeStore`
  (`Library/Caches/PaintApp/bakes/<projectID>/<resolution>/`), content-addressed by `FrameBakeKey` (no `frame` in it,
  so a hold is one file). **Bake file format v2** (`Engine/BakeFile.swift`): each file holds the frame twice — full and
  half (`BakeLevel`) — as 512² LZ4 tiles. `DecodedFrameRing` holds frames ahead of the playhead under
  `frameRingByteBudget`. Dirty marking is a sweep (`FrameBaker.syncDirty`) over `StructuralStamp` and cel versions.
- **Kept bakes already exist** (`Engine/KeptBakes.swift`, SCHEDULER_DESIGN §7, owner ruling 2026-11-26): with the app
  setting *Keep Baked Frames* on *All Frames* (`AppSettings.keptFrames`; since F6 it has three options — Off,
  **Previews** (the default, Q7) and All Frames), a save clones
  the clean frames into `<package>/bakes/<resolution>/<token>/<frame>.pbk`, where `token` is the SHA-256 of the
  package's `manifest.json` — so a set is valid exactly for the saved document it was made from. Holds are
  `clonefile`s (no second copy on APFS). The whole library obeys `BakeDiskLimit` (min(4 GiB, 10 % of free), 2 GiB kept
  free). **This is what lets a film read a closed shot's pictures without opening it** (§4.1).
- TODO 32's viewport design (`tmp/dec6-viewport`, docs/VIEWPORT_RENDER.md, not merged) proposes bake file v3 with *n*
  levels in the same tile directory. A film preview is one of those levels (§4.1), so the two must agree.

### 1.5 Export

`Engine/FrameExport.swift` (pure: frame range, BGRA/PNG conversions, `Kind`). The container was `VideoFrameWriter` in
the same file, with no audio input; since F2 it is `Platform/AppleMovieWriter` (`MovieWriter`) — the only
`AVAssetWriter`: H.264 `.mp4`, `kCVPixelFormatType_32BGRA`, `CMTime(value: index, timescale: fps)`, AAC sound by sample
count. `Engine/FrameExportSession.swift` walks `playbackStartFrame…playbackEndFrame`, reads only
`FrameBakeStore.loadDecoded` (RENDER §2.1: export re-renders nothing), steers the baker with `exportFocus`, delivers
through `PhotosDestination` (a protocol — Photos is a seam already), the share sheet and Send to Computer.
`Views/ExportSheet.swift` is the sheet. VideoToolbox refusing a size is reported, never faked (`MovieWriteFailure`).

### 1.6 Video in a shot, and the audio seam it left

VIDEO.md: an imported clip is a `VectorVideoElement` in its own vector layer, cropped in **source time**
(`sourceStart`/`sourceEnd` as `SourceTime` — a normalised rational, `Codable`, deliberately not `CMTime`), with
`speed` and `mappedFrameRate` (TODO (105): halving the document's fps plays the clip twice as slow).
`VideoFrameMap` is the one time map; `VideoFrameReader`/`VideoFrameSource` decode with `AVAssetReader`.
**VIDEO §2.6/§6: no audio is decoded, and the seam is built** — the source file is copied whole with its sound
track, the crop is in source time, speed is a field, and an audio map is a sibling of the frame map.
`import AVFoundation` appears in three files: `VideoFrameReader.swift`, `VectorLayer.swift`, `FrameExport.swift`.
**No file plays or decodes sound.**

### 1.7 The platform seams already in the tree

`Platform/AppleExecutor.swift` (`Executor`), `AppleMachine.swift` (`Machine`), `AppleDisk.swift` (`DiskSpace`), plus
`PhotosDestination` in the export session. `tools/check-scheduling-seam.py` keeps the scheduler core free of
Dispatch/UIKit and lets only `AppleExecutor` make a queue, with an allowlist that only shrinks. §5 copies this shape.

### 1.8 The recorder

`Debug/SceneRecording.swift` reflects the model (`SceneReflection`, `Mirror`) into `scene`, `celTable`, `editor`,
`tools`, `elements`, `bakeBar`, `selection`, `undo` events; class-typed properties are written as `{"$class":…}`.
`SceneRecordingLogicTests` fails on a stored property it does not hold, a new class-typed property, or a
`ProjectManifest` field it neither records nor excludes with a reason. **Every stored property this design adds to a
document is therefore recorded with no recorder edit if it is a value type**; the film screen is a new place and needs
new events (§6, step F7).

---

## 2. The model

### 2.1 Folders, shots, films

| The artist sees | It is | Stored as |
|---|---|---|
| a **shot** | one drawing document, exactly as today | `<Name>.paintproj`, unchanged |
| a **scene**, an **episode**, or just a folder | a gallery folder | a directory, unchanged |
| the folder's **Film** | the edit of that folder: its shots (and, later, its sub-folders' films) in order, plus sound | `<Folder>/Film.paintfilm`, a package (§2.6) |

- **Existing documents and folders change nothing.** No document is rewritten, nothing migrates, no repair runs. A
  folder gains a *Film* button (on its tile's menu, and in the folder's own toolbar); a folder that has a film shows
  its running time on its tile. A folder without one shows nothing new.
- **A film starts as the folder's shots in gallery order, each at full length** (seeded the first time Film is
  opened). A shot created inside a folder that has a film is appended to its end (Q3 can say otherwise). A shot
  deleted from the gallery leaves its clip as a red *missing shot* card of the same length; restoring it from Recently
  Deleted reconnects it.
- **A clip can use part of a shot**, and two clips can use two parts of one shot, so an artist who animates several
  cuts in one document is covered without a "shots inside a document" feature (Q2).
- **Whether a folder is called a scene or an episode is a label, not a type.** Depth carries the meaning: a scene's
  film holds shots; an episode's film holds its scenes' films (step F10, nested clips) plus the music that crosses
  scene changes. Q1 and Q10.

### 2.2 The film (edit)

```
FilmEdit                      — a value type; plain Swift, no AVFoundation (§5)
  id, name
  rate: Int                   — frames per second of the film (default: the folder's shots' common fps, else 24)
  delivery: DeliverySize      — the export size (Q8), and how a shot of another shape fits (fit / fill)
  picture: [ShotClip]         — ONE picture track, magnetic: clips abut, order is the cut
  sound:   [SoundTrack]       — any number
ShotClip
  id
  source: .shot(ShotRef) | .film(FilmRef) (F10) | .gap(frames) | .card(text, frames) (later: titles/black)
  sourceIn: Int, sourceOut: Int?   — in the SHOT's frames; sourceOut nil = "to the shot's end" (§2.5)
  transitionIn: Transition?        — later (Q9)
ShotRef: projectID: UUID, pathHint: String  — relative to the film's folder (§2.6)
```

**One magnetic picture track, not free video tracks.** On a touch screen the most common edits — reorder, trim,
delete — should never leave a hole or overlap; Final Cut's primary storyline does exactly that, and an anime cut list
*is* a single sequence of cuts. A deliberate pause is a `.gap` clip (black) the artist inserts. Picture layering
(a second picture track over the first) is not proposed: compositing belongs in the shot, where the layers are.

### 2.3 Sound clips — one type for both places

```
SoundTrack   id, name, volume (dB), isMuted, isSolo, clips: [SoundClip]
SoundClip
  id, asset: SoundAssetID         — a file in the owning package's audio/ (copied whole, VIDEO §6's rule)
  start: SourceTime               — in FRAMES of the owning timeline, rational (sub-frame allowed, snaps to frames)
  sourceIn, sourceOut: SourceTime — seconds into the file (VIDEO §4.1: crop in source time)
  gain: Double (dB), fadeIn, fadeOut: SourceTime (seconds), fade shape (later)
  anchor: .free | .attached(clipID, offset)   — film only (§2.4)
  volumeKeys: AnimationCurve?     — later (F10), reusing the graph editor's curve
```

**`start` is in frames, the length is in real time.** A sound sits *on a drawing* — the bang on frame 37 — so when the
artist changes a shot from 24 to 12 fps the bang stays on the same drawing (consistent with TODO (105), where a video
follows the frames), but the sound itself is never stretched or pitched. The same `SoundClip` type lives in a shot's
manifest and in a film; only `anchor` is film-only. `SourceTime` (VIDEO §4.1) is reused, not re-invented.

### 2.4 Film sound across cuts, and shot sound inside a shot

There are two homes for sound, and the rule for which is simple: **a sound that belongs to one shot lives in the shot;
a sound that crosses a cut, or belongs to the film's pacing, lives in the film.**

- **Shot sound rows** (TODO (28) proper) are rows at the bottom of the shot's own timeline, below the layers, never in
  the Layers panel (*"sound layers that only appear on the timeline"*). They play when the shot plays, are cropped by
  the shot clip's in/out in the film, and travel with the shot when the film is reordered. In the film screen they
  are drawn as a thin waveform strip inside the shot's clip (the way an NLE shows a clip's own audio), editable by
  opening the shot.
- **Film sound tracks** run under the picture track and are free of it: a J-cut (the next shot's dialogue starts
  before its picture) and an L-cut (the last shot's sound carries over the cut) are simply a film sound clip
  overlapping a cut — the owner's *"a sound needs to be played in between shots"*. By default a film sound clip
  **attaches** to the shot clip it starts under (`anchor: .attached`), so reordering shots carries their dialogue
  along; dragging it far detaches it (Final Cut's connected clips; Q4 can choose Premiere's free tracks instead).
- **In a shot, the film's sound that falls under that shot is heard and shown** as greyed *Film* rows above the shot's
  own sound rows, including a little before and after the shot (handles), so lip sync and music timing are done in
  context (Q5). Read-only at first: changing film sound from inside a shot would be one undo spanning two files.
- **Imported video's sound** (VIDEO §6) becomes, later, a shot sound clip that the import adds muted (Q11).

### 2.5 When a shot changes under a film

The film refers to a shot by id and frame numbers and reads its length and pictures afresh whenever the film opens or
the shot is saved. So:

| Change in the shot | What the film does |
|---|---|
| redrawn | nothing to the cut; the clip shows the new drawing once the shot's preview is re-rendered (§4.1) |
| lengthened at the end (`contentEndFrame` grew) | an **untrimmed** tail (`sourceOut == nil`) grows, and everything after it moves later — attached sound with it (Q3). A trimmed tail stays where the artist put it |
| shortened past the clip's out | the clip shortens to what exists and the cut closes up; a notice in the film screen names the shot |
| frames inserted in the middle | the in/out are frame numbers, so the content after the insert slides; no editor can know what was "meant" — this is stated, not solved |
| fps changed | the clip keeps its frames and plays at the shot's own speed (§4.4) |
| renamed, moved to another folder | the clip still finds it (by id); moving it out of the film's folder tree keeps the clip, marked *outside this folder* |
| deleted | *missing shot* card; restore reconnects |
| canvas resized | fitted to the delivery size by the film's fit rule |

### 2.6 Storage

- `<Folder>/Film.paintfilm/` — `film.json` (`FilmEdit`), `audio/` (copied sound files), `peaks/` (waveform caches,
  derived, safe to delete). Saved through the same staged, validated, swapped write as a document, with versions and
  Recently Deleted (`ProjectBackupManager`, `VersionRetention`); `subfolders(of:)` must exclude `paintfilm`.
- **Shot references resolve path-hint first, id second.** The path hint (relative to the film's folder) disambiguates
  a folder duplicated in Files, where two packages carry the same `ProjectManifest.id`; the id finds a shot that was
  renamed or moved in the app. A library-wide id index is cached, rebuilt by the existing launch walk.
- **Shot sound** is a new optional `ProjectManifest` field (`soundTracks`, absent = none — the manifest's
  absence-is-the-migration idiom) and a new `ProjectPackageLayout.Role.sound` → `audio/`. Old packages read as "no
  sound" and need no repair; a round-trip against a package the previous build wrote is the gate (AGENTS rule).
- **Sound never reaches a pixel**, so it must not enter `FrameBakeKey`, `SandwichKey` or `StructuralStamp`. A test
  pins that a sound edit dirties no frame — otherwise every volume nudge would re-bake the whole shot.

---

## 3. The film screen

### 3.1 Layout (iPad 9 landscape, 1080×810 pt)

- **Top: the monitor** — the frame under the playhead, letterboxed to the delivery shape, ~60 % of the height. Under
  it the transport: play/pause, step ±1 frame, jump to previous/next cut, timecode and frame, loop range.
- **Bottom: the tracks**, sharing one ruler: the picture track (clip = first-frame thumbnail + shot name + a waveform
  strip of the shot's own sound), then the sound tracks with waveforms. Pinch zooms time (the timeline's
  `TimelineZoomGesture`); two-finger drag pans; the playhead is dragged on the ruler (`TimelineRulerStrip`).
- **A clip's settings dock at the bottom of the screen** (`BottomDock`'s card): volume, fades, mute, *Open Shot*.
- Back returns to the gallery folder. *Open Shot* opens the shot in the drawing view with a *Back to Film* button and
  the playhead at the clip's in-point.

### 3.2 The standard workflow, mapped

| Workflow | Gesture here | First version? |
|---|---|---|
| import sound from Files (mp3, m4a/aac, wav, aiff, caf) | **+** on a sound track → the iPad's Files picker → lands at the playhead | **yes** |
| add a shot | **+** on the picture track → pick a shot in this folder, or *New Shot* (made in the folder, opens it) | **yes** |
| select | tap a clip | **yes** |
| move | drag a clip. Picture: reorder with ripple (others make room). Sound: free, snapping | **yes** |
| trim | drag a clip's edge — the timeline's own crop gesture (VIDEO §2.2). Picture: ripple trim | **yes** |
| split | clip menu → *Split at Playhead* (VIDEO §2.7's verb) | **yes** |
| delete / ripple delete | clip menu → *Delete* closes the gap (picture always; sound leaves the gap) | **yes** |
| J- and L-cuts | a film sound clip dragged across a cut; attached to the shot it starts under | **yes** (falls out of §2.4) |
| clip volume, mute, solo | dock card slider; track header buttons | **yes** |
| fades | drag the fade handle at a sound clip's top corner | **yes** |
| waveforms | drawn from a peak cache built off main (R2), at the zoom's resolution | **yes** |
| snapping | to cuts, the playhead and clip edges, frame-exact; on by default, a toggle | **yes** |
| play the whole film in real time, with sound | play | **yes** |
| undo / redo | the film's own history, one step per gesture | **yes** |
| export MP4 with sound | Actions → Export Film | **yes** |
| volume changes over time (keys) | the graph editor's drawer under a track (KEYFRAMES §2.17's shape, `AnimationCurve`) | later (Q9) |
| hear sound while scrubbing | short grains at the playhead while the ruler is dragged | later (Q9) |
| record voice into a track (scratch dialogue) | mic button on a track header | later (Q9) |
| cross-dissolve, fade to black | `ShotClip.transitionIn` | later (Q9) |
| titles/black cards, nested scene clips in an episode | `.card`, `.film` sources | later (F10) |

### 3.3 Shot sound in the shot's own timeline

Sound rows are a new `LayerStackRow` case (`.sound(id)`), placed below the layer rows by `TimelineRowLayout` (the one
place row heights are decided), drawn by `TimelineTrackView` as a waveform in the block, and touched with the
timeline's existing idioms: tap for the block popover (Split, Delete, Volume…), drag edges to crop, drag body to move.
Import is a *Sound* row in the timeline's add menu. A selected sound clip's volume and fades dock in the bottom dock
card — the same dock TODO 191 moves the interpolate bar onto, so this waits for 191 to land (§6). Film rows (§2.4)
draw greyed above them. The Layers panel never lists sound.

---

## 4. Playback and export

### 4.1 Where the film's pictures come from: each shot's preview

A film plays shots that are not open, so it cannot use a `FrameBaker` (one per open document, in `Library/Caches`,
dumped at launch — RENDER §2.11). It reads **kept bakes** (§1.4), at a preview level:

- **Every shot keeps a preview of its frames inside its own package** at a level sized for a monitor (the half level
  of BakeFile v2 today; the matching pyramid level once VIEWPORT_RENDER's v3 lands), written on save the way kept
  bakes are promoted now, whatever the *All Frames* choice — **unless Keep Baked Frames is Off** (Q7's answer: the
  preview is that setting's third option, *Previews*, on by default). Holds cost nothing (`clonefile`).
  Valid exactly while its token matches the shot's `manifest.json`.
- **Engineering ruling (F6): the level is data.** A preview frame is one level ℓ of the frame's pyramid
  (`PictureSource`'s rule), recorded in its file; every caller asks for `ShotPreviewLevel.monitor`, never "half".
  Today that answers v2's half level (`bakeLevel`), and the preview's tiles are **copied byte for byte out of the
  bake file** (no decode, no re-encode). V6 (bake file v3) changes only which level `monitor` names and where its
  tiles are read from; F6's callers, the file and `ShotFrameSource` do not change.
- **Reading a preview frame is a file read and an LZ4 decode**, the bake's own read path (`loadDecoded` → ring):
  MEASURED 1.5–3.1 ms for a full 2048×1024 frame on the iPad 9 (RENDER §3.5); a half-level frame is a quarter of
  those bytes. The film keeps its own `DecodedFrameRing` ahead of the playhead, crossing cuts naturally because it
  walks film frames, not shot frames.
- **This is not rendering below the knob** (RENDER §2.12): the monitor is a picture smaller than the canvas, the
  same as the canvas at fit zoom reading the half level (S2). Export reads the full level (§4.5).
- **A shot whose preview is missing or stale** (never saved since this feature, edited on another device, saved by an
  older build) shows its gallery thumbnail held for its length with the amber *not ready* bar on its clip — the
  timeline's own polarity — while sound plays on. While the film screen is open and no finger is down, an R3 job
  renders stale shots **one at a time**: load the package headlessly (`ProjectStore.loadInBackground`), bake the
  clip's frame range, write the preview, release everything. Cancellable at every frame (SCHEDULER rule 3), admitted
  through the memory manager (rule 5). Q6.

### 4.2 Sound on its own real-time thread, and the clock

- **The sound card's callback is a fifth kind of work that the scheduler does not run**: the OS calls it on its own
  real-time thread every ~5–10 ms (INFERRED from typical 256–512-sample buffers at 48 kHz). It must never lock,
  allocate, touch disk or wait — SCHEDULER rule 1 applied to a thread that is not main. It only mixes already-decoded
  samples from lock-free single-producer/single-consumer rings. SCHEDULER.md gains this as an **A0 "sound" row** in
  §2's table (proposed amendment, ruled by the owner's delegation of the rules).
- **Decode-ahead feeds those rings**: while playing it is **R1** (an underrun is an audible click, and the artist just
  pressed play — rule 3 says R1 is never held by a touch); parked, it is R2 prefetch of the first ~2 s of every clip
  near the playhead so play starts instantly. Window: a few seconds per active clip. Decoded stereo float at 48 kHz is
  384 kB a second (INFERRED, arithmetic), so a 4 s window over eight overlapping clips is ~12 MB — admitted through
  the memory manager like any job.
- **The sound clock drives the picture.** While sound is playing, `CanvasManager.playbackNow` (and the film player's
  equivalent) returns the sound device's *presented* time — samples actually reaching the speaker, i.e. after
  `outputLatency` — instead of `Date`. `PlaybackClock` is unchanged: it already derives the frame from a time it is
  handed, so a late tick skips a picture and **sound and picture cannot drift**, by construction. With no sound
  playing the wall clock stays. Bluetooth headphones add 150–300 ms of output latency (INFERRED); compensating with
  the device's own reported latency is what keeps lips on the dialogue, and the recorder logs the figure.
- Loop range: sound loops with the picture, with a few-millisecond crossfade at the seam so it does not click.
  A finger on the canvas stops playback and sound with it (`stopPlayback` / `holdPlayback`, unchanged).

### 4.3 Real-time across shots

The film player is the document player's shape over a different source: a `PlaybackClock` driven by the sound clock;
each tick maps film frame → (clip, shot frame) through one pure function (`FilmTimeMap`, the sibling of
`VideoFrameMap`), asks the ring, and puts the decoded frame on the monitor; a miss shows the previous picture (RENDER
§2.10). The prefetcher walks the cut list ahead of the playhead, so the next shot's first frames are decoded before the
cut arrives. The sound mixer reads the same cut list (shot sound, cropped by each clip's in/out, plus film tracks).

### 4.4 Frame rates that differ

The film has one rate. A shot at another rate keeps **its own speed**: shot frame for film frame *f* is the nearest at
the same instant, `floor(f · shotFPS / filmRate)` — a 12 fps shot in a 24 fps film shows each drawing for two film
frames; a 30 fps shot drops one frame in five, rounding as `VideoFrameMap` does (ties to the later frame). Its sound
follows real time. A shot whose rate differs is marked on its clip; Q8b.

### 4.5 Export: one MP4 with sound

- **Picture**: walk the film's frames; each frame is the shot's **full level** from its kept bake if valid, else that
  shot is baked headlessly (as §4.1, at full size) before its frames are written. Slow is acceptable (RENDER §2.9).
  Each shot frame is fitted into the delivery size (Q8) with the padding cut away (`CanvasManager.exportRect`'s rule).
- **Sound**: the *same* mixer code as playback, run offline block by block in sample time (AAC 48 kHz stereo), so
  what plays is what exports (RENDER §2.9's "one renderer", for sound).
- **Mux**: `MovieWriter` (§5) with a video and an audio input; video timestamps stay the exact rational
  `CMTime(value: frame, timescale: rate)` `AppleMovieWriter` uses, audio by sample count — no drift over an
  episode.
- **Size**: H.264 encoders cap frame size (around 4096 wide on many devices, INFERRED; MEASURE on the iPad 9 before
  promising one). The owner's 5000² canvas cannot be an H.264 movie at full size; a delivery size (1080p / 4K) is
  both the standard deliverable and the way round it. The existing single-shot export gains the shot's sound in the
  same step (F8).

---

## 5. Modularity — the platform layer

Three interfaces, each answered on Apple platforms by one file in `Platform/`, mirroring `Executor`/`AppleExecutor`:

| Interface (`Engine/Media/`) | What it does | Apple answer (`Platform/`) | Elsewhere |
|---|---|---|---|
| `SoundOutput` | start/stop a pull callback `(frames, into: UnsafeMutablePointer<Float>)`; `sampleRate`, `outputLatency`, presented sample time; route/interruption events | `AppleSoundOutput` — `AVAudioEngine` + `AVAudioSourceNode`, `AVAudioSession` `.playback` | Android AAudio/Oboe; Windows WASAPI |
| `SoundDecoder` | open a file → format, duration; read float PCM at a source time, resampled to the output rate | `AppleSoundDecoder` — `AVAudioFile`/`ExtAudioFile` (+ `AVAssetReader` for a video's sound) | MediaCodec; Media Foundation |
| `MovieWriter` | begin(size, rate, sound format); append frame at index; append PCM at sample; finish | `AppleMovieWriter` — `VideoFrameWriter` moved here and given an audio input | MediaMuxer; Media Foundation sink writer |

- **Everything else is plain Swift**: `FilmEdit`, `SoundClip`, `FilmTimeMap`, the **mixer** (gain, fades, pan,
  summing, clipping — pure functions over `Float` buffers, so the fast tier asserts exact samples), the waveform peak
  builder, the SPSC ring, the decode-ahead planner. Times are `SourceTime` rationals and `Int` frames/samples; no
  `CMTime`, `AVAudioPCMBuffer` or `URL` resolution in the model.
- **A seam check, `tools/check-media-seam.py`**: only `Platform/` may import a media framework (AVFoundation, AVFAudio,
  AVKit, AudioToolbox, CoreAudio, CoreMedia, VideoToolbox), and `Engine/Audio/` + `Engine/Media/` import only Foundation
  and Synchronization and spell no queue, thread or lock. The importers that predate the seam started on
  `tools/media-seam-allowlist.txt`, which only shrinks, like the scheduling seam's: F2 took `FrameExport` off it;
  `VideoFrameReader` and `ScreenStream/H264StreamDecoder` remain.
- The Files picker (`fileImporter`) and the film screen are UI and stay in `Views/`.

---

## 6. Build order

Each step is one worker unless noted, merges alone with a test that fails without it, and deletes what it replaces
(RENDER §2.15). Gates use docs/TESTING.md's fast tier (Debug **and** Release, count reconciled), `tools/playcheck.sh`,
AGENTS bar 7's timed sweep, and the full UI suite before any install.

| Step | What | Gate | Start |
|---|---|---|---|
| **F0** | Owner rulings on §8 | — | **now** |
| **F1** | Headless sound core: `SoundClip`/`SoundTrack`, `SourceTime` reuse, the mixer, peak builder, SPSC ring, decode-ahead planner, the three protocols with test fakes, `check-media-seam.py` + allowlist | fast tier; mixer mutation-tested (fade, gain, sum, clip, sample-exact start) | **F1 built on `tmp/dec6-f1`** (2026-12-06). As built: `Engine/Audio/` — `SoundClip`/`SoundTrack` (`span` → `SoundSpan`, every instant to the first sample at or after it, Int128 exact), `SoundMixer` (+ `SoundVoice`, ring reached unretained), `SoundRing`, `SoundPeakBuilder`, `SoundDecodePlanner` (4 s R1 playing, 2 s R2 parked, 0.5 s minimum top-up); `Engine/Media/` — `SoundOutput`, `SoundDecoder`/`SoundSource`, `MovieWriter`; fakes in `PaintSoftwareUITests/SoundMediaFakes.swift`. Pan is not built (no model field yet); the loop-seam crossfade and the voice-table handoff to the device thread are F3's |
| **F2** | Apple answers: `AppleSoundOutput`, `AppleSoundDecoder`, `AppleMovieWriter` (move `VideoFrameWriter`, add an audio input; `FrameExportSession` switches to the protocol) | fast tier; a logic test decodes bundled 1 s wav/m4a fixtures (duration, samples) and round-trips a movie with sound through `AVAssetReader` (frame count, audio duration within one frame); the existing export UI test | **F2 built on `tmp/dec6-f2`** (2026-12-06). As built: `Platform/AppleSoundOutput` (`AVAudioEngine` + `AVAudioSourceNode`, `.playback` session; the engine refuses an interleaved source node, so the mixer renders into a scratch buffer made at `start` and the callback spreads it per channel; presented time = frames pulled (one atomic) − `outputLatency`; route, interruption and engine-configuration events on main), `Platform/AppleSoundDecoder` (`AVAudioFile` + `AVAudioConverter` to interleaved float at the device's rate and channels, AAC priming dropped, mono to both ears, sequential reads keep the resampler, any other read seeks), `Platform/AppleMovieWriter` (was `VideoFrameWriter`: `begin` starts the writer so a refused size throws there, AAC by sample count, every wait bounded — `MovieWriteFailure.stalled`; callers interleave picture and sound in time order). `MovieWriteFailure` and `SoundOutputFailure` sit in `Engine/Media/`; `FrameExportSession` takes a `makeMovieWriter` (default the Apple one) and names only the protocol; `FrameExport.swift` left the media allowlist. Tests: `AppleMediaLogicTests` (fixtures `sound-sine440-1s.wav/.m4a`), two `FrameExportSessionLogicTests` through the protocol. F1's `SoundAssetID`/`SoundClip`/`SoundTrack`/`SoundLevel`/`SoundSamples` are now `nonisolated` |
| **F3** | Sound transport: the document player takes sound — `playbackNow` from the sound clock while sound plays, decode-ahead as R1/R2 jobs on the scheduler, stop/hold/loop/interruption | fast tier (simulated device clock: no drift over 10 min, latency offset applied, underrun counted); **playcheck**; bar 7's sweep for play/step (frames shown in 10 s of play with and without sound, and edit-to-picture times unchanged) | **F3 built on `tmp/dec7-f3`** (2026-12-06). As built: `Engine/Audio/SoundTransport` (main side: `park` R2 prefetch at the next play's entry, `play` → the moment the entry frame is heard, `recue`/`follow` while the device runs, `hold`, `restart` on a route change, `stop`; decode jobs per request on `Scheduler`, one group per file, `withPeak`-admitted, quarter-second chunks between checkpoints, short reads padded with silence, a misaligned or behind part made again), `SoundCue` (the loop on the device's straight time line: pass *k* starts on `ceil(frames × rate ÷ fps)`, never a sum, so no drift; a clip cut by the loop's end plays 5 ms past it ramping out while a head cut ramps in), `SoundDeck`/`SoundProgram` (the voice-table hand-off: two slots and two atomics, main publishes only once the device has taken the last, so it never waits and lets a table go only when the device has moved two on). F1's `SoundVoice` is now stateless (its cursor is its ring's read count) and `SoundSpan` can be a part of a clip (`part`, `clipOffset`/`clipTail`, `seamIn`/`seamOut`). `CanvasManager`: `wallClock` is the injectable wall clock; `playbackNow()` is the transport's presented time while it sounds, else the wall; `play` starts the clock when the entry frame is heard (the device's latency waited out); a hold silences the running device and its release re-cues 50 ms ahead and rebases there; a rate or loop change mid-play re-cues on the next tick; an interruption stops playback; a route change restarts the device on the same time line; a file or device failure raises `CanvasNotice.soundUnavailable`. `soundTracks`/`soundAssetURL` are the seam F4a fills (in memory, nothing sets them yet), so a document without sound makes no device and plays on the wall clock as before. Tests: `SoundCueLogicTests`, `SoundTransportLogicTests`, `SoundPlaybackLogicTests` (ten minutes against a wall clock 0.1 % fast); Debug run of these and the 16 classes over the files touched, 379 of 379 (= static count); 16 mutations (cue, deck, transport, mixer, `playbackNow`) each turn a test red. Not run here: the full fast tier, Release, playcheck and bar 7's sweep (nothing plays sound before F4a). Not built: a fade on stop (the device stops at once); the recorder's `sound` events (F7) |
| **F4a** | Shot sound, model and play: `ProjectManifest.soundTracks`, `Role.sound` → `audio/`, import from Files, play; recorder (by reflection) and `recording-scene.py`; the "sound dirties no frame" pin | fast tier; round-trip against a package the previous build wrote; UI test seeds a sound (`-uiTestSeedSound`), plays, asserts presented samples advance (exposed on an accessibility value); playcheck + one new playcheck assertion (bar 6) | **F4a built on `tmp/dec7-f4a`** (2026-12-06). As built: `ProjectManifest.soundTracks` (absent when empty, so an old package and a silent one write no key; a present non-list is refused, not read as silence); `ProjectPackageLayout.Role.sound` → `audio/`; a save snapshots every named file that exists (`CanvasManager.soundFilesForSave`) and `writePackage` copies it in (`copyItem`, a clone on APFS; a failed copy is logged and the clip kept, the video rule). `Engine/Audio/SoundImport`: the picked file copied whole into `Application Support/SoundImports` under `<uuid>_sound.<ext>` and measured in its own samples (opened again at the file's own rate when the probe's differs), as an R1 job; `CanvasManager.importSound` lands it on a new track "Sound N" starting on the playhead's frame, one undo step (`.importSound`); `soundFileURL` reads the package's `audio/` (against `projectURL`, so a rename moves nothing) else the staged copy — F3's `soundAssetURL` closure is gone. Add → *Import Sound* (`add.importSoundRow`, `fileImporter` for `.audio`, security-scoped for the job's life). The recorder holds `soundTracks` in the `scene` event by reflection; `recording-scene.py` prints the rows. The play button's accessibility value is `sound <presented samples>` / `silent`. `-uiTestSeedSound` imports ten seconds of silence through the verb. Pins: `SoundDocumentLogicTests` (old package round-trip, sound round-trip, import), `FrameBakerLogicTests.testASoundEditDirtiesNoFrame`, `SoundImportUITests`, and the playcheck's 12 s play now sounds and asserts its presented samples. Not built: deleting an unused file from `audio/` (no clip can be deleted until F4b, and F4b must keep a file an undo step still names); sound rows on the timeline (F4b) |
| **F4b** | Shot sound rows in the timeline: `LayerStackRow.sound`, waveform drawing, move/crop/split/delete, volume and fades in the dock card | fast tier; cold-start XCUITest that imports, trims and plays, screenshot at 1080×810; the timeline's existing UI classes; bar 7 sweep (timeline edits) | **F4b built on `tmp/dec7-f4b`** (2026-12-07). As built: `Engine/Audio/SoundEdit` — pure edits over `[SoundTrack]` in exact fractions: move, head and tail crop (the file's in-point moves with the head; a tail runs out to the file's last sample once its length is known, else only shortens), split (the halves meet on one source instant; the first keeps the fade in, the second the fade out), delete (a row's last clip takes the row), volume (−40…+6 dB) and fades (together never longer than the clip). Rules chosen as a standard editor's: clips on a row never overlap (a move or crop stops at the neighbour), whole frames, at least one frame long. `SoundWaveform` (400 peaks a second and the file's own length) is read off main as an R2 job per file, admitted through the budget (`CanvasManager.requestSoundWaveforms`, `soundWaveforms`). `CanvasManager+Sound`: `timelineRows` (layers, then one `LayerStackRow.sound(id:)` per track — `layerStackRows` and so the Layers panel hold none), `beginSoundGesture`/`updateSoundGesture`/`endSoundGesture` (a drag or slider is one undo step, computed from where it began), menu verbs, `selectedSoundClipID` (recorded in the `selection` event). **F4a's hand-off rule**: `UndoHistory.Action.soundAssets` names every file a step can bring back, and `soundFilesForSave` keeps those as well as the rows' own. Timeline: `TimelineSoundRowView` (covers only the visible window; waveform, fade ramps, edges crop, press-and-drag moves, tap picks, a second tap opens Split at Playhead / Delete; each clip an accessibility element `timeline.soundClip.<row>.<clip>` valued `start … end … [waveform]`), the name column's `timeline.soundName.<name>`, `TimelineLayoutKey.SoundKey`. Dock: `SoundClipBar` (`soundCard.volume`/`fadeIn`/`fadeOut`/`done`), which outranks the interpolate, effect and stream bars and yields to a tool panel and the Move bar. `-uiTestSeedSound` now writes an inaudible 8 Hz wave so a waveform is drawn. Tests: `SoundEditLogicTests` (with the second-import-lands-on-a-new-row test F4a's mutations asked for), `SoundRowsUITests`. Not built: moving a clip to another row, snapping to the playhead or other clips (frame snapping only), track mute/solo controls, a peaks cache on disk (`peaks/` is the film's), a fade handle on the clip itself (the card's sliders set fades) |
| **F5** | Film model and package: `FilmEdit`, `ShotClip`, `FilmTimeMap`, the pure edit operations (insert, reorder, ripple trim/delete, split, attach/detach), value-snapshot undo, `Film.paintfilm` save/versions/trash, id index, `subfolders` exclusion | fast tier; mutation-tested operations; save round-trip; a folder duplicated on disk resolves to its own shots | **F5 built on `tmp/dec6-f5`** (2026-12-06; it uses §2.3's `SoundTrack`/`SoundClip`/`Anchor` from F1, now on main). As built: `Models/Film/` — `FilmEdit` (+ `DeliverySize`, `ShotClip` with `.shot`/`.film`/`.gap`, `ShotRef`/`FilmRef` carrying the source's last-read length and rate, so the cut is a pure function of the value and a missing shot keeps its length), `FilmEditOperations` (insert, reorder, ripple trim head/tail, ripple delete taking its attached sound, split, sound insert/move/attach/detach/delete, `refreshShot`/`refreshFilm` for Q3A; a head trim or a rate change keeps attached sound on its drawing), `FilmTimeMap` (§4.4 rate rule, nested films with a cycle guard), `FilmHistory` (snapshot undo); `Services/` — `FilmStore` (`Film.paintfilm`: format-1 `film.json`, `audio/`, `peaks/`; staged save, versions in `Backups/<filmID>/`, Recently Deleted, launch purge), `LibraryIndex` (path hint first, id second). `ProjectBackupManager` registers `paintfilm` (`isPackage`: walkers skip it, `subfolders` excludes it, a film's trash and version slots keep `.paintfilm`); `ProjectStore.deleteFolder` trashes a folder's film with its shots. Not wired: no UI or launch walk builds the index yet (F7) |
| **F6** | Shot previews: write the preview level on save for every shot (Q7), `ShotFrameSource` (read a closed shot's frame at a level, token-checked), the R3 headless re-render of stale shots | fast tier; peak memory of a headless bake of a Test1-shaped shot within the budget; **bar 7's sweep** (R3 must not slow the canvas or a stack edit); playcheck | **F6 built on `tmp/dec7-f6`** (2026-12-07; TODO 190 is merged and the level is §4.1's engineering ruling, so it waited on nothing). As built: `Engine/ShotPreview.swift` — `ShotPreviewLevel` (`.monitor` = pyramid level 1 = v2's half; V6 changes only it), `ShotPreviewFile` (`PSPV`: one level of one frame, its tiles copied byte for byte out of the bake file, the package's token and the bake digest in the header), `ShotPreviews` (`<package>/preview/<token>/<frame>.pspv` + `set.json`: level, frame count, frames present, distinct bytes, digest → frame; holds are `clonefile`s counted once; `status` ready / partial / stale; a save hands the live set into the staged package so a picture the session already cut is cloned and re-tokened, not cut again; the launch pass sweeps every other token and, with Keep Baked Frames Off, every preview), `ShotPreviewLedger` (one `DiskLedger` holder for every package's previews; `room(for:)` is the one limit less every other holder). `Engine/ShotFrameSource.swift` — `ShotFrameSource(package:).frame(n)` checks the token twice (the set is the manifest's, the file's header carries it) and answers `ShotFramePicture`, a `PictureSource` that serves its level or coarser and never finer. `Engine/ShotPreviewRenderer.swift` — `ShotPreviewWriter` (the save's write as an R3 job after the landing, keyed by project so a newer save supersedes it — waiting, it never starts; parked, it stops there; each picture streamed out of the bake file through one 1 MiB buffer admitted and let go inside the cut (`ShotPreviewFile.cut`), so it holds nothing at a checkpoint and an answer short of room never waits on it; `ShotPreviewTally`, `spv:` on `canvas.host`, counts the snapshots on main, the cuts and their time), `ShotPreviewRenderer` (R3, one shot at a time: check → `HeadlessShotBake` → write; `shotChanged` — called by every save — cancels a running render, and a token check before the rename drops a render whose package was saved by any other route), `HeadlessShotBake` (decode as an R3 job via `ProjectStore.decodeHeadless`, assemble on main as an open does, a `FrameBaker` on its own directory under the working bakes with no ring, kept full frames adopted, everything let go after the write). **Q7 as the owner answered it**: Keep Baked Frames is a three-way setting — Off, **Previews** (default), All Frames (`AppSettings.keptFrames`; an older build's on reads as All Frames); Settings shows a segmented picker. `FrameBaker.topUpRing` now reports idle with no look-ahead. Tests: `ShotPreviewLogicTests` (11, every one mutation-checked red), `KeptBakesLogicTests` (the setting), `KeepBakedFramesUITests` (the picker), `ShotPreviewMemoryBench` (opt-in). MEASURED (simulator, Debug, `ShotPreviewMemoryBench`, a Test1-shaped 5000² shot, 3 frames, budget 888.0 MiB): the headless render held at most 887.9 MiB sampled (footprint 885.9 MiB, 0 overdrafts, 120 s); the editor's own bake of the same shot held 887.9 MiB (footprint 809.0 MiB, 292 s); the budget's own high-water was 893.5 MiB after the save, 898.1 after the headless render and 939.9 after the editor bake, with 3 refusals over the whole run (not split by phase); previews 19.7 MB. Gate: 843 executed = 843 static, reds only main's three known. Bar 7's sweep in Release: pending; the two Debug pairs (at 11–55 % idle) were mixed within their own pair-to-pair spread. Not built: anything that calls `ShotPreviewRenderer.request` (F7's film screen does); the decode is not checkpointed inside (R3 parks before and after it) |
| **F7** | The film screen v1 (§3.2's "yes" rows), the gallery's Film button, *Open Shot* / *Back to Film*; recorder events `film`, `filmReady` (the bake-bar analog), `sound` (route, rate, latency, underruns) | fast tier; new `FilmScreenUITests` from a cold start (open folder → Film → trim, split, move a sound across a cut, play, undo), screenshots at 1080×810; full UI suite before install | the model and UI can start after **F5**; the monitor shows thumbnails until **F6**; sound needs **F3** |
| **F8** | Export with sound: single-shot export gains its sound; *Export Film* (walk, full level or headless bake, offline mix, `MovieWriter`, delivery size) | fast tier: a three-shot fixture film exported and read back (frame count, each shot's grey in its frames, a click at a cut within one frame of the cut); export UI test | waits for **F2, F6, F7** |
| **F9** | Shot ↔ film views: film rows greyed in a shot's timeline (Q5), the shot's own sound strip on its film clip | fast tier; UI test: a film sound under shot 2 is heard and drawn when shot 2 is opened | waits for **F4b, F7** |
| **F10** | Later, each its own step after a ruling: nested films (episode), volume keys, scrub audio, voice recording, transitions, imported video's sound (Q11), audio-only export | per step | after F9 |

**What could run side by side, without a simulator fight:** F1, F2 (new files) and F5 — three workers, all headless,
all in new folders; all three are built. Everything that touches playback, the timeline, the dock or the bake waits for the merge
it names.

---

## 7. Risks

1. **Disk for previews.** Cel art at 2048×1024 is 37 MB per 10 s at full size with every frame distinct (MEASURED,
   RENDER §3.5) — 222 MB a minute. A half-size preview is a quarter of the pixels at a somewhat lower ratio (the ratio
   rises with size), and animation on twos halves the distinct frames, so ~35–80 MB a finished minute and ~1–2 GB for
   a 20-minute episode; a full-size kept set at the owner's 5000² canvas (~0.9 MB a frame at 4096²'s 73× ratio) would
   be ~10+ GB (all INFERRED) — far past `BakeDiskLimit`'s 4 GiB. Hence previews at a monitor level, full size
   only at export. MEASURE a real episode-length folder before promising a number.
2. **Headless shot bakes are the slow, heavy part.** Loading a 300–1000-cel shot and baking it off screen has never
   been timed or bounded; it competes with the open document for memory. One at a time, R3, cancellable, admitted —
   and MEASURED on a Test1-shaped shot in F6 before F7 depends on it.
3. **The sound callback in Swift.** ARC, a `let` copy of a class or a dictionary lookup in the render block allocates
   and glitches. The callback is written over pre-allocated `UnsafeMutablePointer`s only, and the recorder counts
   underruns from day one; only the device shows real glitches.
4. **Output latency.** Bluetooth adds 150–300 ms (INFERRED); if a route reports it wrong, lips drift by that much.
   Compensate by the reported figure, log it, and keep a manual offset as the fallback only if measurement shows need.
5. **H.264 size caps** (INFERRED ~4096 wide): the delivery size answers it for the film; single-shot export of a
   5000² canvas already depends on VideoToolbox accepting it — check `MovieWriteFailure.couldNotStart` on the device.
6. **References across the Files app.** A folder duplicated in Files duplicates manifest ids; a shot moved outside the
   app loses its path hint. Path-hint-first, id-second resolution and a visible *missing shot* card handle both, but
   the library-wide id index costs a manifest read per package at launch (the existing walk already does it).
7. **A sound edit that re-bakes the shot.** If sound state leaks into `StructuralStamp` or a published value the bake
   key reads, every volume nudge dirties every frame. Pinned by a test in F4a.
8. **Same-area collisions.** `AnimationTimeline`/`TimelineTrackView` (TODO 191, TODO 40), the dock (191), the bake
   (190, viewport) and `CanvasManager.swift` (Puppet) are all in flight; §6's wait verdicts follow from that.
9. **Two "record" buttons.** KEYFRAMES §5's take already owns `isRecording` and a record button in the timeline strip;
   voice recording (F10) needs a different word and icon.

---

## 8. Owner questions

**Owner answers, Dec 6 (they bind):** 1A every folder has a Film button. 2: *"if by drawing you mean canvas, then
yes"* — one canvas (document) is one shot; call it a **canvas** in the UI and docs, not a "drawing". 3A the film grows
with the shot. 4A a sound sticks to the shot it starts under. 5A the film's sound shows as grey rows in the canvas's
timeline, played in sync, edited only in the film. 6A an unrendered shot holds its thumbnail with an amber bar while the
sound plays and it renders. **7: the preview is the existing "Keep Baked Frames" setting's third option, on by default**
(*"i believe this is related to that feature that allows us to store baked frames to the project file … It could just
be a third option, on for default"*). 8A choose the size once, black bars. 8bA a shot plays at its own rate, marked.
9A nothing more in the first version. 10A an episode's film is its scenes' films back to back, with its own sound tracks.
11A an imported video's sound arrives as a muted sound row. 12A sound rows at the bottom, below the layers.


Each is a choice he would see. First option is the recommendation.

1. **How does a folder become a film?**
   A. Every folder has a *Film* button. The first time you open it, the film is that folder's drawings in name order,
   and you rearrange and trim from there. *(recommended)*
   B. You first mark a folder as *Episode* or *Scene*; only marked folders have a film.
   C. A film is its own item you create inside a folder, like a drawing — one folder can hold several versions of the
   film.

2. **Is one drawing one shot?**
   A. Yes. A film can also use just part of a drawing, so a drawing that holds several shots can be cut into several
   clips. *(recommended)*
   B. A drawing can be split into named shots on its own timeline, and the film lists those.

3. **When you make a shot longer by drawing past its end, what happens to the film?**
   A. The film grows with it: later shots, and the sound attached to them, move later. If you had trimmed that shot's
   end in the film, the trim stays. *(recommended)*
   B. The film keeps the old length; you drag the clip's edge in the film to show the new frames.
   C. The film screen asks you the next time you open it.

4. **When you reorder shots in the film, does the sound move with them?**
   A. A sound sticks to the shot it starts under and moves with it; drag it off to unstick it. *(recommended — like
   Final Cut)*
   B. Sounds stay at their time on the film; reordering shots never moves them. *(like Premiere)*

5. **While you draw a shot, can you hear the film's music and dialogue that play over it?**
   A. Yes — shown as grey *Film* rows above the shot's own sound rows, playing in sync; to change them you go to the
   film. *(recommended)*
   B. Yes, and you can move and trim them right there (the change goes back to the film).
   C. No — a shot only plays its own sound.

6. **You press play on the film and one shot has not been rendered yet. What do you see?**
   A. That shot's thumbnail held for its length with an amber bar on its clip, the sound keeps playing, and the app
   renders it in the background while you are in the film screen. *(recommended)*
   B. Play waits with "Rendering 3 shots…" until everything is ready.
   C. That shot is skipped.

7. **To play a film smoothly, each shot keeps a small preview of its frames inside its own file (an estimate: roughly
   35–80 MB per finished minute of animation on twos; full size is made when you export). Is that OK?**
   A. Yes, always for every drawing, so any folder's film plays straight away. *(recommended)*
   B. Only for drawings that are in a film.
   C. No; render the previews each time the film screen opens.

8. **What size is the exported film, and what about a shot with a different shape?**
   A. You choose the film's size once (1920×1080 by default, 4K offered); a shot of another shape fits inside with
   black bars. *(recommended)*
   B. Same choice of size, but a shot of another shape fills the frame and its edges are cropped.
   C. The film is the size of its first shot.

   **8b. A shot made at a different frame rate (12 fps in a 24 fps film):**
   A. It plays at its own speed inside the film (each drawing held twice), with a small mark on its clip.
   *(recommended)*
   B. The film refuses it until the shot's rate is changed to match.

9. **For the first version you try, which of these do you need besides cuts, trims, sound tracks, clip volume and
   fades?** (pick any)
   A. Nothing more — start with the basics and add from your feedback. *(recommended)*
   B. Cross-dissolve and fade-to-black between shots.
   C. Volume that changes over time (keys you draw like the graph editor's).
   D. Record your own voice into a sound track, for scratch dialogue.

10. **An episode folder holding scene folders — how is its film made?**
    A. The episode's film is its scenes' films back to back, and it has its own sound tracks for music that crosses
    scenes; you cut shots inside each scene's film. *(recommended)*
    B. The episode is one big film where you cut every shot of every scene directly.

11. **A video you import into a drawing has sound. What happens to it?**
    A. It arrives as a sound row in that drawing, muted until you turn it on. *(recommended)*
    B. It plays by default.
    C. Ignore video sound for now.

12. **Where do the sound rows go in a drawing's timeline?**
    A. At the bottom, below all the layers. *(recommended)*
    B. At the top, above the layers.
