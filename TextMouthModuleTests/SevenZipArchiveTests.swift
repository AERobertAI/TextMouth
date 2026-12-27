import XCTest
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// The 7z container (FMT60) on archives made a field at a time
/// (`SevenZipBuilder`): folders, files, empty files, packed and encrypted
/// headers, encrypted contents, and every limit a hostile header may try.
final class SevenZipArchiveTests: XCTestCase {

    // MARK: - Helpers

    private let password = "quay-ledger-7"
    private let first = Array("The first file.\n".utf8)
    private let second = Array("A second file, a little longer than the first.\n".utf8)
    private let third = Array("Third.\n".utf8)

    /// The three files as one folder's.
    private var threeFiles: [(name: String, data: [UInt8])] {
        [("one.txt", first), ("docs/two.txt", second), ("docs/three.txt", third)]
    }

    /// Checks that `work` throws `error`.
    private func assertThrows<Value>(
        _ error: SevenZipError, _ work: @autoclosure () throws -> Value, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try work(), file: file, line: line) { XCTAssertEqual($0 as? SevenZipError, error, file: file, line: line) }
    }

    /// The bytes of the member at `index` of `archive`.
    private func contents(_ index: Int, of archive: SevenZipArchive) throws -> [UInt8] {
        var bytes: [UInt8] = []
        try archive.unpack(memberAt: index) { bytes += $0 }
        return bytes
    }

    /// An archive of one stored file whose header is `header` in place of its own.
    private func archiveBytes(withHeader header: [UInt8]) -> [UInt8] {
        SevenZipBuilder.archive(header: header, packed: first)
    }

    /// A header whose one folder holds `coders` over the file `first`.
    private func header(coders: [SevenZipBuilder.Coder], sizes: [UInt64]? = nil, bindPairs: [(input: UInt64, output: UInt64)]? = nil) -> [UInt8] {
        var folder = SevenZipBuilder.Folder(coders: coders, packed: first, files: [SevenZipBuilder.File("one.txt", first)])
        folder.unpackedSizes = sizes
        folder.bindPairs = bindPairs
        return SevenZipBuilder.header([folder])
    }

    /// `header`, as `SevenZipBuilder.header` made it, with `attributes`
    /// for its files in order: an Attributes property, all of them defined
    /// and kept in the header, before the end of its FilesInfo.
    private func header(_ header: [UInt8], withAttributes attributes: [UInt32]) -> [UInt8] {
        var values: [UInt8] = [0x01, 0x00]
        for attribute in attributes { values += SevenZipBuilder.littleEndian(attribute) }
        var property: [UInt8] = [0x15]
        property += SevenZipBuilder.number(UInt64(values.count))
        property += values
        var changed = header
        changed.insert(contentsOf: property, at: changed.count - 2)
        return changed
    }

    /// The attributes of a Unix symbolic link: mode 0120777 in the high
    /// half, and the bit that says the half holds a mode.
    private let linkAttributes: UInt32 = 0xA1FF_8000

    // MARK: - Listing and Unpacking

    func testNumbersAreReadInEveryLength() throws {
        for value: UInt64 in [0, 1, 0x7F, 0x80, 0x3FFF, 0x4000, 0x1F_FFFF, 0x20_0000, 0xFFFF_FFFF, 1 << 48, 1 << 56, .max] {
            var cursor = SevenZipCursor(SevenZipBuilder.number(value))
            XCTAssertEqual(try cursor.number(), value)
            XCTAssertEqual(cursor.remaining, 0, "\(value)")
        }
        var short = SevenZipCursor([0xC0, 1])
        XCTAssertThrowsError(try short.number()) { XCTAssertEqual($0 as? SevenZipError, .damaged(.header)) }
    }

    /// Failed field reads leave the next byte in place and keep the
    /// format's damage reason, including a RAR slice with a nonzero start.
    func testShortHeaderFieldsKeepTheirPositionAndError() throws {
        var cursor = SevenZipCursor([1, 2])
        XCTAssertEqual(try cursor.byte(), 1)
        XCTAssertThrowsError(try cursor.skip(.max)) { XCTAssertEqual($0 as? SevenZipError, .damaged(.header)) }
        XCTAssertThrowsError(try cursor.move(toEndAt: 0))
        XCTAssertThrowsError(try cursor.bytes(Int.max))
        XCTAssertEqual(try cursor.byte(), 2)
        var rar = RARBytes([1, 2].dropFirst(), shortError: .damaged(.fileHeader))
        XCTAssertThrowsError(try rar.uint16()) { XCTAssertEqual($0 as? RARError, .damaged(.fileHeader)) }
        XCTAssertEqual(try rar.byte(), 2)
    }

    func testStoredFilesFoldersAndEmptyFilesAreListedAndUnpacked() throws {
        let bytes = SevenZipBuilder.archive(
            [.stored(threeFiles)], emptyFiles: ["docs/empty.txt"], directories: ["docs", "caf\u{E9}"])
        let archive = try SevenZipSamples.open(bytes: bytes)
        XCTAssertFalse(archive.headersAreEncrypted)
        XCTAssertEqual(archive.members.map(\.name), ["one.txt", "docs/two.txt", "docs/three.txt", "docs/empty.txt", "docs", "caf\u{E9}"])
        XCTAssertEqual(archive.members.map(\.isDirectory), [false, false, false, false, true, true])
        XCTAssertEqual(archive.members.map(\.size), [Int64(first.count), Int64(second.count), Int64(third.count), 0, 0, 0])
        XCTAssertEqual(archive.members.map(\.isEncrypted), [Bool](repeating: false, count: 6))
        XCTAssertEqual(try SevenZipSamples.contents(of: archive), [
            "one.txt": first, "docs/two.txt": second, "docs/three.txt": third, "docs/empty.txt": []
        ])
        // A folder has nothing to unpack.
        assertThrows(.damaged(.header), try contents(4, of: archive))
        assertThrows(.damaged(.header), try contents(99, of: archive))
    }

    func testTheFilesOfOneFolderUnpackInAnyOrder() throws {
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([.stored(threeFiles)]))
        // Backwards: each starts the folder again and passes over the files before it.
        XCTAssertEqual(try contents(2, of: archive), third)
        XCTAssertEqual(try contents(1, of: archive), second)
        XCTAssertEqual(try contents(0, of: archive), first)
        XCTAssertEqual(try contents(2, of: archive), third)
    }

    func testSeveralFoldersEachWithItsOwnCoders() throws {
        let stream = try XCTUnwrap(SevenZipSamples.rawStreams().first { $0.name == "lzma-text.bin" })
        let packed = try SevenZipSamples.bytes("raw/\(stream.name)")
        let lzma = SevenZipBuilder.Folder(
            coders: [.lzma(stream.properties)], packed: packed,
            files: [SevenZipBuilder.File("text.txt", size: Int(stream.size), checksum: stream.checksum)])
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([.stored([("one.txt", first)]), lzma, .stored([("three.txt", third)])]))
        let contents = try SevenZipSamples.contents(of: archive)
        XCTAssertEqual(contents["one.txt"], first)
        XCTAssertEqual(contents["three.txt"], third)
        XCTAssertEqual(contents["text.txt"]?.count, Int(stream.size))
    }

    func testAHeaderPackedAsAFolderOfItsOwnIsRead() throws {
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([.stored(threeFiles)], packingHeaderWith: nil))
        XCTAssertFalse(archive.headersAreEncrypted)
        XCTAssertEqual(try SevenZipSamples.contents(of: archive).count, 3)
    }

    func testAnArchiveWithNoHeaderHasNoMembers() throws {
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive(header: [], packed: []))
        XCTAssertTrue(archive.members.isEmpty)
    }

    // MARK: - Damage

    func testWhatIsNotAnArchiveOrIsCutOrChangedIsRefused() throws {
        let bytes = SevenZipBuilder.archive([.stored(threeFiles)])
        assertThrows(.notSevenZip, try SevenZipSamples.open(bytes: Array("PK\u{3}\u{4} not 7z at all, but long enough.".utf8)))
        assertThrows(.notSevenZip, try SevenZipSamples.open(bytes: []))
        assertThrows(.truncated, try SevenZipSamples.open(bytes: Array(bytes.prefix(20))))
        // The header lies past the end of a file cut short.
        assertThrows(.truncated, try SevenZipSamples.open(bytes: Array(bytes.dropLast(5))))
        // A changed byte in the signature header, and one in the header.
        var changed = bytes
        XCTAssertGreaterThan(changed.count, 32)
        guard changed.count > 32 else { return }
        changed[13] ^= 1
        assertThrows(.damaged(.signatureHeader), try SevenZipSamples.open(bytes: changed))
        changed = bytes
        changed[bytes.count - 3] ^= 1
        assertThrows(.damaged(.header), try SevenZipSamples.open(bytes: changed))
        // A later format version.
        changed = bytes
        changed[6] = 1
        assertThrows(.unsupported(.formatVersion), try SevenZipSamples.open(bytes: changed))
    }

    func testAFileThatFailsItsChecksumIsRefusedAndTheOthersStillRead() throws {
        var bytes = SevenZipBuilder.archive([.stored(threeFiles)])
        // One byte of the second file, which lies after the 32-byte start and the first file.
        bytes[32 + first.count + 4] ^= 0x20
        let archive = try SevenZipSamples.open(bytes: bytes)
        XCTAssertEqual(try contents(0, of: archive), first)
        assertThrows(.checksumMismatch, try contents(1, of: archive))
        // The folder's stream is still in step: the file after it reads.
        XCTAssertEqual(try contents(2, of: archive), third)
    }

    func testAFolderThatStopsRefusesItsLaterFilesWithoutUnpackingAgain() throws {
        // The packed bytes end inside the second file.
        var folder = SevenZipBuilder.Folder.stored(threeFiles)
        folder.packed = Array(folder.packed.prefix(first.count + 10))
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([folder]))
        XCTAssertEqual(try contents(0, of: archive), first)
        assertThrows(.truncated, try contents(1, of: archive))
        assertThrows(.truncated, try contents(2, of: archive))
        // The first still reads, from the folder's start.
        XCTAssertEqual(try contents(0, of: archive), first)
    }

    func testASinkThatStopsLeavesTheArchiveReadable() throws {
        struct Stop: Error {}
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([.stored(threeFiles)]))
        XCTAssertThrowsError(try archive.unpack(memberAt: 1) { _ in throw Stop() }) { XCTAssertTrue($0 is Stop) }
        XCTAssertEqual(try contents(1, of: archive), second)
        XCTAssertEqual(try contents(2, of: archive), third)
        // A file past the caller's limit is refused before it is read.
        assertThrows(.tooLarge(.member), try archive.unpack(memberAt: 1, limit: 4) { _ in })
    }

    // MARK: - Coders

    func testAMethodWithNoDecoderIsRefusedByName() throws {
        let cases: [([UInt8], String)] = [
            ([0x04, 0x01, 0x09], "Deflate64"), ([0x04, 0xF7, 0x11, 0x02], "Brotli"), ([0x04, 0xF7, 0x11, 0x04], "LZ4"),
            ([0x03, 0x03, 0x02, 0x05], "PowerPC BCJ"), ([0x7E, 0x01], "7E01")
        ]
        for (method, name) in cases {
            let archive = try SevenZipSamples.open(bytes: archiveBytes(withHeader: header(coders: [SevenZipBuilder.Coder(method: method)])))
            assertThrows(.unsupported(.method(name)), try contents(0, of: archive))
            // The sentence names it.
            XCTAssertEqual(SevenZipError.unsupported(.method(name)).errorDescription, "The 7z archive is packed with \(name), which TextMouth can't read.")
        }
    }

    func testCodersBoundWronglyOrBeyondWhatIsReadAreRefused() throws {
        // Three coders: the second and third read each other in a ring, and
        // the first, the only one left unbound, reads the packed bytes. The
        // folder's output never passes through the ring, so it unpacks.
        let ring = header(coders: [.copy, .copy, .copy], bindPairs: [(input: 1, output: 2), (input: 2, output: 1)])
        XCTAssertEqual(try contents(0, of: SevenZipSamples.open(bytes: archiveBytes(withHeader: ring))), first)
        // One coder's output bound to two inputs.
        let twice = header(coders: [.copy, .copy, .copy], bindPairs: [(input: 0, output: 1), (input: 2, output: 1)])
        assertThrows(.damaged(.folder), try SevenZipSamples.open(bytes: archiveBytes(withHeader: twice)))
        // A binding that names a stream no coder has.
        let beyond = header(coders: [.copy, .copy], bindPairs: [(input: 7, output: 1)])
        assertThrows(.damaged(.folder), try SevenZipSamples.open(bytes: archiveBytes(withHeader: beyond)))
        // More coders than any writer chains, and a coder that makes two streams.
        let many = header(coders: [SevenZipBuilder.Coder](repeating: .copy, count: SevenZipLimits.coders + 1))
        assertThrows(.unsupported(.coderLayout), try SevenZipSamples.open(bytes: archiveBytes(withHeader: many)))
        var twoOutputs = SevenZipBuilder.Coder.copy
        twoOutputs.outputs = 2
        assertThrows(.unsupported(.coderLayout), try SevenZipSamples.open(bytes: archiveBytes(withHeader: header(coders: [twoOutputs]))))
    }

    // MARK: - Limits

    func testADeclaredDictionaryPastTheLimitIsRefusedBeforeAnythingIsMade() throws {
        // LZMA with a 4 GB dictionary, and LZMA2 with the same, each for a file declared as 1 TB.
        let huge: UInt64 = 1 << 40
        for coder in [SevenZipBuilder.Coder.lzma([0x5D, 0xFF, 0xFF, 0xFF, 0xFF]), .lzma2(40)] {
            let bytes = archiveBytes(withHeader: header(coders: [coder], sizes: [huge]))
            let archive = try SevenZipSamples.open(bytes: bytes)
            XCTAssertEqual(archive.members.first?.size, Int64(huge))
            let started = ThreadCPUClock.nanoseconds()
            assertThrows(.tooLarge(.dictionary), try contents(0, of: archive))
            XCTAssertLessThan(ThreadCPUClock.seconds(since: started), TestMachine.allowed(1), "nothing of that size was made")
        }
        // The same dictionary for a file of 16 bytes is a ring of 16 bytes, and no refusal of its size.
        let small = archiveBytes(withHeader: header(coders: [.lzma([0x5D, 0xFF, 0xFF, 0xFF, 0xFF])]))
        XCTAssertThrowsError(try contents(0, of: SevenZipSamples.open(bytes: small))) {
            XCTAssertNotEqual($0 as? SevenZipError, .tooLarge(.dictionary))
        }
        // A smaller limit, as the iPhone has, refuses what the Mac would take.
        let limits = ArchiveReaderLimits(memory: 1 << 20, members: 100, volumes: 1)
        let medium = archiveBytes(withHeader: header(coders: [.lzma2(24)], sizes: [1 << 30]))
        assertThrows(.tooLarge(.dictionary), try contents(0, of: SevenZipSamples.open(bytes: medium, limits: limits)))
        // The coders of one folder share the limit: a dictionary of 6 MB
        // fits in 8 MB alone (its packed bytes are then no LZMA2), and two
        // chained do not, as BCJ2's three LZMA coders would not.
        let eight = ArchiveReaderLimits(memory: 8 << 20, members: 100, volumes: 1)
        let one = archiveBytes(withHeader: header(coders: [.lzma2(22)], sizes: [6 << 20]))
        assertThrows(.damaged(.lzma2), try contents(0, of: SevenZipSamples.open(bytes: one, limits: eight)))
        let two = archiveBytes(withHeader: header(coders: [.lzma2(22), .lzma2(22)], sizes: [6 << 20, 6 << 20]))
        assertThrows(.tooLarge(.dictionary), try contents(0, of: SevenZipSamples.open(bytes: two, limits: eight)))
    }

    func testCountsNoArchiveCouldHoldAreRefusedBeforeAnythingIsMade() throws {
        let started = ThreadCPUClock.nanoseconds()
        // A million million files; folders; packed streams; files in one folder.
        var files: [UInt8] = [0x01, 0x05]
        files += SevenZipBuilder.number(1 << 40)
        assertThrows(.tooLarge(.count), try SevenZipSamples.open(bytes: archiveBytes(withHeader: files)))
        var folders: [UInt8] = [0x01, 0x04, 0x07, 0x0B]
        folders += SevenZipBuilder.number(1 << 50)
        assertThrows(.tooLarge(.count), try SevenZipSamples.open(bytes: archiveBytes(withHeader: folders)))
        var streams: [UInt8] = [0x01, 0x04, 0x06, 0x00]
        streams += SevenZipBuilder.number(.max)
        assertThrows(.tooLarge(.count), try SevenZipSamples.open(bytes: archiveBytes(withHeader: streams)))
        // One past the limit given, and exactly the limit's worth of names that are not there.
        let limits = ArchiveReaderLimits(memory: 1 << 20, members: 3, volumes: 1)
        assertThrows(.tooLarge(.count), try SevenZipSamples.open(
            bytes: SevenZipBuilder.archive([.stored(threeFiles)], directories: ["docs"]), limits: limits))
        XCTAssertEqual(try SevenZipSamples.open(bytes: SevenZipBuilder.archive([.stored(threeFiles)]), limits: limits).members.count, 3)
        let noNames: [UInt8] = [0x01, 0x05, 0x03, 0x00, 0x00]
        assertThrows(.damaged(.header), try SevenZipSamples.open(bytes: archiveBytes(withHeader: noNames)))
        XCTAssertLessThan(ThreadCPUClock.seconds(since: started), TestMachine.allowed(1))
    }

    func testAHeaderLargerThanAnyListingIsRefused() throws {
        // The start header says the header is 1 GB long.
        var bytes = SevenZipBuilder.archive([.stored(threeFiles)])
        var start = SevenZipBuilder.littleEndian(UInt64(0))
        start += SevenZipBuilder.littleEndian(UInt64(1) << 30)
        start += SevenZipBuilder.littleEndian(UInt32(0))
        bytes.replaceSubrange(12..<32, with: start)
        bytes.replaceSubrange(8..<12, with: SevenZipBuilder.littleEndian(ArchiveCRC32.checksum(start[...])))
        assertThrows(.tooLarge(.header), try SevenZipSamples.open(bytes: bytes))
        // A property that says it is longer than the header.
        var long: [UInt8] = [0x01, 0x05, 0x01, 0x11]
        long += SevenZipBuilder.number(1 << 30)
        assertThrows(.damaged(.header), try SevenZipSamples.open(bytes: archiveBytes(withHeader: long)))
        // An unknown property is passed over by its size.
        var unknown = SevenZipBuilder.header([.stored([("one.txt", first)])])
        let end = unknown.count - 2
        unknown.insert(contentsOf: [0x19, 0x03, 0, 0, 0], at: end)
        XCTAssertEqual(try contents(0, of: SevenZipSamples.open(bytes: archiveBytes(withHeader: unknown))), first)
    }

    // MARK: - Passwords

    func testEncryptedContentsNeedThePasswordAndAWrongOneCannotBeToldFromDamage() throws {
        let bytes = SevenZipBuilder.archive([try .encrypted(threeFiles, password: password), .stored([("plain.txt", first)])])
        // The names are plain, and so is one file.
        let locked = try SevenZipSamples.open(bytes: bytes)
        XCTAssertFalse(locked.headersAreEncrypted)
        XCTAssertEqual(locked.members.map(\.isEncrypted), [true, true, true, false])
        XCTAssertEqual(try contents(3, of: locked), first)
        assertThrows(.passwordRequired, try contents(0, of: locked))

        let opened = try SevenZipSamples.open(bytes: bytes, password: password)
        XCTAssertEqual(try SevenZipSamples.contents(of: opened), [
            "one.txt": first, "docs/two.txt": second, "docs/three.txt": third, "plain.txt": first
        ])
        let wrong = try SevenZipSamples.open(bytes: bytes, password: "quay-ledger-8")
        assertThrows(.wrongPasswordOrDamaged, try contents(0, of: wrong))
        XCTAssertEqual(try contents(3, of: wrong), first)
    }

    func testAnEncryptedHeaderHidesTheNamesUntilThePasswordOpensIt() throws {
        let bytes = try SevenZipBuilder.archive([try .encrypted(threeFiles, password: password)], packingHeaderWith: password)
        assertThrows(.passwordRequired, try SevenZipSamples.open(bytes: bytes))
        assertThrows(.wrongPasswordOrDamaged, try SevenZipSamples.open(bytes: bytes, password: "not it"))
        let archive = try SevenZipSamples.open(bytes: bytes, password: password)
        XCTAssertTrue(archive.headersAreEncrypted)
        XCTAssertEqual(try SevenZipSamples.contents(of: archive).count, 3)
    }

    func testAPasswordIsHashedAsUTF16WithItsSaltAndCounter() throws {
        // Characters outside ASCII and outside the first plane.
        let odd = "p\u{E4}ss\u{1F512}w\u{F6}rd"
        let bytes = SevenZipBuilder.archive([try .encrypted([("one.txt", first)], password: odd, power: 9)])
        XCTAssertEqual(try contents(0, of: SevenZipSamples.open(bytes: bytes, password: odd)), first)
        // Another Unicode form of the same text is another password.
        XCTAssertNotEqual(odd.decomposedStringWithCanonicalMapping.utf16.count, odd.utf16.count)
        assertThrows(.wrongPasswordOrDamaged, try contents(0, of: SevenZipSamples.open(bytes: bytes, password: odd.decomposedStringWithCanonicalMapping)))
    }

    func testACostOverTheCapIsRefusedWithoutHashing() throws {
        // 2^25 rounds, one over the cap; and 2^62, which would never end.
        for power: UInt8 in [25, 62] {
            let properties = SevenZipBuilder.aesProperties(power: power, salt: [1, 2, 3, 4], iv: [5, 6, 7, 8])
            let archive = try SevenZipSamples.open(bytes: archiveBytes(withHeader: header(coders: [.aes(properties)])), password: password)
            let started = ThreadCPUClock.nanoseconds()
            assertThrows(.tooLarge(.keyDerivations), try contents(0, of: archive))
            XCTAssertLessThan(ThreadCPUClock.seconds(since: started), TestMachine.allowed(1), "2^\(power) rounds were not hashed")
        }
        // The same without a password asks for one first.
        let properties = SevenZipBuilder.aesProperties(power: 62, salt: [], iv: [])
        assertThrows(.passwordRequired, try contents(0, of: SevenZipSamples.open(bytes: archiveBytes(withHeader: header(coders: [.aes(properties)])))))
        // Properties cut short.
        assertThrows(.damaged(.coderProperties), try SevenZipKeys(password: "p").cipher(forProperties: [0xC6, 0x7F, 1, 2]))
        assertThrows(.damaged(.coderProperties), try SevenZipKeys(password: "p").cipher(forProperties: []))
    }

    func testOneArchivesKeysCostNoMoreThanItsBudgetAndEachIsMadeOnce() throws {
        // A budget of three keys at 2^4 rounds.
        let keys = SevenZipKeys(password: password, roundBudget: 3 << 4)
        func properties(_ salt: UInt8) -> [UInt8] { SevenZipBuilder.aesProperties(power: 4, salt: [salt], iv: [9]) }
        let first = try keys.cipher(forProperties: properties(1))
        XCTAssertEqual(first.key, SevenZipBuilder.key(password: password, salt: [1], power: 4))
        XCTAssertEqual(first.iv, [9] + [UInt8](repeating: 0, count: 15))
        // The same salt again costs nothing, however often.
        for _ in 0..<100 { XCTAssertEqual(try keys.cipher(forProperties: properties(1)).key, first.key) }
        _ = try keys.cipher(forProperties: properties(2))
        _ = try keys.cipher(forProperties: properties(3))
        assertThrows(.tooLarge(.keyDerivations), try keys.cipher(forProperties: properties(4)))
        // The power that means no hashing: the salt and the password themselves, padded.
        let unhashed = try SevenZipKeys(password: "ab").cipher(forProperties: SevenZipBuilder.aesProperties(power: 0x3F, salt: [7], iv: []))
        XCTAssertEqual(unhashed.key, [7, 0x61, 0, 0x62, 0] + [UInt8](repeating: 0, count: 27))
    }

    // MARK: - Bytes No Budget Counts

    func testALinkWhoseStreamIsLongerThanAnyPathIsRefused() throws {
        /// An archive of one folder: a link whose stream holds `size`
        /// bytes, then a book.
        func archive(linkOfSize size: Int) -> [UInt8] {
            let folder = SevenZipBuilder.Folder.stored([("link", [UInt8](repeating: 0x61, count: size)), ("book.txt", first)])
            let listing = header(SevenZipBuilder.header([folder]), withAttributes: [linkAttributes, 0])
            return SevenZipBuilder.archive(header: listing, packed: folder.packed)
        }
        // No import unpacks a link, so no budget counts its size, yet the
        // book after it is reached only by decoding it.
        XCTAssertEqual(SevenZipLimits.linkTarget, 65_536)
        let longest = try SevenZipSamples.open(bytes: archive(linkOfSize: 65_536))
        XCTAssertEqual(longest.members.map(\.isLink), [true, false])
        XCTAssertEqual(longest.members.map(\.offsetInFolder), [0, 65_536])
        XCTAssertEqual(try contents(1, of: longest), first)
        assertThrows(.tooLarge(.member), try SevenZipSamples.open(bytes: archive(linkOfSize: 65_537)))
    }

    func testTheFilesPassedOverOnTheWayToOneStopWhenTheImportIsCancelled() throws {
        // The third file of a folder is reached by decoding the second,
        // whose bytes go to no sink that could ask whether to stop.
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([.stored(threeFiles)]))
        let cancellation = ImportCancellation()
        try ImportCancellation.$current.withValue(cancellation) { try archive.unpack(memberAt: 0) { _ in } }
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) { try archive.unpack(memberAt: 2) { _ in } }) {
            XCTAssertTrue($0 is ImportCancelled)
        }
        // A cancelled import leaves the archive readable.
        XCTAssertEqual(try contents(2, of: archive), third)
    }

    func testAPasswordsProofIsHeldToWhatAnImportMayUnpack() throws {
        // A link of 400 bytes, then a file of 16, encrypted in one folder:
        // the file is the only proof, and costs the link's bytes before it.
        let folder = try SevenZipBuilder.Folder.encrypted(
            [("link", [UInt8](repeating: 0x61, count: 400)), ("book.txt", first)], password: password)
        let listing = header(SevenZipBuilder.header([folder]), withAttributes: [linkAttributes, 0])
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive(header: listing, packed: folder.packed), password: password)
        XCTAssertEqual(first.count, 16)
        XCTAssertEqual(archive.cheapestProof, OwnArchiveProof(index: 1, bytesBefore: 400, size: 16))
        XCTAssertEqual(archive.quickestProof, 1)

        /// Proves `archive`'s password where an import may unpack `largest` bytes.
        func prove(_ archive: SevenZipArchive, within largest: Int64) throws {
            var limits = ArchiveLimits.standard
            limits.audioArchiveExpansion = largest
            try ArchiveLimits.$current.withValue(limits) { try archive.provePassword() }
        }
        // The bytes before the file are held to it, and so are the file's
        // own: the proof once unpacked whatever the headers declared,
        // before any budget had seen the archive.
        XCTAssertNoThrow(try prove(archive, within: 400))
        assertThrows(.tooLarge(.member), try prove(archive, within: 399))
        let alone = try SevenZipSamples.open(
            bytes: SevenZipBuilder.archive([try .encrypted([("book.txt", first)], password: password)]), password: password)
        XCTAssertEqual(alone.cheapestProof, OwnArchiveProof(index: 0, bytesBefore: 0, size: 16))
        XCTAssertNoThrow(try prove(alone, within: 16))
        assertThrows(.tooLarge(.member), try prove(alone, within: 15))
    }

    func testAPasswordsProofStopsWhenItsImportIsCancelled() throws {
        let folder = try SevenZipBuilder.Folder.encrypted(threeFiles, password: password)
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([folder]), password: password)
        let cancellation = ImportCancellation()
        try ImportCancellation.$current.withValue(cancellation) { try archive.provePassword() }
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) { try archive.provePassword() }) {
            XCTAssertTrue($0 is ImportCancelled)
        }
    }
}
