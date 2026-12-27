// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): bufio.go's `findSig`,
// volume.go's walk from volume to volume, and reader.go's
// `packedFileReader` (`nextFile`, `nextBlock`, `newArchiveFileFrom`).

import Foundation
import TextMouthBase

/// What a RAR reader refuses to hold or to list. Every figure is checked
/// before anything of that size is allocated.
package struct ArchiveReaderLimits: Equatable, Sendable {
    /// The largest dictionary window, and the most packed bytes of one
    /// compressed member held in memory by a decoder that reads its member
    /// whole (RAR 1.5 to 4); RAR 5's decoder and stored members stream.
    package var memory: Int64
    /// The most members an archive may list.
    package var members: Int
    /// The most volumes an archive may span.
    package var volumes: Int
    /// The most bytes the names an archive lists may hold together, UTF-8
    /// (`largestNames`); tests give less.
    package var names = ArchiveReaderLimits.largestNames

    /// The most bytes of names every reader keeps: 32 MB, which 100,000
    /// members of 335 bytes each fill. A name may be as long as a header (2
    /// MB in a RAR archive or a tar archive's extended header), so without
    /// this an archive's listing could hold as much memory as its file has
    /// bytes, or, where headers are compressed, far more.
    package static let largestNames = 1 << 25

    /// The limits every reader uses: 1 GB of window on the Mac and 256 MB
    /// on the iPhone, 100,000 members, 1,000 volumes, 32 MB of names.
    package static let standard: ArchiveReaderLimits = {
        #if os(iOS)
        let memory: Int64 = 256 << 20
        #else
        let memory: Int64 = 1 << 30
        #endif
        return ArchiveReaderLimits(memory: memory, members: 100_000, volumes: 1_000)
    }()
}

/// Gives an archive its volumes, one at a time, as its headers ask for them.
package protocol RARVolumeProvider {
    /// The volume at `index` (0 for the first), or nil when it is not there.
    /// - Parameter oldNames: whether the first volume says the others are
    ///   named `.r00`, `.r01`, and so on.
    func volume(at index: Int, oldNames: Bool) throws -> (any ArchiveVolume)?
}

/// Volumes held in memory or opened already, in order.
package struct RARVolumeList: RARVolumeProvider {
    /// The volumes, first to last.
    package let volumes: [any ArchiveVolume]

    package func volume(at index: Int, oldNames: Bool) -> (any ArchiveVolume)? {
        volumes.indices.contains(index) ? volumes[index] : nil
    }
}

