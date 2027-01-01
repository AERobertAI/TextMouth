import XCTest
import ZIPFoundation
@testable import TextMouthArchives
@testable import TextMouthParsers

/// How the tracks of a DAISY talking book come out of its ZIP archive, in both
/// versions of DAISY.
final class DAISYAudioFileTests: XCTestCase {

    // MARK: - A Talking Book's Printed Pages

    /// A link offered instead of a media player cannot take the place of
    /// the real SMIL link. Ruby adds no second name to either entry (B404).
    func testNCCFollowsTheLinksThatBelongToTheSpokenLabels() throws {
        let html = """
        <html><body>
        <video><h2><a href="wrong.smil">Fallback</a></h2></video>
        <h1><audio><a href="wrong.smil">Listen</a></audio>\
        <a href="one.smil#start"><ruby>東京<rp>(</rp><rt>とうきょう</rt><rp>)</rp></ruby>駅</a></h1>
        <template><span class="page-normal"><a href="wrong.smil">9</a></span></template>
        <span class="page-normal"><audio><a href="wrong.smil">Page</a></audio>\
        <a href="one.smil#page"><ruby>十<rt>じゅう</rt></ruby></a></span>
        </body></html>
        """
        let ncc = try DAISY202NCCParser(html: html, file: "ncc.html").parse()
        XCTAssertEqual(ncc.headings.map(\.text), ["東京駅"])
        XCTAssertEqual(ncc.headings.map(\.href), ["one.smil#start"])
        XCTAssertEqual(ncc.pages.map(\.label), ["十"])
        XCTAssertEqual(ncc.pages.map(\.href), ["one.smil#page"])
    }

