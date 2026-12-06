import Foundation

/// **Film frame → what is on screen** — FILM_AND_SOUND.md §4.3, the sibling of `VideoFrameMap`.
///
/// One pure function the film player, the prefetcher, the sound mixer and export all read, so they cannot
/// disagree about a cut. Built from a `FilmEdit` alone (each clip's length is its source's last-read length,
/// see `FilmEdit`); a nested film's *inside* is read through `nested`, which hands back the scene's film for
/// an episode's clip, or nil when it cannot be found.
nonisolated struct FilmTimeMap {
    /// Where one clip sits on the film, in film frames.
    struct Span: Equatable {
        let clip: ShotClip
        let start: Int
        let length: Int
        var end: Int { start + length }
    }

    /// What a film frame shows, at the bottom of any nesting.
    enum Content: Equatable {
        /// Drawing `frame` of a shot (the shot's own frame number).
        case shot(ShotRef, frame: Int)
        /// Black: a gap clip, or a nested film's frame past its current end.
        case gap
        /// A nested film that could not be read — or that contains itself, which would never end.
        case missingFilm(FilmRef)
    }

    /// A located frame: the clip ids from the outer film inward, and what is shown.
    struct Location: Equatable {
        let clips: [UUID]
        let content: Content
    }

    let rate: Int
    let spans: [Span]
    private let nested: (FilmRef) -> FilmEdit?
    /// The films being mapped on the way in, so a film that contains itself is caught, not recursed.
    private let enclosing: Set<UUID>

    init(film: FilmEdit, nested: @escaping (FilmRef) -> FilmEdit? = { _ in nil }) {
        self.init(film: film, nested: nested, enclosing: [film.id])
    }

    private init(film: FilmEdit, nested: @escaping (FilmRef) -> FilmEdit?, enclosing: Set<UUID>) {
        rate = film.rate
        var start = 0
        spans = film.picture.map { clip in
            let length = clip.length(filmRate: film.rate)
            defer { start += length }
            return Span(clip: clip, start: start, length: length)
        }
        self.nested = nested
        self.enclosing = enclosing
    }

    /// The film's length in frames.
    var duration: Int { spans.last?.end ?? 0 }

    /// The span showing film frame `frame`, or nil outside the film. Zero-length clips show nothing.
    func span(at frame: Int) -> Span? {
        guard frame >= 0 else { return nil }
        var low = 0, high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if spans[mid].end <= frame { low = mid + 1 } else { high = mid }
        }
        // The spans tile [0, duration) end to end, so the first span ending after a frame ≥ 0 starts at or
        // before it.
        guard low < spans.count else { return nil }
        return spans[low]
    }

    /// The span of the clip `id`.
    func span(of id: UUID) -> Span? { spans.first { $0.clip.id == id } }

    /// **The source frame a clip shows `local` film frames after its start** (§4.4): the nearest at the same
    /// instant, `sourceIn + floor(local · sourceRate / filmRate)`. A 12 fps shot in a 24 fps film holds each
    /// drawing for two film frames; a 30 fps shot drops one drawing in five.
    static func sourceFrame(of clip: ShotClip, local: Int, filmRate: Int) -> Int {
        clip.playedFrames.lowerBound + local * clip.sourceRate(filmRate: filmRate) / filmRate
    }

    /// **What film frame `frame` shows**, through any depth of nested films; nil outside the film.
    func locate(_ frame: Int) -> Location? {
        guard let span = span(at: frame) else { return nil }
        let sourceFrame = Self.sourceFrame(of: span.clip, local: frame - span.start, filmRate: rate)
        switch span.clip.source {
        case .shot(let ref):
            return Location(clips: [span.clip.id], content: .shot(ref, frame: sourceFrame))
        case .gap:
            return Location(clips: [span.clip.id], content: .gap)
        case .film(let ref):
            guard !enclosing.contains(ref.filmID), let inner = nested(ref), inner.id == ref.filmID else {
                return Location(clips: [span.clip.id], content: .missingFilm(ref))
            }
            let innerMap = FilmTimeMap(film: inner, nested: nested, enclosing: enclosing.union([inner.id]))
            guard let found = innerMap.locate(sourceFrame) else {
                return Location(clips: [span.clip.id], content: .gap)
            }
            return Location(clips: [span.clip.id] + found.clips, content: found.content)
        }
    }
}
