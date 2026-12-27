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

    /// Both navigation formats find the same page times. The second phrase
    /// joins the first, the plate is silent, the narration revisits a track,
    /// and a page can begin in the following section. The broken links, and
    /// the silence after all narration, supply no stop.
    func testPrintedPagesFollowTheirOwnPhrasesThroughJoiningAndSilence() throws {
        for version in Self.versions {
            let book = try pagedBook(version)
            let manifest = try XCTUnwrap(AudioManifest.read(inAudioFolder: book)?.manifest)
            let sections = try XCTUnwrap(manifest.segments)
            XCTAssertEqual(sections.map(\.title), ["Binding", "Sewing"], "\(version)")
            XCTAssertEqual(sections.first?.clips.map(\.file), ["a.mp3", "b.mp3", "a.mp3"], "\(version)")
            XCTAssertEqual(sections.first?.pages, [
                .init(label: "iv", clipIndex: 0, startTime: 2),
                .init(label: "84", clipIndex: 0, startTime: 5.5),
                .init(label: "Plate A", clipIndex: 1, startTime: 4),
                .init(label: "84", clipIndex: 2, startTime: 13)
            ], "\(version)")
            XCTAssertEqual(sections.last?.pages, [.init(label: "85", clipIndex: 0, startTime: 17)], "\(version)")
        }
    }

    /// 7.25 seconds of the first track and 6.25 of the second put the
    /// return at 13.5, whatever the original files' clocks said.
    func testPrintedPagesCountOnlyPlayedTimeAtTenCharactersPerSecond() async throws {
        let prober = AudioMediaProber { url in .success(url.lastPathComponent == "b.mp3" ? 10.25 : 21) }
        for version in Self.versions {
            let folder = try pagedBook(version)
            let parsed = try await AudioBookParser.parseDirectory(url: folder, prober: prober)
            XCTAssertEqual(parsed.content.pages.breaks, [
                PageBreak(label: "iv", characterOffset: 0),
                PageBreak(label: "84", characterOffset: 35),
                PageBreak(label: "Plate A", characterOffset: 72),
                PageBreak(label: "84", characterOffset: 135),
                PageBreak(label: "85", chapterIndex: 1, characterOffset: 0)
            ], "\(version)")
            XCTAssertEqual(parsed.content.totalCharacterCount, 215, "Pages must never lengthen the book")

            // The saved index must restore both single and multiple clips
            // with the same pages, even with no access to the original ZIP.
            let index = BookContentIndex.build(
                from: parsed.content, format: .audio, audioFilePaths: parsed.filePaths,
                audioSegments: parsed.segments, audioBaseURL: folder
            )
            let data = try JSONEncoder().encode(index)
            let saved = try JSONDecoder().decode(BookContentIndex.self, from: data)
            XCTAssertNil(saved.validationFailure(for: .audio, audioBaseURL: folder))
            XCTAssertEqual(saved.version, "1.1.0")
            XCTAssertEqual(saved.chapters.map { $0.audio?.pages?.count }, [4, 1])
            let restored = try XCTUnwrap(saved.makeAudioDocumentContent(title: "Binding", author: ""))
            XCTAssertEqual(restored.pages, parsed.content.pages, "\(version)")
            XCTAssertEqual(restored.totalCharacterCount, parsed.content.totalCharacterCount)
            XCTAssertEqual(saved.totalAudioDuration, 21.5)
        }
    }

    /// Untrusted times and clip numbers must not move good pages or trap
    /// a conversion to Int. A page in the final fraction remains reachable.
    func testBadPageTimesLeaveTheOtherPagesInPlace() {
        var section = AudioSegment(title: "Sewing", file: "a.mp3", startTime: 1.1, endTime: 2.36)
        section.pages = [
            .init(label: "3", clipIndex: 0, startTime: 1.2),
            .init(label: "4", clipIndex: -1, startTime: 1.3),
            .init(label: "5", clipIndex: .max, startTime: 1.3),
            .init(label: "6", clipIndex: 0, startTime: .greatestFiniteMagnitude),
            .init(label: "7", clipIndex: 0, startTime: 0),
            .init(label: "8", clipIndex: 0, startTime: 2.34)
        ]
        XCTAssertEqual(section.pageBreaks(characterCount: 12, duration: 1.26, limit: 6), [
            PageBreak(label: "3", characterOffset: 1), PageBreak(label: "8", characterOffset: 11)
        ])
        XCTAssertEqual(section.pageBreaks(characterCount: 12, duration: 1.26, limit: 1).map(\.label), ["3"])
    }

    /// An old import can reread just the navigation. Check the resulting
    /// positions against an ordinary conversion in both DAISY formats.
    func testReadingJustThePageMapGivesTheSameSectionsAsImport() throws {
        for version in Self.versions {
            let archive = try pagedArchive(version)
            let fresh = try pagedBook(version, archive: archive)
            let manifest = try XCTUnwrap(AudioManifest.read(inAudioFolder: fresh)?.manifest)
            XCTAssertEqual(try DAISYAudioConverter.pageSections(in: archive), manifest.segments)
        }
    }

    /// Twenty hours and 3,600 pages given backwards. No recording at all
    /// in the ZIP, so any attempt to extract a track would fail. Report
    /// the time spent reading the metadata separately from fixture setup.
    func testRereadingTwentyHoursWithThousandsOfPages() throws {
        let numbers = 0..<3600
        let spans = numbers.reversed().map { number in
            "<span class='page-normal'><a href='a.smil#p\(number)'>\(number + 1)</a></span>"
        }
        let clips = numbers.map { number in
            "<par id='p\(number)'><audio src='a.mp3' clipBegin='\(20 * number)s' clipEnd='\(20 * (number + 1))s'/></par>"
        }
        let ncc = "<html><body><h1><a href='a.smil#p0'>Binding</a></h1>\(spans.joined())</body></html>"
        let smil = "<smil><body><seq>\(clips.joined())</seq></body></smil>"
        let source = try makeTemporaryZip(prefix: "ManyPages", entries: [
            "ncc.html": Data(ncc.utf8), "a.smil": Data(smil.utf8)
        ])
        defer { try? FileManager.default.removeItem(at: source) }
        let start = ContinuousClock.now
        let sections = try DAISYAudioConverter.pageSections(in: source)
        let section = try XCTUnwrap(sections.first)
        let pages = section.pageBreaks(characterCount: 720_000, duration: 72_000, limit: numbers.count)
        print("PG14 read 20 hours, 3,600 pages in \(start.duration(to: .now))")
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(section.clips.count, 1)
        XCTAssertEqual(pages.count, numbers.count)
        XCTAssertEqual(pages.first, PageBreak(label: "1", characterOffset: 0))
        XCTAssertEqual(pages.last, PageBreak(label: "3600", characterOffset: 719_800))
    }

    /// A DAISY book as the publisher sends it, with stand-in tracks.
    private func pagedArchive(_ version: DAISYVersion) throws -> URL {
        let targets = [
            ("normal", "Page 84", "one%20part.smil#t84"),
            ("normal", "86", "one%20part.smil#missing"),
            ("front", "iv", "one%20part.smil#opening"),
            ("special", "Plate A", "one%20part.smil#silent"),
            ("normal", "84", "one%20part.smil#return"),
            ("normal", "85", "one%20part.smil#pause"),
            ("normal", "87", "two.smil#end"),
            ("normal", "88", "missing.smil#opening"),
            ("normal", "89", "two.smil")
        ]
        var files = [
            "a.mp3": "first track", "b.mp3": "second track",
            "one part.smil": """
            <smil><body><seq>
            <par id="opening"><audio src="a.mp3" clip-begin="npt=2s" clip-end="npt=5.5s"/></par>
            <par><audio src="a.mp3" clipBegin="0:00:05.500" clipEnd="0:00:09.250"/><text id="t84" src="ncc.html#p"/></par>
            <par id="silent"><audio src="a.mp3" clipBegin="9.25s" clipEnd="9.25s"/></par>
            <par><audio src="b.mp3" clipBegin="4s"/></par>
            <par id="return"><audio src="a.mp3" clipBegin="13s" clipEnd="17s"/></par>
            <par id="pause"><audio src="a.mp3" clipBegin="17s" clipEnd="17s"/></par>
            </seq></body></smil>
            """,
            "two.smil": """
            <smil><body><seq>
            <par id="sewing"><audio src="a.mp3" clipBegin="17s" clipEnd="21s"/></par>
            <par id="end"><text src="ncc.html#end"/></par>
            </seq></body></smil>
            """
        ]
        switch version {
        case .daisy202:
            let spans = targets.map { type, label, href in
                "<span class=\"page-\(type)\"><a href=\"\(href)\">\(label)</a></span>"
            }
            files["ncc.html"] = """
            <html><body><h1><a href="one%20part.smil#opening">Binding</a></h1>
            \(spans.joined())<h1><a href="two.smil#sewing">Sewing</a></h1></body></html>
            """
        case .daisy3:
            let entries = targets.map { type, label, href in
                "<pageTarget type=\"\(type)\"><navLabel><text>\(label)</text></navLabel><content src=\"\(href)\"/></pageTarget>"
            }
            files["book.opf"] = """
            <package><manifest><item id="a" href="one%20part.smil" media-type="application/smil"/>
            <item id="b" href="two.smil" media-type="application/smil"/></manifest>
            <spine><itemref idref="a"/><itemref idref="b"/></spine></package>
            """
            files["book.ncx"] = """
            <ncx><navMap>
            <navPoint><navLabel><text>Binding</text></navLabel><content src="one%20part.smil#opening"/></navPoint>
            <navPoint><navLabel><text>Sewing</text></navLabel><content src="two.smil#sewing"/></navPoint>
            </navMap><pageList>\(entries.joined())</pageList></ncx>
            """
        }
        let zip = try makeTemporaryZip(prefix: "DAISYPages", entries: files.mapValues { Data($0.utf8) })
        addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
        return zip
    }

    /// Convert a talking book into its audio folder as the app does.
    private func pagedBook(_ version: DAISYVersion, archive: URL? = nil) throws -> URL {
        let zip = try archive ?? pagedArchive(version)
        let provider = try ArchiveFileProvider(wholeArchive: Archive(url: zip, accessMode: .read), holdingToDeclaredSizes: true)
        let folder = try makeSandboxDirectory("DAISYPages")
        let manifest = try DAISYAudioConverter.convertToAudioBook(from: provider, version: version, toDirectory: folder)
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent(AudioManifest.fileName))
        return folder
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
