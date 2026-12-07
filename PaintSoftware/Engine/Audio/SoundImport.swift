import Foundation

/// **Bringing a sound file into a document** — FILM_AND_SOUND.md §3.2's first row, step F4a.
///
/// The picked file is copied whole (VIDEO §6's rule: nothing is re-encoded, so nothing of the recording is
/// lost) into a staging folder under a fresh name, and its length is read in the file's own samples. The
/// copy waits there until a save copies it into the package's `audio/` folder
/// (`ProjectPackageLayout.Role.sound`); `CanvasManager.soundFileURL` finds it in either place. Plain Swift
/// behind `SoundDecoder` (§5): it runs as a scheduler job, never on the main thread, since a long
/// recording's copy is the size of the recording.
nonisolated enum SoundImport {

    /// Overridable so a test stages into its own folder — `VideoImportStore.directoryOverride`'s reason.
    nonisolated(unsafe) static var directoryOverride: URL?

    /// **Application Support, not Caches**, for `VideoImportStore`'s reason: until the artist saves, this copy
    /// is the only copy of what they imported, and Caches may be emptied at any time.
    static var directory: URL {
        if let directoryOverride { return directoryOverride }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("SoundImports", isDirectory: true)
    }

    /// An imported file, staged and measured.
    struct Staged: Equatable {
        let asset: SoundAssetID
        /// Where its bytes are until a save copies them into the package.
        let file: URL
        /// The whole file, in its own samples (`frameCount ÷ sampleRate`), exact.
        let duration: SourceTime
    }

    /// Why a file was refused — said to the artist, never imported as silence.
    enum Failure: Error, Equatable {
        case couldNotCopy
        case unreadable
        case empty
    }

    /// The rate the length is first read at. Any rate would do: the file's own rate is read from it, and the
    /// file is opened again at that rate when the two differ (`duration(of:decoder:)`).
    static let probeFormat = SoundFormat(sampleRate: 48_000, channels: 2)

    /// **The file's name in the package**: a fresh id and the picked file's own extension, so two imports of
    /// one file never share a name and Files still says what the file is.
    static func assetName(for picked: URL, id: UUID = UUID()) -> SoundAssetID {
        let suffix = picked.pathExtension.isEmpty ? "audio" : picked.pathExtension.lowercased()
        return SoundAssetID("\(id.uuidString)_sound.\(suffix)")
    }

    /// **Copies `picked` in and reads its length.** Off main. A file that will not open as sound, or holds
    /// none, is removed again and refused.
    static func stage(_ picked: URL, decoder: any SoundDecoder, id: UUID = UUID()) throws -> Staged {
        let fm = FileManager.default
        let asset = assetName(for: picked, id: id)
        let destination = directory.appendingPathComponent(asset.fileName)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try? fm.removeItem(at: destination)
            try fm.copyItem(at: picked, to: destination)
        } catch {
            throw Failure.couldNotCopy
        }
        do {
            return Staged(asset: asset, file: destination, duration: try duration(of: destination, decoder: decoder))
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    /// **The file's length in its own samples**: the count at the probe rate is a resampled estimate, so a
    /// file at another rate is opened again at its own and counted there.
    static func duration(of file: URL, decoder: any SoundDecoder) throws -> SourceTime {
        let probe: any SoundSource
        do { probe = try decoder.open(file, as: probeFormat) } catch { throw Failure.unreadable }
        let own = probe.sourceFormat.sampleRate
        guard own > 0 else { throw Failure.unreadable }
        let source: any SoundSource
        if own == probe.format.sampleRate {
            source = probe
        } else {
            do { source = try decoder.open(file, as: SoundFormat(sampleRate: own, channels: probeFormat.channels)) }
            catch { throw Failure.unreadable }
        }
        guard source.frameCount > 0 else { throw Failure.empty }
        return SourceTime(value: source.frameCount, timescale: Int32(clamping: own))
    }

    /// **The clip an import lands as**: the whole file, starting on `frame` (the playhead when it was picked).
    static func clip(for staged: Staged, at frame: Int) -> SoundClip {
        SoundClip(asset: staged.asset, start: SourceTime(value: Int64(max(frame, 0)), timescale: 1),
                  sourceIn: .zero, sourceOut: staged.duration)
    }

    /// **Where an imported clip goes: a track of its own**, below the others, so an import never lands on a
    /// clip already placed. Named "Sound N", N one past the tracks already there.
    static func adding(_ clip: SoundClip, to tracks: [SoundTrack]) -> [SoundTrack] {
        tracks + [SoundTrack(name: "Sound \(tracks.count + 1)", clips: [clip])]
    }
}
