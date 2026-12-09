import Foundation
import UIKit

/// One immutable version of a cel raster, baked tier or placed picture. A snapshot retains this small handle;
/// pixels are acquired only when a consumer actually draws or encodes this version.
final class RasterSource: RasterResidencyCandidate {
    let residencyID = UUID()
    let size: CGSize
    let descriptor: RasterImageDescriptor
    let logicalPayloadBytes: Int
    let residency: RasterResidency
    private let lock = NSLock()
    private var image: UIImage?
    private var lease: RasterSurface.ReadLease?
    private var backing: ProjectStore.RasterBacking?
    private var exportedPNG: ProjectStore.RasterBacking?
    private var loading: DispatchGroup?
    private var isCheckpointing = false
    private var transparencyProven: Bool?
    private weak var originalAllocation: RasterResidency.Allocation?
    /// This version's cells (VIEWPORT_RENDER §2.4, V5): handed over when it is made from another version, else made
    /// on first ask from its resident picture. Once a version has cells it needs no file to let its picture go.
    private var grid: RasterTileGrid?

    private init(size: CGSize, residency: RasterResidency, backing: ProjectStore.RasterBacking?,
                 lease: RasterSurface.ReadLease? = nil) {
        self.size = size
        guard let descriptor = lease?.descriptor ?? backing?.descriptor else { preconditionFailure("A source requires immutable native pixels or backing") }
        self.descriptor = descriptor
        self.logicalPayloadBytes = lease?.allocation.byteCount ?? descriptor.byteCount ?? Int.max
        self.residency = residency
        self.backing = backing
        self.lease = lease
        self.originalAllocation = lease?.allocation
        residency.register(self)
    }

    deinit { residency.unregister(residencyID) }

    static func snapshot(of surface: RasterSurface, size: CGSize) -> RasterSource {
        RasterSource(size: size, residency: surface.residency, backing: nil,
                     lease: surface.readLease())
    }

    static func backed(by backing: ProjectStore.RasterBacking, using residency: RasterResidency) -> RasterSource {
        RasterSource(size: backing.size, residency: residency, backing: backing)
    }

    /// Persistent pixel operations share this admitted drawing seam. The drawing must complete in
    /// private storage before an immutable handle is published or a live cel can be replaced.
    static func render(size: CGSize, using residency: RasterResidency = .shared,
                       drawing: (CGContext) -> Bool) -> Result<RasterSource, RasterResidency.Failure> {
        RasterSurface.render(size: size, using: residency, drawing: drawing).map { snapshot(of: $0, size: size) }
    }

    func resized(to size: CGSize, placing content: CGRect) -> Result<RasterSource, RasterResidency.Failure> {
        resolveImage().flatMap { image in
            Self.render(size: size, using: residency) { context in
                if content.size != self.size { context.interpolationQuality = .high }
                image.draw(in: content)
                return true
            }
        }
    }

    /// **A new version of these pixels with `tiles` written over them** — each a pixel rectangle and its premultiplied
    /// RGBA8 rows, top row first. The untouched pixels are this version's pages, shared copy-on-write
    /// (`RasterSurface.copying`), so the new version costs about what its tiles cost, never a pass over the canvas
    /// (owner, Dec 7: an edit's latency follows its area; LIQUIFY.md §8.4). A version in another layout (a PNG
    /// backing's decode) is drawn into the new one first.
    func writing(_ tiles: [(rect: CGRect, bytes: [UInt8])]) -> Result<RasterSource, RasterResidency.Failure> {
        resolveImage().flatMap { image in
            lock.lock(); let lease = self.lease; lock.unlock()
            let copied = lease.flatMap { RasterSurface.copying($0, using: residency) }
                ?? RasterSurface.render(size: size, using: residency) { _ in
                    image.draw(in: CGRect(origin: .zero, size: self.size)); return true
                }
            return copied.flatMap { Self.writing(tiles, into: $0, size: size) }
        }
    }

