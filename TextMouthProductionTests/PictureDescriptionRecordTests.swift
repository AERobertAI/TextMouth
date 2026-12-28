import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A book's picture descriptions and their file: what descriptions.json
/// holds and how it is written, what makes a record unusable, how a damaged
/// file is kept and ignored, and that the file is TextMouth's own in a
/// package, as a transcript is.
final class PictureDescriptionRecordTests: XCTestCase {

    /// A record of one machine description with its evidence, and one the
    /// user changed.
    private var record: PictureDescriptionRecord {
        var machine = PictureFixtures.machine("aa", "A chart or diagram. Text in the image: Quarterly sales.")
        machine.chapter = 2
        machine.order = 1
        machine.language = "en"
        machine.evidence = PictureFixtures.chart
        var edited = PictureFixtures.machine("bb", "The harbour at low tide.")
        edited.source = .edited
        edited.mark = ""
        edited.editedAt = PictureFixtures.date.addingTimeInterval(60)
        return PictureDescriptionRecord(
            pictures: [machine, edited], app: TranscriptAppBuild(version: "0.6.2", build: "1", commit: "abc")
        )
    }

    // MARK: - Encoding

    /// A record written to descriptions.json reads back as it was, every
    /// field included.
    func testARecordReadsBackAsItWasWritten() throws {
        let bytes = try PictureDescriptionStore.encoded(record)

        XCTAssertEqual(try PictureDescriptionStore.decoded(bytes), record)
    }

