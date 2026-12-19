import XCTest

/// **The three tiers, under a budget a test controls** (VIEWPORT_RENDER.md §2.1): a real `MemoryBudget` of a
/// few KiB with a synchronous spiller, tiles of 16×16 (1 KiB), and a `TileFiles` in memory that counts what
/// the store asked of it. Nothing here waits: every spill and eviction happens inside the call that causes it.
final class TileStoreLogicTests: XCTestCase {

    private func make(budget bytes: Int, diskLimit: Int = .max, spills: Bool = true)
        -> (store: TileStore, budget: MemoryBudget, files: TileMemoryFiles) {
        let budget = MemoryBudget(totalBytes: bytes)
        budget.spiller = spills ? { $0() } : { _ in }
        let files = TileMemoryFiles()
        return (TileStore(budget: budget, files: files, diskLimit: { diskLimit }), budget, files)
    }

    private func key(_ column: Int, content: UInt8 = 1) -> TileKey { TileFixtures.key(content, column: column) }
    private func tile(_ seed: UInt64) -> Tile { TileFixtures.noise(seed: seed) }
    private let tileBytes = 16 * 16 * 4

    private func pixels(_ content: TileContent?, file: StaticString = #filePath, line: UInt = #line) -> Tile? {
        guard case .pixels(let tile)? = content else { XCTFail("expected pixels, got \(String(describing: content))", file: file, line: line); return nil }
        return tile
    }

    // MARK: - Directory entries

    func testEmptyAndSingleColourTilesAreDirectoryEntriesOnly() {
        let (store, budget, files) = make(budget: 1 << 20)
        store.put(Tile(solid: 0, width: 16, height: 16), for: key(0), origin: .irreplaceable)
        store.put(Tile(solid: 0xFFFF_FFFF, width: 16, height: 16), for: key(1), origin: .rebuildable(ms: 5))
        XCTAssertEqual(store.state(of: key(0)), .empty)
        XCTAssertEqual(store.state(of: key(1)), .solid)
        XCTAssertEqual(budget.entryBytes, 0, "no memory charged")
        XCTAssertEqual(files.fileCount, 0, "no file")
        XCTAssertEqual(store.tile(for: key(0)), .empty)
        XCTAssertEqual(store.tile(for: key(1)), .solid(0xFFFF_FFFF))
        XCTAssertEqual(store.counters.diskReads, 0, "no decode")
        XCTAssertEqual(store.counters.rebuilds, 0)
    }

    func testAKeyOnNoTierAnswersNil() {
        let (store, _, _) = make(budget: 1 << 20)
        XCTAssertNil(store.tile(for: key(0)))
        XCTAssertNil(store.state(of: key(0)))
    }

    // MARK: - Resident

