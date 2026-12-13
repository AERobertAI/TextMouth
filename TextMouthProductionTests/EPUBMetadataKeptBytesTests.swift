import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthParsers

/// Writing Book Info's details into an EPUB file with the writer that keeps
/// the package's bytes (FR90, `EPUBPackageWriter.keepingBytes`), on a whole
/// file: `mimetype` stays first and stored, every entry but the package
/// document keeps its bytes and its place, the package document changes only
/// in the values typed, and a write that fails leaves the file as it was.
/// The iPhone's unit bundle shares this file, since this is the writer the
/// iPhone uses.
final class EPUBMetadataKeptBytesTests: XCTestCase {
    /// The Alice fixture's package document, by its path in the archive.
    private static let alicePackagePath = "OEBPS/content.opf"

    // MARK: - Helpers

    /// One entry of a ZIP archive: where it is, how it is stored, and what
    /// it holds.
    private struct Member: Equatable {
        let path: String
        let isCompressed: Bool
        let checksum: UInt32
        let compressedSize: UInt64
        let data: Data
    }

    /// The entries of the archive at `url`, in the archive's order.
    private func members(of url: URL) throws -> [Member] {
        let archive = try Archive(url: url, accessMode: .read)
        return try archive.map { entry in
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            return Member(
                path: entry.path, isCompressed: entry.isCompressed, checksum: entry.checksum,
                compressedSize: entry.compressedSize, data: data
            )
        }
    }

    /// A new folder for one test's files, removed when the test ends.
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KeptBytes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A copy of the Alice EPUB, alone in a folder of its own.
    private func makeAliceCopy() throws -> URL {
        let copy = try makeFolder().appendingPathComponent("alice.epub")
        try FileManager.default.copyItem(at: requireFile("alice.epub"), to: copy)
        return copy
    }

    /// An EPUB, alone in a folder of its own, whose package document is
    /// `package`: `mimetype` first and stored, then the container, the
    /// package document, and one chapter, each deflated.
    private func makeEPUB(package: String) throws -> URL {
        let url = try makeFolder().appendingPathComponent("book.epub")
        let archive = try Archive(url: url, accessMode: .create)
        let container = """
            <?xml version="1.0"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
              <rootfiles><rootfile full-path="OPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """
        let chapter = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h1>One</h1><p>The kiln was lit at dawn.</p></body></html>"
        let entries: [(path: String, text: String, method: CompressionMethod)] = [
            ("mimetype", "application/epub+zip", .none),
            ("META-INF/container.xml", container, .deflate),
            ("OPS/package.opf", package, .deflate),
            ("OPS/nav.xhtml", chapter, .deflate),
        ]
        for entry in entries {
            let data = Data(entry.text.utf8)
            try archive.addEntry(
                with: entry.path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: entry.method
            ) { position, size in
                data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
            }
        }
        return url
    }

    // MARK: - A Write That Succeeds

    /// On a real EPUB, the package document is the only entry that changes,
    /// and it changes only in the title typed: `mimetype` is still first and
    /// stored, every other entry has its bytes, its checksum, its compressed
    /// size, and its place, and the package document is deflated as it was.
    func testOnlyTheTitleInThePackageDocumentChanges() throws {
        let file = try makeAliceCopy()
        let before = try members(of: file)
        var metadata = try EPUBParser.readMetadata(url: file)
        metadata.title = "Alice & the \"Looking-Glass\" <Annotated>"

        let hash = try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes)

        let after = try members(of: file)
        let first = try XCTUnwrap(after.first)
        XCTAssertEqual(first.path, "mimetype")
        XCTAssertFalse(first.isCompressed, "mimetype must stay stored")
        XCTAssertEqual(first.data, Data("application/epub+zip".utf8))

        func others(_ members: [Member]) -> [Member] { members.filter { $0.path != Self.alicePackagePath } }
        XCTAssertEqual(others(after), others(before), "an entry other than the package document changed")
        XCTAssertEqual(after.count, before.count)

        let oldPackage = try XCTUnwrap(before.first { $0.path == Self.alicePackagePath })
        let newPackage = try XCTUnwrap(after.first { $0.path == Self.alicePackagePath })
        XCTAssertEqual(newPackage.isCompressed, oldPackage.isCompressed)
        let oldText = try XCTUnwrap(String(data: oldPackage.data, encoding: .utf8))
        XCTAssertEqual(oldText.components(separatedBy: ">Alice's Adventures in Wonderland<").count, 2)
        XCTAssertEqual(
            String(data: newPackage.data, encoding: .utf8),
            oldText.replacingOccurrences(
                of: ">Alice's Adventures in Wonderland<", with: ">Alice &amp; the \"Looking-Glass\" &lt;Annotated&gt;<"
            )
        )

