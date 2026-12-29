import Foundation

// MARK: - Compound File Writer

/// Writes a Microsoft compound file ([MS-CFB] version 3, 512-byte sectors)
/// from named root-storage streams into one flat buffer: header, mini stream
/// and mini FAT for streams under 4096 bytes, regular stream sectors, a
/// balanced red-black directory tree ([MS-CFB] 2.6.4), FAT, and DIFAT chain.
package enum CompoundFileWriter {
    /// One root-storage stream to store in the compound file.
    package struct Stream {
        /// The stream's name (at most 31 UTF-16 code units).
        package let name: String
        /// The stream's raw bytes.
        package let bytes: [UInt8]

        /// A stream named `name` holding `bytes`.
        package init(name: String, bytes: [UInt8]) {
            self.name = name
            self.bytes = bytes
        }
    }

    private static let sectorSize = 512
    private static let entriesPerFATSector = sectorSize / 4
    private static let entriesPerDirectorySector = sectorSize / CompoundFile.directoryEntrySize

    /// Encodes `streams` as a version-3 compound file. `rootCLSID`, when 16
    /// bytes, is written into the Root Entry's CLSID field (such as Word's
    /// `CLSID_WordDocument`).
    package static func data(streams: [Stream], rootCLSID: [UInt8] = []) -> Data {
        // Partition streams into mini-stream (< 4096 bytes, non-empty) and regular.
        var miniSectorsTotal = 0
        var regularSectorsTotal = 0
        var startSectors = [UInt32](repeating: UInt32(CompoundFile.endOfChain), count: streams.count)
        for (index, stream) in streams.enumerated() where !stream.bytes.isEmpty {
            if stream.bytes.count < CompoundFile.miniStreamCutoff {
                startSectors[index] = UInt32(miniSectorsTotal)
                miniSectorsTotal += (stream.bytes.count + CompoundFile.miniSectorSize - 1) / CompoundFile.miniSectorSize
            } else {
                regularSectorsTotal += (stream.bytes.count + sectorSize - 1) / sectorSize
            }
        }

        let miniStreamBytes = miniSectorsTotal * CompoundFile.miniSectorSize
        let miniStreamSectors = (miniStreamBytes + sectorSize - 1) / sectorSize
        let miniFATSectors = miniSectorsTotal == 0 ? 0 : (miniSectorsTotal + entriesPerFATSector - 1) / entriesPerFATSector
        let directorySectors = (1 + streams.count + entriesPerDirectorySector - 1) / entriesPerDirectorySector
        let dataSectors = miniStreamSectors + regularSectorsTotal + miniFATSectors + directorySectors

        // Solve the fixed point for FAT and DIFAT sector counts.
        var fatCount = 0
        var difatCount = 0
        while true {
            let total = dataSectors + fatCount + difatCount
            let neededFAT = (total + entriesPerFATSector - 1) / entriesPerFATSector
            let neededDIFAT = neededFAT > CompoundFile.headerDIFATCount
                ? (neededFAT - CompoundFile.headerDIFATCount + entriesPerFATSector - 2) / (entriesPerFATSector - 1)
                : 0
            if neededFAT == fatCount && neededDIFAT == difatCount { break }
            fatCount = neededFAT
            difatCount = neededDIFAT
        }

        let totalSectors = dataSectors + fatCount + difatCount
        var output = [UInt8](repeating: 0, count: (1 + totalSectors) * sectorSize)
        var fat = [UInt32](repeating: UInt32(CompoundFile.freeSector), count: fatCount * entriesPerFATSector)
        var nextSector = 0

        /// Marks a contiguous run of `count` sectors in `fat` and returns the first.
        func allocateChain(_ count: Int) -> UInt32 {
            guard count > 0 else { return UInt32(CompoundFile.endOfChain) }
            let first = nextSector
            for offset in 0..<count {
                fat[first + offset] = offset + 1 == count ? UInt32(CompoundFile.endOfChain) : UInt32(first + offset + 1)
            }
            nextSector += count
            return UInt32(first)
        }

        // 1. Mini stream and regular streams.
        let miniStreamStart = allocateChain(miniStreamSectors)
        var miniWriteOffset = miniStreamSectors > 0 ? (Int(miniStreamStart) + 1) * sectorSize : 0
        var miniFAT: [UInt32] = []
        miniFAT.reserveCapacity(miniSectorsTotal)
        for (index, stream) in streams.enumerated() where !stream.bytes.isEmpty {
            if stream.bytes.count < CompoundFile.miniStreamCutoff {
                let miniCount = (stream.bytes.count + CompoundFile.miniSectorSize - 1) / CompoundFile.miniSectorSize
                let baseMini = miniFAT.count
                output.replaceSubrange(miniWriteOffset..<miniWriteOffset + stream.bytes.count, with: stream.bytes)
                miniWriteOffset += miniCount * CompoundFile.miniSectorSize
                for offset in 0..<miniCount {
                    miniFAT.append(offset + 1 == miniCount ? UInt32(CompoundFile.endOfChain) : UInt32(baseMini + offset + 1))
                }
            } else {
                let count = (stream.bytes.count + sectorSize - 1) / sectorSize
                let first = allocateChain(count)
                startSectors[index] = first
                let byteOffset = (Int(first) + 1) * sectorSize
                output.replaceSubrange(byteOffset..<byteOffset + stream.bytes.count, with: stream.bytes)
            }
        }

        // 2. Mini FAT sectors.
        let miniFATStart = allocateChain(miniFATSectors)
        if miniFATSectors > 0 {
            let base = (Int(miniFATStart) + 1) * sectorSize
            let slots = miniFATSectors * entriesPerFATSector
            for slot in 0..<slots {
                let value = slot < miniFAT.count ? miniFAT[slot] : UInt32(CompoundFile.freeSector)
                output.setLittleEndian(value, at: base + slot * 4)
            }
        }

        // 3. Directory sectors: Root Entry (0) + balanced red-black tree of streams (1...streams.count).
        let directoryStart = allocateChain(directorySectors)
        writeDirectory(
            streams: streams, startSectors: startSectors, rootCLSID: rootCLSID,
            miniStreamStart: miniStreamStart, miniStreamBytes: miniStreamBytes,
            into: &output, at: (Int(directoryStart) + 1) * sectorSize, totalEntries: directorySectors * entriesPerDirectorySector
        )

        // 4. FAT and DIFAT sectors.
        let fatStart = nextSector
        for index in 0..<fatCount { fat[fatStart + index] = UInt32(CompoundFile.fatSector) }
        nextSector += fatCount
        let difatStart = nextSector
        for index in 0..<difatCount { fat[difatStart + index] = UInt32(CompoundFile.difatSector) }
        for index in 0..<fatCount {
            let base = (fatStart + index + 1) * sectorSize
            for slot in 0..<entriesPerFATSector {
                output.setLittleEndian(fat[index * entriesPerFATSector + slot], at: base + slot * 4)
            }
        }
        for index in 0..<difatCount {
            let base = (difatStart + index + 1) * sectorSize
            let slots = entriesPerFATSector - 1
            for slot in 0..<slots {
                let fatIndex = CompoundFile.headerDIFATCount + index * slots + slot
                let value = fatIndex < fatCount ? UInt32(fatStart + fatIndex) : UInt32(CompoundFile.freeSector)
                output.setLittleEndian(value, at: base + slot * 4)
            }
            let nextDIFAT = index + 1 < difatCount ? UInt32(difatStart + index + 1) : UInt32(CompoundFile.endOfChain)
            output.setLittleEndian(nextDIFAT, at: base + slots * 4)
        }

        // 5. Header ([MS-CFB] 2.2).
        output.replaceSubrange(0..<8, with: CompoundFile.signature)
        output.setLittleEndian(UInt16(0x003E), at: 24)
        output.setLittleEndian(UInt16(3), at: 26)
        output.setLittleEndian(UInt16(0xFFFE), at: 28)
        output.setLittleEndian(UInt16(9), at: 30)
        output.setLittleEndian(UInt16(6), at: 32)
        output.setLittleEndian(UInt32(fatCount), at: 44)
        output.setLittleEndian(directoryStart, at: 48)
        output.setLittleEndian(UInt32(CompoundFile.miniStreamCutoff), at: 56)
        output.setLittleEndian(miniFATStart, at: 60)
        output.setLittleEndian(UInt32(miniFATSectors), at: 64)
        output.setLittleEndian(difatCount == 0 ? UInt32(CompoundFile.endOfChain) : UInt32(difatStart), at: 68)
        output.setLittleEndian(UInt32(difatCount), at: 72)
        for slot in 0..<CompoundFile.headerDIFATCount {
            let value = slot < fatCount ? UInt32(fatStart + slot) : UInt32(CompoundFile.freeSector)
            output.setLittleEndian(value, at: 76 + slot * 4)
        }
        return Data(output)
    }

    // MARK: Directory Tree

    /// Writes the Root Entry, the balanced red-black tree of stream entries in
    /// [MS-CFB] 2.6.4 sort order, and trailing unused entries.
    private static func writeDirectory(
        streams: [Stream], startSectors: [UInt32], rootCLSID: [UInt8],
        miniStreamStart: UInt32, miniStreamBytes: Int,
        into output: inout [UInt8], at base: Int, totalEntries: Int
    ) {
        let none = UInt32(CompoundFile.noStream)
        let sorted = streams.indices.sorted { lessByCFBOrder(streams[$0].name, streams[$1].name) }
        var left = [UInt32](repeating: none, count: sorted.count)
        var right = [UInt32](repeating: none, count: sorted.count)
        var colors = [UInt8](repeating: 1, count: sorted.count)
        let maxDepth = sorted.isEmpty ? 0 : Int.bitWidth - 1 - sorted.count.leadingZeroBitCount
        let isPerfect = (sorted.count & (sorted.count + 1)) == 0

        /// Builds a balanced red-black subtree over `sorted[low..<high]` and returns its directory ID (1-based).
        func buildTree(_ low: Int, _ high: Int, depth: Int) -> UInt32 {
            guard low < high else { return none }
            let mid = (low + high) / 2
            left[mid] = buildTree(low, mid, depth: depth + 1)
            right[mid] = buildTree(mid + 1, high, depth: depth + 1)
            colors[mid] = (depth > 0 && depth == maxDepth && !isPerfect) ? 0 : 1
            return UInt32(mid + 1)
        }

        let rootChild = buildTree(0, sorted.count, depth: 0)
        writeEntry(
            name: "Root Entry", type: 5, color: 1, left: none, right: none, child: rootChild, // l10n: no (MS-CFB root entry name)
            clsid: rootCLSID, start: miniStreamStart, size: UInt32(miniStreamBytes), into: &output, at: base
        )
        for (treeIndex, streamIndex) in sorted.enumerated() {
            let stream = streams[streamIndex]
            writeEntry(
                name: stream.name, type: 2, color: colors[treeIndex],
                left: left[treeIndex], right: right[treeIndex], child: none,
                clsid: [], start: startSectors[streamIndex], size: UInt32(stream.bytes.count),
                into: &output, at: base + (treeIndex + 1) * CompoundFile.directoryEntrySize
            )
        }
        for index in (1 + sorted.count)..<totalEntries {
            writeEntry(
                name: "", type: 0, color: 0, left: none, right: none, child: none,
                clsid: [], start: 0, size: 0, into: &output, at: base + index * CompoundFile.directoryEntrySize
            )
        }
    }

    /// Writes one 128-byte directory entry ([MS-CFB] 2.6.1) at `offset` in `output`.
    private static func writeEntry(
        name: String, type: UInt8, color: UInt8, left: UInt32, right: UInt32, child: UInt32,
        clsid: [UInt8], start: UInt32, size: UInt32, into output: inout [UInt8], at offset: Int
    ) {
        let units = Array(name.utf16.prefix(31))
        for (index, unit) in units.enumerated() { output.setLittleEndian(unit, at: offset + index * 2) }
        let nameLength = units.isEmpty ? 0 : (units.count + 1) * 2
        output.setLittleEndian(UInt16(nameLength), at: offset + 64)
        output[offset + 66] = type
        output[offset + 67] = color
        output.setLittleEndian(left, at: offset + 68)
        output.setLittleEndian(right, at: offset + 72)
        output.setLittleEndian(child, at: offset + 76)
        if clsid.count == 16 { output.replaceSubrange(offset + 80..<offset + 96, with: clsid) }
        output.setLittleEndian(start, at: offset + 116)
        output.setLittleEndian(size, at: offset + 120)
    }

    /// [MS-CFB] 2.6.4 name comparison: shorter UTF-16 name first, then uppercase code-unit order.
    private static func lessByCFBOrder(_ lhs: String, _ rhs: String) -> Bool {
        let leftUnits = Array(lhs.utf16.prefix(31))
        let rightUnits = Array(rhs.utf16.prefix(31))
        if leftUnits.count != rightUnits.count { return leftUnits.count < rightUnits.count }
        return lhs.uppercased().utf16.lexicographicallyPrecedes(rhs.uppercased().utf16)
    }
}
