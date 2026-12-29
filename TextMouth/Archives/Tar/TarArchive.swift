// tar archives and compressed files (FMT61): the archive and its members,
// written for TextMouth from IEEE Std 1003.1's ustar and pax formats, the
// GNU tar manual's "Basic Tar Format", and libarchive's tar.5 (see
// `TarHeader`), behind the seam every compression is read through
// (`CompressedStream`).

import Foundation
import TextMouthBase

/// One member a tar archive lists, or the one file a compressed file holds.
package struct TarMember: Equatable {
    /// What the member is. Links are listed so that every count includes
    /// them, and no import follows or unpacks one.
    package enum Kind: String, Equatable, NamedCase {
        case file
        case directory
        case link
    }

    /// The member's path, with "/" between its parts.
    package let name: String
    package let kind: Kind
    /// The size of its bytes: a file's; none for a folder or a link.
    package let size: Int64
    /// Where its bytes start: an offset in the file of a plain tar
    /// archive, and in the decoded stream of a compressed one.
    package let dataOffset: Int64
    /// The CRC32 of its bytes, taken when the archive was listed, for a
    /// compressed archive's, whose stream's own checks vouched for them
    /// then; nil for a plain tar archive's, which keeps no check of them.
    package let checksum: UInt32?
}

/// A member a tar archive holds that no import reads, left out of the
/// members and reported (FMT61): a device, a FIFO, a GNU sparse file, whose
/// bytes are a map and the pieces it places, or a type this reader does not
/// know (a volume label, a part continued from another volume).
package struct TarSkippedMember: Equatable {
    package enum Kind: String, Equatable, NamedCase {
        case device
        case fifo
        case sparse
        case other
    }

    package let name: String
    package let kind: Kind
}

