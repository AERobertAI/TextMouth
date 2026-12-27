// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): the reading side of
// decode_reader.go's `decodeReader` (`fill`, `decode`, `processFilters`,
// `bufBytes`) and reader.go's `limitedReader`.

import Foundation

/// Unpacks compressed members: it drives one decoder over one window, runs
/// the queued filters over the output, and hands the member's bytes on in
/// order.
///
/// One unpacker serves one solid run, or the members of an archive that is
/// not solid: in a solid run the decoder's tables and the window's
/// dictionary carry from each member to the next, so its members are
/// unpacked in the archive's order, none skipped.
///
/// Memory is bounded by the window the caller sizes, which holds only what
/// has been written to it (`RARWindow`), plus a filter's stretch and a
/// filter's copy of it: 4 MB each at most in RAR 5 (`RAR5Decoder`), and no
/// more than the window, itself 4 MB at most, in RAR 3 and 4. The caller
/// keeps the window no larger than the bytes it can be used for, and under
/// its device's cap.
package final class RARUnpacker {
    /// The most filters that may run over one stretch, one after another.
    /// RAR 3 may chain a few (a delta under an x86 filter); each one is a
    /// pass over the whole stretch for a record of a few bytes, so the 8,192
    /// filters a queue may hold, all over one stretch of megabytes, would be
    /// hours of work that no byte of output, and so no cancellation, breaks.
    package static let maxFiltersPerStretch = 16

    /// The decoder for this run's members.
    private let decoder: any RARDecoder
    /// The version the decoder was made for.
    private let version: RARDecoderVersion
    /// Whether the members belong to a solid archive, so that each is
    /// decoded to its very end for the sake of the next.
    private let solidArchive: Bool
    /// The dictionary and its filters.
    private var window: RARWindow
    /// Whether the decoder has said the current member's packed data ended.
    private var inputEnded = false
    /// The bytes of the current member passed on so far.
    private var position: Int64 = 0

    /// An unpacker for `version` with a window of `windowSize` bytes.
    ///
    /// - Parameters:
    ///   - solidArchive: whether the archive is solid (rardecode's
    ///     `arcSolid`).
    ///   - budget: the machine commands the archive's filter programs may
    ///     run, shared by all its unpackers (`RARVMBudget`).
    /// - Throws: `unsupported(.compression)` for a version with no decoder.
    package convenience init(
        version: RARDecoderVersion, windowSize: Int, solidArchive: Bool, budget: RARVMBudget = RARVMBudget()
    ) throws {
        self.init(
            decoder: try RARDecoders.make(for: version, budget: budget), version: version, windowSize: windowSize,
            solidArchive: solidArchive)
    }

    /// An unpacker around a given decoder, for the factory above and for
    /// tests of one decoder.
    package init(decoder: any RARDecoder, version: RARDecoderVersion, windowSize: Int, solidArchive: Bool) {
        self.decoder = decoder
        self.version = version
        self.solidArchive = solidArchive
        window = RARWindow(size: windowSize)
    }

    /// Unpacks one member whose packed bytes are given whole, as
    /// `unpack(input:…)` does.
    package func unpack(
        packed: [UInt8],
        version memberVersion: RARDecoderVersion,
        solid: Bool,
        unpackedSize: Int64?,
        limit: Int64,
        sink: (ArraySlice<UInt8>) throws -> Void
    ) throws {
        try unpack(
            input: RARPackedInput(bytes: packed), version: memberVersion, solid: solid,
            unpackedSize: unpackedSize, limit: limit, sink: sink)
    }

    /// Unpacks one member, passing its bytes to `sink` in order, a piece at
    /// a time. A piece is valid only during the call.
    ///
    /// - Parameters:
    ///   - input: the member's packed bytes, already decrypted, a piece at a
    ///     time.
    ///   - version: the member's own version.
    ///   - solid: whether the member continues from the one before (the
    ///     member's own flag; the first member of a solid archive has it
    ///     clear).
    ///   - unpackedSize: the size the header declares, or nil for none.
    ///   - limit: the most bytes to take when the header declares no size.
    ///   - sink: receives the unpacked bytes.
    /// - Throws: `truncated` when the member ends short of its size;
    ///   `tooLarge(.member)` past `limit`; `unsupported(.mixedDecoders)`
    ///   for a version this run's decoder does not read; and the decoder's
    ///   own errors.
    package func unpack(
        input: RARPackedInput,
        version memberVersion: RARDecoderVersion,
        solid: Bool,
        unpackedSize: Int64?,
        limit: Int64,
        sink: (ArraySlice<UInt8>) throws -> Void
    ) throws {
        guard memberVersion.sharesDecoder(with: version) else {
            throw RARError.unsupported(.mixedDecoders)
        }
        window.startMember(reset: !solid)
        inputEnded = false
        position = 0
        // An empty member has nothing to decode and changes no history.
        if input.remaining == 0, unpackedSize == 0 { return }
        try decoder.begin(input: input, reset: !solid, unpackedSize: unpackedSize ?? -1, version: memberVersion)

        let wanted = unpackedSize ?? limit
        while position < wanted {
            guard let piece = try nextPiece() else { break }
            // A decoder that overshoots its declared size is cut there.
            try sink(piece.prefix(Int(min(Int64(piece.count), wanted - position))))
            position += Int64(piece.count)
        }
        if let unpackedSize {
            guard position >= unpackedSize else { throw RARError.truncated }
        } else if position > limit {
            throw RARError.tooLarge(.member)
        } else if position == limit {
            // A filter may consume a stretch without producing a byte.
            // Only actual output takes this member past the limit.
            while let piece = try nextPiece() {
                guard piece.isEmpty else { throw RARError.tooLarge(.member) }
            }
        }
        if solidArchive { try drain() }
    }

    /// Decodes the rest of a member whose bytes are all passed on, so the
    /// decoder's history is whole for the next member of a solid archive
    /// (rardecode's `nextFile` reads a solid member to its end). A valid
    /// member has next to nothing left; more than one window of it is
    /// damage.
    private func drain() throws {
        var extra = 0
        while let piece = try nextPiece() {
            extra += piece.count
            guard extra <= window.size else { throw RARError.damaged(.memberTooLong) }
        }
    }

    /// The next piece of the member's bytes, filters applied, or nil at the
    /// member's end (rardecode's `decode`).
    private func nextPiece() throws -> ArraySlice<UInt8>? {
        if window.unreadCount == 0 {
            try fillWindow()
            if window.unreadCount == 0 { return nil }
        }
        guard let filter = window.nextFilter else {
            return window.take(upTo: window.unreadCount)
        }
        guard filter.offset >= 0 else { throw RARError.damaged(.filter) }
        if filter.offset > 0 {
            // The bytes before the filter's stretch pass unchanged.
            let piece = window.take(upTo: filter.offset)
            window.advanceNextFilter(by: piece.count)
            return piece
        }
        return try filtered(first: filter)[...]
    }

    /// Asks the decoder for more, after wrapping a full window (rardecode's
    /// `fill`). A decoder that returns without writing would loop for ever,
    /// so that is damage. The wrap comes first even once the decoder has
    /// said the member ended: a copy cut at the window's end is still the
    /// member's, and the wrap writes the rest of it.
    private func fillWindow() throws {
        window.wrapIfFull()
        guard !inputEnded else { return }
        let before = window.unreadCount
        do {
            try decoder.fill(&window)
        } catch RARError.endOfInput {
            inputEnded = true
            return
        }
        guard window.unreadCount > before else { throw RARError.damaged(.compressedData) }
    }

    /// The stretch of the first waiting filter, with that filter and every
    /// filter queued over the very same stretch applied (rardecode's
    /// `processFilters`).
    /// - Throws: `tooLarge(.filters)` past `maxFiltersPerStretch` filters
    ///   over the one stretch; `damaged(.filter)` for a filter at the same
    ///   start of another length.
    private func filtered(first: RARFilterBlock) throws -> [UInt8] {
        var filter = first
        let length = filter.length
        var stretch = try collect(length)
        var applied = 0
        while true {
            guard applied < Self.maxFiltersPerStretch else { throw RARError.tooLarge(.filters) }
            applied += 1
            window.removeNextFilter()
            try filter.apply(&stretch, position)
            guard let next = window.nextFilter else { return stretch }
            if next.offset != 0 {
                // The next filter starts later: its offset counted from this
                // one's start, and now counts from the read index.
                window.advanceNextFilter(by: length)
                return stretch
            }
            guard next.length == stretch.count else { throw RARError.damaged(.filter) }
            filter = next
        }
    }

    /// The next `count` bytes of the window as one array, decoding more as
    /// needed (rardecode's `bufBytes`). `count` is below the window's size.
    private func collect(_ count: Int) throws -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(count)
        while result.count < count {
            if window.unreadCount == 0 {
                try fillWindow()
                // The member ended inside a filter's stretch.
                guard window.unreadCount > 0 else { throw RARError.truncated }
            }
            result.append(contentsOf: window.take(upTo: count - result.count))
        }
        return result
    }
}
