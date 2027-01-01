import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Editing a transcript (FR05): Edit Text opens a transcribed audiobook's
/// content.md in the user's editor, and an edit saved there is taken into
/// transcript.json itself, laid over its sentences, so the text the loader
/// writes from the transcript is the edit: each sentence keeps its time,
/// one whose text changed drops its words' timings, one deleted is gone,
/// and the transcript is marked edited. An edit that changes the number of
/// chapters is refused and kept; a hand edit the loader writes over is
/// kept first; Retranscribe and Delete Transcript say the edits go.
///
/// Every editor here is the test's own: it opens no app, shows no dialog,
/// and takes TextMouth to be active. Books live in a library folder of the
/// test's own, and no reader speaks.
@MainActor
final class TranscriptEditTests: XCTestCase {

    // MARK: - Laying an Edit over the Sentences

    /// An edit that changes nothing leaves every sentence where it was,
    /// past the chapter's heading.
    func testAnUnchangedTextKeepsEverySentenceWhereItWas() {
        let text = "Harbour\n\nOne two three. Four five."
        let ranges = TranscriptEditAlignment.ranges(
            of: ["One two three.", "Four five."],
            in: text,
            excluding: [NSRange(location: 0, length: 7)]
        )

        XCTAssertEqual(ranges, [NSRange(location: 9, length: 14), NSRange(location: 24, length: 10)])
    }

    /// A word changed stays in its sentence, even the first word of the
    /// next; a sentence deleted whole is gone; words inserted after a
    /// sentence join it, and words before the first join the first; line
    /// and paragraph breaks change nothing.
    func testChangedDeletedAndInsertedWordsGoWhereTheyStand() {
        let sentences = ["The cat sat.", "Dogs bark.", "Gulls cry.", "Boats rock."]
        let text = "Lately, the cat sang.\n\nHounds bark. Boats rock.\nAnd a gull."

        let ranges = TranscriptEditAlignment.ranges(of: sentences, in: text)

        XCTAssertEqual(ranges.map { $0.map { (text as NSString).substring(with: $0) } }, [
            "Lately, the cat sang.",
            "Hounds bark.",
            nil,
            "Boats rock.\nAnd a gull.",
        ])
    }

    /// A sentence deleted between two that read alike leaves its neighbours
    /// whole: sentences found word for word hold the alignment in place, so
    /// a word they share never strays into the deleted one.
    func testASentenceDeletedBetweenLikeSentencesLeavesThemWhole() {
        let sentences = ["Buoy one rolls.", "Buoy two rolls.", "Buoy three rolls."]
        let text = "Buoy one rolls. Buoy three rolls."

        let ranges = TranscriptEditAlignment.ranges(of: sentences, in: text)

        XCTAssertEqual(ranges.map { $0.map { (text as NSString).substring(with: $0) } }, [
            "Buoy one rolls.",
            nil,
            "Buoy three rolls.",
        ])
    }

