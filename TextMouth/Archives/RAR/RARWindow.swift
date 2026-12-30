// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): the window and the filter
// queue of decode_reader.go's `decodeReader`.

import Foundation

/// A change a decoder asks for over a stretch of its output, such as undoing
/// the x86 call-address transform (rardecode's `filter`). It rewrites
/// `bytes` in place, or replaces them; `position` is where the stretch
/// starts in the member's unpacked bytes.
package typealias RARFilter = (_ bytes: inout [UInt8], _ position: Int64) throws -> Void

/// How RAR, Zstandard, LZMA and LZMA2 grow their windows as they write.
///
/// A header may declare a window of a gigabyte for a stream of a few bytes,
/// so a window takes memory only as it is written: its bytes double while
/// they are few, so growing costs each byte written a constant, and past
/// `largestStep` the window takes its whole size at once. Each growth is one
/// zeroed array of the new size with the old bytes copied into its start, so
/// no array of the bytes added is made beside the two: while it grows, a
/// window holds at most its size and `largestStep`.
package enum ArchiveWindowGrowth {
    /// The first bytes a window takes when it is written to; after them it
    /// doubles.
    package static let firstStep = 0x10000
    /// The most bytes a window holds by doubling: 32 MB. Each doubling holds
    /// the old bytes beside the new for a moment, so a window near the
    /// device's cap that doubled to it would hold half as much again; past
    /// this step it takes its whole size at once instead. The streams that
    /// write past 32 MB are few by any budget, since each costs that much
    /// output.
    package static let largestStep = 1 << 25

    /// Grows `bytes` to hold at least `count` bytes, and at most `size`, by
    /// the rule above; the new bytes are zero, and nothing changes when it
    /// holds `count` already. The caller keeps `count` at or below `size`.
    package static func hold(_ count: Int, in bytes: inout [UInt8], size: Int) {
        guard count > bytes.count else { return }
        let doubled = max(count, bytes.count * 2, firstStep)
        var grown = [UInt8](repeating: 0, count: doubled > largestStep ? size : min(size, doubled))
        grown.replaceSubrange(0..<bytes.count, with: bytes)
        bytes = grown
    }
}

/// One filter waiting in a window's queue (rardecode's `filterBlock`).
package struct RARFilterBlock {
    /// The bytes still to pass before the filter's stretch starts: counted
    /// from the read index for the first filter in the queue, and from the
    /// start of the filter before it for every other.
    package var offset: Int
    /// The length of the stretch.
    package var length: Int
    /// Global data the change captures until it runs.
    let globalBytes: Int
    /// The change to make.
    package let apply: RARFilter
}