    /// A hidden heading or page, and those inside a hidden division, are no
    /// entries. The visible ones beside them still are (B490).
    func testNCCPassesOverHiddenEntries() throws {
        let html = """
        <html><body>
        <div hidden="hidden"><h1><a href="wrong.smil">Draft</a></h1><span class="page-normal"><a href="wrong.smil">8</a></span></div>
        <h1 HIDDEN><a href="wrong.smil">Old title</a></h1><h1><a href="one.smil#start">Title</a></h1>
        <span class="page-normal" hidden=""><a href="wrong.smil">9</a></span>
        <div><span class="page-normal"><a href="one.smil#page">10</a></span></div>
        </body></html>
        """
        let ncc = try DAISY202NCCParser(html: html, file: "ncc.html").parse()
        XCTAssertEqual(ncc.headings.map(\.text), ["Title"])
        XCTAssertEqual(ncc.headings.map(\.href), ["one.smil#start"])
        XCTAssertEqual(ncc.pages.map(\.label), ["10"])
        XCTAssertEqual(ncc.pages.map(\.href), ["one.smil#page"])
    }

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
        XCTAssertEqual(section.pageBreaks(characterCount: 12, duration: 1.26, limit: 2).map(\.label), ["3", "8"])
    }

    /// A bad line in a hand-edited manifest cannot hide a later page,
    /// consume its place in the limit, or leave a blank spoken label.
    func testManifestKeepsPagesAroundAnUnreadableEntry() throws {
        let text = """
        {"title":"Sewing","file":"one.mp3","startTime":0,"endTime":5,"pages":[
          {"label":"iv","clipIndex":0,"startTime":0},null,{"label":"85","clipIndex":"0","startTime":1},
          {"label":"  ","clipIndex":0,"startTime":1},{"label":"86","clipIndex":0,"startTime":2}
        ]}
        """
        let section = try JSONDecoder().decode(AudioSegment.self, from: Data(text.utf8))
        XCTAssertEqual(section.pageBreaks(characterCount: 50, duration: 5, limit: 2), [
            PageBreak(label: "iv", characterOffset: 0), PageBreak(label: "86", characterOffset: 20)
        ])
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

    /// The printed page, heading and ZIP may all spell one SMIL name
    /// differently. The same file lookup must lead them to one clock.
    func testAPlayAndAPageCanUseDifferentSpellingsOfOneSMILName() throws {
        for version in Self.versions {
            let zip = try pagedArchive(version, varyingCase: true)
            let section = try XCTUnwrap(DAISYAudioConverter.pageSections(in: zip).first)
            XCTAssertTrue(section.pages.contains { $0.label == "84" && $0.startTime == 5.5 })
        }
    }

    /// A DAISY book as the publisher sends it, with stand-in tracks.
    private func pagedArchive(_ version: DAISYVersion, varyingCase: Bool = false) throws -> URL {
        let targets = [
            ("normal", "Page 84", varyingCase ? "ONE%20PART.smil#t84" : "one%20part.smil#t84"),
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
        if varyingCase { files["One Part.SMIL"] = files.removeValue(forKey: "one part.smil") }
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

    // MARK: - Timed Words

    /// The words a recording reads come from the file of the book's text by
    /// way of another reader than the text does. In a book whose lines end
    /// inside its sentences, beside a tag or on both sides of one, both leave
    /// out the same spaces, so each timed sentence stands in the text, where a
    /// place in one is found in the other (B360).
    func testEachTimedSentenceStandsInTheBooksText() throws {
        let sentences = ["枕草子", "春は曙。やうやう白くなりゆく山ぎは、", "少し明りて、紫だちたる雲の細くたなびきたる。"]
        for version in Self.versions {
            let book = try timedBook(version, """
                  <sent id="s1">春は曙。やうやう
                    白くなりゆく<em>山ぎは</em>、</sent>
                  <sent id="s2">少し明りて、紫だちたる
                    <em>
                    雲
                    の
                    </em>
                    細くたなびきたる。</sent>
                """, reading: ["s1", "s2"])
            XCTAssertEqual(book.phrases, sentences, "\(version)")
            XCTAssertEqual(book.text, sentences[0] + "\n\n" + sentences[1] + sentences[2], "\(version)")
        }
    }

    /// A page's number is no word of a DAISY 3 book's text, which has a marker
    /// in its place and keeps the words on either side apart. So it is no timed
    /// word either, with a clip of its own or in the middle of a sentence, and
    /// that clip plays all the same.
    func testThePagesNumbersAreNoTimedWords() throws {
        let ferry = """
            <sent id="s1">The ferry<pagenum id="n1">11</pagenum>was late.</sent>
            <pagenum id="n2">12</pagenum>
            <sent id="s2">Nobody minded.</sent>
            """
        let dawn = """
            <sent id="s1">春は<pagenum id="n1"/>曙。</sent><pagenum id="n2">Page 12</pagenum>
            <sent id="s2">雲の
            細く</sent>
            """
        for (paragraph, phrases) in [(ferry, ["The ferry was late.", " Nobody minded."]), (dawn, ["春は曙。", "雲の細く"])] {
            let book = try timedBook(.daisy3, paragraph, reading: ["s1", "n1", "n2", "s2"])
            XCTAssertEqual(book.phrases, ["枕草子"] + phrases)
            XCTAssertEqual(book.text, "枕草子\n\n" + phrases.joined())
            XCTAssertEqual(book.seconds, 10)
        }
    }

    /// HTML knows none of these elements of DTBook, or means another by the
    /// name. The lines of a poem, the columns of a list's item, a picture's
    /// note, and an author under a title are as far apart in the timed words
    /// as in the book's text, and a Japanese title of two source lines is one
    /// in both. A title that a citation names is part of its sentence.
    func testDTBooksOwnElementsDivideTheTimedWordsAsTheText() throws {
        let book = try timedBook(.daisy3, """
            </p><poem id="a"><title>Terns</title><author>Anna</author><linegroup>
            <line><linenum>1</linenum>The gull is out</line><line>the tern is home</line>
            </linegroup></poem><poem id="b"><title>枕の
            草子</title><linegroup>
            <line>春は曙</line>
            <line>夏は夜</line>
            </linegroup></poem><list id="c"><li><lic>Boats</lic><lic>12</lic></li></list>
            <p id="d">See <cite><title>Terns</title> by <author>Anna</author></cite>.</p>
            <p id="e">One<prodnote>a map</prodnote>two</p><sidebar id="f"><hd>Nets</hd><p>Old men</p></sidebar><p>
            """, reading: ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(book.text, [
            "枕草子", "Terns", "Anna", "1 The gull is out", "the tern is home", "枕の草子", "春は曙", "夏は夜", "Boats 12",
            "See Terns by Anna.", "One", "a map", "two", "Nets", "Old men",
        ].joined(separator: "\n\n"))
        XCTAssertEqual(book.phrases.joined(separator: "\n\n"), book.text)
    }

    /// Page clips have duration but add no space inside a Japanese
    /// sentence. The first words after each keep their beginning time.
    func testTheTimedWordsAcrossAPageStillJoinThroughPunctuation() throws {
        for version in Self.versions {
            let number = version == .daisy3 ? "<pagenum id=\"n\">2</pagenum>" : "<span class=\"page-normal\" id=\"n\">2</span>"
            let entry = version == .daisy3 ? "" : "<span class=\"page-normal\"><a href=\"livre.smil#p3\">2</a></span>"
            for wrap in ["", "\n"] {
                let passage = "<sent id=\"s1\">春<span>—</span>\nは</sent>\(number)<sent id=\"s2\"><span>“</span>\(wrap)曙。”</sent>"
                let book = try timedBook(version, passage, reading: ["s1", "n", "s2"], pageEntries: entry)
                XCTAssertEqual(book.text, "枕草子\n\n春—は“曙。”", "\(version)")
                XCTAssertEqual(book.phrases, ["枕草子", "春—は", "“曙。”"], "\(version)")
                XCTAssertEqual(book.seconds, 8, "\(version)")
                XCTAssertEqual(book.starts, [0, 2, 6], "\(version)")
            }
        }
    }

    /// Where DTBook keeps the file's spacing, a page still separates
    /// the words. Both readers respect an explicit return to default spacing.
    func testATimedPageRespectsTheSpacingOfItsSurroundings() throws {
        for (tag, expected) in [
            ("code", "海 岸"), ("samp", "海 岸"), ("span xml:space=\"preserve\"", "海 岸"),
            ("code xml:space=\"default\"", "海岸")
        ] {
            let name = tag.prefix { $0 != " " }
            let paragraph = "<sent id=\"s\"><\(tag)>海<pagenum id=\"n\">11</pagenum>岸</\(name)></sent>"
            let book = try timedBook(.daisy3, paragraph, reading: ["s", "n"])
            XCTAssertEqual(book.text, "枕草子\n\n" + expected, tag)
            XCTAssertEqual(book.phrases, ["枕草子", expected], tag)
            XCTAssertEqual(book.starts, [0, 2], tag)
            XCTAssertEqual(book.seconds, 6, tag)
        }
    }

    /// In DAISY 2.02 any of the three page classes can name a recorded
    /// number. The recording keeps those two seconds. A sentence on the
    /// next page keeps its own time, and the number supplies no words.
    func testDAISY202PageClipsPlayWithoutAddingTimedWords() throws {
        for (kind, label) in [("normal", "11"), ("front", "xi"), ("special", "Plate A")] {
            let paragraph = """
            <sent id="s1">The ferry</sent><span class="first PAGE-\(kind) more" id="n"><b>\(label)</b></span>\
            <sent id="s2">was late.</sent>
            """
            let entry = "<span class=\"page-\(kind)\"><a href=\"livre.smil#p3\">\(label)</a></span>"
            let book = try timedBook(.daisy202, paragraph, reading: ["s1", "n", "s2"], pageEntries: entry)
            XCTAssertEqual(book.phrases, ["枕草子", "The ferry", " was late."], kind)
            XCTAssertEqual(book.text, "枕草子\n\nThe ferry was late.", kind)
            XCTAssertEqual(book.starts, [0, 2, 6], kind)
            XCTAssertEqual(book.seconds, 8, kind)
        }
    }

    /// Some books give only the NCC span a page class. Follow either a
    /// par or a text ID to the page's own label. A caption, a different
    /// number and words after a silent marker still have their own clips.
    func testNCCPageClipsLoseOnlyTheirOwnLabels() throws {
        let entries = """
        <span class="page-front"><a href="livre.smil#p3">11</a></span>
        <span class="page-special"><a href="livre.smil#t4">A-2</a></span>
        <span class="page-normal"><a href="livre.smil#p5">12</a></span>
        <span class="page-normal"><a href="livre.smil#p6">13</a></span>
        <span class="page-normal"><a href="livre.smil#silent">14</a></span>
        """
        let paragraph = """
        <sent id="s1">At noon.</sent><span id="a">xi.</span><span id="b">A-2</span>\
        <sent id="s2">Page 12</sent> <span id="s3">1984</span> <span id="s4">14</span>
        """
        let book = try timedBook(
            .daisy202, paragraph, reading: ["s1", "a", "b", "s2", "s3", "s4"], pageEntries: entries, silentBefore: "s4"
        )
        XCTAssertEqual(book.phrases, ["枕草子", "At noon.", " Page 12", " 1984", " 14"])
        XCTAssertEqual(book.text, "枕草子\n\nAt noon. Page 12 1984 14")
        XCTAssertEqual(book.starts, [0, 2, 8, 10, 12])
        XCTAssertEqual(book.seconds, 14)
    }

    /// An NCC entry can say "Page 12" where the book has only the number, in
    /// either numbering. That is the page's own label, another number isn't.
    func testANumberUnderAnEntryThatSaysPageIsNotRead() throws {
        let entry = "<span class=\"page-normal\"><a href=\"livre.smil#p3\">Page 12</a></span>"
        for (words, heard) in [("12", []), ("xii", []), ("Page 12", []), ("13", ["13"])] {
            let paragraph = "<sent id=\"s\">At noon.</sent> <sent id=\"n\">\(words)</sent>"
            let book = try timedBook(.daisy202, paragraph, reading: ["s", "n"], pageEntries: entry)
            XCTAssertEqual(book.text, "枕草子\n\n" + (["At noon."] + heard).joined(separator: " "), words)
            XCTAssertEqual(book.phrases, ["枕草子", "At noon."] + heard.map { " " + $0 }, words)
        }
    }

    /// A page entry can point at a picture. Its description is heard and
    /// timed, unless it is just the number of the page.
    func testAPageEntryNeverTakesAPicturesDescription() throws {
        let entry = "<span class=\"page-normal\"><a href=\"livre.smil#p3\">2</a></span>"
        let map = "<img src=\"map.png\" alt=\"Map\"/>"
        for (picture, words) in [
            ("<sent id=\"n\">\(map)</sent>", ["Map"]), ("<sent id=\"n\">2 \(map)</sent>", ["2 Map"]),
            ("<img id=\"n\" src=\"map.png\" alt=\"Map\"/>", ["Map"]), ("<sent id=\"n\"><img src=\"two.png\" alt=\"2\"/></sent>", []),
        ] {
            let book = try timedBook(.daisy202, "<sent id=\"s\">At noon.</sent> \(picture)", reading: ["s", "n"], pageEntries: entry)
            // A picture that the recording points at itself is a paragraph of its own.
            let space = picture.hasPrefix("<img") ? "\n\n" : " "
            XCTAssertEqual(book.text, "枕草子\n\n" + (["At noon."] + words).joined(separator: space), picture)
            XCTAssertEqual(book.phrases, ["枕草子", "At noon."] + words.map { " " + $0 }, picture)
        }
    }

    /// A chapter's name is often its number, and the first chapter begins on
    /// page 1. When the page's entry points at that heading, or at the
    /// sentence that is all of it, the name is heard and timed. The number of
    /// the page inside a heading is not, nor a heading of a page class.
    func testAPageEntryNeverTakesAChaptersNumber() throws {
        let entry = "<span class=\"page-normal\"><a href=\"livre.smil#p2\">1</a></span>"
        for (heading, words) in [
            ("<h2 id=\"n\">1</h2>", ["1"]), ("<h2 id=\"n\">I.</h2>", ["I."]), ("<h2><sent id=\"n\">1</sent></h2>", ["1"]),
            ("<h2 id=\"n\" class=\"page-normal\">1</h2>", []),
            ("<h2><span class=\"page-normal\" id=\"n\">1</span><sent id=\"s\">Boats</sent></h2>", ["Boats"]),
        ] {
            let book = try timedBook(.daisy202, "</p>\(heading)<p>", reading: heading.contains("Boats") ? ["n", "s"] : ["n"], pageEntries: entry)
            XCTAssertEqual(book.text, (["枕草子"] + words).joined(separator: "\n\n"), heading)
            XCTAssertEqual(book.phrases, ["枕草子"] + words, heading)
        }
    }

    /// The class alone identifies a number inside a narrated sentence,
    /// even in a book whose NCC has no page list. A similar class, a
    /// non-span, and an EPUB's use of the same class keep their words.
    func testDAISY202PageClassIsLocalToSpansInThatFormat() throws {
        let paragraph = """
        <sent id="s1">The ferry<span class="page-normal" id="n">11</span>was late. \
        <span class="page-normalized">12</span> <b class="page-normal">13</b></sent>
        """
        let book = try timedBook(.daisy202, paragraph, reading: ["s1", "n"])
        XCTAssertEqual(book.phrases, ["枕草子", "The ferry was late. 12 13"])
        XCTAssertEqual(book.seconds, 6)
        let epub = try EPUBNarratedDocument(html: paragraph, narrated: ["s1", "n"])
        XCTAssertEqual(epub.passages["n"]?.map(\.text), ["11"])
    }

    /// Words that no clip reads keep their place among the clips, in both
    /// versions of DAISY (FR113), and those before the first heading are
    /// marked as front matter. A page's number is no such passage.
    func testParagraphsWithoutAClipKeepTheirPlaces() throws {
        for (version, page) in [
            (DAISYVersion.daisy3, "<pagenum id=\"n\">11</pagenum>"), (.daisy202, "<span class=\"page-normal\" id=\"n\">11</span>"),
        ] {
            let paragraph = """
            <sent id="s1">The ferry left.</sent></p><p>\(page)</p><p>Nobody waved.</p>
            <p><sent id="s2">It rained.</sent></p><p>A note.
            """
            // Its second chapter begins with the first sentence.
            let book = try timedBook(version, paragraph, reading: ["s1", "s2"], before: "<p>Set in Harwich.</p>")
            XCTAssertEqual(book.phrases, ["枕草子", "The ferry left.", "It rained."], "\(version)")
            XCTAssertEqual(
                book.unrecorded, ["0.0@0: Set in Harwich. (front)", "1.0@4000: Nobody waved.", "1.0@6000: A note."], "\(version)"
            )
            XCTAssertEqual(try timedBook(version, "<sent id=\"s\">All read.</sent>", reading: ["s"]).unrecorded, [])
        }
    }

    /// A span of a page class that the NCC doesn't list can hold a sentence,
    /// as one does that its page forgot to close. Only a name as short as a
    /// page's leaves the timed words by its class.
    func testASentenceInAPageSpanKeepsItsTimedWords() throws {
        let sentence = "Page 12 of the printed book holds a map of the harbour."
        for (words, heard) in [(sentence, [" " + sentence]), ("Page 12", [])] {
            let paragraph = "<sent id=\"s\">At noon.</sent> <span class=\"page-normal\" id=\"n\">\(words)</span>"
            let book = try timedBook(.daisy202, paragraph, reading: ["s", "n"])
            XCTAssertEqual(book.phrases, ["枕草子", "At noon."] + heard)
            XCTAssertEqual(book.text, "枕草子\n\nAt noon. " + words)
            XCTAssertEqual(book.seconds, 6)
        }
    }

    /// Converts a book of one heading and one `paragraph` (its sentences are
    /// DTBook's `sent`), whose recording gives the heading and then each element
    /// of `ids` two seconds of its track. The markup `before` precedes them.
    /// - Returns: the words timed to each clip that has any, a blank line
    ///   between two paragraphs, the book's text, how many seconds of the
    ///   track it plays, the original start time of each clip with words, and
    ///   each passage that no clip reads as "chapter.clip@milliseconds: words",
    ///   marked when it is front matter.
    private func timedBook(
        _ version: DAISYVersion, _ paragraph: String, reading ids: [String], before: String = "", pageEntries: String = "",
        silentBefore: String? = nil
    ) throws -> (phrases: [String], text: String, seconds: Double, starts: [Double], unrecorded: [String]) {
        let page = version == .daisy3 ? "livre.xml" : "livre.html"
        let clips = (["h"] + ids).enumerated().map { index, id in
            // A silent par can point playback at the next clip without
            // that clip reading the number.
            let silent = id == silentBefore ? #"<par id="silent"><text src="livre.html#missing"/></par>"# : ""
            return """
            \(silent)<par id="p\(index + 1)"><text id="t\(index + 1)" src="\(page)#\(id)"/>\
            <audio src="Son/\u{C9}tape 1.mp3" clipBegin="\(2 * index)s" clipEnd="\(2 * index + 2)s"/></par>
            """
        }
        let words = "\(before)<h1 id=\"h\">枕草\n子</h1><p>\n\(paragraph)\n</p>"
        let files = Self.navigation(version, pageEntries: pageEntries).merging([
            "Son/\u{C9}tape 1.mp3": "first",
            "livre.smil": "<smil><body><seq>\(clips.joined())</seq></body></smil>",
            page: version == .daisy3
                ? "<dtbook xmlns=\"http://www.daisy.org/z3986/2005/dtbook/\"><book><bodymatter><level1>\(words)</level1></bodymatter></book></dtbook>"
                : "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body>\(words.replacingOccurrences(of: "sent", with: "span"))</body></html>",
        ]) { _, new in new }
        let zip = try makeTemporaryZip(prefix: "DAISYTimedWords", entries: files.mapValues { Data($0.utf8) })
        addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
        let provider = try ArchiveFileProvider(wholeArchive: Archive(url: zip, accessMode: .read), holdingToDeclaredSizes: true)

        let recording = try DAISYAudioConverter.convert(from: provider, version: version, toDirectory: makeSandboxDirectory("DAISYTimedWords"))
        let text = try MarkdownDocParser.parseChapter(markdown: DAISYParser.extractMarkdown(from: zip)).text
        let clipsPlayed = recording.manifest.segments?.flatMap(\.clips) ?? []
        return (
            recording.phrases.map { $0.passages.map(\.text).joined(separator: "\n\n") }, text,
            clipsPlayed.reduce(0) { $0 + $1.endTime - $1.startTime }, recording.phrases.map(\.clip.startTime),
            recording.unrecorded.map {
                "\($0.chapter).\($0.clip)@\($0.atMilliseconds): \($0.text)" + ($0.kind == .front ? " (front)" : "")
            }
        )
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
        assertMissingTrack(withOtherFile: "Son/Autre.mp3")
    }

    /// A different disc can hold a track of the same name. Substituting
    /// that recording would silently play the wrong words.
    func testAMissingTrackIsNotTakenFromAnotherFolder() {
        assertMissingTrack(withOtherFile: "Disque 2/\u{C9}tape 2.mp3")
    }

    /// Both DAISY versions must name the missing path, even with a spare track.
    private func assertMissingTrack(withOtherFile path: String) {
        let tracks = ["Son/\u{C9}tape 1.mp3": "first", path: "other"]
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

    // MARK: - A Large Track

    /// A text file just past the bound is a size refusal on both devices.
    func testASmallTextLimitNamesTheFileAndLimit() throws {
        let zip = try makeTemporaryZip(prefix: "DAISYSize", entries: ["track.smil": Data(count: 11)])
        defer { try? FileManager.default.removeItem(at: zip) }
        let provider = try ArchiveFileProvider(wholeArchive: Archive(url: zip, accessMode: .read), holdingToDeclaredSizes: true)
        let limits = ArchiveEntryLimits(audio: 100, text: 10)
        XCTAssertThrowsError(try ArchiveEntryLimits.$current.withValue(limits) {
            try provider.readFile(at: "track.smil")
        }) { error in
            XCTAssertEqual(error as? ArchiveEntryOverflow, .pastLimit(path: "track.smil", limit: 10))
            XCTAssertEqual(error.localizedDescription, "“track.smil” is too large. TextMouth reads up to \(ArchiveFigures.size(10)) per file.")
        }
    }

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

    /// A document named only by a silent SMIL group has no timed words
    /// to find it by. Its place comes from that group, even between two
    /// clips reading one document. A second reference must not repeat it.
    func testTextOnlyDocumentsFollowTheSMILBetweenTimedSentences() throws {
        for version in Self.versions {
            var files = Self.navigation(version)
            let suffix = version == .daisy202 ? "html" : "xml"
            files["livre.smil"] = """
                <smil><body><seq>
                <par><text src="start.\(suffix)"/></par>
                <par id="p1"><text src="main.\(suffix)#a"/><audio src="read.mp3" clipBegin="0s" clipEnd="1s"/></par>
                <par><text src="cue.\(suffix)"/></par>
                <par><audio src="read.mp3" clipBegin="1s" clipEnd="2s"/></par>
                <par><text src="notes.\(suffix)#first"/></par><par><text src="notes.\(suffix)#first"/></par>
                <par><text src="ncc.html"/></par><par><text src="missing.\(suffix)"/></par>
                <par id="p2"><text src="main.\(suffix)#b"/><audio src="read.mp3" clipBegin="2s" clipEnd="4s"/></par>
                <par><text src="notes.\(suffix)#last"/></par>
                <par><text src="unlisted.\(suffix)#missing"/></par>
                <par><text src="end.\(suffix)"/></par>
                </seq></body></smil>
                """
            files["read.mp3"] = "first"
            for (name, words) in [
                ("main", "<p id='a'>Read.</p><p id='b'>Again.</p>"),
                ("start", "<p>For Jo.</p>"), ("end", "<p>Printed in May.</p>"), ("cue", "<p>The bell.</p>"),
                ("notes", "<p id='first'>A note.</p><p id='last'>A second.</p>"), ("unlisted", "<p>Outside.</p>")
            ] {
                files[name + "." + suffix] = version == .daisy202
                    ? "<html><body>\(words)</body></html>"
                    : "<dtbook><book><bodymatter><level1>\(words)</level1></bodymatter></book></dtbook>"
            }
            let zip = try makeTemporaryZip(prefix: "DAISYSilent", entries: files.mapValues { Data($0.utf8) })
            addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
            let provider = try ArchiveFileProvider(wholeArchive: Archive(url: zip, accessMode: .read), holdingToDeclaredSizes: true)
            let book = try DAISYAudioConverter.convert(from: provider, version: version, toDirectory: makeSandboxDirectory("DAISYSilent"))
            XCTAssertEqual(book.phrases.flatMap(\.passages).map(\.text), ["Read.", "Again."], "\(version)")
            XCTAssertEqual(book.unrecorded.map(\.text), ["For Jo.", "The bell.", "A note.", "A second.", "Printed in May."], "\(version)")
            // The uncaptioned second must play between the cue and notes.
            XCTAssertEqual(book.unrecorded.map(\.atMilliseconds), [0, 1000, 2000, 4000, 4000], "\(version)")
            XCTAssertEqual(book.unrecorded.map(\.chapter), [0, 0, 0, 1, 1], "\(version)")
            XCTAssertEqual(book.unrecorded.map(\.kind), [.front, .text, .text, .text, .text], "\(version)")
        }
    }

    /// The files of the book besides its tracks. Its SMIL file writes the
    /// first track's name escaped, as many producers do.
    private static func navigation(_ version: DAISYVersion, pageEntries: String = "") -> [String: String] {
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
            <h1><a href="livre.smil#p1">Plier</a></h1><h1><a href="livre.smil#p2">Presser</a></h1>\(pageEntries)</body></html>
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

    // MARK: - Package File Finders

    /// The NCC, OPF, and NCX finders match case-insensitively, keep the
    /// listing's order when two exist, and refuse names that only end in
    /// `ncc.html` (R28).
    func testPackageFileFindersMatchWholeNCCNameAndKeepOrder() {
        XCTAssertNil(DAISYParser.nccPath(in: []))
        XCTAssertNil(DAISYParser.nccPath(in: ["xncc.html", "book/appendix_ncc.htm", "ncc.html.bak"]))
        XCTAssertEqual(DAISYParser.nccPath(in: ["xncc.html", "book/NCC.HTM", "ncc.html"]), "book/NCC.HTM")
        XCTAssertEqual(DAISYParser.opfPath(in: ["notes.txt", "first.OPF", "second.opf"]), "first.OPF")
        XCTAssertNil(DAISYParser.opfPath(in: ["notes.txt"]))
        XCTAssertEqual(DAISYParser.ncxPath(in: ["notes.txt", "first.NCX", "second.ncx"]), "first.NCX")
        XCTAssertNil(DAISYParser.ncxPath(in: ["notes.txt"]))
    }

    /// A file such as `xncc.html` listed before the real `ncc.html` must not
    /// be read as the book's navigation file by text extraction, metadata
    /// reading, or audio conversion (R28).
    func testFileEndingInNCCHtmlIsNotTakenForTheNavigationFile() throws {
        struct OrderedProvider: DAISYFileProvider {
            let paths: [String]
            let files: [String: Data]
            func listFiles() -> [String] { paths }
            func readFile(at path: String) throws -> Data {
                guard let data = files[path] else { throw DAISYParserError.fileNotFound(path) }
                return data
            }
            func copyFile(at path: String, to destination: URL) throws { try readFile(at: path).write(to: destination) }
        }

        let files: [String: String] = [
            "xncc.html": "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><meta name=\"dc:title\" content=\"Decoy\"/></head><body><p>Not the index.</p></body></html>",
            "ncc.html": "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><meta name=\"dc:title\" content=\"Le carnet\"/></head><body><h1><a href=\"livre.smil#p1\">Plier</a></h1></body></html>",
            "livre.smil": "<smil><body><seq><par id=\"p1\"><text src=\"content.html#t1\"/><audio src=\"a.mp3\" clip-begin=\"npt=0s\" clip-end=\"npt=4s\"/></par></seq></body></smil>",
            "content.html": "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p id=\"t1\">Fold along the seam.</p></body></html>",
            "a.mp3": "audio"
        ]
        let provider = OrderedProvider(
            paths: ["xncc.html", "ncc.html", "livre.smil", "content.html", "a.mp3"],
            files: files.mapValues { Data($0.utf8) }
        )

        let markdown = try DAISYParser.extractDAISY202Markdown(from: provider)
        // Markdown writes the sentence's full stop with a backslash.
        XCTAssertTrue(markdown.contains("Fold along the seam"), markdown)
        XCTAssertEqual(try DAISYParser.readMetadata(in: provider)?.title, "Le carnet")

        let folder = try makeSandboxDirectory("DAISYAudioFiles-xncc")
        let manifest = try DAISYAudioConverter.convertToAudioBook(from: provider, version: .daisy202, toDirectory: folder)
        XCTAssertEqual(manifest.segments?.map(\.title), ["Plier"])
    }
}
