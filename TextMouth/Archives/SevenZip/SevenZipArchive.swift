// 7z reading (FMT60), written for TextMouth from 7-Zip's LZMA SDK (Igor
// Pavlov, public domain): DOC/7zFormat.txt for the container, C/7zArcIn.c
// and C/7zDec.c for how an archive is opened and a folder decoded, and
// DOC/Methods.txt for the method IDs. 7zAES's key (SHA-256 over the salt,
// the password, and a counter, 2^NumCyclesPower times) is as 7zFormat.txt
// and Methods.txt name it; the hash and the cipher are CommonCrypto's.

import CommonCrypto
import Foundation
import TextMouthBase

/// A 7z archive: its members, listed from its header when it is opened, and
/// their bytes, unpacked on request.
///
/// Opening reads the header and none of the data. A member is then unpacked
/// by its index; the members of one folder (a "solid block") are packed as
/// one stream, so unpacking them in order costs one pass, and any other
/// order unpacks from the folder's start again.
package final class SevenZipArchive {
    /// The six bytes every 7z archive starts with.
    package static let signature: [UInt8] = [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]
    /// The size of the signature header, which every offset counts from.
    private static let signatureHeaderSize: Int64 = 32

    /// The members, in the archive's order.
    package let members: [SevenZipMember]
    /// Whether the archive's header is encrypted, so that even its names
    /// need the password.
    package let headersAreEncrypted: Bool

    /// The archive's file.
    private let volume: any ArchiveVolume
    /// The streams the members' bytes are unpacked from.
    private let streams: SevenZipStreamsInfo
    /// The offset in the file of each packed stream.
    private let packedOffsets: [Int64]
    private let keys: SevenZipKeys
    private let limits: ArchiveReaderLimits
    /// The folder being unpacked, the index of its next file, and where
    /// its bytes come from.
    private var open: (folder: Int, next: Int, reader: SevenZipFolderReader)?
    /// For each folder that stopped unpacking, the first file that cannot
    /// be read and why: the files after it in the folder cannot be either,
    /// and are refused without unpacking the folder again.
    private var failures: [Int: (substream: Int, error: SevenZipError)] = [:]

    // MARK: - Opening

    /// Opens the archive in the file at `url`, and lists it.
    package convenience init(fileAt url: URL, password: String? = nil, limits: ArchiveReaderLimits = .standard) throws {
        try self.init(volume: Self.reading { try ArchiveFileVolume(url: url) }, password: password, limits: limits)
    }

    /// Opens the archive in `volume`, and lists it.
    ///
    /// - Throws: `notSevenZip` for a file with no signature;
    ///   `passwordRequired` or `wrongPasswordOrDamaged` for an encrypted
    ///   header; `damaged`, `truncated`, `unsupported`, or `tooLarge` for a
    ///   header that does not hold together.
    package init(volume: any ArchiveVolume, password: String? = nil, limits: ArchiveReaderLimits = .standard) throws {
        self.volume = volume
        self.limits = limits
        keys = SevenZipKeys(password: password)

        let start = try Self.reading { try volume.bytes(at: 0, count: Int(Self.signatureHeaderSize)) }
        guard start.starts(with: Self.signature) else { throw SevenZipError.notSevenZip }
        guard start.count == Int(Self.signatureHeaderSize) else { throw SevenZipError.truncated }
        guard start[6] == 0 else { throw SevenZipError.unsupported(.formatVersion) }
        guard ArchiveCRC32.checksum(start[12...]) == start.littleEndianWord32(at: 8) else {
            throw SevenZipError.damaged(.signatureHeader)
        }
        var fields = SevenZipCursor(Array(start[12...]))
        let headerOffset = try fields.littleEndian(8)
        let headerSize = try fields.littleEndian(8)
        let headerChecksum = UInt32(truncatingIfNeeded: try fields.littleEndian(4))

        var listing: SevenZipListing?
        var wasEncrypted = false
        // An archive with no members has no header at all.
        if headerSize > 0 {
            guard headerSize <= UInt64(SevenZipLimits.header) else { throw SevenZipError.tooLarge(.header) }
            guard let offset = Int64(exactly: headerOffset), offset <= volume.byteCount - Self.signatureHeaderSize - Int64(headerSize)
            else { throw SevenZipError.truncated }
            var header = try Self.reading { try volume.bytes(at: Self.signatureHeaderSize + offset, count: Int(headerSize)) }
            guard header.count == Int(headerSize) else { throw SevenZipError.truncated }
            guard ArchiveCRC32.checksum(header[...]) == headerChecksum else { throw SevenZipError.damaged(.header) }
            // A header may be packed, and encrypted, as a folder of its own.
            for _ in 0...SevenZipLimits.headerNesting {
                var cursor = SevenZipCursor(header)
                let id = try cursor.number()
                if id == SevenZipProperty.header {
                    listing = try SevenZipListing(from: &cursor, limits: limits)
                    break
                }
                guard id == SevenZipProperty.encodedHeader else { throw SevenZipError.damaged(.header) }
                let packed = try SevenZipStreamsInfo(from: &cursor, limits: limits)
                let isEncrypted = packed.folders.first?.isEncrypted ?? false
                wasEncrypted = wasEncrypted || isEncrypted
                do {
                    header = try Self.unpackedHeader(packed, in: volume, keys: keys, limits: limits)
                } catch let error as SevenZipError where isEncrypted {
                    throw Self.judged(error)
                }
            }
            guard listing != nil else { throw SevenZipError.damaged(.header) }
        }
        members = listing?.members ?? []
        streams = listing?.streams ?? SevenZipStreamsInfo()
        packedOffsets = try Self.packedOffsets(of: streams)
        headersAreEncrypted = wasEncrypted
    }

    /// Only wrap the file's own reads, never the consumer's writes. A
    /// short read returns fewer bytes and the caller reports truncation.
    static func reading<Value>(_ body: () throws -> Value) throws -> Value {
        do {
            return try body()
        } catch where error is CocoaError || error is POSIXError {
            throw SevenZipError.readFailed(error as NSError)
        }
    }

    /// The offset in the file of each packed stream of `streams`.
    /// - Throws: `damaged(.header)` for offsets no file could have.
    private static func packedOffsets(of streams: SevenZipStreamsInfo) throws -> [Int64] {
        var offsets: [Int64] = []
        offsets.reserveCapacity(streams.packedSizes.count)
        var next = signatureHeaderSize.addingReportingOverflow(streams.packPosition)
        for size in streams.packedSizes {
            guard !next.overflow, size >= 0, next.partialValue >= 0 else { throw SevenZipError.damaged(.header) }
            offsets.append(next.partialValue)
            next = next.partialValue.addingReportingOverflow(size)
        }
        guard !next.overflow else { throw SevenZipError.damaged(.header) }
        return offsets
    }

    /// The header that `packed` unpacks to: the whole output of its one
    /// folder, checked against its CRC32.
    private static func unpackedHeader(
        _ packed: SevenZipStreamsInfo, in volume: any ArchiveVolume, keys: SevenZipKeys, limits: ArchiveReaderLimits
    ) throws -> [UInt8] {
        guard let folder = packed.folders.first else { throw SevenZipError.damaged(.header) }
        guard folder.unpackedSize <= SevenZipLimits.header else { throw SevenZipError.tooLarge(.header) }
        let reader = try SevenZipFolderReader(
            folder: folder, packedSizes: packed.packedSizes, packedOffsets: try packedOffsets(of: packed),
            volume: volume, keys: keys, limits: limits)
        var header: [UInt8] = []
        header.reserveCapacity(Int(folder.unpackedSize))
        while header.count < Int(folder.unpackedSize) {
            header += try reader.read(upTo: folder.unpackedSize - Int64(header.count))
        }
        if let expected = folder.checksum, ArchiveCRC32.checksum(header[...]) != expected { throw SevenZipError.checksumMismatch }
        return header
    }

    /// `error`, met while reading encrypted bytes: damage is as likely a
    /// wrong password, and 7z holds nothing that tells the two apart.
    private static func judged(_ error: SevenZipError) -> SevenZipError {
        switch error {
        case .damaged, .truncated, .checksumMismatch:
            return .wrongPasswordOrDamaged
        default:
            return error
        }
    }

    // MARK: - Unpacking

    /// Unpacks the member at `index`, passing its bytes to `sink` in order,
    /// a piece at a time, and checks them against the archive's CRC32 once
    /// all are passed on. A caller that keeps the pieces must discard them
    /// when this throws: a member that fails its check is never shown in
    /// part.
    ///
    /// - Parameter limit: the most bytes the member may hold.
    /// - Throws: `checksumMismatch`; `passwordRequired`;
    ///   `wrongPasswordOrDamaged` for an encrypted member that does not
    ///   unpack soundly when the header was not encrypted too;
    ///   `unsupported`, `tooLarge`, `truncated`, or `damaged` otherwise;
    ///   and whatever `sink` throws.
    package func unpack(memberAt index: Int, limit: Int64 = .max, sink: (ArraySlice<UInt8>) throws -> Void) throws {
        guard members.indices.contains(index), !members[index].isDirectory else { throw SevenZipError.damaged(.header) }
        let member = members[index]
        // An empty file has no bytes and no folder.
        guard let folder = member.folder else { return }
        guard member.size <= limit else { throw SevenZipError.tooLarge(.member) }
        if let failure = failures[folder], member.substream >= failure.substream { throw failure.error }
        // Whether the failure, if any, is the archive's and not the sink's.
        var isReading = true
        do {
            if open?.folder != folder || (open?.next ?? 0) > member.substream {
                open = nil
                open = (folder, 0, try makeReader(forFolder: folder))
            }
            guard let reader = open?.reader, let files = streams.substreams.indices.contains(folder) ? streams.substreams[folder] : nil,
                  files.indices.contains(member.substream) else { throw SevenZipError.damaged(.header) }
            // The files before it in the folder are unpacked and dropped.
            while let next = open?.next, next < member.substream {
                var left = files[next].size
                // Nothing takes these bytes, so nothing else would ask
                // whether the import was cancelled while they are decoded.
                while left > 0 {
                    try ImportCancellation.throwIfCancelled()
                    left -= Int64(try reader.read(upTo: left).count)
                }
                open?.next = next + 1
            }
            var checksum = ArchiveCRC32()
            var left = member.size
            while left > 0 {
                let piece = try reader.read(upTo: left)
                left -= Int64(piece.count)
                checksum.update(piece[...])
                isReading = false
                try sink(piece[...])
                isReading = true
            }
            open?.next = member.substream + 1
            if let expected = member.checksum, checksum.value != expected { throw SevenZipError.checksumMismatch }
        } catch let error as SevenZipError where isReading {
            // With nothing to vouch for the password, it is judged by what
            // it opens.
            let refusal = member.isEncrypted && !headersAreEncrypted ? Self.judged(error) : error
            // A failed checksum leaves the folder's stream in step; any
            // other failure ends it for this file and those after it.
            if error != .checksumMismatch {
                // The file being read when it stopped: the first, when the
                // folder could not be opened at all.
                failures[folder] = (min(open?.next ?? 0, member.substream), refusal)
                open = nil
            }
            throw refusal
        } catch {
            // The sink stopped partway through the file: the folder starts
            // again next time.
            open = nil
            throw error
        }
    }

    /// A reader of the output of the folder at `index`, from its start.
    private func makeReader(forFolder index: Int) throws -> SevenZipFolderReader {
        guard streams.folders.indices.contains(index) else { throw SevenZipError.damaged(.header) }
        return try SevenZipFolderReader(
            folder: streams.folders[index], packedSizes: streams.packedSizes, packedOffsets: packedOffsets,
            volume: volume, keys: keys, limits: limits)
    }
}