/// The sliding dictionary every RAR decoder writes into, with the filters
/// queued over its output.
///
/// A decoder appends literals and copies of earlier bytes until the window
/// is full (`isFull`), then returns; `RARUnpacker` passes the new bytes on,
/// wraps the window, and asks the decoder for more. A copy that runs past
/// the window's end is finished after the wrap.
///
/// The window holds memory only for what has been written to it: its bytes
/// grow as the write index does, doubling while they are few and then all
/// at once, up to its size (`ArchiveWindowGrowth`). A header may declare a
/// dictionary of a gigabyte for a member of a few bytes, and an archive may
/// hold thousands of such members, so a window that took all its bytes at
/// once would cost a gigabyte, and the time to zero it, for each of them.
///
/// No call traps, whatever distances, lengths, or filters hostile data asks
/// for.
package struct RARWindow {
    /// The smallest window (rardecode's `minWindowSize`).
    package static let minimumSize = 0x40000
    /// The most filters that may wait (rardecode's `maxQueuedFilters`).
    package static let maxQueuedFilters = 8192

    /// The dictionary's bytes held so far, zero until written: as many as
    /// have been written, or more, and `size` of them once the window has
    /// filled. The bytes past them were never written, and read as zero.
    package private(set) var bytes: [UInt8] = []
    /// The window's size in bytes.
    package let size: Int
    /// The index of the first byte not yet passed on.
    package private(set) var readIndex = 0
    /// The index the next byte is written at; `size` when the window is full.
    package private(set) var writeIndex = 0
    /// What is left of a copy that reached the window's end.
    private var pendingCopyLength = 0
    /// The distance of that copy.
    private var pendingCopyDistance = 0
    /// The waiting filters, in the order their stretches start.
    private var filters: [RARFilterBlock?] = []
    /// A second window's worth at most, up to 4 MB for a RAR 3 program.
    private var queuedGlobalBytes = 0
    /// The index in `filters` of the first filter still waiting; the ones
    /// before it are done, and are dropped in batches.
    private var firstFilter = 0
    /// The sum of the waiting filters' offsets: how far past the read index
    /// the filter queued last starts.
    private var waitingOffsetTotal = 0

    /// A window of `size` bytes, or of `minimumSize` if that is more, which
    /// holds none of them yet. The caller bounds `size`: see `RARUnpacker`.
    package init(size: Int) {
        self.size = max(size, Self.minimumSize)
    }

    /// Holds at least `count` bytes, `size` at most, grown by the rule every
    /// window keeps (`ArchiveWindowGrowth`). The new bytes are zero.
    private mutating func hold(_ count: Int) {
        ArchiveWindowGrowth.hold(count, in: &bytes, size: size)
    }

    // MARK: Writing (the decoders)

    /// Whether the window has no room left; a decoder returns from `fill`
    /// when it does (the inverse of rardecode's `notFull`).
    package var isFull: Bool { writeIndex >= size }

    /// The bytes written and not yet passed on.
    package var unreadCount: Int { writeIndex - readIndex }

    /// Appends one literal byte (rardecode's `writeByte`). A decoder calls
    /// it only while `isFull` is false; on a full window it does nothing.
    package mutating func append(_ byte: UInt8) {
        if writeIndex >= bytes.count {
            guard writeIndex < size else { return }
            hold(writeIndex + 1)
        }
        bytes[writeIndex] = byte
        writeIndex += 1
    }

    /// Appends `length` bytes copied from `distance` bytes back, a byte at a
    /// time, so a copy may overlap its own output (rardecode's `copyBytes`).
    /// The part that does not fit is kept and written after the window
    /// wraps. A length or distance past the window's size wraps around it,
    /// and bytes never written read as zero.
    package mutating func copy(length: Int, distance: Int) {
        var remaining = length > 0 ? length % size : 0
        // `distance % size` lies strictly between -size and size.
        var source = writeIndex - distance % size
        if source < 0 { source += size }
        if source >= size { source -= size }
        let end = min(writeIndex + remaining, size)
        remaining -= end - writeIndex
        hold(end)
        // Copied in runs that end where the source leaves the bytes held, or
        // the window. Each run has a byte at least: the source is below the
        // window's size, and the write index below `end`.
        while writeIndex < end {
            // A source past the bytes held was never written, so it is zero.
            // Nor were the bytes from the write index on, which are zero
            // already; only a window that has not filled yet has bytes it
            // does not hold.
            let isHeld = source < bytes.count
            let run = min(end - writeIndex, (isHeld ? bytes.count : size) - source)
            if isHeld { repeatHeldBytes(from: source, count: run) }
            writeIndex += run
            source += run
            if source == size { source = 0 }
        }
        pendingCopyLength = remaining
        pendingCopyDistance = distance
    }

    /// Copies `count` held bytes from `source` to the write index, one by
    /// one from the first, so that a run may repeat what it has just
    /// written. Most bytes of a RAR file are written here: the bounds are
    /// checked, and the array is made unique, once for the run.
    private mutating func repeatHeldBytes(from source: Int, count: Int) {
        let target = writeIndex
        bytes.withUnsafeMutableBufferPointer { held in
            // A release build checks nothing inside a buffer.
            precondition(source >= 0 && target >= 0 && count <= held.count - max(source, target))
            for index in 0..<count { held[target + index] = held[source + index] }
        }
    }

    /// Queues a filter over the `length` bytes that start `offset` bytes
    /// past the write index (rardecode's `queueFilter`).
    ///
    /// - Throws: `tooLarge(.filters)` when too many wait or their global data exceeds a window;
    ///   `damaged(.filter)` when the stretch starts before the filter queued
    ///   last.
    package mutating func queueFilter(offset: Int, length: Int, globalBytes: Int = 0, apply: @escaping RARFilter) throws {
        guard filters.count - firstFilter < Self.maxQueuedFilters,
              globalBytes >= 0, globalBytes <= size - queuedGlobalBytes else {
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
        queuedGlobalBytes += globalBytes
        filters.append(RARFilterBlock(offset: relative, length: Self.wrapped(length, size), globalBytes: globalBytes, apply: apply))
    }

    /// `value` modulo `size`, never negative.
    private static func wrapped(_ value: Int, _ size: Int) -> Int {
        let remainder = value % size
        return remainder < 0 ? remainder + size : remainder
    }

    // MARK: Reading (the unpacker)

    /// The first waiting filter, if any.
    package var nextFilter: RARFilterBlock? {
        firstFilter < filters.count ? filters[firstFilter] : nil
    }

    /// Moves the first waiting filter `count` bytes nearer (or, negative,
    /// further), as bytes before it are passed on.
    package mutating func advanceNextFilter(by count: Int) {
        guard firstFilter < filters.count else { return }
        filters[firstFilter]?.offset -= count
        waitingOffsetTotal -= count
    }

    /// Drops the first waiting filter from the queue.
    package mutating func removeNextFilter() {
        guard let filter = nextFilter else { return }
        waitingOffsetTotal -= filter.offset
        queuedGlobalBytes -= filter.globalBytes
        // Release the closure's data now, even when the queue's slots
        // won't be reclaimed until the next batch.
        filters[firstFilter] = nil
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
    package mutating func take(upTo count: Int) -> ArraySlice<UInt8> {
        let taken = max(0, min(count, unreadCount))
        defer { readIndex += taken }
        return bytes[readIndex..<(readIndex + taken)]
    }

    /// Starts the window again from its first byte once it is full and all
    /// of it is passed on, finishing the copy that reached its end
    /// (the wrap in rardecode's `fill`).
    package mutating func wrapIfFull() {
        guard writeIndex >= size, readIndex >= writeIndex else { return }
        readIndex = 0
        writeIndex = 0
        if pendingCopyLength > 0 {
            copy(length: pendingCopyLength, distance: pendingCopyDistance)
        }
    }

    /// Readies the window for the next member (the window's part of
    /// rardecode's `init`). With `reset`, as for a member that is not solid,
    /// the dictionary's bytes held so far are zeroed and the filters
    /// dropped; without, the dictionary and the queue carry on from the
    /// member before.
    package mutating func startMember(reset: Bool) {
        pendingCopyLength = 0
        if reset {
            filters.removeAll(keepingCapacity: true)
            firstFilter = 0
            waitingOffsetTotal = 0
            queuedGlobalBytes = 0
            bytes.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            writeIndex = 0
        }
        readIndex = writeIndex
    }
}
