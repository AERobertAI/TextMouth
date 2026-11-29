// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): the window and the filter
// queue of decode_reader.go's `decodeReader`.

import Foundation

/// A change a decoder asks for over a stretch of its output, such as undoing
/// the x86 call-address transform (rardecode's `filter`). It rewrites
/// `bytes` in place, or replaces them; `position` is where the stretch
/// starts in the member's unpacked bytes.
typealias RARFilter = (_ bytes: inout [UInt8], _ position: Int64) throws -> Void

/// One filter waiting in a window's queue (rardecode's `filterBlock`).
struct RARFilterBlock {
    /// The bytes still to pass before the filter's stretch starts: counted
    /// from the read index for the first filter in the queue, and from the
    /// start of the filter before it for every other.
    var offset: Int
    /// The length of the stretch.
    var length: Int
    /// The change to make.
    let apply: RARFilter
}

/// The sliding dictionary every RAR decoder writes into, with the filters
/// queued over its output.
///
/// A decoder appends literals and copies of earlier bytes until the window
/// is full (`isFull`), then returns; `RARUnpacker` passes the new bytes on,
/// wraps the window, and asks the decoder for more. A copy that runs past
/// the window's end is finished after the wrap.
///
/// No call traps, whatever distances, lengths, or filters hostile data asks
/// for.
struct RARWindow {
    /// The smallest window (rardecode's `minWindowSize`).
    static let minimumSize = 0x40000
    /// The most filters that may wait (rardecode's `maxQueuedFilters`).
    static let maxQueuedFilters = 8192

    /// The dictionary, `size` bytes, zero until written.
    private(set) var bytes: [UInt8]
    /// The window's size in bytes.
    let size: Int
    /// The index of the first byte not yet passed on.
    private(set) var readIndex = 0
    /// The index the next byte is written at; `size` when the window is full.
    private(set) var writeIndex = 0
    /// What is left of a copy that reached the window's end.
    private var pendingCopyLength = 0
    /// The distance of that copy.
    private var pendingCopyDistance = 0
    /// The waiting filters, in the order their stretches start.
    private(set) var filters: [RARFilterBlock] = []
    /// The index in `filters` of the first filter still waiting; the ones
    /// before it are done, and are dropped in batches.
    private var firstFilter = 0
    /// The sum of the waiting filters' offsets: how far past the read index
    /// the filter queued last starts.
    private var waitingOffsetTotal = 0

    /// A zeroed window of `size` bytes, or of `minimumSize` if that is more.
    /// The caller bounds `size`: see `RARUnpacker`.
    init(size: Int) {
        self.size = max(size, Self.minimumSize)
        bytes = [UInt8](repeating: 0, count: self.size)
    }

    // MARK: Writing (the decoders)

    /// Whether the window has no room left; a decoder returns from `fill`
    /// when it does (the inverse of rardecode's `notFull`).
    var isFull: Bool { writeIndex >= size }

    /// The bytes written and not yet passed on.
    var unreadCount: Int { writeIndex - readIndex }

    /// Appends one literal byte (rardecode's `writeByte`). A decoder calls
    /// it only while `isFull` is false; on a full window it does nothing.
    mutating func append(_ byte: UInt8) {
        guard writeIndex < size else { return }
        bytes[writeIndex] = byte
        writeIndex += 1
    }

    /// Appends `length` bytes copied from `distance` bytes back, a byte at a
    /// time, so a copy may overlap its own output (rardecode's `copyBytes`).
    /// The part that does not fit is kept and written after the window
    /// wraps. A length or distance past the window's size wraps around it,
    /// and bytes never written read as zero.
    mutating func copy(length: Int, distance: Int) {
        var remaining = length > 0 ? length % size : 0
        // `distance % size` lies strictly between -size and size.
        var source = writeIndex - distance % size
        if source < 0 { source += size }
        if source >= size { source -= size }
        let end = min(writeIndex + remaining, size)
        remaining -= end - writeIndex
        while writeIndex < end {
            bytes[writeIndex] = bytes[source]
            writeIndex += 1
            source += 1
            if source == size { source = 0 }
        }
        pendingCopyLength = remaining
        pendingCopyDistance = distance
    }

