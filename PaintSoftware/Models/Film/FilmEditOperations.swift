import Foundation

/// **The film's edit operations** — FILM_AND_SOUND.md §3.2's first-version rows, as pure mutations of a
/// `FilmEdit` value. Each either leaves the film valid and settled or throws and changes nothing (callers
/// edit a copy: `FilmHistory.perform`), so one gesture is one undo step.
///
/// **The picture track is magnetic**: insert, reorder, trim and delete ripple — clips always abut, nothing
/// leaves a hole or an overlap (§2.2). **A sound sticks to the shot it starts under** (owner, Dec 6, Q4A):
/// a film sound clip attached to a picture clip (`SoundClip.Anchor.attached`) starts `offset` frames after
/// that clip's start, so it moves with the clip through every reorder and ripple. `settleAttachedSound`
/// rewrites each attached clip's `start` from its anchor after every operation; `start` is what the mixer
/// reads, the anchor is the truth.
nonisolated extension FilmEdit {
    enum EditError: Error, Equatable {
        case noSuchClip(UUID)
        case noSuchSound(UUID)
        case noSuchTrack(UUID)
        case duplicateID(UUID)
        case indexOutOfRange(Int)
        /// A clip must show at least one frame.
        case emptyClip
        case trimOutOfRange(Int)
        /// A split must fall strictly inside a clip, past its first drawing.
        case splitNotInsideClip(Int)
        /// `attachSound` on a sound that starts where no clip is.
        case noClipUnderSound(UUID)
    }

    var timeMap: FilmTimeMap { FilmTimeMap(film: self) }

    // MARK: Picture

    /// Inserts `clip` before position `index` (`picture.count` appends); later clips move later.
    mutating func insertClip(_ clip: ShotClip, at index: Int) throws {
        guard picture.indices.contains(index) || index == picture.count else { throw EditError.indexOutOfRange(index) }
        guard !picture.contains(where: { $0.id == clip.id }) else { throw EditError.duplicateID(clip.id) }
        guard clip.length(filmRate: rate) > 0 else { throw EditError.emptyClip }
        picture.insert(clip, at: index)
        settleAttachedSound()
    }

    /// Moves clip `id` so it ends up at position `index`; the others close up and make room. Its
    /// attached sound goes with it.
    mutating func moveClip(_ id: UUID, to index: Int) throws {
        let from = try clipIndex(id)
        guard picture.indices.contains(index) else { throw EditError.indexOutOfRange(index) }
        picture.insert(picture.remove(at: from), at: index)
        settleAttachedSound()
    }

    /// **Ripple-trims a clip's head to source frame `sourceIn`.** Later clips move with the new length.
    /// The clip's attached sound stays on the drawing it was on: its offset moves by exactly the trimmed
    /// source frames in film time (`Δ · filmRate / sourceRate`, a rational, so a 12 fps shot in a 24 fps
    /// film is exact).
    mutating func trimClipHead(_ id: UUID, to sourceIn: Int) throws {
        let index = try clipIndex(id)
        let clip = picture[index]
        let played = clip.playedFrames
        guard sourceIn >= 0, sourceIn < played.upperBound else { throw EditError.trimOutOfRange(sourceIn) }
        let shift = SourceTime(value: Int64((played.lowerBound - sourceIn) * rate),
                               timescale: Int32(clip.sourceRate(filmRate: rate)))
        picture[index].sourceIn = sourceIn
        reanchorSound(on: id) { $0.adding(shift) }
        settleAttachedSound()
    }

    /// **Ripple-trims a clip's tail to source frame `sourceOut` (exclusive).** `nil`, or the source's end
    /// or beyond, leaves the tail untrimmed — it then grows when the shot grows (Q3A).
    mutating func trimClipTail(_ id: UUID, to sourceOut: Int?) throws {
        let index = try clipIndex(id)
        let clip = picture[index]
        if let sourceOut, sourceOut < clip.sourceFrames {
            guard sourceOut > clip.playedFrames.lowerBound else { throw EditError.trimOutOfRange(sourceOut) }
            picture[index].sourceOut = sourceOut
        } else {
            picture[index].sourceOut = nil
        }
        settleAttachedSound()
    }

    /// **Ripple-deletes a clip**: the cut closes up. The sound attached to it goes with it, as a
    /// connected clip does in Final Cut — it belonged to that shot; undo brings both back.
    mutating func deleteClip(_ id: UUID) throws {
        let index = try clipIndex(id)
        picture.remove(at: index)
        for track in sound.indices {
            sound[track].clips.removeAll { $0.anchor.attachedClip == id }
        }
        settleAttachedSound()
    }

    /// **Splits a clip at film frame `frame`** (Split at Playhead, VIDEO §2.7's verb). The right half
    /// starts on the drawing shown at `frame` and gets `newID`; the left keeps the clip's id. An untrimmed
    /// tail stays untrimmed on the right half. Sound attached to the clip that starts at or after the cut
    /// moves its attachment to the right half without moving in time.
    @discardableResult
    mutating func splitClip(_ id: UUID, atFilmFrame frame: Int, newID: UUID = UUID()) throws -> UUID {
        let index = try clipIndex(id)
        guard !picture.contains(where: { $0.id == newID }) else { throw EditError.duplicateID(newID) }
        let map = timeMap
        guard let span = map.span(of: id), frame > span.start, frame < span.end else {
            throw EditError.splitNotInsideClip(frame)
        }
        let clip = picture[index]
        let cut = FilmTimeMap.sourceFrame(of: clip, local: frame - span.start, filmRate: rate)
        guard cut > clip.playedFrames.lowerBound else { throw EditError.splitNotInsideClip(frame) }

        var left = clip
        left.sourceOut = cut
        let right = ShotClip(id: newID, source: clip.source, sourceIn: cut, sourceOut: clip.sourceOut)
        picture[index] = left
        picture.insert(right, at: index + 1)

        let rightStart = SourceTime.frames(span.start + left.length(filmRate: rate))
        for t in sound.indices {
            for c in sound[t].clips.indices {
                guard case .attached(id, let offset) = sound[t].clips[c].anchor else { continue }
                let start = SourceTime.frames(span.start).adding(offset)
                if start.adding(rightStart.negated).value >= 0 {
                    sound[t].clips[c].anchor = .attached(clip: newID, offset: start.adding(rightStart.negated))
                }
            }
        }
        settleAttachedSound()
        return newID
    }

    // MARK: Sound

    mutating func addSoundTrack(_ track: SoundTrack, at index: Int? = nil) throws {
        guard !sound.contains(where: { $0.id == track.id }) else { throw EditError.duplicateID(track.id) }
        for clip in track.clips where soundLocation(clip.id) != nil { throw EditError.duplicateID(clip.id) }
        let index = index ?? sound.count
        guard sound.indices.contains(index) || index == sound.count else { throw EditError.indexOutOfRange(index) }
        sound.insert(track, at: index)
        settleAttachedSound()
    }

    /// **Puts a sound clip on a track at its `start`.** By default it attaches to the picture clip it
    /// starts under (§2.4); one that starts past the picture, or `attach: false`, stays free.
    mutating func insertSound(_ clip: SoundClip, intoTrack trackID: UUID, attach: Bool = true) throws {
        guard let track = sound.firstIndex(where: { $0.id == trackID }) else { throw EditError.noSuchTrack(trackID) }
        guard soundLocation(clip.id) == nil else { throw EditError.duplicateID(clip.id) }
        var clip = clip
        clip.anchor = attach ? anchor(under: clip.start) : .free
        sound[track].clips.append(clip)
        settleAttachedSound()
    }

    /// **Moves a sound clip to `start`.** An attached one sticks to whatever picture clip it now starts
    /// under (free when it lands past the picture); a free one stays free.
    mutating func moveSound(_ id: UUID, to start: SourceTime) throws {
        let (t, c) = try soundIndex(id)
        sound[t].clips[c].start = start
        if sound[t].clips[c].anchor != .free { sound[t].clips[c].anchor = anchor(under: start) }
        settleAttachedSound()
    }

    /// Sticks a free sound clip to the picture clip it starts under.
    mutating func attachSound(_ id: UUID) throws {
        let (t, c) = try soundIndex(id)
        let anchor = anchor(under: sound[t].clips[c].start)
        guard anchor != .free else { throw EditError.noClipUnderSound(id) }
        sound[t].clips[c].anchor = anchor
        settleAttachedSound()
    }

    /// Unsticks a sound clip: it stays at its time on the film from now on.
    mutating func detachSound(_ id: UUID) throws {
        let (t, c) = try soundIndex(id)
        sound[t].clips[c].anchor = .free
    }

    mutating func deleteSound(_ id: UUID) throws {
        let (t, c) = try soundIndex(id)
        sound[t].clips.remove(at: c)
    }

    // MARK: Sources changed

    /// **A shot was read afresh** (§2.5): its clips take its new length and rate. An untrimmed tail grows
    /// or shrinks with it and everything after moves, attached sound with it (Q3A). A changed rate keeps
    /// each attached sound on its drawing: its offset scales by `oldFPS / newFPS`.
    mutating func refreshShot(_ projectID: UUID, frames: Int, fps: Int) {
        for index in picture.indices {
            guard case .shot(var ref) = picture[index].source, ref.projectID == projectID else { continue }
            let oldFPS = ref.fps
            ref.frames = frames
            ref.fps = fps
            picture[index].source = .shot(ref)
            if oldFPS != fps { reanchorSound(on: picture[index].id) { $0.scaled(by: oldFPS, over: fps) } }
        }
        settleAttachedSound()
    }

    /// A nested film was read afresh: its clips take its new length and rate.
    mutating func refreshFilm(_ filmID: UUID, frames: Int, rate filmRate: Int) {
        for index in picture.indices {
            guard case .film(var ref) = picture[index].source, ref.filmID == filmID else { continue }
            let oldRate = ref.rate
            ref.frames = frames
            ref.rate = filmRate
            picture[index].source = .film(ref)
            if oldRate != filmRate {
                reanchorSound(on: picture[index].id) { $0.scaled(by: oldRate, over: filmRate) }
            }
        }
        settleAttachedSound()
    }

    // MARK: Settling

    /// **Rewrites every attached sound clip's `start` from its anchor**: the picture clip's start plus the
    /// offset. Run by every operation, so `start` — what the mixer and the decode-ahead read — never lags
    /// the cut.
    mutating func settleAttachedSound() {
        let map = timeMap
        for t in sound.indices {
            for c in sound[t].clips.indices {
                guard case .attached(let owner, let offset) = sound[t].clips[c].anchor,
                      let span = map.span(of: owner) else { continue }
                sound[t].clips[c].start = SourceTime.frames(span.start).adding(offset)
            }
        }
    }

    // MARK: Lookup

    private func clipIndex(_ id: UUID) throws -> Int {
        guard let index = picture.firstIndex(where: { $0.id == id }) else { throw EditError.noSuchClip(id) }
        return index
    }

    private func soundLocation(_ id: UUID) -> (track: Int, clip: Int)? {
        for t in sound.indices {
            if let c = sound[t].clips.firstIndex(where: { $0.id == id }) { return (t, c) }
        }
        return nil
    }

    private func soundIndex(_ id: UUID) throws -> (track: Int, clip: Int) {
        guard let location = soundLocation(id) else { throw EditError.noSuchSound(id) }
        return location
    }

    /// The anchor a sound starting at `start` takes: attached to the picture clip showing that frame,
    /// offset from its start; free when no clip shows it.
    private func anchor(under start: SourceTime) -> SoundClip.Anchor {
        guard let span = timeMap.span(at: start.wholeFrame) else { return .free }
        return .attached(clip: span.clip.id, offset: start.adding(SourceTime.frames(span.start).negated))
    }

    /// Applies `change` to the offset of every sound attached to clip `id`.
    private mutating func reanchorSound(on id: UUID, _ change: (SourceTime) -> SourceTime) {
        for t in sound.indices {
            for c in sound[t].clips.indices {
                guard case .attached(id, let offset) = sound[t].clips[c].anchor else { continue }
                sound[t].clips[c].anchor = .attached(clip: id, offset: change(offset))
            }
        }
    }
}

nonisolated extension SoundClip.Anchor {
    /// The picture clip this sound sticks to, or nil when it is free.
    var attachedClip: UUID? {
        if case .attached(let clip, _) = self { return clip }
        return nil
    }
}

nonisolated extension SourceTime {
    /// `-self`.
    var negated: SourceTime { SourceTime(value: -value, timescale: timescale) }

    /// `self · numerator / denominator`, exact.
    func scaled(by numerator: Int, over denominator: Int) -> SourceTime {
        let scale = Int64(timescale) * Int64(denominator)
        precondition(scale > 0 && scale <= Int64(Int32.max), "A film time's timescale overflowed: \(scale)")
        return SourceTime(value: value * Int64(numerator), timescale: Int32(scale))
    }
}