/// A tar archive, plain or compressed, or one file compressed alone
/// (FMT61): its members, listed when it is opened, and their bytes,
/// unpacked on request.
///
/// A plain archive is listed by reading its headers and passing over its
/// members' bytes, and a member is unpacked from its place in the file. A
/// compressed archive is solid: it is listed by decoding all of it once,
/// to its stream's end, so every check its compression keeps is verified
/// and the CRC32 of each member's bytes is taken, and a member is unpacked
/// by decoding again from the start, or from where the last one left off,
/// and checked against that CRC32. Unpacking the members in order, as a
/// stand-in and the extraction straight to disk do, costs one more pass.
///
/// A compressed file whose name is no tar archive's ("book.epub.gz", not
/// "books.tar.gz" or ".tgz") holds one file, named as the compressed file
/// is less its compression's extension.
package final class TarArchive {
    /// What the archive is.
    package enum Layout: Equatable {
        /// A tar archive's members.
        case tar
        /// One compressed file.
        case singleFile
    }

    /// The extensions of a compressed file, which holds one file unless
    /// its name before them is a tar archive's (macOS's types of gzip,
    /// bzip2, and xz files, and Zstandard's .zst, FMT62).
    package static let compressionExtensions: Set<String> = ["gz", "gzip", "bz2", "bz", "xz", "zst"]
    /// The largest pax extended header or GNU long name read: 2 MB, the
    /// largest header the RAR reader reads (rardecode's `maxHeaderSize`).
    package static let largestExtendedHeader = 0x20_0000
    /// The most bytes the names an archive lists may hold together, UTF-8:
    /// 32 MB, as every reader keeps (`ArchiveReaderLimits.largestNames`).
    /// Each name may be as long as an extended header, and a compressed
    /// archive's headers cost its file almost nothing, so without this a
    /// file of a megabyte could list names that fill the memory.
    package static let largestNames = ArchiveReaderLimits.largestNames
    /// How many bytes of a plain archive's member are read at a time.
    fileprivate static let chunkSize = 1 << 20

    /// The most bytes a compressed archive's stream may decode to: what an
    /// import may extract from archives that hold audio, the largest of the
    /// budget's limits (`ArchiveLimits`), and a gigabyte for headers, so a
    /// stream built to unpack without end is refused at that size.
    package static var largestStream: Int64 {
        ArchiveLimits.current.audioArchiveExpansion.clampedPlus(1 << 30)
    }

    package let layout: Layout
    /// The compression around the archive, or nil for a plain tar archive.
    package let compression: StreamCompression?
    /// The members, in the archive's order; of several of one name, the
    /// last, as an archive appended to holds them and as tar takes them.
    package let members: [TarMember]
    /// The members left out.
    package let skipped: [TarSkippedMember]
    /// tar keeps no passwords.
    package let headersAreEncrypted = false

    /// The archive's file.
    private let volume: any ArchiveVolume
    private let limits: ArchiveReaderLimits
    private let streamLimit: Int64
    /// A compressed archive's decoded stream, where the last member
    /// unpacked left it.
    private var cursor: DecodedTarBytes?
    /// Where a compressed archive's stream failed while members were
    /// unpacked, and why: a member past it is refused at once, rather than
    /// by decoding the stream again to the same failure.
    private var streamFailure: (position: Int64, error: TarError)?

    // MARK: - Opening

    /// Opens the archive in the file at `url`, and lists it.
    package convenience init(fileAt url: URL, limits: ArchiveReaderLimits = .standard) throws {
        try self.init(volume: ArchiveFileVolume(url: url), name: url.lastPathComponent, limits: limits)
    }

    /// Opens the archive in `volume`, whose file is named `name`, and
    /// lists it.
    /// - Parameters:
    ///   - streamLimit: the most a compressed stream may decode to
    ///     (`largestStream`); tests give less.
    ///   - nameLimit: the most bytes the names listed may hold together
    ///     (`largestNames`); tests give less.
    /// - Throws: `TarError`: `damaged` for headers that do not hold
    ///   together, a member cut short, or a compressed stream that fails a
    ///   check; `unsupported` for a filter not read, or a Zstandard frame
    ///   that needs a dictionary or is of an early Zstandard; `tooLarge`
    ///   past a limit. `ImportCancelled` when the import that opens it is
    ///   cancelled while a compressed archive is decoded.
    package init(
        volume: any ArchiveVolume, name: String, limits: ArchiveReaderLimits = .standard,
        streamLimit: Int64 = TarArchive.largestStream, nameLimit: Int = TarArchive.largestNames
    ) throws {
        self.volume = volume
        self.limits = limits
        self.streamLimit = streamLimit
        let start = try Self.reading { try volume.bytes(at: 0, count: StreamCompression.signatureLength) }
        compression = StreamCompression(start: start)
        let inner = compression == nil ? nil : Self.singleFileName(of: name)
        layout = inner == nil ? .tar : .singleFile

        let listing: (members: [TarMember], skipped: [TarSkippedMember])
        if let compression {
            var bytes = DecodedTarBytes(stream: compression.decoder(of: volume, limits: limits), largest: streamLimit)
            let endedByMarker: Bool
            if let inner {
                var crc = ArchiveCRC32()
                try bytes.passToEnd { crc.update($0) }
                listing = ([TarMember(name: inner, kind: .file, size: bytes.position, dataOffset: 0, checksum: crc.value)], [])
                endedByMarker = false
            } else {
                let listed = try Self.list(&bytes, limits: limits, nameLimit: nameLimit, checksumming: true)
                listing = (listed.members, listed.skipped)
                endedByMarker = listed.endedByMarker
                // The archive ends before its stream does: the rest is
                // decoded too, so the stream's last checks are verified.
                try bytes.passToEnd { _ in }
            }
            // Garbage after the stream is ignored only after an archive
            // that its own zero block ended: before anything else, it may
            // be a member cut short.
            if bytes.hasUnreadTail, !endedByMarker { throw TarError.damaged(Self.damage(of: compression)) }
        } else {
            var bytes = PlainTarBytes(volume: volume)
            let listed = try Self.list(&bytes, limits: limits, nameLimit: nameLimit, checksumming: false)
            listing = (listed.members, listed.skipped)
        }
        members = listing.members
        skipped = listing.skipped
        if !skipped.isEmpty {
            let counts = Dictionary(grouping: skipped, by: \.kind).map { "\($0.value.count) \($0.key.rawValue)" }.sorted()
            DiagnosticLog.event(.import, "TAR_MEMBERS_SKIPPED: \(counts.joined(separator: ", "))")
        }
    }

    /// The name of the one file a compressed file named `name` holds: its
    /// name less the compression's extension ("book.epub" of
    /// "book.epub.gz"); nil for a tar archive's name (".tar.gz", ".tgz")
    /// and for a name of no compressed file.
    package static func singleFileName(of name: String) -> String? {
        let fileExtension = (name as NSString).pathExtension.lowercased()
        guard compressionExtensions.contains(fileExtension) else { return nil }
        let inner = (name as NSString).deletingPathExtension
        guard !inner.isEmpty, (inner as NSString).pathExtension.lowercased() != "tar" else { return nil }
        return inner
    }

    /// Whether `start`, a file's first bytes, begins a plain tar archive:
    /// a header whose checksum matches, or the two zero blocks of an empty
    /// archive.
    package static func startsPlainArchive(_ start: [UInt8]) -> Bool {
        let first = start.prefix(TarHeader.blockSize)
        if TarHeader.isHeader(first) { return true }
        return start.count >= 2 * TarHeader.blockSize && start.prefix(2 * TarHeader.blockSize).allSatisfy { $0 == 0 }
    }

    /// What damage to a stream of `compression` is reported as.
    private static func damage(of compression: StreamCompression) -> TarError.Damage {
        switch compression {
        case .gzip: return .gzip
        case .bzip2: return .bzip2
        case .xz: return .xz
        case .zstandard: return .zstandard
        }
    }

    /// Runs `body`, which reads the file, and reports a read that fails as
    /// an archive cut short.
    fileprivate static func reading<Value>(_ body: () throws -> Value) throws -> Value {
        do {
            return try body()
        } catch {
            throw TarError.damaged(.truncated)
        }
    }

    // MARK: - Listing

    /// What a header's type flag makes of its member.
    private enum Listed {
        case member(TarMember.Kind)
        case skipped(TarSkippedMember.Kind)
    }

    /// Lists the archive `bytes` hold, header by header, to its end: one
    /// zero block, or the end of its bytes between members. What follows a
    /// zero block, its second one or anything, is not read. With
    /// `checksumming`, the CRC32 of each file's bytes is taken as they pass.
    /// - Returns: the members, those left out, and whether a zero block
    ///   ended the archive rather than the end of its bytes.
    /// - Throws: `damaged` for a header or extension that is not one, or a
    ///   member cut short; `tooLarge` for more members than the limits
    ///   allow, an extension past `largestExtendedHeader`, or names that
    ///   hold more than `nameLimit` bytes together.
    private static func list<Bytes: TarBytes>(
        _ bytes: inout Bytes, limits: ArchiveReaderLimits, nameLimit: Int, checksumming: Bool
    ) throws -> (members: [TarMember], skipped: [TarSkippedMember], endedByMarker: Bool) {
        var members: [TarMember] = []
        var skipped: [TarSkippedMember] = []
        // The last member listed of each name, and the members a later one
        // of the same name replaced.
        var latest: [String: Int] = [:]
        var replaced = Set<Int>()
        // The bytes of every name listed so far, kept or left out.
        var nameBytes = 0
        // What the extension headers so far say of the next member.
        var extensions = TarExtensions()
        var endedByMarker = false
        while let block = try bytes.read(TarHeader.blockSize) {
            try ImportCancellation.throwIfCancelled()
            guard block.contains(where: { $0 != 0 }) else {
                endedByMarker = true
                break
            }
            let header = try TarHeader(block)
            switch header.type {
            case UInt8(ascii: "x"):
                try extensions.takePaxRecords(try extensionData(&bytes, size: header.size))
                continue
            case UInt8(ascii: "L"):
                extensions.name = try TarExtensions.longName(try extensionData(&bytes, size: header.size))
                continue
            case UInt8(ascii: "K"):
                extensions.linkName = try TarExtensions.longName(try extensionData(&bytes, size: header.size))
                continue
            case UInt8(ascii: "g"):
                // A global header's records name nothing a reader needs.
                try bytes.skip(header.size)
                try bytes.skip(padding(after: header.size), endIsFine: true)
                continue
            default:
                break
            }
            let name = extensions.name ?? header.name
            let size = extensions.size ?? header.size
            // Refused before the name is kept: no name is longer than an
            // extended header, so the sum cannot overflow.
            nameBytes += name.utf8.count
            guard nameBytes <= nameLimit else { throw TarError.tooLarge(.names) }
            let byType = kind(of: header.type, named: name, isSparse: extensions.isSparse)
            let isPax = extensions.isPax
            extensions = TarExtensions()
            // An old GNU sparse member's map goes on in blocks of its own.
            if header.sparseMapContinues { try skipSparseMap(&bytes) }
            // The bytes that follow are its type's, whatever its name.
            let dataSize = try bytesFollowing(byType, type: header.type, size: size, isPax: isPax, in: &bytes)
            // A member with no name (a ustar folder may have none) is left out.
            let listed = name.isEmpty ? Listed.skipped(.other) : byType

            switch listed {
            case .member(let kind):
                let start = bytes.position
                var crc = ArchiveCRC32()
                if kind == .file && checksumming {
                    try bytes.pass(dataSize) { crc.update($0) }
                } else {
                    try bytes.skip(dataSize)
                }
                let key = name.hasSuffix("/") ? String(name.dropLast()) : name
                if let earlier = latest[key] { replaced.insert(earlier) }
                latest[key] = members.count
                members.append(TarMember(
                    name: name, kind: kind, size: kind == .file ? dataSize : 0, dataOffset: start,
                    checksum: kind == .file && checksumming ? crc.value : nil))
            case .skipped(let kind):
                try bytes.skip(dataSize)
                skipped.append(TarSkippedMember(name: name, kind: kind))
            }
            // The last member's padding may be cut by the archive's end.
            try bytes.skip(padding(after: dataSize), endIsFine: true)
            guard members.count + skipped.count <= limits.members else { throw TarError.tooLarge(.count) }
        }
        let kept = replaced.isEmpty ? members : members.indices.filter { !replaced.contains($0) }.map { members[$0] }
        return (kept, skipped, endedByMarker)
    }

    /// What a member of type `type` named `name` is (POSIX ustar's type
    /// flags, and GNU tar's in tar.5): a NUL or "0" is a file (a folder
    /// when its name ends in "/", as the v7 format marked folders), "7" a
    /// contiguous file, "1" and "2" links, "5" and GNU's "D" folders; "3"
    /// and "4" devices, "6" a FIFO, and GNU's "S" or pax's sparse records a
    /// sparse file are left out, as is any type this reader does not know.
    private static func kind(of type: UInt8, named name: String, isSparse: Bool) -> Listed {
        if isSparse || type == UInt8(ascii: "S") { return .skipped(.sparse) }
        switch type {
        case 0, UInt8(ascii: "0"), UInt8(ascii: "7"):
            return .member(name.hasSuffix("/") ? .directory : .file)
        case UInt8(ascii: "1"), UInt8(ascii: "2"):
            return .member(.link)
        case UInt8(ascii: "5"), UInt8(ascii: "D"):
            return .member(.directory)
        case UInt8(ascii: "3"), UInt8(ascii: "4"):
            return .skipped(.device)
        case UInt8(ascii: "6"):
            return .skipped(.fifo)
        default:
            return .skipped(.other)
        }
    }

    /// How many bytes follow the header of a member listed as `listed`,
    /// whose size field (or pax record) says `size` (POSIX ustar and pax):
    /// a file's, a GNU dumpdir's, a sparse file's, and an unknown type's
    /// size are its bytes; a folder's size is only a limit, and a device,
    /// a FIFO, and a symbolic link have none. A hard link has bytes only in
    /// a pax archive, as the 1988 standard bids a reader ignore its size;
    /// one with a size and no pax header before it is taken to have bytes
    /// unless a header, a zero block, or the end follows at once, as old
    /// writers gave hard links their file's size and no bytes.
    private static func bytesFollowing<Bytes: TarBytes>(
        _ listed: Listed, type: UInt8, size: Int64, isPax: Bool, in bytes: inout Bytes
    ) throws -> Int64 {
        switch listed {
        case .member(.file), .skipped(.sparse), .skipped(.other):
            return size
        case .member(.directory):
            return type == UInt8(ascii: "D") ? size : 0
        case .member(.link):
            guard type == UInt8(ascii: "1"), size > 0 else { return 0 }
            if isPax { return size }
            let next = try bytes.peek(TarHeader.blockSize)
            let headerFollows = next.isEmpty || !next.contains(where: { $0 != 0 }) || TarHeader.isHeader(next)
            return headerFollows ? 0 : size
        case .skipped(.device), .skipped(.fifo):
            return 0
        }
    }

    /// The bytes of an extension header of `size` bytes, and its padding.
    /// - Throws: `tooLarge(.header)` past `largestExtendedHeader`;
    ///   `damaged(.truncated)` when the archive ends first.
    private static func extensionData<Bytes: TarBytes>(_ bytes: inout Bytes, size: Int64) throws -> [UInt8] {
        guard size <= Int64(largestExtendedHeader) else { throw TarError.tooLarge(.header) }
        guard size > 0 else { return [] }
        guard let data = try bytes.read(Int(size)) else { throw TarError.damaged(.truncated) }
        try bytes.skip(padding(after: size), endIsFine: true)
        return data
    }

    /// Passes over the blocks that go on an old GNU sparse member's map,
    /// each holding 21 entries and, at its byte 504, whether another follows.
    private static func skipSparseMap<Bytes: TarBytes>(_ bytes: inout Bytes) throws {
        while true {
            try ImportCancellation.throwIfCancelled()
            guard let block = try bytes.read(TarHeader.blockSize) else { throw TarError.damaged(.truncated) }
            if block[504] == 0 { return }
        }
    }

    /// The zero bytes after a member of `size` bytes that fill its last block.
    private static func padding(after size: Int64) -> Int64 {
        let block = Int64(TarHeader.blockSize)
        return (block - size % block) % block
    }

    // MARK: - Unpacking

    /// Unpacks the member at `index`, passing its bytes to `sink` a piece
    /// at a time: from its place in a plain archive, and, in a compressed
    /// one, from the decoded stream, checked against the CRC32 its listing
    /// took once all are passed on. A folder or a link passes nothing.
    /// - Throws: `tooLarge(.member)` for a member past `limit`;
    ///   `damaged(.changedMember)` for bytes that are not the ones listed;
    ///   `damaged` for a stream that fails, or a file cut short since; and
    ///   what `sink` throws.
    package func unpack(memberAt index: Int, limit: Int64, sink: (ArraySlice<UInt8>) throws -> Void) throws {
        guard members.indices.contains(index) else { throw TarError.damaged(.header) }
        let member = members[index]
        guard member.kind == .file, member.size > 0 else { return }
        guard member.size <= limit else { throw TarError.tooLarge(.member) }
        guard let compression else {
            var bytes = PlainTarBytes(volume: volume, position: member.dataOffset)
            try bytes.pass(member.size, through: sink)
            return
        }
        if let failure = streamFailure, member.dataOffset + member.size > failure.position { throw failure.error }

        // The stream where the last member left it, unless it has passed
        // this member's start: then it is decoded again from the start.
        var reader: DecodedTarBytes
        if let kept = cursor, kept.position <= member.dataOffset {
            reader = kept
        } else {
            reader = DecodedTarBytes(stream: compression.decoder(of: volume, limits: limits), largest: streamLimit)
        }
        cursor = nil
        var crc = ArchiveCRC32()
        do {
            try reader.skip(member.dataOffset - reader.position)
            try reader.pass(member.size) { piece in
                crc.update(piece)
                try sink(piece)
            }
        } catch let error as TarError where reader.failed {
            streamFailure = (reader.position, error)
            throw error
        } catch {
            // What the sink threw leaves the stream sound, where it stopped.
            if !reader.failed { cursor = reader }
            throw error
        }
        cursor = reader
        guard crc.value == member.checksum else { throw TarError.damaged(.changedMember) }
    }
}