    /// Queues a filter over the `length` bytes that start `offset` bytes
    /// past the write index (rardecode's `queueFilter`).
    ///
    /// - Throws: `tooLarge(.filters)` when too many wait;
    ///   `damaged(.filter)` when the stretch starts before the filter queued
    ///   last.
    mutating func queueFilter(offset: Int, length: Int, apply: @escaping RARFilter) throws {
        guard filters.count - firstFilter < Self.maxQueuedFilters else {
            throw RARError.tooLarge(.filters)
        }
        // Count the offset from the read index, then from the start of the
        // filter queued last. rardecode walks its queue for this; the running
        // total gives the same answer for a sound queue, whose offsets are
        // none of them negative, and an unsound one is refused at the next
        // read either way.
        let (fromRead, overflowed) = offset.addingReportingOverflow(unreadCount)
        let (fromLast, underflowed) = fromRead.subtractingReportingOverflow(waitingOffsetTotal)
        guard !overflowed, !underflowed, fromLast >= 0 else { throw RARError.damaged(.filter) }
        let relative = Self.wrapped(fromLast, size)
        waitingOffsetTotal += relative
        filters.append(RARFilterBlock(offset: relative, length: Self.wrapped(length, size), apply: apply))
    }

    /// `value` modulo `size`, never negative.
    private static func wrapped(_ value: Int, _ size: Int) -> Int {
        let remainder = value % size
        return remainder < 0 ? remainder + size : remainder
    }

    // MARK: Reading (the unpacker)

    /// The first waiting filter, if any.
    var nextFilter: RARFilterBlock? {
        firstFilter < filters.count ? filters[firstFilter] : nil
    }

    /// Moves the first waiting filter `count` bytes nearer (or, negative,
    /// further), as bytes before it are passed on.
    mutating func advanceNextFilter(by count: Int) {
        guard firstFilter < filters.count else { return }
        filters[firstFilter].offset -= count
        waitingOffsetTotal -= count
    }

    /// Drops the first waiting filter from the queue.
    mutating func removeNextFilter() {
        guard firstFilter < filters.count else { return }
        waitingOffsetTotal -= filters[firstFilter].offset
        firstFilter += 1
        if firstFilter == filters.count {
            filters.removeAll(keepingCapacity: true)
            firstFilter = 0
        } else if firstFilter >= 1024 {
            // Drop the finished filters in a batch, so the array stays small
            // without a shift for every filter.
            filters.removeFirst(firstFilter)
            firstFilter = 0
        }
    }

    /// Takes up to `count` unread bytes: the slice of the window that holds
    /// them, which is read before the window is next written.
    mutating func take(upTo count: Int) -> ArraySlice<UInt8> {
        let taken = max(0, min(count, unreadCount))
        defer { readIndex += taken }
        return bytes[readIndex..<(readIndex + taken)]
    }

    /// Starts the window again from its first byte once it is full and all
    /// of it is passed on, finishing the copy that reached its end
    /// (the wrap in rardecode's `fill`).
    mutating func wrapIfFull() {
        guard writeIndex >= size, readIndex >= writeIndex else { return }
        readIndex = 0
        writeIndex = 0
        if pendingCopyLength > 0 {
            copy(length: pendingCopyLength, distance: pendingCopyDistance)
        }
    }

    /// Readies the window for the next member (the window's part of
    /// rardecode's `init`). With `reset`, as for a member that is not solid,
    /// the dictionary is zeroed and the filters dropped; without, the
    /// dictionary and the queue carry on from the member before.
    mutating func startMember(reset: Bool) {
        pendingCopyLength = 0
        if reset {
            filters.removeAll(keepingCapacity: true)
            firstFilter = 0
            waitingOffsetTotal = 0
            bytes.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            writeIndex = 0
        }
        readIndex = writeIndex
    }
}
