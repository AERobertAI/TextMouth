// 7z reading (FMT60): the header that lists an archive, written for
// TextMouth from the format's description in 7-Zip's LZMA SDK
// (DOC/7zFormat.txt, with C/7zArcIn.c for what the description leaves
// open; Igor Pavlov, public domain).
//
// Every count is capped before anything is made for it, every size is
// checked against the bytes at hand, and a property this reader does not
// know is passed over by its size.

import Foundation

/// What a 7z reader refuses to hold or to list, beyond `ArchiveReaderLimits`, which
/// it shares with the RAR reader (the memory of one dictionary, and the
/// members of one archive).
package enum SevenZipLimits {
    /// The largest header, packed or unpacked: 64 MB lists 100,000 members
    /// with names of several hundred characters each.
    package static let header: Int64 = 64 << 20
    /// The most coders in one folder; 7-Zip writes four at most.
    package static let coders = 8
    /// The most streams one coder takes in: BCJ2's four.
    package static let coderInputs = 4
    /// The longest properties of one coder; 7zAES's are the longest, at 34.
    package static let coderProperties = 256
    /// How many times a header may be packed inside another.
    package static let headerNesting = 4
    /// The most bytes a link's stream may hold: 64 KB, far past the longest
    /// path any system keeps (4,096 bytes on Linux, 1,024 on macOS, 32,767
    /// characters on Windows). A link's bytes are the path it points at. No
    /// import unpacks a link, so no budget counts its size, yet in a solid
    /// folder its bytes are decoded on the way to the files after it: a
    /// "link" of any size would be a stream decoded without a limit.
    package static let linkTarget: Int64 = 1 << 16
}

/// The property IDs of DOC/7zFormat.txt.
package enum SevenZipProperty {
    package static let end: UInt64 = 0x00
    package static let header: UInt64 = 0x01
    package static let archiveProperties: UInt64 = 0x02
    package static let additionalStreamsInfo: UInt64 = 0x03
    package static let mainStreamsInfo: UInt64 = 0x04
    package static let filesInfo: UInt64 = 0x05
    package static let packInfo: UInt64 = 0x06
    package static let unpackInfo: UInt64 = 0x07
    package static let subStreamsInfo: UInt64 = 0x08
    package static let size: UInt64 = 0x09
    package static let crc: UInt64 = 0x0A
    package static let folder: UInt64 = 0x0B
    package static let codersUnpackSize: UInt64 = 0x0C
    package static let numUnpackStream: UInt64 = 0x0D
    package static let emptyStream: UInt64 = 0x0E
    package static let emptyFile: UInt64 = 0x0F
    package static let anti: UInt64 = 0x10
    package static let names: UInt64 = 0x11
    package static let attributes: UInt64 = 0x15
    package static let encodedHeader: UInt64 = 0x17
}

// MARK: - Reading fields

