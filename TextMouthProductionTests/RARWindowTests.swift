import XCTest
@testable import TextMouth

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
