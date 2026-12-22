import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// The guard every book's ZIP package passes before it is read (FU44): an
/// EPUB and an eBraille book open their archive through one place, and the
/// checksum of a packed folder reads its packed file through the same limits.
/// A hostile package is made small here: the limits are bound to tiny figures
/// for the one operation under test, never a large file written.
final class PackageGuardTests: XCTestCase {

    /// Limits of three entries and a thousand bytes once unpacked.
    private let tiny = PackageLimits(maximumEntries: 3, maximumInflatedBytes: 1_000)

    // MARK: - The Limits

    /// The documented limits stand at least nine times above the largest
    /// package measured on December 9, 2026: 2,204 entries, and 103 MB once
    /// unpacked, in the live library's 769 EPUBs.
    func testTheStandardLimitsHaveHeadroomOverWhatWasMeasured() {
        let limits = PackageLimits.standard
        XCTAssertEqual(limits.maximumEntries, 20_000)
        XCTAssertEqual(limits.maximumInflatedBytes, 2_000_000_000)
        XCTAssertGreaterThanOrEqual(limits.maximumEntries, 9 * 2_204)
        XCTAssertGreaterThanOrEqual(limits.maximumInflatedBytes, 9 * 103_098_107)
        XCTAssertEqual(PackageLimits.current, .standard)
    }

    // MARK: - Admitting an Archive

    /// An archive within both limits is admitted, folders counting as entries.
    func testAnArchiveWithinTheLimitsIsAdmitted() throws {
        let archive = try openArchive([.folder("OEBPS/"), TestZIPEntry("OEBPS/a.xhtml", Data(count: 400)), TestZIPEntry("mimetype", Data(count: 500))])
        XCTAssertNoThrow(try PackageGuard.admit(archive, limits: tiny))
    }

    /// An archive of more entries than the limit is refused, naming the limit.
    func testTooManyEntriesAreRefused() throws {
        let archive = try openArchive((0..<5).map { TestZIPEntry("part\($0).txt", Data(count: 1)) })
        XCTAssertThrowsError(try PackageGuard.admit(archive, limits: tiny)) { error in
            XCTAssertEqual(error as? PackageGuardRefusal, .tooManyEntries(limit: 3))
        }
    }

    /// An archive whose entries declare more together than the limit, though
    /// no one entry does, is refused: the total counts, not each entry.
    func testADeclaredTotalPastTheLimitIsRefused() throws {
        let archive = try openArchive([
            TestZIPEntry("a.xhtml", Data(count: 600)),
            TestZIPEntry("b.xhtml", Data(count: 600)),
        ])
        XCTAssertThrowsError(try PackageGuard.admit(archive, limits: tiny)) { error in
            XCTAssertEqual(error as? PackageGuardRefusal, .expandsPastLimit(limit: 1_000))
        }
    }

    /// Entries that declare the most a plain ZIP size field holds, many times
    /// over, are refused by the standard limit without the sum trapping.
    func testSizesAtTheLargestPlainValueAreRefusedByTheStandardLimit() throws {
        let names = ["a.xhtml", "b.xhtml", "c.xhtml"]
        let zip = try zipFile(names.map { TestZIPEntry($0, Data(count: 10)) }, named: "Huge.epub")
        for name in names { try setRecordedSize(of: name, in: zip, to: 0xFFFF_FFFF) }
        let archive = try Archive(url: zip, accessMode: .read)
        XCTAssertThrowsError(try PackageGuard.admit(archive)) { error in
            XCTAssertEqual(error as? PackageGuardRefusal, .expandsPastLimit(limit: 2_000_000_000))
        }
    }

    // MARK: - The Words

    /// Each refusal says what is wrong, in words that name no format, and
    /// what to do, since only a damaged or deliberately made book passes a
    /// limit; the debug log has its own English.
    func testTheRefusalsSayWhatIsWrongAndWhatToDo() {
        XCTAssertEqual(
            PackageGuardRefusal.tooManyEntries(limit: 20_000).localizedDescription,
            "The book holds more than \(ArchiveFigures.count(20_000)) files, which is more than TextMouth reads from one book. "
                + "Get a fresh copy of the book, then import it again."
        )
        XCTAssertEqual(
            PackageGuardRefusal.expandsPastLimit(limit: 2_000_000_000).localizedDescription,
            "The book is more than \(ArchiveFigures.size(2_000_000_000)) once unpacked, which is more than TextMouth reads from one book. "
                + "Get a fresh copy of the book, then import it again."
        )
        XCTAssertEqual(
            PackageGuardRefusal.tooManyEntries(limit: 3).logDescription,
            "The book's package holds more than 3 files, more than TextMouth reads from one book."
        )
        XCTAssertEqual(
            PackageGuardRefusal.expandsPastLimit(limit: 1_000).logDescription,
            "The book's package is more than 1000 bytes once unpacked, more than TextMouth reads from one book."
        )
    }

