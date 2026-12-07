import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A talking book's heading levels and each section's name clip (FMT63, D1):
/// what the DAISY converter keeps of a book's h1 to h6 or navigation depth,
/// and of the audio that speaks each heading, and what the audiobook reader
/// makes of the levels. Nothing is transcribed here; the name clips are only
/// recorded, in manifest.json, for a later step.
///
/// Packages are built in memory from the fixtures of
/// `DAISYMultiClipSectionTests`, with stand-in audio the conversion copies
/// without decoding, except in the end-to-end tests, whose audio is silent
/// WAV files.
final class DAISYTalkingBookLevelsTests: XCTestCase {

    private typealias Fixtures = DAISYMultiClipSectionTests

    // MARK: - DAISY 2.02

    /// An NCC's h1 to h3 give the sections' levels, and each section's name
    /// clip is the narrator's first phrase at its heading, here its heading's
    /// own `par`: the heading spoken, and nothing of the body that follows.
    func testDAISY202HeadingsKeepTheirLevelsAndTheirOwnClips() throws {
        let manifest = try convertDAISY202(
            headings: [
                (1, "Part One", "part1.smil#p1"), (2, "Chapter One", "part1.smil#p3"),
                (3, "Scene One", "part1.smil#p5"), (2, "Chapter Two", "part2.smil#q1"),
                (1, "Part Two", "part2.smil#q3")
            ],
            smilFiles: [
                "part1.smil": Fixtures.smil202([
                    ("p1", "a.mp3", 0, 2), ("p2", "a.mp3", 2, 10),
                    ("p3", "a.mp3", 10, 13), ("p4", "a.mp3", 13, 20),
                    ("p5", "a.mp3", 20, 22), ("p6", "a.mp3", 22, 30)
                ]),
                "part2.smil": Fixtures.smil202([
                    ("q1", "b.mp3", 0, 3), ("q2", "b.mp3", 3, 9),
                    ("q3", "b.mp3", 9, 11), ("q4", "b.mp3", 11, 15)
                ])
            ]
        )

        let segments = try XCTUnwrap(manifest.segments)
        XCTAssertEqual(segments.map(\.title), ["Part One", "Chapter One", "Scene One", "Chapter Two", "Part Two"])
        XCTAssertEqual(segments.map(\.level), [1, 2, 3, 2, 1])
        XCTAssertEqual(segments.map(\.nameClip), [
            AudioClip(file: "a.mp3", startTime: 0, endTime: 2),
            AudioClip(file: "a.mp3", startTime: 10, endTime: 13),
            AudioClip(file: "a.mp3", startTime: 20, endTime: 22),
            AudioClip(file: "b.mp3", startTime: 0, endTime: 3),
            AudioClip(file: "b.mp3", startTime: 9, endTime: 11)
        ])
        // The sections themselves are as they always were: each plays from
        // its heading to the next.
        XCTAssertEqual(segments.map(\.startTime), [0, 10, 20, 0, 9])
        XCTAssertEqual(segments.map(\.endTime), [10, 20, 30, 9, 15])
    }

    /// Some producers put a whole section in its heading's `par`, in a `seq`
    /// of phrases, as one research sample does for every heading (2 to 38
    /// phrases, 6 to 222 seconds, the heading's words in the first): the
    /// name clip is the first phrase alone, not the stretch it begins,
    /// which the section plays joined.
    func testAHeadingParHoldingTheWholeSectionGivesItsFirstPhrase() throws {
        let smil = """
        <?xml version="1.0" encoding="utf-8"?>
        <smil><body><seq>
        <par id="w1"><text src="content.html#w1"/><seq>
        <audio src="a.mp3" clip-begin="npt=0.000s" clip-end="npt=2.000s"/>
        <audio src="a.mp3" clip-begin="npt=2.000s" clip-end="npt=4.000s"/>
        <audio src="b.mp3" clip-begin="npt=0.000s" clip-end="npt=5.000s"/>
        </seq></par>
        <par id="w2"><text src="content.html#w2"/><audio src="c.mp3" clip-begin="npt=0.000s" clip-end="npt=6.000s"/></par>
        </seq></body></smil>
        """

        let manifest = try convertDAISY202(
            headings: [(1, "Opening", "part1.smil#w1"), (1, "Closing", "part1.smil#w2")],
            smilFiles: ["part1.smil": smil]
        )

        let segments = try XCTUnwrap(manifest.segments)
        let opening = try XCTUnwrap(segments.first)
        let closing = try XCTUnwrap(segments.last)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(opening.clips, [
            AudioClip(file: "a.mp3", startTime: 0, endTime: 4), AudioClip(file: "b.mp3", startTime: 0, endTime: 5)
        ])
        XCTAssertEqual(opening.nameClip, AudioClip(file: "a.mp3", startTime: 0, endTime: 2))
        XCTAssertEqual(closing.nameClip, AudioClip(file: "c.mp3", startTime: 0, endTime: 6))
    }

