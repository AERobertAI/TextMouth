import Foundation

// MARK: - Damage

/// Why a compound file, or a format stored in one, could not be read: a
/// number, offset, count, or index the file holds does not fit the file.
/// The reason is for logs and tests; a listener hears the sentence of the
/// reader that met it (`WordDocumentReader` turns it into
/// `DocumentReadFailure.unreadable`).
package struct OLEDamage: Error, Equatable, LocalizedError {
    /// A short phrase saying what did not fit, such as "a chain loops".
    package let reason: String

    package var errorDescription: String? {
        "This file could not be read as a compound file. It may be damaged, or another kind of file." // l10n: no (a parser's damage reason: for logs and tests, never shown alone)
    }
}

// MARK: - Bounds-Checked Bytes

/// A byte array read with bounds-checked little-endian reads. Every read of
/// a number or a range that falls outside the bytes throws `OLEDamage`
/// instead of trapping, so a hostile file's offsets can end a read but never
/// the app.
package struct OLEBytes: Sendable {
    /// The bytes, indexed from zero whatever slice of a `Data` they came from.
    package let bytes: [UInt8]

    package init(_ data: Data) {
        bytes = [UInt8](data)
    }

    package init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    package var count: Int { bytes.count }

    /// Whether `length` bytes starting at `offset` lie inside the bytes. The
    /// test is made without adding, so no offset and length can overflow it.
    package func contains(offset: Int, length: Int) -> Bool {
        offset >= 0 && length >= 0 && offset <= bytes.count && length <= bytes.count - offset
    }

    /// The byte at `offset`.
    package func u8(_ offset: Int) throws -> Int {
        guard contains(offset: offset, length: 1) else { throw OLEDamage(reason: "a byte at \(offset) is past the end") }
        return Int(bytes[offset])
    }

    /// The unsigned 16-bit number at `offset`.
    package func u16(_ offset: Int) throws -> Int {
        guard contains(offset: offset, length: 2) else { throw OLEDamage(reason: "a number at \(offset) is past the end") }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }

    /// The unsigned 32-bit number at `offset`.
    package func u32(_ offset: Int) throws -> Int {
        guard contains(offset: offset, length: 4) else { throw OLEDamage(reason: "a number at \(offset) is past the end") }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
    }

    /// The signed 16-bit number at `offset`.
    package func i16(_ offset: Int) throws -> Int {
        let value = try u16(offset)
        return value >= 0x8000 ? value - 0x10000 : value
    }

    /// The unsigned 64-bit number at `offset`, which must fit an `Int`.
    package func u64(_ offset: Int) throws -> Int {
        let low = try u32(offset)
        let high = try u32(offset + 4)
        guard high < 0x8000_0000 else { throw OLEDamage(reason: "a 64-bit number at \(offset) is too large") }
        return high << 32 | low
    }

    /// The `length` bytes at `offset`.
    /// The `count` UTF-16 code units stored little-endian from `offset`
    /// on: the text of every legacy Office reader (a slide's characters, a
    /// cell's string, a stream's name, a document's title).
    /// - Throws: `OLEDamage` when they run past the end.
    package func utf16Units(at offset: Int, count: Int) throws -> [UInt16] {
        guard count >= 0, count <= Int.max / 2, contains(offset: offset, length: count * 2) else {
            throw OLEDamage(reason: "\(count) characters at \(offset) are past the end")
        }
        return (0..<count).map { index in
            UInt16(bytes[offset + index * 2]) | UInt16(bytes[offset + index * 2 + 1]) << 8
        }
    }

    package func slice(offset: Int, length: Int) throws -> ArraySlice<UInt8> {
        guard contains(offset: offset, length: length) else {
            throw OLEDamage(reason: "\(length) bytes at \(offset) are past the end")
        }
        return bytes[offset..<offset + length]
    }
}

// MARK: - Compound File