// MARK: - A folder's output

/// Reads one folder's output from its start: the coders chained as the
/// folder binds them, each a stage that pulls from the ones before it.
package final class SevenZipFolderReader {
    /// The folder's last stage.
    private let stream: any SevenZipStream
    /// A piece read and not yet all passed on, and how much of it was.
    private var piece: [UInt8] = []
    private var used = 0

    /// The method IDs this reader decodes (DOC/Methods.txt).
    private enum Method {
        static let copy: UInt64 = 0x00
        static let delta: UInt64 = 0x03
        static let lzma2: UInt64 = 0x21
        static let lzma: UInt64 = 0x03_0101
        static let ppmd: UInt64 = 0x03_0401
        static let deflate: UInt64 = 0x04_0108
        static let bzip2: UInt64 = 0x04_0202
        /// Zstandard, among the external codecs (FMT62).
        static let zstandard: UInt64 = 0x04F7_1101
        static let bcj2: UInt64 = 0x0303_011B
        /// BCJ, ARM, and ARM64, each under its old ID and its new one.
        static let x86: Set<UInt64> = [0x0303_0103, 0x04]
        static let arm: Set<UInt64> = [0x0303_0501, 0x07]
        static let arm64: Set<UInt64> = [0x0A]
    }

    /// The names of methods this reader does not decode, for the refusal.
    /// Each is the method's own name, the same in every language.
    private static let unreadMethods: [UInt64: String] = [
        0x04_0109: "Deflate64", 0x04_0101: "Shrink", 0x04_0106: "Implode", // l10n: no
        0x04F7_1102: "Brotli", 0x04F7_1104: "LZ4", 0x04F7_1105: "LZ5", 0x04F7_1106: "Lizard", // l10n: no
        0x05: "PowerPC BCJ", 0x0303_0205: "PowerPC BCJ", 0x06: "IA-64 BCJ", 0x0303_0401: "IA-64 BCJ", // l10n: no
        0x08: "ARM Thumb BCJ", 0x0303_0701: "ARM Thumb BCJ", 0x09: "SPARC BCJ", 0x0303_0805: "SPARC BCJ", // l10n: no
        0x0B: "RISC-V BCJ", 0x02_0302: "Swap2", 0x02_0304: "Swap4", // l10n: no
    ]

    /// Chains the coders of `folder` over its packed streams.
    /// - Throws: `passwordRequired` for an encrypted folder with no
    ///   password; `unsupported(.method)` naming a method with no decoder
    ///   here; `tooLarge(.dictionary)` for coders whose memory together
    ///   passes `limits.memory`; `damaged` for coders bound in a
    ///   ring, or properties no stream has.
    package init(
        folder: SevenZipFolder, packedSizes: [Int64], packedOffsets: [Int64], volume: any ArchiveVolume,
        keys: SevenZipKeys, limits: ArchiveReaderLimits
    ) throws {
        // The first input stream of each coder, counted across the folder.
        var firstInputs: [Int] = []
        var inputCount = 0
        for coder in folder.coders {
            firstInputs.append(inputCount)
            inputCount += coder.inputCount
        }
        var isChained = [Bool](repeating: false, count: folder.coders.count)
        // One cap for the folder's whole chain: BCJ2's three LZMA coders, or
        // eight coders in a row, hold no more between them than one may alone.
        var memoryLeft = limits.memory

        /// `stage`, its memory taken from what the folder has left; its
        /// coder refused more than that already.
        func reserving(_ stage: any SevenZipMemoryHolder) -> any SevenZipStream {
            memoryLeft -= stage.reservedMemory
            return stage
        }

        /// The stage that input stream `input` reads: a coder's output, or
        /// a packed stream.
        func source(ofInput input: Int) throws -> any SevenZipStream {
            if let coder = folder.inputSources[input] { return try output(ofCoder: coder) }
            guard let place = folder.packedInputs.firstIndex(of: input),
                  packedSizes.indices.contains(folder.firstPackedStream + place) else { throw SevenZipError.damaged(.folder) }
            let index = folder.firstPackedStream + place
            return SevenZipPackStream(volume: volume, offset: packedOffsets[index], size: packedSizes[index])
        }

        /// The stage that is the output of the coder at `index`. The header
        /// reader binds each output once, so no folder it read chains a
        /// coder twice; the check keeps a folder made any other way from
        /// chaining without end.
        func output(ofCoder index: Int) throws -> any SevenZipStream {
            guard !isChained[index] else { throw SevenZipError.damaged(.folder) }
            isChained[index] = true
            let coder = folder.coders[index]
            let size = folder.unpackedSizes[index]
            let first = firstInputs[index]
            if coder.method == Method.bcj2 {
                guard coder.inputCount == 4 else { throw SevenZipError.damaged(.folder) }
                return SevenZipBCJ2Stream(
                    main: try source(ofInput: first), calls: try source(ofInput: first + 1),
                    jumps: try source(ofInput: first + 2), bits: try source(ofInput: first + 3), unpackedSize: size)
            }
            guard coder.inputCount == 1 else { throw SevenZipError.unsupported(.coderLayout) }
            let input = try source(ofInput: first)
            let properties = coder.properties
            switch coder.method {
            case Method.copy:
                return input
            case Method.lzma:
                return try reserving(LZMAStream(source: input, properties: properties, unpackedSize: size, memoryLimit: memoryLeft))
            case Method.lzma2:
                return try reserving(LZMA2Stream(source: input, properties: properties, unpackedSize: size, memoryLimit: memoryLeft))
            case Method.ppmd:
                return try reserving(SevenZipPPMdStream(source: input, properties: properties, unpackedSize: size, memoryLimit: memoryLeft))
            case Method.deflate:
                return try SevenZipLibraryStream<SevenZipInflater>(source: input)
            case Method.bzip2:
                return try SevenZipLibraryStream<SevenZipBZip2Decoder>(source: input)
            case Method.zstandard:
                return reserving(SevenZipZstdStream(source: input, unpackedSize: size, memoryLimit: memoryLeft))
            case Method.delta:
                return SevenZipFilterStream(source: input, filter: SevenZipDeltaFilter(property: properties.first ?? 0))
            case SevenZipFolder.aesMethod:
                let cipher = try keys.cipher(forProperties: properties)
                return SevenZipAESStream(source: input, key: cipher.key, iv: cipher.iv)
            case let method where Method.x86.contains(method):
                return SevenZipFilterStream(source: input, filter: SevenZipX86Filter())
            case let method where Method.arm.contains(method):
                return SevenZipFilterStream(source: input, filter: SevenZipARMFilter())
            case let method where Method.arm64.contains(method):
                // Four bytes of properties, when present, place the stream's first byte.
                let start = properties.count >= 4 ? properties.littleEndianWord32(at: 0) : 0
                return SevenZipFilterStream(source: input, filter: SevenZipARM64Filter(start: start))
            default:
                let name = Self.unreadMethods[coder.method] ?? String(coder.method, radix: 16, uppercase: true)
                throw SevenZipError.unsupported(.method(name))
            }
        }

        guard folder.unpackedSizes.count == folder.coders.count, folder.inputSources.count == inputCount,
              folder.coders.indices.contains(folder.mainCoder) else { throw SevenZipError.damaged(.folder) }
        stream = try output(ofCoder: folder.mainCoder)
    }

    /// The folder's next bytes, `limit` at most and one at least.
    /// - Throws: `truncated` when the folder's output ends first.
    package func read(upTo limit: Int64) throws -> ArraySlice<UInt8> {
        if used == piece.count {
            piece = try stream.read()
            used = 0
            guard !piece.isEmpty else { throw SevenZipError.truncated }
        }
        let count = Int(min(Int64(piece.count - used), max(limit, 1)))
        defer { used += count }
        return piece[used..<(used + count)]
    }
}