    /// The file is compact with sorted keys and ISO 8601 dates, so one
    /// record is always written as the same bytes, and names each field as
    /// the design does.
    func testTheFileIsCompactAndWrittenTheSameWayEachTime() throws {
        let bytes = try PictureDescriptionStore.encoded(record)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])

        XCTAssertEqual(try PictureDescriptionStore.encoded(record), bytes)
        XCTAssertFalse(bytes.contains(UInt8(ascii: "\n")), "descriptions.json is not pretty-printed")
        XCTAssertEqual(Set(object.keys), ["app", "pictures", "version"])
        XCTAssertEqual(object["version"] as? Int, 1)
        let pictures = try XCTUnwrap(object["pictures"] as? [[String: Any]])
        let machine = try XCTUnwrap(pictures.first)
        XCTAssertEqual(
            Set(machine.keys),
            ["chapter", "createdAt", "digest", "engine", "evidence", "language", "mark", "order", "source", "system", "text", "tier"]
        )
        XCTAssertEqual(machine["source"] as? String, "machine")
        XCTAssertEqual(machine["tier"] as? String, "facts")
        XCTAssertEqual(machine["createdAt"] as? String, "2026-11-18T11:06:40Z")
        XCTAssertEqual(pictures.last?["source"] as? String, "edited")
        XCTAssertNotNil(pictures.last?["editedAt"])
    }

    /// The words a picture is read as are its mark, then its description,
    /// whichever of them there is.
    func testADescriptionsLineIsItsMarkThenItsText() {
        var description = PictureFixtures.machine("aa", "A table.")
        XCTAssertEqual(description.line, "Image, described by the computer: A table.")
        description.mark = ""
        XCTAssertEqual(description.line, "A table.")
        description.mark = "Image, no description."
        description.text = ""
        XCTAssertEqual(description.line, "Image, no description.")
    }

    /// A description a later TextMouth wrote is still read: a source this
    /// one does not know is the computer's, which is always said to be the
    /// computer's, and an unknown tier is the first.
    func testADescriptionFromALaterVersionIsReadLeniently() throws {
        let json = """
        {"version":1,"app":{"version":"9","build":"1","commit":"x"},"pictures":[
        {"digest":"\(PictureFixtures.digest("cc"))","source":"hologram","text":"A view.","tier":"telepathy","createdAt":"2026-11-18T13:46:40Z"}]}
        """

        let read = try PictureDescriptionStore.decoded(Data(json.utf8))

        XCTAssertEqual(read.pictures.first?.source, .machine)
        XCTAssertEqual(read.pictures.first?.tier, .facts)
        XCTAssertEqual(read.pictures.first?.mark, "")
        XCTAssertNil(read.validationFailure())
    }

    // MARK: - The Record

    /// A description is found by its digest, and by the digits a marker
    /// holds unless two pictures share them; setting one replaces the one
    /// with its digest or adds it.
    func testDescriptionsAreFoundByDigestAndReplacedInPlace() {
        var record = record
        XCTAssertEqual(record.description(forDigest: PictureFixtures.digest("bb"))?.text, "The harbour at low tide.")
        XCTAssertEqual(record.description(forDigestPrefix: "bb00")?.source, .edited)
        XCTAssertNil(record.description(forDigestPrefix: ""))
        XCTAssertNil(record.description(forDigestPrefix: "cc"))

        record.set(PictureFixtures.machine("bb", "Replaced."))
        record.set(PictureFixtures.machine("bc", "Added."))

        XCTAssertEqual(record.pictures.map(\.text).suffix(2), ["Replaced.", "Added."])
        XCTAssertEqual(record.pictures.count, 3)
        XCTAssertNil(record.description(forDigestPrefix: "b"), "two pictures share the digit")
    }

    /// A book read again keeps the descriptions whose pictures it still
    /// holds, by digest, and drops the rest.
    func testARereadKeepsDescriptionsByDigestAndDropsTheRest() {
        let kept = record.keeping(digests: [PictureFixtures.digest("bb"), PictureFixtures.digest("ff")])

        XCTAssertEqual(kept.pictures.map(\.digest), [PictureFixtures.digest("bb")])
        XCTAssertEqual(kept.app, record.app)
    }

    /// A record is unusable when it is of another layout, lists a digest
    /// that is none or one twice, or holds a text past the limit.
    func testWhatMakesARecordUnusable() {
        XCTAssertNil(record.validationFailure())

        var otherLayout = record
        otherLayout.version = 2
        XCTAssertEqual(otherLayout.validationFailure(), "version 2 is not the supported 1")

        var badDigest = record
        badDigest.pictures.append(PictureDescription(digest: "ABC", text: "x", createdAt: PictureFixtures.date))
        XCTAssertEqual(badDigest.validationFailure(), "pictures[2].digest is not a SHA-256 digest")

        var twice = record
        twice.pictures.append(PictureFixtures.machine("aa", "again"))
        XCTAssertEqual(twice.validationFailure(), "pictures[2].digest names a picture listed before it")

        var long = record
        long.pictures.append(PictureFixtures.machine("dd", String(repeating: "a", count: PictureDescription.maximumTextLength + 1)))
        XCTAssertEqual(long.validationFailure(), "pictures[2] holds more than 20000 characters")
    }

    // MARK: - The Store

    /// A package with no descriptions says so; one written is found, and
    /// the bytes written are the encoded record.
    func testTheStoreWritesAndFindsARecord() throws {
        let package = try makeSandboxDirectory("descriptions-store")

        XCTAssertEqual(PictureDescriptionStore.read(from: package), .missing)
        let written = try PictureDescriptionStore.write(record, into: package)

        XCTAssertEqual(PictureDescriptionStore.read(from: package), .found(record))
        XCTAssertEqual(written, try PictureDescriptionStore.encoded(record))
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent("descriptions.json")), written)
    }

    /// Descriptions only in the cloud are left there, not read: a read
    /// would download them first.
    func testDescriptionsOnlyInTheCloudAreNotRead() throws {
        let package = try makeSandboxDirectory("descriptions-cloud")
        try PictureDescriptionStore.write(record, into: package)

        let lookup = PictureDescriptionStore.read(from: package, using: { _ in throw POSIXError(.EDEADLK) })

        XCTAssertEqual(lookup, .inCloud)
        XCTAssertNil(lookup.record)
    }

    /// Writing over a record keeps the one it replaces beside it, for an
    /// undo, when asked to; writing the same record again keeps nothing new.
    func testAReplacedRecordIsKeptBesideTheNewOne() throws {
        let package = try makeSandboxDirectory("descriptions-kept")
        let before = try PictureDescriptionStore.write(record, into: package, keepingPrevious: true)
        let kept = TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "nothing was replaced yet")

        var changed = record
        changed.set(PictureFixtures.machine("ee", "A screenshot."))
        try PictureDescriptionStore.write(changed, into: package, keepingPrevious: true)

        XCTAssertEqual(try Data(contentsOf: kept), before)
        XCTAssertEqual(PictureDescriptionStore.read(from: package), .found(changed))

        try PictureDescriptionStore.write(changed, into: package, keepingPrevious: true)
        XCTAssertEqual(try Data(contentsOf: kept), before, "the same record written again replaces no copy")
    }

    /// A file cut short is preserved beside itself and ignored, with one
    /// DESCRIPTIONS_FILE line that names the damage and never the words.
    func testAnUnusableFileIsPreservedAndIgnored() throws {
        let package = try makeSandboxDirectory("descriptions-damaged-\(UUID().uuidString.prefix(6))")
        let whole = try PictureDescriptionStore.encoded(record)
        let cutShort = whole.prefix(whole.count / 2)
        try cutShort.write(to: package.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))

        XCTAssertEqual(PictureDescriptionStore.read(from: package), .unusable("it is not valid JSON"))

        let names = try FileManager.default.contentsOfDirectory(atPath: package.path)
        let copy = try XCTUnwrap(names.first { $0.hasPrefix("descriptions.json.unreadable-") }, "\(names)")
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(copy)), cutShort)
        let lines = debugLogLines(containing: "DESCRIPTIONS_FILE: could not read descriptions.json: it is not valid JSON")
        XCTAssertGreaterThanOrEqual(lines.count, 1)
        XCTAssertTrue(lines.allSatisfy { !$0.contains("harbour") && !$0.contains("Quarterly") }, "\(lines)")
    }

    /// A record of a later layout is left as it is, neither read nor
    /// preserved; one that fails validation is preserved for its reason.
    func testALaterLayoutIsLeftAndAnInvalidRecordIsPreserved() throws {
        let later = try makeSandboxDirectory("descriptions-later")
        let laterFile = later.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName)
        try Data(#"{"version":7,"somethingNew":true}"#.utf8).write(to: laterFile)

        XCTAssertEqual(PictureDescriptionStore.read(from: later), .unsupportedVersion(7))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: later.path), ["descriptions.json"])

        let invalid = try makeSandboxDirectory("descriptions-invalid")
        var twice = record
        twice.pictures.append(PictureFixtures.machine("aa", "again"))
        try PictureDescriptionStore.encoded(twice)
            .write(to: invalid.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))

        XCTAssertEqual(
            PictureDescriptionStore.read(from: invalid), .unusable("pictures[2].digest names a picture listed before it")
        )
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: invalid.path).count, 2)
    }

    // MARK: - In a Package

    /// The descriptions, the copy kept before describing again, and a copy
    /// kept of unusable ones are TextMouth's own files, never taken for the
    /// book; a book file of a similar name is still the book's.
    func testTheDescriptionsAreNeverTakenForPartOfTheBook() {
        XCTAssertEqual(TextMouthPaths.pictureDescriptionsFileName, "descriptions.json")
        XCTAssertEqual(TextMouthPaths.pictureDescriptionsBeforeDescribingFileName, "descriptions.json.before-describing")
        for name in ["descriptions.json", "descriptions.json.before-describing", "descriptions.json.unreadable-20261128T101500Z"] {
            XCTAssertTrue(TextMouthPaths.isPictureDescriptionsFile(name), name)
            XCTAssertFalse(FileImportService.isPackageContentName(name), name)
            XCTAssertFalse(DAISYPackageInventory.isBookPath(name), name)
        }
        // A stop just as a run puts its own descriptions in place leaves
        // the others under a kept copy's name, which stays on this device.
        let kept = "descriptions.json.edited-\(UUID().uuidString)"
        XCTAssertTrue(PackageFileNames.isKeptCopy(kept))
        XCTAssertTrue(StoreBackup.isDeviceCopy(kept))
        XCTAssertFalse(FileImportService.isPackageContentName(kept))
        XCTAssertFalse(DAISYPackageInventory.isBookPath(kept))
        XCTAssertFalse(PackageFileNames.isKeptCopy(kept, source: kept), "unless the book itself has that name")
        XCTAssertFalse(TextMouthPaths.isPictureDescriptionsFile("descriptions.json notes.txt"))
        XCTAssertTrue(FileImportService.isPackageContentName("descriptions.json notes.txt"))
        XCTAssertTrue(FileImportService.isPackageContentName("descriptions.epub"))
    }
}