/// A RAR archive: its members, listed from its headers when it is opened,
/// and their bytes, unpacked on request.
///
/// Opening reads every volume's headers and none of the data. A member is
/// then unpacked by its index; the members of a solid archive depend on the
/// ones before them, so unpacking them in order costs one pass, and any
/// other order unpacks from the start of the run again.
package final class RARArchive {
    /// The archive formats this reader lists.
    package enum Format: Equatable {
        /// RAR 1.5 to 4.
        case rar4
        /// RAR 5 and 7.
        case rar5

        /// Reuse one reader for the set. RAR 4 tracks whether a first
        /// volume has already appeared.
        func reader(keys: RARKeys) -> any RARHeaderReader {
            self == .rar4 ? RARHeaders4(keys: keys) : RARHeaders5(keys: keys)
        }
    }

    /// The marker every RAR archive since 1.5 starts with; a seventh byte
    /// of 0 follows in RAR 1.5 to 4, and the bytes 1 and 0 in RAR 5.
    package static let signature: [UInt8] = Array("Rar!".utf8) + [0x1A, 0x07] // l10n: no (a file's signature)
    /// The marker of the format before RAR 1.5, which is not read.
    private static let oldSignature: [UInt8] = Array("RE~^".utf8) // l10n: no (a file's signature)
    /// How far into a file the signature is looked for, past a
    /// self-extracting program (rardecode's `maxSfxSize`).
    package static let signatureSearchLimit = 0x10_0000
    /// How many bytes of a stored member are read and passed on at a time.
    private static let chunkSize = 1 << 20

    /// The archive's format.
    package let format: Format
    /// Whether the archive is solid.
    package let isSolid: Bool
    /// Whether the archive's headers are encrypted, so that even its names
    /// need the password.
    package let headersAreEncrypted: Bool
    /// The members, in the archive's order.
    package let members: [RARMember]

    /// The volumes the members' data lies in.
    private let volumes: [any ArchiveVolume]
    /// The files of the volumes after the first: only those the archive's
    /// headers were read from.
    package var laterFiles: [URL] { laterFileVolumes.map(\.url) }
    package var laterFileStamps: [URL: OriginalFileStamp] {
        Dictionary(laterFileVolumes.compactMap { volume in volume.stamp.map { (volume.url, $0) } }, uniquingKeysWith: { first, _ in first })
    }
    /// The volumes after the first that are files.
    private var laterFileVolumes: [ArchiveFileVolume] { volumes.dropFirst().compactMap { $0 as? ArchiveFileVolume } }
    /// The archive's keys.
    private let keys: RARKeys
    /// The limits this archive is read within.
    private let limits: ArchiveReaderLimits
    /// The unpacker of the solid run, or the member, unpacked last, and the
    /// index of the member it can go on with.
    private var unpacking: (unpacker: RARUnpacker, next: Int)?
    /// The solid run that stopped decoding, if one has: the member that
    /// starts it, the member it stopped in, and why. The run's members
    /// after that one continue from bytes that never decoded, so each is
    /// refused at once with the same error: without this record each would
    /// decode the run again from its start to the same failure, a run's
    /// work for every member after it.
    private var failedRun: (start: Int, member: Int, error: RARError)?
    /// The machine commands the filter programs of all its members may
    /// run, which every unpacker it makes shares: were each member to start
    /// with a run of its own, an archive of thousands of members of a byte
    /// each could run thousands of runs.
    private let programBudget = RARVMBudget()
    /// How many commands that is, for the tests.
    package var programCommandsLeft: Int { programBudget.commandsLeft }

    // MARK: - Opening

    /// Opens the archive whose volumes `provider` gives, and lists it.
    ///
    /// - Throws: `notRAR` for a first volume with no signature;
    ///   `passwordRequired`, `wrongPassword`, or `wrongPasswordOrDamaged`
    ///   for encrypted headers; `missingVolume` when the headers ask for a
    ///   volume that is not there, or the first volume given is a later one;
    ///   `damaged`, `truncated`, or `tooLarge` for headers that do not hold
    ///   together.
    package init(volumes provider: any RARVolumeProvider, password: String? = nil, limits: ArchiveReaderLimits = .standard) throws {
        keys = RARKeys(password: password)
        self.limits = limits
        guard let first = try provider.volume(at: 0, oldNames: false) else { throw RARError.notRAR }
        let (format, start) = try Self.findSignature(in: first)
        var reader = format.reader(keys: keys)

        var volumes: [any ArchiveVolume] = []
        var members: [RARMember] = []
        // The bytes of every member's name listed so far.
        var nameBytes = 0
        var blockCount = 0
        // Whether the last member listed still waits for blocks.
        var memberIsOpen = false
        // Whether the first volume's headers are encrypted.
        var headersWereEncrypted = false
        var next: (volume: any ArchiveVolume, start: Int64)? = (first, start)
        while let (volume, start) = next {
            next = nil
            let index = volumes.count
            volumes.append(volume)
            var cursor = RARVolumeCursor(volume: volume, offset: start)
            // A volume that numbers itself must stand where it says.
            if let number = try reader.openVolume(&cursor), number != index { throw RARError.missingVolume }
            // Encrypted headers hide a set's names, so the set is trusted as
            // one: a volume with plain headers among them is refused.
            guard index == 0 || reader.headersAreEncrypted == headersWereEncrypted else {
                throw RARError.damaged(.fileBlocks)
            }
            headersWereEncrypted = reader.headersAreEncrypted

            // Whether another volume must follow, or (nil) the archive is done.
            var needsNext: Bool? = nil
            blocks: while true {
                switch try reader.nextBlock(&cursor) {
                case .file(let block):
                    let data = RARDataBlock(volume: index, offset: cursor.offset, size: block.dataSize)
                    try cursor.skip(block.dataSize)
                    blockCount += 1
                    guard members.count < limits.members, blockCount < 4 * limits.members else {
                        throw RARError.tooLarge(.count)
                    }
                    if block.isFirst {
                        guard !memberIsOpen else { throw RARError.damaged(.fileBlocks) }
                        // Refused before the name is kept: no name is longer
                        // than a header, so the sum cannot overflow.
                        nameBytes += block.member.name.utf8.count
                        guard nameBytes <= limits.names else { throw RARError.tooLarge(.names) }
                        members.append(block.member)
                    } else {
                        // A first volume that opens inside a member is a later volume.
                        guard memberIsOpen else {
                            throw members.isEmpty && index == 0 ? RARError.missingVolume : RARError.damaged(.fileBlocks)
                        }
                        // The flags make the chain, not the name: RAR itself
                        // unpacks a member whose later block is named otherwise.
                        // RAR 5 states the encryption in every block, and a
                        // block that changes it is refused.
                        guard format == .rar4 || (members.last?.encryption == nil) == (block.member.encryption == nil) else {
                            throw RARError.damaged(.fileBlocks)
                        }
                    }
                    Self.add(data, of: block, to: &members[members.count - 1])
                    memberIsOpen = !block.isLast
                case .end(let more):
                    if more || memberIsOpen { needsNext = true }
                    break blocks
                case .endOfData:
                    // No end block: another volume follows if one is there,
                    // and must when a member is still open.
                    needsNext = memberIsOpen
                    break blocks
                }
            }
            // A missing end block or an unfinished member in a single
            // archive gives no reason to open the book next to it. The
            // final check below still refuses an unfinished member.
            guard let needsNext, reader.isMultiVolume else { break }
            guard volumes.count < limits.volumes else { throw RARError.tooLarge(.count) }
            // Its headers are read: the volume is opened again for its data.
            volume.releaseHandle()
            if let following = try provider.volume(at: volumes.count, oldNames: reader.usesOldVolumeNames) {
                let (followingFormat, followingStart) = try Self.findSignature(in: following)
                guard followingFormat == format else { throw RARError.damaged(.header) }
                next = (following, followingStart)
            } else if needsNext {
                throw RARError.missingVolume
            }
        }
        guard !memberIsOpen else { throw RARError.missingVolume }

        self.format = format
        isSolid = reader.isSolid
        headersAreEncrypted = reader.headersAreEncrypted
        self.members = members
        self.volumes = volumes
    }

    /// Adds one block's data to its member, and takes from a member's last
    /// block the checksum of the whole (each earlier block of a member split
    /// across volumes records only its own part) and, in RAR 5, the MAC flag.
    private static func add(_ data: RARDataBlock, of block: RARFileBlock, to member: inout RARMember) {
        member.blocks.append(data)
        guard block.isLast, !block.isFirst else { return }
        member.checksum = block.member.checksum
        if case .rar5(let salt, let exponent, let iv, let check, _)? = member.encryption,
           case .rar5(_, _, _, _, let masksChecksum)? = block.member.encryption {
            member.encryption = .rar5(salt: salt, exponent: exponent, iv: iv, check: check, masksChecksum: masksChecksum)
        }
    }

    /// Finds the signature in `volume` (rardecode's `findSig`): at its
    /// start, or within `signatureSearchLimit` bytes for a self-extracting
    /// archive.
    /// - Returns: the format, and the offset of the first header.
    /// - Throws: `notRAR`, or `unsupported(.oldFormat)` for the format
    ///   before RAR 1.5.
    package static func findSignature(in volume: any ArchiveVolume) throws -> (format: Format, start: Int64) {
        // Most archives start with it: a short read settles them.
        var bytes = try volume.bytes(at: 0, count: signature.count + 2)
        if bytes.starts(with: oldSignature) { throw RARError.unsupported(.oldFormat) }
        if !bytes.starts(with: signature) {
            bytes = try volume.bytes(at: 0, count: signatureSearchLimit + signature.count + 2)
        }
        // Each "R" may start the marker; the bytes after it say which format.
        var searchFrom = bytes.startIndex
        while let found = bytes[searchFrom...].firstIndex(of: signature[0]) {
            let after = bytes[found...].dropFirst(signature.count)
            if bytes[found...].starts(with: signature) {
                // The marker is itself a seven-byte block in RAR 1.5 to 4.
                if after.first == 0 { return (.rar4, Int64(after.startIndex + 1)) }
                if after.prefix(2).elementsEqual([1, 0]) { return (.rar5, Int64(after.startIndex + 2)) }
            }
            searchFrom = found + 1
        }
        throw RARError.notRAR
    }

    /// Two consecutive numbers may belong to independent books. Check
    /// just the archive block of each selected file before placing it
    /// beside the first. The import still verifies every block.
    package static func numberedVolumes(from first: URL, next: (URL) -> URL?) throws -> [URL] {
        var found: [URL] = []
        var file: URL? = first
        var format: Format?
        var reader: (any RARHeaderReader)?
        while let current = file, found.count < ArchiveReaderLimits.standard.volumes {
            try ImportCancellation.throwIfCancelled()
            // Unconfirmed files keep their names and their own import,
            // which can report the precise read or numbering failure.
            guard let volume = try? ArchiveFileVolume(url: current),
                  let signature = try? findSignature(in: volume) else { break }
            if reader == nil {
                format = signature.format
                reader = signature.format.reader(keys: RARKeys(password: nil))
            }
            guard format == signature.format else { break }
            var cursor = RARVolumeCursor(volume: volume, offset: signature.start)
            do {
                if let number = try reader?.openVolume(&cursor), number != found.count { break }
            } catch RARError.passwordRequired where format == .rar4 {
                // RAR 4 checks the flags before asking for a password.
                // RAR 5 may hide the entire archive block.
            } catch {
                break
            }
            guard reader?.isMultiVolume == true, reader?.usesOldVolumeNames == false else { break }
            found.append(current)
            file = next(current)
        }
        return found
    }

    /// Whether the file at `url` starts with a RAR signature, or holds one
    /// behind a self-extracting program; false for a file that cannot be
    /// read.
    package static func isRAR(fileAt url: URL) -> Bool {
        guard let volume = try? ArchiveFileVolume(url: url) else { return false }
        do {
            _ = try findSignature(in: volume)
            return true
        } catch RARError.unsupported {
            return true
        } catch {
            return false
        }
    }

    // MARK: - Unpacking

    /// Unpacks the member at `index`, passing its bytes to `sink` in order,
    /// a piece at a time, and checks them against the archive's record once
    /// all are passed on. A caller that keeps the pieces must discard them
    /// when this throws: a member that fails its check is never shown in
    /// part.
    ///
    /// - Parameter limit: the most bytes to take from a member whose header
    ///   declares no size.
    /// - Throws: `checksumMismatch`; `passwordRequired`; `wrongPassword`
    ///   (RAR 5's check value); `wrongPasswordOrDamaged` for an encrypted
    ///   member with no check value that does not unpack soundly;
    ///   `unsupported`, `tooLarge`, `truncated`, or `damaged` otherwise.
    package func unpack(memberAt index: Int, limit: Int64 = .max, sink: (ArraySlice<UInt8>) throws -> Void) throws {
        guard members.indices.contains(index), members[index].isFile else { throw RARError.damaged(.fileBlocks) }
        let member = members[index]
        if let refusal = member.refusal { throw refusal }
        let cipher = try self.cipher(for: member)
        var check = RARChecksumCheck(expected: member.checksum, maskKey: cipher?.maskKey)
        do {
            try unpackData(of: member, at: index, cipher: cipher, limit: limit) { piece in
                check.update(piece)
                try sink(piece)
            }
            guard check.matches() else { throw RARError.checksumMismatch }
        } catch let error as RARError {
            // With nothing to vouch for the password, it is judged by what
            // it opens.
            if let cipher, !cipher.passwordIsChecked {
                switch error {
                case .checksumMismatch, .damaged, .truncated, .endOfInput: throw RARError.wrongPasswordOrDamaged
                default: break
                }
            }
            throw error == .endOfInput ? RARError.truncated : error
        }
    }

    /// The unpacked bytes of the member at `index`, whole.
    /// - Parameter limit: the most bytes the member may hold.
    /// - Throws: `tooLarge(.member)` past `limit`, and what `unpack` throws.
    package func contents(ofMemberAt index: Int, limit: Int64) throws -> [UInt8] {
        if let declared = members.indices.contains(index) ? members[index].unpackedSize : nil, declared > limit {
            throw RARError.tooLarge(.member)
        }
        var bytes: [UInt8] = []
        try unpack(memberAt: index, limit: limit) { bytes += $0 }
        return bytes
    }

    /// What decrypts one member.
    private struct Cipher {
        /// The AES key.
        let key: [UInt8]
        /// The IV of the member's first block.
        let iv: [UInt8]
        /// The key the member's checksum is masked with, in RAR 5.
        let maskKey: [UInt8]?
        /// Whether a check value, or headers that decrypted soundly, have
        /// vouched for the password.
        let passwordIsChecked: Bool
    }

    /// The key and IV of `member`, or nil when it is not encrypted; a RAR 5
    /// record's check value is checked here.
    private func cipher(for member: RARMember) throws -> Cipher? {
        switch member.encryption {
        case nil:
            return nil
        case .rar3(let salt):
            let (key, iv) = try keys.rar3KeyAndIV(salt: salt)
            return Cipher(key: key, iv: iv, maskKey: nil, passwordIsChecked: headersAreEncrypted)
        case .rar5(let salt, let exponent, let iv, let check, let masksChecksum):
            guard keys.hasPassword else { throw RARError.passwordRequired }
            if let check { try keys.checkRAR5Password(against: check, salt: salt, exponent: exponent) }
            return Cipher(
                key: try keys.rar5Key(.cipher, salt: salt, exponent: exponent), iv: iv,
                maskKey: masksChecksum ? try keys.rar5Key(.checksum, salt: salt, exponent: exponent) : nil,
                passwordIsChecked: check != nil || headersAreEncrypted)
        }
    }

    /// Passes the unpacked bytes of `member` to `sink`, decrypted and
    /// decompressed, unchecked (rardecode's `newArchiveFileFrom`).
    private func unpackData(
        of member: RARMember, at index: Int, cipher: Cipher?, limit: Int64, sink: (ArraySlice<UInt8>) throws -> Void
    ) throws {
        switch member.compression {
        case .unknown(let version):
            throw RARError.unsupported(.compression(version: version))
        case .stored:
            try copyStored(member, cipher: cipher, limit: limit, sink: sink)
        case .packed(let version):
            let start = runStart(of: index)
            if let failed = failedRun, failed.start == start, failed.member < index { throw failed.error }
            // Whether a failure, if any, is the run's own and not the sink's.
            var isDecoding = true
            do {
                let (unpacker, continues) = try self.unpacker(for: index, inRunFrom: start, version: version)
                // Kept again only once the member has unpacked to its end: an
                // unpacker stopped partway cannot go on with the next member.
                unpacking = nil
                try unpackPacked(member, with: unpacker, solid: continues, cipher: cipher, limit: limit) { piece in
                    isDecoding = false
                    try sink(piece)
                    isDecoding = true
                }
                unpacking = (unpacker, index + 1)
            } catch let error as RARError where isDecoding && error != .tooLarge(.member) {
                // A member past the caller's limit says nothing of the run:
                // every other failure of the decoding ends it from here on.
                failedRun = (start, index, error)
                throw error
            }
        }
    }

    /// The index of the member that starts the solid run the compressed
    /// member at `index` belongs to: the nearest compressed member at or
    /// before it that is not solid, or the archive's first member.
    private func runStart(of index: Int) -> Int {
        var start = index
        while start > 0, members[start].isSolid || !isPacked(members[start]) { start -= 1 }
        return start
    }

    /// Unpacks a compressed member with `unpacker`, its packed bytes read
    /// from the volumes as the decoder asks for them: a decoder that needs
    /// them whole holds them within the memory limit (`RARPackedInput`).
    private func unpackPacked(
        _ member: RARMember, with unpacker: RARUnpacker, solid: Bool, cipher: Cipher?, limit: Int64,
        sink: (ArraySlice<UInt8>) throws -> Void
    ) throws {
        guard case .packed(let version) = member.compression else { return }
        let pieces = packedPieces(of: member, cipher: cipher)
        let input = RARPackedInput(count: member.packedSize, wholeLimit: limits.memory) { try pieces.next() }
        try unpacker.unpack(
            input: input, version: version, solid: solid, unpackedSize: member.unpackedSize, limit: limit, sink: sink)
    }

    /// Passes a stored member's bytes to `sink`, cut at its declared size:
    /// an encrypted one is padded to a whole AES block.
    private func copyStored(_ member: RARMember, cipher: Cipher?, limit: Int64, sink: (ArraySlice<UInt8>) throws -> Void) throws {
        var left = member.unpackedSize ?? limit
        let pieces = packedPieces(of: member, cipher: cipher)
        while let piece = try pieces.next() {
            let kept = piece.prefix(Int(min(Int64(piece.count), left)))
            left -= Int64(kept.count)
            // More data than the limit allows a member of no declared size.
            if kept.count < piece.count, member.unpackedSize == nil { throw RARError.tooLarge(.member) }
            if !kept.isEmpty { try sink(kept) }
        }
        if member.unpackedSize != nil, left > 0 { throw RARError.truncated }
    }

    /// `member`'s packed data, to be read a piece at a time.
    private func packedPieces(of member: RARMember, cipher: Cipher?) -> RARPackedPieces {
        RARPackedPieces(
            blocks: member.blocks, volumes: volumes, cipher: cipher.map { ($0.key, $0.iv) }, chunkSize: Self.chunkSize)
    }

    /// The unpacker for the compressed member at `index`, whose solid run
    /// starts at `start` (`runStart(of:)`): the one that just unpacked the
    /// member before it in the same run, or a new one, which first unpacks,
    /// and discards, whatever of the run comes before.
    /// - Returns: the unpacker, and whether the member continues from one
    ///   it has unpacked; a solid member with none before it starts afresh.
    /// - Throws: `ImportCancelled` when the import running here is
    ///   cancelled while the members before are unpacked.
    private func unpacker(
        for index: Int, inRunFrom start: Int, version: RARDecoderVersion
    ) throws -> (unpacker: RARUnpacker, continues: Bool) {
        guard members[index].isSolid else { return (try makeUnpacker(forRunAt: index, version: version), false) }
        // The one kept goes on, if no compressed member lies between.
        if let unpacking, unpacking.next <= index, !hasPackedMember(in: unpacking.next..<index) {
            return (unpacking.unpacker, true)
        }
        let unpacker = try makeUnpacker(forRunAt: start, version: version)
        var continues = false
        for earlier in start..<index where isPacked(members[earlier]) {
            let member = members[earlier]
            // Nothing takes these bytes, so nothing else would ask whether
            // the import was cancelled while they are decoded.
            try unpackPacked(member, with: unpacker, solid: continues, cipher: try cipher(for: member), limit: .max) { _ in
                try ImportCancellation.throwIfCancelled()
            }
            continues = true
        }
        return (unpacker, continues)
    }

    /// Whether `member` is a file a decoder unpacks.
    private func isPacked(_ member: RARMember) -> Bool {
        guard member.isFile, case .packed = member.compression else { return false }
        return true
    }

    /// Whether any member in `range` is one a decoder unpacks.
    private func hasPackedMember(in range: Range<Int>) -> Bool {
        range.clamped(to: members.indices).contains { isPacked(members[$0]) }
    }

    /// A new unpacker for the run of compressed members that starts at
    /// `start`: its window is the largest dictionary the run names, but no
    /// larger than the bytes the run unpacks to, and never past the limit;
    /// its filter programs draw on the archive's budget.
    private func makeUnpacker(forRunAt start: Int, version: RARDecoderVersion) throws -> RARUnpacker {
        var dictionary: Int64 = 0
        // The run's unpacked bytes; nil once a member declares no size.
        var total: Int64? = 0
        for index in start..<members.count where isPacked(members[index]) {
            let member = members[index]
            if index > start, !member.isSolid { break }
            dictionary = max(dictionary, member.dictionarySize)
            total = total.flatMap { sum in
                member.unpackedSize.map { size in
                    let (next, overflowed) = sum.addingReportingOverflow(size)
                    return overflowed ? .max : next
                }
            }
        }
        guard dictionary <= RARHeaders5.maxDictionarySize else { throw RARError.tooLarge(.dictionary) }
        let window = min(dictionary, total ?? dictionary)
        guard window <= limits.memory else { throw RARError.tooLarge(.dictionary) }
        return try RARUnpacker(version: version, windowSize: Int(window), solidArchive: isSolid, budget: programBudget)
    }
}

