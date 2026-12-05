import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The sliding window of the RAR decoders (FMT58): literals, copies that
/// overlap their own output, the wrap at the window's end, the filter queue,
/// and distances and lengths no valid stream gives.
final class RARWindowTests: XCTestCase {

    // MARK: - Helpers

    /// A window of the smallest size with `bytes` written.
    private func window(holding bytes: [UInt8]) -> RARWindow {
        var window = RARWindow(size: 0)
        for byte in bytes { window.append(byte) }
        return window
    }

    /// Takes every unread byte of `window`.
    private func drain(_ window: inout RARWindow) -> [UInt8] {
        Array(window.take(upTo: window.unreadCount))
    }

    /// A filter that changes nothing.
    private let noChange: RARFilter = { _, _ in }

    // MARK: - Size

    func testAWindowIsNeverSmallerThanTheMinimum() {
        XCTAssertEqual(RARWindow(size: 0).size, RARWindow.minimumSize)
        XCTAssertEqual(RARWindow(size: -5).size, RARWindow.minimumSize)
        XCTAssertEqual(RARWindow(size: RARWindow.minimumSize + 1).size, RARWindow.minimumSize + 1)
    }

    // MARK: - Memory

    func testAWindowHoldsMemoryOnlyForWhatIsWritten() {
        // A header may declare a dictionary of a gigabyte for a member of a
        // few bytes: a window that took its size at once cost that much,
        // and the time to zero it, for every such member.
        let size = 64 << 20
        var window = RARWindow(size: size)
        XCTAssertEqual(window.size, size)
        XCTAssertEqual(window.bytes.count, 0)
        window.append(7)
        // A copy from bytes never written, far past those held, reads zeros.
        window.copy(length: 5, distance: size - 1_000)
        window.copy(length: 2, distance: 6)
        XCTAssertEqual(drain(&window), [7, 0, 0, 0, 0, 0, 7, 0])
        XCTAssertLessThanOrEqual(window.bytes.count, 1 << 16)
        // The bytes held double as they are written, never past the size.
        for _ in 0..<200_000 { window.append(1) }
        XCTAssertGreaterThanOrEqual(window.bytes.count, 200_008)
        XCTAssertLessThanOrEqual(window.bytes.count, 2 * 200_008)
        // Past the largest step of doubling the window takes its whole
        // size, so no growth holds two large copies of it at once.
        XCTAssertEqual(ArchiveWindowGrowth.largestStep, 32 << 20)
        window.copy(length: ArchiveWindowGrowth.largestStep, distance: 1)
        XCTAssertEqual(window.unreadCount, 200_000 + ArchiveWindowGrowth.largestStep)
        XCTAssertEqual(window.bytes.count, size)
        XCTAssertEqual(Array(drain(&window).suffix(3)), [1, 1, 1])
    }

