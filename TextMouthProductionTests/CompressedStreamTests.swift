import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// The compressions around a tar archive or a single file (FMT61), each read
/// through the one seam (`CompressedStream`): gzip's members with every
/// header field, concatenated bzip2 streams, xz's streams with each kind of
/// check, its filters, its index, and its padding, and Zstandard's frames
/// (FMT62). Every check each format keeps is verified, and damage,
/// truncation, and what a decoder may not hold are refused. The samples are
/// Python's gzip, bz2, lzma, and compression.zstd modules', and xz blocks
/// made by hand (`Scripts/make-tar-samples.py`).
final class CompressedStreamTests: XCTestCase {

    /// The text every single-file sample holds: 3,001 bytes, CRC32 3974C85B.
    private func story() throws -> [UInt8] {
        let decoded = try TarSamples.decoded(TarSamples.bytes("story.txt.gz")).bytes
        XCTAssertEqual(decoded.count, 3_001)
        XCTAssertEqual(ArchiveCRC32.checksum(decoded[...]), 0x3974_C85B)
        return decoded
    }

    // MARK: - Each Compression

    func testGzipBzip2AndXzEachDecodeTheSameTextInBoundedPieces() throws {
        let text = try story()
        for name in ["story.txt.bz2", "story.txt.xz", "fields.txt.gz", "sized.txt.xz"] {
            let decoded = try TarSamples.decoded(TarSamples.bytes(name))
            XCTAssertEqual(decoded.bytes, text, name)
            XCTAssertTrue(decoded.pieces.allSatisfy { $0 <= CompressedStreams.chunkSize }, "\(name): \(decoded.pieces)")
        }
        // A tar archive in each: the same 10,240 bytes, CRC32 B5FD8F91.
        for name in ["books.tar.gz", "books.tar.bz2", "books.tar.xz", "two-members.tar.gz", "two-streams.tar.bz2", "two-streams.tar.xz"] {
            let decoded = try TarSamples.decoded(TarSamples.bytes(name)).bytes
            XCTAssertEqual(decoded.count, 10_240, name)
            XCTAssertEqual(ArchiveCRC32.checksum(decoded[...]), 0xB5FD_8F91, name)
        }
    }