    func testAPixelTileIsChargedAndReadFromMemory() {
        let (store, budget, files) = make(budget: 1 << 20)
        store.put(tile(1), for: key(0), origin: .irreplaceable)
        XCTAssertEqual(budget.entryBytes(named: "Tile"), tileBytes)
        XCTAssertEqual(store.state(of: key(0)), .resident(alsoOnDisk: false))
        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(1))
        XCTAssertEqual(store.counters.residentHits, 1)
        XCTAssertEqual(files.writes, 0, "room enough: nothing is written")
    }

    /// The §3.8 trap, generalised: two tiles of one size at different places must stay two tiles — resident,
    /// and again after a round trip through the disk.
    func testTwoTilesOfOneSizeAtDifferentPlacesNeverShare() {
        let (store, _, _) = make(budget: 1 << 20)
        store.put(tile(1), for: key(0), origin: .rebuildable(ms: 5), nextUse: .unlikely)
        store.put(tile(2), for: key(1), origin: .rebuildable(ms: 5), nextUse: .unlikely)
        XCTAssertEqual(store.state(of: key(0)), .onDisk)
        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(1))
        XCTAssertEqual(pixels(store.tile(for: key(1))), tile(2))
        XCTAssertNotEqual(tile(1), tile(2))
    }

    // MARK: - Resident → disk

    func testOverTheBudgetTheArtistsTileGoesToDiskAndComesBackIdentical() {
        let (store, budget, files) = make(budget: 2 * 1024)
        for column in 0..<3 { store.put(tile(UInt64(column)), for: key(column), origin: .irreplaceable) }
        XCTAssertEqual(store.state(of: key(0)), .onDisk, "the least recently used goes first")
        XCTAssertEqual(store.state(of: key(1)), .resident(alsoOnDisk: false))
        XCTAssertEqual(store.state(of: key(2)), .resident(alsoOnDisk: false))
        XCTAssertEqual(files.writes, 1)
        XCTAssertEqual(store.diskBytes, files.totalBytes)
        XCTAssertLessThanOrEqual(budget.entryBytes, 2 * 1024)

        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(0), "read back from the file, byte for byte")
        XCTAssertEqual(store.counters.diskReads, 1)
        XCTAssertEqual(store.state(of: key(0)), .resident(alsoOnDisk: true))
        XCTAssertEqual(store.state(of: key(1)), .onDisk, "bringing one back makes room by taking the next oldest")
        XCTAssertLessThanOrEqual(budget.entryBytes, 2 * 1024)
    }

    /// A put keeps the tile it was handed (the manager is told to leave it), so with no room at all the *next* put
    /// is what sends the first to disk — and it comes back whole.
    func testTheArtistsTileIsNeverLostWhenTheBudgetIsZero() {
        let (store, budget, _) = make(budget: 0)
        store.put(tile(3), for: key(0), origin: .irreplaceable)
        store.put(tile(4), for: key(1), origin: .irreplaceable)
        XCTAssertEqual(store.state(of: key(0)), .onDisk)
        XCTAssertEqual(budget.entryBytes, tileBytes, "only the tile just put is held")
        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(3))
        XCTAssertEqual(store.state(of: key(1)), .onDisk)
        XCTAssertEqual(pixels(store.tile(for: key(1))), tile(4))
    }

    func testAFailedWriteKeepsTheArtistsPixelsInMemory() {
        let (store, _, files) = make(budget: 1024)
        files.failWrites = true
        store.put(tile(1), for: key(0), origin: .irreplaceable)
        store.put(tile(2), for: key(1), origin: .irreplaceable)
        XCTAssertGreaterThanOrEqual(store.counters.failedWrites, 1)
        XCTAssertEqual(store.state(of: key(0)), .resident(alsoOnDisk: false), "not dropped, though over the budget")
        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(1))
        files.failWrites = false
        store.setNextUse(.soon(rank: 0), for: key(0))
        store.put(tile(3), for: key(2), origin: .irreplaceable)
        XCTAssertEqual(store.state(of: key(0)), .onDisk, "the next eviction tries the write again")
        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(1))
    }

    // MARK: - Rebuild

    func testARebuildableTileIsDroppedNotWrittenAndRebuiltOnce() {
        let (store, _, files) = make(budget: 2 * 1024)
        for column in 0..<3 { store.put(tile(UInt64(column)), for: key(column), origin: .rebuildable(ms: 400)) }
        XCTAssertNil(store.state(of: key(0)), "gone, since it can be made again")
        XCTAssertEqual(files.writes, 0, "an eviction writes nothing for a tile that can be rebuilt")
        var makes = 0
        let rebuild = TileRebuild(ms: 400) { makes += 1; return self.tile(0) }
        XCTAssertEqual(pixels(store.tile(for: key(0), rebuild: rebuild)), tile(0))
        XCTAssertEqual(makes, 1)
        XCTAssertEqual(pixels(store.tile(for: key(0), rebuild: rebuild)), tile(0))
        XCTAssertEqual(makes, 1, "the rebuilt tile is resident, so the second read is a hit")
        XCTAssertEqual(store.counters.rebuilds, 1)
    }

    func testARebuildThatAnswersNilAnswersNil() {
        let (store, _, _) = make(budget: 1 << 20)
        XCTAssertNil(store.tile(for: key(0), rebuild: TileRebuild(ms: 1) { nil }))
        XCTAssertNil(store.state(of: key(0)))
    }

    func testARebuildOfSingleColourIsADirectoryEntry() {
        let (store, budget, _) = make(budget: 1 << 20)
        let white = Tile(solid: 0xFFFF_FFFF, width: 16, height: 16)
        XCTAssertEqual(store.tile(for: key(0), rebuild: TileRebuild(ms: 1) { white }), .solid(0xFFFF_FFFF))
        XCTAssertEqual(store.state(of: key(0)), .solid)
        XCTAssertEqual(budget.entryBytes, 0)
    }

    // MARK: - Spill

    func testAnUnlikelyTileIsWrittenAndItsBytesReleased() {
        let (store, budget, files) = make(budget: 1 << 20)
        store.put(tile(1), for: key(0), origin: .rebuildable(ms: 400))
        XCTAssertEqual(files.writes, 0)
        store.setNextUse(.unlikely, for: key(0))
        XCTAssertEqual(files.writes, 1, "stated unlikely, the budget has it written")
        XCTAssertEqual(store.state(of: key(0)), .onDisk)
        XCTAssertEqual(budget.entryBytes, 0, "its bytes are no longer memory")

        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(1), "a read is a decode, not a rebuild")
        XCTAssertEqual(store.counters.rebuilds, 0)
        XCTAssertEqual(store.state(of: key(0)), .resident(alsoOnDisk: true))
        XCTAssertEqual(budget.entryBytes, tileBytes)

        store.setNextUse(.soon(rank: 0), for: key(0))
        budget.totalBytes = 0
        budget.settle()
        XCTAssertEqual(store.state(of: key(0)), .onDisk, "evicted again without a second write: the file is still good")
        XCTAssertEqual(files.writes, 1)
    }

    func testTheDiskLimitDropsARebuildableTileAndKeepsTheArtistsPixelsInMemory() {
        let (store, _, files) = make(budget: 1 << 20, diskLimit: 1500)
        store.put(tile(1), for: key(0), origin: .rebuildable(ms: 400))
        store.put(tile(2), for: key(1), origin: .rebuildable(ms: 400))
        store.put(tile(3), for: key(2), origin: .irreplaceable)
        for column in 0..<3 { store.setNextUse(.unlikely, for: key(column)) }
        XCTAssertEqual(store.state(of: key(0)), .onDisk)
        XCTAssertNil(store.state(of: key(1)), "past the limit, a tile that can be made again is not kept")
        XCTAssertEqual(store.state(of: key(2)), .resident(alsoOnDisk: false), "the last copy must remain readable")
        XCTAssertEqual(pixels(store.tile(for: key(2))), tile(3))
        XCTAssertEqual(files.fileCount, 1)
        XCTAssertLessThanOrEqual(files.totalBytes, 1500)
    }

    func testAnUnfinishedWriteCountsAgainstTheLimitAndDiscardReleasesABlockedEdit() {
        let (store, budget, files) = make(budget: 1 << 20, diskLimit: 1500)
        let other = key(1)
        store.put(tile(2), for: other, origin: .irreplaceable)
        files.beforeFirstWrite = { store.setNextUse(.unlikely, for: other) }
        XCTAssertTrue(store.putOnDisk(tile(1), for: key(0), origin: .rebuildable(ms: 1)))
        XCTAssertEqual(files.fileCount, 1, "the same space cannot be promised twice")
        XCTAssertEqual(budget.entryBytes, tileBytes, "the blocked tile stays charged")
        XCTAssertFalse(store.admitEdit())
        store.remove(other)
        XCTAssertTrue(store.admitEdit(), "discarding the last blocked tile releases admission")
        XCTAssertEqual(store.diskBytes, files.totalBytes)
    }

    // MARK: - Corrupt files

    func testADamagedFileIsMissingNeverEmpty() {
        let (store, _, files) = make(budget: 1 << 20)
        store.put(tile(1), for: key(0), origin: .rebuildable(ms: 400))
        store.put(tile(2), for: key(1), origin: .irreplaceable)
        store.setNextUse(.unlikely, for: key(0))
        store.setNextUse(.unlikely, for: key(1))
        files.names.forEach { files.corrupt(name: $0, with: Data([1, 2, 3])) }
        XCTAssertEqual(pixels(store.tile(for: key(0), rebuild: TileRebuild(ms: 1) { self.tile(1) })), tile(1),
                       "a rebuildable tile whose file is damaged is rebuilt")
        XCTAssertNil(store.tile(for: key(1)), "the artist's lost tile answers nil, not an empty tile")
        XCTAssertEqual(store.counters.corruptFiles, 2)
        XCTAssertNil(store.state(of: key(1)))
        XCTAssertEqual(files.fileCount, 0)
        XCTAssertEqual(store.diskBytes, 0)
    }

    // MARK: - Replacing and removing

    func testReplacingAKeyDeletesTheOldFile() {
        let (store, budget, files) = make(budget: 1 << 20)
        store.put(tile(1), for: key(0), origin: .rebuildable(ms: 400), nextUse: .unlikely)
        XCTAssertEqual(files.fileCount, 1)
        store.put(tile(2), for: key(0), origin: .rebuildable(ms: 400))
        XCTAssertEqual(files.fileCount, 0)
        XCTAssertEqual(store.diskBytes, 0)
        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(2))
        store.put(Tile(solid: 0, width: 16, height: 16), for: key(0), origin: .rebuildable(ms: 400))
        XCTAssertEqual(budget.entryBytes, 0, "an empty tile under the key releases the pixels")
        XCTAssertEqual(store.state(of: key(0)), .empty)
    }

    func testRemoveAndRemoveAllReleaseEverything() {
        let (store, budget, files) = make(budget: 1 << 20)
        for column in 0..<3 { store.put(tile(UInt64(column)), for: key(column), origin: .irreplaceable) }
        store.setNextUse(.unlikely, for: key(0))
        store.setNextUse(.unlikely, for: key(1))
        XCTAssertEqual(files.fileCount, 2)
        store.remove(key(0))
        XCTAssertEqual(files.fileCount, 1)
        XCTAssertNil(store.state(of: key(0)))
        store.removeAll()
        XCTAssertEqual(files.fileCount, 0)
        XCTAssertEqual(store.tileCount, 0)
        XCTAssertEqual(store.diskBytes, 0)
        XCTAssertEqual(budget.entryBytes, 0)
    }

    // MARK: - Eviction order (the manager's, as the store states it)

    /// Further-off tiles go first.
    func testTheFurthestOffTileGoesFirst() {
        let (store, _, _) = make(budget: 3 * 1024)
        store.put(tile(0), for: key(0), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 0))
        store.put(tile(1), for: key(1), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 5))
        store.put(tile(2), for: key(2), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 2))
        store.put(tile(3), for: key(3), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 0))
        XCTAssertNil(store.state(of: key(1)), "rank 5 is the furthest")
        store.put(tile(4), for: key(4), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 0))
        XCTAssertNil(store.state(of: key(2)), "then rank 2")
        store.put(tile(5), for: key(5), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 0))
        XCTAssertNil(store.state(of: key(0)), "equal ranks and costs: the least recently used")
        XCTAssertNotNil(store.state(of: key(3)))
    }

    func testAnUnlikelyTileGoesBeforeASoonOne() {
        let (store, _, _) = make(budget: 2 * 1024, spills: false)
        store.put(tile(0), for: key(0), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 9))
        store.put(tile(1), for: key(1), origin: .rebuildable(ms: 5), nextUse: .unlikely)
        store.put(tile(2), for: key(2), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 0))
        XCTAssertNil(store.state(of: key(1)), "not the oldest (0) and not the furthest soon (rank 9): the one nobody expects")
        XCTAssertNotNil(store.state(of: key(0)))
    }

    func testTheCheapestToRebuildPerByteGoesFirst() {
        let (store, _, _) = make(budget: 3 * 1024)
        store.put(tile(0), for: key(0), origin: .rebuildable(ms: 100), nextUse: .soon(rank: 0))
        store.put(tile(1), for: key(1), origin: .rebuildable(ms: 1), nextUse: .soon(rank: 0))
        store.put(tile(2), for: key(2), origin: .rebuildable(ms: 50), nextUse: .soon(rank: 0))
        store.put(tile(3), for: key(3), origin: .rebuildable(ms: 10), nextUse: .soon(rank: 0))
        XCTAssertNil(store.state(of: key(1)), "a 1 ms rebuild is the cheapest to lose")
        XCTAssertNotNil(store.state(of: key(0)))
    }

    func testReadingATileKeepsItFromBeingTheLeastRecentlyUsed() {
        let (store, _, _) = make(budget: 3 * 1024)
        for column in 0..<3 { store.put(tile(UInt64(column)), for: key(column), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 0)) }
        _ = store.tile(for: key(0), nextUse: .soon(rank: 0))
        store.put(tile(3), for: key(3), origin: .rebuildable(ms: 5), nextUse: .soon(rank: 0))
        XCTAssertNil(store.state(of: key(1)), "0 was read after 1, so 1 is the oldest")
        XCTAssertNotNil(store.state(of: key(0)))
    }

    func testATileOnScreenIsNeverEvicted() {
        let (store, _, _) = make(budget: 2 * 1024)
        for column in 0..<4 { store.put(tile(UInt64(column)), for: key(column), origin: .irreplaceable, nextUse: .now) }
        for column in 0..<4 { XCTAssertEqual(store.state(of: key(column)), .resident(alsoOnDisk: false), "tile \(column)") }
    }

    // MARK: - The device's files

    func testDirectoryFilesRoundTripOnARealDisk() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TileStoreLogicTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = DirectoryTileFiles(directory: directory)
        XCTAssertNil(files.read(name: "a.tile"))
        XCTAssertTrue(files.write(Data([1, 2, 3]), name: "a.tile"))
        XCTAssertEqual(files.read(name: "a.tile"), Data([1, 2, 3]))
        files.remove(name: "a.tile")
        XCTAssertNil(files.read(name: "a.tile"))
        XCTAssertTrue(files.write(Data([4]), name: "b.tile"))
        files.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))

        let budget = MemoryBudget(totalBytes: 0)
        let store = TileStore(budget: budget, files: DirectoryTileFiles(directory: directory), diskLimit: { .max })
        store.put(tile(8), for: key(0), origin: .irreplaceable)
        store.put(tile(9), for: key(1), origin: .irreplaceable)
        XCTAssertEqual(store.state(of: key(0)), .onDisk)
        XCTAssertEqual(pixels(store.tile(for: key(0))), tile(8), "through a real file")
        store.removeAll()
    }
}