    // MARK: - EPUB and eBraille Share the Guard

    /// An EPUB with too many entries is refused when it is opened, by the
    /// guard's words, before its container is read.
    func testAnEPUBOfTooManyEntriesIsRefusedAtOpening() throws {
        let epub = try zipFile((0..<5).map { TestZIPEntry("part\($0).xhtml", Data(count: 1)) }, named: "Many.epub")
        try PackageLimits.$current.withValue(tiny) {
            XCTAssertThrowsError(try EPUBParser.openArchive(at: epub)) { error in
                XCTAssertEqual(error as? PackageGuardRefusal, .tooManyEntries(limit: 3))
            }
            XCTAssertThrowsError(try EPUBParser.readMetadata(url: epub)) { error in
                XCTAssertEqual(error as? PackageGuardRefusal, .tooManyEntries(limit: 3))
            }
            XCTAssertThrowsError(try EPUBParser.prepareBook(url: epub)) { error in
                XCTAssertEqual(error as? PackageGuardRefusal, .tooManyEntries(limit: 3))
            }
        }
    }

    /// An eBraille book is held to the same guard: the one that reads it is
    /// refused in the same words, never in an EPUB's, and the check of
    /// whether a `.epub` names eBraille finds no book in it.
    func testAnEBrailleBookOfTooManyEntriesIsRefusedByTheSameGuard() throws {
        let files = EBrailleFixtures.files(body: "<p>\(EBrailleFixtures.cells("SALT"))</p>")
        let ebrl = try EBrailleFixtures.archive(files, for: self)
        // The book has the three files and the `mimetype` entry: four. Its
        // documents declare more than `tiny`'s thousand bytes together, and
        // the archive holds them in a dictionary's order, which changes from
        // run to run, so the size limit could refuse it first: only the
        // entry count is limited here.
        let threeEntries = PackageLimits(maximumEntries: 3, maximumInflatedBytes: 1_000_000)
        try PackageLimits.$current.withValue(threeEntries) {
            XCTAssertThrowsError(try EBraillePackage.open(at: ebrl)) { error in
                XCTAssertEqual(error as? PackageGuardRefusal, .tooManyEntries(limit: 3))
            }
            XCTAssertFalse(EBraillePackage.namesEBraille(at: ebrl))
            XCTAssertNil(EBraillePackage.readMetadata(from: ebrl))
        }
        // Within the standard limits it opens, as before.
        XCTAssertNoThrow(try EBraillePackage.open(at: ebrl))
    }

    // MARK: - The Checksum of a Packed Folder

    /// A packed file with more entries than the limit is refused before any
    /// entry is read.
    func testThePackedChecksumRefusesTooManyEntries() throws {
        let epub = try zipFile((0..<5).map { TestZIPEntry("part\($0).xhtml", Data(count: 1)) }, named: "Many.epub")
        try PackageLimits.$current.withValue(tiny) {
            XCTAssertThrowsError(try PublicationFolder.contentHash(ofPackedFileAt: epub)) { error in
                XCTAssertEqual(error as? PackageGuardRefusal, .tooManyEntries(limit: 3))
            }
        }
    }

    /// A packed file whose entries declare more together than the limit is
    /// refused before any entry is inflated.
    func testThePackedChecksumRefusesAnInflatedTotalPastTheLimit() throws {
        let epub = try zipFile([TestZIPEntry("a.xhtml", Data(count: 600)), TestZIPEntry("b.xhtml", Data(count: 600))], named: "Big.epub")
        try PackageLimits.$current.withValue(tiny) {
            XCTAssertThrowsError(try PublicationFolder.contentHash(ofPackedFileAt: epub)) { error in
                XCTAssertEqual(error as? PackageGuardRefusal, .expandsPastLimit(limit: 1_000))
            }
        }
    }

    /// An entry that declares ten bytes but inflates to a hundred thousand
    /// (a few hundred compressed) is stopped at the first chunk past its
    /// declared size, so the total inflated never passes what was admitted.
    func testThePackedChecksumStopsAnEntryThatInflatesPastItsDeclaredSize() throws {
        let epub = try zipFile([TestZIPEntry("bomb.xhtml", Data(count: 100_000))], named: "Bomb.epub", compression: .deflate)
        try setRecordedSize(of: "bomb.xhtml", in: epub, to: 10)
        XCTAssertThrowsError(try PublicationFolder.contentHash(ofPackedFileAt: epub)) { error in
            XCTAssertEqual(error as? ArchiveEntryOverflow, .pastDeclaredSize(path: "bomb.xhtml", declared: 10))
        }
    }