/// A member's packed data, read a piece at a time: block after block across
/// its volumes, decrypted as one CBC stream when a key is given.
package final class RARPackedPieces {
    /// Where the data lies, in order.
    private let blocks: [RARDataBlock]
    /// The archive's volumes.
    private let volumes: [any ArchiveVolume]
    /// The AES key, and the IV of the next bytes to decrypt.
    private var cipher: ArchiveCBC?
    /// The most bytes read from a volume at a time.
    private let chunkSize: Int
    /// The index in `blocks` of the next block to start.
    private var nextBlock = 0
    /// The place in the block being read, and the bytes left in it.
    private var cursor: RARVolumeCursor?
    private var left: Int64 = 0
    /// The index of the volume the cursor reads.
    private var currentVolume: Int?

    /// The data of `blocks` in `volumes`, decrypted with `cipher` when given.
    package init(blocks: [RARDataBlock], volumes: [any ArchiveVolume], cipher: (key: [UInt8], iv: [UInt8])?, chunkSize: Int) {
        self.blocks = blocks
        self.volumes = volumes
        self.cipher = cipher.map { ArchiveCBC(key: $0.key, iv: $0.iv) }
        self.chunkSize = chunkSize
    }

    /// The next piece, or nil at the end; it may be empty while an encrypted
    /// piece waits for the rest of its AES block. The bytes past the last
    /// whole block of encrypted data are dropped, as rardecode drops them.
    /// - Throws: `truncated` for a volume that ends early;
    ///   `damaged(.fileBlocks)` for a block in no volume.
    package func next() throws -> [UInt8]? {
        while left == 0 {
            guard nextBlock < blocks.count else { return nil }
            let block = blocks[nextBlock]
            nextBlock += 1
            guard volumes.indices.contains(block.volume) else { throw RARError.damaged(.fileBlocks) }
            // A member that goes on in the next volume is done with this one.
            if let current = currentVolume, current != block.volume { volumes[current].releaseHandle() }
            currentVolume = block.volume
            cursor = RARVolumeCursor(volume: volumes[block.volume], offset: block.offset)
            left = block.size
        }
        guard var reading = cursor else { return nil }
        let piece = try reading.read(Int(min(left, Int64(chunkSize))))
        cursor = reading
        left -= Int64(piece.count)
        return try cipher?.decrypt(piece) ?? piece
    }
}
