import XCTest

/// FILM_AND_SOUND.md §3.2: waveform peaks, built once from decoded samples, for every zoom.
final class SoundPeaksLogicTests: XCTestCase {

    private func peaks(_ samples: [Float], framesPerPeak: Int, channels: Int, blocks: [Int]) -> [SoundPeak] {
        var builder = SoundPeakBuilder(framesPerPeak: framesPerPeak, channels: channels)
        var at = 0
        var sizes = blocks.makeIterator()
        while at < samples.count {
            let size = min((sizes.next() ?? samples.count) * channels, samples.count - at)
            samples[at..<(at + size)].withUnsafeBufferPointer { builder.append($0) }
            at += size
        }
        return builder.finish()
    }

    func testEachColumnHoldsTheLowestAndHighestOfItsFramesAcrossChannels() {
        // Stereo, three frames a column: (L, R) pairs.
        let samples: [Float] = [0.1, -0.2, 0.3, 0.0, -0.5, 0.4,   0.2, 0.2, 0.9, -0.1, 0.0, -0.7]
        XCTAssertEqual(peaks(samples, framesPerPeak: 3, channels: 2, blocks: []),
                       [SoundPeak(low: -0.5, high: 0.4), SoundPeak(low: -0.7, high: 0.9)])
    }

    func testBlockBoundariesDoNotMoveColumns() {
        let samples = (0..<301).map { Float(($0 * 37) % 101) / 50 - 1 }
        let whole = peaks(samples, framesPerPeak: 10, channels: 1, blocks: [])
        XCTAssertEqual(peaks(samples, framesPerPeak: 10, channels: 1, blocks: [1, 3, 7, 9, 11, 64]), whole)
        XCTAssertEqual(whole.count, 31)
    }

    func testFinishClosesTheShortLastColumn() {
        XCTAssertEqual(peaks([0.5, -0.5, 0.25, 0.75, -1], framesPerPeak: 2, channels: 1, blocks: []),
                       [SoundPeak(low: -0.5, high: 0.5), SoundPeak(low: 0.25, high: 0.75), SoundPeak(low: -1, high: -1)])
    }

    func testHalvingMergesPairsAndKeepsAnOddLastColumn() {
        let level = [SoundPeak(low: -0.1, high: 0.2), SoundPeak(low: -0.3, high: 0.1), SoundPeak(low: 0, high: 0.5)]
        XCTAssertEqual(SoundPeakBuilder.halved(level),
                       [SoundPeak(low: -0.3, high: 0.2), SoundPeak(low: 0, high: 0.5)])
    }
}
