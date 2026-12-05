// tar archives and compressed files (FMT61): the one seam every compression
// around a tar archive, or around a single file, is read through. gzip
// (RFC 1952) is zlib's, which checks each member's CRC32 and size; bzip2 is
// the system's libbz2 (`Vendor/CBZip2`), which checks each block; xz is
// TextMouth's own reader of its container (`XZStream`) around the LZMA2
// decoder and filters of the 7z reader (FMT60); and Zstandard (RFC 8878) is
// TextMouth's own decoder (`ZstdDecoder`, FMT62), which checks each frame's
// sizes and checksum.

import CBZip2
import Foundation
import TextMouthBase
import zlib

// MARK: - The Seam

/// One compressed stream, decoded (FMT61): bytes in from its file, bounded
/// pieces out. Each decoder checks every check its format keeps as it
/// reaches it, so a stream that ends without an error has passed them all.
package protocol CompressedStream: AnyObject {
    /// The next decoded bytes, at most `CompressedStreams.chunkSize` of
    /// them: none only at the stream's end, once its checks have passed.
    /// - Throws: `TarError`; `ImportCancelled` when the import running here
    ///   is cancelled, which each decoder asks as it takes its input.
    func read() throws -> [UInt8]

    /// Whether bytes that begin no member, nor are padding, followed the
    /// last member, once the stream has ended: the garbage some gzip and
    /// bzip2 files carry after their stream. Whoever reads the stream judges
    /// them: a tar archive that ended by its own marker is whole, and
    /// anything else may be cut short (`TarArchive`).
    var hasUnreadTail: Bool { get }
}

extension CompressedStream {
    package var hasUnreadTail: Bool { false }
}

/// The compressions a stream may be in, told by its first bytes.
package enum StreamCompression: Equatable, CaseIterable {
    case gzip
    case bzip2
    case xz
    case zstandard

    /// The bytes a stream of each compression starts with: gzip's ID1 and
    /// ID2 (RFC 1952, 2.3.1), bzip2's "BZh", xz's header magic (xz file
    /// format, 2.1.1.1), and a Zstandard frame's magic number (RFC 8878,
    /// 3.1.1), little-endian.
    package var magic: [UInt8] {
        switch self {
        case .gzip: return [0x1F, 0x8B]
        case .bzip2: return Array("BZh".utf8) // l10n: no (a file's signature)
        case .xz: return [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]
        case .zstandard: return [0x28, 0xB5, 0x2F, 0xFD]
        }
    }

    /// The most bytes `init(start:)` looks at.
    package static let signatureLength = 6

    /// The compression whose stream starts with `start`, a file's first
    /// bytes (`signatureLength` of them when it has that many), or nil. A
    /// Zstandard file may also start with a skippable frame (RFC 8878,
    /// 3.1.2), or be an early Zstandard's, whose frame the decoder refuses in
    /// words of its own: the decoder tells its magic numbers
    /// (`ZstdDecoder.startsStream`).
    package init?(start: [UInt8]) {
        if let found = Self.allCases.first(where: { start.starts(with: $0.magic) }) {
            self = found
        } else if start.count >= 4, ZstdDecoder.startsStream(UInt32(truncatingIfNeeded: start.littleEndian(at: 0, count: 4))) {
            self = .zstandard
        } else {
            return nil
        }
    }

    /// A decoder of the stream that fills `volume` from its first byte,
    /// whose dictionary or window is held to `limits.memory`, the device's
    /// cap: 1 GB on the Mac and 256 MB on the iPhone.
    package func decoder(of volume: any ArchiveVolume, limits: ArchiveReaderLimits) -> any CompressedStream {
        switch self {
        case .gzip:
            return ConcatenatedStream<GzipInflater>(volume: volume, magic: magic, damage: .gzip)
        case .bzip2:
            return ConcatenatedStream<SevenZipBZip2Decoder>(volume: volume, magic: magic, damage: .bzip2)
        case .xz:
            return XZStream(volume: volume, limits: limits)
        case .zstandard:
            return ZstandardStream(volume: volume, limits: limits)
        }
    }
}

/// What the decoders share.
package enum CompressedStreams {
    /// The most bytes a decoder gives at once, and reads from its file.
    package static let chunkSize = 1 << 16
}

// MARK: - Reading a File in Order