    /// A heading that points at the `text` inside its `par`, not at the `par`
    /// itself, is still named by that `par`'s audio.
    func testAHeadingPointingAtItsTextIsNamedByItsPar() throws {
        let smil = """
        <?xml version="1.0" encoding="utf-8"?>
        <smil><body><seq>
        <par id="p1"><text id="t1" src="content.html#t1"/><audio src="a.mp3" clip-begin="npt=0.000s" clip-end="npt=3.000s"/></par>
        <par id="p2"><text id="t2" src="content.html#t2"/><audio src="a.mp3" clip-begin="npt=3.000s" clip-end="npt=9.000s"/></par>
        </seq></body></smil>
        """

        let manifest = try convertDAISY202(
            headings: [(1, "Opening", "part1.smil#t1")],
            smilFiles: ["part1.smil": smil]
        )

        XCTAssertEqual(manifest.segments?.first?.nameClip, AudioClip(file: "a.mp3", startTime: 0, endTime: 3))
    }

    /// An NCC's part heading that points where its first chapter's does has
    /// no audio of its own: it opens the chapter's section at its own level,
    /// so moving by level 1 still reaches the part. The section's name clip
    /// is the narrator's first phrase there, and the part has none, that
    /// phrase being its chapter's.
    func testAPartHeadingAtItsFirstChaptersStartOpensThatSection() throws {
        let manifest = try convertDAISY202(
            headings: [
                (1, "Part One", "part1.smil#p1"), (2, "Chapter One", "part1.smil#p1"),
                (2, "Chapter Two", "part1.smil#p3")
            ],
            smilFiles: ["part1.smil": Fixtures.smil202([
                ("p1", "a.mp3", 0, 2), ("p2", "a.mp3", 2, 10), ("p3", "a.mp3", 10, 12), ("p4", "a.mp3", 12, 20)
            ])]
        )

        let segments = try XCTUnwrap(manifest.segments)
        XCTAssertEqual(segments.map(\.title), ["Chapter One", "Chapter Two"])
        XCTAssertEqual(segments.map(\.level), [2, 2])
        XCTAssertEqual(segments.map(\.headingsBefore), [[AudioSectionHeading(title: "Part One", level: 1)], []])
        XCTAssertEqual(segments.map(\.nameClip), [
            AudioClip(file: "a.mp3", startTime: 0, endTime: 2), AudioClip(file: "a.mp3", startTime: 10, endTime: 12)
        ])
        XCTAssertEqual(segments.map(\.clips), [
            [AudioClip(file: "a.mp3", startTime: 0, endTime: 10)], [AudioClip(file: "a.mp3", startTime: 10, endTime: 20)]
        ])
    }

    // MARK: - DAISY 3

