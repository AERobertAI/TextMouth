import XCTest
@testable import TextMouth

/// The compressions around a tar archive or a single file (FMT61), each read
/// through the one seam (`CompressedStream`): gzip's members with every
/// header field, concatenated bzip2 streams, and xz's streams with each kind
/// of check, its filters, its index, and its padding. Every check each
/// format keeps is verified, and damage, truncation, and what a decoder may
/// not hold are refused. The samples are Python's gzip, bz2, and lzma
/// modules', and xz blocks made by hand (`Scripts/make-tar-samples.py`).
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

    func testZstandardIsRefusedInOneSentence() throws {
        XCTAssertEqual(StreamCompression(start: Array(try TarSamples.bytes("libarchive-test_compat_zstd_1.tar.zst").prefix(6))), .zstandard)
        // A skippable frame first is Zstandard too.
        XCTAssertEqual(StreamCompression(start: [0x5A, 0x2A, 0x4D, 0x18, 0, 0]), .zstandard)
        assertTarError(.unsupported(.zstandard), try TarSamples.open("libarchive-test_compat_zstd_1.tar.zst"))
        // By its name, it is refused as a format with that sentence as advice.
        for name in ["zst", "tzst"] {
            XCTAssertEqual(RefusedFormatAdvice.advice(forExtension: name), "TextMouth can't read Zstandard files yet.", name)
        }
    }
}