    func testEachDecoderAsksWhetherItsImportWasCancelledAsItTakesItsInput() throws {
        // A stream may hold members, blocks, or frames that decode to
        // nothing, so only its decoder can ask.
        let cancellation = ImportCancellation()
        cancellation.cancel()
        for name in ["story.txt.gz", "story.txt.bz2", "story.txt.xz", "books.tar.zst"] {
            let bytes = try TarSamples.bytes(name)
            XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) { try TarSamples.decoded(bytes) }, name) {
                XCTAssertTrue($0 is ImportCancelled, "\(name): \($0)")
            }
            // Outside a cancelled import the same stream decodes.
            XCTAssertFalse(try TarSamples.decoded(bytes).bytes.isEmpty, name)
        }
    }

    func testEveryXzCheckKindIsVerified() throws {
        let text = try story()
        for name in ["check-none.txt.xz", "check-crc32.txt.xz", "story.txt.xz", "check-sha256.txt.xz"] {
            XCTAssertEqual(try TarSamples.decoded(TarSamples.bytes(name)).bytes, text, name)
        }
        // The check is the four, eight, or 32 bytes before the index and
        // footer of a one-block stream: the last byte of each is changed.
        for (name, size) in [("check-crc32.txt.xz", 4), ("story.txt.xz", 8), ("check-sha256.txt.xz", 32)] {
            var bytes = try TarSamples.bytes(name)
            let indexAndFooter = 12 + 12
            let last = bytes.count - indexAndFooter - 1
            XCTAssertGreaterThan(last, size, name)
            bytes[last] ^= 0x01
            assertTarError(.damaged(.xzCheck), try TarSamples.decoded(bytes))
        }
    }

    func testEveryGzipHeaderFieldIsReadPastAndItsCRCChecked() throws {
        var bytes = try TarSamples.bytes("fields.txt.gz")
        XCTAssertEqual(bytes.dropFirst(3).first, 0x1F, "FTEXT, FHCRC, FEXTRA, FNAME, and FCOMMENT")
        XCTAssertEqual(try TarSamples.decoded(bytes).bytes, try story())
        // The header's own CRC16 (FHCRC) follows FCOMMENT's NUL.
        let comment = Array("A notice of the harbour office".utf8)
        let commentStart = try XCTUnwrap((0..<(bytes.count - comment.count)).first { bytes[$0..<($0 + comment.count)].elementsEqual(comment) })
        bytes[commentStart + comment.count + 1] ^= 0x01
        assertTarError(.damaged(.gzip), try TarSamples.decoded(bytes))
    }

    func testTheXzFiltersUndoWhatTheirEncodersDid() throws {
        // What each sample's bytes decode to: their size and CRC32, from Python's lzma module.
        let expected: [(name: String, size: Int, crc: UInt32)] = [
            ("x86.bin.xz", 24_000, 0xBD9A_F48C), ("x86-offset.bin.xz", 24_000, 0xBD9A_F48C),
            ("arm.bin.xz", 16_000, 0xB72B_005C), ("arm64.bin.xz", 16_000, 0x1004_720D), ("delta.bin.xz", 20_000, 0x3DF8_43BD)
        ]
        for sample in expected {
            let decoded = try TarSamples.decoded(TarSamples.bytes(sample.name)).bytes
            XCTAssertEqual(decoded.count, sample.size, sample.name)
            XCTAssertEqual(ArchiveCRC32.checksum(decoded[...]), sample.crc, sample.name)
        }
    }

    func testAFilterNotReadIsRefusedByName() throws {
        assertTarError(.unsupported(.method("SPARC")), try TarSamples.decoded(TarSamples.bytes("sparc.bin.xz")))
        XCTAssertThrowsError(try TarSamples.open("sparc.bin.xz")) {
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The file is compressed with SPARC, which TextMouth can't read.")
        }
    }

    func testABlocksDeclaredSizesAreChecked() throws {
        var bytes = try TarSamples.bytes("sized.txt.xz")
        // The first block's header: its size byte, flags 0xC0, the compressed
        // size, and the uncompressed size, 1,500 (DC 0B), then LZMA2's filter.
        let header = 12
        XCTAssertEqual(Array(bytes[(header + 4)..<(header + 6)]), [0xDC, 0x0B])
        bytes[header + 4] = 0xDD
        let crc = ArchiveCRC32.checksum(bytes[header..<(header + 12)])
        bytes.replaceSubrange((header + 12)..<(header + 16), with: (0..<4).map { UInt8(truncatingIfNeeded: crc >> (8 * $0)) })
        assertTarError(.damaged(.xz), try TarSamples.decoded(bytes))
    }

    // MARK: - Damage and Truncation

    func testDamageAndTruncationAreRefusedInEachCompression() throws {
        // gzip's trailer: its CRC32, then its size.
        var gzip = try TarSamples.bytes("story.txt.gz")
        gzip[gzip.count - 8] ^= 0x01
        assertTarError(.damaged(.gzip), try TarSamples.decoded(gzip))
        gzip = try TarSamples.bytes("story.txt.gz")
        gzip[gzip.count - 1] ^= 0x01
        assertTarError(.damaged(.gzip), try TarSamples.decoded(gzip))
        // bzip2's data, which its block's CRC covers.
        var bzip2 = try TarSamples.bytes("story.txt.bz2")
        bzip2[bzip2.count / 2] ^= 0x10
        let bzip2Refusals: [TarError] = [.damaged(.bzip2), .damaged(.truncatedStream)]
        XCTAssertThrowsError(try TarSamples.decoded(bzip2)) { error in
            XCTAssertTrue((error as? TarError).map { bzip2Refusals.contains($0) } ?? false, "\(error)")
        }
        // xz's index CRC32 and footer magic.
        var xz = try TarSamples.bytes("story.txt.xz")
        xz[xz.count - 12 - 1] ^= 0x01
        assertTarError(.damaged(.xz), try TarSamples.decoded(xz))
        xz = try TarSamples.bytes("story.txt.xz")
        xz[xz.count - 1] = 0x00
        assertTarError(.damaged(.xz), try TarSamples.decoded(xz))
        // Each one cut short, in its data.
        for name in ["story.txt.gz", "story.txt.bz2", "story.txt.xz"] {
            let bytes = try TarSamples.bytes(name)
            assertTarError(.damaged(.truncatedStream), try TarSamples.decoded(Array(bytes.prefix(bytes.count / 2))))
        }
        // A stream padded by a byte that is not a whole group of four.
        var padded = try TarSamples.bytes("story.txt.xz")
        padded += [0, 0, 0]
        assertTarError(.damaged(.xz), try TarSamples.decoded(padded))
    }

    func testGarbageAfterAStreamIsIgnoredOnlyAfterAnArchiveThatEnded() throws {
        // libarchive's samples carry text after their gzip and bzip2 streams;
        // the tar archive inside ended by its own zero block.
        for name in ["libarchive-test_compat_gzip_2.tgz", "libarchive-test_compat_bzip2_2.tbz"] {
            let archive = try TarSamples.open(name)
            XCTAssertEqual(archive.members.map(\.name), ["f1", "f2", "f3", "d1/f1", "d1/f2", "d1/f3"], name)
        }
        // After one compressed file, garbage may be a member cut short.
        var single = try TarSamples.bytes("story.txt.gz")
        single += Array("garbage".utf8)
        assertTarError(.damaged(.gzip), try TarSamples.open(bytes: single, named: "story.txt.gz"))
        // Zeros, as a tape's blocking adds, are no garbage.
        var zeros = try TarSamples.bytes("story.txt.gz")
        zeros += [UInt8](repeating: 0, count: 100)
        XCTAssertEqual(try TarSamples.open(bytes: zeros, named: "story.txt.gz").members.map(\.size), [3_001])
    }

    // MARK: - Limits

    func testADictionaryPastTheCapIsRefusedBeforeItIsAllocated() throws {
        // Python's preset 6 dictionary is 8 MB, and the block declares no
        // size that would make it smaller.
        let small = ArchiveReaderLimits(memory: 1 << 20, members: 10, volumes: 1)
        assertTarError(.tooLarge(.dictionary), try TarSamples.decoded(TarSamples.bytes("story.txt.xz"), limits: small))
        // A block that declares its size needs no more than it: 1 MB here.
        XCTAssertEqual(try TarSamples.decoded(TarSamples.bytes("sized.txt.xz"), limits: small).bytes.count, 3_001)
    }

    func testAStreamPastItsLimitIsRefused() throws {
        assertTarError(.tooLarge(.stream), try TarSamples.open(bytes: TarSamples.bytes("books.tar.gz"), named: "books.tar.gz", streamLimit: 1_000))
        XCTAssertEqual(try TarSamples.open(bytes: TarSamples.bytes("books.tar.gz"), named: "books.tar.gz", streamLimit: 10_240).members.count, 4)
    }

    // MARK: - Zstandard

    /// The two caps a frame's window is held to: the Mac's 1 GB and the
    /// iPhone's 256 MB (`ArchiveReaderLimits.standard` on each).
    private static let macLimits = ArchiveReaderLimits(memory: 1 << 30, members: 100_000, volumes: 1_000)
    private static let phoneLimits = ArchiveReaderLimits(memory: 256 << 20, members: 100_000, volumes: 1_000)

    /// A Zstandard frame of `blocks` RLE blocks of 128 KB, 2A bytes, whose
    /// checksum is wrong: decoded whole, it is refused as damaged at its end.
    private func zstandardBomb(blocks: Int) -> [UInt8] {
        var bytes = ZstdTestBytes.frameHeader(windowLog: 17, checksum: true)
        for index in 0..<blocks {
            bytes += ZstdTestBytes.block(type: 1, last: index == blocks - 1, [0x2A], size: ZstdDecoder.maxBlockSize)
        }
        bytes += [0, 0, 0, 0]
        return bytes
    }

    func testZstandardIsToldByItsFirstBytesAndDecodesInBoundedPieces() throws {
        XCTAssertEqual(StreamCompression(start: Array(try TarSamples.bytes("books.tar.zst").prefix(6))), .zstandard)
        // A skippable frame first is Zstandard too, and so is an early Zstandard's frame, which is refused in words.
        XCTAssertEqual(StreamCompression(start: [0x5A, 0x2A, 0x4D, 0x18, 0, 0]), .zstandard)
        XCTAssertEqual(StreamCompression(start: [0x27, 0xB5, 0x2F, 0xFD, 0, 0]), .zstandard, "Zstandard 0.7")
        XCTAssertEqual(StreamCompression(start: [0xFD, 0x2F, 0xB5, 0x1E, 0, 0]), .zstandard, "Zstandard 0.1")
        XCTAssertNil(StreamCompression(start: [0x29, 0xB5, 0x2F, 0xFD, 0, 0]))
        // The text alone, the books archive in one frame and in two after skippable frames, and the tracks written as a stream.
        XCTAssertEqual(try TarSamples.decoded(TarSamples.bytes("story.txt.zst")).bytes, try story())
        for name in ["books.tar.zst", "two-frames.tar.zst"] {
            let decoded = try TarSamples.decoded(TarSamples.bytes(name)).bytes
            XCTAssertEqual(decoded.count, 10_240, name)
            XCTAssertEqual(ArchiveCRC32.checksum(decoded[...]), 0xB5FD_8F91, name)
        }
        let tracks = try TarSamples.decoded(TarSamples.bytes("tracks.tzst")).bytes
        XCTAssertEqual(tracks.count, 20_480)
        XCTAssertEqual(ArchiveCRC32.checksum(tracks[...]), 0x5124_75DC)
        // A block of 128 KB is given in two pieces of the seam's size at most.
        let block = try TarSamples.decoded(ZstdSamples.bytes("golden-block-128k.zst"))
        XCTAssertEqual(block.pieces, [CompressedStreams.chunkSize, 131_068 - CompressedStreams.chunkSize])
    }

    func testAZstandardChecksumDamageAndTruncationAreRefused() throws {
        // The frame's checksum is its last four bytes: a wrong one is refused once the whole file is decoded, so the
        // archive is never listed and nothing of it is imported.
        var checksum = try TarSamples.bytes("story.txt.zst")
        checksum[checksum.count - 1] ^= 0x01
        assertTarError(.damaged(.zstandardChecksum), try TarSamples.open(bytes: checksum, named: "story.txt.zst"))
        XCTAssertThrowsError(try TarSamples.open(bytes: checksum, named: "story.txt.zst")) {
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The compressed file is damaged or incomplete.")
        }
        // Changed bytes inside a block: damage, or the checksum that catches it.
        var damaged = try TarSamples.bytes("story.txt.zst")
        damaged[damaged.count / 2] ^= 0x10
        let damage: [TarError] = [.damaged(.zstandard), .damaged(.zstandardChecksum)]
        XCTAssertThrowsError(try TarSamples.decoded(damaged)) { error in
            XCTAssertTrue((error as? TarError).map { damage.contains($0) } ?? false, "\(error)")
        }
        // Cut short in a block, and just before the checksum.
        let story = try TarSamples.bytes("story.txt.zst")
        for cut in [story.count / 2, story.count - 4] {
            assertTarError(.damaged(.truncatedStream), try TarSamples.decoded(Array(story.prefix(cut))))
        }
    }

    func testBytesAfterTheLastZstandardFrameAreRefusedAsZstdRefusesThem() throws {
        // Unlike garbage after gzip and bzip2 streams, which a tar archive that ended may carry, and zeros after
        // them: zstd refuses any byte that begins no frame, zeros too.
        let books = try TarSamples.bytes("books.tar.zst")
        for tail in [Array("garbage".utf8), [UInt8](repeating: 0, count: 8)] {
            var bytes = books
            bytes += tail
            assertTarError(.damaged(.zstandard), try TarSamples.open(bytes: bytes, named: "books.tar.zst"))
        }
        // A skippable frame after the last is no tail.
        var skippable = books
        skippable += [0x50, 0x2A, 0x4D, 0x18, 3, 0, 0, 0, 1, 2, 3]
        XCTAssertEqual(try TarSamples.open(bytes: skippable, named: "books.tar.zst").members.count, 4)
    }

    func testAZstandardWindowPastEachAppsCapIsRefusedBeforeItIsAllocated() throws {
        // A frame whose window is 512 MB: over the iPhone's cap, within the Mac's. Its block is four bytes, and the
        // window grows only as far as the frame writes.
        var wide = ZstdTestBytes.frameHeader(windowLog: 29)
        wide += ZstdTestBytes.block(type: 0, last: true, Array("wide".utf8))
        assertTarError(.tooLarge(.dictionary), try TarSamples.open(bytes: wide, named: "wide.txt.zst", limits: Self.phoneLimits))
        XCTAssertEqual(try TarSamples.open(bytes: wide, named: "wide.txt.zst", limits: Self.macLimits).members.map(\.size), [4])
        // zstd's own 2 GB window (window_log 31) is over both.
        let huge = try ZstdSamples.bytes("window-log-31.zst")
        for limits in [Self.phoneLimits, Self.macLimits] {
            assertTarError(.tooLarge(.dictionary), try TarSamples.open(bytes: huge, named: "huge.txt.zst", limits: limits))
        }
        XCTAssertEqual(TarError.tooLarge(.dictionary).errorDescription, "The file is too large for TextMouth to open.")
    }

    func testAZstandardStreamPastItsLimitIsRefusedBeforeItIsDecodedWhole() throws {
        // 2 MB of RLE blocks behind a wrong checksum: within a limit of 4 MB the whole is decoded and the checksum
        // refuses it; within 1 MB it is refused for its size, before its end is reached.
        let bomb = zstandardBomb(blocks: 16)
        assertTarError(.damaged(.zstandardChecksum), try TarSamples.open(bytes: bomb, named: "bomb.txt.zst", streamLimit: 4 << 20))
        assertTarError(.tooLarge(.stream), try TarSamples.open(bytes: bomb, named: "bomb.txt.zst", streamLimit: 1 << 20))
        // 128 MB the same way, from 4 KB, refused at its first megabyte.
        assertTarError(.tooLarge(.stream), try TarSamples.open(bytes: zstandardBomb(blocks: 1_024), named: "bomb.txt.zst", streamLimit: 1 << 20))
    }

    func testWhatOnlyZstandardRefusesIsRefusedInItsOwnWords() throws {
        // A frame packed with a dictionary, which the file does not hold.
        let dictionary = try ZstdSamples.bytes("dictionary.zst")
        assertTarError(.unsupported(.zstandard(.needsDictionary)), try TarSamples.open(bytes: dictionary, named: "notes.txt.zst"))
        XCTAssertEqual(TarError.unsupported(.zstandard(.needsDictionary)).errorDescription,
                       "The file needs a Zstandard dictionary, which TextMouth doesn't have.")
        // A frame of Zstandard 0.7, whose magic number is one less.
        var old: [UInt8] = [0x27]
        old += try TarSamples.bytes("story.txt.zst").dropFirst()
        assertTarError(.unsupported(.zstandard(.oldFormat)), try TarSamples.open(bytes: old, named: "story.txt.zst"))
        XCTAssertEqual(TarError.unsupported(.zstandard(.oldFormat)).errorDescription,
                       "The file is compressed with an early version of Zstandard, which TextMouth can't read.")
    }
}
