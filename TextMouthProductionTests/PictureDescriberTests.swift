import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Describing a book's pictures end to end, with a scripted evidence
/// reader and a scripted sentence writer in place of Vision and the
/// language model: what one picture's description holds, when the model's
/// sentence is used, what a second run and a book read again keep, how an
/// edit makes a description the user's own, and an EPUB whose described
/// pictures are written into its text.
final class PictureDescriberTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when capturing failed in set-up.
        sandbox?.restore()
    }

    /// A picture of the book whose file is a plain PNG of gray level
    /// `gray`, large enough to describe.
    private func picture(gray: CGFloat, chapter: Int = 0, order: Int = 0) throws -> BookPicture {
        let bytes = try DrawnPictures.plainPNG(width: 80, height: 60, gray: gray)
        return BookPicture(digest: BookPicture.digest(of: bytes), bytes: bytes, chapter: chapter, order: order)
    }

    // MARK: - One Picture

    /// A description from the facts alone holds the template's words, the
    /// computer's mark, where the picture stands, and what made it.
    func testADescriptionFromTheFactsAlone() async throws {
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart))
        let picture = try picture(gray: 0.4, chapter: 3, order: 2)

        let description = try await value { try await describer.description(of: picture) }

        let made = try XCTUnwrap(description)
        XCTAssertEqual(made.digest, picture.digest)
        XCTAssertTrue(PictureDescriptionRecord.isDigest(made.digest))
        XCTAssertEqual(made.source, .machine)
        XCTAssertEqual(made.mark, "Image, described by the computer:")
        XCTAssertEqual(made.text, "A chart or diagram. Text in the image: Quarterly sales, Q1, Q2, Q3, Q4.")
        XCTAssertEqual(made.line, "Image, described by the computer: " + made.text)
        XCTAssertEqual([made.chapter, made.order], [3, 2])
        XCTAssertEqual(made.tier, .facts)
        XCTAssertEqual(made.engine, "Vision")
        XCTAssertEqual(made.system, "macOS 26.3.1")
        XCTAssertEqual(made.language, "en")
        XCTAssertEqual(made.createdAt, PictureFixtures.date)
        XCTAssertEqual(made.evidence, PictureFixtures.chart)
        XCTAssertNil(made.editedAt)
    }

    /// With no facts and a text-only model, there is still no description.
    func testAPictureWithNothingFoundReadsNoDescription() async throws {
        let writer = ScriptedSentenceWriter(outcome: .sentence("A view of something."))
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureEvidence()), writer: writer)
        let picture = try picture(gray: 0.4)

        let described = try await value { try await describer.description(of: picture) }
        let made = try XCTUnwrap(described)

        XCTAssertEqual(made.text, "")
        XCTAssertEqual(made.line, "Image, no description.")
        XCTAssertEqual(made.tier, .facts)
        XCTAssertEqual(writer.requests, [])
        XCTAssertEqual(writer.captionCount, 0)
    }

    /// Bytes that are no picture, and a picture too small to be more than
    /// decoration, get no description; the reader is not asked about them.
    func testWhatIsNoPictureOrTooSmallIsNotDescribed() async throws {
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let describer = PictureFixtures.describer(reader: reader)
        let rule = try DrawnPictures.plainPNG(width: 400, height: 4)
        let notAPicture = Data("not a picture".utf8)

        for bytes in [rule, notAPicture] {
            let picture = BookPicture(digest: BookPicture.digest(of: bytes), bytes: bytes, chapter: 0, order: 0)
            let made = try await value { try await describer.description(of: picture) }
            XCTAssertNil(made)
        }
        XCTAssertEqual(reader.askedCount, 0)
        XCTAssertEqual(PictureDescriber.smallestDescribedSide, 32)
    }

    /// Recognition that failed on one picture leaves that picture without
    /// a description; recognition that cannot run at all stops the run.
    func testAFailureOnOnePictureIsNotAFailureOfAll() async throws {
        let failing = PictureFixtures.describer(reader: ScriptedEvidenceReader { _, _ in
            throw PDFTextRecognitionError.failed("no")
        })
        let unavailable = PictureFixtures.describer(reader: ScriptedEvidenceReader { _, _ in
            throw PDFTextRecognitionError.unavailable("no model")
        })
        let picture = try picture(gray: 0.4)

        let made = try await value { try await failing.description(of: picture) }
        XCTAssertNil(made)
        do {
            _ = try await value { try await unavailable.description(of: picture) }
            XCTFail("recognition that cannot run did not stop the run")
        } catch {
            XCTAssertEqual(error as? PDFTextRecognitionError, .unavailable("no model"))
        }
    }

    // MARK: - The Model's Sentence

    /// A sentence that the facts bear out takes the opening's place: the
    /// evidence went in as text, with the language and the user's
    /// instructions, and one sentence came out.
    func testACheckedSentenceOpensTheDescription() async throws {
        let writer = ScriptedSentenceWriter(outcome: .sentence("\"A chart titled Quarterly sales.\"\n"))
        let describer = PictureFixtures.describer(
            reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer, instructions: "Be brief."
        )
        let picture = try picture(gray: 0.4)

        let described = try await value { try await describer.description(of: picture) }
        let made = try XCTUnwrap(described)

        XCTAssertEqual(made.text, "A chart titled Quarterly sales. Text in the image: Quarterly sales, Q1, Q2, Q3, Q4.")
        XCTAssertEqual(made.mark, "Image, described by the computer:")
        XCTAssertEqual(made.tier, .sentence)
        XCTAssertEqual(made.engine, "Vision, FoundationModels")
        XCTAssertEqual(
            writer.requests,
            [PictureSentenceRequest(evidence: PictureFixtures.chart, language: "en", userInstructions: "Be brief.")]
        )
    }

    /// A sentence that names what the facts lack is thrown away, and so is
    /// a refusal, a failure, and an unsupported language: the template
    /// describes the picture instead, and nothing is lost.
    func testASentenceThatFailsTheCheckFallsBackToTheTemplate() async throws {
        let outcomes: [PictureSentenceOutcome] = [
            .sentence("A chart of rising sales, with a man pointing at it."),
            .refused, .languageUnsupported, .failed("rateLimited"), .sentence("  "),
        ]
        let picture = try picture(gray: 0.4)
        for outcome in outcomes {
            let describer = PictureFixtures.describer(
                reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: ScriptedSentenceWriter(outcome: outcome)
            )

            let described = try await value { try await describer.description(of: picture) }
        let made = try XCTUnwrap(described)

            XCTAssertEqual(made.text, "A chart or diagram. Text in the image: Quarterly sales, Q1, Q2, Q3, Q4.", "\(outcome)")
            XCTAssertEqual(made.tier, .facts, "\(outcome)")
            XCTAssertEqual(made.engine, "Vision", "\(outcome)")
        }
    }

    /// Where the device has no model, or Apple Intelligence is off, the
    /// writer is never asked: the feature is quiet, and the facts describe.
    func testAnUnavailableModelIsNeverAsked() async throws {
        let picture = try picture(gray: 0.4)
        for reason in [PictureSentenceUnavailability.appleIntelligenceOff, .deviceNotEligible, .systemTooOld, .modelNotReady, .unknown] {
            // Give both requests a usable reply. Neither may be made,
            // even if the unavailable model advertises image support.
            let writer = ScriptedSentenceWriter(
                unavailability: reason, outcome: .sentence("A chart."), captionOutcome: .sentence("The bars rise.")
            )
            let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)

            let described = try await value { try await describer.description(of: picture) }
            let made = try XCTUnwrap(described)

            XCTAssertEqual(made.tier, .facts, reason.rawValue)
            XCTAssertEqual(writer.requests, [], reason.rawValue)
            XCTAssertEqual(writer.captionCount, 0, reason.rawValue)
        }
    }

    /// The text-only sentence is asked for in the interface language, and only
    /// where its words can be held to the facts and the model writes the
    /// language. Elsewhere the model is never asked, even when it writes
    /// the language and its sentence names only the facts: the template
    /// describes the picture, in the reader's language.
    func testNoSentenceIsAskedForInALanguageThatCannotBeChecked() async throws {
        let picture = try picture(gray: 0.4)
        let cases: [(interface: String, written: Set<String>, asked: [String])] = [
            ("en-GB", ["en", "en-GB"], ["en-GB"]),
            ("en-GB", ["es"], []),
            ("es", ["en", "es"], []),
            ("ar", ["en", "es"], []),
        ]
        for (interface, written, asked) in cases {
            let writer = ScriptedSentenceWriter(languages: written, outcome: .sentence("Quarterly sales Q1."))
            let describer = PictureFixtures.describer(
                reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer, language: interface
            )

            let described = try await value { try await describer.description(of: picture) }
            let made = try XCTUnwrap(described)

            XCTAssertEqual(writer.requests.map(\.language), asked, "\(interface) \(written)")
            XCTAssertEqual(writer.captionCount, 0, "a text-only writer has no use for pixels")
            XCTAssertEqual(made.language, interface, "\(interface) \(written)")
            XCTAssertEqual(made.tier, asked.isEmpty ? .facts : .sentence, "\(interface) \(written)")
            XCTAssertEqual(made.engine, asked.isEmpty ? "Vision" : "Vision, FoundationModels", "\(interface) \(written)")
        }
    }

    /// A writer that takes pictures is asked first, with the picture and
    /// its facts. A checked caption needs no second request.
    func testACaptionOfThePictureItselfIsPreferred() async throws {
        let writer = ScriptedSentenceWriter(outcome: .sentence("Quarterly sales."), captionOutcome: .sentence("A chart titled Quarterly sales."))
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
        let picture = try picture(gray: 0.4)

        let described = try await value { try await describer.description(of: picture) }
        let made = try XCTUnwrap(described)

        XCTAssertEqual(made.tier, .caption)
        XCTAssertTrue(made.text.hasPrefix("A chart titled Quarterly sales. Text in the image:"))
        XCTAssertEqual(writer.captionCount, 1)
        let sent = try XCTUnwrap(writer.captionRequests.first)
        XCTAssertEqual([sent.width, sent.height], [80, 60], "small pictures are never enlarged")
        XCTAssertEqual(sent.request.evidence, PictureFixtures.chart)
        XCTAssertEqual(writer.requests, [])
    }

    /// The model gets the whole picture in proportion. Vision still
    /// reads small print at the ordinary page resolution.
    func testOnlyTheCaptionGetsASmallerPicture() async throws {
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("A chart."))
        let reader = ScriptedEvidenceReader { width, height in
            XCTAssertEqual([width, height], [768, 1_536])
            return PictureFixtures.chart
        }
        let describer = PictureFixtures.describer(reader: reader, writer: writer, instructions: "Mention the axes.")
        let bytes = try DrawnPictures.plainPNG(width: 768, height: 1_536)
        let picture = BookPicture(digest: BookPicture.digest(of: bytes), bytes: bytes, chapter: 0, order: 0)

        let made = try await value { try await describer.description(of: picture) }
        XCTAssertEqual(made?.tier, .caption)
        let sent = try XCTUnwrap(writer.captionRequests.first)
        XCTAssertEqual([sent.width, sent.height], [512, 1_024])
        XCTAssertEqual(sent.request.userInstructions, "Mention the axes.")
        XCTAssertEqual(sent.request.language, "en")
        XCTAssertEqual(reader.askedCount, 1)
        XCTAssertEqual(writer.requests, [])
    }

    /// No enlargement, zero-sized images or division by an invalid limit
    /// when preparing a thumbnail of a very narrow picture.
    func testThumbnailBoundsKeepAtLeastOnePixelOnTheShortSide() throws {
        let bytes = try DrawnPictures.plainPNG(width: 201, height: 2)
        let page = try PageImageSource(data: bytes).decodedPage(at: 0)
        for limit in [-1, 0] {
            XCTAssertThrowsError(try page.flattened(onto: .white, maximumSide: limit)) {
                XCTAssertEqual($0 as? PageImageError, .cannotDecode)
            }
        }
        let reduced = try page.flattened(onto: .neutral, maximumSide: 17)
        XCTAssertEqual([reduced.width, reduced.height], [17, 1])
        let original = try page.flattened(onto: .white, maximumSide: 500)
        XCTAssertEqual([original.width, original.height], [201, 2])
    }

    /// Without any findings to choose the backing, both dark and light
    /// ink on a transparent page need to stand out for the writer.
    func testTransparentDrawingsKeepDarkAndLightInkWhenNeitherReadingFindsAnything() async throws {
        let drawing = DrawnPictures.canvas(width: 90, height: 60, transparent: true) { context in
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 30, y: 0, width: 30, height: 60))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 60, y: 0, width: 30, height: 60))
        }
        let bytes = try XCTUnwrap(DrawnPictures.png(drawing))
        let picture = BookPicture(digest: BookPicture.digest(of: bytes), bytes: bytes, chapter: 0, order: 0)
        let reader = ScriptedEvidenceReader.finding(PictureEvidence())
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("Vertical bands.")) { image in
            // The flattened image is 8-bit RGB with a fourth, unused byte.
            // Sample the same channel in the middle of each vertical band.
            guard let data = image.dataProvider?.data else { return XCTFail("Missing image data") }
            let row = data as Data
            XCTAssertEqual(image.bitsPerPixel, 32)
            XCTAssertTrue(row.dropFirst(15 * 4).first.map { (30...225).contains($0) } == true)
            XCTAssertEqual(row.dropFirst(45 * 4).first, 0)
            XCTAssertEqual(row.dropFirst(75 * 4).first, 255)
        }
        let describer = PictureFixtures.describer(reader: reader, writer: writer)
        let made = try await value { try await describer.description(of: picture) }
        XCTAssertEqual(made?.tier, .caption)
        XCTAssertEqual(reader.askedCount, 2)
        XCTAssertEqual(writer.captionCount, 1)

        // An earlier reading does not record its backing. Reuse the
        // transcription and verify that the same ink still reaches the writer.
        let earlier = PictureDescriptionRecord(pictures: [
            PictureDescription(digest: picture.digest, text: "A chart.", createdAt: PictureFixtures.date, evidence: PictureFixtures.chart),
        ])
        let improved = try await value { try await describer.describing([picture], beside: earlier) }
        XCTAssertEqual(improved.record.pictures.first?.tier, .caption)
        XCTAssertEqual(improved.record.pictures.first?.evidence, PictureFixtures.chart)
        XCTAssertEqual(reader.askedCount, 2)
        XCTAssertEqual(writer.captionCount, 2)
    }

    /// Neither a blank set of labels nor the English vocabulary check
    /// blocks a writer that can see a photograph or drawing.
    func testACaptionCanDescribeNewDetailsWithoutAnyLabels() async throws {
        let picture = try picture(gray: 0.5)
        let examples = [
            ("en", "A dog jumps over a fallen branch."),
            ("es", "Un perro salta sobre una rama caída."),
            ("de", "Ein Hund springt über einen Ast."),
            ("ja", "犬が枝を飛び越えています。"),
            ("zh-Hant", "狗跳過樹枝。"),
        ]
        for (language, scene) in examples {
            let writer = ScriptedSentenceWriter(languages: [language], outcome: .refused, captionOutcome: .sentence(scene))
            let describer = PictureFixtures.describer(
                reader: ScriptedEvidenceReader.finding(PictureEvidence()), writer: writer, language: language
            )
            let result = try await value { try await describer.description(of: picture) }
            let made = try XCTUnwrap(result)
            let mark = InterfaceLanguage.$scopedLanguage.withValue(language) { PictureWording.machineMark }
            XCTAssertEqual(made.tier, .caption, language)
            XCTAssertEqual(made.language, language)
            XCTAssertEqual(made.source, .machine)
            XCTAssertEqual(made.line, mark + " " + scene)
            XCTAssertEqual(writer.captionRequests.first?.request.language, language)
            XCTAssertEqual(writer.requests, [])
            let line = PictureLine(characterOffset: 0, length: made.line.utf16.count, source: made.source)
            XCTAssertEqual(PictureNoteMark.places(of: [line], in: made.line, under: .all), [0])
            XCTAssertEqual(PictureNoteMark.places(of: [line], in: made.line, under: .authorOnly), [])
        }
    }

    /// The caption describes the shapes. It cannot replace small print,
    /// a page's lines, table cells or the contents of a code.
    func testACaptionKeepsTheFindingsAfterIt() async throws {
        let picture = try picture(gray: 0.5)
        let cases: [(PictureEvidence, String)] = [
            (PictureFixtures.chart, "Dark bars rise and fall across the chart."),
            (PictureEvidence(kind: .printedPage, textLines: ["The ship", "was late."]), "A page of closely spaced print."),
            (PictureEvidence(kind: .table, tables: [PictureTable(rows: [["Price", "52"]])]), "A ruled table with a bold header."),
            (PictureEvidence(kind: .code, codes: [PictureCode(symbology: "QR", payload: "directions")]), "A square of dots."),
        ]
        for (evidence, caption) in cases {
            let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence(caption))
            let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(evidence), writer: writer)
            let result = try await value { try await describer.description(of: picture) }
            let made = try XCTUnwrap(result)
            XCTAssertEqual(made.tier, .caption)
            XCTAssertEqual(made.text, caption + " " + PictureDescriptionText.findings(of: evidence))
            XCTAssertEqual(made.evidence, evidence)
            XCTAssertEqual(writer.requests, [])
        }
    }

    /// A longer opening must not push a previously audible total off
    /// the end of the description. The table fits Vision's normal limits.
    func testAddingACaptionKeepsTheEndOfALongTable() async throws {
        let picture = try picture(gray: 0.5)
        let cell = String(repeating: "x", count: 64)
        let total = String(repeating: "y", count: 58) + " 93.75"
        let rows = Array(repeating: [cell, cell, cell], count: 19) + [[cell, cell, total]]
        let evidence = PictureEvidence(kind: .table, tables: [PictureTable(rows: rows)])
        let text = PictureDescriptionText.description(of: evidence)
        XCTAssertTrue(text.hasSuffix("93.75."))
        let old = PictureDescriptionRecord(pictures: [
            PictureDescription(digest: picture.digest, text: text, createdAt: PictureFixtures.date, evidence: evidence),
        ])
        let caption = "A table with a bold heading across the top and alternating shaded rows."
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence(caption))
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(evidence), writer: writer)
        let improved = try await value { try await describer.describing([picture], beside: old) }
        let entry = try XCTUnwrap(improved.record.pictures.first)
        XCTAssertEqual(entry.tier, .caption)
        XCTAssertEqual(entry.text, caption + " " + PictureDescriptionText.findings(of: evidence))
        XCTAssertNil(improved.record.validationFailure())
    }

    /// An unsafe answer or a refusal leaves the same choices as a device
    /// with a text-only writer. No text-only request can invent a scene.
    func testRejectedCaptionsUseTheOriginalFallbacks() async throws {
        let picture = try picture(gray: 0.5)
        let outcomes: [PictureSentenceOutcome] = [
            .refused, .failed("busy"), .languageUnsupported, .sentence("A chart titled Rainfall."),
            .sentence("A chart for 2028."), .sentence("A portrait of Ada Lovelace."), .sentence(""),
            .sentence("A sign reading open."), .sentence("Three bars rise."), .sentence("A man named robin."),
        ]
        for outcome in outcomes {
            let writer = ScriptedSentenceWriter(outcome: .sentence("A chart."), captionOutcome: outcome)
            let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
            let result = try await value { try await describer.description(of: picture) }
            XCTAssertEqual(result?.tier, .sentence, "\(outcome)")
            XCTAssertEqual(writer.captionCount, 1)
            XCTAssertEqual(writer.requests.count, 1)
        }
        let writer = ScriptedSentenceWriter(languages: ["es"], outcome: .sentence("A chart."), captionOutcome: .refused)
        for language in ["es", "ar"] {
            let describer = PictureFixtures.describer(
                reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer, language: language
            )
            let result = try await value { try await describer.description(of: picture) }
            XCTAssertEqual(result?.tier, .facts)
            XCTAssertEqual(result?.language, language)
        }
        XCTAssertEqual(writer.captionRequests.map(\.request.language), ["es"], "an unsupported language never reaches the model")
        XCTAssertEqual(writer.requests, [], "no English sentence in another language")
    }

    // MARK: - A Book's Pictures

    /// A source that records every read, including a failed one. Its
    /// payload can change between listing and the turn of a picture.
    private final class RecordingSource: BookPictureSource {
        var files = [String: Data]()
        var reads: [String] = []

        /// The fixture uses archive-relative references.
        static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
            EPUBPictures.path(ofPictureAt: source, inDocument: documentPath)
        }

        /// Count failed reads as well as successful ones.
        func bytes(atPath path: String) -> Data? {
            reads.append(path)
            return files[path]
        }
    }

    /// Only a data URL in the text supplies its own bytes. A local ID
    /// with the same spelling still names the binary held by the book.
    func testInlineAddressesStayDistinctFromLocalPictureNames() throws {
        var source = FictionBookPictures()
        let name = "data:image/png;base64,AQ=="
        let text = "![](<#\(name)>) and ![](<\(name)>)"
        XCTAssertEqual(source.pictures(in: [(text, "")]).missing, 1)
        source.files.append("Ag==")
        source.files.finish(name)
        let listed = source.pictures(in: [(text, "")])
        XCTAssertEqual(listed.places.compactMap { source.picture(at: $0)?.bytes }, [Data([2]), Data([1])])
        let local = PictureFixtures.machine(BookPicture.digest(of: Data([2])), "A platform.")
        let inline = PictureFixtures.machine(BookPicture.digest(of: Data([1])), "A chart.")
        let record = PictureDescriptionRecord(pictures: [local, inline])
        let woven = try source.weaving(record, into: [(text, "")])
        let expected = PictureMarkdown.weaving(text) { $0 == name ? inline : local }
        XCTAssertEqual(woven.markdown, [expected])
    }

    /// A saved text includes notes and machine captions, unlike a fresh
    /// conversion. Neither author text nor a changed note is a candidate.
    func testListingFromStoredTextReadsEachFileOnceAndVerifiesItAgain() throws {
        let source = RecordingSource()
        let data = Data("one".utf8)
        source.files = ["a/plan": data, "b/repeat": data]
        let first = PictureMarkdown.notingUndescribed(
            "![By hand](<author>) ![](<plan>) and ![](<gone>)", words: { _ in "No words." }
        ).markdown
        let edited = first.replacingOccurrences(of: "No words", with: "My label")
        let listed = source.pictures(in: [
            (first, "a/first"), (edited, "a/next"),
            ("![](<repeat>) ![](<../a/gone>) ![](<https://example.org/image>)", "b/second"),
        ])
        XCTAssertEqual(listed.missing, 1)
        XCTAssertEqual(source.reads, ["a/plan", "a/gone", "b/repeat"])
        XCTAssertEqual(listed.places.map(\.digest), [BookPicture.digest(of: data)])
        let place = try XCTUnwrap(listed.places.first)
        XCTAssertEqual(place.order, 1)
        XCTAssertEqual(source.picture(at: place)?.bytes, data)
        source.files[place.path] = Data("replacement".utf8)
        XCTAssertNil(source.picture(at: place))
        XCTAssertTrue(source.pictures(in: [(edited, "a/next")]).places.isEmpty)
    }

    /// An image's bytes are digested once, but its caption can be
    /// repeated across many chapters or an edit. Stop before expanding
    /// more than the book's whole text allowance.
    func testRepeatedCaptionsHaveOneTextLimit() throws {
        let source = RecordingSource()
        let image = Data("chart".utf8)
        source.files = ["chart": image]
        let digest = BookPicture.digest(of: image)
        let line = PictureFixtures.machine(digest, String(repeating: "x", count: 100))
        let record = PictureDescriptionRecord(pictures: [line])
        let chapter = "![](<chart>)"
        let book: [BookPictureText] = Array(repeating: (chapter, ""), count: 20)
        let references = Dictionary(uniqueKeysWithValues: book.indices.map { ($0, digest) })
        try DocumentByteLimit.$current.withValue(1_024) {
            XCTAssertThrowsError(try source.weaving(record, into: book)) { XCTAssertTrue($0 is DocumentTooLargeError) }
            XCTAssertEqual(source.reads, ["chart"])
            XCTAssertThrowsError(try PictureMarkdown.weavingIntoEdit(
                String(repeating: chapter, count: book.count), references: references, record: record
            )) { XCTAssertTrue($0 is DocumentTooLargeError) }
            XCTAssertTrue(try source.weaving(record, into: [(chapter, "")]).wroteAny)
        }
    }

    /// Chapters share the same picture limit as the saved reading text.
    /// Even an unfinished opener spends one place before image parsing.
    func testPictureLimitSpansChapters() throws {
        var budget = PictureMarkdown.Budget()
        let half = String(repeating: "![", count: PictureDescriptionRecord.maximumPictures / 2)
        try budget.add(half)
        try budget.add(half)
        XCTAssertThrowsError(try budget.add("!["))
    }

    /// The index for Edit Text names both appearances of one picture.
    /// A changed note, a broken marker, a code sample and the exact bytes
    /// of the rest of the text must survive, including its byte-order mark.
    func testWeavingAnEditReplacesOnlyTheUnchangedNotes() throws {
        let source = RecordingSource()
        let bytes = Data("chart".utf8)
        source.files = ["chart": bytes]
        let chart = PictureFixtures.machine(BookPicture.digest(of: bytes), "Two bars.")
        let note = PictureMarkdown.notingUndescribed("![](<chart>)", words: { _ in "Not described." }).markdown
        let changed = note.replacingOccurrences(of: "Not described", with: "My description")
        let broken = "![](<chart>)<!-- picture: damaged -->"
        let preface = "\u{feff}  Cafe\u{301}\t\r\n\(changed)\n\n\(broken)\n\n"
        let tail = "\n\n\(changed)\n\n`![](<chart>)`\n\n![Author](<chart>)    \n"
        let markdown = preface + note + " then ![](<chart>)" + tail
        let list = source.pictures(in: [(markdown, "")], resolvingEdit: { $0 })
        XCTAssertEqual(list.places.count, 1)
        XCTAssertEqual(list.editedReferences.count, 2)
        let record = PictureDescriptionRecord(pictures: [chart])
        let result = try PictureMarkdown.weavingIntoEdit(markdown, references: list.editedReferences, record: record)
        let made = PictureMarkdown.weaving("![](<chart>)") { _ in chart }
        let expected = preface + made + " then " + made + tail
        XCTAssertEqual(Data(result.utf8), Data(expected.utf8))
        XCTAssertEqual(try PictureMarkdown.weavingIntoEdit(result, references: list.editedReferences, record: record), result)
    }

    /// Changing only a captioned picture's address keeps the old words.
    /// Never promise or save a caption the writer cannot put there.
    func testChangingOnlyTheAddressOfACaptionKeepsTheEdit() throws {
        let source = RecordingSource()
        let old = Data("map".utf8), new = Data("chart".utf8)
        source.files = ["map": old, "chart": new]
        let caption = PictureFixtures.machine(BookPicture.digest(of: old), "Two platforms.")
        let original = PictureMarkdown.weaving("![](<map>)") { _ in caption }
        let edited = original.replacingOccurrences(of: "<map>", with: "<chart>")
        let changed = source.pictures(in: [(edited, "")], resolvingEdit: { $0 })
        XCTAssertTrue(changed.places.isEmpty)
        XCTAssertTrue(changed.editedReferences.isEmpty)
        let both = source.pictures(in: [(edited + " then ![](<chart>)", "")], resolvingEdit: { $0 })
        XCTAssertEqual(both.places.map(\.order), [1])
        XCTAssertEqual(both.editedReferences, [1: BookPicture.digest(of: new)])
        let same = source.pictures(in: [(original, "")], resolvingEdit: { $0 })
        XCTAssertEqual(same.editedReferences, [0: caption.digest])
    }

    /// The check on a machine caption ignores spacing and Unicode
    /// composition. Adding another caption must keep even those edits.
    func testAnotherCaptionLeavesAnEditedSpellingAlone() throws {
        let caption = PictureFixtures.machine("ca", "Café station")
        let record = PictureDescriptionRecord(pictures: [caption])
        let plain = "![](<plan>)"
        let original = PictureMarkdown.weaving(plain) { _ in caption }
        let edited = original.replacingOccurrences(of: "Café station", with: "Cafe\u{301}\t  station")
        XCTAssertFalse(original.utf8.elementsEqual(edited.utf8))
        let result = try PictureMarkdown.weavingIntoEdit(
            edited + "\n\n" + plain, references: [0: caption.digest, 1: caption.digest], record: record
        )
        XCTAssertEqual(Data(result.utf8), Data((edited + "\n\n" + original).utf8))
    }

    /// The writer copies runs directly from the original UTF-8. One
    /// ends inside a grapheme, at the ')' before a combining mark.
    func testWeavingKeepsAnInlineAddressAtAScalarBoundary() throws {
        let name = "data:image/png;base64," + String(repeating: "QUJD", count: 32_000)
        let before = "\u{feff}A\u{301}\r\n\r\n"
        let after = "\u{301}\r\n\tZ\n"
        let original = before + "![](<" + name + ">)" + after
        let caption = PictureFixtures.machine("ca", "Two platforms.")
        let woven = PictureMarkdown.weaving(original) { $0 == name ? caption : nil }
        let edited = try PictureMarkdown.weavingIntoEdit(
            original, references: [0: caption.digest], record: PictureDescriptionRecord(pictures: [caption])
        )
        XCTAssertFalse(original.utf8.elementsEqual(woven.utf8))
        XCTAssertTrue(woven.utf8.elementsEqual(edited.utf8))
        XCTAssertEqual(PictureMarkdown.images(in: edited).first?.destination, name)
        XCTAssertTrue(PictureMarkdown.unweaving(edited).utf8.elementsEqual(original.utf8))
    }

    /// The old note covers a group. A description at either end, or
    /// between two missing files, must leave the right notes beside it.
    func testAnEditedGroupStillNamesTheUnresolvedPictures() throws {
        let description = PictureFixtures.machine("ca", "The entrance.")
        let files = ["![](<a>)", "![](<b>)", "![](<c>)"]
        let record = PictureDescriptionRecord(pictures: [description])
        let words: (Int) -> String = { "Still missing \($0)." }
        let noted = PictureMarkdown.notingUndescribed(files.joined(separator: " "), words: words).markdown
        XCTAssertTrue(noted.contains("Still missing 3"))
        for (index, file) in files.enumerated() {
            let result = try PictureMarkdown.weavingIntoEdit(
                noted, references: [index: description.digest], record: record, words: words
            )
            let count = PictureMarkdown.count(in: result, wordless: [])
            XCTAssertEqual(count.all, 3, file)
            XCTAssertEqual(count.undescribed, 2, file)
            XCTAssertEqual(result.components(separatedBy: "Still missing").count - 1, index == 1 ? 2 : 1)
            XCTAssertEqual(PictureMarkdown.unweaving(result), files.joined(separator: " "))
        }
        let changed = noted.replacingOccurrences(of: "Still missing", with: "My own note")
        let kept = try PictureMarkdown.weavingIntoEdit(changed, references: [1: description.digest], record: record, words: words)
        XCTAssertTrue(kept.contains("My own note 3"))
        XCTAssertEqual(Data(kept.utf8), Data(changed.utf8))
        XCTAssertEqual(PictureMarkdown.count(in: kept, wordless: []).all, 3)
        XCTAssertEqual(PictureMarkdown.candidates(in: changed + " ![](<d>)").map(\.destination), ["d"])
        // An edit that puts words between the first and second pictures
        // ends the group, even if its old marker still names three.
        let divided = changed.replacingOccurrences(of: "![](<b>)", with: "Next ![](<b>)")
        XCTAssertEqual(PictureMarkdown.candidates(in: divided).map(\.destination), ["b", "c"])
    }

    /// A run describes the pictures that have no description, keeps the
    /// ones described before, the user's own included, and drops the
    /// description of a picture the book no longer holds.
    func testARunKeepsWhatWasDescribedAndDropsWhatIsGone() async throws {
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let describer = PictureFixtures.describer(reader: reader)
        let first = try picture(gray: 0.2)
        let second = try picture(gray: 0.5, chapter: 1)
        let third = try picture(gray: 0.8, chapter: 2)
        var machine = PictureFixtures.machine("", "Described before.")
        machine.digest = first.digest
        var edited = PictureFixtures.machine("", "The user's words.")
        edited.digest = second.digest
        edited.source = .edited
        edited.mark = ""
        let gone = PictureFixtures.machine("ee", "No longer in the book.")
        let existing = PictureDescriptionRecord(pictures: [machine, edited, gone])

        let outcome = try await value { try await describer.describing([first, second, third], beside: existing) }

        XCTAssertEqual(outcome.describedCount, 1)
        XCTAssertEqual(outcome.leftCount, 0)
        XCTAssertFalse(outcome.wasCancelled)
        XCTAssertEqual(reader.askedCount, 1, "only the picture with no description is read")
        XCTAssertEqual(outcome.record.pictures.map(\.digest), [first.digest, second.digest, third.digest])
        XCTAssertEqual(outcome.record.description(forDigest: first.digest), machine)
        XCTAssertEqual(outcome.record.description(forDigest: second.digest), edited)
        XCTAssertEqual(outcome.record.description(forDigest: third.digest)?.chapter, 2)
        XCTAssertNil(outcome.record.validationFailure())
    }

    /// A run holds one picture at a time: each is loaded only when the
    /// pictures before it have been read, never the book's pictures
    /// together, and one that can no longer be loaded is passed over.
    func testARunLoadsEachPictureAsItsTurnComes() async throws {
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let describer = PictureFixtures.describer(reader: reader)
        let pictures = [try picture(gray: 0.2), try picture(gray: 0.5), try picture(gray: 0.8)]
        let places = pictures.map { BookPicturePlace(digest: $0.digest, chapter: 0, order: 0, path: "") }

        let run = try await value {
            // How many pictures had been read each time one was loaded.
            var readBeforeEachLoad: [Int] = []
            let outcome = try await describer.describing(places, beside: nil, loadingEach: { place in
                readBeforeEachLoad.append(reader.askedCount)
                // The second picture's file is gone.
                return place.digest == pictures[1].digest ? nil : pictures.first { $0.digest == place.digest }
            })
            return (readBeforeEachLoad: readBeforeEachLoad, outcome: outcome)
        }
        let outcome = run.outcome

        XCTAssertEqual(run.readBeforeEachLoad, [0, 1, 1], "each picture is loaded after the one before it was read")
        XCTAssertEqual(outcome.describedCount, 2)
        XCTAssertEqual(outcome.unreadableCount, 1)
        XCTAssertEqual(outcome.leftCount, 0, "a picture that could not be loaded was reached")
        XCTAssertEqual(outcome.record.pictures.map(\.digest), [pictures[0].digest, pictures[2].digest])
    }

    /// A run stops at its limit and counts what it left; the next run
    /// goes on from there. What the user is told names the pictures left,
    /// so a long book is not taken for described.
    func testARunStopsAtItsLimitAndSaysWhatItLeft() async throws {
        var describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart))
        describer.picturesPerRun = 2
        let limited = describer
        let pictures = [try picture(gray: 0.2), try picture(gray: 0.5), try picture(gray: 0.8)]

        let first = try await value { try await limited.describing(pictures, beside: nil) }
        let second = try await value { try await limited.describing(pictures, beside: first.record) }

        XCTAssertEqual([first.describedCount, first.leftCount], [2, 1])
        XCTAssertFalse(first.wasCancelled, "the limit is no cancellation")
        XCTAssertEqual(first.record.pictures.map(\.digest), pictures.prefix(2).map(\.digest))
        XCTAssertEqual([second.describedCount, second.leftCount], [1, 0])
        XCTAssertEqual(second.record.pictures.map(\.digest), pictures.map(\.digest))
        XCTAssertEqual(PictureDescriber.maximumPicturesPerRun, 1_000)
        XCTAssertEqual(PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart)).picturesPerRun, 1_000)

        XCTAssertEqual(
            PictureWording.finished(described: first.describedCount, left: first.leftCount),
            "Pictures described: 2. Pictures left for another run: 1."
        )
        XCTAssertEqual(PictureWording.finished(described: 1_000, left: 240), "Pictures described: 1000. Pictures left for another run: 240.")
        XCTAssertEqual(PictureWording.finished(described: 1, left: 0), "Pictures described: 1.")
        XCTAssertEqual(PictureWording.finished(described: 0, left: 3), "Pictures described: 0. Pictures left for another run: 3.")
        XCTAssertEqual(PictureWording.finished(described: 0, left: 0), "This book has no pictures without a description.")
    }

    /// Both menus name the action in progress. The listener hears why
    /// it ended, what remains and where to find the previous words.
    func testTheReportNamesAnInterruptionAndThePreviousCopyOnlyWhenTheyApply() {
        XCTAssertEqual(PictureWording.cancelCommand, "Cancel Describing Pictures")
        XCTAssertEqual(
            PictureWording.finished(described: 2, left: 1, cancelled: true, keptPrevious: true),
            "Stopped describing pictures. Pictures described: 2. Pictures left for another run: 1. "
                + "A copy of the previous descriptions is in the book’s folder."
        )
        XCTAssertEqual(
            PictureWording.finished(described: 0, left: 1, cancelled: true),
            "Stopped describing pictures. Pictures described: 0. Pictures left for another run: 1."
        )
    }

    /// A run ends once the system's text recognition has stopped working
    /// (B252): the pictures it failed on and those after them are left for
    /// another run, not passed over as read, what was described is kept,
    /// and the user hears what stopped it.
    func testARunEndsWhereTextRecognitionStops() async throws {
        let read = OSAllocatedUnfairLock(initialState: 0)
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader { _, _ in
            let count = read.withLock { count in
                count += 1
                return count
            }
            guard count == 1 else { throw PDFTextRecognitionError.stopped("the models are gone") }
            return PictureFixtures.chart
        })
        let pictures = try (1...6).map { try picture(gray: CGFloat($0) / 10) }

        let outcome = try await value { try await describer.describing(pictures, beside: nil) }

        XCTAssertEqual([outcome.describedCount, outcome.leftCount], [1, 5])
        XCTAssertEqual(outcome.nextPicture, pictures.dropFirst().first?.digest)
        XCTAssertEqual(outcome.record.pictures.map(\.digest), [pictures[0].digest])
        XCTAssertFalse(outcome.wasCancelled, "nobody cancelled it")
        XCTAssertEqual(read.withLock { $0 }, 4, "no picture is tried after three in a row failed")
        let stop = try XCTUnwrap(outcome.recognitionStop)
        XCTAssertEqual(
            PictureWording.finished(described: outcome.describedCount, left: outcome.leftCount, stop: stop),
            "Pictures described: 1. Pictures left for another run: 5. " + stop.message
        )
    }

    /// Old findings can still yield a caption after recognition stops.
    /// The saved lines say nothing about whether OCR is working again.
    func testReusedTextDoesNotClearRecognitionStopAdvice() async throws {
        let unread = try picture(gray: 0.3)
        let old = try picture(gray: 0.8)
        let initial = PictureDescriptionRecord(pictures: [
            PictureDescription(digest: old.digest, text: "A chart.", createdAt: PictureFixtures.date, evidence: PictureFixtures.chart),
        ])
        let reader = ScriptedEvidenceReader { _, _ in throw PDFTextRecognitionError.stopped("interrupted") }
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The bars rise."))
        let describer = PictureFixtures.describer(reader: reader, writer: writer)
        let result = try await value { try await describer.describing([unread, old], beside: initial) }
        XCTAssertEqual(reader.askedCount, 1)
        XCTAssertEqual(result.record.description(forDigest: old.digest)?.tier, .caption)
        XCTAssertEqual(result.leftCount, 1)
        XCTAssertEqual(result.recognitionStop?.worksAgain, false)
    }

    /// A slow caption gets one budget for the whole picture. A writer
    /// that offers an answer after cancellation cannot take a second turn.
    func testASlowCaptionLeavesTheFactsAndNoSecondRequest() async throws {
        let writer = ScriptedSentenceWriter(outcome: .sentence("A chart."), captionOutcome: .refused) { _ in
            try? await Task.sleep(for: .seconds(60))
            XCTAssertTrue(Task.isCancelled)
        }
        var describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
        XCTAssertEqual(describer.captionTimeLimit, .seconds(30))
        describer.captionTimeLimit = .milliseconds(100)
        let limited = describer
        let chart = try picture(gray: 0.6)
        let result = try await value(within: 5) { try await limited.describing([chart], beside: nil) }
        XCTAssertEqual(result.record.pictures.first?.tier, .facts)
        XCTAssertFalse(result.wasCancelled, "the picture took too long, the run can continue")
        XCTAssertTrue(writer.requests.isEmpty)
    }

    /// Cancel while recognition is in progress. The picture in hand
    /// remains eligible for the next run, as do all the pictures after it.
    func testCancellationSavesOnlyCompletedPictures() async throws {
        let pictures = [try picture(gray: 0.2), try picture(gray: 0.5), try picture(gray: 0.8)]
        // A late result and a late recognition failure should both give
        // the listener the same partial save and the same count left.
        let failures: [PDFTextRecognitionError?] = [nil, .unavailable("offline"), .stopped("interrupted")]
        for failure in failures {
            let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("A bar chart."))
            let reader = ScriptedEvidenceReader { _, _ in
                if writer.captionCount == 1 {
                    withUnsafeCurrentTask { $0?.cancel() }
                    if let failure { throw failure }
                }
                return PictureFixtures.chart
            }
            let describer = PictureFixtures.describer(reader: reader, writer: writer)
            let result = try await value { try await describer.describing(pictures, beside: nil) }
            XCTAssertTrue(result.wasCancelled)
            XCTAssertNil(result.recognitionStop)
            XCTAssertEqual(result.leftCount, 2)
            XCTAssertEqual(result.describedCount, 1)
            XCTAssertEqual(result.record.pictures.map(\.digest), pictures.prefix(1).map(\.digest))
            XCTAssertEqual(reader.askedCount, 2)
            XCTAssertEqual(writer.captionCount, 1)
            XCTAssertTrue(writer.requests.isEmpty)
        }
    }

    /// The menu cancels only its own book. The next run stays unavailable
    /// until the completed pictures have been saved.
    @MainActor
    func testTheMenuCanStopRecognitionButCannotInterruptTheSave() async {
        let jobs = PictureDescriptionJobs()
        let book = UUID()
        let result = await jobs.run(book) {
            let task = jobs.cancellable[book]
            XCTAssertNotNil(task)
            XCTAssertNil(jobs.cancellable[UUID()])
            task?.cancel()
            XCTAssertTrue(Task.isCancelled)
            jobs.finishedReading(book)
            XCTAssertNil(jobs.cancellable[book])
            let duplicate = await jobs.run(book) { "Duplicate" }
            XCTAssertNil(duplicate)
            return "Saved"
        }
        XCTAssertEqual(result, "Saved")
        XCTAssertTrue(jobs.cancellable.isEmpty)
        let again = await jobs.run(book) { Task.isCancelled ? "Cancelled" : "Ready" }
        XCTAssertEqual(again, "Ready")
    }

    /// Quitting the Mac app used to end a run where it stood, and lost all
    /// it had described. The quit now stops it as Cancel does, and waits for
    /// its save.
    @MainActor
    func testAQuitStopsTheRunAndWaitsForItsSave() async {
        let jobs = PictureDescriptionJobs(), quit = jobs.quitWork()
        var steps: [String] = []
        XCTAssertFalse(quit.isRunning(), "nothing is described, so nothing holds the quit")
        let run = Task {
            await jobs.run(UUID()) {
                // The picture in hand, which only a cancel cuts short.
                try? await Task.sleep(for: .seconds(5))
                steps.append(Task.isCancelled ? "Stopped" : "Described to the end")
                await Task.yield()
                steps.append("Saved")
                return "Saved"
            }
        }
        let began = await eventually { quit.isRunning() }

        XCTAssertTrue(began)
        await quit.end()
        XCTAssertEqual(steps, ["Stopped", "Saved"])
        let result = await run.value
        XCTAssertEqual(result, "Saved")
        XCTAssertFalse(quit.isRunning())
    }

    /// A simulated phone leaves the screen during a picture. The save
    /// has a hold, and the listener hears its outcome once on return.
    @MainActor
    func testBackgroundStopsTheWriterAndSavesBeforeGivingUpTheHold() async throws {
        let jobs = PictureDescriptionJobs()
        let life = PhoneLifeCycle()
        var holds = 0
        life.beginHold = { _ in
            holds += 1
            return { holds -= 1 }
        }
        jobs.follow(life)
        life.sceneDidEnterBackground()
        XCTAssertEqual(holds, 0, "an idle reader needs no time to save")
        life.sceneDidBecomeActive()
        let writer = ScriptedSentenceWriter(outcome: .sentence("A chart."), captionOutcome: .sentence("A chart.")) { _ in
            await life.sceneDidEnterBackground()
            await life.sceneDidEnterBackground()
        }
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
        let chart = try picture(gray: 0.6)
        let result = await jobs.run(UUID()) {
            let outcome = try? await describer.describing([chart], beside: nil)
            XCTAssertEqual(holds, 1)
            XCTAssertEqual(outcome?.wasCancelled, true)
            XCTAssertEqual(outcome?.leftCount, 1)
            XCTAssertTrue(outcome?.record.pictures.isEmpty == true)
            return "Stopped"
        }
        XCTAssertEqual(result, "Stopped")
        XCTAssertEqual(holds, 0)
        XCTAssertEqual(writer.captionCount, 1)
        XCTAssertTrue(writer.requests.isEmpty)
        let refused = await jobs.run(UUID()) { "Started while in the background" }
        XCTAssertNil(refused)
        var reports: [String] = []
        jobs.whenActive { reports.append(result ?? "") }
        XCTAssertTrue(reports.isEmpty)
        life.sceneDidBecomeActive()
        life.sceneDidBecomeActive()
        XCTAssertEqual(reports, ["Stopped"])
        let next = await jobs.run(UUID()) { "Ready" }
        XCTAssertEqual(next, "Ready")
    }

    /// A long run says how far it is once a minute, counted from its
    /// start, however fast its pictures pass, and in these words.
    func testALongRunSaysHowFarItIsOnceAMinute() {
        let start = PictureFixtures.date
        let pace = PictureProgressPace(start: start)

        XCTAssertEqual(PictureProgressPace.interval, 60)
        XCTAssertFalse(pace.isDue(at: start), "the command's first words cover the start")
        XCTAssertFalse(pace.isDue(at: start.addingTimeInterval(59)))
        XCTAssertTrue(pace.isDue(at: start.addingTimeInterval(60)))
        XCTAssertFalse(pace.isDue(at: start.addingTimeInterval(61)), "said a second ago")
        XCTAssertFalse(pace.isDue(at: start.addingTimeInterval(119)))
        XCTAssertTrue(pace.isDue(at: start.addingTimeInterval(200)))
        XCTAssertFalse(pace.isDue(at: start.addingTimeInterval(259)))
        XCTAssertEqual(PictureWording.progress(done: 40, total: 310), "Describing pictures: 40 of 310.")
    }

    /// A second run with nothing new describes nothing and changes nothing.
    func testASecondRunDescribesNothing() async throws {
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let describer = PictureFixtures.describer(reader: reader)
        let pictures = [try picture(gray: 0.2), try picture(gray: 0.5)]

        let first = try await value { try await describer.describing(pictures, beside: nil) }
        let second = try await value { try await describer.describing(pictures, beside: first.record) }

        XCTAssertEqual(first.describedCount, 2)
        XCTAssertEqual(second.describedCount, 0)
        XCTAssertEqual(second.record.pictures, first.record.pictures)
        XCTAssertEqual(reader.askedCount, 2)
    }

    /// The same command on a device with vision can add a caption to
    /// machine words, even an old "no description". A person’s words
    /// and a checked caption are never candidates.
    func testDescribingAgainImprovesOnlyEarlierMachineWords() async throws {
        let hadFacts = try picture(gray: 0.1)
        let hadSentence = try picture(gray: 0.2)
        let changed = try picture(gray: 0.3)
        let hadCaption = try picture(gray: 0.4)
        let authored = try picture(gray: 0.5)
        let pictures = [hadFacts, hadSentence, changed, hadCaption, authored]
        let earlier = PictureDescriptionRecord(pictures: [
            PictureDescription(digest: hadFacts.digest, text: "", createdAt: PictureFixtures.date, evidence: PictureEvidence()),
            PictureDescription(digest: hadSentence.digest, text: "A chart.", tier: .sentence,
                               createdAt: PictureFixtures.date, evidence: PictureFixtures.chart),
            PictureDescription(digest: changed.digest, source: .edited, text: "My own words.", createdAt: PictureFixtures.date),
            PictureDescription(digest: hadCaption.digest, text: "Bars rise.", tier: .caption, createdAt: PictureFixtures.date),
            PictureDescription(digest: authored.digest, source: .author, text: "Author's words.", createdAt: PictureFixtures.date),
        ])
        let reader = ScriptedEvidenceReader.finding(PictureEvidence())
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The bars rise from left to right."))
        let describer = PictureFixtures.describer(reader: reader, writer: writer)
        let improved = try await value { try await describer.describing(pictures, beside: earlier) }
        let again = try await value { try await describer.describing(pictures, beside: improved.record) }

        XCTAssertEqual(improved.describedCount, 2)
        XCTAssertTrue(improved.record.takingChanges(in: earlier, since: earlier).replacedEarlierDescription)
        XCTAssertEqual(improved.record.pictures.map(\.digest), pictures.map(\.digest))
        XCTAssertEqual(improved.record.pictures.prefix(2).map(\.tier), [.caption, .caption])
        XCTAssertEqual(improved.record.pictures.dropFirst(2), earlier.pictures.dropFirst(2))
        XCTAssertEqual(again.describedCount, 0)
        XCTAssertFalse(again.record.takingChanges(in: improved.record, since: improved.record).replacedEarlierDescription)
        XCTAssertEqual(again.record, improved.record)
        XCTAssertEqual(writer.captionRequests.map(\.request.evidence), [PictureEvidence(), PictureFixtures.chart])
        XCTAssertEqual(reader.askedCount, 0, "the same opaque pictures already have their findings")
        XCTAssertTrue(writer.requests.isEmpty)
    }

    /// A failed upgrade changes no field and spends no time rewriting
    /// the facts. A device that cannot improve them does not even load it.
    func testARefusedUpgradeKeepsAllTheEarlierWords() async throws {
        let old = try picture(gray: 0.4)
        let earlier = PictureDescriptionRecord(pictures: [
            PictureDescription(digest: old.digest, text: "A chart.", language: "en", tier: .sentence, createdAt: PictureFixtures.date),
        ])
        for response in [PictureSentenceOutcome.refused, .failed("error"), .sentence("A chart of 99 sales.")] {
            let writer = ScriptedSentenceWriter(outcome: .sentence("A chart."), captionOutcome: response)
            let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
            let result = try await value { try await describer.describing([old], beside: earlier) }
            XCTAssertEqual(result.record.pictures, earlier.pictures)
            XCTAssertEqual(result.describedCount, 0)
            XCTAssertFalse(result.record.takingChanges(in: earlier, since: earlier).replacedEarlierDescription)
            XCTAssertEqual(writer.captionCount, 1)
            XCTAssertTrue(writer.requests.isEmpty)
        }
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let writer = ScriptedSentenceWriter(languages: ["en"], outcome: .refused, captionOutcome: .refused)
        let unsupported = PictureFixtures.describer(reader: reader, writer: writer, language: "bn")
        let result = try await value { try await unsupported.describing([old], beside: earlier) }
        XCTAssertEqual(result.record.pictures, earlier.pictures)
        XCTAssertEqual(reader.askedCount, 0)
        XCTAssertEqual(writer.captionCount, 0)
    }

    /// A decoration has no record even after a run examined it. With
    /// one slot per run it must not indefinitely block either a new
    /// picture or an older description waiting for a caption.
    @MainActor
    func testTheCommandResumesPastAnEntireBatchOfDecoration() async throws {
        let rule = try DrawnPictures.plainPNG(width: 90, height: 3)
        let chart = try DrawnPictures.plainPNG(width: 120, height: 90)
        let epub = try writePictureEPUB(
            chapters: [#"<h1>Sales</h1><p><img src="../images/rule.png"/></p><p><img src="../images/chart.png"/></p>"#],
            pictures: ["rule.png": rule, "chart.png": chart]
        )
        let digest = BookPicture.digest(of: chart)
        for upgrading in [false, true] {
            var book = try makeBook(holding: epub)
            if upgrading {
                let old = PictureDescription(digest: digest, text: "A chart.", createdAt: PictureFixtures.date, evidence: PictureFixtures.chart)
                try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [old]), into: book.tmbDirectory)
            }
            XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: [book])
            let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The bars rise."))
            var describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
            describer.picturesPerRun = 1

            let start = await library.describePictures(of: book, describer: describer)
            XCTAssertEqual(start, PictureWording.finished(described: 0, left: 1))
            XCTAssertEqual(writer.captionCount, 0)
            let finish = await library.describePictures(of: book, describer: describer)
            XCTAssertEqual(finish, PictureWording.finished(described: 1, left: 0, keptPrevious: upgrading))
            let saved = PictureDescriptionStore.read(from: book.tmbDirectory).record
            XCTAssertEqual(saved?.description(forDigest: digest)?.tier, .caption)
            XCTAssertEqual(writer.captionCount, 1)
            XCTAssertNil(PictureDescriptionJobs.shared.nextPicture[book.id])
        }
    }

    /// A full batch of refusals must not keep a long book's later
    /// pictures out of reach. No retry state goes in the book itself.
    func testRefusalsDoNotBlockTheNextBatchOfEarlierDescriptions() async throws {
        let first = try picture(gray: 0.2)
        let second = try picture(gray: 0.6)
        let pictures = [first, second]
        let earlier = PictureDescriptionRecord(pictures: pictures.map {
            PictureDescription(digest: $0.digest, text: "An earlier description.", createdAt: PictureFixtures.date)
        })
        let reader = ScriptedEvidenceReader.finding(PictureEvidence())
        let refused = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .refused)
        var describer = PictureFixtures.describer(reader: reader, writer: refused)
        describer.picturesPerRun = 1
        let limited = describer
        let start = try await value { try await limited.describing(pictures, beside: earlier) }
        XCTAssertEqual(start.record.pictures, earlier.pictures)
        XCTAssertEqual(start.nextPicture, second.digest)
        XCTAssertEqual(start.leftCount, 1)

        describer.resumeAt = start.nextPicture
        describer.sentenceWriter = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("A sailboat."))
        let resumed = describer
        let finish = try await value { try await resumed.describing(pictures, beside: start.record) }
        XCTAssertEqual(finish.record.description(forDigest: first.digest), earlier.description(forDigest: first.digest))
        XCTAssertEqual(finish.record.description(forDigest: second.digest)?.tier, .caption)
        XCTAssertEqual(finish.leftCount, 0)
        XCTAssertNil(finish.nextPicture)
    }

    /// A long book's undescribed pictures go first. The earlier record
    /// survives beside its replacement, and an edit made meanwhile wins.
    func testASecondRunKeepsThePreviousRecordBesideTheCaptions() async throws {
        let book = try makeBook(holding: makeEPUB().url)
        let old = try picture(gray: 0.3)
        let new = try picture(gray: 0.6)
        let earlier = PictureDescriptionRecord(pictures: [
            PictureDescription(digest: old.digest, text: "A chart.", createdAt: PictureFixtures.date),
        ])
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The bars rise."))
        var describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
        describer.picturesPerRun = 1
        let limited = describer
        let first = try await value { try await limited.describing([old, new], beside: earlier) }
        XCTAssertFalse(first.record.takingChanges(in: earlier, since: earlier).replacedEarlierDescription)
        XCTAssertEqual(first.leftCount, 1)
        XCTAssertEqual(first.record.description(forDigest: new.digest)?.tier, .caption)
        let second = try await value { try await limited.describing([old, new], beside: first.record) }
        XCTAssertTrue(second.record.takingChanges(in: first.record, since: first.record).replacedEarlierDescription)
        XCTAssertEqual(second.leftCount, 0)
        XCTAssertEqual(second.record.description(forDigest: old.digest)?.tier, .caption)

        let package = book.tmbDirectory
        try PictureDescriptionStore.write(first.record, into: package)
        let saved = try PictureDescriptionStore.writeDescribed(second.record, since: first.record, for: book)
        XCTAssertEqual(saved.describedCount, 1)
        XCTAssertTrue(saved.keptPrevious)
        let previous = try Data(contentsOf: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package))
        XCTAssertEqual(try PictureDescriptionStore.decoded(previous), first.record)
        XCTAssertEqual(PictureDescriptionStore.read(from: package).record, second.record)
        var edited = first.record
        edited.set(PictureDescription(digest: old.digest, source: .edited, text: "My words.", createdAt: PictureFixtures.date))
        XCTAssertEqual(second.record.takingChanges(in: edited, since: first.record).record, edited)
        // An older phone finishes its text-only run after receiving
        // the Mac's new captions, even for a picture new to both.
        let factsOnly = PictureDescriptionRecord(pictures: [
            PictureDescription(digest: old.digest, text: "A chart.", createdAt: PictureFixtures.date),
            PictureDescription(digest: new.digest, text: "A chart.", createdAt: PictureFixtures.date),
        ])
        XCTAssertEqual(factsOnly.takingChanges(in: second.record, since: nil).record.pictures, second.record.pictures)
    }

    /// The file present at the start of a long run may have disappeared
    /// before the save. The result must never promise a missing backup.
    func testTheReportFollowsTheFileActuallyReplaced() throws {
        let book = try makeBook(holding: makeEPUB().url)
        let old = PictureDescriptionRecord(pictures: [PictureFixtures.machine("a1", "A chart.")])
        let new = PictureDescriptionRecord(pictures: [PictureFixtures.machine("a1", "The bars rise.")])
        let saved = try PictureDescriptionStore.writeDescribed(new, since: old, for: book)
        XCTAssertEqual(saved.describedCount, 1)
        XCTAssertFalse(saved.keptPrevious)
        let backup = TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: book.tmbDirectory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))

        // On a volume without file exchange, writing the same bytes
        // leaves the previous copy alone. Only a change creates one.
        XCTAssertFalse(try PictureDescriptionStore.writeReportingCopy(new, into: book.tmbDirectory, keepingPrevious: true).keptPrevious)
        XCTAssertTrue(try PictureDescriptionStore.writeReportingCopy(old, into: book.tmbDirectory, keepingPrevious: true).keptPrevious)
        XCTAssertEqual(try PictureDescriptionStore.decoded(Data(contentsOf: backup)), new)
    }

    /// A confidence that JSON cannot represent must leave both files
    /// intact. The reader may still need that one earlier copy.
    func testAnEncodingFailurePreservesBothDescriptionFiles() throws {
        let book = try makeBook(holding: makeEPUB().url)
        let package = book.tmbDirectory
        let old = PictureDescriptionRecord(pictures: [PictureFixtures.machine("a1", "A chart.")])
        let current = PictureDescriptionRecord(pictures: [PictureFixtures.machine("a1", "Sales.")])
        let previous = try PictureDescriptionStore.write(old, into: package)
        let saved = try PictureDescriptionStore.write(current, into: package, keepingPrevious: true)
        var bad = PictureFixtures.machine("a1", "The bars rise.")
        bad.tier = .caption
        bad.evidence = PictureEvidence(labels: [PictureLabel(identifier: "chart", confidence: .nan)])

        XCTAssertThrowsError(try PictureDescriptionStore.writeDescribed(
            PictureDescriptionRecord(pictures: [bad]), since: current, for: book
        )) { XCTAssertTrue($0 is EncodingError) }
        // A record can encode perfectly and still exceed the reader's
        // limits. Validate the result that includes the other device's file.
        let long = PictureFixtures.machine("b2", String(repeating: "a", count: PictureDescription.maximumTextLength + 1))
        XCTAssertThrowsError(try PictureDescriptionStore.writeDescribed(
            PictureDescriptionRecord(pictures: [long]), since: nil, for: book
        )) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteUnknown) }
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.pictureDescriptionsPath(in: package)), saved)
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package)), previous)
    }

    /// A sync edit wins the race for the only picture being upgraded.
    /// A save with no remaining change must leave the older backup alone.
    func testARunSupersededByAnEditDoesNotReplaceTheBackup() throws {
        let book = try makeBook(holding: makeEPUB().url)
        let initial = PictureDescriptionRecord(pictures: [PictureFixtures.machine("a1", "A chart.")])
        var caption = PictureFixtures.machine("a1", "Bars rise.")
        caption.tier = .caption
        var edit = caption
        edit.source = .edited
        edit.mark = ""
        edit.text = "My chart."
        let package = book.tmbDirectory
        let previous = try PictureDescriptionStore.write(initial, into: package)
        let current = try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [edit]), into: package, keepingPrevious: true)
        let run = PictureDescriptionRecord(pictures: [caption])

        let saved = try PictureDescriptionStore.writeDescribed(run, since: initial, for: book)
        XCTAssertEqual(saved.describedCount, 0)
        XCTAssertFalse(saved.keptPrevious)
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.pictureDescriptionsPath(in: package)), current)
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package)), previous)

        // With a second, new picture the save goes ahead. The only
        // attempted replacement still lost to the edit.
        let added = PictureFixtures.machine("b2", "A bird.")
        let both = PictureDescriptionRecord(pictures: [caption, added])
        let partial = try PictureDescriptionStore.writeDescribed(both, since: initial, for: book)
        XCTAssertEqual(partial.describedCount, 1)
        XCTAssertFalse(partial.keptPrevious)
        XCTAssertEqual(PictureDescriptionStore.read(from: package).record?.pictures, [edit, added])
    }

    /// A checkpoint superseded by a synced edit writes nothing. The
    /// first real change must still back up that edit, just once.
    func testOnlyTheFirstCheckpointThatWritesKeepsThePriorRecord() throws {
        let book = try makeBook(holding: makeEPUB().url)
        let package = book.tmbDirectory
        let backup = TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package)
        let first = PictureFixtures.machine("a1", "A chart.")
        var edit = first
        edit.source = .edited
        edit.mark = ""
        edit.text = "Bus fares by district."
        let synced = try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [edit]), into: package)
        var record = PictureDescriptionRecord(pictures: [first])
        let unchanged = try PictureDescriptionStore.writeDescribed(record, since: nil, for: book)
        XCTAssertEqual(unchanged.describedCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))

        let second = PictureFixtures.machine("b2", "A list of routes.")
        record.pictures.append(second)
        let changed = try PictureDescriptionStore.writeDescribed(record, since: nil, for: book, after: unchanged)
        XCTAssertEqual(changed.describedCount, 1)
        XCTAssertEqual(try Data(contentsOf: backup), synced)

        let third = PictureFixtures.machine("c3", "A timetable.")
        record.pictures.append(third)
        let final = try PictureDescriptionStore.writeDescribed(record, since: nil, for: book, after: changed)
        XCTAssertEqual(final.describedCount, 2)
        XCTAssertEqual(try Data(contentsOf: backup), synced)
        XCTAssertEqual(PictureDescriptionStore.read(from: package).record?.pictures, [edit, second, third])
    }

    // MARK: - Edits

    /// A description changed in Edit Text becomes the user's own in the
    /// record: its source turns from machine to edited, its words are the
    /// user's whole, and the date of the edit is noted. One left as it was
    /// stays the computer's.
    func testAnEditTurnsAMachineDescriptionIntoAnEditedOne() throws {
        let changedDigest = PictureFixtures.digest("3fa9c1d2e4b60718")
        let keptDigest = PictureFixtures.digest("00aa00aa00aa00aa")
        let changed = PictureFixtures.machine("3fa9c1d2e4b60718", "A chart.")
        let kept = PictureFixtures.machine("00aa00aa00aa00aa", "A table.")
        var record = PictureDescriptionRecord(pictures: [changed, kept])
        let changedMarker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: changedDigest, text: changed.line))
        let keptMarker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: keptDigest, text: kept.line))
        // The text as the user saved it: the first description rewritten.
        let markdown = "![Sales by quarter, rising each time\\.](<a.png>)\(changedMarker.markdown)\n\n"
            + "![" + MarkdownLiteral.escaped(kept.line) + "](<b.png>)\(keptMarker.markdown)"
        let chapters = [try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)]
        let later = PictureFixtures.date.addingTimeInterval(3_600.7)

        XCTAssertTrue(record.takeEdits(in: chapters, at: later))

        let edited = try XCTUnwrap(record.description(forDigest: changedDigest))
        XCTAssertEqual(edited.source, .edited)
        XCTAssertEqual(edited.mark, "")
        XCTAssertEqual(edited.text, "Sales by quarter, rising each time.")
        XCTAssertEqual(edited.line, "Sales by quarter, rising each time.")
        XCTAssertEqual(edited.editedAt, PictureFixtures.date.addingTimeInterval(3_600))
        XCTAssertEqual(edited.createdAt, changed.createdAt)
        XCTAssertEqual(record.description(forDigest: keptDigest), kept)
        // Taken once: the same text again changes nothing.
        XCTAssertFalse(record.takeEdits(in: chapters, at: later))
    }

    /// The store takes an edit into the package's descriptions, and a
    /// package with none, or a text with no changed description, is left
    /// as it is.
    func testTheStoreTakesAnEditIntoThePackage() throws {
        let package = try makeSandboxDirectory("descriptions-edit")
        let digest = PictureFixtures.digest("3fa9c1d2e4b60718")
        let description = PictureFixtures.machine("3fa9c1d2e4b60718", "A chart.")
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: description.line))
        let unchanged = [try MarkdownDocParser.parseChapter(
            markdown: "![" + MarkdownLiteral.escaped(description.line) + "](<a.png>)\(marker.markdown)", includeNavigationHeadings: true
        )]
        let changed = [try MarkdownDocParser.parseChapter(
            markdown: "![The quay at dusk\\.](<a.png>)\(marker.markdown)", includeNavigationHeadings: true
        )]

        PictureDescriptionStore.takeEdit(of: changed, in: package)
        XCTAssertEqual(PictureDescriptionStore.read(from: package), .missing, "no descriptions, so none are made")

        let written = try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [description]), into: package)
        PictureDescriptionStore.takeEdit(of: unchanged, in: package)
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.pictureDescriptionsPath(in: package)), written)

        PictureDescriptionStore.takeEdit(of: changed, in: package, at: PictureFixtures.date)
        let taken = try XCTUnwrap(PictureDescriptionStore.read(from: package).record?.description(forDigest: digest))
        XCTAssertEqual(taken.source, .edited)
        XCTAssertEqual(taken.text, "The quay at dusk.")
    }

    /// An edit of a description taken while a run went on is kept when
    /// the run writes its record: the run read the record before the edit,
    /// and its own must not write the computer's words back over the
    /// user's. What the run described, and the record it replaced, stand.
    func testARunsRecordKeepsAnEditTakenWhileItRan() throws {
        let book = try makeBook(holding: makeEPUB().url), package = book.tmbDirectory
        let first = PictureFixtures.machine("a1", "A chart.")
        let second = PictureFixtures.machine("b2", "A table.")
        let gone = PictureFixtures.machine("c3", "No longer in the book.")
        // The package as the run found it, and the run's record: the first
        // picture as it was, and the second newly described.
        let existing = PictureDescriptionRecord(pictures: [first, gone])
        try PictureDescriptionStore.write(existing, into: package)
        let described = PictureDescriptionRecord(pictures: [first, second])
        // Meanwhile the user changed the first description, and one of a
        // picture the book no longer holds.
        var edited = first
        edited.source = .edited
        edited.mark = ""
        edited.text = "Sales by quarter, rising."
        edited.editedAt = PictureFixtures.date
        var editedGone = gone
        editedGone.source = .edited
        try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [edited, editedGone]), into: package)

        try PictureDescriptionStore.writeDescribed(described, since: existing, for: book)

        let written = try XCTUnwrap(PictureDescriptionStore.read(from: package).record)
        XCTAssertEqual(written.pictures, [edited, second], "the user's words, the new description, and no picture that is gone")
        XCTAssertEqual(
            described.takingChanges(in: existing, since: existing).record, described, "nothing changed meanwhile, so nothing is taken"
        )
        let before = try Data(contentsOf: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package))
        XCTAssertEqual(try PictureDescriptionStore.decoded(before).pictures, [edited, editedGone], "the record replaced is kept")

        // A package with no record yet takes the run's as it is.
        let empty = try makeBook(holding: makeEPUB().url)
        try PictureDescriptionStore.writeDescribed(described, since: nil, for: empty)
        XCTAssertEqual(PictureDescriptionStore.read(from: empty.tmbDirectory).record?.pictures, described.pictures)
        XCTAssertEqual(try keptCopies(in: empty), [])
    }

    /// Sync can bring the older device's machine words while this run
    /// describes another picture. Neither an edit nor a caption already
    /// in the book may disappear when the run saves its new picture.
    func testAnIncomingMachineDescriptionCannotUndoAnEditOrDowngradeACaption() {
        let facts = PictureFixtures.machine("a1", "A chart.")
        var caption = PictureFixtures.machine("a1", "The bars rise, then fall.")
        caption.tier = .caption
        var edited = caption
        edited.source = .edited
        edited.mark = ""
        edited.text = "My description."
        var revision = edited
        revision.text = "My revised description."
        let added = PictureFixtures.machine("b2", "A table.")

        for kept in [edited, caption] {
            let initial = PictureDescriptionRecord(pictures: [kept])
            let run = PictureDescriptionRecord(pictures: [kept, added])
            let older = PictureDescriptionRecord(pictures: [facts])
            let later = PictureDescriptionRecord(pictures: [revision])
            XCTAssertEqual(run.takingChanges(in: older, since: initial).record, run)
            XCTAssertEqual(run.takingChanges(in: later, since: initial).record.pictures, [revision, added])
        }
        let initial = PictureDescriptionRecord(pictures: [edited])
        let incoming = PictureDescriptionRecord(pictures: [caption])
        XCTAssertEqual(initial.takingChanges(in: incoming, since: initial).record, initial)
    }

    /// Once a checkpoint installs a machine description, a later save
    /// must treat it as an existing one. Replaying that first change would
    /// replace a newer arrival and report three results for two pictures.
    func testASyncBetweenCheckpointsDoesNotInstallTheFirstPictureTwice() throws {
        let book = try makeBook(holding: makeEPUB().url)
        let first = PictureFixtures.machine("a1", "A chart.")
        let newer = PictureFixtures.machine("a1", "A chart of wages by year.")
        let second = PictureFixtures.machine("b2", "A table.")
        let partial = PictureDescriptionRecord(pictures: [first])
        let checkpoint = try PictureDescriptionStore.writeDescribed(partial, since: nil, for: book)
        XCTAssertEqual(checkpoint.describedCount, 1)
        try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [newer]), into: book.tmbDirectory)
        let final = try PictureDescriptionStore.writeDescribed(
            PictureDescriptionRecord(pictures: [first, second]), since: nil, for: book, after: checkpoint
        )
        XCTAssertEqual(final.describedCount, 2)
        XCTAssertFalse(final.keptPrevious)
        XCTAssertEqual(PictureDescriptionStore.read(from: book.tmbDirectory).record?.pictures, [newer, second])
        let backup = TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: book.tmbDirectory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
    }

    /// Another device's descriptions come by sync while a run goes on, some
    /// of them of pictures that this run didn't reach. The run's record
    /// takes them in, a person's words before all, and new ones for what
    /// the run only found there: without that they were in no Kept Copy,
    /// and gone from every device with the next sync.
    func testARunsRecordTakesInWhatAnotherDeviceSentMeanwhile() throws {
        let book = try makeBook(holding: makeEPUB().url), package = book.tmbDirectory
        let first = PictureFixtures.machine("a1", "A chart."), second = PictureFixtures.machine("b2", "A table.")
        var corrected = PictureFixtures.machine("d4", "The quay at dusk.")
        corrected.source = .edited
        corrected.mark = ""
        let theirFirst = PictureFixtures.machine("a1", "A chart of the tides.")
        let theirSecond = PictureFixtures.machine("b2", "A grid."), theirs = PictureFixtures.machine("e5", "A map.")
        let described = PictureDescriptionRecord(pictures: [first, second])
        // Whether it came during the run, or at the last moment, once the
        // run has read the file and is about to put its own in the place.
        for comesLast in [false, true] {
            try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [first]), into: package)
            let sent = PictureDescriptionRecord(pictures: [theirFirst, theirSecond, corrected, theirs])
            var hasCome = false
            func come() {
                guard !hasCome else { return }
                hasCome = true
                XCTAssertNoThrow(try PictureDescriptionStore.write(sent, into: package))
            }
            if !comesLast { come() }
            let saved = try PictureDescriptionStore.writeDescribed(
                described, since: PictureDescriptionRecord(pictures: [first]), for: book,
                swap: { mine, place in
                    come()
                    return SavedFile.swapItems(mine, place)
                }
            )
            XCTAssertEqual(saved.describedCount, 1)
            XCTAssertTrue(saved.keptPrevious)
            XCTAssertEqual(saved.total, 4)
            let written = try XCTUnwrap(PictureDescriptionStore.read(from: package).record)
            XCTAssertEqual(written.pictures, [theirFirst, second, corrected, theirs], "comes last: \(comesLast)")
            let before = try Data(contentsOf: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package))
            XCTAssertEqual(try PictureDescriptionStore.decoded(before), sent)
            XCTAssertEqual(try keptCopies(in: book), [])
        }
    }

    /// The source or the whole package can change during recognition.
    /// Neither the replacement's descriptions nor its backup belong to this run.
    func testALateRunLeavesAReplacementBooksDescriptionsAlone() throws {
        let book = try makeBook(holding: makeEPUB().url)
        let other = try makeBook(holding: book.bookFileURL)
        var revised = book
        revised.md5Hash = String(repeating: "7", count: 32)
        let package = book.tmbDirectory
        let backup = TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package)
        let previous = Data("An earlier copy".utf8)
        try previous.write(to: backup)
        let kept = PictureDescriptionRecord(pictures: [PictureFixtures.machine("a1", "New book.")])
        let run = PictureDescriptionRecord(pictures: [PictureFixtures.machine("b2", "Earlier book.")])
        let bytes = try PictureDescriptionStore.write(kept, into: package)
        for replacement in [revised, other] {
            try replacement.saveBookInfoThrowing(inPackageAt: package)
            XCTAssertThrowsError(try PictureDescriptionStore.writeDescribed(run, since: nil, for: book))
            XCTAssertEqual(try Data(contentsOf: TextMouthPaths.pictureDescriptionsPath(in: package)), bytes)
            XCTAssertEqual(try Data(contentsOf: backup), previous)
        }
    }

    /// A link arriving during recognition cannot be exchanged. Refuse
    /// it without copying the linked file over the previous descriptions.
    func testALinkInPlaceOfTheDescriptionsLeavesThePreviousCopyAlone() throws {
        let book = try makeBook(holding: makeEPUB().url)
        let package = book.tmbDirectory
        let place = TextMouthPaths.pictureDescriptionsPath(in: package)
        let backup = TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package)
        let target = package.appendingPathComponent("other.json")
        let files = FileManager.default
        let saved = PictureDescriptionRecord(pictures: [PictureFixtures.machine("a1", "Saved words.")])
        let other = PictureDescriptionRecord(pictures: [PictureFixtures.machine("b2", "Unrelated words.")])
        let original = try PictureDescriptionStore.encoded(saved)
        let linked = try PictureDescriptionStore.encoded(other)
        try original.write(to: backup)
        try linked.write(to: target)
        try files.createSymbolicLink(at: place, withDestinationURL: target)

        XCTAssertThrowsError(try PictureDescriptionStore.writeDescribed(saved, since: nil, for: book)) {
            XCTAssertEqual($0.localizedDescription, PictureWording.tryAgain)
        }
        XCTAssertEqual(try Data(contentsOf: backup), original)
        XCTAssertEqual(try Data(contentsOf: target), linked)
        XCTAssertNoThrow(try files.destinationOfSymbolicLink(atPath: place.path))
    }

    /// Descriptions that a later TextMouth on another device wrote, which
    /// came while the run went on, stay as they are, and the run says that
    /// its own weren't saved.
    func testARunNeverWritesOverALaterTextMouthsDescriptions() throws {
        let book = try makeBook(holding: makeEPUB().url)
        let place = TextMouthPaths.pictureDescriptionsPath(in: book.tmbDirectory)
        let later = Data("{\"version\":2,\"scenes\":[]}".utf8)
        try later.write(to: place)
        XCTAssertThrowsError(try PictureDescriptionStore.writeDescribed(
            PictureDescriptionRecord(pictures: [PictureFixtures.machine("a1", "A chart.")]), since: nil, for: book
        )) { XCTAssertEqual($0.localizedDescription, PictureWording.newerVersion) }
        XCTAssertEqual(try Data(contentsOf: place), later)
    }

    /// The copies kept in the package of `book`, by name.
    private func keptCopies(in book: Book) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: book.tmbDirectory.path).filter { PackageFileNames.isKeptCopy($0) }
    }

    // MARK: - An EPUB, End to End

    /// An EPUB book with a picture the author described, one they did not
    /// (shown twice), a decoration, and a picture outside the book.
    private func makeEPUB() throws -> (url: URL, chart: Data) {
        let chart = try DrawnPictures.plainPNG(width: 120, height: 90, gray: 0.3)
        let boat = try DrawnPictures.plainPNG(width: 120, height: 90, gray: 0.6)
        let rule = try DrawnPictures.plainPNG(width: 300, height: 3, gray: 0.1)
        let url = try writePictureEPUB(
            chapters: [
                """
                <h1>Soundings</h1><p>The first reach.</p>
                <p><img src="../images/boat.png" alt="A small boat"/></p>
                <p><img src="../images/chart.png" alt=""/></p>
                <p><img src="../images/rule.png"/></p>
                """,
                """
                <h1>Tides</h1><p>The second reach.</p>
                <p><img src="../images/chart.png"/></p>
                <p><img src="https://example.org/far.png"/></p>
                <p>The end of the reach.</p>
                """,
            ],
            pictures: ["chart.png": chart, "boat.png": boat, "rule.png": rule]
        )
        return (url, chart)
    }

    /// The EPUB fixtures all use the same package layout as the other readers.
    private func makeBook(holding url: URL) throws -> Book {
        try makePictureBook(holding: url, format: .epub, suffix: "epub")
    }

    /// The text of `book`'s content.md.
    private func cachedMarkdown(of book: Book) throws -> String {
        try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }

    /// An EPUB's pictures without alternative text are found once each, in
    /// the book's order, by the bytes the book holds: not the one the
    /// author described, and not one outside the book.
    func testAnEPUBsUndescribedPicturesAreFoundOnce() throws {
        let epub = try makeEPUB()

        let pictures = try EPUBPictures.undescribedPictures(inBookAt: epub.url)

        XCTAssertEqual(pictures.places.count, 2, "the chart, shown twice, and the rule")
        let place = try XCTUnwrap(pictures.places.first)
        XCTAssertEqual(place.digest, BookPicture.digest(of: epub.chart))
        XCTAssertEqual([place.chapter, place.order], [0, 1])
        XCTAssertEqual(place.path, "OEBPS/images/chart.png", "the picture's file in the archive, not its bytes")
        // The bytes are read when a picture's turn comes, and only while
        // the book still holds them there.
        let chart = try XCTUnwrap(pictures.source.picture(at: place))
        XCTAssertEqual(chart.bytes, epub.chart)
        XCTAssertEqual([chart.digest, "\(chart.chapter)", "\(chart.order)"], [place.digest, "0", "1"])
        var moved = place
        moved.path = try XCTUnwrap(pictures.places.last).path
        XCTAssertNil(pictures.source.picture(at: moved), "other bytes than the listing found")
        var gone = place
        gone.path = "OEBPS/images/none.png"
        XCTAssertNil(pictures.source.picture(at: gone))
        XCTAssertTrue(EPUBPictures.hasScheme("https://example.org/far.png"))
        XCTAssertTrue(EPUBPictures.hasScheme("data:image/png;base64,AAAA"))
        XCTAssertFalse(EPUBPictures.hasScheme("../images/chart.png"))
        XCTAssertFalse(EPUBPictures.hasScheme("images/a:b.png"))
    }

    /// A picture without alternative text in a chapter's heading is one of
    /// those Describe Pictures lists (B195).
    func testAPictureInAnEPUBsHeadingIsFound() throws {
        let plan = try DrawnPictures.plainPNG(width: 120, height: 90, gray: 0.3)
        let url = try writePictureEPUB(
            chapters: ["<h1><img src=\"../images/plan.png\"/> Soundings</h1><p>The first reach.</p>"], pictures: ["plan.png": plan]
        )

        XCTAssertEqual(
            try EPUBPictures.undescribedPictures(inBookAt: url).places.map(\.digest), [BookPicture.digest(of: plan)]
        )
    }

    /// Described and written into the book's text: each description
    /// stands at its picture's place, in both chapters, marked as the
    /// computer's; the author's words and the notes at the pictures nobody
    /// described stay as they were; and a book with no descriptions is written byte for byte as
    /// before, so nothing changes for a book never described.
    func testADescribedEPUBReadsItsDescriptionsAtEachPicture() async throws {
        let epub = try makeEPUB()
        var book = try makeBook(holding: epub.url)
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        let before = try cachedMarkdown(of: book)
        XCTAssertFalse(before.contains("picture: machine"))
        XCTAssertEqual(before.components(separatedBy: "<!-- picture: none ").count - 1, 2, "the rule, and the chart beside the picture outside the book")
        XCTAssertTrue(before.contains("![A small boat]"))

        // Described on request, the rule too small to describe.
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart))
        let file = book.bookFileURL
        let outcome = try await value {
            let pictures = try EPUBPictures.undescribedPictures(inBookAt: file)
            return try await describer.describing(
                pictures.places, beside: nil, loadingEach: pictures.source.picture(at:)
            )
        }
        XCTAssertEqual(outcome.describedCount, 1)
        try PictureDescriptionStore.write(outcome.record, into: book.tmbDirectory, keepingPrevious: true)

        let index = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        let after = try cachedMarkdown(of: book)
        let content = try MarkdownCacheService.parseMultiChapterMarkdownRefusing(after, bookTitle: book.title, bookAuthor: book.author)

        let line = "Image, described by the computer: A chart or diagram. Text in the image: Quarterly sales, Q1, Q2, Q3, Q4."
        XCTAssertEqual(after.components(separatedBy: "<!-- picture: machine ").count - 1, 2, "one marker in each chapter")
        XCTAssertTrue(after.contains("![A small boat]"), "the author's words are never touched")
        XCTAssertEqual(content.chapters.count, 2)
        XCTAssertEqual(content.chapters.map { $0.pictures.map(\.source) }, [[.author, .machine, .undescribed], [.machine, .undescribed]])
        for chapter in content.chapters {
            XCTAssertTrue(chapter.text.contains(line), chapter.text)
        }
        XCTAssertTrue(content.chapters.last?.text.hasSuffix("The end of the reach.") == true)
        XCTAssertEqual(index.chapters.count, 2, "the index is the described text's")

        // Read again: the same bytes, the descriptions kept by digest.
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        XCTAssertEqual(try cachedMarkdown(of: book), after)
        XCTAssertEqual(try MarkdownCacheService.extractedMarkdown(for: book, includesPages: true), after)

        // A record of a picture that is not in the book writes nothing.
        try PictureDescriptionStore.write(
            PictureDescriptionRecord(pictures: [PictureFixtures.machine("ab", "Elsewhere.")]), into: book.tmbDirectory
        )
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        XCTAssertEqual(try cachedMarkdown(of: book), before)
    }

    /// Read the files as a relaunch would find them between pictures.
    /// The first two take 90 seconds each, the third another three minutes.
    /// Only the fourth improves an existing description.
    @MainActor
    func testLongRunsSaveAlongTheWayButRewriteTextAndKeepEarlierWordsOnlyOnce() async throws {
        let chart = try DrawnPictures.plainPNG(width: 123, height: 90)
        let url = try writePictureEPUB(chapters: [
            """
            <h1>Figures</h1><p>Output by month.</p>
            <p><img src="../images/a.png"/></p><p><img src="../images/b.png"/></p>
            <p><img src="../images/c.png"/></p><p><img src="../images/d.png"/></p>
            """,
        ], pictures: [
            "a.png": try DrawnPictures.plainPNG(width: 120, height: 90),
            "b.png": try DrawnPictures.plainPNG(width: 121, height: 90),
            "c.png": try DrawnPictures.plainPNG(width: 122, height: 90),
            "d.png": chart,
        ])
        for improving in [false, true] {
            var book = try makeBook(holding: url)
            let package = book.tmbDirectory
            let file = TextMouthPaths.pictureDescriptionsPath(in: package)
            let backup = TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package)
            if improving {
                let old = PictureDescription(
                    digest: BookPicture.digest(of: chart), mark: PictureWording.machineMark, text: "A chart.",
                    tier: .sentence, createdAt: PictureFixtures.date, evidence: PictureFixtures.chart
                )
                try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [old]), into: package)
            }
            let original = try? Data(contentsOf: file)
            XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
            let cache = MarkdownCacheService.cacheURL(for: book)
            let text = try Data(contentsOf: cache)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: [book])
            let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
            let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The bars rise.")) { image in
                let completed = image.width - 120
                let saved = PictureDescriptionStore.read(from: package).record?.pictures ?? []
                let due = completed >= 2
                XCTAssertEqual(saved.filter { $0.tier == .caption }.count, due ? completed : 0)
                XCTAssertEqual(try? Data(contentsOf: backup), due ? original : nil)
                XCTAssertEqual(try? Data(contentsOf: cache), text)
            }
            var describer = PictureFixtures.describer(reader: reader, writer: writer)
            describer.now = {
                let count = reader.askedCount
                return PictureFixtures.date.addingTimeInterval(count > 2 ? 360 : Double(count) * 90)
            }
            let report = await library.describePictures(of: book, describer: describer)
            XCTAssertEqual(report, PictureWording.finished(described: 4, left: 0, keptPrevious: improving))
            XCTAssertEqual(writer.captionCount, 4)
            XCTAssertEqual(try? Data(contentsOf: backup), original)
            XCTAssertEqual(try cachedMarkdown(of: book).components(separatedBy: "The bars rise").count - 1, 4)
        }
    }

    /// The password panel asks for a refusal before offering any field.
    /// Remove Download must give the same advice, even after Cancel
    /// disappears and the last descriptions are still being saved.
    @MainActor
    func testDescribingPicturesRefusesProtectionAndRemovingTheDownloadThroughTheSave() async throws {
        let book = try makeBook(holding: makeEPUB().url)
        try book.saveBookInfoThrowing()
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let storage = try BackedUpBooks(self, label: "Picture refusal", packages: [:])
        let jobs = PictureDescriptionJobs.shared
        let advice = "Wait for TextMouth to finish describing this book’s pictures, then try again."
        let result = await jobs.run(book.id) {
            for saving in [false, true] {
                if saving { jobs.finishedReading(book.id) }
                let refusal = await library.protectionRefusal(for: book, changing: false)
                XCTAssertEqual(refusal, advice)
                for sync in [true, false] {
                    storage.states.setSyncIsOn(sync)
                    storage.states.setLibraryLocation(sync ? .local : .cloud(.iCloudDrive))
                    storage.states.record(.downloaded, for: book.id)
                    let removal = await storage.commands.removeDownloads(of: [book], in: library, from: nil)
                    XCTAssertEqual(removal?.message, advice)
                    XCTAssertEqual(storage.states.state(of: book.id), .downloaded)
                }
            }
            return "finished"
        }
        XCTAssertEqual(result, "finished")
        let after = await library.protectionRefusal(for: book, changing: false)
        XCTAssertNil(after)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path))
    }

    /// The command needs a package for keeping its descriptions and says
    /// which formats it supports when another format asks.
    func testDescribePicturesNeedsASupportedBookInItsOwnPackage() throws {
        let epub = try makeEPUB()
        let book = try makeBook(holding: epub.url)
        var plain = book
        plain.format = .txt
        var loose = book
        loose.tmbDirectoryName = ""

        XCTAssertTrue(LibraryViewModel.canDescribePictures(of: book))
        XCTAssertFalse(LibraryViewModel.canDescribePictures(of: plain))
        XCTAssertFalse(LibraryViewModel.canDescribePictures(of: loose))
        XCTAssertEqual(PictureWording.unsupportedFormat, "TextMouth can’t describe pictures in this kind of book.")
    }

    /// Missing files and formats ImageIO cannot read have their own
    /// spoken count. Neither another batch nor an internet fetch will help.
    @MainActor
    func testTheCommandCountsMissingAndUnsupportedPicturesWithoutSavingFiles() async throws {
        let url = try writePictureEPUB(chapters: [
            """
            <h1>Plan</h1><p>Entrance.</p>
            <p><img src="../images/missing.png"/></p><p><img src="../images/drawing.svg"/></p>
            <p><img src="../images/rule.png"/></p><p><img src="https://example.org/outside"/></p>
            """,
        ], pictures: [
            "drawing.svg": Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="80" height="80"/>"#.utf8),
            "rule.png": try DrawnPictures.plainPNG(width: 120, height: 3),
        ])
        var book = try makeBook(holding: url)
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let files = try FileManager.default.contentsOfDirectory(atPath: book.tmbDirectory.path).sorted()
        let before = try cachedMarkdown(of: book)
        let report = await library.describePictures(of: book, describer: PictureFixtures.describer(reader: reader))
        XCTAssertEqual(report, "Pictures described: 0. Pictures that couldn’t be described: 2.")
        XCTAssertEqual(reader.askedCount, 0)
        XCTAssertEqual(try cachedMarkdown(of: book), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: book.tmbDirectory.path).sorted(), files)
    }

    /// Sync supplies the chart's first description while its caption
    /// is being written. An edit wins. Machine findings are replaced
    /// and the listener is told where to find their earlier copy.
    @MainActor
    func testTheCommandReportsOnlyTheCaptionsItSavedAfterSync() async throws {
        let epub = try makeEPUB()
        let digest = BookPicture.digest(of: epub.chart)
        for edited in [true, false] {
            var book = try makeBook(holding: epub.url)
            XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: [book])
            let package = book.tmbDirectory
            let arrival = PictureDescriptionRecord(pictures: [
                PictureDescription(
                    digest: digest, source: edited ? .edited : .machine,
                    text: edited ? "My chart." : "A chart.", createdAt: PictureFixtures.date
                ),
            ])
            let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The bars rise.")) { _ in
                do { try PictureDescriptionStore.write(arrival, into: package) }
                catch { XCTFail(error.localizedDescription) }
            }
            let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)

            let report = await library.describePictures(of: book, describer: describer)
            XCTAssertEqual(writer.captionCount, 1)
            XCTAssertEqual(report, PictureWording.finished(described: edited ? 0 : 1, left: 0, keptPrevious: !edited))
            let saved = try XCTUnwrap(PictureDescriptionStore.read(from: package).record?.description(forDigest: digest))
            XCTAssertEqual(saved.source, edited ? .edited : .machine)
            XCTAssertTrue(saved.text.hasPrefix(edited ? "My chart." : "The bars rise."))
        }
    }

    /// A book moved to another folder while its pictures are described keeps
    /// what was written: the descriptions and the text that holds them go
    /// into its package where it is now, and nothing into the folder it left.
    /// So do those of a run that ends while the move still waits for other
    /// work, as for an import.
    @MainActor
    func testABookMovedDuringTheRunKeepsItsDescriptions() async throws {
        for behindOtherWork in [false, true] {
            try await checkAMoveDuringTheRun(behindOtherWork: behindOtherWork)
        }
    }

    /// Moves a book while its one picture is described, and checks where the descriptions went.
    @MainActor
    private func checkAMoveDuringTheRun(behindOtherWork: Bool) async throws {
        let epub = try makeEPUB()
        var described = try makeBook(holding: epub.url)
        try described.saveBookInfoThrowing()
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &described))
        let book = described
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let shelf = "Charts-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(shelf)) }
        XCTAssertEqual(library.createFolderReturningOutcome(name: shelf, parentPath: ""), .success(nil))
        let finish = makeGate()
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The bars rise.")) { _ in
            guard behindOtherWork else {
                let moved = await library.moveBooksReturningOutcome([book], toFolder: shelf)
                XCTAssertEqual(moved, .success(nil))
                return
            }
            // Other work outlasts the run, which ends at once now: the move waits for it, and the run's save for the move.
            await beginMove(of: book, toFolder: shelf, in: library, waitingFor: finish)
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { finish.signal() }
        }
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)

        let report = await library.describePictures(of: book, describer: describer)

        XCTAssertEqual(report, PictureWording.finished(described: 1, left: 0))
        let moved = try XCTUnwrap(library.bookByID(book.id))
        XCTAssertEqual(moved.folderPath, shelf)
        let saved = PictureDescriptionStore.read(from: moved.tmbDirectory).record
        XCTAssertTrue(saved?.description(forDigest: BookPicture.digest(of: epub.chart))?.text.hasPrefix("The bars rise.") == true)
        XCTAssertTrue(try cachedMarkdown(of: moved).contains("The bars rise"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path), "Something was written where the book was")
    }

    /// Replace Existing keeps the descriptions, the listener's own words among them, and writes the new copy's text with
    /// them, so a bookmark behind one stays at its words. Undone, it leaves the new copy as its import made it.
    func testANewCopyTakesOverTheDescriptions() throws {
        let epub = try makeEPUB()
        let own = PictureDescription(
            digest: BookPicture.digest(of: epub.chart), source: .edited, text: "My own words for the chart", createdAt: PictureFixtures.date
        )
        let record = PictureDescriptionRecord(pictures: [own])
        var existing = try makeBook(holding: epub.url)
        try PictureDescriptionStore.write(record, into: existing.tmbDirectory)
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &existing))
        let text = try XCTUnwrap(MarkdownCacheService.parseMultiChapterMarkdownRefusing(
            cachedMarkdown(of: existing), bookTitle: existing.title, bookAuthor: existing.author
        ).chapters.last).text
        let end = try XCTUnwrap(text.range(of: "The end of the reach"))
        existing.bookmarks = [Bookmark(
            number: 1, chapterIndex: 1, characterOffset: text.distance(from: text.startIndex, to: end.lowerBound),
            label: "End", dateCreated: PictureFixtures.date
        )]
        try existing.saveBookInfoThrowing()
        var copy = try makeBook(holding: epub.url)
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &copy))
        try copy.saveBookInfoThrowing()
        let imported = try cachedMarkdown(of: copy)
        XCTAssertFalse(imported.contains(own.text))

        let replacement = try DuplicateReplacement.prepare(replacing: existing, with: copy)

        XCTAssertEqual(PictureDescriptionStore.read(from: replacement.book.tmbDirectory).record, record)
        XCTAssertTrue(try cachedMarkdown(of: replacement.book).contains(own.text), "The new text lacks the listener's words")
        XCTAssertEqual(replacement.book.bookmarks.map(\.characterOffset), existing.bookmarks.map(\.characterOffset))

        replacement.undo()

        XCTAssertEqual(PictureDescriptionStore.read(from: copy.tmbDirectory), .missing)
        XCTAssertEqual(try cachedMarkdown(of: copy), imported)
    }

    /// Run the command a listener chooses on a book with descriptions
    /// already on disk. Its repeated chart is captioned once, read in
    /// both chapters and announced with the previous copy's location.
    @MainActor
    func testTheReaderCommandImprovesAnAlreadyDescribedEPUB() async throws {
        let epub = try makeEPUB()
        var book = try makeBook(holding: epub.url)
        let digest = BookPicture.digest(of: epub.chart)
        let old = PictureDescription(
            digest: digest, mark: PictureWording.machineMark, text: "A chart.", tier: .sentence,
            createdAt: PictureFixtures.date, evidence: PictureFixtures.chart
        )
        let previous = PictureDescriptionRecord(pictures: [old])
        try PictureDescriptionStore.write(previous, into: book.tmbDirectory)
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let caption = "The trend rises, falls, then rises."
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence(caption))
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)

        let report = await library.describePictures(of: book, describer: describer)

        XCTAssertEqual(report, PictureWording.finished(described: 1, left: 0, keptPrevious: true))
        XCTAssertEqual(writer.captionCount, 1)
        XCTAssertTrue(writer.requests.isEmpty)
        let saved = try XCTUnwrap(PictureDescriptionStore.read(from: book.tmbDirectory).record)
        let improved = try XCTUnwrap(saved.description(forDigest: digest))
        XCTAssertEqual(improved.tier, .caption)
        XCTAssertEqual(improved.line, PictureWording.machineMark + " " + caption + " Text in the image: Quarterly sales, Q1, Q2, Q3, Q4.")
        let markdown = try cachedMarkdown(of: book)
        // The cache escapes punctuation in image text. Check the words
        // a listener gets in each chapter after Markdown has been parsed.
        let content = try MarkdownCacheService.parseMultiChapterMarkdownRefusing(markdown, bookTitle: book.title, bookAuthor: book.author)
        XCTAssertEqual(content.chapters.map { $0.text.components(separatedBy: improved.line).count - 1 }, [1, 1])
        XCTAssertTrue(markdown.contains("![A small boat]"))
        let backup = try Data(contentsOf: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: book.tmbDirectory))
        XCTAssertEqual(try PictureDescriptionStore.decoded(backup), previous)
    }

    #if os(macOS)
    /// Only the Mac test bundle includes the Remove Download fixture in
    /// CloudMaintenanceTestSupport. While the book's file is away, the
    /// command says so and describes nothing (FR115). A file deleted without sync is
    /// just not here.
    @MainActor
    func testTheCommandSaysThatTheBooksFileIsAway() async throws {
        let book = try makeBook(holding: makeEPUB().url)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart))
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }

        try book.freeDownload()
        let away = await model.describePictures(of: book, describer: describer)
        XCTAssertEqual(away, PictureWording.failed(LibraryCloudWording.notDownloaded(titles: [book.title])))

        try FileManager.default.removeItem(at: book.tmbDirectory.appendingPathComponent(StorePointer.fileName))
        let deleted = await model.describePictures(of: book, describer: describer)
        XCTAssertEqual(deleted, PictureWording.failed(SavedTextWording.fileIsNotHere()))
    }
    #endif
}
