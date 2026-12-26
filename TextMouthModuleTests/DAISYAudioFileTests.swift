import XCTest
import ZIPFoundation
@testable import TextMouthArchives
@testable import TextMouthParsers

/// How the tracks of a DAISY talking book come out of its ZIP archive, in both
/// versions of DAISY.
final class DAISYAudioFileTests: XCTestCase {

    // MARK: - A Talking Book's Printed Pages

    /// Page targets share the heading map's vocabulary. Keep the two lists
    /// separate and use the printed label before the numeric fallback.
    func testNCXKeepsPageLabelsAndDestinationsApartFromHeadings() throws {
        let ncx = """
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/">
          <navMap><navPoint><navLabel><text>Notes</text></navLabel>
            <content src="one.smil#notes"/></navPoint></navMap>
          <pageList>
            <navLabel><text>Pages</text></navLabel>
            <pageTarget type="front" value="4"><navLabel><text> iv </text></navLabel>
              <content src="one.smil#preface"/></pageTarget>
            <pageTarget type="normal" value="84"><navLabel><audio src="number.mp3"/></navLabel>
              <content src="two.smil#number"/></pageTarget>
            <pageTarget type="special" value="1"><navLabel><text>A &amp; B</text></navLabel>
              <content src="two.smil#plate"/></pageTarget>
          </pageList>
          <navList><navTarget><navLabel><text>Figure 3</text></navLabel>
            <content src="two.smil#figure"/></navTarget></navList>
        </ncx>
        """
        let parser = DAISYNCXParser(data: Data(ncx.utf8), file: "book.ncx")
        let headings = try parser.parse()
        XCTAssertEqual(headings.map(\.label), ["Notes"])
        XCTAssertEqual(headings.map(\.contentSrc), ["one.smil#notes"])
        XCTAssertEqual(parser.pages.map(\.label), ["iv", "84", "A & B"])
        XCTAssertEqual(parser.pages.map(\.href), ["one.smil#preface", "two.smil#number", "two.smil#plate"])
    }

    // MARK: - Finding a Track

    /// A book whose tracks have accents in their names converts whole, however
    /// its archive stores them (B188).
    func testTracksWithAccentsAreCopied() throws {
        for version in Self.versions {
            for naming in ZIPNaming.allCases {
                let book = try convert(version, tracks: Self.tracks, naming: naming)
                XCTAssertEqual(book.files, ["\u{C9}tape 1.mp3": "first", "\u{C9}tape 2.mp3": "second"], "\(version), \(naming)")
                XCTAssertEqual(book.segments, ["Plier: \u{C9}tape 1.mp3", "Presser: \u{C9}tape 2.mp3"], "\(version), \(naming)")
            }
        }
    }

    /// A book that lacks a track one of its sections plays is refused by the
    /// track's name (B189). Another track, which no section plays, changes
    /// nothing.
    func testAMissingTrackIsNamed() throws {
        let tracks = ["Son/\u{C9}tape 1.mp3": "first", "Son/Autre.mp3": "other"]
        for version in Self.versions {
            XCTAssertThrowsError(try convert(version, tracks: tracks), "\(version)") { error in
                guard case let .malformedXML(file, reason)? = error as? DAISYParserError else {
                    return XCTFail("\(version): \(error)")
                }
                XCTAssertEqual(file, "Son/\u{C9}tape 2.mp3")
                XCTAssertEqual(reason, PackageDamage.missingFile)
            }
        }
    }

    /// A track that isn't where the book says is taken from another folder of
    /// the archive that holds a file of its name, and the book isn't refused.
    func testATrackIsFoundInAnotherFolder() throws {
        let tracks = ["Son/\u{C9}tape 1.mp3": "first", "Disque 2/\u{C9}tape 2.mp3": "second"]
        for version in Self.versions {
            let book = try convert(version, tracks: tracks)
            XCTAssertEqual(book.files, ["\u{C9}tape 1.mp3": "first", "\u{C9}tape 2.mp3": "second"], "\(version)")
        }
    }

    // MARK: - A Large Track

    /// A track may be larger than a file that is read whole: it is copied a
    /// part at a time, and never held in memory (B190).
    func testATrackMayBeLargerThanAFileReadWhole() throws {
        let limits = ArchiveEntryLimits(audio: 3, text: ArchiveEntryLimits.standard.text)
        try ArchiveEntryLimits.$current.withValue(limits) {
            for version in Self.versions {
                XCTAssertEqual(try convert(version, tracks: Self.tracks).files.values.sorted(), ["first", "second"], "\(version)")
            }
        }
    }

    // MARK: - The Book

    /// Both versions of DAISY that the converter reads.
    private static let versions = [DAISYVersion.daisy202, .daisy3]

    /// The tracks the book's two sections play, by their paths in the archive.
    private static let tracks = ["Son/\u{C9}tape 1.mp3": "first", "Son/\u{C9}tape 2.mp3": "second"]

    /// Packs a book of two sections with `tracks`, each a path and the text it
    /// holds, its names stored as `naming` says, or marked as UTF-8 when it is
    /// nil; and converts it as an import does.
    /// - Returns: The tracks in the audiobook's folder, each a name and the
    ///   text it holds, and its sections, each with the track it plays.
    private func convert(
        _ version: DAISYVersion, tracks: [String: String], naming: ZIPNaming? = nil
    ) throws -> (files: [String: String], segments: [String]) {
        let files = Self.navigation(version).merging(tracks) { text, _ in text }.mapValues { Data($0.utf8) }
        let zip = try makeTemporaryZip(prefix: "DAISYAudioFiles", entries: files)
        addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
        try naming?.repack(zip)
        let provider = try ArchiveFileProvider(wholeArchive: Archive(url: zip, accessMode: .read), holdingToDeclaredSizes: true)

        let folder = try makeSandboxDirectory("DAISYAudioFiles")
        let manifest = try DAISYAudioConverter.convertToAudioBook(from: provider, version: version, toDirectory: folder)
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.path).map { name in
            (name, try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8))
        }
        return (Dictionary(uniqueKeysWithValues: copies), manifest.segments?.map { "\($0.title): \($0.file)" } ?? [])
    }

    /// The files of the book besides its tracks. Its SMIL file writes the
    /// first track's name escaped, as many producers do.
    private static func navigation(_ version: DAISYVersion) -> [String: String] {
        let smil = """
        <smil><body><seq>
        <par id="p1"><audio src="Son/%C3%89tape%201.mp3" clip-begin="npt=0s" clip-end="npt=4s"/></par>
        <par id="p2"><audio src="Son/\u{C9}tape 2.mp3" clip-begin="npt=0s" clip-end="npt=6s"/></par>
        </seq></body></smil>
        """
        switch version {
        case .daisy202:
            return ["livre.smil": smil, "ncc.html": """
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Le carnet</title></head><body>
            <h1><a href="livre.smil#p1">Plier</a></h1><h1><a href="livre.smil#p2">Presser</a></h1></body></html>
            """]
        case .daisy3:
            return ["livre.smil": smil, "livre.opf": """
            <package xmlns="http://openebook.org/namespaces/oeb-package/1.0/">
            <manifest><item id="s" href="livre.smil" media-type="application/smil"/></manifest><spine><itemref idref="s"/></spine>
            </package>
            """, "livre.ncx": """
            <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
            <navPoint id="n1"><navLabel><text>Plier</text></navLabel><content src="livre.smil#p1"/></navPoint>
            <navPoint id="n2"><navLabel><text>Presser</text></navLabel><content src="livre.smil#p2"/></navPoint>
            </navMap></ncx>
            """]
        }
    }
}
