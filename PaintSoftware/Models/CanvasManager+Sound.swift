import Foundation

/// **The shot's sound rows, edited** — FILM_AND_SOUND.md §3.3, step F4b. The timeline's sound rows and the
/// sound card call these; each is one undo step, and every rule is `SoundEdit`'s (pure, pinned by the fast
/// tier). Sound reaches no pixel, so none of these marks a frame dirty (`FrameBakerLogicTests`).
extension CanvasManager {

    // MARK: - The timeline's rows

    /// **The timeline's rows, top to bottom**: the layer stack, then one row per sound track below it (owner
    /// 12A, FILM_AND_SOUND.md §3.3) — what the name column and the track both lay out from.
    var timelineRows: [LayerStackRow] {
        layerStackRows + soundTracks.map { .sound(id: $0.id) }
    }

    // MARK: - Undo

    /// **Records a change of the rows as one undo step** naming every file either side holds, so a save keeps
    /// those files while the step can be undone or redone (`UndoHistory.Action.soundAssets`).
    func recordSoundEdit(_ label: HistoryActionLabel, from before: [SoundTrack], to after: [SoundTrack]) {
        guard before != after else { return }
        // `cost: 0`: a clip holds a file name; its bytes are on disk whether or not this step is kept.
        recordUndo(label: label, cost: 0, soundAssets: SoundEdit.assets(before).union(SoundEdit.assets(after)),
                   undo: { [weak self] in self?.soundTracks = before },
                   redo: { [weak self] in self?.soundTracks = after })
    }

    /// One edit, applied and recorded at once — a menu verb.
    @discardableResult
    func editSound(_ label: HistoryActionLabel, _ edit: ([SoundTrack]) -> [SoundTrack]) -> Bool {
        guard commitAllInteractiveState() else { return false }
        let before = soundTracks
        let after = edit(before)
        guard after != before else { return false }
        soundTracks = after
        recordSoundEdit(label, from: before, to: after)
        return true
    }

    // MARK: - Drags and sliders: one step each

    /// **A drag or a slider begins**: the rows as they are now are what every live change is computed from.
    @discardableResult
    func beginSoundGesture() -> Bool {
        guard soundGestureBaseline == nil else { return true }
        guard commitAllInteractiveState() else { return false }
        soundGestureBaseline = soundTracks
        return true
    }

    /// A live change: `edit` is applied to the rows as they were when the gesture began, never to the last
    /// change, so a drag's position is absolute and a slider's value is its own.
    func updateSoundGesture(_ edit: ([SoundTrack]) -> [SoundTrack]) {
        guard let baseline = soundGestureBaseline else { return }
        soundTracks = edit(baseline)
    }

    /// **The finger lifts**: one undo step from where it began, or the rows put back when cancelled.
    func endSoundGesture(_ label: HistoryActionLabel, cancelled: Bool = false) {
        guard let baseline = soundGestureBaseline else { return }
        soundGestureBaseline = nil
        if cancelled {
            soundTracks = baseline
        } else {
            recordSoundEdit(label, from: baseline, to: soundTracks)
        }
    }

    // MARK: - The verbs

    /// A clip's file length once its waveform has been read; nil until then.
    func soundFileDuration(of clipID: UUID) -> SourceTime? {
        SoundEdit.clip(clipID, in: soundTracks).flatMap { soundWaveforms[$0.asset]?.duration }
    }

    func moveSoundClip(_ id: UUID, toStartFrame frame: Int) {
        let fps = self.fps
        updateSoundGesture { SoundEdit.moving(id, toStartFrame: frame, in: $0, fps: fps) }
    }

    func cropSoundClipHead(_ id: UUID, toStartFrame frame: Int) {
        let fps = self.fps
        updateSoundGesture { SoundEdit.croppingHead(id, toStartFrame: frame, in: $0, fps: fps) }
    }

    func cropSoundClipTail(_ id: UUID, toEndFrame frame: Int) {
        let fps = self.fps, duration = soundFileDuration(of: id)
        updateSoundGesture { SoundEdit.croppingTail(id, toEndFrame: frame, in: $0, fps: fps, fileDuration: duration) }
    }