// MARK: - Where the Bytes Come From

/// Where a tar archive's bytes come from as it is listed and its members
/// unpacked: its file, by offset, or a decoded stream, in order.
private protocol TarBytes {
    /// How many of its bytes have been read or passed over.
    var position: Int64 { get }
    /// The next `count` bytes; nil when no byte is left.
    /// - Throws: `damaged(.truncated)` when some, but fewer, are left.
    mutating func read(_ count: Int) throws -> [UInt8]?
    /// Up to the next `count` bytes, left to be read: fewer only at the end.
    mutating func peek(_ count: Int) throws -> [UInt8]
    /// Passes over the next `count` bytes, giving each piece to `body`.
    mutating func pass(_ count: Int64, through body: (ArraySlice<UInt8>) throws -> Void) throws
    /// Passes over the next `count` bytes unread. With `endIsFine`, the
    /// end of the bytes may come first, as a last member's padding may.
    mutating func skip(_ count: Int64, endIsFine: Bool) throws
}

extension TarBytes {
    /// Passes over the next `count` bytes unread, all of which must be there.
    package mutating func skip(_ count: Int64) throws {
        try skip(count, endIsFine: false)
    }
}

/// A plain tar archive's file, read by offset: passing over a member costs
/// no reading at all.
private struct PlainTarBytes: TarBytes {
    let volume: any ArchiveVolume
    private(set) var position: Int64 = 0