    /// An NCX's nesting gives the sections' levels, and a label's audio is
    /// the section's name clip, whether the label also has text or is audio
    /// alone; a label of text alone is named by its section's first clip,
    /// as an NCC heading is. The label audio's files are copied beside the
    /// book's other audio, though no section plays them.
    func testDAISY3NestingAndLabelAudioGiveLevelsAndNameClips() throws {
        let ncx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
        <navPoint id="n1"><navLabel><text>Part One</text>
        <audio src="names/n1.mp3" clipBegin="0:00:00.000" clipEnd="0:00:02.500"/></navLabel>
        <content src="content/part1.smil#p1"/>
          <navPoint id="n2"><navLabel>
          <audio src="names/n2.mp3" clipBegin="0:00:01.000" clipEnd="0:00:03.000"/></navLabel>
          <content src="content/part1.smil#p2"/></navPoint>
        </navPoint>
        <navPoint id="n3"><navLabel><text>Part Two</text></navLabel><content src="content/part1.smil#p3"/></navPoint>
        </navMap></ncx>
        """
        var files = Fixtures.daisy3Files(
            headings: [],
            smilFiles: ["content/part1.smil": Fixtures.smil([("p1", "a.mp3", 0, 10), ("p2", "a.mp3", 10, 20), ("p3", "a.mp3", 20, 30)])]
        )
        files["navigation.ncx"] = ncx
        files["names/n1.mp3"] = "stand-in name"
        files["names/n2.mp3"] = "stand-in name"
        let audioDirectory = try makeAudioDirectory()

        let manifest = try DAISYAudioConverter.convertToAudioBook(
            from: InMemoryDAISYPackage(files), version: .daisy3, toDirectory: audioDirectory
        )

        let segments = try XCTUnwrap(manifest.segments)
        // The audio-only label is named by its place among the headings.
        XCTAssertEqual(segments.map(\.title), ["Part One", DAISYAudioWording.untitledSection(number: 2), "Part Two"])
        XCTAssertEqual(DAISYAudioWording.untitledSection(number: 2), "Section 2")
        XCTAssertEqual(segments.map(\.level), [1, 2, 1])
        XCTAssertEqual(segments.map(\.nameClip), [
            AudioClip(file: "n1.mp3", startTime: 0, endTime: 2.5),
            AudioClip(file: "n2.mp3", startTime: 1, endTime: 3),
            AudioClip(file: "a.mp3", startTime: 20, endTime: 30)
        ])
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: audioDirectory.path).sorted(),
            ["a.mp3", "b.mp3", "c.mp3", "d.mp3", "intro.mp3", "n1.mp3", "n2.mp3"]
        )
    }

    /// An NCX part that points where its first chapter does opens that
    /// chapter's section, at its depth, named by its label's audio. A label
    /// that is audio alone is numbered by its place among the book's
    /// headings, the part's counted with the rest.
    func testAnNCXPartAtItsFirstChaptersStartOpensThatSection() throws {
        let ncx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
        <navPoint id="n1"><navLabel>
        <audio src="names/n1.mp3" clipBegin="0:00:00.000" clipEnd="0:00:02.000"/></navLabel>
        <content src="content/part1.smil#p1"/>
          <navPoint id="n2"><navLabel><text>Chapter One</text></navLabel><content src="content/part1.smil#p1"/></navPoint>
          <navPoint id="n3"><navLabel>
          <audio src="names/n3.mp3" clipBegin="0:00:00.000" clipEnd="0:00:01.500"/></navLabel>
          <content src="content/part1.smil#p2"/></navPoint>
        </navPoint>
        </navMap></ncx>
        """
        var files = Fixtures.daisy3Files(
            headings: [],
            smilFiles: ["content/part1.smil": Fixtures.smil([("p1", "a.mp3", 0, 10), ("p2", "a.mp3", 10, 20)])]
        )
        files["navigation.ncx"] = ncx
        files["names/n1.mp3"] = "stand-in name"
        files["names/n3.mp3"] = "stand-in name"

        let manifest = try DAISYAudioConverter.convertToAudioBook(
            from: InMemoryDAISYPackage(files), version: .daisy3, toDirectory: try makeAudioDirectory()
        )

        let segments = try XCTUnwrap(manifest.segments)
        XCTAssertEqual(segments.map(\.title), ["Chapter One", DAISYAudioWording.untitledSection(number: 3)])
        XCTAssertEqual(segments.map(\.level), [2, 2])
        XCTAssertEqual(segments.map(\.headingsBefore), [
            [AudioSectionHeading(
                title: DAISYAudioWording.untitledSection(number: 1),
                level: 1,
                nameClip: AudioClip(file: "n1.mp3", startTime: 0, endTime: 2)
            )],
            []
        ])
        XCTAssertEqual(segments.map(\.nameClip), [
            AudioClip(file: "a.mp3", startTime: 0, endTime: 10),
            AudioClip(file: "n3.mp3", startTime: 0, endTime: 1.5)
        ])
    }