    func canSplitSoundClip(_ id: UUID, atFrame frame: Int) -> Bool {
        SoundEdit.canSplit(id, atFrame: frame, in: soundTracks, fps: fps)
    }

    /// The clip menu's *Split at Playhead*.
    func splitSoundClip(_ id: UUID, atFrame frame: Int) {
        let fps = self.fps
        editSound(.splitSound) { SoundEdit.splitting(id, atFrame: frame, in: $0, fps: fps) }
    }

    /// The clip menu's *Delete*. The file stays in `audio/` while the step can be undone (`soundFilesForSave`).
    func deleteSoundClip(_ id: UUID) {
        editSound(.deleteSound) { SoundEdit.deleting(id, in: $0) }
    }

    /// The sound card's Volume slider, live while it is dragged (`beginSoundGesture` … `endSoundGesture`).
    func setSoundClipGain(_ id: UUID, dB: Double) {
        updateSoundGesture { SoundEdit.settingGain(id, to: dB, in: $0) }
    }

    /// The sound card's Fade In and Fade Out sliders, in seconds.
    func setSoundClipFades(_ id: UUID, fadeIn: Double, fadeOut: Double) {
        updateSoundGesture { SoundEdit.settingFades(id, fadeIn: fadeIn, fadeOut: fadeOut, in: $0) }
    }

    /// **A tap on a clip picks it**: its card docks; nil puts the card away.
    func selectSoundClip(_ id: UUID?) {
        selectedSoundClipID = id.flatMap { SoundEdit.locate($0, in: soundTracks) == nil ? nil : $0 }
    }

    // MARK: - Keeping up with the rows

    /// After any change of the rows: a picked clip that has gone is let go, and a file not yet read has its
    /// waveform asked for.
    func soundTracksChanged() {
        if let selected = selectedSoundClipID, SoundEdit.locate(selected, in: soundTracks) == nil {
            selectedSoundClipID = nil
        }
        requestSoundWaveforms()
    }

    /// **Reads each named file's waveform once, as an R2 job** — the rows draw it soon after, never main's work
    /// (SCHEDULER rule 2): a long recording's scan is the size of the recording. A file that will not read is
    /// not asked again; its clip draws without a waveform, and play says the file is missing.
    func requestSoundWaveforms() {
        let decoder = soundDecoder
        for asset in SoundEdit.assets(soundTracks) where soundWaveforms[asset] == nil
            && !soundWaveformsAsked.contains(asset) {
            guard let file = soundFileURL(asset) else { continue }
            soundWaveformsAsked.insert(asset)
            let seconds = soundTracks.lazy.flatMap(\.clips).first { $0.asset == asset }?.sourceOut.seconds ?? 0
            let peak = SoundWaveform.peakBytes(duration: seconds)
            // A cancelled read lands nothing and stays asked, like an unreadable file; a read the budget
            // declined is asked again on the next change of the rows.
            Scheduler.shared.submit(Job(key: JobKey("sound waveform", asset.fileName), jobClass: .soon,
                                        name: "sound waveform", work: { context -> SoundWaveformRead in
                try context.checkpoint()
                return try MemoryBudget.shared.withPeak(peak, as: .soon) { admitted in
                    guard admitted else { return .declined }
                    do { return .read(try SoundWaveform.read(file, decoder: decoder, checkpoint: { try context.checkpoint() })) }
                    catch let cancelled as JobCancelled { throw cancelled }
                    catch { return .unreadable }
                }
            }, land: { [weak self] outcome in
                switch outcome {
                case .read(let waveform): self?.soundWaveforms[asset] = waveform
                case .declined: self?.soundWaveformsAsked.remove(asset)
                case .unreadable: break
                }
            }))
        }
    }
}

/// What a waveform job comes back with.
enum SoundWaveformRead {
    case read(SoundWaveform)
    case declined
    case unreadable
}