/// A Microsoft compound file ([MS-CFB], also called OLE2 or a structured
/// storage file), read from memory: the container of Word 97-2003 documents
/// and of legacy Excel and PowerPoint files. It returns the bytes of a
/// stream in the root storage by name.
///
/// A file is a header, then sectors of 512 bytes (version 3) or 4096
/// (version 4). The header names the sectors of the **FAT**, a table that
/// gives, for each sector, the next sector of the same stream; with more than
/// 109 FAT sectors, a chain of **DIFAT** sectors names the rest. The
/// **directory** (a stream of 128-byte entries, kept as a red-black tree)
/// names every stream and where its chain starts. A stream smaller than
/// 4096 bytes lives in the **mini stream**, itself a stream, cut into 64-byte
/// mini sectors chained by the **mini FAT**.
///
/// The file is untrusted input, so:
/// - every sector index is checked against the sectors the file holds;
/// - a chain is followed only as far as the stream's declared size needs,
///   and a sector reached twice is a loop, which ends the read;
/// - a stream's declared size is held to the size of the file;
/// - a file may end inside its last sector (some programs write no more than
///   the last stream's last byte): that sector is read as far as it goes,
///   with zeros after, when it holds a stream's data, and is damage when it
///   holds a table the structure depends on (the FAT, the DIFAT, the mini
///   FAT, the directory);
/// - the DIFAT chain and the directory's tree are walked with a set of what
///   was seen, and the tree with a stack of its own, so a loop in either
///   ends the read.
///
/// Written from the specification [MS-CFB]; the maps of the algorithm were
/// rust-cfb (MIT) and OLEKit (Apache 2.0), read, never copied.
package struct CompoundFile: Sendable {

    // MARK: Constants

    /// The first eight bytes of every compound file.
    package static let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]

    /// The sector numbers with a special meaning ([MS-CFB] 2.1).
    static let maximumRegularSector = 0xFFFF_FFFA
    static let difatSector = 0xFFFF_FFFC
    static let fatSector = 0xFFFF_FFFD
    static let endOfChain = 0xFFFF_FFFE
    static let freeSector = 0xFFFF_FFFF
    /// "No entry" in the directory's links.
    static let noStream = 0xFFFF_FFFF

    /// The size of a mini sector: always 64 bytes ([MS-CFB] 2.2, mini sector shift 6).
    static let miniSectorSize = 64
    /// The size of a directory entry.
    static let directoryEntrySize = 128
    /// The streams smaller than this live in the mini stream.
    package static let miniStreamCutoff = 4096
    /// How many FAT sector numbers the header holds.
    static let headerDIFATCount = 109

    // MARK: Directory Entries

    /// One stream or storage in the root storage.
    package struct Entry: Equatable, Sendable {
        /// The entry's name as the file spells it.
        package let name: String
        /// Whether it is a stream (otherwise a storage).
        package let isStream: Bool
        /// The first sector of its chain: of the mini stream for a small stream.
        fileprivate let startSector: Int
        /// The declared size in bytes.
        let size: Int
    }

    // MARK: Stored State

    /// Keep the mapped file as it is. A password check needs the tables
    /// and two short prefixes, even for a document full of large pictures.
    private struct Sectors: Sendable {
        let data: Data
        let size: Int

        /// Count a partial final sector for reads that can take padding.
        var count: Int { (data.count - 1) / size }

        /// Table and directory sectors must be complete. Data may itself
        /// be a slice, whose first byte need not have index zero.
        func whole(_ number: Int) throws -> Data {
            guard number >= 0, number < data.count / size - 1 else { throw OLEDamage(reason: "a missing or short sector") }
            let start = data.startIndex + (number + 1) * size
            return data[start..<start + size]
        }
    }

    private let sectors: Sectors
    private var sectorSize: Int { sectors.size }
    private var sectorCount: Int { sectors.count }
    /// The FAT: for each sector, the next sector of its chain.
    private let fat: [Int]
    /// The mini FAT: the same for the mini stream.
    private let miniFAT: [Int]
    /// The mini stream stays in the file. Even a look at the FIB used to
    /// gather it in full and walk its chain twice.
    private let miniStreamSize: Int
    private let miniStreamSectors: [Int]
    /// Places a stream must never overwrite, including the directory itself.
    private let tableSectors: [Int]
    private let directorySectors: [Int]
    /// The streams and storages in the root storage, in no particular order.
    package let rootEntries: [Entry]

    // MARK: Opening

    /// Whether `data` begins with the compound file signature.
    package static func hasSignature(_ data: Data) -> Bool {
        data.starts(with: signature)
    }

    /// Reads the structure of the compound file in `data`: the header, the
    /// FAT, the mini FAT, the directory, and the mini stream.
    /// - Throws: `OLEDamage` for a file that is not a compound file or whose
    ///   structure does not fit it.
    package init(_ data: Data) throws {
        guard Self.hasSignature(data) else { throw OLEDamage(reason: "the signature is missing") }
        let header = OLEBytes(data.prefix(512))

        // The header: the version fixes the sector size.
        let majorVersion = try header.u16(26)
        guard try header.u16(28) == 0xFFFE else { throw OLEDamage(reason: "the byte order is not little-endian") }
        let sectorShift = try header.u16(30)
        guard (majorVersion == 3 && sectorShift == 9) || (majorVersion == 4 && sectorShift == 12) else {
            throw OLEDamage(reason: "version \(majorVersion) with sector shift \(sectorShift)")
        }
        guard try header.u16(32) == 6 else { throw OLEDamage(reason: "the mini sector size is not 64 bytes") }
        guard try header.u32(56) == Self.miniStreamCutoff else { throw OLEDamage(reason: "the mini stream cutoff is not 4096") }
        let sectorSize = 1 << sectorShift
        // The header fills the first sector; a version 4 file's is 4096 bytes.
        guard data.count >= sectorSize else { throw OLEDamage(reason: "the file ends inside its header") }
        let sectors = Sectors(data: data, size: sectorSize)
        self.sectors = sectors
        let sectorCount = sectors.count

        // The FAT.
        var tables: [Int] = []
        let fat = try Self.readFAT(header: header, sectors: sectors, tables: &tables)
        self.fat = fat

        // The directory: the sectors of its chain, joined.
        let firstDirectorySector = try header.u32(48)
        var directoryBytes: [UInt8] = []
        directorySectors = try Self.readChain(from: firstDirectorySector, in: fat, sectorCount: sectorCount, neededSectors: nil)
        directoryBytes.reserveCapacity(directorySectors.count * sectorSize)
        for sector in directorySectors {
            directoryBytes += try sectors.whole(sector)
        }
        let directory = OLEBytes(directoryBytes)

        // The mini FAT, whose sectors are in the FAT.
        let firstMiniFATSector = try header.u32(60)
        var miniFAT: [Int] = []
        if firstMiniFATSector != Self.endOfChain, firstMiniFATSector != Self.freeSector {
            for sector in try Self.readChain(from: firstMiniFATSector, in: fat, sectorCount: sectorCount, neededSectors: nil) {
                tables.append(sector)
                // Never allocate more links than the file could hold mini sectors.
                let count = min(sectorSize / 4, data.count / Self.miniSectorSize - miniFAT.count)
                miniFAT += try Self.u32Values(in: OLEBytes(sectors.whole(sector)), offset: 0, count: count)
            }
        }
        self.miniFAT = miniFAT

        // The root entry gives the mini stream's chain and size.
        let sizeIsLow32Bits = majorVersion == 3
        let root = try Self.entry(at: 0, in: directory, sizeIsLow32Bits: sizeIsLow32Bits)
        guard root.type == 5 else { throw OLEDamage(reason: "the directory has no root entry") }
        guard root.size <= data.count else { throw OLEDamage(reason: "the mini stream is larger than the file") }
        tableSectors = tables
        miniStreamSize = root.size
        miniStreamSectors = try Self.readChain(
            from: root.startSector, in: fat, sectorCount: sectorCount, neededSectors: (root.size + sectorSize - 1) / sectorSize
        )

        // The root storage's children: a walk over the tree, with a stack.
        self.rootEntries = try Self.rootChildren(of: root, in: directory, sizeIsLow32Bits: sizeIsLow32Bits)
    }

    // MARK: Reading a Stream

    /// The entry named `name` in the root storage (compared without regard to
    /// case, as the specification compares), or nil.
    package func entry(named name: String) -> Entry? {
        let wanted = name.uppercased()
        return rootEntries.first { $0.name.uppercased() == wanted }
    }

    /// The bytes of the stream `name` in the root storage, or nil when the
    /// root has no stream of that name.
    /// - Throws: `OLEDamage` when the stream's declared size or chain does not
    ///   fit the file.
    package func stream(named name: String) throws -> Data? {
        try streamBytes(named: name).map { Data($0) }
    }

    /// A reader that only needs a header asks for a prefix. A reader of
    /// the whole stream gets one mutable buffer of exactly its length.
    func streamBytes(named name: String, upTo limit: Int = .max) throws -> [UInt8]? {
        guard let entry = entry(named: name), entry.isStream else { return nil }
        let size = min(entry.size, limit)
        let ranges = try pieces(of: entry, taking: size)
        let data = sectors.data
        var result: [UInt8] = []
        result.reserveCapacity(size)
        for range in ranges {
            // Some files end in the last sector. Only a read can pad it.
            let held = min(range.count, max(0, data.count - range.lowerBound))
            if held > 0 {
                let start = data.startIndex + range.lowerBound
                result += data[start..<start + held]
            }
            if held < range.count { result += repeatElement(0, count: range.count - held) }
        }
        return result
    }

    /// Translate a stream's sectors into file offsets once, the same way
    /// for reading and writing. A mini sector must fit both the mini stream
    /// and the list of physical sectors that holds it.
    private func pieces(of entry: Entry, taking count: Int) throws -> [Range<Int>] {
        guard count >= 0, count <= entry.size, entry.size <= sectors.data.count else {
            throw OLEDamage(reason: "a stream does not fit the file")
        }
        let small = entry.size < Self.miniStreamCutoff
        let unit = small ? Self.miniSectorSize : sectorSize
        let chain = try Self.readChain(
            from: entry.startSector, in: small ? miniFAT : fat,
            sectorCount: small ? miniStreamSize / unit : sectorCount, neededSectors: (count + unit - 1) / unit
        )
        return try chain.enumerated().map { index, sector in
            let offset: Int
            if small {
                let position = sector * unit
                let backing = position / sectorSize
                guard miniStreamSectors.indices.contains(backing) else { throw OLEDamage(reason: "a missing mini stream sector") }
                offset = (miniStreamSectors[backing] + 1) * sectorSize + position % sectorSize
            } else {
                offset = (sector + 1) * sectorSize
            }
            return offset..<offset + min(unit, count - index * unit)
        }
    }

    // MARK: Writing Over a Stream

    /// A copy can be rewritten only where every byte exists and belongs to
    /// this stream alone. Finish all checks before changing the first byte.
    package func overwrite(_ name: String, with replacement: [UInt8], in file: inout [UInt8]) throws {
        guard let entry = entry(named: name), entry.isStream, entry.size == replacement.count, file.count == sectors.data.count else {
            throw OLEDamage(reason: "no stream of that length to write over")
        }
        try checkAllocation()
        let ranges = try pieces(of: entry, taking: entry.size)
        guard ranges.allSatisfy({ $0.upperBound <= file.count }) else {
            throw OLEDamage(reason: "the file ends inside the stream")
        }
        var written = 0
        for range in ranges {
            file.replaceSubrange(range, with: replacement[written..<written + range.count])
            written += range.count
        }
    }

    /// The regular and mini sector numbers are separate address spaces.
    /// Reserve the tables and every allocated stream, even those inside
    /// embedded objects that the root's tree does not visit.
    private func checkAllocation() throws {
        var regular = [Bool](repeating: false, count: sectorCount)
        var small = [Bool](repeating: false, count: miniStreamSize / Self.miniSectorSize)
        for sector in tableSectors + directorySectors {
            guard regular.indices.contains(sector), !regular[sector] else { throw OLEDamage(reason: "tables share a sector") }
            regular[sector] = true
        }
        guard Set(rootEntries.map { $0.name.uppercased() }).count == rootEntries.count else {
            throw OLEDamage(reason: "two entries have the same name")
        }
        for sector in directorySectors {
            let bytes = OLEBytes(try sectors.whole(sector))
            for base in stride(from: 0, to: sectorSize, by: Self.directoryEntrySize) {
                let type = try bytes.u8(base + 66)
                guard type == 2 || type == 5 else { continue }
                // The root (type 5) owns the mini stream, always in regular sectors.
                let size = try sectorSize == 512 ? bytes.u32(base + 120) : bytes.u64(base + 120)
                let first = try bytes.u32(base + 116)
                if type == 2 && size < Self.miniStreamCutoff {
                    try reserve(first, size: size, unit: Self.miniSectorSize, table: miniFAT, used: &small)
                } else {
                    try reserve(first, size: size, unit: sectorSize, table: fat, used: &regular)
                }
            }
        }
    }

    /// Claim a chain exactly once. A further link past its declared length
    /// can lead back into it or into another stream. Neither is safe to write.
    private func reserve(_ first: Int, size: Int, unit: Int, table: [Int], used: inout [Bool]) throws {
        guard size > 0 else {
            guard first == Self.endOfChain || first == Self.freeSector else { throw OLEDamage(reason: "an empty stream owns sectors") }
            return
        }
        var sector = first
        var remaining = size
        while remaining > 0 {
            guard used.indices.contains(sector), table.indices.contains(sector), !used[sector] else {
                throw OLEDamage(reason: "a sector is missing or shared")
            }
            // A short backing sector can also truncate a different mini stream.
            if unit == sectorSize, (sector + 1) * unit > sectors.data.count - min(remaining, unit) {
                throw OLEDamage(reason: "a stream needs bytes beyond the end of the file")
            }
            used[sector] = true
            sector = table[sector]
            remaining -= unit
        }
        guard sector == Self.endOfChain else { throw OLEDamage(reason: "a chain continues past its stream") }
    }

    // MARK: Chains

    /// The sectors of the chain that starts at `start` in `table`, in order.
    /// - Parameters:
    ///   - sectorCount: how many sectors exist; a number at or past it is damage.
    ///   - neededSectors: the sectors wanted, or nil for the whole chain. A
    ///     chain longer than wanted is cut there; one that ends sooner is damage.
    /// - Throws: `OLEDamage` for a sector out of range, a free or special
    ///   sector inside the chain, a chain that loops, or a chain too short.
    private static func readChain(from start: Int, in table: [Int], sectorCount: Int, neededSectors: Int?) throws -> [Int] {
        var chain: [Int] = []
        // The sectors passed: reaching one again is a loop, and there are
        // only as many to pass as the table has entries.
        var passed: Set<Int> = []
        var sector = start
        while sector != endOfChain {
            if let neededSectors, chain.count == neededSectors { return chain }
            guard sector <= maximumRegularSector, sector < sectorCount, sector < table.count else {
                throw OLEDamage(reason: "a chain reaches sector \(sector), which does not exist")
            }
            guard passed.insert(sector).inserted else { throw OLEDamage(reason: "a chain loops") }
            chain.append(sector)
            sector = table[sector]
        }
        if let neededSectors, chain.count < neededSectors {
            throw OLEDamage(reason: "a chain has \(chain.count) sectors where its stream needs \(neededSectors)")
        }
        return chain
    }

    /// `count` unsigned 32-bit numbers from `offset`.
    private static func u32Values(in bytes: OLEBytes, offset: Int, count: Int) throws -> [Int] {
        var values: [Int] = []
        values.reserveCapacity(count)
        for index in 0..<count {
            values.append(try bytes.u32(offset + index * 4))
        }
        return values
    }

    /// The FAT: the entries of the sectors the header and the DIFAT chain name.
    private static func readFAT(header: OLEBytes, sectors: Sectors, tables: inout [Int]) throws -> [Int] {
        let sectorCount = sectors.count
        // The FAT sectors' numbers: the header's, then the DIFAT chain's.
        var fatSectors = try u32Values(in: header, offset: 76, count: headerDIFATCount).filter { $0 != freeSector }
        var difatSector = try header.u32(68)
        // The chain is read for the sectors the header declares, no more, and
        // never twice over the same sector: a loop ends the read.
        let declaredDIFATSectors = try header.u32(72)
        guard declaredDIFATSectors <= sectorCount else { throw OLEDamage(reason: "more DIFAT sectors than the file holds") }
        var seen: Set<Int> = []
        while difatSector != endOfChain, difatSector != freeSector, seen.count < declaredDIFATSectors {
            guard difatSector < sectorCount else { throw OLEDamage(reason: "a DIFAT sector \(difatSector) does not exist") }
            guard seen.insert(difatSector).inserted else { throw OLEDamage(reason: "the DIFAT chain loops") }
            let bytes = OLEBytes(try sectors.whole(difatSector))
            let entries = sectors.size / 4 - 1
            fatSectors += try u32Values(in: bytes, offset: 0, count: entries).filter { $0 != freeSector }
            guard fatSectors.count <= sectorCount else { throw OLEDamage(reason: "more FAT sectors than the file holds") }
            // The last number of a DIFAT sector is the next one's.
            difatSector = try bytes.u32(entries * 4)
        }
        // The numbers in use; the file cannot have more FAT sectors than sectors.
        guard fatSectors.count <= sectorCount else { throw OLEDamage(reason: "more FAT sectors than the file holds") }
        tables = fatSectors + seen
        var fat: [Int] = []
        for sector in fatSectors {
            // Extra table entries cannot refer to sectors in this file.
            let count = min(sectors.size / 4, sectorCount - fat.count)
            fat += try u32Values(in: OLEBytes(sectors.whole(sector)), offset: 0, count: count)
        }
        return fat
    }

    // MARK: Directory

    /// A directory entry as the directory spells it.
    private struct RawEntry {
        let name: String
        let type: Int
        let left: Int
        let right: Int
        let child: Int
        let startSector: Int
        let size: Int
    }

    /// The directory entry with index `index`. A version 3 file's size is its
    /// low 32 bits alone (`sizeIsLow32Bits`); a version 4 file's may use the
    /// high bits, which the stream read then holds to the file's size.
    private static func entry(at index: Int, in directory: OLEBytes, sizeIsLow32Bits: Bool) throws -> RawEntry {
        let base = index * directoryEntrySize
        guard directory.contains(offset: base, length: directoryEntrySize) else {
            throw OLEDamage(reason: "directory entry \(index) is past the directory")
        }
        // The name: UTF-16LE with a terminating null, 64 bytes at most.
        let nameLength = try directory.u16(base + 64)
        guard nameLength <= 64, nameLength % 2 == 0 else { throw OLEDamage(reason: "a directory name is \(nameLength) bytes long") }
        let units = try directory.utf16Units(at: base, count: max(nameLength / 2 - 1, 0))
        return RawEntry(
            name: String(decoding: units, as: UTF16.self),
            type: try directory.u8(base + 66),
            left: try directory.u32(base + 68),
            right: try directory.u32(base + 72),
            child: try directory.u32(base + 76),
            startSector: try directory.u32(base + 116),
            size: try (sizeIsLow32Bits ? directory.u32(base + 120) : directory.u64(base + 120))
        )
    }

    /// The streams and storages in the tree that hangs from `root`'s child,
    /// walked with a stack and a set of the entries seen: an entry reached
    /// twice is a loop, and ends the read.
    private static func rootChildren(of root: RawEntry, in directory: OLEBytes, sizeIsLow32Bits: Bool) throws -> [Entry] {
        var children: [Entry] = []
        var seen: Set<Int> = []
        var pending = [root.child]
        while let index = pending.popLast() {
            if index == noStream { continue }
            guard seen.insert(index).inserted else { throw OLEDamage(reason: "the directory tree loops") }
            let entry = try Self.entry(at: index, in: directory, sizeIsLow32Bits: sizeIsLow32Bits)
            if entry.type == 1 || entry.type == 2 {
                children.append(Entry(name: entry.name, isStream: entry.type == 2, startSector: entry.startSector, size: entry.size))
            }
            pending.append(entry.left)
            pending.append(entry.right)
        }
        return children
    }
}
