import XCTest

/// FILM_AND_SOUND.md §4.2: the single-producer, single-consumer ring between decode-ahead and the device.
final class SoundRingLogicTests: XCTestCase {

    private func write(_ ring: SoundRing, _ samples: [Float]) -> Int {
        samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: $0.count) }
    }

    private func read(_ ring: SoundRing, _ count: Int) -> [Float] {
        var out = [Float](repeating: .nan, count: count)
        let n = out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: count) }
        return Array(out[0..<n])
    }

    func testCapacityRoundsUpToAPowerOfTwo() {
        XCTAssertEqual(SoundRing(minimumCapacity: 5).capacity, 8)
        XCTAssertEqual(SoundRing(minimumCapacity: 8).capacity, 8)
        XCTAssertEqual(SoundRing(minimumCapacity: 0).capacity, 1)
    }

    func testAWriteStopsAtCapacityAndAReadReturnsWhatThereIs() {
        let ring = SoundRing(minimumCapacity: 4)
        XCTAssertEqual(write(ring, [1, 2, 3, 4, 5, 6]), 4)
        XCTAssertEqual(ring.availableToWrite, 0)
        XCTAssertEqual(read(ring, 6), [1, 2, 3, 4])
        XCTAssertEqual(read(ring, 6), [])
        XCTAssertEqual(ring.availableToWrite, 4)
    }

    func testWrappingPastTheEndKeepsTheOrder() {
        let ring = SoundRing(minimumCapacity: 4)
        _ = write(ring, [1, 2, 3])
        XCTAssertEqual(read(ring, 2), [1, 2])
        XCTAssertEqual(write(ring, [4, 5, 6]), 3, "two of these wrap to the front of the storage")
        XCTAssertEqual(read(ring, 4), [3, 4, 5, 6])
    }

    func testDiscardDropsTheOldest() {
        let ring = SoundRing(minimumCapacity: 8)
        _ = write(ring, [1, 2, 3, 4, 5])
        XCTAssertEqual(ring.discard(3), 3)
        XCTAssertEqual(ring.discard(0), 0)
        XCTAssertEqual(read(ring, 8), [4, 5])
        XCTAssertEqual(ring.discard(2), 0, "nothing left to drop")
    }

    /// **Every order of five writes and five reads** (252 of them) on a ring of eight, each compared with a
    /// bounded queue: what each call returns, and every sample, in order, exactly once.
    func testEveryInterleavingOfProducerAndConsumerMatchesABoundedQueue() {
        let writes = [5, 3, 7, 2, 6]
        let reads = [4, 6, 1, 8, 3]
        var orders: [[Bool]] = []
        func build(_ order: [Bool], _ w: Int, _ r: Int) {
            if w == writes.count && r == reads.count { orders.append(order); return }
            if w < writes.count { build(order + [true], w + 1, r) }
            if r < reads.count { build(order + [false], w, r + 1) }
        }
        build([], 0, 0)
        XCTAssertEqual(orders.count, 252)
        for order in orders {
            let ring = SoundRing(minimumCapacity: 8)
            var queue: [Float] = []
            var next: Float = 0
            var w = 0, r = 0
            for isWrite in order {
                if isWrite {
                    let chunk = (0..<writes[w]).map { next + Float($0) }
                    let fits = min(chunk.count, 8 - queue.count)
                    XCTAssertEqual(write(ring, chunk), fits, "\(order)")
                    queue += chunk[0..<fits]
                    next += Float(fits)
                    w += 1
                } else {
                    let expected = Array(queue.prefix(reads[r]))
                    XCTAssertEqual(read(ring, reads[r]), expected, "\(order)")
                    queue.removeFirst(expected.count)
                    r += 1
                }
                XCTAssertEqual(ring.availableToRead, queue.count)
                XCTAssertEqual(ring.availableToWrite, 8 - queue.count)
            }
        }
    }

    /// Two real threads, a small ring and a million samples: the consumer sees 0, 1, 2, … with none lost,
    /// repeated or torn.
    func testTwoThreadsStreamAMillionSamplesInOrder() {
        let ring = SoundRing(minimumCapacity: 256)
        let total = 1_000_000
        let producerDone = expectation(description: "producer")
        let producer = Thread {
            var next = 0
            var chunk = [Float](repeating: 0, count: 37)
            while next < total {
                let n = min(chunk.count, total - next)
                for i in 0..<n { chunk[i] = Float(next + i) }
                let written = chunk.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: n) }
                next += written
            }
            producerDone.fulfill()
        }
        producer.start()
        var expected = 0
        var mismatches = 0
        var buffer = [Float](repeating: 0, count: 53)
        let deadline = Date().addingTimeInterval(60)
        while expected < total && Date() < deadline {
            let n = buffer.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: 53) }
            for i in 0..<n where buffer[i] != Float(expected + i) { mismatches += 1 }
            expected += n
        }
        wait(for: [producerDone], timeout: 60)
        XCTAssertEqual(expected, total)
        XCTAssertEqual(mismatches, 0)
        XCTAssertEqual(ring.availableToRead, 0)
    }
}
