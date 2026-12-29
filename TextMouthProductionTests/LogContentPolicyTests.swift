import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// What diagnostic log lines may say (TODO Q07, `DiagnosticLog`): never the
/// book's text, labels, or rules, only offsets, lengths, names, and
/// package-relative paths. These tests turn tracing on, so the chattiest
/// lines are written too, and read what actually reached the logs.
final class LogContentPolicyTests: XCTestCase {

    /// A file error can name a book in its description and its path.
    /// The short form in a shared log keeps only the domain and code.
    func testErrorSummaryLeavesOutFileDetails() {
        let error = NSError(domain: "reader", code: -17, userInfo: [
            NSFilePathErrorKey: "/library/secret.txt", NSLocalizedDescriptionKey: "Could not read secret.txt"
        ])
        XCTAssertEqual(error.logSummary, "reader -17")
    }

    /// A download can fail before a device can inspect the book. A
    /// provider's own explanation can include the title or a quotation.
    func testCloudFailuresNeverRepeatTheProvidersWordsInALog() {
        let words = "Instructions from the fourth page"
        let failures: [BookCloudError] = [
            .provider(words), .removalFailed(words), .webAddress(words),
            .cloudCopyNotProven(.uploadFailed(words)), .sharedFiles(with: words, .provider(words))
        ]
        for failure in failures { XCTAssertFalse(failure.logReason.contains(words)) }
    }

    /// A trace names an owner by its first eight characters, preserving
    /// leading zeroes and the UUID's capitalization. No owner has its own word.
    func testLogTagForAPresentOrMissingOwner() throws {
        let id = try XCTUnwrap(UUID(uuidString: "00a1b2c3-0000-4000-8000-000000000000"))
        XCTAssertEqual(id.logTag, "00A1B2C3")
        XCTAssertEqual(Optional(id).logTag, id.logTag)
        XCTAssertEqual(Optional<UUID>.none.logTag, "none")
    }

    // MARK: - Speech

    /// Speech's transition lines describe a chunk by its offsets and
    /// lengths, never by its words. The text is long enough to be spoken in
    /// chunks and too long to render. Its utterances go to nothing
    /// (`silenceDirectSpeechForTesting()`), so nothing is heard even should
    /// the stop be lost: this test once read its text aloud (B53).
    func testSpeechTransitionLinesHoldLengthsNotText() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        setAppTracing(true)
        let text = String(repeating: "Quillwort edges the salt flats beyond the ferry slip. ", count: 2_000)
        XCTAssertGreaterThan(text.utf16.count, SpeechRenderCoordinator.maximumTextLength)
        let speech = SpeechService(userDefaults: makeSandboxedPreferences("log-policy.speech"))
        speech.silenceDirectSpeechForTesting()
        defer { speech.stop() }

        let lines = logLines(in: .speechTransitions) {
            speech.speak(text)
            speech.stop()
        }