    init(volume: any ArchiveVolume, position: Int64 = 0) {
        self.volume = volume
        self.position = position
    }

    /// The bytes left after `position`.
    private var left: Int64 { max(volume.byteCount - position, 0) }

    mutating func read(_ count: Int) throws -> [UInt8]? {
        let bytes = try TarArchive.reading { [position, volume] in try volume.bytes(at: position, count: count) }
        guard !bytes.isEmpty else { return nil }
        guard bytes.count == count else { throw TarError.damaged(.truncated) }
        position += Int64(count)
        return bytes
    }

    func peek(_ count: Int) throws -> [UInt8] {
        try TarArchive.reading { try volume.bytes(at: position, count: count) }
    }

    mutating func pass(_ count: Int64, through body: (ArraySlice<UInt8>) throws -> Void) throws {
        guard count >= 0, count <= left else { throw TarError.damaged(.truncated) }
        var rest = count
        while rest > 0 {
            let wanted = Int(min(rest, Int64(TarArchive.chunkSize)))
            let piece = try TarArchive.reading { [position, volume] in try volume.bytes(at: position, count: wanted) }
            guard !piece.isEmpty else { throw TarError.damaged(.truncated) }
            try body(piece[...])
            position += Int64(piece.count)
            rest -= Int64(piece.count)
        }
    }

