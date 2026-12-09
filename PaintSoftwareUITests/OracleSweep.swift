/// TEST_OVERHAUL F6, step 4: a CPU-reference oracle runs its exhaustive sweep in Release and a sample in Debug.
/// At `-Onone` the references run 10–80× slower (MEASURED Dec 9: five oracles took 794 s of the Debug fast tier, about
/// 75 s in Release). The Debug sample still goes red on a broken subject, and the Release fast tier keeps every case.
enum OracleSweep {
    #if DEBUG
    static let isExhaustive = false
    #else
    static let isExhaustive = true
    #endif

    /// True for every case in Release; in Debug, only for the sample `debug` names.
    static func includes(debug: @autoclosure () -> Bool) -> Bool { isExhaustive || debug() }

    /// `release` trials in Release, `debug` in Debug: for a seeded random sweep, whose first draws are the same.
    static func count(release: Int, debug: Int) -> Int { isExhaustive ? release : debug }
}