    /// A label whose audio file the package lacks gives no name clip of its
    /// own, so a clip the manifest names is always a file the book holds:
    /// the section is named by its first clip instead, and keeps its text
    /// name.
    func testALabelsMissingAudioFileLeavesTheFirstClip() throws {
        let ncx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
        <navPoint id="n1"><navLabel><text>Opening</text>
        <audio src="names/missing.mp3" clipBegin="0:00:00.000" clipEnd="0:00:02.000"/></navLabel>
        <content src="content/part1.smil#p1"/></navPoint>
        </navMap></ncx>
        """
        var files = Fixtures.daisy3Files(
            headings: [], smilFiles: ["content/part1.smil": Fixtures.smil([("p1", "a.mp3", 0, 10)])]
        )
        files["navigation.ncx"] = ncx

        let manifest = try DAISYAudioConverter.convertToAudioBook(
            from: InMemoryDAISYPackage(files), version: .daisy3, toDirectory: try makeAudioDirectory()
        )

        XCTAssertEqual(manifest.segments?.map(\.title), ["Opening"])
        XCTAssertEqual(manifest.segments?.map(\.nameClip), [AudioClip(file: "a.mp3", startTime: 0, endTime: 10)])
    }

    /// A DAISY 3 heading whose label is text alone is named by the first
    /// phrase its section plays, as an NCC heading is: a navPoint points at
    /// the start of its part of the book, which its heading spoken begins.
    /// The phrase alone, not the stretch the section plays joined.
    func testDAISY3TextLabelIsNamedByItsFirstPhrase() throws {
        let manifest = try DAISYAudioConverter.convertToAudioBook(
            from: InMemoryDAISYPackage(Fixtures.daisy3Files(
                headings: [("Opening", "content/part1.smil#p1")],
                smilFiles: ["content/part1.smil": Fixtures.smil([("p1", "a.mp3", 0, 4), ("p2", "a.mp3", 4, 10)])]
            )),
            version: .daisy3,
            toDirectory: try makeAudioDirectory()
        )

        XCTAssertEqual(manifest.segments?.map(\.clips), [[AudioClip(file: "a.mp3", startTime: 0, endTime: 10)]])
        XCTAssertEqual(manifest.segments?.map(\.nameClip), [AudioClip(file: "a.mp3", startTime: 0, endTime: 4)])
        XCTAssertEqual(manifest.segments?.map(\.level), [1])
    }

    /// An NCX nested deeper than six levels gives its deepest sections level
    /// 6, the deepest a heading goes.
    func testNavigationDeeperThanSixLevelsStopsAtLevelSix() throws {
        let depth = 8
        let opening = (1...depth).map { "<navPoint id=\"n\($0)\"><navLabel><text>Level \($0)</text></navLabel><content src=\"content/part1.smil#p\($0)\"/>" }
        let ncx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
        \(opening.joined(separator: "\n"))
        \(String(repeating: "</navPoint>", count: depth))
        </navMap></ncx>
        """
        let clips = (1...depth).map { ("p\($0)", "a.mp3", Double($0), Double($0 + 1)) }
        var files = Fixtures.daisy3Files(headings: [], smilFiles: ["content/part1.smil": Fixtures.smil(clips)])
        files["navigation.ncx"] = ncx

        let manifest = try DAISYAudioConverter.convertToAudioBook(
            from: InMemoryDAISYPackage(files), version: .daisy3, toDirectory: try makeAudioDirectory()
        )

        XCTAssertEqual(manifest.segments?.map(\.level), [1, 2, 3, 4, 5, 6, 6, 6])
    }

    // MARK: - The NCX Parser

    /// A navPoint's label audio is read beside its text, in the NCX's own
    /// file names; a point whose label is audio alone is kept, with an empty
    /// label; a point whose label has neither, or that has no destination,
    /// is left out as before.
    func testNCXParserReadsLabelAudioAndKeepsAudioOnlyLabels() throws {
        let data = Data("""
        <ncx><docTitle><text>Harbor</text><audio src="title.mp3"/></docTitle><navMap>
        <navPoint><navLabel><text>One</text><audio src="n/one.mp3" clip-begin="npt=1.5s" clip-end="npt=4s"/></navLabel><content src="a.smil#a"/>
          <navPoint><navLabel><audio src="n/two.mp3" clipBegin="0:00:02.000"/></navLabel><content src="a.smil#b"/></navPoint>
        </navPoint>
        <navPoint><navLabel><text>Three</text></navLabel><content src="a.smil#c"/></navPoint>
        <navPoint><navLabel></navLabel><content src="a.smil#d"/></navPoint>
        <navPoint><navLabel><audio src="n/five.mp3"/></navLabel></navPoint>
        </navMap></ncx>
        """.utf8)

        let points = try DAISYNCXParser(data: data, file: "book.ncx").parse()

        XCTAssertEqual(points.map(\.label), ["One", "", "Three"])
        XCTAssertEqual(points.map(\.level), [1, 2, 1])
        XCTAssertEqual(points.map { $0.labelAudio?.file }, ["n/one.mp3", "n/two.mp3", nil])
        let first = try XCTUnwrap(points.first)
        let second = try XCTUnwrap(points.dropFirst().first)
        XCTAssertEqual(first.labelAudio?.startTime, 1.5)
        XCTAssertEqual(first.labelAudio?.endTime, 4)
        XCTAssertEqual(second.labelAudio?.startTime, 2)
        XCTAssertEqual(second.labelAudio?.endTime, 0)
    }