        XCTAssertEqual(hash, try ContentChecksum.md5Hash(of: file))
        XCTAssertEqual(try EPUBParser.readMetadata(url: file).title, "Alice & the \"Looking-Glass\" <Annotated>")
        XCTAssertEqual(namesOfFiles(in: file.deletingLastPathComponent()), ["alice.epub"], "the prepared copy was left behind")
    }

    /// A publisher the book lacks is added to the package document, and the
    /// rest of the file is kept, in an EPUB 3 made here.
    func testAnAddedPublisherKeepsTheRestOfAnEPUB3() throws {
        let file = try makeEPUB(package: EPUBPackageEditorTests.epub3)
        let before = try members(of: file)
        var metadata = try EPUBParser.readMetadata(url: file)
        XCTAssertEqual(metadata.author, "Oskar Lindqvist")
        metadata.publisher = "Kvarn & Co"

        _ = try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes)

        let after = try members(of: file)
        XCTAssertEqual(after.map(\.path), ["mimetype", "META-INF/container.xml", "OPS/nav.xhtml", "OPS/package.opf"])
        XCTAssertEqual(after.first?.isCompressed, false)
        XCTAssertEqual(Array(after.prefix(3)), before.filter { $0.path != "OPS/package.opf" })
        XCTAssertEqual(after.last?.isCompressed, true, "the package document was deflated, and stays so")
        XCTAssertEqual(
            after.last.flatMap { String(data: $0.data, encoding: .utf8) },
            EPUBPackageEditorTests.epub3.replacingOccurrences(
                of: "</meta>\n  </metadata>", with: "</meta>\n    <dc:publisher>Kvarn &amp; Co</dc:publisher>\n  </metadata>"
            )
        )
        let read = try EPUBParser.readMetadata(url: file)
        XCTAssertEqual(read.publisher, "Kvarn & Co")
        XCTAssertEqual(read.author, "Oskar Lindqvist")
    }

    /// A save that changes nothing in the package document does not rewrite
    /// the file at all, and returns the hash the file has.
    func testASaveThatChangesNothingLeavesTheFileUntouched() throws {
        let file = try makeAliceCopy()
        let bytesBefore = try Data(contentsOf: file)

        let hash = try EPUBParser.writeMetadata(try EPUBParser.readMetadata(url: file), to: file, packageWriter: .keepingBytes)

        XCTAssertEqual(try Data(contentsOf: file), bytesBefore)
        XCTAssertEqual(hash, try ContentChecksum.md5Hash(of: file))
    }

    // MARK: - A Write That Fails

    /// A write refused at its last step, the replacement, leaves the file
    /// byte for byte as it was, and nothing else in its folder.
    func testARefusedReplacementLeavesTheFileAsItWas() throws {
        let file = try makeAliceCopy()
        let bytesBefore = try Data(contentsOf: file)
        var metadata = try EPUBParser.readMetadata(url: file)
        metadata.title = "Prepared but Never Installed"
        struct Refused: Error {}

        XCTAssertThrowsError(
            try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes, replacingWith: { _, _ in throw Refused() })
        ) { XCTAssertTrue($0 is Refused, "\($0)") }

        XCTAssertEqual(try Data(contentsOf: file), bytesBefore)
        XCTAssertEqual(namesOfFiles(in: file.deletingLastPathComponent()), ["alice.epub"])
    }

    /// A package document that is not well-formed is refused before anything
    /// is written, and the file stays as it was.
    func testAPackageThatCannotBeReadIsRefusedAndTheFileStays() throws {
        let broken = EPUBPackageEditorTests.epub3.replacingOccurrences(of: "</dc:language>", with: "</dc:lang>")
        let file = try makeEPUB(package: broken)
        let bytesBefore = try Data(contentsOf: file)
        let metadata = EPUBMetadata(
            title: "Kiln", author: "Dagny Holt", publisher: "", publicationDate: "",
            isbn: "", language: "", identifier: "", epubVersion: ""
        )

        XCTAssertThrowsError(try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes))

        XCTAssertEqual(try Data(contentsOf: file), bytesBefore)
        XCTAssertEqual(namesOfFiles(in: file.deletingLastPathComponent()), ["book.epub"])
    }

    /// A crafted EPUB that records one of its files as 2^63 bytes or more is
    /// refused before the archive is rewritten, by either writer, and the
    /// file stays as it was: ZIPFoundation 0.9.20 trapped copying such an
    /// entry (B65), which ended the app.
    func testAnEntryRecordingASizeNear2To63IsRefusedNeverCopied() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation's copy of such an entry would trap the host")
        let metadata = EPUBMetadata(
            title: "Kiln", author: "Dagny Holt", publisher: "", publicationDate: "",
            isbn: "", language: "", identifier: "", epubVersion: ""
        )
        let container = "<container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles>"
            + "<rootfile full-path=\"OPS/package.opf\"/></rootfiles></container>"
        for recorded: UInt64 in [UInt64(Int64.max) - 1_000, 1 << 63, .max] {
            let file = try makeTemporaryZip(
                prefix: "KeptBytes",
                orderedEntries: [
                    TestZIPEntry("mimetype", Data("application/epub+zip".utf8)),
                    TestZIPEntry("META-INF/container.xml", Data(container.utf8)),
                    TestZIPEntry("OPS/package.opf", Data(EPUBPackageEditorTests.epub3.utf8)),
                    TestZIPEntry("OPS/huge.bin", Data(count: 10)),
                ],
                compressionMethod: .deflate
            )
            addTeardownBlock { try? FileManager.default.removeItem(at: file) }
            try setRecordedZIP64Sizes([:], compressed: ["OPS/huge.bin": recorded], in: file)
            let bytesBefore = try Data(contentsOf: file)

            XCTAssertThrowsError(try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes), "\(recorded)") { error in
                guard case EPUBParserError.damagedFile(let member, _) = error else {
                    return XCTFail("Expected a damaged file for \(recorded), got \(error)")
                }
                XCTAssertEqual(member, "OPS/huge.bin")
            }
            XCTAssertEqual(try Data(contentsOf: file), bytesBefore, "\(recorded)")
        }
    }

    // MARK: - Foundation's Reading (the Mac)