    func testAWindowThatGrowsReadsAsOneHeldWholeFromTheStart() {
        /// The window as it was before it grew: every byte held, and zero,
        /// from the start.
        struct WholeWindow {
            var bytes: [UInt8]
            var writeIndex = 0
            var pending: (length: Int, distance: Int) = (0, 0)

            mutating func append(_ byte: UInt8) {
                guard writeIndex < bytes.count else { return }
                bytes[writeIndex] = byte
                writeIndex += 1
            }

            mutating func copy(length: Int, distance: Int) {
                let size = bytes.count
                var remaining = length > 0 ? length % size : 0
                var source = ((writeIndex - distance % size) % size + size) % size
                while remaining > 0, writeIndex < size {
                    bytes[writeIndex] = bytes[source]
                    writeIndex += 1
                    source = (source + 1) % size
                    remaining -= 1
                }
                pending = (remaining, distance)
            }

            /// Starts again at the first byte, finishing the copy cut at the end.
            mutating func wrap() {
                writeIndex = 0
                if pending.length > 0 { copy(length: pending.length, distance: pending.distance) }
            }
        }

        // The same literals and copies through both, across four wraps:
        // near and far distances, some from bytes never written, and
        // lengths that reach past the window's end.
        var state: UInt64 = 0x5EED_CAFE
        /// The next number below `bound`, the same in every run.
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(truncatingIfNeeded: state >> 33) % bound
        }
        let size = RARWindow.minimumSize
        var window = RARWindow(size: size)
        var whole = WholeWindow(bytes: [UInt8](repeating: 0, count: size))
        var readIndex = 0
        var wraps = 0
        while wraps < 4 {
            switch next(4) {
            case 0:
                let byte = UInt8(truncatingIfNeeded: next(256))
                window.append(byte)
                whole.append(byte)
            case 1:
                let (length, distance) = (next(300) + 1, next(64) + 1)
                window.copy(length: length, distance: distance)
                whole.copy(length: length, distance: distance)
            default:
                let (length, distance) = (next(9_000), next(size + 5_000))
                window.copy(length: length, distance: distance)
                whole.copy(length: length, distance: distance)
            }
            XCTAssertEqual(window.writeIndex, whole.writeIndex)
            guard window.writeIndex == whole.writeIndex else { return }
            let taken = drain(&window)
            XCTAssertTrue(taken[...] == whole.bytes[readIndex..<whole.writeIndex], "the bytes written before \(whole.writeIndex), wrap \(wraps)")
            readIndex = whole.writeIndex
            if window.isFull {
                window.wrapIfFull()
                whole.wrap()
                readIndex = 0
                wraps += 1
            }
        }
    }

    // MARK: - Literals and copies

    func testLiteralsAreReadInTheOrderWritten() {
        var window = window(holding: [1, 2, 3])
        XCTAssertEqual(window.unreadCount, 3)
        XCTAssertEqual(Array(window.take(upTo: 2)), [1, 2])
        window.append(4)
        XCTAssertEqual(drain(&window), [3, 4])
        XCTAssertEqual(window.unreadCount, 0)
        // Taking more than is there, or a negative count, takes what is there.
        XCTAssertEqual(Array(window.take(upTo: 5)), [])
        XCTAssertEqual(Array(window.take(upTo: -1)), [])
    }

    func testACopyRepeatsEarlierBytes() {
        var window = window(holding: Array("abcdef".utf8))
        window.copy(length: 3, distance: 6)
        window.copy(length: 2, distance: 1)
        XCTAssertEqual(String(decoding: drain(&window), as: UTF8.self), "abcdefabccc")
    }

    func testACopyMayOverlapItsOwnOutput() {
        // Distance 1 repeats one byte; distance 2 repeats a pair.
        var window = window(holding: Array("a".utf8))
        window.copy(length: 5, distance: 1)
        window.append(UInt8(ascii: "b"))
        window.copy(length: 7, distance: 2)
        XCTAssertEqual(String(decoding: drain(&window), as: UTF8.self), "aaaaaababababa")
    }

    func testACopyFromBeforeTheFirstByteReadsZeros() {
        var window = window(holding: [9])
        // Three back from the second byte: two bytes never written, then the 9.
        window.copy(length: 4, distance: 3)
        XCTAssertEqual(drain(&window), [9, 0, 0, 9, 0])
    }

    // MARK: - The wrap

    func testACopyThatReachesTheEndIsFinishedAfterTheWrap() {
        var window = RARWindow(size: 0)
        let size = window.size
        let head = RARScript.noise(size - 3, seed: 3)
        for byte in head { window.append(byte) }
        XCTAssertFalse(window.isFull)
        // Ten bytes from 100 back: three fit, seven wait.
        window.copy(length: 10, distance: 100)
        XCTAssertTrue(window.isFull)
        let expected = Array(head[(head.count - 100)..<(head.count - 90)])
        XCTAssertEqual(Array(drain(&window).suffix(3)), Array(expected.prefix(3)))

        // On a full window a literal is dropped and the wrap starts it over.
        window.append(0xEE)
        window.wrapIfFull()
        XCTAssertFalse(window.isFull)
        XCTAssertEqual(drain(&window), Array(expected.suffix(7)))

        // After the wrap, a copy still reaches the bytes before it.
        window.copy(length: 4, distance: 7 + 3 + 2)
        XCTAssertEqual(drain(&window), Array(head.suffix(2)) + Array(expected.prefix(2)))
    }

    func testTheWindowDoesNotWrapUntilItIsFullAndRead() {
        var window = window(holding: [1, 2, 3])
        window.wrapIfFull()
        XCTAssertEqual(drain(&window), [1, 2, 3])
        // Full but unread: the wrap waits for the reader.
        var full = RARWindow(size: 0)
        full.copy(length: full.size - 1, distance: 1)
        full.append(7)
        XCTAssertTrue(full.isFull)
        full.wrapIfFull()
        XCTAssertEqual(full.unreadCount, full.size)
    }

    // MARK: - Members

    func testAResetZeroesTheDictionaryAndASolidStartKeepsIt() {
        var window = window(holding: [5, 6, 7])
        _ = drain(&window)
        // A solid member reads the member before through its copies.
        window.startMember(reset: false)
        XCTAssertEqual(window.unreadCount, 0)
        window.copy(length: 3, distance: 3)
        XCTAssertEqual(drain(&window), [5, 6, 7])

        // A member that is not solid starts from zeros.
        window.startMember(reset: true)
        window.copy(length: 3, distance: 3)
        XCTAssertEqual(drain(&window), [0, 0, 0])
    }

    func testStartingAMemberDropsUnreadBytesAndAnUnfinishedCopy() {
        var window = RARWindow(size: 0)
        window.copy(length: window.size - 2, distance: 1)
        window.append(1)
        window.append(2)
        _ = drain(&window)
        window.copy(length: 5, distance: 2)
        window.startMember(reset: true)
        window.wrapIfFull()
        XCTAssertEqual(window.unreadCount, 0)
    }

    // MARK: - The filter queue

    func testFilterOffsetsCountFromTheFilterBefore() throws {
        var window = window(holding: [1, 2, 3, 4])
        // Ten past the write index is fourteen past the read index.
        try window.queueFilter(offset: 10, length: 5, apply: noChange)
        try window.queueFilter(offset: 30, length: 6, apply: noChange)
        XCTAssertEqual(window.nextFilter?.offset, 14)
        XCTAssertEqual(window.nextFilter?.length, 5)
        window.advanceNextFilter(by: 4)
        XCTAssertEqual(window.nextFilter?.offset, 10)
        window.removeNextFilter()
        // The second started 20 after the first.
        XCTAssertEqual(window.nextFilter?.offset, 20)
        XCTAssertEqual(window.nextFilter?.length, 6)
        window.removeNextFilter()
        XCTAssertNil(window.nextFilter)
        // With none waiting, both calls do nothing.
        window.removeNextFilter()
        window.advanceNextFilter(by: 3)
        XCTAssertNil(window.nextFilter)
    }

    func testAFilterThatStartsBeforeTheOneBeforeItIsDamage() throws {
        var window = RARWindow(size: 0)
        try window.queueFilter(offset: 100, length: 10, apply: noChange)
        XCTAssertThrowsError(try window.queueFilter(offset: 99, length: 10, apply: noChange)) {
            XCTAssertEqual($0 as? RARError, .damaged(.filter))
        }
        // The same start is allowed: two filters over one stretch.
        XCTAssertNoThrow(try window.queueFilter(offset: 100, length: 10, apply: noChange))
    }

    func testOnlySoManyFiltersMayWait() throws {
        var window = RARWindow(size: 0)
        for _ in 0..<RARWindow.maxQueuedFilters {
            try window.queueFilter(offset: 0, length: 1, apply: noChange)
        }
        XCTAssertThrowsError(try window.queueFilter(offset: 0, length: 1, apply: noChange)) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.filters))
        }
        // Each one finished makes room for another.
        for _ in 0..<2_000 {
            window.removeNextFilter()
            try window.queueFilter(offset: 0, length: 1, apply: noChange)
        }
        XCTAssertEqual(window.nextFilter?.length, 1)
    }

    func testAResetDropsTheWaitingFilters() throws {
        var window = RARWindow(size: 0)
        try window.queueFilter(offset: 0, length: 1, apply: noChange)
        window.startMember(reset: false)
        XCTAssertNotNil(window.nextFilter)
        window.startMember(reset: true)
        XCTAssertNil(window.nextFilter)
    }

    // MARK: - What no valid stream gives

    func testWildDistancesAndLengthsNeverTrap() throws {
        let wild = [0, -1, 1, Int.max, Int.min, Int.max - 1, Int.min + 1, RARWindow.minimumSize, RARWindow.minimumSize + 1, -RARWindow.minimumSize]
        var window = window(holding: [1, 2, 3])
        for length in wild {
            for distance in wild {
                window.copy(length: length, distance: distance)
                XCTAssertLessThanOrEqual(window.unreadCount, window.size)
                _ = drain(&window)
                window.wrapIfFull()
                // A filter anywhere is queued or refused.
                _ = try? window.queueFilter(offset: distance, length: length, apply: noChange)
                if let filter = window.nextFilter {
                    XCTAssertTrue((0..<window.size).contains(filter.length))
                }
            }
        }
    }

    func testALengthOrDistancePastTheWindowWrapsAroundIt() {
        var window = window(holding: Array("xyz".utf8))
        let size = window.size
        // One window and two bytes is two bytes; one window and three back is three back.
        window.copy(length: size + 2, distance: size + 3)
        XCTAssertEqual(String(decoding: drain(&window), as: UTF8.self), "xyzxy")
    }
}