    // MARK: - The Reader

    /// A converted book's sections reach the reader as headings at the
    /// levels the book gave them: parsed, indexed (the index valid), and
    /// listed by the index as the heading navigator lists them.
    func testTheReaderGetsTheBooksHeadingLevels() async throws {
        let audioDirectory = try convertWAVBook()

        let parsed = try await AudioBookParser.parseDirectory(url: audioDirectory)
        let index = BookContentIndex.build(
            from: parsed.content,
            format: .audio,
            audioFilePaths: parsed.filePaths,
            audioSegments: parsed.segments,
            audioBaseURL: audioDirectory
        )

        XCTAssertEqual(parsed.content.chapters.map { $0.headings.map(\.level) }, [[1], [2], [1]])
        XCTAssertEqual(parsed.content.chapters.map(\.title), ["Part One", "Chapter One", "Part Two"])
        XCTAssertEqual(index.allHeadings.map(\.level), [1, 2, 1])
        XCTAssertNil(index.validationFailure(for: .audio, audioBaseURL: audioDirectory))
        XCTAssertEqual(parsed.segments?.map(\.nameClip?.file), ["a.wav", "a.wav", "a.wav"])
    }

    /// A part heading that opens its first chapter's section reaches the
    /// reader as a heading of its own, at its level, before the chapter's,
    /// both at the section's start, so moving by level 1 reaches the part:
    /// parsed, indexed (the index valid), and restored from the index.
    func testAPartOpeningASectionReachesTheReaderAsItsOwnHeading() async throws {
        let audioDirectory = try convertWAVBook(headings: [
            (1, "Part One", "part1.smil#p1"), (2, "Chapter One", "part1.smil#p1"), (1, "Part Two", "part1.smil#p5")
        ])

        let parsed = try await AudioBookParser.parseDirectory(url: audioDirectory)
        let index = BookContentIndex.build(
            from: parsed.content,
            format: .audio,
            audioFilePaths: parsed.filePaths,
            audioSegments: parsed.segments,
            audioBaseURL: audioDirectory
        )

        let headingTexts = [["Part One", "Chapter One"], ["Part Two"]]
        XCTAssertEqual(parsed.content.chapters.map { $0.headings.map(\.text) }, headingTexts)
        XCTAssertEqual(parsed.content.chapters.map { $0.headings.map(\.level) }, [[1, 2], [1]])
        XCTAssertEqual(parsed.content.chapters.map { $0.headings.map(\.characterOffset) }, [[0, 0], [0]])
        XCTAssertEqual(parsed.content.chapters.map(\.title), ["Chapter One", "Part Two"])
        XCTAssertEqual(index.allHeadings.map(\.level), [1, 2, 1])
        XCTAssertNil(index.validationFailure(for: .audio, audioBaseURL: audioDirectory))
        let restored = try XCTUnwrap(index.makeAudioDocumentContent(title: "Harbor Soundings", author: "Odile Marchetti"))
        XCTAssertEqual(restored.chapters.map { $0.headings.map(\.text) }, headingTexts)
        XCTAssertEqual(index.restoredAudioSegments()?.map(\.title), ["Chapter One", "Part Two"])
    }

