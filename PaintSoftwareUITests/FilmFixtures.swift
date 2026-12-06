import XCTest

/// Shared builders for the film logic tests (`FilmEditLogicTests`, `FilmTimeMapLogicTests`,
/// `FilmHistoryLogicTests`, `FilmStoreLogicTests`).
enum FilmFixtures {
    static func shot(_ frames: Int, fps: Int = 24, id: UUID = UUID(), hint: String = "Shot.paintproj") -> ShotRef {
        ShotRef(projectID: id, pathHint: hint, frames: frames, fps: fps)
    }

    static func clip(_ ref: ShotRef, in sourceIn: Int = 0, out sourceOut: Int? = nil, id: UUID = UUID()) -> ShotClip {
        ShotClip(id: id, source: .shot(ref), sourceIn: sourceIn, sourceOut: sourceOut)
    }

    static func film(_ clips: [ShotClip], rate: Int = 24, tracks: Int = 1) -> FilmEdit {
        FilmEdit(name: "Scene", rate: rate, picture: clips,
                 sound: (0..<tracks).map { SoundTrack(name: "Track \($0 + 1)") })
    }

    static func sound(at start: SourceTime, file: String = "bang.wav", seconds: Int64 = 1, id: UUID = UUID()) -> SoundClip {
        SoundClip(id: id, asset: SoundAssetID(file), start: start,
                  sourceIn: .zero, sourceOut: SourceTime(value: seconds, timescale: 1))
    }

    static func frames(_ n: Int) -> SourceTime { .frames(n) }

    /// Every sound clip of `film` by id.
    static func sounds(_ film: FilmEdit) -> [UUID: SoundClip] {
        Dictionary(uniqueKeysWithValues: film.sound.flatMap(\.clips).map { ($0.id, $0) })
    }

    /// **The invariants every edit keeps**, computed independently of `settleAttachedSound`: the film
    /// validates, clips abut from frame 0 with lengths `ceil(count · rate / sourceRate)`, and every attached
    /// sound starts exactly at its clip's start plus its offset.
    static func assertSettled(_ film: FilmEdit, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNoThrow(try film.validate(), file: file, line: line)
        var start = 0
        var starts: [UUID: Int] = [:]
        let map = film.timeMap
        for (index, clip) in film.picture.enumerated() {
            starts[clip.id] = start
            XCTAssertEqual(map.spans[index].start, start, "clip \(index) abuts the one before", file: file, line: line)
            let count = clip.playedFrames.count
            let rate = clip.sourceRate(filmRate: film.rate)
            start += Int((Double(count) * Double(film.rate) / Double(rate)).rounded(.up))
        }
        XCTAssertEqual(map.duration, start, file: file, line: line)
        for sound in film.sound.flatMap(\.clips) {
            guard case .attached(let owner, let offset) = sound.anchor else { continue }
            let clipStart = starts[owner] ?? -1
            XCTAssertEqual(sound.start, SourceTime(value: Int64(clipStart) * Int64(offset.timescale) + offset.value,
                                                   timescale: offset.timescale),
                           "sound \(sound.id) starts at its clip's start plus its offset", file: file, line: line)
        }
    }
}