    /// `tiles` written into `surface`, which the caller owns and gives up, as a version of a `size` picture.
    static func writing(_ tiles: [(rect: CGRect, bytes: [UInt8])], into surface: RasterSurface,
                        size: CGSize) -> Result<RasterSource, RasterResidency.Failure> {
        surface.mutate { context -> Bool in
            guard let base = context.data else { return false }
            let canvas = CGRect(x: 0, y: 0, width: surface.width, height: surface.height)
            for tile in tiles {
                guard canvas.contains(tile.rect) else { return false }
                let x = Int(tile.rect.minX), y = Int(tile.rect.minY)
                let rowBytes = Int(tile.rect.width) * 4, rows = Int(tile.rect.height)
                guard tile.bytes.count == rowBytes * rows else { return false }
                let first = base + y * context.bytesPerRow + x * 4
                tile.bytes.withUnsafeBytes { raw in
                    for row in 0..<rows {
                        (first + row * context.bytesPerRow).copyMemory(from: raw.baseAddress! + row * rowBytes,
                                                                       byteCount: rowBytes)
                    }
                }
            }
            return true
        }.flatMap { $0 ? .success(snapshot(of: surface, size: size)) : .failure(.invalidSize) }
    }

    func cropped(to rect: CGRect) -> Result<RasterSource, RasterResidency.Failure> {
        resolveImage().flatMap { image in
            Self.render(size: rect.size, using: residency) { _ in
                image.draw(at: CGPoint(x: -rect.minX, y: -rect.minY))
                return true
            }
        }
    }

    func flipped(horizontal: Bool) -> Result<RasterSource, RasterResidency.Failure> {
        resolveImage().flatMap { image in
            Self.render(size: size, using: residency) { context in
                if horizontal { context.translateBy(x: size.width, y: 0); context.scaleBy(x: -1, y: 1) }
                else { context.translateBy(x: 0, y: size.height); context.scaleBy(x: 1, y: -1) }
                image.draw(in: CGRect(origin: .zero, size: size))
                return true
            }
        }
    }

    var isCertainlyTransparent: Bool {
        lock.lock(); defer { lock.unlock() }
        return transparencyProven == true
    }

    /// Called on a preparation worker before contributor classification. A pinned version needs
    /// no image, decode or pixel allocation. Metadata reads never initiate this exact alpha scan.
    func prepareTransparencyProof(admittingScan: (Int) -> Bool) -> Result<Bool, RasterResidency.Failure> {
        lock.lock()
        while let loading {
            lock.unlock()
            loading.wait()
            lock.lock()
        }
        if let transparencyProven { lock.unlock(); return .success(transparencyProven) }
        // Unresolved backing is unknown. Its ordinary admitted decode supplies the same proof;
        // preparation must not accumulate decoded images before the selected draw is admitted.
        guard let lease, lease.descriptor.alpha8Layout != nil else { lock.unlock(); return .success(false) }
        let loading = DispatchGroup()
        loading.enter()
        self.loading = loading
        lock.unlock()
        var inspected: Bool?
        defer {
            lock.lock()
            if let inspected { transparencyProven = inspected }
            self.loading = nil
            lock.unlock()
            loading.leave()
        }
        // Row padding is ignored; this is the exact maximum number of native alpha-cell visits.
        guard admittingScan(lease.descriptor.width * lease.descriptor.height) else { return .failure(.budgetExceeded) }
        let transparent = lease.isFullyTransparent
        inspected = transparent
        return .success(transparent)
    }