    /// The EPUB reader holds each file to the size its archive records, by
    /// which the guard admitted the book: a chapter that inflates past it is
    /// refused as damaged, never read on to the most TextMouth reads from
    /// one file.
    func testTheEPUBReaderStopsAFileThatInflatesPastItsDeclaredSize() throws {
        let epub = try zipFile([TestZIPEntry("bomb.xhtml", Data(count: 100_000))], named: "Bomb.epub", compression: .deflate)
        try setRecordedSize(of: "bomb.xhtml", in: epub, to: 10)
        let archive = try Archive(url: epub, accessMode: .read)
        let entry = try XCTUnwrap(archive.file(at: "bomb.xhtml"))
        XCTAssertThrowsError(try EPUBParser.text(of: entry, in: archive)) { error in
            guard case let .damagedFile(file, reason)? = error as? EPUBParserError else { return XCTFail("\(error)") }
            XCTAssertEqual(file, "bomb.xhtml")
            XCTAssertEqual(reason, ArchiveEntryOverflow.pastDeclaredSize(path: "bomb.xhtml", declared: 10).reason)
        }
    }

    /// A picture is held to its recorded size as well: one that inflates
    /// past it is no picture, while an honest one beside it is read whole.
    func testAPictureThatInflatesPastItsDeclaredSizeIsNotRead() throws {
        let entries = [TestZIPEntry("bomb.png", Data(count: 100_000)), TestZIPEntry("honest.png", Data(count: 100))]
        let epub = try zipFile(entries, named: "Pictures.epub", compression: .deflate)
        try setRecordedSize(of: "bomb.png", in: epub, to: 10)
        let pictures = try EPUBPictures(url: epub)
        XCTAssertNil(pictures.bytes(atPath: "bomb.png"))
        XCTAssertEqual(pictures.bytes(atPath: "honest.png"), Data(count: 100))
    }

    /// The eBraille reader holds each file to its recorded size: a package
    /// document that inflates past it is refused as damaged, naming it.
    func testTheEBrailleReaderStopsAFileThatInflatesPastItsDeclaredSize() throws {
        var files = EBrailleFixtures.files(body: "<p>\(EBrailleFixtures.cells("SALT"))</p>")
        files["mimetype"] = "application/epub+zip"
        let entries = files.sorted { $0.key < $1.key }.map { TestZIPEntry($0.key, Data($0.value.utf8)) }
        let ebrl = try zipFile(entries, named: "Salt Ledger.ebrl", compression: .deflate)
        XCTAssertNoThrow(try EBraillePackage.open(at: ebrl))
        try setRecordedSize(of: "package.opf", in: ebrl, to: 10)
        XCTAssertThrowsError(try EBraillePackage.open(at: ebrl)) { error in
            guard case let .malformedXML(file, reason)? = error as? DAISYParserError else { return XCTFail("\(error)") }
            XCTAssertEqual(file, "package.opf")
            XCTAssertEqual(reason, ArchiveEntryOverflow.pastDeclaredSize(path: "package.opf", declared: 10).reason)
        }
    }

    /// An import's Cancel stops the checksum at the next entry.
    func testThePackedChecksumStopsWhenTheImportIsCancelled() throws {
        let epub = try zipFile([TestZIPEntry("a.xhtml", Data(count: 10)), TestZIPEntry("b.xhtml", Data(count: 10))], named: "Two.epub")
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertThrowsError(try PublicationFolder.contentHash(ofPackedFileAt: epub)) { error in
                XCTAssertTrue(error is ImportCancelled)
            }
        }
    }

    /// An honest packed file keeps its checksum: the folder's own, entry by
    /// entry.
    func testAnHonestPackedFileStillHasItsFoldersChecksum() throws {
        let entries = [TestZIPEntry("a.xhtml", Data("one".utf8)), TestZIPEntry("b.xhtml", Data("two".utf8))]
        let epub = try zipFile(entries, named: "Honest.epub")
        let folder = try makeSandboxDirectory("PackageGuardFolder")
        for entry in entries { try entry.data.write(to: folder.appendingPathComponent(entry.path)) }
        XCTAssertEqual(try PublicationFolder.contentHash(ofPackedFileAt: epub), try PublicationFolder.contentHash(of: folder))
    }

    // MARK: - Helpers

    /// The archive of `entries`, opened for reading.
    private func openArchive(_ entries: [TestZIPEntry]) throws -> Archive {
        let url = try makeTemporaryZip(prefix: "PackageGuardTests", orderedEntries: entries)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return try Archive(url: url, accessMode: .read)
    }

    /// A ZIP file of `entries` named `name`, in a sandbox folder of the
    /// test's own (its extension decides whether a packed file is read).
    private func zipFile(_ entries: [TestZIPEntry], named name: String, compression: CompressionMethod = .none) throws -> URL {
        let made = try makeTemporaryZip(prefix: "PackageGuardTests", orderedEntries: entries, compressionMethod: compression)
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
        let target = try makeSandboxDirectory("PackageGuard").appendingPathComponent(name)
        try FileManager.default.moveItem(at: made, to: target)
        return target
    }
}