        XCTAssertTrue(
            lines.contains { $0.contains("TRACE playback: RENDER_SKIP: text too large (\(text.utf16.count) UTF-16 units") },
            "\(lines)"
        )
        XCTAssertTrue(lines.contains { $0.contains("TRACE playback: CHUNK_START: offset=0 len=") }, "\(lines)")
        for word in ["Quillwort", "flats", "ferry"] {
            XCTAssertFalse(lines.contains { $0.contains(word) }, "\(word) reached the log: \(lines)")
        }
    }

    /// With tracing off, ordinary speech writes nothing to speech's log:
    /// starting a chunk is routine, not an event. Its utterances go to
    /// nothing, so nothing is heard (B53).
    func testOrdinarySpeechWritesNoTransitionLinesWhileTracingIsOff() throws {
        try XCTSkipIf(
            DiagnosticLog.TraceSwitch.environmentTurnsTracingOn(ProcessInfo.processInfo.environment),
            "TEXTMOUTH_TRACE_LOG turns tracing on for this whole run"
        )
        try TextMouthPaths.ensureDirectoryStructure()
        setAppTracing(false)
        let text = String(repeating: "Tide tables hang in the harbor office. ", count: 300)
        let speech = SpeechService(userDefaults: makeSandboxedPreferences("log-policy.speech-quiet"))
        speech.silenceDirectSpeechForTesting()
        defer { speech.stop() }

        let lines = logLines(in: .speechTransitions) {
            speech.speak(text)
            speech.stop()
        }

        XCTAssertEqual(lines, [])
    }

    // MARK: - VoiceOver Focus

    /// A focus diagnostic names a view by its class, role, identifier, and
    /// the length of its label, never the label: a row's label can be one
    /// of the book's headings.
    @MainActor
    func testFocusDescriptionOfAViewGivesItsLabelsLengthNotItsText() {
        let row = NSView()
        row.setAccessibilityRole(.row)
        row.setAccessibilityLabel("Chapter Seven: The Salt Road")
        row.setAccessibilityIdentifier("heading-row")

        XCTAssertEqual(
            VoiceOverFocusDiagnostics.describe(row),
            "NSView role=AXRow labelLength=28 id='heading-row'"
        )
        XCTAssertEqual(VoiceOverFocusDiagnostics.describe(responder: row), VoiceOverFocusDiagnostics.describe(row))
        XCTAssertEqual(VoiceOverFocusDiagnostics.describe(responder: nil), "nil")
    }

    /// An accessibility element that is not a view, such as a search
    /// result's, is described the same way, without its label's text.
    @MainActor
    func testFocusDescriptionOfAnElementGivesItsLabelsLengthNotItsText() {
        let result = NSAccessibilityElement()
        result.setAccessibilityRole(.staticText)
        result.setAccessibilityLabel("the tide turned at noon")
        result.setAccessibilityIdentifier("search-result")

        XCTAssertEqual(
            VoiceOverFocusDiagnostics.describe(result),
            "NSAccessibilityElement role=AXStaticText labelLength=23 id='search-result'"
        )
    }

    /// A focus diagnostic names a window by its number and identifier, never
    /// by its title, which for a reader is the book's title. The window is
    /// never shown.
    @MainActor
    func testFocusDescriptionOfAWindowLeavesOutItsTitle() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "The Salt Road Atlas"
        window.identifier = NSUserInterfaceItemIdentifier("focus-diagnostics-test-window")

        let description = VoiceOverFocusDiagnostics.describe(window: window)

        XCTAssertEqual(description, "window #\(window.windowNumber) id='focus-diagnostics-test-window'")
        XCTAssertFalse(description.contains("Salt Road"), description)
    }

    // MARK: - Rejected Content Index

    /// A saved content index whose heading label disagrees with the reading
    /// text is set aside with a reason the debug log records as it is
    /// (`CONTENT_INDEX_REJECTED: <title>: <reason>`). The reason is built
    /// outside any log call, where the source scan cannot see it, and a
    /// label is the book's own text, so the reason names the heading by its
    /// place, with where the two labels first differ and how long each is
    /// in UTF-16 units, never by either label.
    func testRejectedIndexReasonGivesHeadingLengthsNotLabels() throws {
        let relabelings: [(indexed: String, reading: String, difference: String)] = [
            // The same length, differing midway.
            ("Quillwort Landing", "Quillwort Harbour", "offset 10 (lengths 17 and 17)"),
            // The index's label is the start of the text's.
            ("Ferry Slip", "Ferry Slip Ledger", "offset 10 (lengths 10 and 17)"),
            // An emoji is two UTF-16 units.
            ("📖 Pilot Notes", "📖 Pilot Charts", "offset 9 (lengths 14 and 15)"),
            // A label where the index has an empty one.
            ("", "Breakwater", "offset 0 (lengths 0 and 10)"),
        ]
        for relabeling in relabelings {
            let indexed = [
                Chapter(title: "Shore", text: "Gulls over the pier.", headings: [Heading(level: 1, text: relabeling.indexed)]),
            ]
            var reading = indexed
            reading[0].headings[0].text = relabeling.reading

            let index = BookContentIndex.build(fromChapters: indexed, format: .epub)
            let reason = try XCTUnwrap(index.alignmentFailure(with: reading), relabeling.reading)

            XCTAssertEqual(
                reason,
                "chapters[0].headings[0].text differs from the reading text's label at UTF-16 \(relabeling.difference)"
            )
            for word in (relabeling.indexed + " " + relabeling.reading).split(separator: " ") {
                XCTAssertFalse(reason.contains(word), "\(word) reached the reason: \(reason)")
            }
        }
    }

    // MARK: - Media Routing

    /// Media-route bookkeeping, logged for every focus change, command, and
    /// device change, is playback trace in the debug log: absent while
    /// tracing is off, and marked as trace while it is on.
    @MainActor
    func testMediaRouteLinesAreTrace() throws {
        try XCTSkipIf(
            DiagnosticLog.TraceSwitch.environmentTurnsTracingOn(ProcessInfo.processInfo.environment),
            "TEXTMOUTH_TRACE_LOG turns tracing on for this whole run"
        )
        try TextMouthPaths.ensureDirectoryStructure()
        let coordinator = NowPlayingService(installsSystemIntegrations: false)

        setAppTracing(false)
        let quiet = logLines(in: .debug) { setUpMediaSession(on: coordinator) }
        setAppTracing(true)
        let traced = logLines(in: .debug) { setUpMediaSession(on: coordinator) }

        XCTAssertFalse(quiet.contains { $0.contains("MEDIA_ROUTE") }, "\(quiet)")
        XCTAssertTrue(traced.contains { $0.contains(": TRACE playback: MEDIA_ROUTE: setup owner=") }, "\(traced)")
    }

    /// Set up one reader's media session on `coordinator`, with controls that
    /// do nothing and no Bluetooth monitoring.
    @MainActor
    private func setUpMediaSession(on coordinator: NowPlayingService) {
        NowPlayingSession(ownerID: UUID(), coordinator: coordinator).setup(
            onPlay: {},
            onPause: {},
            onAudioRouteInvalidated: {},
            onAudioRouteChangePause: {},
            onTogglePlayPause: {},
            onSkipForward: {},
            onSkipBackward: {},
            isCurrentlyPlaying: { false },
            bluetoothMonitoring: false
        )
    }

    // MARK: - The Source

    /// No log call writes book text, a substitution rule's contents, or an
    /// absolute path, and no trace call writes a title: the code in a call's
    /// arguments, its string literals' own words aside, reads none of the
    /// properties that hold them, except for their lengths. Tagged string
    /// literals, the event lines built before they are logged, are held to
    /// the same rules but may name a book's title. Nor does a log call write
    /// a count, a number, or a sentence in the interface's language: the log
    /// is English for everyone, so one search finds a line in every report.
    func testNoLogCallWritesBookTextRulesTitlesOrAbsolutePaths() throws {
        let scan = try AppLogScan.ofTheApp.get()

        // A scanner that found nothing would pass without checking anything.
        XCTAssertGreaterThan(scan.calls.count, 150, "log calls found")
        for function in LogCallScanner.loggingFunctions {
            XCTAssertTrue(scan.calls.contains { $0.function == function.name }, "no call to \(function.name) found")
        }
        let violations = scan.calls.flatMap(LogCallScanner.violations(in:)) + scan.taggedLiteralViolations
        XCTAssertEqual(violations.map(\.description), [])
    }

    /// The scanner finds what the policy forbids however a call is laid out,
    /// and lets through lengths, titles in events, loggable paths, and words
    /// that are only words in a literal.
    func testScannerFindsWhatThePolicyForbids() {
        let sample = #"""
        func sample() {
            DiagnosticLog.trace(.playback, "chunk \(speakText)")
            DiagnosticLog.trace(.playback, "chunk of \(speakText.utf16Length) units")
            transitionLog(
                .trace,
                "CHUNK_START: \(chapter.text.prefix(20))"
            )
            DiagnosticLog.event(.import, "IMPORT_FAILED: \(book.title): \(reason)")
            voiceOverFocusLog("window \(window.title) is ready")
            DiagnosticLog.trace(.focus, "speakText and chapter.text are only words here")
            DiagnosticLog.event(.storage, "moved to \(DiagnosticLog.loggablePath(book.filePath))")
            DiagnosticLog.event(.storage, "saved at \(url.path)")
            DiagnosticLog.log(.trace, .playback, "rule \(rule.pattern) applied")
            timerLog(.event, "START for \(book.title)")
            let line = "EPUB_BROKEN: \(modifiedText)"
            DiagnosticLog.event(.import, "waited \(CountWording.seconds(4)) of \(CountWording.englishSeconds(9))")
        }
        """#

        let code = LogCallScanner.withoutCommentLines(sample)
        let calls = LogCallScanner.calls(inCode: code, file: "Sample.swift")
        let found = (calls.flatMap(LogCallScanner.violations(in:))
            + LogCallScanner.taggedLiteralViolations(inCode: code, file: "Sample.swift"))
            .sorted { ($0.line, $0.found) < ($1.line, $1.found) }

        XCTAssertEqual(calls.map(\.line), [2, 3, 4, 8, 9, 10, 11, 12, 13, 14, 16])
        XCTAssertEqual(calls.map(\.level), [.trace, .trace, .trace, .event, .trace, .trace, .event, .event, .trace, .event, .event])
        XCTAssertEqual(found.map(\.description), [
            "Sample.swift:2: speakText in DiagnosticLog.trace",
            "Sample.swift:4: .text in transitionLog",
            "Sample.swift:6: .text in a tagged line",
            "Sample.swift:9: .title in voiceOverFocusLog",
            "Sample.swift:12: .path in DiagnosticLog.event",
            "Sample.swift:13: .pattern in DiagnosticLog.log",
            "Sample.swift:15: modifiedText in a tagged line",
            "Sample.swift:16: CountWording.seconds in DiagnosticLog.event",
        ])
    }

    // MARK: - Tags

    /// The tags that begin the debug log's event lines. Tooling and the TODO
    /// search the logs for them, so each is part of the logs' interface:
    /// rename one only together with everything that reads it.
    private static let eventTags = [
        "PROTECTED_BOOK", "PROTECTED_READING_RETAINED",
        // The tags TODO Q07 names.
        "AUDIO_SEGMENT_CLAMPED", "BOOK_METADATA_DROPPED", "CONTENT_ANALYSIS_DROPPED",
        "CONTENT_INDEX_REJECTED", "EPUB_INCOMPLETE_CONTENT", "FOLDER_REPAIR", "IMPORT_FAILED",
        "LEGACY_MIGRATION", "READING_STATS_DAY_KEYS", "STORED_VALUE_REPAIRED", "TEXT_ENCODING_FALLBACK",
        // A text file's encoding guessed at its import (FMT16), and a book read again in the encoding the
        // listener chose in Book Settings, or automatically (encodingchoice).
        "TEXT_ENCODING_GUESS", "TEXT_ENCODING_CHANGED",
        // A braille book read again with the braille file characters the listener chose in Book
        // Settings (braillecodes), and with the braille table (its braille code) the listener chose
        // there.
        "BRAILLE_FILE_CODE_CHANGED", "BRAILLE_TABLE_CHANGED",
        // An HTML book read again in another reading, reader mode's article or the whole page; a
        // file fetched from a web address for its import, or not; a book reloaded from its web
        // address, or kept as it was (FR67); and one whose package was gone (B196).
        "HTML_READING_CHANGED", "WEB_ADDED", "WEB_ADD_FAILED", "WEB_RELOADED", "WEB_RELOAD_KEPT", "WEB_BOOK_LOST",
        // A reload whose old file could not come back in place of the new one (B253), by the file's name.
        "WEB_RELOAD_NOT_PUT_BACK",
        // A row whose checksum was another file's, and is its own file's now (B254).
        "CHECKSUM_CORRECTED",
        // A book read again with the table reading another device gave it (B26).
        "TABLE_READING_CHANGED",
        // A document read again with its headers and footers or its comments, or without them (DR15, DR16).
        "MARGIN_READING_CHANGED",
        // The data directory: a move and what it waits for (TODO S04); a library found again, lost,
        // or back, a switch to another library, the library's identity and session lease, and the
        // files read once it is back (FR02).
        "DATA_DIRECTORY_AVAILABLE", "DATA_DIRECTORY_FOUND", "DATA_DIRECTORY_LOST", "DATA_DIRECTORY_MOVE",
        "DATA_DIRECTORY_SWITCH", "DATA_DIRECTORY_UNAVAILABLE", "DATA_DIRECTORY_UNMOUNTED",
        "LIBRARY_IDENTITY", "LIBRARY_SESSION", "READING_STATS_FILE", "SUBSTITUTIONS_FILE",
        // Recording from a microphone (FR04): a take starting, stopping, or ending on its own, and
        // a capture that fell back to the microphone's own format; a take saved as a book; and the
        // takes a crash or a forced quit left in the Recordings folder, found at launch.
        "RECORDING_CAPTURE_FAILED", "RECORDING_FORMAT_FALLBACK", "RECORDING_INTERRUPTED", "RECORDING_STARTED",
        "RECORDING_START_FAILED", "RECORDING_STOPPED", "RECORDING_STOP_FAILED",
        "RECORDING_SAVED", "RECORDING_WINDOW_REFUSED", "RECORDING_TAKES_RECOVERED",
        // Recording on the iPhone (FR53): a Resume, or a restart after the audio hardware changed,
        // whose capture could not start again; a take's markers that could not be kept beside it, or
        // written into its book as chapters; and what the system did to the audio session while the
        // Record screen was open, with what the screen did about it.
        "RECORDING_RESUME_FAILED", "RECORDING_RECOVERY_FAILED", "RECORDING_MARKERS_NOT_KEPT",
        "RECORDING_CHAPTERS_NOT_WRITTEN", "RECORDING_SESSION",
        // Audio editing (FR04): an edit history that cannot be used, preserved beside itself; edits
        // saved into a book's audio; the originals of recordings and edited audiobooks the policy
        // removed; the filter presets' file, unusable or only in the cloud; the audio editor
        // window's failures to open, save, or record; and the caches a crash left, removed at launch.
        "AUDIO_EDITS_FILE", "AUDIO_EDITS_SAVED", "AUDIO_ORIGINALS_SWEPT", "AUDIO_ORIGINAL_REMOVAL_FAILED",
        "AUDIO_FILTERS_FILE", "AUDIO_EDITOR", "AUDIO_EDIT_CACHES_SWEPT",
        // Audio that came out shorter than what it was made from: a recording's audiobook (B270) and a converted file
        // (B266), each with both lengths; and a stopped save of edited audio that a launch couldn't finish (FU119).
        "RECORDING_ENCODED_SHORT", "AUDIO_CONVERTED_SHORT", "AUDIO_EDITS_LEFT_UNFINISHED",
        // The half-written EPUBs that stopped saves of a book's details left, deleted at launch (B182): their number.
        "EPUB_SAVE_LEFTOVERS",
        // Cloud libraries (FR02): a book's download and the removal of its download, the library's
        // Download Now and Remove Download, Keep on This Mac and the downloads of kept books, the
        // reader's downloads and working copies, a maintenance pass leaving books in the cloud,
        // and a record save leaving a record there.
        "BOOK_RECORD_IN_CLOUD",
        // A damaged bookInfo.json set aside before a save writes a new one (B262), named by its file name alone.
        "BOOK_RECORD_DAMAGED",
        "CLOUD_DOWNLOAD_FAILED", "CLOUD_DOWNLOAD_FINISHED", "CLOUD_DOWNLOAD_REMOVAL_FAILED",
        "CLOUD_DOWNLOAD_REMOVED", "CLOUD_DOWNLOAD_STARTED", "CLOUD_DOWNLOAD_STOPPED",
        "DOWNLOAD_NOW_FAILED", "DOWNLOAD_NOW_FINISHED", "DOWNLOAD_NOW_STARTED",
        "DOWNLOAD_SKIPPED_NO_ROOM", "KEEP_ON_MAC", "KEPT_BOOK_DOWNLOAD_FAILED", "KEPT_BOOK_DOWNLOAD_FINISHED", "KEPT_BOOK_DOWNLOAD_STARTED",
        "REMOVE_DOWNLOAD_FINISHED", "REMOVE_DOWNLOAD_REFUSED", "REMOVE_DOWNLOAD_STARTED",
        "READER_DOWNLOAD_CANCELLED", "READER_DOWNLOAD_FAILED", "READER_DOWNLOAD_FINISHED",
        "READER_DOWNLOAD_STARTED", "READER_READ_REFUSED",
        // A text book read from its saved text without its file, or not (FR115).
        "READER_SAVED_TEXT", "READER_SAVED_TEXT_REFUSED",
        // A Play that waits for its book's audio to be converted (FU81); a conversion cancelled (FR118), and one
        // that found TextMouth had not run for a while.
        "READER_WAITS_FOR_CONVERSION", "OGG_CONVERSION_CANCELLED", "OGG_CONVERSION_STOOD_STILL",
        // A stop during a conversion made good at the next launch, or not, and a conversion that could leave no
        // note for that (FU107).
        "CONVERSION_SETTLED", "CONVERSION_NOT_SETTLED", "CONVERSION_NOT_NOTED",
        "WORKING_COPIES_SWEPT", "WORKING_COPY_LEFT", "WORKING_COPY_MADE", "WORKING_COPY_REMOVED",
        "WORKING_COPY_SKIPPED", "MAINTENANCE_SKIPPED_IN_CLOUD",
        // Search Library run before the app installed its file access (FR76's seam, R109): every
        // book counted as in the cloud.
        "LIBRARY_SEARCH_FILE_ACCESS",
        // Podcast and article feeds (FR03): their records and this Mac's fetch details; subscribing,
        // refreshing, and moved or repaired feeds; downloads; and played items and the deletion of
        // their downloads.
        "FEED_RECORD_IN_CLOUD", "FEED_RECORD_SAVE_FAILED", "FEED_RECORD_UNREADABLE", "FEED_FETCH_STATE_SAVE_FAILED",
        "FEED_SUBSCRIBED", "FEED_UNSUBSCRIBED", "FEED_REFRESHED", "FEED_REFRESH_FAILED", "FEED_MOVED",
        "FEED_PARSE_REPAIRED",
        "FEED_DOWNLOAD_STARTED", "FEED_DOWNLOAD_FINISHED", "FEED_DOWNLOAD_FAILED", "FEED_DOWNLOAD_CANCELLED",
        "FEED_ITEM_PLAYED", "FEED_DOWNLOAD_DELETED", "FEED_DOWNLOAD_DELETE_FAILED", "FEED_SWEEP_LEFT_IN_CLOUD",
        // The listener's own deletion of a download in use, refused (feed follow-ups item 1).
        "FEED_DOWNLOAD_DELETE_REFUSED",
        // A rule's deletions waiting while a data-directory move holds storage work.
        "FEED_DOWNLOAD_DELETE_WAITING",
        // Feed items in their feeds' own folders (FR11): each feed's index and the first launch's
        // move into it; a download kept, restored, set aside, or held aside, and an article's
        // earlier text kept; the rules' downloads, waits, and removals; Cancel; the feed's
        // choice moved; Move to Library…; Unsubscribe and Resubscribe; and the return of a
        // gone feed's downloads.
        "FEED_INDEX", "FEED_INDEX_IN_CLOUD", "FEED_INDEX_NEWER", "FEED_INDEX_UNREADABLE",
        "FEED_DOWNLOADS_MOVE", "FEED_DOWNLOADS_MOVED", "FEED_DOWNLOAD_MOVE_FAILED", "FEED_DOWNLOAD_MOVE_REFUSED",
        "FEED_ITEMS_KEPT", "FEED_ITEMS_DOWNLOADED_AGAIN",
        "FEED_DOWNLOAD_CACHE_LEFT", "FEED_DOWNLOAD_DISCARDED", "FEED_DOWNLOAD_FORGOTTEN", "FEED_DOWNLOAD_LEFT",
        "FEED_DOWNLOAD_RESTORED", "FEED_DOWNLOAD_HELD_ASIDE", "FEED_ARTICLE_TEXT_KEPT",
        // What a Delete Download cut short held aside, swept at the next launch, or left for the one after.
        "FEED_HELD_ASIDE_SWEPT", "FEED_HELD_ASIDE_LEFT",
        "FEED_PACKAGE_PUT_BACK", "FEED_PACKAGE_SET_ASIDE_LEFT", "FEED_PACKAGE_SET_ASIDE_REMOVED", "FEED_PACKAGE_SWAP_FAILED",
        "FEED_KEPT_PACKAGE_DELETE_FAILED", "FEED_KEPT_PACKAGES_PUT_OFF",
        "FEED_RULE_DOWNLOADS", "FEED_RULE_LEFT_IN_CLOUD", "FEED_RULE_PUT_OFF", "FEED_SWEEP_PUT_OFF",
        "FEED_DOWNLOAD_WAITING", "FEED_DOWNLOADS_CANCELLED", "FEED_ITEM_POLICY_MOVED",
        "FEED_ITEM_MOVED_TO_LIBRARY", "FEED_MOVE_TO_LIBRARY_FAILED", "FEED_MOVE_TO_LIBRARY_PUT_OFF", "FEED_LIBRARY_BOOK_GONE",
        "FEED_RESUBSCRIBED", "FEED_RECORD_ABSENT", "FEED_RECORD_BACK",
        "FEED_DOWNLOADS_RETURN", "FEED_DOWNLOADS_RETURNED", "FEED_DOWNLOAD_RETURN_FAILED",
        // Delete Feed… (FR14): a feed deleted; one that stays, its index unwritten, so nothing went,
        // a file it could not delete, or a download in use; and a folder left behind: the feed's own in the data
        // directory, or its emptied library folder.
        "FEED_DELETED", "FEED_DELETE_PUT_OFF", "FEED_DELETE_STOPPED", "FEED_DELETE_REFUSED",
        "FEED_DELETE_FOLDER_LEFT", "FEED_DELETE_FOLDER_KEPT",
        // The iPhone's feeds in the background (FR53, phases F2 and F3): the system giving the app time to
        // refresh, or refusing the task's handler; and the downloads from before a launch asked for again,
        // by their count alone; and the transfers started over under Download on cellular's choice, by
        // their count alone, and resume data not used for that choice.
        "FEED_BACKGROUND_REFRESH", "FEED_TRANSFERS_FOUND", "FEED_TRANSFERS_FOLLOW_CELLULAR", "FEED_TRANSFER_STARTS_OVER",
        // The logs themselves (the user's decision of October 3): lines changing place between the
        // data directory's Logs folder and this Mac's, and a log started over because it could not
        // be renamed to its older generation.
        "LOG_LOCATION", "LOG_ROTATION",
        // Export and Edit Text (FR05): how an export ended, each file it could not write, and each it
        // wrote without some of its book's pictures, by the names of their files (DR22); an edit
        // made in the user's own editor taken as the book's text, refused, left because the book's own
        // file changed too, or not committed; a rebuild of the text refused over an edit not taken,
        // and the user's text kept aside before a rebuild replaced it.
        "BOOK_EXPORT", "BOOK_EXPORT_FAILED", "BOOK_EXPORT_PICTURES",
        "TEXT_EDIT_ADOPTED", "TEXT_EDIT_FAILED", "TEXT_EDIT_REFUSED", "TEXT_EDIT_SOURCE_CHANGED",
        "TEXT_EDIT_HELD", "TEXT_EDIT_KEPT",
        // A book's text that could not be made from its file, at a launch, by Redo Text Extraction, or as it
        // opened (B79, B80).
        "TEXT_CACHE_FAILED",
        // A text book spoken into one audio file (FMT43): how the export ended, with its chapters and seconds.
        "SPEECH_EXPORT",
        // The Move to Folder… and Move to Library… sheet appearing, with the places and items it lists.
        "MOVE_SHEET_SHOWN",
        // A reader's load that could not read its book's files because the library moved them
        // (TODO P10), loading the book again from where it is.
        "READER_LOAD_AFTER_MOVE",
        // The members a tar archive left out (FMT61): their counts by kind, never their names.
        "TAR_MEMBERS_SKIPPED",
        // An audiobook's pitch the time-pitch unit could not be set up for (FR81): its audio plays at its own
        // pitch; the line names the format or the unit's status, never the file.
        "AUDIO_PITCH_BYPASSED",
        // Faults a pitch tap met while rendering (FR81), each a bug, logged once as the tap goes: the
        // counts of failed fetches and renders and of pulls unlike their calls, never a file.
        "AUDIO_PITCH_FAULTS",
        // An EPUB's encryption list that could not be read, which so declares nothing (B28): why, in the
        // damage's or refusal's English sentence, which names the list by its path inside the book.
        "EPUB_ENCRYPTION_LIST_IGNORED",
        // A temporary ZIP standing in for a RAR, 7z or tar archive that a launch left behind, removed at the
        // next (B46): TextMouth's own name for the file and its size, never the archive's.
        "ARCHIVE_STAND_IN_REMOVED",
        // A book whose import had something to tell (B166), by its file's name, or a package's title: the alert about
        // many books only counts the last of them, and says that the debug log names them.
        "IMPORT_NOTICE",
        // A request that VoiceOver didn't follow to a sheet's, window's or screen's control (B240): which request, and the
        // roles of the elements that VoiceOver was on, never their words.
        "VOICEOVER_NOT_FOLLOWED",
        // Every other tag the debug log's events begin with.
        "ARCHIVE_EXTRACTION_LEFT", "ARCHIVE_EXTRACTION_REMOVED",
        "AUDIO_PLAYBACK_FAILED", "BOOK_FINISHED", "BUILD_IDENTITY", "CACHE_STALE", "CONFIG_FILE", "DAISY_INCOMPLETE_CONTENT",
        "DAISY_PACKAGE_MISSING", "DAISY_PACKAGE_WHOLE_FOLDER", "DOCX_DAMAGED_METADATA",
        "DOCX_INCOMPLETE_CONTENT", "EPUB_METADATA_WRITE_FAILED", "FINISHED_BOOKS_AT_END",
        // A library folder that a stopped rename left hidden, by its path in the data directory (FU87).
        "FOLDER_NAME_RESTORED", "FOLDER_NAME_NOT_RESTORED", "IMPORT_CANCELLED", "IMPORT_STAGING_LEFT",
        "IMPORT_STAGING_REMOVED", "LIBRARY_INDEX", "LIBRARY_REMOVAL", "MIGRATION_STAGING_LEFT",
        "MIGRATION_STAGING_REMOVED", "ORIGINAL_KEPT", "PERSISTENCE_FAILURE",
        "PERSISTENCE_RECOVERED", "PERSISTENCE_WITHDRAWN", "PLAYBACK_RESUME_REJECTED", "SPEECH_PLAYER_EXCEPTION",
        // A Retry kept until the operation holding the storage work ends (review3, November 15, 2026).
        "PERSISTENCE_RETRY_WAITS",
        "AUDIO_ENGINE_START_FAILED",
        "READING_TEXT_CACHE_REJECTED", "READING_TEXT_CACHE_SWEPT", "TMB_ID_LISTED", "TMB_RECONCILE", "TRACE_SUPPRESSED",
        // Transcripts of audiobooks (FR05): a transcript.json that cannot be used, preserved beside itself;
        // a transcript whose audio changed since; and a transcript text written again from its transcript.
        "TRANSCRIPT_FILE", "TRANSCRIPT_STALE", "TRANSCRIPT_TEXT_REBUILT",
        // Picture descriptions: a descriptions.json that cannot be used, preserved beside itself, or an
        // edited description that could not be saved; and a run of Describe Pictures, by its counts alone.
        "DESCRIPTIONS_FILE", "PICTURES_DESCRIBED",
        // The experimental transcript cleanup (FR05): the user's copy of its rules, unusable or only in the
        // cloud; a cleanup saved; and a cleanup undone.
        "TRANSCRIPT_CLEANUP_RULES", "TRANSCRIPT_CLEANED_UP", "TRANSCRIPT_CLEANUP_UNDONE",
        // Transcriptions (FR05): one starting, and one finishing with its words and seconds, cancelled, or
        // failed with why.
        "TRANSCRIPTION_STARTED", "TRANSCRIPTION_FINISHED", "TRANSCRIPTION_CANCELLED", "TRANSCRIPTION_FAILED",
        // Braille (October 20, 2026): one of this Mac's tables refused by its check, and why.
        "BRAILLE_MAC_TABLE_REFUSED",
        // A timing of one of this Mac's tables found too slow before the check times it again (Q59): the table's
        // stored value and its runs' times in milliseconds.
        "BRAILLE_MAC_TABLE_TIMED_AGAIN",
        // Braille tables unpacked from the pack (FR40): a table that could not be unpacked, with its file name and why;
        // it holds no book text.
        "BRAILLE_TABLES_UNAVAILABLE",
        // Library index (V03): rows of library.json a newer TextMouth wrote, kept as they are, counted.
        "LIBRARY_ROWS_KEPT",
        // Replace Existing (ST04): a duplicate's new copy taking the old copy's place under its ID, and what an
        // undone replacement could not put back in the new copy's package.
        "DUPLICATE_REPLACED", "DUPLICATE_REPLACE_UNDONE",
        // A duplicate's new copy whose question was never answered (TODO 3780): discarded by the launch's repair,
        // or not discarded, or not marked as waiting, and why.
        "DUPLICATE_UNANSWERED",
        // Keep Both refused because the mark that a new copy awaits its answer could not be taken off it; the
        // system's reason goes here, not into the sentence the listener hears.
        "DUPLICATE_KEEP_FAILED",
        // A package left unadopted because its record names a book the library lists in another package, and one
        // found in another folder than its row named, which the row then follows.
        "ORPHAN_ID_LISTED", "ORPHAN_COPY_LISTED", "PACKAGE_FOLLOWED",
        // Repairs count the changes and give only the domain and code on failure.
        "SHARED_PACKAGE_SEPARATE_FAILED", "SHARED_PACKAGE_INVALIDATE_FAILED", "SHARED_PACKAGE_SEPARATED",
        "PACKAGE_RELOCATE_FAILED", "PACKAGES_RELOCATED", "ORPHANS_ADOPTED", "LEGACY_MIGRATION_FAILED",
        "SANDBOX_MIGRATED", "SANDBOX_MIGRATION_FAILED",
        // Search Library's background preparation (November 13, 2026): how a pass ended, with its counts
        // and seconds.
        "LIBRARY_SEARCH_PREPARATION",
        // Compare Libraries (November 14, 2026): how many differences a comparison found and how many files it
        // could not read; and a cloud drive's conflict copy of an index or a record, by kind and file name.
        "LIBRARY_COMPARED", "CONFLICT_COPY_FOUND",
        // Chapters in audio files (November 15, 2026): an imported file converted without the chapters its
        // markers or Ogg comments gave (FMT17), and an audio editor's WAVE, AIFF, or CAF file written without
        // its chapter markers (FMT11), each with why.
        "AUDIO_CHAPTERS_NOT_KEPT", "AUDIO_MARKERS_NOT_WRITTEN",
        // A conversion kept its checked audio without the book's tags. Only the error domain and code.
        "AUDIO_TAGS_NOT_KEPT",
        // The FFmpeg helper's decoder refused packets or frames of a damaged file it converted all the same
        // (FMT50), with how many of each.
        "AUDIO_DECODER_REFUSED",
        // The copy the iPhone's FFmpeg reads in place of an IMA4 or iLBC CAF file afconvert wrote could not be made
        // (FMT55, `FFmpegAudioConverter.readableCopy(of:as:)`), with the file's name and an error's domain and code.
        "AUDIO_READABLE_COPY_FAILED",
        // A C library's call in the iPhone app abandoned past its time (DR34, `InProcessEngine`), after
        // which its engine refuses every call until TextMouth is closed and opened again.
        "IN_PROCESS_CALL_ABANDONED",
        // The interface-text engine's problems (FR39): a missing or damaged Strings.pack, an unknown ID, or a text
        // that fails its check, each once, in English, from InterfaceText.reportProblemsToDiagnosticLog.
        "INTERFACE_TEXT_PROBLEM",
        // The person's own interface lines (FR39): how reading interface_text.json came out (counts), and each line, or
        // the whole file, that was ignored with why. They hold IDs and language codes, never a line's text.
        "INTERFACE_TEXT_LOADED", "INTERFACE_TEXT_IGNORED",
        // Edit Interface Text… and Export Interface Text… that could not do their work, and why (a system error's domain
        // and code, never a path).
        "INTERFACE_TEXT_EDIT_FAILED", "INTERFACE_TEXT_EXPORT_FAILED",
        // Syncing the library (FR43): the engine's runs and the backup's; their lines hold counts and a type name, never a title.
        "SYNC_RUN", "SYNC_BACKUP",
        // The removal of the downloads of books left unopened (FR45): a book kept, with why (a reason's words and the
        // book's ID, shortened), and the count removed in a sweep.
        "UNOPENED_DOWNLOAD_KEPT", "UNOPENED_DOWNLOADS_REMOVED",
        // A synced book's removal (FR46) waiting while a data-directory move holds storage work.
        "SYNC_REMOVAL_WAITING",
        // The speech engine's own queue (B48): each start of the engine, begun and ended with how long it took; a call
        // into the audio hardware that did not return within its limit; and the engine stopping itself over a change of
        // hardware format, logged on the Mac too.
        "AUDIO_ENGINE_START_BEGAN", "AUDIO_ENGINE_START_ENDED", "AUDIO_ENGINE_STUCK", "AUDIO_ENGINE_CONFIGURATION_CHANGED",
        // What speech and the reader do then: speech paused where it was, or speech off the engine left as it was, the
        // engine let go of; the reader making the pause its own; and a resume's switch to rendered audio that did not start.
        "SPEECH_PAUSED_AUDIO_OUTPUT_STUCK", "ENGINE_LET_GO", "PLAYBACK_PAUSED_AFTER_AUDIO_OUTPUT_STUCK", "RESUME_SWITCH_FAILED",
        // Each media command from the AirPods, the keyboard, or Control Center: received, with what MediaPlayer heard,
        // and performed, with how long it waited and took (B48).
        "REMOTE_COMMAND_RECEIVED", "REMOTE_COMMAND_PERFORMED",
        // An utterance direct speech had let go of, which its synthesizer started all the same, stopped
        // (B53); B53's tests on GitHub's runners look for it.
        "DIRECT_STALE_STOPPED",
        // A start of the live utterance while speech showed itself paused, its pause lost: the synthesizer
        // stopped, and the place kept for Play (B53).
        "DIRECT_PAUSED_START_STOPPED",
        // A start on a synthesizer its owner let go of (Where Am I?, Speak Info, a voice preview, or speech freed),
        // stopped by its SynthesizerKeeper (FU38): the text's length and the milliseconds since the stop, never its
        // words; the runs of StoppableSynthesizerSpeechTests on GitHub show it.
        "LET_GO_START_STOPPED",
        // The formatted Book content (FR78): keyboard focus, and so VoiceOver's cursor, reaching a block (its number,
        // never its text; the hand tests read these lines), a page whose text is not its map's length (counts), the
        // content rules, a load, or a call of the script that failed (a system error's words), and a page whose web
        // content process ended.
        "FORMATTED_FOCUS", "FORMATTED_MAP_MISMATCH", "FORMATTED_RULES_FAILED", "FORMATTED_LOAD_FAILED", "FORMATTED_SCRIPT_FAILED",
        // A chapter shown without its lists and tables because its Markdown, read again, did not give the
        // reader's text (FR78's phase 3): the chapter's number and two lengths.
        "FORMATTED_WALK_MISMATCH",
        // A web link that a test's process was asked to open, and did not (FR78's phase 4): fixed words, never the
        // address.
        "FORMATTED_LINK_NOT_OPENED",
        // How a chapter's own document lined up with its reading text (FR78's phase 5), or why the chapter is shown
        // as TextMouth writes it: the chapter's number, counts of words, and one fixed word.
        "FORMATTED_ALIGNMENT",
        // An unsaved edit of the iPhone's editor that could not be kept on the device (FR84): which draft, by its
        // file's name (a kind and a book's ID), and a system error's words; never the text.
        "EDITOR_DRAFT_NOT_KEPT",
    ]

    /// Each tag still begins a string literal in the app's code, so none was
    /// renamed. EPUB's incomplete-content tag is built from the book's
    /// format, so its parts are checked instead.
    func testEventTagsAreUnchangedInTheSource() throws {
        let scan = try AppLogScan.ofTheApp.get()

        for tag in Self.eventTags where tag != "EPUB_INCOMPLETE_CONTENT" {
            XCTAssertTrue(scan.tags.contains(tag), "\(tag) no longer begins a string literal in the app's code")
        }
        XCTAssertEqual("\(BookFormat.epub.rawValue.uppercased())_INCOMPLETE_CONTENT", "EPUB_INCOMPLETE_CONTENT")
        XCTAssertTrue(scan.endsALiteralWithIncompleteContent)
    }

    /// The scanner knows a tag only where it begins a string literal and
    /// ends there, at a colon, a space, or the closing quote: a renamed tag,
    /// one with words before it, one that begins a longer tag, and one in a
    /// line that is only a comment all count as gone.
    func testScannerFindsTheTagsThatBeginLiterals() {
        let sample = #"""
        DiagnosticLog.event(.import, "TAG_WITH_COLON: \(count)")
        DiagnosticLog.event(.import, "TAG_WITH_SPACE \(count)")
        let tag = "TAG_ALONE"
        let both = ["FIRST_2", "SECOND_2"]
        DiagnosticLog.event(.import, "words, then TAG_IN_THE_MIDDLE: \(count)")
        DiagnosticLog.event(.import, "LONGER_TAG_NOW: \(count)")
        DiagnosticLog.event(.import, "TAG_THEN_DOT. \(count)")
        // DiagnosticLog.event(.import, "TAG_IN_A_COMMENT: \(count)")
        """#

        XCTAssertEqual(
            LogCallScanner.tags(inCode: LogCallScanner.withoutCommentLines(sample)),
            ["TAG_WITH_COLON", "TAG_WITH_SPACE", "TAG_ALONE", "FIRST_2", "SECOND_2", "LONGER_TAG_NOW"]
        )
    }

    /// Every tag of the list is one the scanner can read: capital letters,
    /// digits, and underscores, a letter first. Another kind of tag would be
    /// reported as gone though the app still writes it.
    func testEveryEventTagIsOneTheScannerReads() {
        for tag in Self.eventTags {
            XCTAssertEqual(LogCallScanner.tags(inCode: "\"\(tag): \""), [tag])
        }
    }

    /// An event line is written with nothing before its tag but the
    /// timestamp, so a search for a tag at the start of a line finds it.
    func testEventLinesBeginWithTheirTag() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let marker = UUID().uuidString

        for tag in Self.eventTags {
            DiagnosticLog.event(.storage, "\(tag): tag check \(marker)")
        }

        let lines = debugLogLines(containing: marker)
        XCTAssertEqual(lines.count, Self.eventTags.count)
        for tag in Self.eventTags {
            XCTAssertTrue(
                lines.contains {
                    $0.hasSuffix(": \(tag): tag check \(marker)") && $0.components(separatedBy: ": ").count == 3
                },
                tag
            )
        }
    }

    // MARK: - The Writer

    /// Every line goes through `DiagnosticLog`, the one place that applies
    /// the policy: no other file calls the writer beneath it. And only
    /// TextMouthPaths, where the logs' folder is resolved, hands lines to
    /// the log writer itself.
    func testOnlyThePolicyCallsTheWriter() throws {
        let scan = try AppLogScan.ofTheApp.get()
        // Each calling file once, in path order, as the scan read them.
        let callers = { (function: String) in
            scan.filesByFunction[function] ?? []
        }
        let writingDirectly = callers("TextMouthPaths.appendLog")

        XCTAssertEqual(callers("LogWriter.shared.append"), ["TextMouthPaths.swift"], "a line went around TextMouthPaths")
        XCTAssertTrue(writingDirectly.contains("DiagnosticLogFileSink.swift"), "the policy writes through the writer")
        for file in writingDirectly where file != "DiagnosticLogFileSink.swift" {
            XCTFail(
                "\(file) calls TextMouthPaths.appendLog directly, around the log policy. Replace "
                    + "`TextMouthPaths.appendLog(to: TextMouthPaths.debugLogFile, message: line)` with "
                    + "`DiagnosticLog.event(.import, line)` for a one-off tagged line, or "
                    + "`DiagnosticLog.trace(.playback, line)` for routine chatter, in the category that fits."
            )
        }
    }
}

// MARK: - The Scan of the App

/// What `LogCallScanner` finds in the whole of the app's source. Reading it
/// takes seconds, and three tests ask for it, so it is read once
/// (`ofTheApp`) and only what was found is kept, never the source.
private struct AppLogScan {
    /// Every log call, file by file in path order.
    private(set) var calls: [LogCallScanner.Call] = []
    /// What the tagged string literals must not hold but do.
    private(set) var taggedLiteralViolations: [LogCallScanner.Violation] = []
    /// Every tag that begins a string literal.
    private(set) var tags: Set<String> = []
    /// Whether some string literal ends in `_INCOMPLETE_CONTENT`, the part
    /// of EPUB's tag that is spelled out in the source.
    private(set) var endsALiteralWithIncompleteContent = false
    /// The names of the files that call each logging function, one for each
    /// file, in path order.
    private(set) var filesByFunction: [String: [String]] = [:]

    /// The scan of the app, made by the first test that asks. A failure to
    /// read the source is kept too, and thrown to every test that asks.
    static let ofTheApp = Result { AppLogScan(of: try AppSourceFile.all()) }

    /// Reads each of `sources` once.
    init(of sources: [AppSourceFile]) {
        for source in sources {
            let code = LogCallScanner.withoutCommentLines(source.text)
            let found = LogCallScanner.calls(inCode: code, file: source.name)
            calls += found
            for function in Set(found.map(\.function)) {
                filesByFunction[function, default: []].append(source.name)
            }
            taggedLiteralViolations += LogCallScanner.taggedLiteralViolations(inCode: code, file: source.name)
            tags.formUnion(LogCallScanner.tags(inCode: code))
            endsALiteralWithIncompleteContent = endsALiteralWithIncompleteContent || code.contains("_INCOMPLETE_CONTENT\"")
        }
    }
}

// MARK: - The Log Call Scanner

/// Finds the app's log calls in Swift source, and what in them breaks
/// `DiagnosticLog`'s content policy. A lexer, not a parser: it knows string
/// literals, their interpolations, and parentheses, which is all a log
/// call's arguments need. Lines that are only comments are skipped.
private enum LogCallScanner {

    /// A function that writes log lines, and the level of its lines.
    struct LoggingFunction {
        /// The name a call spells, qualified as callers write it.
        let name: String
        /// The level of its lines, or nil when its first argument names it.
        let level: DiagnosticLog.Level?
        /// The one file to look in, for a name too common to look for
        /// everywhere.
        var file: String?
    }

    /// Every function that writes a log line.
    static let loggingFunctions = [
        LoggingFunction(name: "DiagnosticLog.event", level: .event),
        LoggingFunction(name: "DiagnosticLog.trace", level: .trace),
        LoggingFunction(name: "DiagnosticLog.log", level: nil),
        LoggingFunction(name: "SleepTimerService.log", level: nil),
        LoggingFunction(name: "timerLog", level: nil),
        LoggingFunction(name: "transitionLog", level: nil),
        LoggingFunction(name: "routingLog", level: nil),
        LoggingFunction(name: "voiceOverFocusLog", level: .trace),
        LoggingFunction(name: "diagnostic", level: .trace, file: "NowPlayingService.swift"),
        // The writer itself, which only the policy calls; a call anywhere
        // else is found, and `testOnlyThePolicyCallsTheWriter` fails it.
        LoggingFunction(name: "TextMouthPaths.appendLog", level: .event),
        // The log writer beneath it, which only TextMouthPaths calls.
        LoggingFunction(name: "LogWriter.shared.append", level: .event),
    ]

    /// One log call.
    struct Call {
        /// The file it is in.
        let file: String
        /// The line its name is on.
        let line: Int
        /// The function it calls.
        let function: String
        /// The level of the line it writes.
        let level: DiagnosticLog.Level
        /// The code of its arguments: string literals' own words left out,
        /// their interpolations kept.
        let code: String
    }

    /// Something a line must not hold, and where it was found.
    struct Violation: CustomStringConvertible {
        let file: String
        let line: Int
        let found: String
        var description: String { "\(file):\(line): \(found)" }
    }

    // MARK: Rules

    // Each pattern is compiled once: a scan of the app asks one of them of
    // every line.

    /// Properties that hold book text, the contents of a substitution rule,
    /// or an accessibility label, which can hold either.
    static let bookTextPattern =
        regex(#"\b(chapterText|speakText|modifiedText|currentText|speechString|excerpt|accessibilityLabel)\b|\.(text|pattern|replacement)\b"#)

    /// Properties that hold an absolute path.
    static let absolutePathPattern = regex(#"\.(path|filePath|absoluteString)\b"#)

    /// Properties that hold a title, which only events may write.
    static let titlePattern = regex(#"\.title\b|\b[a-z][A-Za-z0-9]*Title\b"#)

    /// What writes in the interface's language and digits, which a listener
    /// chose and whoever reads the log may not know.
    static let interfaceLanguagePattern =
        regex(#"\b(InterfaceText\.line|CountWording\.(?!englishSeconds\b|phrase\b)\w+|TimeFormatting\.\w+|interface(Formatted|Percent|FileSize|Clock|ClockPart|Words))\b"#)

    /// What may follow such a property to log only its length.
    static let lengthPattern = regex(#"^(\.utf16Length|\.utf16\.count|\.count|\.isEmpty|\.length)\b"#)

    /// The start of a string literal that begins with a tag: an event line.
    static let taggedLiteralPattern = regex(#""[A-Z][A-Z0-9]*(_[A-Z0-9]+)+[: ]"#)

    /// A tag that begins a string literal, its group 1: capital letters,
    /// digits, and underscores up to a colon, a space, or the closing quote,
    /// which is looked at but not taken, since it may open the next literal
    /// in the eyes of a search that doesn't know which quote closes.
    static let literalTagPattern = regex(#""([A-Z][A-Z0-9_]*)(?=[: "])"#)

    /// A line that is only a comment, without its end.
    static let commentLinePattern = regex(#"(?m)^[^\S\n]*//.*$"#)

    // MARK: Checking

    /// What `call` must not write: book text, rules, and the interface's
    /// language anywhere, absolute paths outside
    /// `DiagnosticLog.loggablePath`, and titles in trace lines.
    static func violations(in call: Call) -> [Violation] {
        var found = matches(of: bookTextPattern, in: call.code)
            + matches(of: interfaceLanguagePattern, in: call.code)
            + matches(of: absolutePathPattern, in: withoutLoggablePaths(call.code))
        if call.level == .trace {
            found += matches(of: titlePattern, in: call.code)
        }
        return found.map { Violation(file: call.file, line: call.line, found: "\($0) in \(call.function)") }
    }

    /// What the tagged string literals in `code`, the text of the file named
    /// `file` without its comment lines (`withoutCommentLines`), must not
    /// hold: book text, rules, or absolute paths. Titles are allowed, since a
    /// tagged line is an event.
    static func taggedLiteralViolations(inCode code: String, file: String) -> [Violation] {
        // Most files hold no such literal, and none runs over a line's end.
        guard taggedLiteralPattern.firstMatch(in: code, range: NSRange(location: 0, length: (code as NSString).length)) != nil else {
            return []
        }
        var violations: [Violation] = []
        let lines = code.components(separatedBy: "\n")
        for (offset, line) in lines.enumerated() {
            let text = line as NSString
            for match in taggedLiteralPattern.matches(in: line, range: NSRange(location: 0, length: text.length)) {
                let code = interpolationCode(ofLiteralStartingWith: Array(text.substring(from: match.range.location)))
                let found = matches(of: bookTextPattern, in: code)
                    + matches(of: absolutePathPattern, in: withoutLoggablePaths(code))
                violations += found.map { Violation(file: file, line: offset + 1, found: "\($0) in a tagged line") }
            }
        }
        return violations
    }

    /// The text of each match of `pattern` in `code` that is not followed
    /// by a length, such as `.utf16Length`.
    private static func matches(of pattern: NSRegularExpression, in code: String) -> [String] {
        let text = code as NSString
        return pattern.matches(in: code, range: NSRange(location: 0, length: text.length)).compactMap { match in
            let rest = text.substring(from: match.range.location + match.range.length)
            let isLength = lengthPattern.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) != nil
            return isLength ? nil : text.substring(with: match.range)
        }
    }

    /// `code` without the `loggablePath(…)` calls in it, whose paths reach
    /// the line in the form the policy allows.
    private static func withoutLoggablePaths(_ code: String) -> String {
        var characters = Array(code)
        let name = Array("loggablePath(")
        while let start = firstIndex(of: name, in: characters, from: 0) {
            // From its opening parenthesis to the one that closes it.
            var end = start + name.count - 1
            var depth = 0
            repeat {
                if characters[end] == "(" { depth += 1 } else if characters[end] == ")" { depth -= 1 }
                end += 1
            } while depth > 0 && end < characters.count
            characters.removeSubrange(start..<end)
        }
        return String(characters)
    }

    /// A compiled pattern. The patterns are constants, so a failure is a
    /// mistake in this file.
    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    // MARK: Finding Calls

    /// The tags that begin a string literal in `code`, the text of a file
    /// without its comment lines: `"TAG:`, `"TAG `, or `"TAG"`.
    static func tags(inCode code: String) -> Set<String> {
        let text = code as NSString
        let matches = literalTagPattern.matches(in: code, range: NSRange(location: 0, length: text.length))
        return Set(matches.map { text.substring(with: $0.range(at: 1)) })
    }

    /// The log calls in `code`, the text of the file named `file` without
    /// its comment lines, in the order of their lines.
    static func calls(inCode code: String, file: String) -> [Call] {
        // The names the text holds at all, which most files' do not: only
        // those are looked for character by character.
        let functions = loggingFunctions.filter {
            ($0.file == nil || $0.file == file) && code.holds($0.name + "(")
        }
        guard !functions.isEmpty else { return [] }
        let characters = Array(code)
        var calls: [Call] = []
        for function in functions {
            let name = Array(function.name + "(")
            var index = 0
            while let start = firstIndex(of: name, in: characters, from: index) {
                index = start + name.count
                guard isCall(characters, at: start),
                      let code = argumentCode(in: characters, from: index) else { continue }
                calls.append(Call(
                    file: file,
                    line: lineNumber(of: start, in: characters),
                    function: function.name,
                    level: function.level ?? level(namedFirstIn: code),
                    code: code
                ))
            }
        }
        return calls.sorted { $0.line < $1.line }
    }

    /// `source` with each line that is only a comment emptied, so line
    /// numbers stay as they are.
    static func withoutCommentLines(_ source: String) -> String {
        commentLinePattern.stringByReplacingMatches(
            in: source, range: NSRange(location: 0, length: (source as NSString).length), withTemplate: ""
        )
    }

    /// Where `pattern` first occurs in `characters` at or after `start`.
    private static func firstIndex(of pattern: [Character], in characters: [Character], from start: Int) -> Int? {
        var index = start
        while index + pattern.count <= characters.count {
            if characters[index] == pattern[0],
               zip(characters[index..<index + pattern.count], pattern).allSatisfy({ $0 == $1 }) {
                return index
            }
            index += 1
        }
        return nil
    }

    /// Whether the name at `start` is called there, rather than ending a
    /// longer name or being declared.
    private static func isCall(_ characters: [Character], at start: Int) -> Bool {
        if start > 0 {
            let previous = characters[start - 1]
            if previous.isLetter || previous.isNumber || previous == "_" { return false }
        }
        let before = String(characters[max(0, start - 16)..<start])
        return !before.trimmingCharacters(in: .whitespaces).hasSuffix("func")
    }

    /// The code of a call's arguments, from `start`, just after its opening
    /// parenthesis, to the parenthesis that closes it: string literals' own
    /// words left out, their interpolations kept. Nil when it never closes.
    private static func argumentCode(in characters: [Character], from start: Int) -> String? {
        var code = ""
        var depth = 1
        var inLiteral = false
        // The depth at which each open interpolation began.
        var interpolationDepths: [Int] = []
        var index = start
        while index < characters.count, index - start < 10_000 {
            let character = characters[index]
            if inLiteral {
                if character == "\\", index + 1 < characters.count {
                    if characters[index + 1] == "(" {
                        // An interpolation: code again until it closes.
                        interpolationDepths.append(depth)
                        depth += 1
                        inLiteral = false
                        code.append(" ")
                    }
                    index += 2
                    continue
                }
                if character == "\"" { inLiteral = false }
                index += 1
                continue
            }
            switch character {
            case "\"":
                inLiteral = true
            case "(":
                depth += 1
                code.append(character)
            case ")":
                depth -= 1
                if depth == 0 { return code }
                if interpolationDepths.last == depth {
                    // The interpolation closed: back inside its literal.
                    interpolationDepths.removeLast()
                    inLiteral = true
                    code.append(" ")
                } else {
                    code.append(character)
                }
            default:
                code.append(character)
            }
            index += 1
        }
        return nil
    }

    /// The code of the interpolations in the one-line string literal that
    /// `literal` starts with, its opening quote first.
    private static func interpolationCode(ofLiteralStartingWith literal: [Character]) -> String {
        var code = ""
        var index = 1
        while index < literal.count, literal[index] != "\"" {
            guard literal[index] == "\\", index + 1 < literal.count else {
                index += 1
                continue
            }
            guard literal[index + 1] == "(" else {
                // An escaped character, such as a quote.
                index += 2
                continue
            }
            var depth = 1
            index += 2
            while index < literal.count, depth > 0 {
                if literal[index] == "(" { depth += 1 } else if literal[index] == ")" { depth -= 1 }
                if depth > 0 { code.append(literal[index]) }
                index += 1
            }
            code.append(" ")
        }
        return code
    }

    /// The level the code of a call's arguments names first: an event only
    /// when it says so, so a level held in a variable counts as trace, the
    /// stricter.
    private static func level(namedFirstIn code: String) -> DiagnosticLog.Level {
        code.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(".event") ? .event : .trace
    }

    /// The line, counting from 1, that `index` falls on.
    private static func lineNumber(of index: Int, in characters: [Character]) -> Int {
        characters[..<index].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }
}