    /// A heading listed twice at one place, by a book's navigation or by a
    /// manifest edited by hand, reaches the reader once, the section's own
    /// heading last: two headings of one title and level at one place are
    /// one heading, which the reader's list of headings keys by identity.
    func testAHeadingListedTwiceAtOnePlaceReachesTheReaderOnce() async throws {
        let audioDirectory = try convertWAVBook()
        let manifest = #"{"segments":[{"endTime":2,"file":"a.wav","startTime":0,"title":"Part One","headingsBefore":["#
            + #"{"title":"Part One"},{"title":"Book One"},{"title":"Book One"}]},"#
            + #"{"endTime":6,"file":"a.wav","level":2,"startTime":2,"title":"Chapter One","#
            + #""headingsBefore":[{"title":"Chapter One","level":2}]}],"title":"Harbor Soundings"}"#
        try Data(manifest.utf8).write(to: audioDirectory.appendingPathComponent("manifest.json"))

        let parsed = try await AudioBookParser.parseDirectory(url: audioDirectory)

        XCTAssertEqual(parsed.content.chapters.map { $0.headings.map(\.text) }, [["Book One", "Part One"], ["Chapter One"]])
        let ids = parsed.content.chapters.flatMap(\.headings).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    /// A book imported before sections had levels, its manifest as the
    /// converter then wrote it, reads with every section a level 1 heading,
    /// as it always did: nothing in it changes until it is imported again.
    func testABookImportedBeforeLevelsKeepsEveryHeadingAtLevelOne() async throws {
        let audioDirectory = try convertWAVBook()
        let old = #"{"segments":[{"endTime":1,"file":"a.wav","startTime":0,"title":"Part One"},"#
            + #"{"endTime":3,"file":"a.wav","startTime":2,"title":"Chapter One"},"#
            + #"{"endTime":5,"file":"a.wav","startTime":4,"title":"Part Two"}],"title":"Harbor Soundings"}"#
        try Data(old.utf8).write(to: audioDirectory.appendingPathComponent("manifest.json"))

        let parsed = try await AudioBookParser.parseDirectory(url: audioDirectory)

        XCTAssertEqual(parsed.content.chapters.map { $0.headings.map(\.level) }, [[1], [1], [1]])
        XCTAssertEqual(parsed.segments?.map(\.level), [1, 1, 1])
    }

    // MARK: - Fixtures

    /// Convert a DAISY 2.02 book of `headings` (level, title, target in the
    /// NCC) and `smilFiles`, with stand-in audio, into a new folder.
    private func convertDAISY202(
        headings: [(Int, String, String)],
        smilFiles: [String: String]
    ) throws -> AudioManifest {
        try DAISYAudioConverter.convertToAudioBook(
            from: InMemoryDAISYPackage(Self.daisy202Files(headings: headings, smilFiles: smilFiles)),
            version: .daisy202,
            toDirectory: try makeAudioDirectory()
        )
    }

    /// The files of a DAISY 2.02 book: its NCC, with one `h1` to `h6` link
    /// per heading, the SMIL files, and stand-in audio.
    private static func daisy202Files(headings: [(Int, String, String)], smilFiles: [String: String]) -> [String: String] {
        let entries = headings.map { level, title, target in
            "<h\(level)><a href=\"\(target)\">\(title)</a></h\(level)>"
        }
        let ncc = """
        <?xml version="1.0" encoding="utf-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml"><head>
        <meta name="dc:title" content="Harbor Soundings"/>
        <meta name="dc:creator" content="Odile Marchetti"/>
        </head><body>
        \(entries.joined(separator: "\n"))
        </body></html>
        """
        return smilFiles
            .merging(["ncc.html": ncc]) { smil, _ in smil }
            .merging(Fixtures.standInAudio(prefix: "")) { text, _ in text }
    }

    /// Convert a DAISY 2.02 book of silent WAV files, six seconds in one
    /// file of six one-second pars, p1 to p6, at which `headings` (level,
    /// title, target in the NCC) point, into a new folder, and write its
    /// manifest.json there as an import does. By default three headings
    /// (levels 1, 2, 1), each followed by a second of body.
    private func convertWAVBook(
        headings: [(Int, String, String)] = [
            (1, "Part One", "part1.smil#p1"), (2, "Chapter One", "part1.smil#p3"), (1, "Part Two", "part1.smil#p5")
        ]
    ) throws -> URL {
        let audioDirectory = try makeAudioDirectory()
        let source = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: source) }
        try AudioTestFixtures.writeSilence(to: source.appendingPathComponent("a.wav"), duration: 6)
        let files = Self.daisy202Files(
            headings: headings,
            smilFiles: ["part1.smil": Fixtures.smil202([
                ("p1", "a.wav", 0, 1), ("p2", "a.wav", 1, 2), ("p3", "a.wav", 2, 3),
                ("p4", "a.wav", 3, 4), ("p5", "a.wav", 4, 5), ("p6", "a.wav", 5, 6)
            ])]
        )
        // The stand-in audio is replaced by the real file where the SMIL files name it.
        let package = InMemoryDAISYPackage(
            text: files.filter { !$0.key.hasSuffix(".mp3") },
            binary: ["a.wav": try Data(contentsOf: source.appendingPathComponent("a.wav"))]
        )
        let manifest = try DAISYAudioConverter.convertToAudioBook(
            from: package, version: .daisy202, toDirectory: audioDirectory
        )
        try JSONEncoder().encode(manifest).write(to: audioDirectory.appendingPathComponent("manifest.json"))
        return audioDirectory
    }

    /// A new, empty folder for converted audio, removed when the test ends.
    private func makeAudioDirectory() throws -> URL {
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
}
