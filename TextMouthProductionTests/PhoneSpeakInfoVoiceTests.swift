import AVFoundation
import XCTest
@testable import TextMouth

/// Speak Info and Speak Full Info on the iPhone with VoiceOver off (FR86):
/// the summary is spoken with the app's own voice, as the Mac's Library
/// speaks it, once, and never announced; a second press stops it, and a press
/// about something else speaks that in its place (`SummaryPress`); and
/// nothing is spoken when the audio session refuses.
///
/// The Mac's test host alone runs these: they name the speech synthesizer,
/// which the iPhone's unit bundle takes no file for. Every summary goes to a
/// recorder (`InfoSynthesizerRecorder`), so nothing is heard.
@MainActor
final class PhoneSpeakInfoVoiceTests: XCTestCase {
    /// The moment every summary is worded as of.
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// The facts of a folder, which word the same at any moment.
    private let classics = LibraryInfoSubject.folder(
        FolderInfoFacts(name: "Classics", bookCount: 2, unopenedCount: 1, feedCount: 0, subfolderCount: 0, timeRemaining: nil)
    )
    /// The identity the folder's summary is tied to.
    private let classicsID = UUID()

    /// With VoiceOver off, a summary is one utterance of the app's voice, at
    /// the app's speed, and nothing is announced.
    func testWithVoiceOverOffASummaryIsSpokenOnceInTheAppsVoice() {
        let (speaker, recorder, said) = makeSpeaker(voiceOverRuns: false)

        let words = speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 240, now: Self.now)