/// A header's bytes, read field by field. Every read checks what is left
/// and throws `damaged(.header)` instead of trapping.
package struct SevenZipCursor {
    private let bytes: [UInt8]
    package private(set) var index = 0

    /// A cursor at the start of `bytes`.
    package init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// The bytes not yet read.
    package var remaining: Int { bytes.count - index }

    /// The next byte.
    package mutating func byte() throws -> UInt8 {
        guard index < bytes.count else { throw SevenZipError.damaged(.header) }
        defer { index += 1 }
        return bytes[index]
    }

    /// The next `count` bytes.
    package mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= remaining else { throw SevenZipError.damaged(.header) }
        defer { index += count }
        return bytes[index..<(index + count)]
    }

    /// Passes over `count` bytes.
    package mutating func skip(_ count: UInt64) throws {
        guard count <= UInt64(remaining) else { throw SevenZipError.damaged(.header) }
        index += Int(count)
    }

    /// Moves to `position`, the end of a property whose size the header
    /// gave; a property read past its own end is damage.
    package mutating func move(toEndAt position: Int) throws {
        guard position >= index, position <= bytes.count else { throw SevenZipError.damaged(.header) }
        index = position
    }

    /// A little-endian number of `count` bytes, eight at most.
    package mutating func littleEndian(_ count: Int) throws -> UInt64 {
        let bytes = try take(count)
        return bytes.littleEndian(at: bytes.startIndex, count: bytes.count)
    }

    /// A number in 7z's own form: the count of leading 1 bits in the first
    /// byte says how many bytes follow, low byte first, and the first
    /// byte's other bits are the highest.
    package mutating func number() throws -> UInt64 {
        let first = try byte()
        var mask: UInt8 = 0x80
        var value: UInt64 = 0
        for position in 0..<8 {
            if first & mask == 0 {
                return value | UInt64(first & (mask &- 1)) << UInt64(8 * position)
            }
            value |= UInt64(try byte()) << UInt64(8 * position)
            mask >>= 1
        }
        return value
    }

    /// A number that counts things, `limit` at most.
    /// - Throws: `tooLarge(.count)` past `limit`.
    package mutating func count(atMost limit: Int) throws -> Int {
        let value = try number()
        guard value <= UInt64(limit) else { throw SevenZipError.tooLarge(.count) }
        return Int(value)
    }

    /// A number that is a size or an offset in a file.
    package mutating func size() throws -> Int64 {
        guard let value = Int64(exactly: try number()) else { throw SevenZipError.damaged(.header) }
        return value
    }

    /// `count` bits, the highest bit of each byte first.
    package mutating func bits(_ count: Int) throws -> [Bool] {
        let packed = try take((count + 7) / 8)
        return (0..<count).map { packed[packed.startIndex + $0 / 8] & (0x80 >> UInt8($0 % 8)) != 0 }
    }

    /// `count` bits that a first byte may say are all set.
    package mutating func bitsOrAllSet(_ count: Int) throws -> [Bool] {
        try byte() != 0 ? [Bool](repeating: true, count: count) : try bits(count)
    }

    /// The CRC32s of `count` streams, nil for each that has none.
    package mutating func digests(_ count: Int) throws -> [UInt32?] {
        try bitsOrAllSet(count).map { try $0 ? UInt32(truncatingIfNeeded: littleEndian(4)) : nil }
    }
}

// MARK: - What a header holds

/// One coder of a folder: a decompressor, a filter, or the cipher.
package struct SevenZipCoder: Equatable {
    /// The method's ID, its bytes read as one big-endian number.
    package var method: UInt64
    /// How many streams it takes in.
    package var inputCount = 1
    /// Its properties.
    package var properties: [UInt8] = []
}

/// A folder: one chain of coders, whose output is one or more files' bytes
/// end to end.
package struct SevenZipFolder: Equatable {
    /// The method ID of 7zAES.
    package static let aesMethod: UInt64 = 0x06F1_0701

    /// The coders; each makes one stream.
    package var coders: [SevenZipCoder] = []
    /// For each input stream, counted across the coders in order, the coder
    /// whose output it reads; nil for one read from a packed stream.
    package var inputSources: [Int?] = []
    /// The input streams read from packed streams, in the packed streams'
    /// order.
    package var packedInputs: [Int] = []
    /// The size of each coder's output.
    package var unpackedSizes: [Int64] = []
    /// The coder whose output is the folder's.
    package var mainCoder = 0
    /// The CRC32 of the folder's output, when the header gives one.
    package var checksum: UInt32?
    /// The index of the folder's first packed stream.
    package var firstPackedStream = 0

    /// The size of the folder's output.
    package var unpackedSize: Int64 { unpackedSizes.indices.contains(mainCoder) ? unpackedSizes[mainCoder] : 0 }
    /// Whether the folder's bytes are encrypted.
    package var isEncrypted: Bool { coders.contains { $0.method == Self.aesMethod } }
}

/// One file's bytes inside a folder's output.
package struct SevenZipSubstream: Equatable {
    package var size: Int64
    package var checksum: UInt32?
}

