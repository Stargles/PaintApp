import Foundation

/// **A folder's film: its canvases cut together, with sound** — FILM_AND_SOUND.md §2.2.
///
/// One canvas is one shot (owner, Dec 6, Q2). A film is a plain value: one magnetic picture track
/// (`picture` — clips abut, the order is the cut) and any number of sound tracks under it. Plain Swift,
/// no AVFoundation (§5); its times are integer frames and `SourceTime` rationals.
///
/// **The cut is a pure function of this value.** Each clip carries its source's length *as last read*
/// (`ShotRef.frames`/`fps`, `FilmRef.frames`/`rate`), refreshed by `refreshShot`/`refreshFilm` whenever the
/// film reads its sources afresh (§2.5). That is what lets a deleted shot leave a *missing shot* card of the
/// same length, and what makes "the film grows when a shot grows" (Q3) one undoable edit instead of a
/// side effect of reading a file.
nonisolated struct FilmEdit: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    /// The film's frames per second. A shot at another rate plays at its own speed inside it (Q8b, §4.4).
    var rate: Int
    var delivery: DeliverySize
    var picture: [ShotClip]
    var sound: [SoundTrack]

    init(id: UUID = UUID(), name: String, rate: Int, delivery: DeliverySize = .standard,
         picture: [ShotClip] = [], sound: [SoundTrack] = []) {
        self.id = id
        self.name = name
        self.rate = rate
        self.delivery = delivery
        self.picture = picture
        self.sound = sound
    }

    /// The rate a new film takes when nothing else says: the shots' common rate, else this.
    static let defaultRate = 24

    /// **A new film is its folder's shots in gallery order, each at full length** (§2.1, Q1). Its rate is
    /// the shots' common rate when they agree, else `defaultRate`.
    static func seeded(name: String, shots: [ShotRef]) -> FilmEdit {
        let rates = Set(shots.map(\.fps))
        return FilmEdit(name: name, rate: rates.count == 1 ? rates.first! : defaultRate,
                        picture: shots.map { ShotClip(source: .shot($0)) })
    }
}

/// **The size the film is exported at, and how a shot of another shape sits in it** (Q8: chosen once,
/// 1920×1080 by default; a shot of another shape fits inside with black bars).
nonisolated struct DeliverySize: Codable, Equatable {
    enum Fit: String, Codable { case fit, fill }

    var width: Int
    var height: Int
    var fit: Fit

    static let standard = DeliverySize(width: 1920, height: 1080, fit: .fit)
}

/// **One clip on the picture track** — a piece of a shot, of a nested film, or a deliberate black gap.
///
/// `sourceIn`/`sourceOut` are frames of the *source* (the shot's own frames, or the nested film's), and
/// `sourceOut == nil` means "to the source's end": an untrimmed tail grows when the shot grows (Q3A) and a
/// trimmed one stays where the artist put it. A clip can use part of a shot, and two clips can use two
/// parts of one shot (§2.1).
nonisolated struct ShotClip: Codable, Equatable, Identifiable {
    enum Source: Codable, Equatable {
        case shot(ShotRef)
        /// A scene's film inside an episode's film (Q10A: an episode's film is its scenes' films back to back).
        case film(FilmRef)
        /// Black, `frames` long at the film's own rate — a pause the artist inserts.
        case gap(frames: Int)
    }

    let id: UUID
    var source: Source
    var sourceIn: Int
    var sourceOut: Int?

    init(id: UUID = UUID(), source: Source, sourceIn: Int = 0, sourceOut: Int? = nil) {
        self.id = id
        self.source = source
        self.sourceIn = sourceIn
        self.sourceOut = sourceOut
    }

    /// How many frames the source has, as last read.
    var sourceFrames: Int {
        switch source {
        case .shot(let ref): return ref.frames
        case .film(let ref): return ref.frames
        case .gap(let frames): return frames
        }
    }

    /// The source's frames per second; a gap is in the film's own frames.
    func sourceRate(filmRate: Int) -> Int {
        switch source {
        case .shot(let ref): return ref.fps
        case .film(let ref): return ref.rate
        case .gap: return filmRate
        }
    }

    /// **The source frames this clip plays**, clamped to what the source has — a shot shortened past the
    /// clip's out shortens the clip and the cut closes up (§2.5). The stored trim is kept, so a shot that
    /// grows back shows the trim again.
    var playedFrames: Range<Int> {
        let end = min(sourceOut ?? sourceFrames, sourceFrames)
        let start = min(max(sourceIn, 0), end)
        return start..<end
    }

    /// **The clip's length in film frames**: the number of film frames whose source frame
    /// (`FilmTimeMap.sourceFrame`) is still inside `playedFrames` — `ceil(count · filmRate / sourceRate)`.
    /// A 12 fps shot of 10 drawings is 20 frames of a 24 fps film; a 30 fps shot of 10 is 8.
    func length(filmRate: Int) -> Int {
        let count = playedFrames.count
        let rate = max(sourceRate(filmRate: filmRate), 1)
        return (count * filmRate + rate - 1) / rate
    }
}