#if os(macOS)
    /// Every node Foundation's `XMLDocument` reads from `data`, in document
    /// order, as one line each: an element by its name and attributes, any
    /// other node by its kind and text.
    private func nodes(of data: Data) throws -> [String] {
        let document = try Foundation.XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace])
        var lines: [String] = []
        // The nodes still to visit, last first, so they come off in order.
        var stack: [Foundation.XMLNode] = (document.children ?? []).reversed()
        while let node = stack.popLast() {
            if let element = node as? Foundation.XMLElement {
                let attributes = (element.attributes ?? []).map { "\($0.name ?? "")=\($0.stringValue ?? "")" }
                lines.append("<\(element.name ?? "") \(attributes.joined(separator: " "))>")
                stack += (element.children ?? []).reversed()
            } else {
                lines.append("\(node.kind.rawValue): \(node.stringValue ?? "")")
            }
        }
        return lines
    }

    /// Foundation's own tree reads the edited package as the original, node
    /// for node (elements, attributes, comments, processing instructions,
    /// and white space), except the four values typed.
    func testFoundationReadsTheEditedPackageAsTheOriginalButForTheValuesTyped() throws {
        let original = Data(EPUBPackageEditorTests.epub2.utf8)
        var typed = try EPUBParser.parseMetadata(EPUBPackageEditorTests.epub2, file: "content.opf")
        typed.title = "Salt & \"Iron\" <Revised>"
        typed.author = "T. Brandt"
        typed.publisher = "Fenwick & Sons"
        typed.publicationDate = "2001"

        let result = try EPUBPackageEditor.edited(original, file: "content.opf", taking: typed)

        let before = try nodes(of: original)
        let after = try nodes(of: result)
        XCTAssertEqual(after.count, before.count)
        let changed = zip(before, after).filter { $0 != $1 }.map(\.1)
        XCTAssertEqual(changed.count, 4, "\(changed)")
        for value in [typed.title, typed.author, typed.publisher, typed.publicationDate] {
            XCTAssertTrue(changed.contains { $0.hasSuffix(": \(value)") }, "\(value) is not among \(changed)")
        }
    }
#endif
}