// MARK: - Keys

/// The keys of one archive, derived from its password and kept by salt and
/// cost, so a derivation of half a million hash rounds runs once for each
/// and not once for each folder.
package final class SevenZipKeys {
    /// The highest NumCyclesPower accepted: 2^24 rounds; 7-Zip writes 19.
    package static let maxCyclesPower = 24
    /// The power that means no hashing at all: the key is the salt and the
    /// password themselves.
    private static let unhashedPower = 0x3F
    /// The most hash rounds one archive's keys may cost in all: four keys at
    /// the highest power, or 128 at 7-Zip's own. A hostile archive that
    /// names a new salt for each of many folders is refused here instead of
    /// hashing for hours.
    package static let standardRoundBudget = ArchiveKeyBudget.standardRounds

    /// The password as 7z hashes it, in UTF-16LE; nil when none was given.
    private var password: Secret?
    /// Keys by cost and salt.
    private var cache: [[UInt8]: [UInt8]] = [:]
    /// The rounds this archive's keys may still cost.
    private let budget: ArchiveKeyBudget

    /// The keys for `password`, which may cost `roundBudget` hash rounds in
    /// all (tests give a small one).
    package init(password: String?, roundBudget: Int64 = SevenZipKeys.standardRoundBudget) {
        self.password = password.map { Secret(bytes: PasswordEncoding.utf16LittleEndian($0)) }
        budget = ArchiveKeyBudget.forAttempt(rounds: roundBudget)
    }

    deinit { wipe() }

    /// Overwrite the reader's own UTF-16 bytes and cached keys. Copies
    /// held elsewhere have their own lifetime, as for `RARKeys`.
    func wipe() {
        password?.wipe()
        password = nil
        while var (_, key) = cache.popFirst() { RARKeys.wipe(&key) }
    }

    /// The key and IV that 7zAES's `properties` name: the cost, and the
    /// sizes of the salt and the IV, then the two.
    /// - Throws: `passwordRequired` with no password;
    ///   `damaged(.coderProperties)`; `tooLarge(.keyDerivations)` for a cost
    ///   over the cap, or more hashing than one archive may ask for.
    package func cipher(forProperties properties: [UInt8]) throws -> (key: [UInt8], iv: [UInt8]) {
        guard let password = password?.bytes else { throw SevenZipError.passwordRequired }
        guard let first = properties.first else { throw SevenZipError.damaged(.coderProperties) }
        let power = Int(first & 0x3F)
        var salt: ArraySlice<UInt8> = []
        var iv = [UInt8](repeating: 0, count: RARCrypto.blockSize)
        if first & 0xC0 != 0 {
            guard properties.count >= 2 else { throw SevenZipError.damaged(.coderProperties) }
            let saltSize = Int(first >> 7) + Int(properties[1] >> 4)
            let ivSize = Int((first >> 6) & 1) + Int(properties[1] & 0x0F)
            guard properties.count >= 2 + saltSize + ivSize, ivSize <= iv.count else {
                throw SevenZipError.damaged(.coderProperties)
            }
            salt = properties[2..<(2 + saltSize)]
            iv.replaceSubrange(0..<ivSize, with: properties[(2 + saltSize)..<(2 + saltSize + ivSize)])
        }
        let name = [first & 0x3F] + salt
        if let key = cache[name] { return (key, iv) }
        let key: [UInt8]
        if power == Self.unhashedPower {
            key = Array((salt + password + [UInt8](repeating: 0, count: kCCKeySizeAES256)).prefix(kCCKeySizeAES256))
        } else {
            guard power <= Self.maxCyclesPower, budget.spend(1 << power) else {
                throw SevenZipError.tooLarge(.keyDerivations)
            }
            key = Self.hashedKey(salt: Array(salt), password: password, rounds: 1 << power)
        }
        cache[name] = key
        return (key, iv)
    }

    /// SHA-256 over `rounds` repetitions of the salt, the password, and an
    /// 8-byte counter of the repetitions so far.
    private static func hashedKey(salt: [UInt8], password: [UInt8], rounds: Int) -> [UInt8] {
        var unit = salt + password + [UInt8](repeating: 0, count: 8)
        defer { RARKeys.wipe(&unit) }
        // Many repetitions are hashed in one call, about a megabyte at a time.
        let batch = max(1, min(rounds, (1 << 20) / unit.count))
        var buffer = [UInt8]()
        buffer.reserveCapacity(batch * unit.count)
        for _ in 0..<batch { buffer += unit }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        var counter: UInt64 = 0
        var done = 0
        while done < rounds {
            let count = min(batch, rounds - done)
            for repetition in 0..<count {
                let place = repetition * unit.count + unit.count - 8
                for byte in 0..<8 { buffer[place + byte] = UInt8(truncatingIfNeeded: counter >> UInt64(8 * byte)) }
                counter += 1
            }
            CC_SHA256_Update(&context, buffer, CC_LONG(count * unit.count))
            done += count
        }
        var key = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&key, &context)
        RARKeys.wipe(&buffer)
        return key
    }
}