/// **A shot (one canvas document) by identity, and how long it was when last read** (§2.6).
///
/// Resolved path hint first, id second (`LibraryIndex.resolve`): the hint, relative to the film's folder,
/// tells apart the two copies of a folder duplicated in Files (same `ProjectManifest.id`); the id finds a
/// shot renamed or moved in the app.
nonisolated struct ShotRef: Codable, Equatable {
    var projectID: UUID
    var pathHint: String
    /// The shot's frame count and rate as last read; `FilmEdit.refreshShot` keeps them current.
    var frames: Int
    var fps: Int
}

/// **A nested film (a scene's film inside an episode's) by identity, and its length when last read.**
nonisolated struct FilmRef: Codable, Equatable {
    var filmID: UUID
    var pathHint: String
    var frames: Int
    var rate: Int
}

// MARK: - Validity

nonisolated extension FilmEdit {
    /// **What a film must be for its cut to mean anything**, checked on every load (`FilmStore`) and kept
    /// by every edit operation: a damaged `film.json` fails loudly rather than reading as a different cut.
    struct Invalid: Error, Equatable, CustomStringConvertible {
        let reason: String
        var description: String { "Film is invalid: \(reason)" }
    }

    func validate() throws {
        func fail(_ reason: String) -> Invalid { Invalid(reason: reason) }
        guard rate >= 1 else { throw fail("rate \(rate)") }
        guard delivery.width > 0, delivery.height > 0 else { throw fail("delivery \(delivery.width)×\(delivery.height)") }
        var clipIDs = Set<UUID>()
        for clip in picture {
            guard clipIDs.insert(clip.id).inserted else { throw fail("clip \(clip.id) appears twice") }
            guard clip.sourceIn >= 0 else { throw fail("clip \(clip.id) starts at \(clip.sourceIn)") }
            if let out = clip.sourceOut, out <= clip.sourceIn { throw fail("clip \(clip.id) ends at \(out)") }
            guard clip.sourceFrames >= 0, clip.sourceRate(filmRate: rate) >= 1 else {
                throw fail("clip \(clip.id) has \(clip.sourceFrames) frames at \(clip.sourceRate(filmRate: rate)) fps")
            }
        }
        var soundIDs = Set<UUID>(), trackIDs = Set<UUID>()
        for track in sound {
            guard trackIDs.insert(track.id).inserted else { throw fail("track \(track.id) appears twice") }
            for clip in track.clips {
                guard soundIDs.insert(clip.id).inserted else { throw fail("sound \(clip.id) appears twice") }
                if case .attached(let owner, _) = clip.anchor, !clipIDs.contains(owner) {
                    throw fail("sound \(clip.id) is attached to clip \(owner), which is not in the film")
                }
            }
        }
    }
}

// MARK: - Rational frames

nonisolated extension SourceTime {
    /// `self + other`, exact. Film times are frames over small frame-rate products, so the reduced
    /// timescale always fits; one that does not is a programmer error, not a file to read.
    func adding(_ other: SourceTime) -> SourceTime {
        let value = Int128(self.value) * Int128(other.timescale) + Int128(other.value) * Int128(self.timescale)
        let scale = Int128(self.timescale) * Int128(other.timescale)
        let divisor = Int128(Self.gcd(UInt128(value.magnitude), UInt128(scale)))
        let reducedScale = scale / divisor
        precondition(reducedScale <= Int128(Int32.max), "A film time's timescale overflowed: \(reducedScale)")
        return SourceTime(value: Int64(value / divisor), timescale: Int32(reducedScale))
    }

    /// `frames` whole frames as a time.
    static func frames(_ frames: Int) -> SourceTime { SourceTime(value: Int64(frames), timescale: 1) }

    /// The whole frame this instant falls in (rounded toward −∞).
    var wholeFrame: Int {
        let quotient = value / Int64(timescale)
        return Int(value % Int64(timescale) < 0 ? quotient - 1 : quotient)
    }
}