    /// A passage rewritten whole, with no word in common, still gives every
    /// word to some sentence, in order, none overlapping.
    func testARewrittenPassageSharesItsWordsOutByPosition() {
        let sentences = ["Alpha beta gamma.", "Delta epsilon.", "Zeta eta theta iota."]
        let text = "One two three four five six seven eight nine."

        let ranges = TranscriptEditAlignment.ranges(of: sentences, in: text).compactMap { $0 }

        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges.first?.location, 0)
        XCTAssertEqual(ranges.last.map(NSMaxRange), (text as NSString).length)
        for (earlier, later) in zip(ranges, ranges.dropFirst()) {
            XCTAssertLessThanOrEqual(NSMaxRange(earlier), later.location, "\(ranges)")
        }
    }

    /// Words are matched without their case or the punctuation around
    /// them, so a fixed capital or comma keeps a sentence matched; a word of
    /// nothing but punctuation is matched as it is.
    func testWordsAreMatchedWithoutCaseOrSurroundingPunctuation() {
        XCTAssertEqual(TranscriptEditAlignment.key(of: "Porter."), "porter")
        XCTAssertEqual(TranscriptEditAlignment.key(of: "“Ahoy!”"), "ahoy")
        XCTAssertEqual(TranscriptEditAlignment.key(of: "—"), "—")
        XCTAssertEqual(TranscriptEditAlignment.words(in: "  a  b\n").map(\.range), [
            NSRange(location: 2, length: 1), NSRange(location: 5, length: 1),
        ])
    }

    /// A long chapter with a few edits keeps every untouched sentence
    /// exactly where it is, and the edited ones where their words are.
    func testALongChapterKeepsItsUntouchedSentencesExactly() {
        let sentences = (0..<3_000).map { "Buoy \($0) rolls in the swell." }
        var edited = sentences
        edited[1_200] = "Buoy 1200 rolls hard in the swell."
        edited.remove(at: 2_500)
        let text = edited.joined(separator: " ")

        let ranges = TranscriptEditAlignment.ranges(of: sentences, in: text)

        let nsText = text as NSString
        guard ranges.count == sentences.count else {
            return XCTFail("\(ranges.count) ranges for \(sentences.count) sentences")
        }
        XCTAssertEqual(ranges.first.flatMap { $0 }.map { nsText.substring(with: $0) }, sentences.first)
        XCTAssertEqual(ranges[1_200].map { nsText.substring(with: $0) }, "Buoy 1200 rolls hard in the swell.")
        XCTAssertNil(ranges[2_500])
        XCTAssertEqual(ranges.last.flatMap { $0 }.map { nsText.substring(with: $0) }, sentences.last)
    }

    // MARK: - Taking an Edit into the Transcript

    /// An edit laid over a transcript gives each sentence its edited words,
    /// keeps every sentence's time, drops the timings of words whose
    /// sentence changed, removes a sentence deleted, and marks the
    /// transcript edited; the result passes validation.
    func testAnEditTakesWordsKeepsTimesAndRemovesDeletedSentences() throws {
        let world = try makeIntegrationWorld("Transcript Edit Apply")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(transcript, for: book)
        let original = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let deleted = replacing(
            " " + MarkdownLiteral.minimallyEscaped("Rope coils dry on the pier.", smartPunctuation: true),
            with: "",
            in: original
        )
        let edited = replacing("The ferry bell", with: "The old ferry bell", in: deleted)
        let chapters = MarkdownCacheService.parseMultiChapterMarkdown(edited, bookTitle: book.title, bookAuthor: book.author).chapters
        var audioIndex = try BookContentAnalysisService.load(book: book).index
        audioIndex.transcript = nil
        let when = TranscriptFixtures.date.addingTimeInterval(86_400)

        let edit = try TranscriptEditing.apply(
            chapters,
            to: transcript,
            over: audioIndex,
            bookFileName: book.bookFileURL.lastPathComponent,
            editedAt: when
        )

        let files = edit.transcript.files
        XCTAssertEqual(files.map { $0.sentences.map(\.text) }, [
            ["Gannet wings fold over the breakwater."],
            ["The old ferry bell rings twice."],
        ])
        XCTAssertEqual(files.first?.sentences.first?.words.count, 6, "an unchanged sentence lost its words")
        XCTAssertEqual(files.last?.sentences.first?.words, [], "a changed sentence kept its words' timings")
        XCTAssertEqual(files.last?.sentences.first?.startMilliseconds, 0)
        XCTAssertEqual(files.last?.sentences.first?.endMilliseconds, 1_920)
        XCTAssertEqual(edit.transcript.editedAt, when)
        XCTAssertNil(edit.transcript.validationFailure())
        XCTAssertEqual(edit.sentences.map(\.count), [1, 1])
        let second = try XCTUnwrap(edit.sentences.last?.first)
        XCTAssertEqual(
            (try XCTUnwrap(chapters.last?.text) as NSString)
                .substring(with: NSRange(location: second.characterOffset, length: second.characterCount)),
            "The old ferry bell rings twice."
        )
        XCTAssertThrowsError(try TranscriptEditing.apply(
            Array(chapters.prefix(1)),
            to: transcript,
            over: audioIndex,
            bookFileName: book.bookFileURL.lastPathComponent,
            editedAt: when
        )) { error in
            XCTAssertEqual(error as? TranscriptEditError, .chaptersChanged(found: 1, expected: 2))
        }
    }

    /// A passage that no audio reads (FR113) is edited as a sentence is: it
    /// takes its new words and stays where it is read, and one deleted is
    /// gone, in the count that an earlier TextMouth keeps as well. A chapter
    /// that has nothing else takes an edit too.
    func testAnEditReachesThePassagesWithoutARecording() throws {
        let world = try makeIntegrationWorld("Unrecorded passages edited")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        var words = TranscriptionUIScripts.twoTracks
        words["02.wav"] = []
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: words)
        transcript.source = .narration
        transcript.passages = [
            TranscriptFixtures.passage("For the pilots.", at: 0),
            TranscriptFixtures.passage("Ropes are hemp.", at: 2_940),
            TranscriptFixtures.passage("Printed in May.", chapter: 1, at: 0),
        ]
        try TranscriptStore.install(transcript, for: book)
        let original = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let reworded = replacing("Printed in May.", with: "Printed in late May.", in: replacing("For the pilots.", with: "For all pilots.", in: original))
        let edited = replacing("Ropes are hemp.", with: "", in: reworded)
        var audioIndex = try BookContentAnalysisService.load(book: book).index
        audioIndex.transcript = nil

        let edit = try TranscriptEditing.apply(
            MarkdownCacheService.parseMultiChapterMarkdown(edited, bookTitle: book.title, bookAuthor: book.author).chapters,
            to: transcript,
            over: audioIndex,
            bookFileName: book.bookFileURL.lastPathComponent,
            editedAt: TranscriptFixtures.date
        )

        XCTAssertEqual(edit.transcript.passages, [
            TranscriptFixtures.passage("For all pilots.", at: 0),
            TranscriptFixtures.passage("Printed in late May.", chapter: 1, at: 0),
        ])
        XCTAssertEqual(edit.transcript.source?.passages, 2)
        XCTAssertEqual(edit.transcript.files, transcript.files, "a sentence took a passage's words")
        XCTAssertEqual(edit.sentences.map { $0.map(\.unrecorded) }, [[.text, nil, nil], [.text]])
        XCTAssertEqual(edit.sentences.first?.map(\.startMilliseconds), [0, 0, 1_500])
    }

    /// An edit in one passage invalidates only its own equation. Both the
    /// transcript and the new index must agree after the editor saves.
    func testEditedNarratorGapLosesOnlyItsOwnMath() throws {
        let world = try makeIntegrationWorld("Editing equations")
        let book = try world.makeSilentAudioBook(title: "Ratios", trackDurations: [3, 2])
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        let fraction = Equation.token("a", "mi").over(.token("b", "mi"), hasBar: true)
        var passage = TranscriptFixtures.passage("Take a/b.", at: 0)
        passage.equations = [EquationMark(end: "Take a/b".utf16.count, payload: fraction.payload)]
        var other = passage
        other.chapter = 1
        transcript.source = .narration
        transcript.passages = [passage, other]
        try TranscriptStore.install(transcript, for: book)
        let markdown = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let edited = try XCTUnwrap(markdown.range(of: "a/b"))
        let text = markdown.replacingCharacters(in: edited, with: "x/b")
        var audio = try BookContentAnalysisService.load(book: book).index
        audio.transcript = nil
        let result = try TranscriptEditing.apply(
            MarkdownCacheService.parseMultiChapterMarkdown(text, bookTitle: book.title, bookAuthor: book.author).chapters,
            to: transcript, over: audio, bookFileName: book.bookFileURL.lastPathComponent, editedAt: TranscriptFixtures.date
        )
        XCTAssertEqual(result.transcript.passages?.first?.text, "Take x/b.")
        XCTAssertNil(result.transcript.passages?.first?.equations)
        XCTAssertNil(result.sentences.first?.first?.equations)
        XCTAssertEqual(result.transcript.passages?.last, other)
        XCTAssertEqual(result.sentences.last?.first?.equations, other.equations)
    }

    /// An older cache gains comments on its next edit, including a paragraph
    /// the editor split off. The session and the next open both accept the
    /// new fingerprint. A marker typed by hand cannot retime the speech.
    func testEditingAnUnmarkedTranscriptRefreshesOnlyTheTimeLines() throws {
        let world = try makeIntegrationWorld("Transcript paragraph edit")
        let book = try world.makeSilentAudioBook(title: "Tickets", trackDurations: [3, 2])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let original = try String(contentsOf: cache, encoding: .utf8)
        let plain = original.components(separatedBy: "\n").filter { !$0.hasPrefix("<!-- time: ") }.joined(separator: "\n")
        try Data(plain.utf8).write(to: cache)
        let baseline = try BookTextEditSessions.baseline(of: book, access: .live).get()
        // Keep the editor's exact Markdown, including a soft line break.
        let wrapped = replacing("Gannet wings fold", with: "**Gannet** wings\nfold", in: plain)
        let edit = replacing(" Rope coils", with: "\n \n<!-- time: 7ms -->\nRope coils", in: wrapped)
        try Data(edit.utf8).write(to: cache)
        let texts = ReadingTextCache(folder: try makeSandboxDirectory("Edited transcript cache"))
        let checked = BookTextEditSessions.check(book, against: baseline, access: .live, readingTexts: texts)
        guard case .adopted(let taken) = checked.found else { return XCTFail("Edit refused") }
        let formatted = replacing("Gannet wings fold", with: "**Gannet** wings\nfold", in: original)
        let expected = replacing(" Rope coils", with: "\n \n<!-- time: 1500ms -->\nRope coils", in: formatted)
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), expected)
        XCTAssertEqual(taken.markedBytes, Data(expected.utf8))
        let after = try XCTUnwrap(checked.baseline)
        XCTAssertEqual(after.cache, FileFingerprint(of: cache, hasher: .md5))
        let index = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        XCTAssertFalse(TranscriptTextLoader.load(for: book, audioIndex: index).indexChanged)
        guard case .unchanged = BookTextEditSessions.check(book, against: after, access: .live, readingTexts: texts).found else {
            return XCTFail("The session mistook its own markers for an edit")
        }
    }

    /// Losing just the closing angle bracket makes the rest of the chapter
    /// an HTML comment. Those sentences must not be taken as deletions.
    func testUnclosedTimeCommentKeepsTheEditAndTheOriginalSentences() async throws {
        let world = try makeIntegrationWorld("Damaged transcript time")
        let book = try world.makeSilentAudioBook(title: "Tickets", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(transcript, for: book)
        let original = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let damaged = replacing("<!-- time: 0ms -->", with: "<!-- time: 0ms --", in: original)
        let parsed = MarkdownCacheService.parseMultiChapterMarkdown(damaged, bookTitle: book.title, bookAuthor: book.author)
        XCTAssertEqual(parsed.chapters.first?.text, "01", "The parser alone cannot distinguish hidden words from deletions")

        _ = try await saveAndCheck(
            damaged, refusal: .failed(BookTextEditWording.transcriptUnindexable), of: book, in: world
        )
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
    }

    /// The stamp and bytes follow a link. Exchanging its name would leave
    /// the editor saving to a different file from the one TextMouth reads.
    func testTimeRefreshNeverDetachesAnEditorsLink() throws {
        let world = try makeIntegrationWorld("Linked transcript edit")
        let book = try world.makeSilentAudioBook(title: "Tickets", trackDurations: [3, 2])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let target = try makeSandboxDirectory("Editor").appendingPathComponent("Draft.md")
        let edit = Data("First save".utf8)
        try edit.write(to: target)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: target)
        let stamp = try XCTUnwrap(FileStamp(of: cache))
        XCTAssertNil(try TranscriptStore.installText(Data("Marked".utf8), replacing: (edit, stamp), for: book))
        let later = Data("Next save".utf8)
        try later.write(to: target, options: .atomic)
        XCTAssertEqual(try Data(contentsOf: cache), later)
    }

    /// A disk may report the write failure only at the flush. The editor's
    /// save must still be in place and the temporary bytes must go.
    func testTimeRefreshChecksTheStagedWriteBeforeExchangingFiles() throws {
        let world = try makeIntegrationWorld("Time refresh out of space")
        let book = try world.makeSilentAudioBook(title: "Tickets", trackDurations: [3, 2])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edit = Data("First save".utf8)
        let marked = Data("Marked".utf8)
        try edit.write(to: cache)
        let stamp = try XCTUnwrap(FileStamp(of: cache))
        XCTAssertThrowsError(try TranscriptStore.installText(marked, replacing: (edit, stamp), for: book, flush: { staged in
            XCTAssertEqual(try Data(contentsOf: staged), marked)
            throw POSIXError(.ENOSPC)
        })) { error in
            XCTAssertExportFileError(error, POSIXError(.ENOSPC))
        }
        XCTAssertEqual(try Data(contentsOf: cache), edit)
        XCTAssertTrue(LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker).isEmpty)
    }

    /// A disk that fills up during the write itself leaves the first part of
    /// the file. Under its name it would be listed as a kept copy, though
    /// nobody wrote it, and Edit Text would add another at every opening.
    func testAStagedWriteCutShortLeavesNoKeptCopy() throws {
        let world = try makeIntegrationWorld("Staged write cut short")
        let book = try world.makeSilentAudioBook(title: "Tickets", trackDurations: [3, 2])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edit = Data("First save".utf8)
        try edit.write(to: cache)
        let stamp = try XCTUnwrap(FileStamp(of: cache))
        XCTAssertThrowsError(try TranscriptStore.installText(Data("Marked".utf8), replacing: (edit, stamp), for: book, write: { bytes, staged in
            try bytes.prefix(3).write(to: staged)
            throw POSIXError(.ENOSPC)
        })) { error in
            XCTAssertExportFileError(error, POSIXError(.ENOSPC))
        }
        XCTAssertEqual(try Data(contentsOf: cache), edit)
        XCTAssertTrue(LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker).isEmpty)
    }

    /// The final exchange can fail after a successful flush. Report the
    /// disk error, and let only a vanished name count as a competing save.
    func testTranscriptExchangeReportsTheDiskError() throws {
        let world = try makeIntegrationWorld("Transcript Exchange Error")
        let book = try world.makeSilentAudioBook(title: "Tickets", trackDurations: [3, 2])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edit = Data("Edited words".utf8)
        let marked = Data("With times".utf8)
        try edit.write(to: cache)
        let stamp = try XCTUnwrap(FileStamp(of: cache))

        for code in [POSIXErrorCode.ENOSPC, .EPERM, .ENOTSUP] {
            XCTAssertThrowsError(try TranscriptStore.installText(
                marked, replacing: (edit, stamp), for: book, swap: { _, _ in code.rawValue }
            )) { error in
                XCTAssertExportFileError(error, POSIXError(code))
            }
        }
        XCTAssertNil(try TranscriptStore.installText(marked, replacing: (edit, stamp), for: book, swap: { _, _ in ENOENT }))
        XCTAssertEqual(try Data(contentsOf: cache), edit)
        XCTAssertTrue(LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker).isEmpty)
    }

    /// If an editor filled an empty spot while TextMouth was preparing
    /// the first transcript, the new file is the editor's to keep.
    func testFirstTranscriptWriteRefusesAFileThatAppearsDuringTheFlush() throws {
        let world = try makeIntegrationWorld("First Transcript Write")
        let book = try world.makeSilentAudioBook(title: "Tickets", trackDurations: [3, 2])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let transcript = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let later = Data("Editor's save".utf8)
        // The JSON and Markdown callers both distinguish a collision (nil)
        // from other errors writing or flushing the file.
        for target in [cache, transcript] {
            let installed = try TranscriptStore.installText(
                Data("Transcript".utf8), replacing: nil, for: book, at: target,
                flush: { _ in try later.write(to: target, options: .withoutOverwriting) }
            )
            XCTAssertNil(installed)
            XCTAssertEqual(try Data(contentsOf: target), later)
            XCTAssertTrue(LibraryIndexQuarantine.existingCopies(of: target, marker: TextMouthPaths.keptTextCopyMarker).isEmpty)
        }
    }

    /// Even a save racing the rename itself wins. No temporary copy
    /// remains and no marker fingerprint is returned for the newer words.
    func testNewerSaveWinsDuringTimeLineExchange() throws {
        let world = try makeIntegrationWorld("Transcript time exchange")
        let book = try world.makeSilentAudioBook(title: "Tickets", trackDurations: [3, 2])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let first = Data("First edit".utf8)
        let later = Data("Next edit".utf8)
        try first.write(to: cache)
        let stamp = try XCTUnwrap(FileStamp(of: cache))
        var swaps = 0
        let installed = try TranscriptStore.installText(Data("Marked".utf8), replacing: (first, stamp), for: book, swap: { staged, url in
            if swaps == 0 {
                do { try later.write(to: url, options: .atomic) } catch { XCTFail(error.localizedDescription) }
            }
            swaps += 1
            return SavedFile.swapItems(staged, url)
        })
        XCTAssertEqual(swaps, 2)
        XCTAssertNil(installed)
        XCTAssertEqual(try Data(contentsOf: cache), later)
        XCTAssertTrue(LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker).isEmpty)
    }

    /// An editor can save once just before the exchange and again while
    /// TextMouth checks the displaced file. Even a return to the starting
    /// words is a new save. Keep both versions and report the conflict.
    func testUndoingATranscriptExchangeKeepsBothLaterSaves() throws {
        let initial = Data("open".utf8)
        let marked = Data("ours".utf8)
        let intervening = Data("First change".utf8)
        // The second save may even land inside the exchange back, after
        // the last check. It then has to survive as the kept copy.
        enum Arrival: CaseIterable { case newSize, sameStamp, duringUndo }
        for arrival in Arrival.allCases {
            let folder = try makeSandboxDirectory("Transcript exchange \(arrival)")
            let book = Book(title: "Tickets", format: .audio, filePath: folder.path, md5Hash: "")
            let cache = folder.appendingPathComponent("content.md")
            try initial.write(to: cache)
            let stamp = try XCTUnwrap(FileStamp(of: cache))
            let last = arrival == .newSize ? Data("Second change".utf8) : initial
            var swaps = 0
            let installed = try TranscriptStore.installText(marked, replacing: (initial, stamp), for: book, at: cache, swap: { staged, url in
                swaps += 1
                do {
                    if swaps == 1 {
                        try intervening.write(to: url, options: .atomic)
                    } else if arrival == .duringUndo {
                        try last.write(to: url, options: .atomic)
                    }
                    if let error = SavedFile.swapItems(staged, url) { return error }
                    if swaps == 1, arrival != .duringUndo {
                        let written = try XCTUnwrap(FileStamp(of: url))
                        var before = stat()
                        guard stat(url.path, &before) == 0 else { return errno }
                        try last.write(to: url, options: .atomic)
                        if arrival == .sameStamp {
                            var times = [before.st_atimespec, before.st_mtimespec]
                            XCTAssertEqual(utimensat(AT_FDCWD, url.path, &times, 0), 0)
                            XCTAssertEqual(FileStamp(of: url), written)
                        }
                    }
                    return nil
                } catch {
                    XCTFail(error.localizedDescription)
                    return EIO
                }
            })
            XCTAssertNil(installed)
            XCTAssertEqual(swaps, arrival == .duringUndo ? 2 : 1)
            XCTAssertEqual(try Data(contentsOf: cache), arrival == .duringUndo ? intervening : last)
            let copies = LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker)
            XCTAssertEqual(copies.count, 1)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.first)), arrival == .duringUndo ? last : intervening)
        }
    }

    /// Parsing the Markdown and checking the audio both take time. A
    /// transcript arriving in either gap must survive, and the listener
    /// must get the usual refusal and a copy of their own edit.
    func testAChangedTranscriptWinsWhileTakingAnEdit() throws {
        let world = try makeIntegrationWorld("Transcript changed during edit")
        let texts = ReadingTextCache(folder: try makeSandboxDirectory("Transcript edit cache"))
        for duringAudioCheck in [false, true] {
            let book = try world.makeSilentAudioBook(title: duringAudioCheck ? "Vote" : "Attendance", trackDurations: [3, 2])
            var transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
            transcript.editedAt = TranscriptFixtures.date
            try TranscriptStore.install(transcript, for: book)
            let url = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
            let cache = MarkdownCacheService.cacheURL(for: book)
            let date = [FileAttributeKey.modificationDate: TranscriptFixtures.date]
            try FileManager.default.setAttributes(date, ofItemAtPath: url.path)
            let baseline = try BookTextEditSessions.baseline(of: book, access: .live).get()
            let original = try String(contentsOf: cache, encoding: .utf8)
            let edited = Data(replacing("The ferry bell", with: "The small brass bell", in: original).utf8)
            try edited.write(to: cache, options: .atomic)
            transcript.editedAt = TranscriptFixtures.date.addingTimeInterval(86_400)
            let later = try TranscriptStore.encoded(transcript)
            if !duringAudioCheck {
                // The first stamp check can still report unchanged when
                // a sync service preserves the size and date of a save.
                try later.write(to: url, options: .atomic)
                try FileManager.default.setAttributes(date, ofItemAtPath: url.path)
                XCTAssertEqual(FileStamp(of: url), try XCTUnwrap(baseline.source).stamp)
            }
            let access = MaintenanceFileAccess(isDataless: { file in
                if duringAudioCheck, file.lastPathComponent == "01.wav" {
                    do { try later.write(to: url, options: .atomic) } catch { XCTFail(error.localizedDescription) }
                }
                return false
            })

            let checked = BookTextEditSessions.check(book, against: baseline, access: access, readingTexts: texts)

            XCTAssertEqual(try Data(contentsOf: url), later)
            XCTAssertEqual(try Data(contentsOf: cache), edited)
            guard case .refused(.transcriptChanged, _, let copy) = checked.found else {
                return XCTFail("A competing save must be reported as a changed transcript")
            }
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copy)), edited)
        }
    }

    /// The record goes away after transcript.json was written. A save from
    /// another editor in that gap must survive the failed commit (B124).
    func testRefusedTranscriptEditKeepsALaterSave() async throws {
        let world = try makeIntegrationWorld("Transcript rollback")
        let book = try world.makeSilentAudioBook(title: "Pier Accounts", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(transcript, for: book)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        let url = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let before = try Data(contentsOf: url)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edited = replacing("The ferry bell", with: "The brass bell", in: try String(contentsOf: cache, encoding: .utf8))
        try edited.write(to: cache, atomically: true, encoding: .utf8)
        let chapters = MarkdownCacheService.parseMultiChapterMarkdown(edited, bookTitle: book.title, bookAuthor: book.author).chapters
        let fingerprint = try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        let later = before + Data("\n".utf8)
        let access = MaintenanceFileAccess(isDataless: { file in
            guard file == record, (try? Data(contentsOf: url)) != before else { return false }
            try? later.write(to: url, options: .atomic)
            return true
        })
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        do {
            let previous = LibraryPersistenceService._useRecordAccessForTesting(access)
            defer { LibraryPersistenceService._useRecordAccessForTesting(previous) }
            XCTAssertNil(try TranscriptStore.takeEdit(chapters, markdown: edited, cache: fingerprint, of: book))
        }

        XCTAssertEqual(try Data(contentsOf: url), later)
        let copies = LibraryIndexQuarantine.existingCopies(of: url, marker: TextMouthPaths.keptTextCopyMarker)
        let copy = try XCTUnwrap(copies.first)
        XCTAssertEqual(try Data(contentsOf: copy), before)
        XCTAssertFalse(PackageFileNames.isPackageContentName(copy.lastPathComponent))
        XCTAssertTrue(StoreBackup.isLeftOut(copy.lastPathComponent))
        let heard = await eventuallyHolds {
            announcements.messages.contains(SentenceWording.labelled(book.title, KeptCopyWording.kept))
        }
        XCTAssertTrue(heard)
    }

    /// Edit Text opens a transcribed audiobook's text, and a save there is
    /// taken into transcript.json: the reader shows the edit as the book
    /// plays on, content.md stays as the user saved it, the record's layer
    /// is fingerprinted with both files, VoiceOver hears "Text updated",
    /// and the next open reads the edit without writing anything again.
    func testAnEditOfATranscribedAudiobookIsTakenIntoItsTranscript() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Taken")
        let title = "Breakwater Notes \(UUID().uuidString.prefix(8))"
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [3, 2])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let reader = world.openReader(for: book)
        let loaded = await eventuallyHolds { !reader.isLoading }
        XCTAssertTrue(loaded, "the reader never loaded")
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edited = replacing(
            MarkdownLiteral.minimallyEscaped("on the pier.", smartPunctuation: true),
            with: MarkdownLiteral.minimallyEscaped("on the jetty.", smartPunctuation: true),
            in: try String(contentsOf: cache, encoding: .utf8)
        )

        XCTAssertTrue(BookTextEditor.canEditText(of: book, isTranscribed: true))
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertEqual(editor.recorder.opened.map(\.file), [cache])
        try edited.write(to: cache, atomically: true, encoding: .utf8)
        editor.editor.appBecameActive()

        let shown = await eventuallyHolds { reader.content?.transcript?.chapterText(0)?.contains("jetty") == true }
        XCTAssertTrue(shown, "the reader never showed the edit")
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), edited, "content.md is not as the user saved it")
        guard case .found(let transcript) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("the transcript cannot be read")
        }
        XCTAssertEqual(transcript.files.first?.sentences.last?.text, "Rope coils dry on the jetty.")
        XCTAssertEqual(transcript.files.first?.sentences.last?.startMilliseconds, 1_500)
        XCTAssertNotNil(transcript.editedAt)
        let record = try BookInfo.load(from: book.tmbDirectory)
        let layer = try XCTUnwrap(record.contentIndex?.transcript)
        XCTAssertEqual(layer.textCacheFingerprint.source.digest,
                       try FileImportService.md5Hash(of: TextMouthPaths.transcriptPath(in: book.tmbDirectory)))
        XCTAssertEqual(layer.textCacheFingerprint.cache.digest, try FileImportService.md5Hash(of: cache))
        XCTAssertEqual(announcements.messages, [BookTextEditWording.updated])

        let reopened = TranscriptTextLoader.load(for: book, audioIndex: try XCTUnwrap(record.contentIndex))
        XCTAssertFalse(reopened.indexChanged)
        XCTAssertTrue(reopened.text?.chapterText(0)?.contains("jetty") == true, "the next open lost the edit")
        XCTAssertEqual(debugLogLines(containing: "TRANSCRIPT_TEXT_REBUILT: \(title):"), [])
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), edited, "the next open wrote the text again")
    }

    /// An edit that drops a chapter is refused and kept beside content.md,
    /// saying why; the transcript is as it was, and a reader opening the
    /// book plays its audio without the text rather than writing the text
    /// again over the edit.
    func testAnEditChangingTheChaptersIsRefusedAndKept() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Chapters")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(transcript, for: book)
        let editor = makeEditor(sessions: .shared)
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let cache = MarkdownCacheService.cacheURL(for: book)
        let original = try String(contentsOf: cache, encoding: .utf8)
        let merged = original.replacingOccurrences(of: MarkdownCacheService.chapterMarker(title: "02") + "\n", with: "")
        XCTAssertNotEqual(merged, original, "the fixture's chapter marker was not found")

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        try merged.write(to: cache, atomically: true, encoding: .utf8)
        let heard = await check(book, with: editor, in: announcements)

        let kept = try XCTUnwrap(keptCopies(of: book).first, "the refused edit was not kept")
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), merged)
        XCTAssertEqual(heard, [BookTextEditWording.notTaken(
            .chaptersChanged(found: 1, expected: 2),
            bookTitle: book.title,
            keptCopy: kept
        )])
        XCTAssertTrue(heard.first?.contains("has 1 chapter, but the audiobook has 2 chapters") == true, "\(heard)")
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))

        let loaded = try ReaderViewModel.readContent(of: book, readingTexts: nil)
        XCTAssertNil(loaded.content.transcript, "the text was shown over an edit not taken")
        XCTAssertEqual(loaded.content.chapters.count, 2, "the audio did not load")
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), merged, "the text was written again over the edit")
        // The reader is told why no text is shown, for Search in Book to say.
        guard case .editHeld(let refusal, let heldCopy)? = loaded.transcriptWithheld else {
            return XCTFail("the load did not say the edit is held: \(String(describing: loaded.transcriptWithheld))")
        }
        XCTAssertEqual(refusal, .chaptersChanged(found: 1, expected: 2))
        XCTAssertEqual(heldCopy?.lastPathComponent, kept.lastPathComponent)
    }

    /// A content.md the user changed without the edit being taken is kept
    /// beside it before the loader writes the text again from the
    /// transcript, so nothing they saved is lost.
    func testTheLoaderKeepsTextTheUserSavedBeforeWritingItAgain() throws {
        let world = try makeIntegrationWorld("Transcript Edit Kept")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let generated = try String(contentsOf: cache, encoding: .utf8)
        let handEdit = generated + "\n\nA note added by hand."
        try handEdit.write(to: cache, atomically: true, encoding: .utf8)

        let load = TranscriptTextLoader.load(for: book, audioIndex: try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex))

        XCTAssertNotNil(load.text)
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), generated)
        let kept = try XCTUnwrap(keptCopies(of: book).first, "the hand edit was not kept")
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), handEdit)

        // Writing the same text again keeps nothing more.
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        XCTAssertEqual(keptCopies(of: book), [kept])
    }

    // MARK: - Edits the Transcript Cannot Hold

    /// A transcript for the two silent tracks in which the second was heard
    /// saying nothing: its chapter holds a heading and no sentence.
    private static let firstTrackOnly: [String: [TranscriptSentence]] = [
        "01.wav": TranscriptionUIScripts.twoTracks["01.wav"] ?? [],
        "02.wav": [],
    ]

    /// Renaming a chapter's heading is refused before any sentence is
    /// aligned: the heading comes from the audio's chapter title, which the
    /// transcript cannot keep another of. A heading removed, or another
    /// added, is refused too; an edit of the sentences alone is taken, and
    /// the text as written is not an edit.
    func testAnEditChangingAHeadingIsRefusedAndAnEditOfSentencesIsTaken() throws {
        let world = try makeIntegrationWorld("Transcript Edit Heading Unit")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(transcript, for: book)
        let original = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let marker = MarkdownCacheService.chapterMarker(title: "02")

        XCTAssertNoThrow(try apply(original, to: transcript, of: book), "the text as written is not an edit")
        XCTAssertNoThrow(
            try apply(replacing("The ferry bell", with: "The old ferry bell", in: original), to: transcript, of: book),
            "an edit of sentences was refused"
        )
        // Renamed, with the same marker.
        XCTAssertThrowsError(try apply(replacing(marker + "\n# 02", with: marker + "\n# Ferry", in: original), to: transcript, of: book)) {
            XCTAssertEqual($0 as? TranscriptEditError, .headingChanged)
        }
        // Removed: the chapter is left with its marker and its sentence.
        XCTAssertThrowsError(try apply(replacing(marker + "\n# 02\n\n", with: marker + "\n\n", in: original), to: transcript, of: book)) {
            XCTAssertEqual($0 as? TranscriptEditError, .headingChanged)
        }
        // Added: a second heading in the chapter.
        XCTAssertThrowsError(try apply(replacing(marker + "\n# 02\n\n", with: marker + "\n# 02\n\n## Bells\n\n", in: original), to: transcript, of: book)) {
            XCTAssertEqual($0 as? TranscriptEditError, .headingChanged)
        }
    }

    /// Words typed into a chapter the transcript heard no speech in have no
    /// sentence to join and are refused; white space there is not words, and
    /// an edit of the other chapter's sentences is taken.
    func testWordsTypedIntoAChapterWithoutSentencesAreRefused() throws {
        let world = try makeIntegrationWorld("Transcript Edit Silent Unit")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.firstTrackOnly)
        try TranscriptStore.install(transcript, for: book)
        let original = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)

        XCTAssertNoThrow(try apply(original + "\n\n   \n", to: transcript, of: book), "white space was refused")
        XCTAssertNoThrow(
            try apply(replacing("fold over", with: "folded over", in: original), to: transcript, of: book),
            "an edit of sentences was refused"
        )
        XCTAssertThrowsError(try apply(original + "\n\nA spoken afterthought.", to: transcript, of: book)) {
            XCTAssertEqual($0 as? TranscriptEditError, .wordsWithoutSentences)
        }
    }

    /// A renamed heading is refused and kept beside content.md, saying why
    /// and where; the transcript is as it was, and the text on disk is the
    /// user's, not written over.
    func testAnEditRenamingAHeadingIsRefusedAndKept() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Heading")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(transcript, for: book)
        let original = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let marker = MarkdownCacheService.chapterMarker(title: "02")

        let heard = try await saveAndCheck(
            replacing(marker + "\n# 02", with: marker + "\n# Ferry", in: original),
            refusal: .headingChanged,
            of: book,
            in: world
        )

        XCTAssertTrue(heard.first?.contains("changes a chapter's heading, which comes from its audio") == true, "\(heard)")
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
    }

    /// Words added to a chapter the transcript heard no speech in are
    /// refused and kept beside content.md the same way.
    func testAnEditAddingWordsToAChapterWithoutSentencesIsRefusedAndKept() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Silent")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.firstTrackOnly)
        try TranscriptStore.install(transcript, for: book)
        let original = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)

        let heard = try await saveAndCheck(
            original + "\n\nA spoken afterthought.",
            refusal: .wordsWithoutSentences,
            of: book,
            in: world
        )

        XCTAssertTrue(heard.first?.contains("adds words to a chapter with no speech") == true, "\(heard)")
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
    }

    /// The two new refusals are worded exactly so.
    func testTheNewRefusalsAreWordedExactly() {
        XCTAssertEqual(
            BookTextEditWording.refused(.headingChanged, bookTitle: "Harbour Pilots"),
            "Text not updated: the edited transcript of Harbour Pilots changes a chapter's heading, which comes from its audio. "
                + "Put it back and save again; the book keeps its old text until then."
        )
        XCTAssertEqual(
            BookTextEditWording.refused(.wordsWithoutSentences, bookTitle: "Harbour Pilots"),
            "Text not updated: the edited transcript of Harbour Pilots adds words to a chapter with no speech, "
                + "where they can't be kept. Remove them and save again; the book keeps its old text until then."
        )
        XCTAssertTrue(BookTextEditRefusal.headingChanged.keepsEarlierText)
        XCTAssertTrue(BookTextEditRefusal.wordsWithoutSentences.keepsEarlierText)
    }

    // MARK: - What Goes with an Edited Transcript

    /// The Transcribe Audio sheet of a book whose transcript the user
    /// edited says that transcribing again replaces the edits, beside
    /// Retranscribe.
    func testTranscribeAgainSaysItReplacesTheUsersEdits() async {
        var transcript = TranscriptFixtures.transcript([(path: "01.mp3", duration: 1_000, sentences: [])])
        let when = TranscriptFixtures.date.addingTimeInterval(86_400)
        transcript.editedAt = when
        let model = TranscriptionSheetModel(
            request: .book(TranscriptionSheetTests.audiobook("Harbour Bells")),
            library: nil,
            services: makeSheetServices(transcript: .found(transcript))
        )

        await model.load()

        let warning = "You edited this transcript on \(TranscriptionWording.day(when)). Transcribing again replaces your edits."
        XCTAssertEqual(model.editedLine, warning)
        XCTAssertTrue(model.noticeLines.contains(warning))
        XCTAssertTrue(model.readyLines.contains(warning), "VoiceOver does not hear the warning")
        XCTAssertEqual(model.transcribeTitle, "Retranscribe")
    }

    /// Deleting an edited transcript says the edits go too.
    func testDeletingAnEditedTranscriptSaysTheEditsGoToo() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Deletion")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        transcript.editedAt = TranscriptFixtures.date
        let presenter = TranscriptionPresenter(services: { self.makeSheetServices(transcript: .found(transcript)) })

        await presenter.confirmDeletion(of: book, library: world.library, window: nil)

        XCTAssertEqual(presenter.deletion?.isEdited, true)
    }

    /// An audiobook without a transcript still has no text to edit: Edit
    /// Text says so, and opens nothing.
    func testAnAudiobookWithoutATranscriptHasNoTextToEdit() async throws {
        let world = try makeIntegrationWorld("Transcript Edit None")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)

        XCTAssertEqual(announcements.messages, [BookTextEditWording.noText(bookTitle: book.title)])
        XCTAssertEqual(editor.recorder.opened.count, 0)
        XCTAssertFalse(BookTextEditor.canEditText(of: book, isTranscribed: false))
        XCTAssertEqual(
            BookTextEditWording.noText(bookTitle: "Moby-Dick"),
            "Moby-Dick is an audiobook without a transcript, so it has no text to edit. Transcribe it first, with Transcribe Audio."
        )
    }

    // MARK: - Changes That Rewrite the Transcript

    /// Delete Transcript takes a pending edit before asking. VoiceOver
    /// hears "Text updated" and the question now mentions that edit.
    func testDeleteTranscriptTakesAPendingEditThenEndsTheSession() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Then Delete")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let editor = makeEditor(sessions: world.library.textEditSessions)
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edited = replacing(
            MarkdownLiteral.minimallyEscaped("on the pier.", smartPunctuation: true),
            with: MarkdownLiteral.minimallyEscaped("on the jetty.", smartPunctuation: true),
            in: try String(contentsOf: cache, encoding: .utf8)
        )
        try edited.write(to: cache, atomically: true, encoding: .utf8)
        let sheetAnnouncements = SheetAnnouncements()
        let store = TranscribedBooks()
        store.record(book.id, isTranscribed: true)
        let presenter = TranscriptionPresenter(services: {
            var services = self.makeSheetServices(
                transcribedBooks: store,
                pauseTextEdit: { await editor.editor.pauseEditing(of: $0) },
                resumeTextEdit: { await editor.editor.resumeEditing(of: $0) },
                announcements: sheetAnnouncements
            )
            services.readTranscript = { TranscriptStore.review(from: $0.tmbDirectory) }
            return services
        })
        await presenter.confirmDeletion(of: book, library: world.library, window: nil)
        let request = try XCTUnwrap(presenter.deletion)
        XCTAssertTrue(request.isEdited)
        XCTAssertTrue(editor.sessions.isEditing(book.id), "asking should leave editing open")

        await presenter.deleteConfirmed(request)

        let heard = await eventuallyHolds(timeout: 2) { announcements.messages == [BookTextEditWording.updated] }
        XCTAssertTrue(heard, "the pending edit was not taken first: \(announcements.messages)")
        XCTAssertNil(presenter.notice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.transcriptPath(in: book.tmbDirectory).path))
        XCTAssertFalse(editor.sessions.isEditing(book.id), "the session outlived the transcript")
        XCTAssertEqual(sheetAnnouncements.messages, ["Deleted the transcript of Breakwater Notes."])
    }

    /// An edit that can't be taken, here one that drops a chapter, doesn't
    /// keep its transcript from being deleted. The question says that edits
    /// go too, and the copy kept of the refused one stays.
    func testDeleteTranscriptWorksWithAnEditThatCannotBeTaken() async throws {
        let world = try makeIntegrationWorld("Refused Edit Then Delete")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let editor = makeEditor(sessions: world.library.textEditSessions)
        defer { editor.editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let merged = replacing(
            MarkdownCacheService.chapterMarker(title: "02") + "\n", with: "", in: try String(contentsOf: cache, encoding: .utf8)
        )
        try merged.write(to: cache, atomically: true, encoding: .utf8)
        let presenter = TranscriptionPresenter(services: {
            var services = self.makeSheetServices(
                pauseTextEdit: { await editor.editor.pauseEditing(of: $0) },
                resumeTextEdit: { await editor.editor.resumeEditing(of: $0) }
            )
            services.readTranscript = { TranscriptStore.review(from: $0.tmbDirectory) }
            return services
        })

        await presenter.confirmDeletion(of: book, library: world.library, window: nil)
        let request = try XCTUnwrap(presenter.deletion, presenter.notice?.message ?? "nothing was asked")
        XCTAssertTrue(request.isEdited)
        await presenter.deleteConfirmed(request)

        XCTAssertNil(presenter.notice)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(try keptCopies(of: book).map { try String(contentsOf: $0, encoding: .utf8) }, [merged])
    }

    /// A session editing a transcribed book hears when the loader writes the
    /// book's text again, as it does once for each book whose text was
    /// written before the text escaped only what the reader needs (layer
    /// 1.0.0): the text the session starts from is the one just written, so
    /// the rewrite is not taken as the user's edit. Nothing is spoken, the
    /// transcript is not marked edited, and an edit saved afterwards is still
    /// taken.
    func testTheLoadersRewriteOfAnOlderTextIsNotTakenAsAnEdit() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Rewrite")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes \(UUID().uuidString.prefix(8))", trackDurations: [9, 6])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptTextTests.sentences)
        let installation = try TranscriptStore.install(transcript, for: book)
        // As version 1.0.0 left the book: every punctuation character
        // escaped, and a layer of that version fingerprinting that file.
        let cache = MarkdownCacheService.cacheURL(for: book)
        let oldBytes = Data(TranscriptTextTests.fullyEscapedMarkdown.utf8)
        try oldBytes.write(to: cache)
        var oldLayer = try XCTUnwrap(installation.index.transcript)
        oldLayer.version = "1.0.0"
        oldLayer.textCacheFingerprint.cache = FileFingerprint(
            stamp: try XCTUnwrap(FileStamp(of: cache)),
            digest: FingerprintHasher.md5.digestOfData(oldBytes)
        )
        var oldIndex = installation.index
        oldIndex.transcript = oldLayer
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertEqual(editor.sessions.baseline(of: book.id)?.cache.digest, FingerprintHasher.md5.digestOfData(oldBytes))

        // The book opens, and the loader writes its text again.
        let load = TranscriptTextLoader.load(for: book, audioIndex: oldIndex, sessions: editor.sessions)

        let written = try String(contentsOf: cache, encoding: .utf8)
        XCTAssertEqual(written, TranscriptTextTests.expectedMarkdown, "the loader did not write the text again")
        XCTAssertNotNil(load.text)
        XCTAssertEqual(
            editor.sessions.baseline(of: book.id)?.cache,
            load.index.transcript?.textCacheFingerprint.cache,
            "the session still starts from the text the rewrite replaced"
        )
        let heard = await check(book, with: editor, in: announcements)
        XCTAssertEqual(heard, [], "TextMouth's own rewrite was announced as the user's edit")
        guard case .found(let after) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("the transcript cannot be read")
        }
        XCTAssertNil(after.editedAt, "the rewrite marked the transcript edited")

        // The session goes on: a save afterwards is taken as any is.
        let edited = replacing("Carts wait at the toll.", with: "Carts wait at the quay.", in: written)
        try edited.write(to: cache, atomically: true, encoding: .utf8)
        let heardEdit = await check(book, with: editor, in: announcements)
        XCTAssertEqual(heardEdit, [BookTextEditWording.updated])
        guard case .found(let taken) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("the transcript cannot be read after the edit")
        }
        XCTAssertNotNil(taken.editedAt)
    }

    // MARK: - A Session Whose Book Is Gone

    /// A session whose book left the library (removed, or an episode whose
    /// download was deleted and whose row moved to its feed's shelf) says
    /// so the next time it is checked, naming the book, and ends; a second
    /// check says nothing.
    func testASessionWhoseBookLeftTheLibrarySaysSoOnceAndEnds() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Book Gone")
        let book = try world.makeSilentAudioBook(title: "Ep. 378", trackDurations: [3, 2])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertTrue(editor.sessions.isEditing(book.id))
        world.library.library.books.removeAll { $0.id == book.id }

        let first = await check(book, with: editor, in: announcements)
        let second = await check(book, with: editor, in: announcements)

        XCTAssertEqual(first, [BookTextEditWording.stoppedBookGone(bookTitle: "Ep. 378")])
        XCTAssertEqual(second, [], "the session said it had stopped twice")
        XCTAssertFalse(editor.sessions.isEditing(book.id), "the session outlived its book")
    }

    /// The sentence a session that ended because its book is gone speaks.
    func testTheBookGoneWordingIsPinned() {
        XCTAssertEqual(
            BookTextEditWording.stoppedBookGone(bookTitle: "Ep. 378"),
            "Text not updated: Ep. 378 was removed, or its download deleted, so Edit Text has stopped for it."
        )
    }

    // MARK: - A Feed Episode's Transcript

    /// A feed episode's transcript can be edited (October 23, 2026): two
    /// saves in one session are both taken into the transcript in the
    /// episode's package in its feed's folder, and VoiceOver hears where the
    /// transcript stays after the first save only.
    func testAnEditOfAFeedEpisodesTranscriptIsTakenAndSaysWhereItStays() async throws {
        let world = try makeIntegrationWorld("Transcript Edit Feed Episode")
        let episode = try makeFeedEpisode(in: world, title: "Breakwater Notes \(UUID().uuidString.prefix(8))")
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: episode, sentences: TranscriptionUIScripts.twoTracks), for: episode)
        let reader = world.openReader(for: episode)
        let loaded = await eventuallyHolds { !reader.isLoading }
        XCTAssertTrue(loaded, "the reader never loaded")
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let cache = MarkdownCacheService.cacheURL(for: episode)
        XCTAssertTrue(episode.isFeedItem)
        XCTAssertTrue(BookTextEditor.canEditText(of: episode, isTranscribed: true))

        // The first save: the jetty replaces the pier, and the note is heard.
        await editor.editor.edit(episode, choosingApp: false, in: world.library, from: nil)
        let first = replacing(
            MarkdownLiteral.minimallyEscaped("on the pier.", smartPunctuation: true),
            with: MarkdownLiteral.minimallyEscaped("on the jetty.", smartPunctuation: true),
            in: try String(contentsOf: cache, encoding: .utf8)
        )
        try first.write(to: cache, atomically: true, encoding: .utf8)
        let heardFirst = await check(episode, with: editor, in: announcements)

        // The second save, in the same session: only "Text updated".
        let second = replacing(
            MarkdownLiteral.minimallyEscaped("on the jetty.", smartPunctuation: true),
            with: MarkdownLiteral.minimallyEscaped("on the quay.", smartPunctuation: true),
            in: first
        )
        try second.write(to: cache, atomically: true, encoding: .utf8)
        let heardSecond = await check(episode, with: editor, in: announcements)

        XCTAssertEqual(heardFirst + heardSecond, [BookTextEditWording.updatedInFeed, BookTextEditWording.updated])
        guard case .found(let transcript) = TranscriptStore.read(from: episode.tmbDirectory) else {
            return XCTFail("the transcript cannot be read")
        }
        XCTAssertEqual(transcript.files.first?.sentences.last?.text, "Rope coils dry on the quay.")
        XCTAssertNotNil(transcript.editedAt)
        XCTAssertTrue(episode.tmbDirectory.path.contains(FeedPaths.itemsFolder(of: try XCTUnwrap(episode.feedLink).feedID, in: TextMouthPaths.root).path))
    }

    /// The new sentences are exactly these: the note a feed episode's
    /// transcript carries, and the announcement of the first edit taken.
    func testTheFeedEpisodeTranscriptWordingIsPinned() {
        let note = "The transcript, with your changes, stays with the episode in its feed, "
            + "even after its download is deleted. Deleting the episode or feed deletes it; "
            + "Move to Library keeps it as a book."
        XCTAssertEqual(TranscriptionWording.feedEpisodeTranscriptNote, note)
        XCTAssertEqual(BookTextEditWording.updatedInFeed, "Text updated. " + note)
        XCTAssertEqual(BookTextEditWording.updated, "Text updated")
    }

    // MARK: - Fixtures

    /// An editor of the test's own and what it was asked to do.
    private struct TranscriptEditor {
        let editor: BookTextEditor
        let recorder: EditorRecorder
        let sessions: BookTextEditSessions
    }

    /// A silent two-track audiobook of the world's library turned into an
    /// episode in a feed of its own: its package moved into the feed's
    /// folder in the (sandboxed) data directory, and its row given a feed
    /// link, as a downloaded episode's is. The feed's folder is removed when
    /// the test ends.
    private func makeFeedEpisode(in world: IntegrationWorld, title: String) throws -> Book {
        var book = try world.makeSilentAudioBook(title: title, trackDurations: [3, 2])
        let link = FeedBookLink(feedID: UUID(), itemID: "guid:\(UUID().uuidString)")
        let itemsFolder = FeedPaths.itemsFolder(of: link.feedID, in: TextMouthPaths.root)
        addTeardownBlock { try? FileManager.default.removeItem(at: itemsFolder) }
        let oldPackage = book.tmbDirectory
        book.feedLink = link
        try FileManager.default.createDirectory(at: itemsFolder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: oldPackage, to: book.tmbDirectory)
        // The audiobook's tracks moved with its package.
        book.filePath = book.tmbDirectory.appendingPathComponent("Tracks", isDirectory: true).path
        let index = try XCTUnwrap(world.library.library.books.firstIndex { $0.id == book.id })
        world.library.library.books[index] = book
        return book
    }

    /// An editor whose explanation, app chooser, and opener are a
    /// recorder's, remembering its explanation in a sandboxed store, with
    /// sessions of its own dropping reading texts from a sandbox folder, or
    /// `sessions` when given (the app's, for a reader to settle an edit).
    private func makeEditor(sessions given: BookTextEditSessions? = nil) -> TranscriptEditor {
        let recorder = EditorRecorder()
        let readingTexts = ReadingTextCache(
            folder: HostedTestSandbox.home.appendingPathComponent("Transcript Edit Reading Texts \(UUID().uuidString)")
        )
        let sessions = given ?? BookTextEditSessions(readingTexts: readingTexts)
        let editor = BookTextEditor(
            sessions: sessions,
            preferences: makeSandboxedPreferences("Transcript Edit"),
            notificationCenter: NotificationCenter(),
            explain: { title, _ in recorder.explain(title) },
            chooseApp: { title, _ in recorder.chooseApp(title) },
            open: { file, app in try recorder.open(file, app) },
            isAppActive: { true }
        )
        return TranscriptEditor(editor: editor, recorder: recorder, sessions: sessions)
    }

    /// Checks `book` through `editor` as TextMouth becoming active does, and
    /// returns what VoiceOver heard since, waiting a moment for it.
    private func check(_ book: Book, with editor: TranscriptEditor, in announcements: AnnouncementCapture) async -> [String] {
        let before = announcements.messages.count
        editor.editor.appBecameActive()
        // The check runs on the sessions' queue; a check queued after it
        // returns once it has run, and its report reaches the main actor.
        await withCheckedContinuation { continuation in
            editor.sessions.queue.async { continuation.resume() }
        }
        _ = await eventuallyHolds(timeout: 2) { announcements.messages.count > before }
        return Array(announcements.messages.dropFirst(before))
    }

    /// `text` with `target` replaced by `replacement`, failing the test
    /// when `target` is not in it: content.md escapes what TextMouth's
    /// reader needs escaped (quotes, runs of dashes or dots, and Markdown's
    /// own characters: `MarkdownLiteral.minimallyEscaped` with
    /// `smartPunctuation`), so an edit written against the plain text of such
    /// a sentence would otherwise change nothing and test nothing.
    private func replacing(
        _ target: String,
        with replacement: String,
        in text: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> String {
        XCTAssertTrue(text.contains(target), "content.md does not hold \"\(target)\"", file: file, line: line)
        return text.replacingOccurrences(of: target, with: replacement)
    }

    /// Lays `markdown`, content.md as the user saved it, over `transcript`
    /// as an edit of `book`'s text is, without touching any file.
    private func apply(_ markdown: String, to transcript: Transcript, of book: Book) throws {
        let chapters = MarkdownCacheService.parseMultiChapterMarkdown(markdown, bookTitle: book.title, bookAuthor: book.author).chapters
        var audioIndex = try BookContentAnalysisService.load(book: book).index
        audioIndex.transcript = nil
        _ = try TranscriptEditing.apply(
            chapters,
            to: transcript,
            over: audioIndex,
            bookFileName: book.bookFileURL.lastPathComponent,
            editedAt: TranscriptFixtures.date.addingTimeInterval(86_400)
        )
    }

    /// Opens `book`'s text for editing, saves `markdown` as the edit, and
    /// checks that it is refused as `refusal` and kept beside content.md,
    /// what VoiceOver hears being the refusal with where it was kept, and
    /// content.md being as saved. Returns what VoiceOver heard.
    private func saveAndCheck(
        _ markdown: String,
        refusal: BookTextEditRefusal,
        of book: Book,
        in world: IntegrationWorld
    ) async throws -> [String] {
        let editor = makeEditor(sessions: .shared)
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let cache = MarkdownCacheService.cacheURL(for: book)

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        try markdown.write(to: cache, atomically: true, encoding: .utf8)
        let heard = await check(book, with: editor, in: announcements)

        let kept = try XCTUnwrap(keptCopies(of: book).first, "the refused edit was not kept")
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), markdown)
        XCTAssertEqual(heard, [BookTextEditWording.notTaken(refusal, bookTitle: book.title, keptCopy: kept)])
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), markdown, "the text was written again over the edit")
        return heard
    }

    /// The copies of the user's text kept beside `book`'s content.md,
    /// oldest first.
    private func keptCopies(of book: Book) -> [URL] {
        LibraryIndexQuarantine.existingCopies(
            of: MarkdownCacheService.cacheURL(for: book),
            marker: TextMouthPaths.keptTextCopyMarker
        )
    }
}