/// The streams of an archive, or of a packed header: where the packed
/// bytes lie, the folders that unpack them, and the files in each folder.
package struct SevenZipStreamsInfo: Equatable {
    /// The offset of the first packed stream, from the end of the
    /// signature header.
    package var packPosition: Int64 = 0
    /// The size of each packed stream; they lie end to end.
    package var packedSizes: [Int64] = []
    package var folders: [SevenZipFolder] = []
    /// The files in each folder's output, in order.
    package var substreams: [[SevenZipSubstream]] = []

    /// No streams: an archive of folders and empty files.
    package init() {}

    /// Reads a StreamsInfo up to its end mark.
    package init(from cursor: inout SevenZipCursor, limits: ArchiveReaderLimits) throws {
        var id = try cursor.number()
        if id == SevenZipProperty.packInfo {
            try readPackInfo(&cursor, limits: limits)
            id = try cursor.number()
        }
        if id == SevenZipProperty.unpackInfo {
            try readUnpackInfo(&cursor, limits: limits)
            id = try cursor.number()
        }
        // Without a SubStreamsInfo, each folder holds one file.
        substreams = folders.map { [SevenZipSubstream(size: $0.unpackedSize, checksum: $0.checksum)] }
        if id == SevenZipProperty.subStreamsInfo {
            try readSubStreamsInfo(&cursor, limits: limits)
            id = try cursor.number()
        }
        guard id == SevenZipProperty.end else { throw SevenZipError.damaged(.header) }
        // Each folder's packed streams follow the folder before's.
        var next = 0
        for index in folders.indices {
            folders[index].firstPackedStream = next
            next += folders[index].packedInputs.count
        }
        guard next <= packedSizes.count else { throw SevenZipError.damaged(.header) }
    }

    /// PackInfo: where the packed streams start, and their sizes.
    private mutating func readPackInfo(_ cursor: inout SevenZipCursor, limits: ArchiveReaderLimits) throws {
        packPosition = try cursor.size()
        let count = try cursor.count(atMost: limits.members)
        while true {
            let id = try cursor.number()
            if id == SevenZipProperty.end { break }
            if id == SevenZipProperty.size {
                packedSizes = try (0..<count).map { _ in try cursor.size() }
            } else if id == SevenZipProperty.crc {
                // The packed streams' own checksums are not needed: what
                // they unpack to is checked.
                _ = try cursor.digests(count)
            } else {
                try cursor.skip(try cursor.number())
            }
        }
        guard packedSizes.count == count else { throw SevenZipError.damaged(.header) }
    }

    /// UnpackInfo ("Coders Info"): the folders, and each coder's output size.
    private mutating func readUnpackInfo(_ cursor: inout SevenZipCursor, limits: ArchiveReaderLimits) throws {
        guard try cursor.number() == SevenZipProperty.folder else { throw SevenZipError.damaged(.header) }
        let count = try cursor.count(atMost: limits.members)
        // Folders kept in another stream are something 7-Zip never writes.
        guard try cursor.byte() == 0 else { throw SevenZipError.unsupported(.coderLayout) }
        folders = try (0..<count).map { _ in try SevenZipFolder(from: &cursor) }
        guard try cursor.number() == SevenZipProperty.codersUnpackSize else { throw SevenZipError.damaged(.header) }
        for index in folders.indices {
            folders[index].unpackedSizes = try folders[index].coders.map { _ in try cursor.size() }
        }
        while true {
            let id = try cursor.number()
            if id == SevenZipProperty.end { break }
            if id == SevenZipProperty.crc {
                for (index, digest) in try cursor.digests(count).enumerated() { folders[index].checksum = digest }
            } else {
                try cursor.skip(try cursor.number())
            }
        }
    }

    /// SubStreamsInfo: how many files each folder holds, their sizes (all
    /// but the last of a folder, which is what is left), and their CRC32s.
    private mutating func readSubStreamsInfo(_ cursor: inout SevenZipCursor, limits: ArchiveReaderLimits) throws {
        var counts = [Int](repeating: 1, count: folders.count)
        var id = try cursor.number()
        if id == SevenZipProperty.numUnpackStream {
            var total = 0
            for index in counts.indices {
                counts[index] = try cursor.count(atMost: limits.members)
                total += counts[index]
                guard total <= limits.members else { throw SevenZipError.tooLarge(.count) }
            }
            id = try cursor.number()
        }
        let hasSizes = id == SevenZipProperty.size
        for (index, count) in counts.enumerated() {
            var left = folders[index].unpackedSize
            var sizes: [Int64] = []
            for _ in 0..<max(count - 1, 0) {
                // A folder of several files must say where each ends.
                guard hasSizes else { throw SevenZipError.damaged(.header) }
                let size = try cursor.size()
                guard size <= left else { throw SevenZipError.damaged(.header) }
                left -= size
                sizes.append(size)
            }
            if count > 0 { sizes.append(left) }
            substreams[index] = sizes.map { SevenZipSubstream(size: $0, checksum: nil) }
            // A folder of one file has its folder's checksum.
            if count == 1 { substreams[index][0].checksum = folders[index].checksum }
        }
        if hasSizes { id = try cursor.number() }
        var hasDigests = false
        while id != SevenZipProperty.end {
            if id == SevenZipProperty.crc {
                // Read once: a header that repeats them would have every
                // file looked over again for each few of its bytes.
                guard !hasDigests else { throw SevenZipError.damaged(.header) }
                hasDigests = true
                // One digest for each file whose checksum is not known yet.
                let unknown = substreams.indices.flatMap { folder in
                    substreams[folder].indices.filter { substreams[folder][$0].checksum == nil }.map { (folder, $0) }
                }
                for (place, digest) in zip(unknown, try cursor.digests(unknown.count)) {
                    substreams[place.0][place.1].checksum = digest
                }
            } else {
                try cursor.skip(try cursor.number())
            }
            id = try cursor.number()
        }
    }
}