    /// A foreign renderer's output is copied into the source owner's provider-backed allocation.
    /// Its existing picture is a borrowed working input during that copy, never an uncharged source.
    static func capture(_ image: UIImage, using residency: RasterResidency = .shared)
        -> Result<RasterSource, RasterResidency.Failure> {
        guard let cg = image.cgImage,
              RasterSurface.byteCount(width: cg.width, height: cg.height) != nil else {
            return .failure(.invalidSize)
        }
        let (inputBytes, overflow) = cg.bytesPerRow.multipliedReportingOverflow(by: cg.height)
        guard !overflow else { return .failure(.invalidSize) }
        return residency.admitWorking(inputBytes).flatMap { borrowed in
            defer { withExtendedLifetime(borrowed) {} }
            return RasterSurface.allocate(width: cg.width, height: cg.height, using: residency).flatMap { surface in
                surface.mutate { context in
                    UIGraphicsPushContext(context)
                    image.draw(in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                    UIGraphicsPopContext()
                }.map { snapshot(of: surface, size: CGSize(width: cg.width, height: cg.height)) }
            }
        }
    }

    /// Placed pictures retain their native samples, profile, decode table and presentation.
    /// The foreign wrapper is borrowed only while an independently owned provider is prepared.
    static func capturePlaced(_ image: UIImage, using residency: RasterResidency = .shared)
        -> Result<RasterSource, RasterResidency.Failure> {
        RasterPixelBuffer.capture(image, using: residency).map { lease in
            RasterSource(size: image.size, residency: residency, backing: nil, lease: lease)
        }
    }

    func resolveImage() -> Result<UIImage, RasterResidency.Failure> {
        lock.lock()
        while let loading {
            lock.unlock()
            loading.wait()
            lock.lock()
        }
        if let image {
            lock.unlock()
            residency.touch(residencyID)
            return .success(image)
        }
        let lease = self.lease
        let backing = self.backing
        let grid = self.grid
        guard lease != nil || backing != nil || grid != nil else {
            lock.unlock()
            return .failure(.unreadableBacking)
        }
        let loading = DispatchGroup()
        loading.enter()
        self.loading = loading
        lock.unlock()
        // No source/owner lock crosses decoding or admission. Another worker shares the result.
        let result: Result<UIImage, RasterResidency.Failure>
        var transparent: Bool?
        var decodedLease: RasterPixelBuffer.ReadLease?
        if let lease { result = lease.image() }
        else if let backing {
            result = backing.decode(using: residency, excluding: [residencyID]).flatMap {
                transparent = $0.isTransparent
                decodedLease = $0.lease
                return $0.lease.image()
            }
        } else if let grid {
            result = Self.assemble(grid, using: residency, excluding: [residencyID]).flatMap {
                decodedLease = $0
                return $0.image()
            }
        } else { result = .failure(.unreadableBacking) }
        lock.lock()
        if case .success(let image) = result {
            self.image = image
            if let decodedLease { self.lease = decodedLease; originalAllocation = decodedLease.allocation }
            if let transparent { transparencyProven = transparent }
        }
        self.loading = nil
        lock.unlock()
        loading.leave()
        residency.touch(residencyID)
        return result
    }

    /// **A thumbnail of this version that never makes a canvas-sized picture resident.** Pixels
    /// already resident are drawn as they are (an alias, nothing new); a source that is only a file
    /// is downsampled or decoded for the one draw (`RasterBacking.thumbnail`), and one that is only tiles assembled for it, rather than decoded
    /// whole into `image`, where it would sit charged against the residency for as long as it lasted.
    /// Its blankness proof is recorded either way, as `resolveImage` would have.
    func thumbnailImage(size: CGSize, format: UIGraphicsImageRendererFormat)
        -> Result<UIImage, RasterResidency.Failure> {
        lock.lock()
        let isResident = image != nil || lease != nil || loading != nil
        let backing = self.backing
        let blanknessKnown = transparencyProven != nil
        let cells = grid
        lock.unlock()
        // A version that is only tiles (it gave its picture up) is assembled for the one draw, as a file is decoded.
        if !isResident, backing == nil, let cells {
            return autoreleasepool {
                Self.assemble(cells, using: residency, excluding: [residencyID]).flatMap { $0.image() }.map { full in
                    UIGraphicsImageRenderer(size: size, format: format).image { _ in full.draw(in: CGRect(origin: .zero, size: size)) }
                }
            }
        }
        if !isResident, let backing {
            return backing.thumbnail(fitting: size, format: format, blanknessKnown: blanknessKnown,
                                     using: residency, excluding: [residencyID]).map { result in
                if let transparent = result.transparent {
                    lock.lock(); if transparencyProven == nil { transparencyProven = transparent }; lock.unlock()
                }
                return result.image
            }
        }
        return resolveImage().map { full in
            UIGraphicsImageRenderer(size: size, format: format).image { _ in
                full.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }

    /// A portable selected picture is a read, not a save checkpoint. Borrow the immutable native
    /// image and reserve the existing PNG encoder's workspace without changing its durable backing.
    /// Unlike prepareForSave, this completes on the caller's queue and schedules no package work.
    func portablePNGData() -> Result<Data, RasterResidency.Failure> {
        resolveImage().flatMap { image in
            ProjectStore.RasterBacking.admitCheckpoint(image, using: residency, excluding: [residencyID]).flatMap { encoder in
                defer { withExtendedLifetime(encoder) {} }
                return autoreleasepool {
                    guard let data = ProjectStore.encodeRasterPNG(image) else { return .failure(.checkpointFailed) }
                    return .success(data)
                }
            }
        }
    }

    /// Public files are derived once per immutable version and cloned by every later save.
    func copyPNG(to destination: URL) -> Result<Void, RasterResidency.Failure> {
        prepareForSave().flatMap { checkpoint in
            ProjectStore.cloneRasterResource(from: checkpoint.backing.url, to: destination)
                ? .success(()) : .failure(.checkpointFailed)
        }
    }

    func prepareForSave() -> Result<ProjectStore.RasterBacking.Checkpoint, RasterResidency.Failure> {
        prepareBacking(exportPNG: true)
    }

    /// Authoritative eviction never passes through the public PNG encoder.
    func checkpointForEviction() -> Result<ProjectStore.RasterBacking, RasterResidency.Failure> {
        prepareBacking(exportPNG: false).map(\.backing)
    }

    private func prepareBacking(exportPNG: Bool) -> Result<ProjectStore.RasterBacking.Checkpoint, RasterResidency.Failure> {
        lock.lock()
        let ready = exportPNG ? (exportedPNG ?? (backing?.isPNG == true ? backing : nil)) : backing
        if let ready { lock.unlock(); return .success(.init(backing: ready)) }
        guard !isCheckpointing, loading == nil else { lock.unlock(); return .failure(.checkpointPending) }
        isCheckpointing = true
        lock.unlock()
        let work = { [self] () -> Result<ProjectStore.RasterBacking.Checkpoint, RasterResidency.Failure> in
            let result = performPreparation(exportPNG: exportPNG)
            lock.lock(); isCheckpointing = false; lock.unlock()
            return result
        }
        if ProjectStore.isPerformingPackageMutation { return work() }
        ProjectStore.enqueueRasterCheckpoint { [self] in
            if case .success = work() {
                lock.lock(); image = nil; lease = nil; lock.unlock()
            }
        }
        return .failure(.checkpointPending)
    }

    private func performPreparation(exportPNG: Bool) -> Result<ProjectStore.RasterBacking.Checkpoint, RasterResidency.Failure> {
        precondition(ProjectStore.isPerformingPackageMutation)
        lock.lock(); let native = backing; lock.unlock()
        if native == nil {
            // resolveImage only borrows our own charged provider; never a foreign UIImage alias.
            if case .failure(let failure) = resolveImage() { return .failure(failure) }
            lock.lock(); let pixels = lease; lock.unlock()
            guard let pixels else { return .failure(.unreadableBacking) }
            switch ProjectStore.RasterBacking.checkpointNative(pixels) {
            case .failure(let failure): return .failure(failure)
            case .success(let prepared):
                lock.lock(); backing = prepared; originalAllocation?.markDurable(); lock.unlock()
            }
        }
        lock.lock(); let authoritative = backing; lock.unlock()
        guard let authoritative else { return .failure(.checkpointFailed) }
        guard exportPNG else { return .success(.init(backing: authoritative)) }
        if authoritative.isPNG { return .success(.init(backing: authoritative)) }
        return resolveImage().flatMap { image in
            ProjectStore.RasterBacking.admitCheckpoint(image, using: residency, excluding: [residencyID]).flatMap { encoder in
                ProjectStore.RasterBacking.checkpoint(image, using: residency, encoder: encoder).map { checkpoint in
                    lock.lock(); exportedPNG = checkpoint.backing; lock.unlock()
                    return checkpoint
                }
            }
        }
    }

    // MARK: - Tiles (VIEWPORT_RENDER §2.4)

    /// **This version's cells**: the ones it was made with, or — first asked for — every cell of its resident picture
    /// (no copy: each tile is its cell of the picture). Nil for a version that is not resident in the app's own layout
    /// (a file not yet decoded, a placed picture in a foreign layout): such a version is kept whole.
    var tileGrid: RasterTileGrid? {
        lock.lock(); defer { lock.unlock() }
        if let grid { return grid }
        guard let lease, lease.descriptor.isNativeRGBA8 else { return nil }
        let made = RasterTileGrid.homed(in: RasterTileHome(lease))
        grid = made
        return made
    }

    /// **Gives this version `cells`** (`RasterLayerTexture`'s versions, a fill sharing its base's cells) unless it has
    /// cells already — a version's cells are given once. False when it had.
    @discardableResult
    func settleTileGrid(_ cells: RasterTileGrid) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard grid == nil else { return false }
        grid = cells
        return true
    }

    /// The cells this version was given or has made, without making any.
    var existingTileGrid: RasterTileGrid? { lock.lock(); defer { lock.unlock() }; return grid }

    /// This version's resident picture, when it is in the app's own layout.
    var nativeLease: RasterPixelBuffer.ReadLease? {
        lock.lock(); defer { lock.unlock() }
        return lease.flatMap { $0.descriptor.isNativeRGBA8 ? $0 : nil }
    }

    /// **`tile` — one of this version's cells — has its pixels in this version's picture from now on**, so whatever
    /// picture held them can go.
    func adopt(_ tile: RasterTile) {
        if let lease = nativeLease { tile.rehome(to: RasterTileHome(lease)) }
    }

    /// **Lets this version's picture go, keeping its pixels as tiles**: every cell whose pixels the picture holds is
    /// copied into the store (only the cells no newer picture holds — see `adopt`), then the picture is released. A
    /// later read assembles it again (`resolveImage`). False when it is busy or has no cells.
    /// `nextUse` is what the store is told of those tiles: `.unlikely` (an eviction, a spill) asks for them on disk.
    @discardableResult
    func giveUpPicture(nextUse: MemoryBudget.NextUse = .soon(rank: 0)) -> Bool {
        guard let grid = tileGrid else { return false }
        lock.lock()
        guard let lease, loading == nil, !isCheckpointing else { lock.unlock(); return false }
        lock.unlock()
        for tile in grid.tiles where tile.isHomed(in: lease) { tile.materialize(nextUse: nextUse) }
        lock.lock(); defer { lock.unlock() }
        guard self.lease === lease, loading == nil, !isCheckpointing else { return false }
        image = nil
        self.lease = nil
        return true
    }

    /// **`cells` drawn into a picture of their own** — a zeroed buffer, so blank cells cost no write — charged to
    /// `residency` as any resident version is. Its pixels are the tiles', so it needs no checkpoint to go again.
    private static func assemble(_ cells: RasterTileGrid, using residency: RasterResidency,
                                 excluding: Set<UUID>) -> Result<RasterPixelBuffer.ReadLease, RasterResidency.Failure> {
        RasterSurface.allocate(width: cells.width, height: cells.height, using: residency, excluding: excluding).flatMap { surface in
            surface.mutate { context -> Bool in
                guard let base = context.data else { return false }
                return cells.write(into: base, rowBytes: context.bytesPerRow, skippingBlank: true)
            }.flatMap { written in
                guard written else { return .failure(.unreadableBacking) }
                surface.allocation.markDurable()
                return .success(surface.readLease())
            }
        }
    }

    /// **Shares `base`'s cells where this version's pixels are the same** — a whole-picture edit (a fill) that left
    /// most of the cel as it was keeps those cells as `base`'s tiles, so an undo step holds only the cells it changed.
    /// Each cell is compared once (the edit already drew the whole picture). The shared tiles move into this
    /// picture when the step records (`RasterUndoCost.kept`), not before: a discarded edit leaves `base` as it was.
    func sharingCells(with base: RasterSource) {
        guard let lease = nativeLease, let theirs = base.tileGrid, theirs.width == lease.descriptor.width,
              theirs.height == lease.descriptor.height else { return }
        let cells = RasterTileGrid.homed(in: RasterTileHome(lease))
        let rowBytes = lease.descriptor.bytesPerRow
        var scratch = [UInt8](repeating: 0, count: Tile.side * Tile.side * Tile.bytesPerPixel)
        var shared: [Int] = []
        lease.withBytes { mine in
            for index in cells.cells.indices {
                let rect = cells.rect(ofCell: index)
                let tileRow = rect.width * Tile.bytesPerPixel
                let first = mine.baseAddress! + rect.y * rowBytes + rect.x * Tile.bytesPerPixel
                let same: Bool = scratch.withUnsafeMutableBytes { buffer in
                    if let tile = theirs[index] {
                        guard tile.copyPixels(into: buffer.baseAddress!, rowBytes: tileRow) else { return false }
                    } else {
                        buffer.initializeMemory(as: UInt8.self, repeating: 0)
                    }
                    return (0..<rect.height).allSatisfy { memcmp(first + $0 * rowBytes, buffer.baseAddress! + $0 * tileRow, tileRow) == 0 }
                }
                if same { shared.append(index) }
            }
        }
        settleTileGrid(cells.replacing(shared, with: shared.map { theirs[$0] }))
    }

    func releaseResidentPixels() -> Bool {
        guard lock.try() else { return false }
        guard image != nil || lease != nil, loading == nil, !isCheckpointing else { lock.unlock(); return false }
        let needsCheckpoint = backing == nil
        lock.unlock()
        // A version in the app's own layout lets its picture go into the tile store, cell by cell; only a placed
        // picture in a foreign layout still needs its whole-picture checkpoint.
        if needsCheckpoint, tileGrid != nil { return giveUpPicture(nextUse: .unlikely) }
        if needsCheckpoint {
            guard case .success = checkpointForEviction() else { return false }
        }
        lock.lock()
        guard backing != nil, loading == nil, !isCheckpointing else { lock.unlock(); return false }
        image = nil; lease = nil
        lock.unlock()
        return true
    }
}

/// **An undo step's picture versions go to disk through the raster store they already have** — the
/// checkpoint `RasterResidency` writes before it evicts (`releaseResidentPixels`), read back on the next
/// `resolveImage`. No second store: the step names what to write, the manager says when.
extension RasterSource: UndoSpillable {
    var spillableBytes: Int { logicalPayloadBytes }

    /// Written and let go, or already on disk — or its write queued on the package queue, which lets the
    /// pixels go when it lands (outside that queue a checkpoint is asynchronous). False when busy.
    func spill() -> Bool {
        if releaseResidentPixels() || !isResident { return true }
        lock.lock(); defer { lock.unlock() }
        return isCheckpointing
    }

    /// Whether this version's pixels are in memory now.
    var isResident: Bool {
        lock.lock(); defer { lock.unlock() }
        return image != nil || lease != nil
    }
}

/// A picture version is its own identity: two elements show the same picture only when they hold the
/// same version, which is what a vector element's equality needs.
extension RasterSource: Equatable {
    static func == (lhs: RasterSource, rhs: RasterSource) -> Bool { lhs === rhs }
}