        XCTAssertEqual(words, "Classics. Folder. 2 books, 1 unopened.")
        XCTAssertEqual(recorder.spoken, ["Classics. Folder. 2 books, 1 unopened."])
        XCTAssertEqual(recorder.utterances.first?.rate, SpeechService.rateForWPM(240))
        XCTAssertEqual(said.words, [], "the app's voice speaks it; nothing is announced too")
    }

    /// With VoiceOver off, a press follows the Mac's rule: a second brief
    /// press stops the summary, a full press takes over from the brief one,
    /// and a press about something else speaks that in its place.
    func testWithVoiceOverOffAPressFollowsTheMacsRule() {
        let (speaker, recorder, _) = makeSpeaker(voiceOverRuns: false)
        /// Presses for `detail` about the folder under the identity `id`.
        func press(_ detail: SummaryDetail, _ id: UUID) -> String? {
            speaker.press(detail, about: id, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        }

        XCTAssertNotNil(press(.brief, classicsID))
        XCTAssertNil(press(.brief, classicsID), "a second press stops the summary speaking")
        XCTAssertEqual(recorder.utterances.count, 1)

        XCTAssertNotNil(press(.brief, classicsID))
        XCTAssertNotNil(press(.full, classicsID), "the full summary takes over from the brief one")
        XCTAssertNotNil(press(.full, UUID()), "a press about another row speaks that row's summary")
        XCTAssertEqual(recorder.utterances.count, 4)
    }

    /// With VoiceOver off, a summary that would speak asks for the audio
    /// session first, and says nothing when it is refused, as during a call;
    /// a press that only stops a summary asks nothing.
    func testWithVoiceOverOffARefusedAudioSessionSpeaksNothing() {
        let (speaker, recorder, said) = makeSpeaker(voiceOverRuns: false)
        let session = AudioSessionStandIn()
        speaker.audioMayStart = { session.answer() }

        XCTAssertNil(speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now))
        XCTAssertEqual(recorder.utterances.count, 0)
        XCTAssertEqual(said.words, [])
        XCTAssertEqual(session.asked, 1)

        session.mayStart = true
        XCTAssertNotNil(speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now))
        session.mayStart = false
        XCTAssertNil(speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now))
        XCTAssertEqual(session.asked, 2, "the press that stopped the summary asked nothing")
        XCTAssertEqual(recorder.utterances.count, 1)
    }

    /// With VoiceOver on, the app's voice is never reached: the summary is
    /// said through the announcement alone, and a summary the app's voice
    /// began before VoiceOver was turned on is stopped, not talked over.
    func testWithVoiceOverOnTheAppsVoiceIsNeverReached() {
        let (speaker, recorder, said) = makeSpeaker(voiceOverRuns: false)
        speaker.press(.full, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        let stopsBefore = recorder.stops

        speaker.voiceOverRuns = { true }
        let words = speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)

        XCTAssertEqual(said.words, ["Classics. Folder. 2 books, 1 unopened."])
        XCTAssertEqual(words, said.words.first)
        XCTAssertEqual(recorder.utterances.count, 1, "only the summary from before VoiceOver was on")
        XCTAssertGreaterThan(recorder.stops, stopsBefore, "the app's voice was not silenced for the announcement")
    }

    /// A press on a Library row gathers the row's facts from the library at
    /// the settings' speeds and says them: the Mac's words for the book.
    func testAPressOnARowSaysTheRowsFactsAtTheSettingsSpeeds() throws {
        let book = PhoneLibraryFixture.book("Emma", by: "Jane Austen")
        let model = PhoneLibraryFixture.model(books: [book])
        let settings = SettingsViewModel(initializeServices: false)
        let row = try XCTUnwrap(PhoneLibraryFixture.rows(of: model).sections.flatMap(\.rows).first { $0.id == .book(book.id) })
        let (speaker, recorder, said) = makeSpeaker(voiceOverRuns: true)

        let words = speaker.press(.brief, onRow: row, in: model, settings: settings, now: Self.now)

        let mac = LibraryInfoSubject(
            .book(book), library: model, feedFolders: .following(model.feeds), wordsPerMinute: settings.wordsPerMinute,
            defaultAudioSpeed: settings.defaultAudioSpeed, cloudStates: .shared, keptBooks: .shared, measuresFileSize: false, now: Self.now
        )
        XCTAssertEqual(words, LibraryInfoWording.brief(mac))
        XCTAssertEqual(said.words, [LibraryInfoWording.brief(mac)])
        XCTAssertEqual(recorder.utterances.count, 0)

        let gone = PhoneRowValue(id: .book(UUID()), label: "Gone", title: "Gone", detail: nil, commands: [])
        XCTAssertEqual(speaker.press(.brief, onRow: gone, in: model, settings: settings, now: Self.now), "Gone.", "a row whose book has gone says its own words")
        XCTAssertEqual(said.words, [LibraryInfoWording.brief(mac), "Gone."])
    }

    /// With VoiceOver off, a playing book is paused before the app's voice
    /// speaks, once for a run of summaries, and plays on once the last one
    /// ends, as Where Am I? and Preview Voice do: the two voices are never
    /// heard together. A press that only stops the summary resumes it too.
    func testWithVoiceOverOffAPlayingBookIsPausedAndResumedOnce() throws {
        let recorder = InfoSynthesizerRecorder()
        let infoSpeaker = LibraryInfoSpeaker(synthesizer: recorder)
        let speaker = PhoneSpeakInfo(say: { _ in }, speaker: infoSpeaker)
        speaker.voiceOverRuns = { false }
        var events: [String] = []
        speaker.pauseBook = {
            events.append("pause")
            return { events.append("resume") }
        }

        speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        XCTAssertEqual(events, ["pause"], "the book is paused as the summary begins")
        speaker.press(.full, about: UUID(), subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        XCTAssertEqual(events, ["pause"], "a summary in place of one speaking pauses nothing more, and resumes nothing")

        let last = try XCTUnwrap(recorder.utterances.last)
        infoSpeaker.synthesizerFinished(ReportedUtterance(utterance: last))
        XCTAssertEqual(events, ["pause", "resume"], "the book plays on as the last summary ends")

        // A second run, ended by a press that stops it.
        speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        XCTAssertEqual(events, ["pause", "resume", "pause", "resume"])
    }

    /// With VoiceOver off, the audio session is let go once the summary ends,
    /// by itself or by a press that stops it, after the book it paused has
    /// resumed, so another app's music goes on; it is let go once, and never
    /// while a summary is still speaking or has only been replaced.
    func testWithVoiceOverOffTheAudioSessionIsLetGoWhenTheSummaryEnds() throws {
        let recorder = InfoSynthesizerRecorder()
        let infoSpeaker = LibraryInfoSpeaker(synthesizer: recorder)
        let speaker = PhoneSpeakInfo(say: { _ in }, speaker: infoSpeaker)
        speaker.voiceOverRuns = { false }
        var events: [String] = []
        speaker.pauseBook = { { events.append("resume") } }
        speaker.audioEnded = { events.append("released") }

        speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        speaker.press(.full, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        XCTAssertEqual(events, [], "a summary speaking, or taking the place of one, keeps the session")

        infoSpeaker.synthesizerFinished(ReportedUtterance(utterance: try XCTUnwrap(recorder.utterances.last)))
        XCTAssertEqual(events, ["resume", "released"], "the book resumes, then the session goes")

        events = []
        speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)
        speaker.stopSpeaking()
        XCTAssertEqual(events, ["resume", "released"], "going to the background stops the summary and lets go the same way")
        speaker.stopSpeaking()
        XCTAssertEqual(events, ["resume", "released"], "nothing speaking ends nothing")
    }

    /// With VoiceOver on, no book is paused: the announcement waits behind
    /// VoiceOver's speech and the book plays on.
    func testWithVoiceOverOnTheBookIsNotPaused() {
        let (speaker, _, _) = makeSpeaker(voiceOverRuns: true)
        var pauses = 0
        speaker.pauseBook = {
            pauses += 1
            return nil
        }

        speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)

        XCTAssertEqual(pauses, 0)
    }

    /// A refused audio session pauses no book: nothing is spoken.
    func testARefusedAudioSessionPausesNoBook() {
        let (speaker, _, _) = makeSpeaker(voiceOverRuns: false)
        var pauses = 0
        speaker.pauseBook = {
            pauses += 1
            return nil
        }
        speaker.audioMayStart = { false }

        speaker.press(.brief, about: classicsID, subject: classics, voice: nil, wordsPerMinute: 200, now: Self.now)

        XCTAssertEqual(pauses, 0)
    }

    /// A subscribed feed's row, its folder's row, and the row of one of its
    /// items not downloaded say the Mac's words for the same: the feed's
    /// facts with its address (the folder's row speaks as its feed), and the
    /// item's row with its feed, each tied to the identity the Mac selects.
    func testAFeedsRowItsFolderAndItsItemSayTheMacsWords() async throws {
        let world = try FeedTestWorld(self, label: "PhoneSpeakInfoFeed")
        let item = FeedXML.Item(guid: "ep-1", title: "A map you can touch", enclosure: "https://atlas.example/audio/ep-1.mp3")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [item])))
        await world.start()
        let outcome = try await world.center.subscribe(
            to: world.server.url("/atlas.xml").absoluteString, into: .newFolder(inParentPath: world.bookFolder.fullPath)
        )
        guard case .subscribed(let feed) = outcome else { return XCTFail("\(outcome)") }
        let now = Date()
        let atlas = try XCTUnwrap(FeedInfoFacts.of(feedID: feed.id, center: world.center, now: now))
        let (speaker, _, said) = makeSpeaker(voiceOverRuns: true)
        let settings = SettingsViewModel(initializeServices: false)
        /// What a press of `detail` on `row` says.
        func press(_ detail: SummaryDetail, _ row: PhoneRowValue) -> String? {
            speaker.press(detail, onRow: row, in: world.library, settings: settings, now: now)
        }

        // The Feeds section's row.
        let feedRow = try XCTUnwrap(
            LibraryFeedsSectionRows.rows(at: LibraryLocation(category: .folders, folderPath: ""), center: world.center, now: now).first
        )
        XCTAssertEqual(press(.brief, PhoneFeedRows.feedRow(feedRow)), LibraryInfoWording.brief(.feed(atlas)))
        XCTAssertEqual(press(.full, PhoneFeedRows.feedRow(feedRow)), LibraryInfoWording.full(.feed(atlas), now: now))
        XCTAssertTrue(LibraryInfoWording.full(.feed(atlas), now: now).contains("Address \(world.server.url("/atlas.xml").absoluteString)"))

        // The feed's folder, which speaks as its feed.
        let folderRow = PhoneRowValue(id: .folder(feed.folderID), label: "Feed folder", title: "Feed folder", detail: nil, commands: [])
        XCTAssertEqual(press(.brief, folderRow), LibraryInfoWording.brief(.feed(atlas)))

        // An item not downloaded: its row's words, then its feed, tied to the Mac's selection tag.
        let record = try XCTUnwrap(world.center.store.record(of: feed.id))
        let entry = try XCTUnwrap(record.item("guid:ep-1"))
        let content = FeedItemRowContent(entry, of: record.feed, in: world.center, wordsPerMinute: 200, defaultAudioSpeed: AudioSpeed.normal)
        let itemRow = PhoneFeedRows.itemRow(content)
        let macItem = LibraryInfoSubject(
            .feedItem(content), library: world.library, feedFolders: .following(world.center), wordsPerMinute: settings.wordsPerMinute,
            defaultAudioSpeed: settings.defaultAudioSpeed, cloudStates: .shared, keptBooks: .shared, measuresFileSize: false, now: now
        )
        XCTAssertEqual(press(.full, itemRow), LibraryInfoWording.full(macItem, now: now))
        let found = try XCTUnwrap(PhoneSpeakInfo.subject(
            of: itemRow, detail: .full, in: world.library, wordsPerMinute: settings.wordsPerMinute,
            defaultAudioSpeed: settings.defaultAudioSpeed, now: now
        ))
        XCTAssertEqual(found.id, content.selectionID)
        XCTAssertEqual(said.words.count, 4)

        // The feed's record gone since the row was drawn: its own words, not silence.
        world.center.store.remove(feed.id)
        XCTAssertEqual(press(.brief, PhoneFeedRows.feedRow(feedRow)), LibraryInfoWording.brief(.feedItem(
            FeedItemInfoFacts(rowLabel: feedRow.label, opening: "", feedTitle: nil)
        )))
    }

    // MARK: - Helpers

    /// What a speaker under test said through its announcement.
    @MainActor
    private final class Said {
        /// The words, oldest first.
        var words: [String] = []
    }

    /// Stands in for the audio session's answer to "may audio start?".
    @MainActor
    private final class AudioSessionStandIn {
        /// What it answers.
        var mayStart = false
        /// How many times it was asked.
        private(set) var asked = 0

        /// Answers, counting the question.
        func answer() -> Bool {
            asked += 1
            return mayStart
        }
    }

    /// A speaker whose voice is a recorder, which plays nothing, and whose
    /// announcements are kept, with VoiceOver on or off as `voiceOverRuns`
    /// says.
    private func makeSpeaker(voiceOverRuns: Bool) -> (PhoneSpeakInfo, InfoSynthesizerRecorder, Said) {
        let recorder = InfoSynthesizerRecorder()
        let said = Said()
        let speaker = PhoneSpeakInfo(
            say: { said.words.append($0) },
            speaker: LibraryInfoSpeaker(synthesizer: recorder)
        )
        speaker.voiceOverRuns = { voiceOverRuns }
        return (speaker, recorder, said)
    }
}