/// A volume's bytes, read in order a piece at a time: what has been read but
/// not yet taken waits in `window`. The decoders read their framing (an xz
/// block's header, a gzip member's first bytes) and feed the C libraries
/// from it.
package struct StreamInput {
    /// The file.
    package let volume: any ArchiveVolume
    /// The bytes read, of which those from `start` on are not yet taken.
    private var buffer: [UInt8] = []
    private var start = 0
    /// The offset in the file of the first byte not yet taken.
    package private(set) var offset: Int64

    /// The bytes of `volume` from `offset` on.
    package init(volume: any ArchiveVolume, offset: Int64 = 0) {
        self.volume = volume
        self.offset = offset
    }

    /// The bytes read and not yet taken.
    package var window: ArraySlice<UInt8> { buffer[start...] }

    /// What `body` makes of the window's bytes, given in place, as a C
    /// library's decoder takes them (zlib's `next_in` is not const).
    package mutating func withWindow<Made>(_ body: (UnsafeMutableRawBufferPointer) -> Made) -> Made {
        let first = start
        return buffer.withUnsafeMutableBytes { body(UnsafeMutableRawBufferPointer(rebasing: $0[first...])) }
    }

    /// Whether every byte of the file has been taken.
    package var isAtEnd: Bool { start == buffer.count && offset >= volume.byteCount }

    /// Reads until the window holds at least `count` bytes, or all the file
    /// has left; never more than one more chunk past `count`.
    /// - Throws: `TarError.damaged(.truncatedStream)` when the file cannot
    ///   be read.
    package mutating func fill(_ count: Int) throws {
        while buffer.count - start < count {
            let end = offset + Int64(buffer.count - start)
            guard end < volume.byteCount else { return }
            let piece: [UInt8]
            do {
                piece = try volume.bytes(at: end, count: max(CompressedStreams.chunkSize, count))
            } catch {
                throw TarError.damaged(.truncatedStream)
            }
            guard !piece.isEmpty else { return }
            // What was taken is dropped before the window grows: the buffer
            // never holds more than the window and one piece.
            if start > 0 {
                buffer.removeFirst(start)
                start = 0
            }
            buffer += piece
        }
    }

    /// Takes the first `count` bytes of the window, which holds them.
    package mutating func take(_ count: Int) {
        let taken = min(max(count, 0), buffer.count - start)
        start += taken
        offset += Int64(taken)
    }

    /// The next `count` bytes, taken.
    /// - Throws: `damage` when the file ends first.
    package mutating func read(_ count: Int, orElse damage: TarError.Damage = .truncatedStream) throws -> [UInt8] {
        try fill(count)
        guard buffer.count - start >= count else { throw TarError.damaged(damage) }
        defer { take(count) }
        return Array(buffer[start..<(start + count)])
    }

    /// Moves to `offset` in the file, letting go of the window.
    package mutating func seek(to offset: Int64) {
        buffer = []
        start = 0
        self.offset = offset
    }

    /// Whether every byte left in the file is zero; takes them all. A tape's
    /// blocking pads the last block of a compressed file with zeros.
    package mutating func restIsZero() throws -> Bool {
        while true {
            try fill(1)
            guard !window.isEmpty else { return true }
            guard !window.contains(where: { $0 != 0 }) else { return false }
            take(window.count)
        }
    }
}

// MARK: - gzip and bzip2

/// zlib's inflater over gzip members (RFC 1952): zlib reads each member's
/// header (FTEXT, FHCRC, FEXTRA, FNAME, and FCOMMENT, holding none of what
/// they say), inflates its Deflate data, and checks its CRC32 and its size
/// (ISIZE) against the member's trailer, refusing a member where either
/// differs. The decoding itself is `SevenZipInflater`'s, opened with
/// gzip's framing in place of none.
package struct GzipInflater: SevenZipLibraryDecoder {
    package static let damage = SevenZipError.Damage.deflate
    /// The inflater, framed as gzip: a window of 15 bits, plus 16.
    private var inflater: SevenZipInflater

    package init?() {
        guard let inflater = SevenZipInflater(windowBits: MAX_WBITS + 16) else { return nil }
        self.inflater = inflater
    }

    package mutating func decode(
        _ input: UnsafeMutableRawBufferPointer, into output: UnsafeMutableRawBufferPointer
    ) -> (taken: Int, made: Int, ended: Bool)? {
        inflater.decode(input, into: output)
    }

    package mutating func end() {
        inflater.end()
    }
}