extension SevenZipFolder {
    /// Reads one folder: its coders, and how their streams are bound.
    /// - Throws: `unsupported(.coderLayout)` for more coders or streams than
    ///   this reader follows, or a coder that makes more than one stream;
    ///   `damaged(.folder)` for bindings that do not make one chain.
    package init(from cursor: inout SevenZipCursor) throws {
        let coderCount = Int(clamping: try cursor.number())
        guard coderCount >= 1 else { throw SevenZipError.damaged(.folder) }
        guard coderCount <= SevenZipLimits.coders else { throw SevenZipError.unsupported(.coderLayout) }
        for _ in 0..<coderCount {
            let flags = try cursor.byte()
            // Bits 6 and 7 are reserved, or name alternative methods no
            // writer has used.
            guard flags & 0xC0 == 0 else { throw SevenZipError.unsupported(.coderLayout) }
            var coder = SevenZipCoder(method: try cursor.take(Int(flags & 0x0F)).reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
            if flags & 0x10 != 0 {
                let inputs = Int(clamping: try cursor.number())
                let outputs = try cursor.number()
                guard (1...SevenZipLimits.coderInputs).contains(inputs), outputs == 1 else {
                    throw SevenZipError.unsupported(.coderLayout)
                }
                coder.inputCount = inputs
            }
            if flags & 0x20 != 0 {
                let size = Int(clamping: try cursor.number())
                guard size <= SevenZipLimits.coderProperties else { throw SevenZipError.damaged(.coderProperties) }
                coder.properties = Array(try cursor.take(size))
            }
            coders.append(coder)
        }
        let inputCount = coders.reduce(0) { $0 + $1.inputCount }
        inputSources = [Int?](repeating: nil, count: inputCount)
        // Each coder's one output but the folder's own feeds an input.
        var isBound = [Bool](repeating: false, count: coderCount)
        for _ in 0..<(coderCount - 1) {
            let input = Int(clamping: try cursor.number())
            let output = Int(clamping: try cursor.number())
            guard input < inputCount, output < coderCount, inputSources[input] == nil, !isBound[output] else {
                throw SevenZipError.damaged(.folder)
            }
            inputSources[input] = output
            isBound[output] = true
        }
        guard let main = isBound.firstIndex(of: false) else { throw SevenZipError.damaged(.folder) }
        mainCoder = main
        // The inputs left over read the packed streams: listed when there
        // are several, and the only one otherwise.
        let packedCount = inputCount - (coderCount - 1)
        if packedCount == 1 {
            packedInputs = [inputSources.firstIndex(of: nil) ?? 0]
        } else {
            for _ in 0..<packedCount {
                let input = Int(clamping: try cursor.number())
                guard input < inputCount, inputSources[input] == nil, !packedInputs.contains(input) else {
                    throw SevenZipError.damaged(.folder)
                }
                packedInputs.append(input)
            }
        }
    }
}

// MARK: - The files

/// One member as the header lists it.
package struct SevenZipMember: Equatable {
    /// The member's path, with "/" between its parts.
    package var name: String
    /// Whether it is a folder.
    package var isDirectory = false
    /// Whether it is a symbolic link, which this reader never follows or
    /// unpacks.
    package var isLink = false
    /// The size of its bytes; 0 for a folder or an empty file.
    package var size: Int64 = 0
    /// The archive's CRC32 of its bytes, when it records one.
    package var checksum: UInt32?
    /// Where its bytes are: the folder, and the file's place in it; nil
    /// for a member with none.
    package var folder: Int?
    package var substream = 0
    /// The bytes of the files before it in its folder, which are unpacked
    /// on the way to it.
    package var offsetInFolder: Int64 = 0
    /// Whether its bytes are encrypted.
    package var isEncrypted = false
}

/// What a header lists: the streams, and the members in the archive's order.
package struct SevenZipListing {
    package var streams: SevenZipStreamsInfo?
    package var members: [SevenZipMember] = []

    /// Reads a Header (after its ID) up to its end mark.
    package init(from cursor: inout SevenZipCursor, limits: ArchiveReaderLimits) throws {
        var id = try cursor.number()
        if id == SevenZipProperty.archiveProperties {
            // Each property: a type, a size, and that many bytes.
            while try cursor.number() != SevenZipProperty.end { try cursor.skip(try cursor.number()) }
            id = try cursor.number()
        }
        if id == SevenZipProperty.additionalStreamsInfo {
            // Streams for header data kept outside it, which is refused where it is asked for.
            _ = try SevenZipStreamsInfo(from: &cursor, limits: limits)
            id = try cursor.number()
        }
        if id == SevenZipProperty.mainStreamsInfo {
            streams = try SevenZipStreamsInfo(from: &cursor, limits: limits)
            id = try cursor.number()
        }
        if id == SevenZipProperty.filesInfo {
            try readFiles(&cursor, limits: limits)
            id = try cursor.number()
        }
        guard id == SevenZipProperty.end else { throw SevenZipError.damaged(.header) }
    }

    /// FilesInfo: the members' names and kinds, and which have bytes.
    private mutating func readFiles(_ cursor: inout SevenZipCursor, limits: ArchiveReaderLimits) throws {
        let count = try cursor.count(atMost: limits.members)
        var names: [String] = []
        var isEmptyStream = [Bool](repeating: false, count: count)
        // How many members have no bytes, counted when they are marked.
        var emptyCount = 0
        var isEmptyFile: [Bool] = []
        var isAnti: [Bool] = []
        var attributes = [UInt32?](repeating: nil, count: count)
        while true {
            let id = try cursor.number()
            if id == SevenZipProperty.end { break }
            let size = try cursor.number()
            guard size <= UInt64(cursor.remaining) else { throw SevenZipError.damaged(.header) }
            let end = cursor.index + Int(size)
            switch id {
            case SevenZipProperty.emptyStream:
                isEmptyStream = try cursor.bits(count)
                emptyCount = isEmptyStream.reduce(0) { $0 + ($1 ? 1 : 0) }
            case SevenZipProperty.emptyFile:
                isEmptyFile = try cursor.bits(emptyCount)
            case SevenZipProperty.anti:
                isAnti = try cursor.bits(emptyCount)
            case SevenZipProperty.names:
                guard try cursor.byte() == 0 else { throw SevenZipError.unsupported(.coderLayout) }
                names = try Self.names(in: try cursor.take(end - cursor.index), count: count)
            case SevenZipProperty.attributes:
                let isDefined = try cursor.bitsOrAllSet(count)
                guard try cursor.byte() == 0 else { throw SevenZipError.unsupported(.coderLayout) }
                attributes = try isDefined.map { try $0 ? UInt32(truncatingIfNeeded: cursor.littleEndian(4)) : nil }
            default:
                // Times, start positions, and padding are not needed.
                break
            }
            try cursor.move(toEndAt: end)
        }
        guard names.count == count else { throw SevenZipError.damaged(.header) }

        // The members with bytes take the folders' files in order.
        let places: [(folder: Int, substream: Int)] = (streams?.substreams ?? []).enumerated().flatMap { folder, files in
            files.indices.map { (folder, $0) }
        }
        var nextPlace = 0
        var emptyIndex = 0
        // The bytes of the folder in hand that its files so far hold.
        var folderOffset: Int64 = 0
        for index in 0..<count {
            var member = SevenZipMember(name: names[index])
            if let attribute = attributes[index] {
                // The high half holds Unix's mode when bit 15 is set.
                let mode = attribute & 0x8000 != 0 ? (attribute >> 16) & 0xF000 : 0
                member.isLink = mode == 0xA000
                member.isDirectory = attribute & 0x10 != 0 || mode == 0x4000
            }
            if isEmptyStream[index] {
                defer { emptyIndex += 1 }
                // A deletion kept by an update archive is no member.
                if isAnti.indices.contains(emptyIndex), isAnti[emptyIndex] { continue }
                let isFile = isEmptyFile.indices.contains(emptyIndex) && isEmptyFile[emptyIndex]
                member.isDirectory = !isFile && !member.isLink
            } else {
                guard nextPlace < places.count, let streams else { throw SevenZipError.damaged(.header) }
                let place = places[nextPlace]
                nextPlace += 1
                let file = streams.substreams[place.folder][place.substream]
                if place.substream == 0 { folderOffset = 0 }
                member.folder = place.folder
                member.substream = place.substream
                member.offsetInFolder = folderOffset
                // The sizes of one folder's files sum to its own size, which fits.
                folderOffset += file.size
                member.size = file.size
                // A link's stream is a path: one longer than any path is a
                // stream no budget would count (`SevenZipLimits.linkTarget`).
                guard !member.isLink || file.size <= SevenZipLimits.linkTarget else { throw SevenZipError.tooLarge(.member) }
                member.checksum = file.checksum
                member.isEncrypted = streams.folders[place.folder].isEncrypted
                member.isDirectory = false
            }
            members.append(member)
        }
    }

    /// The `count` names in `bytes`: UTF-16LE, each ended by a zero unit.
    private static func names(in bytes: ArraySlice<UInt8>, count: Int) throws -> [String] {
        var names: [String] = []
        names.reserveCapacity(count)
        var units: [UInt16] = []
        var index = bytes.startIndex
        while index + 1 < bytes.endIndex, names.count < count {
            let unit = UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
            index += 2
            if unit == 0 {
                // Windows' separator becomes the one every reader here uses.
                names.append(String(decoding: units, as: UTF16.self).replacingOccurrences(of: "\\", with: "/"))
                units.removeAll(keepingCapacity: true)
            } else {
                units.append(unit)
            }
        }
        guard names.count == count else { throw SevenZipError.damaged(.header) }
        return names
    }
}