    mutating func skip(_ count: Int64, endIsFine: Bool) throws {
        guard count >= 0 else { throw TarError.damaged(.header) }
        guard count <= left else {
            guard endIsFine else { throw TarError.damaged(.truncated) }
            position = max(volume.byteCount, position)
            return
        }
        position += count
    }
}

/// A compressed archive's decoded stream, read in order and counted: past
/// the archive's stream limit it is refused, and a failure of the stream
/// itself, unlike one of whoever takes its bytes, is marked, so the
/// archive knows the stream can go no further.
private struct DecodedTarBytes: TarBytes {
    private let stream: any CompressedStream
    /// The most bytes the stream may decode to.
    private let largest: Int64
    /// The piece decoded last, of which the bytes from `start` are not yet taken.
    private var buffer: [UInt8] = []
    private var start = 0
    private(set) var position: Int64 = 0
    /// The bytes the stream has decoded.
    private var decoded: Int64 = 0
    private var ended = false
    /// Whether the stream itself failed.
    private(set) var failed = false

    init(stream: any CompressedStream, largest: Int64) {
        self.stream = stream
        self.largest = largest
    }

    /// Whether bytes that begin no member followed the stream's last.
    var hasUnreadTail: Bool { stream.hasUnreadTail }

    /// Makes a byte wait in the buffer; false at the stream's end.
    private mutating func refill() throws -> Bool {
        if start < buffer.count { return true }
        guard !ended else { return false }
        buffer = try decodeNext()
        start = 0
        return !ended
    }