/// The members of one C library's format, one after another until the file
/// ends: gzip's members (RFC 1952, 2.2: "a series of members"), and the
/// concatenated bzip2 streams pbzip2 and `cat` make. Each member is decoded
/// by a fresh decoder, which checks it. Zero bytes may follow the last, as a
/// tape's blocking adds them; anything else that begins no member ends the
/// stream, and is reported (`hasUnreadTail`), since it is garbage after a
/// whole file or the damaged start of a member, which only the reader of
/// the stream can tell apart.
package final class ConcatenatedStream<Decoder: SevenZipLibraryDecoder>: CompressedStream {
    private var input: StreamInput
    /// The decoder of the member being read; nil between members.
    private var decoder: Decoder?
    /// What each member starts with.
    private let magic: [UInt8]
    /// What a member that does not decode is reported as.
    private let damage: TarError.Damage
    /// How many members have been read to their end.
    private var membersRead = 0
    /// Whether the last member was read and nothing follows.
    private var ended = false
    package private(set) var hasUnreadTail = false

    /// The members filling `volume`, each starting with `magic`.
    package init(volume: any ArchiveVolume, magic: [UInt8], damage: TarError.Damage) {
        input = StreamInput(volume: volume)
        self.magic = magic
        self.damage = damage
    }

    deinit {
        decoder?.end()
    }

    package func read() throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: CompressedStreams.chunkSize)
        // Each turn takes input, makes output, or ends a member. A member
        // may decode to nothing, so a file of such members gives its reader
        // no piece, and no chance to stop: the import's cancellation is
        // asked here, each turn.
        while !ended {
            try ImportCancellation.throwIfCancelled()
            if decoder == nil {
                guard try startMember() else { break }
            }
            // The file's end is given as no bytes: a decoder may still hold
            // output of bytes it took before.
            try input.fill(1)
            let fileEnded = input.window.isEmpty
            guard var member = decoder else { break }
            let step = input.withWindow { packed in
                output.withUnsafeMutableBytes { made in member.decode(packed, into: made) }
            }
            // The decoder is a value holding a pointer to its library's
            // record, so the copy decoded with is the decoder from here on.
            decoder = member
            guard let step else { throw TarError.damaged(damage) }
            input.take(step.taken)
            if step.ended {
                member.end()
                decoder = nil
                membersRead += 1
            }
            if step.made > 0 {
                output.removeLast(output.count - step.made)
                return output
            }
            // Nothing made and no end: only more bytes can help, so the file
            // ended inside the member, or the decoder is stuck on damage.
            guard step.ended || step.taken > 0 else {
                throw TarError.damaged(fileEnded ? .truncatedStream : damage)
            }
        }
        return []
    }

    /// Starts the next member when one follows the last; false at the end.
    /// - Throws: `damage` for a file with no member.
    private func startMember() throws -> Bool {
        try input.fill(magic.count)
        if input.window.starts(with: magic) {
            guard let fresh = Decoder() else { throw TarError.damaged(damage) }
            decoder = fresh
            return true
        }
        guard membersRead > 0 else { throw TarError.damaged(damage) }
        hasUnreadTail = try !input.restIsZero()
        ended = true
        return false
    }
}

// MARK: - Zstandard

/// A Zstandard file (RFC 8878), decoded by TextMouth's own decoder (FMT62):
/// its frames one after another, and the skippable frames among them passed
/// over. Each frame's window is held to the device's cap before anything is
/// allocated for it, and each frame's sizes and checksum are checked at its
/// end. A block decodes to 128 KB at most, which is given in pieces of
/// `CompressedStreams.chunkSize`.
///
/// Bytes after the last frame that begin no frame are refused, as zstd
/// refuses them, zeros too: unlike gzip and bzip2 files, no Zstandard file
/// has a tail a reader may judge (`hasUnreadTail` stays false). The decoded
/// size is bounded by whoever reads the stream (`TarArchive.largestStream`).
package final class ZstandardStream: CompressedStream {
    /// The file's bytes, read in order a piece at a time.
    private let packed: SevenZipPackStream
    private var decoder: ZstdDecoder
    /// What the last block decoded to and is not yet given.
    private var block: ArraySlice<UInt8> = []

    /// The Zstandard file that fills `volume`, whose frames' windows may be
    /// `limits.memory` at most.
    package init(volume: any ArchiveVolume, limits: ArchiveReaderLimits) {
        packed = SevenZipPackStream(volume: volume, offset: 0, size: volume.byteCount)
        decoder = ZstdDecoder(windowLimit: Int(clamping: limits.memory))
    }

    package func read() throws -> [UInt8] {
        if block.isEmpty {
            do {
                block = try decoder.read(from: packed.read)[...]
            } catch let refusal as ZstdError {
                throw TarError(zstandard: refusal)
            } catch let cancelled as ImportCancelled {
                // The decoder asked, and the import was cancelled: no damage.
                throw cancelled
            } catch {
                // The file could not be read, or is shorter than when it was opened.
                throw TarError.damaged(.truncatedStream)
            }
        }
        let piece = block.prefix(CompressedStreams.chunkSize)
        block = block.dropFirst(piece.count)
        return Array(piece)
    }
}
