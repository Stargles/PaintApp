/// **Whether a finger or pencil is on the glass, or lifted less than `settle` ago** — SCHEDULER.md rule
/// 3's switch. A pure value over the scheduler's clock; `Scheduler` holds one under its lock.
///
/// It is fed the window's one touch count (`ModifierHoldHost`), pencil and fingers alike. A count that
/// never comes back to zero cannot hold work for ever: past `stuckAfter` with no change it is taken as
/// a missed end and stops holding.
///
/// **It holds R3 and the R2 work nobody is looking at, never R1**: the touch is usually what asked for
/// the answer, and a frame step's read held by its own tap waited 250–500 ms (SCHEDULER_DESIGN.md §0).
struct TouchFlag: Equatable {
    /// How long after the last touch lifts later work keeps waiting.
    static let settle = 0.25
    /// A count unchanged this long is taken to be stranded, not a hand at rest.
    static let stuckAfter = 10.0

    private(set) var touchesDown = 0
    private var lastChange = -Double.infinity
    private var lastLift = -Double.infinity

    /// The window's touch count changed.
    mutating func touches(_ count: Int, at time: Double) {
        if count == 0, touchesDown > 0 { lastLift = time }
        touchesDown = count
        lastChange = time
    }

    /// Whether later work waits at `time`.
    func isHeld(at time: Double) -> Bool {
        if touchesDown > 0 { return time - lastChange < Self.stuckAfter }
        return time - lastLift < Self.settle
    }

    /// When the hold next ends of its own accord, if a touch is not down — the moment held work is
    /// looked at again.
    func releases(after time: Double) -> Double? {
        if touchesDown > 0 { return lastChange + Self.stuckAfter }
        let end = lastLift + Self.settle
        return end > time ? end : nil
    }
}

/// **Whether edits are still arriving, for the frame on screen's bake** — SCHEDULER.md rule 4 ahead of
/// the work. A whole-frame bake minted in the gap between two edits is cancelled by the second (rule 4),
/// and at the iPad 9's budget its admission has already evicted a layer memo the next bake walks again.
///
/// A lone edit holds nothing: the bake follows at once, as before. Once two edits arrive less than
/// `burst` apart, the bake waits until none has come for `stretch` times that cadence (at most `burst`),
/// so a quick run of strokes or Undo taps is baked once, when it stops. A pure value over the caller's clock.
struct EditCadence: Equatable {
    /// Edits further apart than this are separate edits, not a run of them; also the longest wait.
    static let burst = 3.0
    /// How many of the run's own gaps must pass with no edit before it is over.
    static let stretch = 1.5

    private var last = -Double.infinity
    private var gap = Double.infinity

    /// An edit reached the document at `time`.
    mutating func edit(at time: Double) {
        gap = time - last
        last = time
    }

    /// How much longer the bake of the frame on screen waits at `time`, or nil when it need not.
    func holdOff(at time: Double) -> Double? {
        guard gap < Self.burst else { return nil }
        let end = last + min(gap * Self.stretch, Self.burst)
        return end > time ? end - time : nil
    }
}