    /// The stream's next piece, counted against the limit; none, and
    /// `ended` set, at its end. The cancellation of the import running here
    /// is asked before each piece.
    private mutating func decodeNext() throws -> [UInt8] {
        try ImportCancellation.throwIfCancelled()
        let piece: [UInt8]
        do {
            piece = try stream.read()
            decoded += Int64(piece.count)
            guard decoded <= largest else { throw TarError.tooLarge(.stream) }
        } catch {
            failed = true
            throw error
        }
        ended = piece.isEmpty
        return piece
    }

    mutating func peek(_ count: Int) throws -> [UInt8] {
        // The bytes waiting are joined by the next pieces until enough wait.
        while buffer.count - start < count, !ended {
            let waiting = buffer[start...]
            let piece = try decodeNext()
            buffer = Array(waiting) + piece
            start = 0
        }
        return Array(buffer[start..<min(buffer.count, start + count)])
    }

    /// Takes up to `count` bytes of the buffer, which holds some.
    private mutating func take(upTo count: Int64) -> ArraySlice<UInt8> {
        let taken = Int(min(count, Int64(buffer.count - start)))
        defer {
            start += taken
            position += Int64(taken)
        }
        return buffer[start..<(start + taken)]
    }

    mutating func read(_ count: Int) throws -> [UInt8]? {
        var bytes: [UInt8] = []
        while bytes.count < count, try refill() {
            bytes += take(upTo: Int64(count - bytes.count))
        }
        if bytes.isEmpty { return nil }
        guard bytes.count == count else { throw TarError.damaged(.truncated) }
        return bytes
    }

    mutating func pass(_ count: Int64, through body: (ArraySlice<UInt8>) throws -> Void) throws {
        var rest = count
        while rest > 0 {
            guard try refill() else { throw TarError.damaged(.truncated) }
            let piece = take(upTo: rest)
            rest -= Int64(piece.count)
            try body(piece)
        }
    }

    mutating func skip(_ count: Int64, endIsFine: Bool) throws {
        guard count >= 0 else { throw TarError.damaged(.header) }
        var rest = count
        while rest > 0 {
            guard try refill() else {
                guard endIsFine else { throw TarError.damaged(.truncated) }
                return
            }
            rest -= Int64(take(upTo: rest).count)
        }
    }

    /// Passes over every byte left, giving each piece to `body`, to the
    /// stream's end, whose checks are then verified.
    mutating func passToEnd(through body: (ArraySlice<UInt8>) throws -> Void) throws {
        while try refill() {
            try body(take(upTo: .max))
        }
    }
}
