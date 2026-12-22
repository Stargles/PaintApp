import Foundation

/// Strict filesystem reads used before deleting library data. Unknown or linked entries are not
/// empty files/directories; callers preserve them when their identity cannot be established.
nonisolated enum ProjectFileTree {
    enum Entry: Equatable {
        case directory
        case file(bytes: UInt64)
    }

    enum ReadError: Error {
        case unsupportedEntry(URL)
    }

    static func entry(at url: URL) throws -> Entry {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: [
            .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey
        ])
        guard values.isSymbolicLink == false else { throw ReadError.unsupportedEntry(url) }
        if values.isDirectory == true { return .directory }
        guard values.isRegularFile == true, let size = values.fileSize, size >= 0 else {
            throw ReadError.unsupportedEntry(url)
        }
        return .file(bytes: UInt64(size))
    }

    /// **Whether the filesystem refuses to read `directory` right now**, as opposed to content that is
    /// missing or malformed: a permission or I/O error, or a file iCloud has not downloaded yet (it leaves
    /// a hidden `.name.icloud` in its place). A package that is merely not readable yet is left alone and
    /// looked at again, never restored over and never counted as done. Reads one byte of each file; asked
    /// only of a package that already failed validation. Links and special files are not followed.
    static func refusesRead(_ directory: URL) -> Bool {
        let entries: [URL]
        do { entries = try children(of: directory) } catch { return isRefusal(error) }
        for child in entries {
            let name = child.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") { return true }
            do {
                switch try entry(at: child) {
                case .directory:
                    if refusesRead(child) { return true }
                case .file:
                    let handle = try FileHandle(forReadingFrom: child)
                    defer { try? handle.close() }
                    _ = try handle.read(upToCount: 1)
                }
            } catch {
                if isRefusal(error) { return true }
            }
        }
        return false
    }

    /// Everything but an entry that is not there or not ours.
    private static func isRefusal(_ error: Error) -> Bool {
        if error is ReadError { return false }
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain,
           error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError { return false }
        return !(error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
    }

    static func children(of directory: URL) throws -> [URL] {
        guard try entry(at: directory) == .directory else {
            throw ReadError.unsupportedEntry(directory)
        }
        return try FileManager.default.contentsOfDirectory(at: directory,
                                                           includingPropertiesForKeys: nil)
    }

    /// Exact tree/content identity, including empty directories, with at most two 64 KiB file
    /// buffers. Aggregate sizes alone cannot establish that an existing destination is our copy.
    static func matches(source: URL, destination: URL) throws -> Bool {
        let sourceEntry = try entry(at: source)
        guard sourceEntry == (try entry(at: destination)) else { return false }
        switch sourceEntry {
        case .directory:
            let sourceChildren = try children(of: source)
            let destinationChildren = try children(of: destination)
            let names = Set(sourceChildren.map(\.lastPathComponent))
            guard names == Set(destinationChildren.map(\.lastPathComponent)) else { return false }
            for child in sourceChildren {
                guard try matches(source: child,
                                  destination: destination.appendingPathComponent(child.lastPathComponent)) else {
                    return false
                }
            }
            return true
        case .file:
            let first = try FileHandle(forReadingFrom: source)
            defer { try? first.close() }
            let second = try FileHandle(forReadingFrom: destination)
            defer { try? second.close() }
            while true {
                let chunk = try autoreleasepool {
                    let a = try first.read(upToCount: 64 * 1024) ?? Data()
                    let b = try second.read(upToCount: 64 * 1024) ?? Data()
                    return (equal: a == b, end: a.isEmpty)
                }
                guard chunk.equal else { return false }
                if chunk.end { return true }
            }
        }
    }
}
