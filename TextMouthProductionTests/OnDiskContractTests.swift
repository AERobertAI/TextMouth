import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Pins what 0.2.0 writes to disk: the names that library.json, config.json,
/// and each package's records are made of, and the versions that say how a
/// file was written, so that changing any of them is a deliberate step a
/// review sees and never a side effect of another change. Every value is
/// compared against a literal, never against the code's own constant, so a
/// rename fails here even when every other test still passes.
///
/// Pinned elsewhere, and so not pinned again here:
/// - the text cache format "3.0.7": `BookContentIndexTests`,
///   `MetadataReaderVersionTests`, and `TextAnchorFineWordsTests`;
/// - the metadata reader's version: `MetadataReaderVersionTests`;
/// - the order of `SkipUnit`'s cases: `PageNavigationTests`
///   (`testThePageUnitIsBetweenParagraphAndHeading`), which does not pin
///   their saved names, pinned here;
/// - what the Record window's and the Bookmarks menu's former shortcut
///   names read as: `MenuKeyShortcutTests`
///   (`testNamesReadWithOrWithoutTheirEllipsis`) and
///   `ImportAndShortcutPolicyTests`; the whole table of former names is
///   pinned here;
/// - the file names bookInfo.json, content.md, and cachedAudio:
///   `LibraryFeedItemEditTests.testAPackagesOwnFilesAreNeverItsContent`,
///   and the folder .convertedOriginals: `ConvertedOriginalTests`.
final class OnDiskContractTests: XCTestCase {
    /// Compare each layout with the pre-factory writer and read its bytes back.
    func testStoredJSONPreservesLayoutsAndDateStrategies() throws {
        struct Row: Codable, Equatable {
            let when: Date
            let path: String
            let extra: JSONValue
        }
        let row = Row(when: Date(timeIntervalSince1970: 42), path: "Á/02", extra: .unsigned(.max))
        let layouts: [JSONEncoder.OutputFormatting] = [
            .sortedKeys, [.prettyPrinted, .sortedKeys], [.sortedKeys, .withoutEscapingSlashes],
            [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ]
        for layout in layouts {
            for iso in [true, false] {
                let old = JSONEncoder()
                old.outputFormatting = layout
                if iso { old.dateEncodingStrategy = .iso8601 }
                let bytes = try old.encode(row)
                XCTAssertEqual(try StoredJSON.encoder(layout, isoDates: iso).encode(row), bytes)
                XCTAssertEqual(try StoredJSON.decoder(isoDates: iso).decode(Row.self, from: bytes), row)
            }
        }
    }

    // MARK: - What Each Assertion Says

    /// The message of an assertion: what changed, what it forces, and where
    /// the plan explains why the value is pinned.
    private static func because(_ what: String, _ forces: String) -> String {
        "\(what) changed: \(forces). See PLAN-0.2.0-2026-10-23.md, V02."
    }

    /// What a changed `BookFormat` forces.
    private static let formatForces =
        "a TextMouth built before it opens the library without those books (from 0.2.1, V03), or refuses it (before 0.2.1)"

    /// What a changed row or record key forces.
    private static let keyForces =
        "that field is lost for every book, and a key added is dropped by an older TextMouth at its next write"

    /// What a fixture that leaves a field unset means for the keys it pins.
    private static func unset(_ what: String) -> String {
        "the fixture leaves \(what) unset, so the keys pinned prove nothing about it. See PLAN-0.2.0-2026-10-23.md, V02."
    }

    // MARK: - Saved Names (library.json, config.json)

    /// Every `BookFormat` is saved by its raw value, in library.json and in
    /// each package's record, in this order.
    ///
    /// "mobi" (FMT42, November 4, 2026) was added deliberately at the end: a
    /// TextMouth from 0.2.1 built before it opens a library that holds a
    /// Kindle book without that book (V03, `NewerLibraryRowsTests`), and one
    /// before 0.2.1 refuses the library, as before 0.2.0's eight formats, so
    /// the orchestrator raises the version's MINOR and the changelog cautions
    /// the user. "kfx" (FMT52, November 6, 2026) was added deliberately after
    /// it, for the same reason, and so were "picture" and "comic" (FMT34,
    /// November 15, 2026), which 0.2.1 to 0.4.11 open without, and
    /// "spreadsheet" and "csv" (FMT35, FMT36, FMT15, November 28, 2026),
    /// which 0.2.1 to 0.6.2 open without. "iworkPages", "iworkKeynote", and
    /// "iworkNumbers" (November 28, 2026) were added after those, for the
    /// same reason: 0.2.1 to 0.6.2 open a library that holds one without it.
    /// "lrc" and "ttml" (FMT37, December 21, 2026) were added at the end for
    /// that reason too: 0.2.1 to 0.6.10 open one without them.
    /// "fictionBook" (FMT26, December 21, 2026) was added next, and 0.2.1 to
    /// 0.6.10 open without it. Through 0.6.13 they open without email (FMT45).
    func testEveryBookFormatIsSavedUnderItsOwnName() {
        XCTAssertEqual(
            BookFormat.allCases.map(\.rawValue),
            [
                "epub", "txt", "markdown", "html", "webarchive", "ssml", "docx", "rtf", "rtfd", "doc", "odt",
                "wordml", "braille", "daisy", "pdf", "audio", "mobi", "kfx", "picture", "comic",
                // A slide deck (FMT33, FMT36, November 28, 2026), which 0.2.1 to 0.6.2 open without.
                "slides",
                "spreadsheet", "csv",
                "iworkPages", "iworkKeynote", "iworkNumbers",
                "webVTT", "subRip", "lrc", "ttml",
                "fictionBook", "email",
            ],
            Self.because("a BookFormat's raw value, or the cases", Self.formatForces)
        )
    }

    /// A skip unit is saved by its raw value in config.json and in each
    /// book's own settings.
    func testEverySkipUnitIsSavedUnderItsOwnName() {
        XCTAssertEqual(
            SkipUnit.allCases.map(\.rawValue),
            [
                "10 seconds", "15 seconds", "30 seconds", "60 seconds", "Sentence", "Paragraph", "Page", "Heading",
                "Subheading", "Bookmark",
            ],
            Self.because("a SkipUnit's raw value", "an older TextMouth reads the saved unit as the default")
        )
    }

    /// A sort field is saved by its raw value in library.json's sort
    /// settings, and so is a library category in the preferences.
    func testEverySortFieldAndCategoryIsSavedUnderItsOwnName() {
        XCTAssertEqual(
            LibrarySortField.allCases.map(\.rawValue),
            ["Title", "Author", "Series", "Date Added", "Last Opened", "File Size", "Manual Order"],
            Self.because("a LibrarySortField's raw value, or the cases", "an older TextMouth refuses library.json")
        )
        XCTAssertEqual(
            LibraryCategory.allCases.map(\.rawValue),
            ["Folders", "All Items", "Unopened", "Recently Opened", "Reading List"],
            Self.because("a LibraryCategory's raw value", "the saved category is lost")
        )
    }

    /// Every shortcut action is saved in config.json under its raw value,
    /// the name Settings shows, in this order.
    func testEveryShortcutActionIsSavedUnderItsOwnName() {
        XCTAssertEqual(
            ShortcutAction.allCases.map(\.rawValue),
            [
                "Play / Pause",
                "Release Media Controls",
                "Skip Forward",
                "Skip Backward",
                "Cycle Forward Navigation Unit",
                "Cycle Backward Navigation Unit",
                "Increase Speed",
                "Decrease Speed",
                "Copy Reading Position",
                "Search in Book",
                "Go to Library",
                "Go Back",
                "Go Forward",
                "Next Heading",
                "Previous Heading",
                "Go to Page…",
                // FR78, December 7, 2026: a new action, which an older TextMouth leaves out of its list.
                "Go to Spoken Passage",
                "Next in Reading List",
                "Previous in Reading List",
                "Next in Folder",
                "Previous in Folder",
                "Up One Level",
                "Toggle Bookmark",
                "Next Bookmark",
                "Previous Bookmark",
                "Show Bookmarks",
                "Show Headings",
                // FR119, December 22, 2026: a new action, which an older TextMouth leaves out of its list.
                "Current Heading",
                "Show Sleep Timer",
                "Restart Sleep Timer",
                // FR78, December 7, 2026: a new action, which an older TextMouth leaves out of its list.
                "Switch Formatted and Plain Text",
                // FR78, December 7, 2026: a new action, which an older TextMouth leaves out of its list.
                "Move Between Book Content and Playback Controls",
                "Where Am I?",
                "Where Am I? Full Summary",
                "Speak Info",
                "Speak Full Info",
                "Speak Import Progress",
                "Speak Download Progress",
                "Open Selected Book",
                "Book Info",
                "Remove from Library",
                "New Folder",
                "Move to Folder",
                "Move to Library…",
                "Add from URL…",
                // FR69, November 30, 2026: a new action, which an older TextMouth leaves out of its list.
                "Reload from Web",
                "Select All",
                "Edit Mode",
                "Move Book Up",
                "Move Book Down",
                "Add to Reading List",
                "Remove from Reading List",
                "Folder or Feed Settings",
                "Go to View 1",
                "Go to View 2",
                "Go to View 3",
                "Go to View 4",
                "Go to View 5",
                "Go to View 6",
                "Go to View 7",
                "Go to View 8",
                "Go to View 9",
                "Import Folder…",
                "Add Feed…",
                "Search Library…",
                "Sync Now",
                "Open Book…",
                "New from Text…",
                "New Recording…",
                "New Recording: Record",
                "New Recording: Pause or Resume",
                "New Recording: Stop",
                "New Recording: Add Marker",
                "Audio Editor: Play / Pause",
                "Audio Editor: Stop",
                "Audio Editor: Back One Second",
                "Audio Editor: Forward One Second",
                "Audio Editor: Back 10 Seconds",
                "Audio Editor: Forward 10 Seconds",
                "Audio Editor: Back a Tenth of a Second",
                "Audio Editor: Forward a Tenth of a Second",
                "Audio Editor: Go to Start",
                "Audio Editor: Go to End",
                "Audio Editor: Go to Time…",
                "Audio Editor: Previous Chapter Marker",
                "Audio Editor: Next Chapter Marker",
                "Audio Editor: Previous Pause",
                "Audio Editor: Next Pause",
                "Audio Editor: Where Am I?",
                "Audio Editor: Mark In",
                "Audio Editor: Mark Out",
                "Audio Editor: Select to Previous Pause",
                "Audio Editor: Select to Next Pause",
                "Audio Editor: Select Chapter",
                "Audio Editor: Select All",
                "Audio Editor: Clear Selection",
                "Audio Editor: Speak Selection",
                "Audio Editor: Play Selection",
                "Audio Editor: Add Marker",
                "Audio Editor: Markers and Pauses…",
                "Audio Editor: Undo",
                "Audio Editor: Redo",
                "Audio Editor: Cut",
                "Audio Editor: Copy",
                "Audio Editor: Paste",
                "Audio Editor: Trim to Selection",
                "Audio Editor: Insert Silence…",
                "Audio Editor: Insert Chapter Marker…",
                "Audio Editor: Apply Filter…",
                "Audio Editor: Punch In",
                "Audio Editor: Save",
                "Audio Editor: Export…",
                "Audio Editor: Revert to Original…",
                "Audio Editor: Audio Info…",
            ],
            Self.because(
                "a shortcut action's name",
                "the user's own shortcut for it is lost, unless its old name is in ShortcutAction.formerNames"
            )
        )
    }

    /// An action renamed since an earlier release is still read under its
    /// former name; the whole table is pinned, since losing a row loses the
    /// shortcuts the user gave that action under the old name.
    func testEveryFormerShortcutNameStillNamesItsAction() {
        XCTAssertEqual(
            ShortcutAction.formerNames.mapValues(\.rawValue),
            [
                "Recording Window: Record": "New Recording: Record",
                "Recording Window: Pause or Resume": "New Recording: Pause or Resume",
                "Recording Window: Stop": "New Recording: Stop",
                "Add Bookmark": "Toggle Bookmark",
                "Import DAISY Folder…": "Import Folder…",
            ],
            Self.because("a shortcut action's former name", "the user's own shortcut for it is lost")
        )
    }

    // MARK: - Keys (config.json, library.json, bookInfo.json)

    /// The keys of config.json, written with every optional setting set.
    /// An optional left out of the fixture would be left out of the file
    /// too, so the keys are also checked against the properties.
    func testConfigJSONHoldsExactlyTheseKeys() throws {
        let config = Self.configWithEverySettingSet()
        let object = try Self.object(from: ConfigService.fileData(for: config))
        let expected: Set<String> = [
            "selectedVoiceID", "wordsPerMinute", "pitchMultiplier", "selectedLanguage", "defaultAudioSpeed", "defaultAudioPitch",
            "skipForwardUnit",
            "skipBackwardUnit", "importDeleteBehavior", "temporaryBookClosing", "dataDirectoryPath", "confirmBeforeDelete",
            "shiftSkipForwardUnit", "shiftSkipBackwardUnit", "rewindOnResumeUnit", "rewindSmartMode",
            "rewindSmartThreshold", "sleepFadeOutDuration", "sleepTimerAutoClose", "endOfBookBehavior",
            "nextBookWindow", "punctuationPauseLevel", "headingPauseSeconds", "lastOpenedBookID", "autoPlayOnNavigate", "moveToTrashInsteadOfDeleting",
            "keepsOriginalOfConvertedAudio", "bluetoothMonitoringEnabled", "bluetoothDisconnectDelay",
            "restartTimerGestureEnabled", "restartTimerGesturePattern", "restartTimerGestureWindow",
            "playbackNavigationUnitControlMode", "showBookmarkInPlaybackControls", "showSpeedInPlaybackControls",
            "showExportInReaderToolbar", "includeSpeedWithTimes", "showsPageInReader", "saysPageInWhereAmI",
            "usesPrintPageNumbers",
            "highlightsEachWord", "playsFromVoiceOverPlace", "asksBeforeOpeningWebLinks", "usesBookStyle",
            "soundEffectsEnabled", "soundEffectsVolume", "soundEffectAssignments", "substitutionsEnabled",
            "repeatedSymbolStyle", "repeatedSymbolThreshold", "repeatedSymbolSet", "recordingInputDeviceID",
            "recordingAnnouncesLevel", "recordingLevelAnnouncementSeconds", "recordingOriginalPolicy",
            "recordingOriginalDays", "useInstalledFFmpeg", "audioEditorPreviewsFilters",
            "libraryViews",
            "audioEditorPlaysAfterMoves", "keyboardShortcuts", "shortcutDoublePressSeconds", "feedRefreshAtLaunch",
            "feedRefreshIntervalHours", "feedItems", "feedNewestCount", "feedDeleteDownloadsDaysAfterPlayed",
            "feedRefreshAlert", "feedNotifications", "logLocation", "transcriptionLocale",
            "offerTranscriptionAfterImport", "brailleTable", "brailleFileCode",
            "leadingArticles", "pictureReading", "pictureDescriptionInstructions", "namesSpreadsheetColumns",
            "keepsSealedText",
            "showsNarratorInLibraryRows", "readsHeadersAndFooters", "readsDocumentComments", "readsSlideNumbers",
        ]
        XCTAssertEqual(
            Set(object.keys),
            expected,
            Self.because(
                "a config.json key",
                "the user's setting is lost, and an older TextMouth drops a new key at its next write"
            )
        )
        XCTAssertEqual(Self.propertyNames(of: config), expected, Self.unset("a setting"))
    }

    /// The keys of library.json's four sections, its local save number and a library row, written
    /// with every field set but the feed link, which a library's own book
    /// never carries (a feed item's row lives in its feed's index).
    func testALibraryRowHoldsExactlyTheseKeys() throws {
        var book = Self.bookWithEveryFieldSet()
        book.feedLink = nil
        let index = try LibraryPersistenceService.encodedIndex(Library(books: [book]))
        let file = try Self.object(from: Library.IndexNumber.added(7, to: index))
        XCTAssertEqual(file["indexNumber"] as? Int, 7)
        XCTAssertEqual(
            Set(file.keys),
            ["books", "folders", "folderSortSettings", "readingList", "indexNumber"],
            Self.because("a library.json section", "an older TextMouth drops a new section at its next write")
        )
        let rows = try XCTUnwrap(file["books"] as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)
        let expected: Set<String> = [
            "id", "title", "author", "format", "filePath", "md5Hash", "folderPath", "dateAdded", "lastOpened",
            // FU126. Older apps preserve this optional key beside the edited file's hash.
            "audioImportHash",
            "readingPosition", "bookmarks", "totalWordCount", "totalCharacterCount", "tmbDirectoryName",
            "sourceFilePath", "lastPlaybackStarted", "lastPlaybackStopped", "localVoiceID", "localWPM",
            "localPitch", "localHeadingPause", "skippedHeadingIDs", "skippedHeadings", "waitingSkippedHeadings",
            "localEndOfBookBehavior", "localSkipForwardUnit", "localSkipBackwardUnit", "manualSortOrder",
            // FR95: how much of the formatted text shows at once, once the listener chose. An optional key,
            // read leniently; an older TextMouth shows a chapter and keeps the key (V04).
            "formattedTextScope",
            "audioDuration", "audioAlbum", "audioGenre", "audioYear", "epubPublisher", "epubPublicationDate",
            "epubISBN", "epubLanguage", "epubIdentifier", "epubVersion", "cacheFormatVersion",
            "contentIndexVersion", "textCacheFingerprint", "editedText", "pageReaderVersion",
            "metadataReaderVersion", "handEdits", "brailleTable", "brailleTableVersion",
            // brfguess: who chose the braille table, "guessed" or absent. An optional key, read leniently; an
            // older TextMouth drops it, and the book's table then reads as the listener's own.
            "brailleTableOrigin",
            // braillecodes: the braille file characters a BRF or BRL book is read with, by the code's id. An
            // optional key, read leniently; an older TextMouth drops it, and the book then reads as North
            // American Braille ASCII.
            "brailleFileCode",
            // FMT16: the encoding a text book's file was guessed to be in. An optional key, written only for
            // a book imported with a guess, so every other row is exactly as it was.
            "textEncoding",
            // encodingchoice: who decided that encoding, "chosen" or "automatic", when the listener chose
            // in Book Settings. An optional key, read leniently, written only for such a book; an older
            // TextMouth drops it, and the chosen encoding then reads as a guess of the same encoding.
            "textEncodingSource",
            // FR67: how an HTML book's page is read ("article" or "wholePage"), and the web address a book
            // was added from, with what its server said of the copy. Optional keys, read leniently, written
            // only for such books; an older TextMouth drops them from the row, and the record keeps them
            // only until that TextMouth writes it: the book then reads the whole page and has no address
            // to reload.
            "htmlReading", "webSource",
            // B26: how a book's tables are read ("commas"), written only for a book whose text held a
            // table when it was read with commas, so every other row is exactly as it was. An optional
            // key, read leniently; an older TextMouth keeps it among a row's unknown keys (V04), and
            // reads the book's tables with spaces whenever it reads the book's file again.
            "tableReading",
            // DR15 and DR16. The book's choices of headers and footers, comments and slide numbers.
            // A book that never left the original reading still omits this key. An older TextMouth
            // keeps it among a row's unknown keys (V04) and uses its own reading for a rebuild.
            "marginReading",
            // FR110 and FR114: the book's series, its number there, and its narrator, with the names of those
            // the person typed, written only for a book that has one. An optional key, read leniently; an
            // older TextMouth from 0.5.0 on keeps it among a row's unknown keys (V04) and shows none of it.
            "details",
        ]
        XCTAssertEqual(Set(row.keys), expected, Self.because("a library row's key", Self.keyForces))
        // Every property but the feed link is a key; the feed link is the
        // feed index's, never library.json's.
        XCTAssertEqual(
            Self.propertyNames(of: book).subtracting(["feedLink"]),
            expected,
            Self.unset("a field")
        )
    }

    /// The keys of a package's bookInfo.json, in its three sections, with
    /// every field set. The content index is a file of its own.
    func testAPackageRecordHoldsExactlyTheseKeys() throws {
        let book = Self.bookWithEveryFieldSet()
        var info = book.bookInfo(replacing: nil, contentIndex: nil, notingMoveToLibraryAt: Self.date)
        info.state.transcript = TranscriptNote(version: 1, locale: "en-US", createdAt: Self.date)
        let record = try Self.object(from: Self.recordEncoder.encode(info))
        XCTAssertEqual(
            Set(record.keys),
            ["metadata", "state", "bookmarks"],
            Self.because("a bookInfo.json section", Self.keyForces)
        )

        let metadata = try XCTUnwrap(record["metadata"] as? [String: Any])
        let expectedMetadata: Set<String> = [
            "title", "author", "format", "md5Hash", "dateAdded", "lastOpened", "originalFileName", "folderPath",
            "audioImportHash",
            "bookID", "sourceFilePath", "publisher", "publicationDate", "isbn", "language", "epubIdentifier",
            "epubVersion", "audioAlbum", "audioGenre", "audioYear", "metadataReaderVersion", "handEdits",
            "feedLink", "brailleTable", "brailleTableVersion",
            // brfguess: who chose the braille table, as in a library row.
            "brailleTableOrigin",
            // braillecodes: the braille file code, as in a library row.
            "brailleFileCode",
            // FMT16, and encodingchoice's source, as in a library row.
            "textEncoding", "textEncodingSource",
            // FR67: the HTML reading and the web address, as in a library row.
            "htmlReading", "webSource",
            // B26: how the book's tables are read, as in a library row.
            "tableReading",
            // DR15 and DR16: what is read of its margins, as in a library row.
            "marginReading",
            // FR110 and FR114: the series, its number, and the narrator, as in a library row.
            "details",
            // Risk 4 of the local-first research: Move to Library's note,
            // in the record alone; an older TextMouth drops it.
            "movedToLibrary",
        ]
        XCTAssertEqual(
            Set(metadata.keys),
            expectedMetadata,
            Self.because("a bookInfo.json metadata key", Self.keyForces)
        )
        XCTAssertEqual(Self.propertyNames(of: info.metadata), expectedMetadata, Self.unset("a metadata field"))

        let state = try XCTUnwrap(record["state"] as? [String: Any])
        let expectedState: Set<String> = [
            "readingPosition", "totalWordCount", "totalCharacterCount", "isNew", "tmbDirectoryName",
            "lastPlaybackStarted", "lastPlaybackStopped", "localVoiceID", "localWPM", "localPitch", "localHeadingPause",
            "skippedHeadingIDs", "skippedHeadings", "waitingSkippedHeadings", "localEndOfBookBehavior",
            "localSkipForwardUnit", "localSkipBackwardUnit", "manualSortOrder", "audioDuration",
            // FR95, as in a library row.
            "formattedTextScope",
            "cacheFormatVersion", "contentIndexVersion", "textCacheFingerprint", "editedText", "pageReaderVersion",
            "transcript", "revision",
        ]
        XCTAssertEqual(Set(state.keys), expectedState, Self.because("a bookInfo.json state key", Self.keyForces))
        XCTAssertEqual(Self.propertyNames(of: info.state), expectedState, Self.unset("a state field"))
    }

    /// The keys of the records inside a row that hold the user's places: the
    /// reading position, a bookmark, a skipped heading, and the anchor each
    /// carries.
    func testTheRecordsOfAUsersPlacesHoldExactlyTheseKeys() throws {
        var book = Self.bookWithEveryFieldSet()
        book.feedLink = nil
        let file = try Self.object(from: LibraryPersistenceService.encodedIndex(Library(books: [book])))
        let rows = try XCTUnwrap(file["books"] as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)

        let position = try XCTUnwrap(row["readingPosition"] as? [String: Any])
        XCTAssertEqual(
            Set(position.keys),
            ["chapterIndex", "headingIndex", "characterOffset", "globalCharacterOffset", "lastUpdated", "anchor"],
            Self.because("a reading position's key", Self.keyForces)
        )
        let bookmarks = try XCTUnwrap(row["bookmarks"] as? [[String: Any]])
        let bookmark = try XCTUnwrap(bookmarks.first)
        XCTAssertEqual(
            Set(bookmark.keys),
            ["id", "number", "chapterIndex", "characterOffset", "label", "dateCreated", "anchor"],
            Self.because("a bookmark's key", Self.keyForces)
        )
        let skips = try XCTUnwrap(row["skippedHeadings"] as? [[String: Any]])
        let skip = try XCTUnwrap(skips.first)
        XCTAssertEqual(
            Set(skip.keys),
            // FU144 gives the choice its reach. FU143 measures the result.
            ["level", "label", "chapterIndex", "characterOffset", "anchor", "includesSubheadings", "length"],
            Self.because("a skipped heading's key", Self.keyForces)
        )
        let anchor = try XCTUnwrap(position["anchor"] as? [String: Any])
        XCTAssertEqual(
            Set(anchor.keys),
            ["before", "after", "fraction", "measuredIn", "version"],
            Self.because("a text anchor's key", Self.keyForces)
        )
    }

    /// The keys that say which passage a position or a bookmark is in, where
    /// a narrator left one out (FR113). A TextMouth older than the key keeps
    /// it as an unknown key (V04) and goes by the place's time alone.
    func testAPlaceInAPassageHoldsExactlyTheseKeys() throws {
        let why = "a place in a passage without a recording opens at the recorded words after it"
        let mark = TranscriptPassageMark(chapter: 1, cursor: 24, entry: 3, offset: 8, words: "digest")
        var position = ReadingPosition(chapterIndex: 1, characterOffset: 24)
        position.passage = mark
        var bookmark = Bookmark(number: 1, chapterIndex: 1, characterOffset: 24)
        bookmark.passage = mark
        for record in [try JSONEncoder().encode(position), try JSONEncoder().encode(bookmark)] {
            let passage = try XCTUnwrap(try Self.object(from: record)["passage"] as? [String: Any], Self.because("the key", why))
            XCTAssertEqual(
                Set(passage.keys), ["chapter", "cursor", "entry", "offset", "words"], Self.because("a passage's key", why)
            )
        }
    }

    /// The keys of the removal marker Remove from Library Only writes into a
    /// package (removedFromLibrary.json), as it writes them, from a book with
    /// every field set. The marker is all a book added back keeps of its
    /// deleted bookInfo.json.
    func testARemovalMarkerHoldsExactlyTheseKeys() throws {
        let marker = RemovedFromLibraryMarker(book: Self.bookWithEveryFieldSet(), removedAt: Self.date)
        let package = try makeSandboxDirectory("Removal Marker Keys")
        try marker.write(into: package)
        let written = try Self.object(from: Data(contentsOf: TextMouthPaths.removedFromLibraryMarkerPath(in: package)))
        let expected: Set<String> = [
            "bookID", "title", "author", "removedAt", "brailleTable", "brailleTableVersion", "textEncoding",
            // FU48: checked against the retained content before a folder checksum is used again.
            "md5Hash",
            "textEncodingSource",
            // brfguess: who chose the braille table, so a book added back keeps "guessed" said of it.
            "brailleTableOrigin",
            // B12: the record of an edit taken with Edit Text and the fingerprints of the text cache, so that a
            // book added back keeps the text the user changed. Optional keys, read leniently; an older
            // TextMouth ignores them, and reads the book's file over the edit as it always did.
            "editedText", "textCacheFingerprint",
            // The braille file characters a BRF or BRL is read in (braillecodes), so that a book added back
            // reads in the code it was read in. An optional key; an older TextMouth ignores it, and reads the
            // file as North American Braille ASCII, as it always did.
            "brailleFileCode",
            // FR67: how an HTML page is read and the web address a book came from, so that a book added back
            // reads as it did and can be reloaded. Optional keys, read leniently; an older TextMouth ignores
            // them, and reads the page whole with no address, as it always did.
            "htmlReading", "webSource",
            // B26: how a book's tables were read, so that a book added back reads them as it did, though
            // its content.md were gone. An optional key, read leniently; an older TextMouth ignores it.
            "tableReading",
            // DR15 and DR16: what was read of its margins, for the same reason and read the same way.
            "marginReading",
            // FR110 and FR114: the series, its number, and the narrator, so that a book added back keeps what
            // the person typed. An optional key, read leniently; an older TextMouth ignores it.
            "details",
        ]
        XCTAssertEqual(
            Set(written.keys),
            expected,
            Self.because("a removal marker's key", "a book added back from a marker written before loses that field")
        )
        XCTAssertEqual(Self.propertyNames(of: marker), expected, Self.unset("a marker field"))
    }

    /// The keys of the reading list as library.json saves it, with every
    /// option set. Every Mac reads the list; an older TextMouth names only the
    /// keys it knows and drops `removesFinished` at its next save of
    /// library.json (a playing book saves within five minutes), which turns
    /// the option off for every Mac sharing the library.
    func testTheReadingListHoldsExactlyTheseKeys() throws {
        var list = ReadingList(bookIDs: [UUID()], continuation: .stop, skipsFinished: false, removesFinished: true)
        list.playbackScope = Self.playbackScopeWithEveryChoice
        let saved = try Self.object(from: JSONEncoder().encode(list))
        let expected: Set<String> = [
            "bookIDs", "continuation", "skipsFinished",
            // The option to remove a book as it is finished (November 13, 2026). Read leniently, absent reads as
            // off; an older TextMouth ignores it and drops it at its next save.
            "removesFinished",
            // The list's own voice, speed, and pitch (FR23), written only while they are switched on. Absent reads
            // as off; an older TextMouth plays by the global settings and keeps the key.
            "playbackScope",
        ]
        XCTAssertEqual(
            Set(saved.keys),
            expected,
            Self.because(
                "a reading list key",
                "the option is lost for every Mac that shares the library, and a key added is dropped by an older TextMouth at its next write"
            )
        )
        // The preservation state has no key of its own. The exact JSON
        // key set above still guards against accidentally writing one.
        XCTAssertEqual(Self.propertyNames(of: list), expected.union(["unreadable"]), Self.unset("a reading list option"))
        XCTAssertTrue(list.unreadable.isEmpty)
    }

    /// The voice, speed, and pitch a place has of its own (FR23), as the
    /// reading list, a folder's row in library.json, and a feed's record each
    /// keep them, under one key and in one shape: a part for each kind that is
    /// switched on. A TextMouth older than the key keeps the list's and the
    /// folder's as an unknown key (V04) and drops a feed's when it next saves
    /// that feed.
    func testAPlacesOwnPlaybackHoldsExactlyTheseKeys() throws {
        let why = "the listener's own voice, speed, and pitch for a feed, a folder, or the Reading List are lost"
        let scope = Self.playbackScopeWithEveryChoice
        let saved = try Self.object(from: JSONEncoder().encode(scope))
        XCTAssertEqual(Set(saved.keys), ["speech", "audio"], Self.because("a kind of playback's key", why))
        XCTAssertEqual(Self.propertyNames(of: scope), ["speech", "audio", "unreadable"], Self.unset("a kind of playback"))
        for (kind, choices) in [("speech", scope.speech), ("audio", scope.audio)] {
            let part = try XCTUnwrap(saved[kind] as? [String: Any])
            XCTAssertEqual(Set(part.keys), ["voiceID", "speed", "pitch"], Self.because("a choice's key", why))
            XCTAssertEqual(
                Self.propertyNames(of: try XCTUnwrap(choices)), ["voiceID", "speed", "pitch", "unreadable"],
                Self.unset("a choice")
            )
        }

        var folder = BookFolder(name: "Fiction")
        folder.listeningOptions = ListeningOptions(skipsFinished: false)
        folder.playbackScope = scope
        XCTAssertEqual(
            Set(try Self.object(from: JSONEncoder().encode(folder)).keys),
            ["id", "name", "parentPath", "dateCreated", "listeningOptions", "playbackScope"],
            Self.because("a folder row's key", why)
        )
        var feed = Feed(feedURL: URL(fileURLWithPath: "/feed.xml"), folderID: folder.id, subscribedDate: Self.date)
        XCTAssertNil(try Self.object(from: JSONEncoder().encode(feed))["playbackScope"], "written while it is off")
        feed.playbackScope = scope
        XCTAssertNotNil(
            try Self.object(from: JSONEncoder().encode(feed))["playbackScope"], Self.because("a feed's key", why)
        )
    }

    /// A place's own voice, speed, and pitch with every choice made (FR23).
    /// TextMouth sets no voice for recordings; the shape allows one.
    private static let playbackScopeWithEveryChoice = PlaybackScope(
        speech: PlaybackChoices(voiceID: "voice", speed: 275, pitch: 1.2),
        audio: PlaybackChoices(voiceID: "voice", speed: 1.5, pitch: 0.9)
    )

    /// The choice to keep the reading list's books on this Mac (November 13,
    /// 2026): this Mac's own file, "Keep Reading List Books.json" beside
    /// Kept Books.json, holding one key. It is never in library.json, which
    /// every Mac reads, so another Mac decides for itself, and a file without
    /// it reads as on.
    @MainActor
    func testTheKeepChoiceFileIsNamedAndShapedAsBefore() throws {
        XCTAssertEqual(
            MachineLocalPaths.keepReadingListBooks.lastPathComponent,
            "Keep Reading List Books.json",
            Self.because("the keep choice's file", "an older TextMouth no longer finds it, and the choice reads as on")
        )
        XCTAssertEqual(
            MachineLocalPaths.keepReadingListBooks.deletingLastPathComponent(),
            MachineLocalPaths.keptBooks.deletingLastPathComponent(),
            Self.because("the keep choice's folder", "it stops being beside Kept Books.json, this Mac's own")
        )
        let file = try makeSandboxDirectory("Keep Choice Keys").appendingPathComponent("Keep Reading List Books.json")
        KeptBooks(file: nil, settingFile: file).setKeepsReadingListBooks(false)
        let written = try Self.object(from: Data(contentsOf: file))
        XCTAssertEqual(
            Set(written.keys),
            ["keepsReadingListBooks"],
            Self.because("the keep choice's key", "the choice is lost and reads as on")
        )
        XCTAssertEqual(written["keepsReadingListBooks"] as? Bool, false)
    }

    // MARK: - File and Folder Names

    /// The names of the files and folders in the data directory and in
    /// each package, besides those pinned elsewhere (see the class).
    func testTheFilesAndFoldersTextMouthKeepsAreNamedAsBefore() {
        let why = "an older TextMouth no longer finds it"
        // The data directory.
        XCTAssertEqual(
            TextMouthPaths.dataDirectoryName,
            ".TextMouth", // lint-ok: a name compared with a literal; no path is built, read, or written
            Self.because("the data directory's name", why)
        )
        XCTAssertEqual(TextMouthPaths.libraryFolderName, "Library", Self.because("the Library folder's name", why))
        XCTAssertEqual(TextMouthPaths.logsFolderName, "Logs", Self.because("the Logs folder's name", why))
        XCTAssertEqual(FeedPaths.recordsFolderName, "Feeds", Self.because("the Feeds folder's name", why))
        XCTAssertEqual(
            [
                TextMouthPaths.configFile, TextMouthPaths.libraryIndexFile, TextMouthPaths.readingCheckpointsFile,
                TextMouthPaths.substitutionsFile, TextMouthPaths.readingStatsFile,
            ].map(\.lastPathComponent),
            ["config.json", "library.json", "reading-checkpoints.json", "substitutions.json", "reading_stats.json"],
            Self.because("a file in the data directory", why)
        )
        XCTAssertEqual(
            AudioFilterPresetLibrary.fileName,
            "audio-filters.json",
            Self.because("the audio filters' file", why)
        )
        XCTAssertEqual(FeedPaths.indexFileName, "library.json", Self.because("a feed's index file", why))
        // A package.
        XCTAssertEqual(
            TextMouthPaths.contentIndexFileName,
            "contentIndex.json",
            Self.because("the content index's file", why)
        )
        XCTAssertEqual(
            TextMouthPaths.removedFromLibraryMarkerName,
            "removedFromLibrary.json",
            Self.because("the removed-from-library marker", why)
        )
        XCTAssertEqual(
            TextMouthPaths.transcriptFileName,
            "transcript.json",
            Self.because("the transcript's file", why)
        )
        XCTAssertEqual(
            TextMouthPaths.transcriptBeforeCleanupFileName,
            "transcript.json.before-cleanup",
            Self.because("the transcript's copy from before a cleanup", why)
        )
        XCTAssertEqual(TextMouthPaths.keptTextCopyMarker, ".edited-", Self.because("a kept copy of edited text", why))
        XCTAssertEqual(BookOrigin.fileName, "origin.json", Self.because("a package's origin record", why))
        XCTAssertEqual(
            BookOrigin.originalTakeFileName,
            "original-take.caf",
            Self.because("a recording's original take", why)
        )
        XCTAssertEqual(AudioEditPackage.folderName, "audioEdits", Self.because("the audio edit folder", why))
        XCTAssertEqual(
            AudioEditPackage.historyFileName,
            "edits.json",
            Self.because("the audio edit history's file", why)
        )
        XCTAssertEqual(
            AudioEditPackage.originalsFolderName,
            "originals",
            Self.because("the audio edit originals' folder", why)
        )
        XCTAssertEqual(
            AudioEditPackage.takesFolderName,
            "takes",
            Self.because("the audio edit takes' folder", why)
        )
        // The copy of the text a rebuild keeps on this Mac, and the reading
        // texts kept on it.
        XCTAssertEqual(PlaceSnapshot.textFileName, "content.md", Self.because("a place snapshot's text file", why))
        XCTAssertEqual(PlaceSnapshot.recordFileName, "places.json", Self.because("a place snapshot's record", why))
        // What a re-read keeps on this device until its record is written: a
        // journal an update could no longer read would leave a stopped
        // re-read's book half read.
        XCTAssertEqual(RereadJournal.recordFileName, "reread.json", Self.because("a re-read journal's record", why))
        XCTAssertEqual(
            ReadingTextCache.fileExtension,
            "readingtext",
            Self.because("a reading text file's extension", why)
        )
    }

    // MARK: - Versions

    /// The version that stores printed page breaks on audio chapters.
    func testTheContentIndexVersion() {
        XCTAssertEqual(
            BookContentIndex.currentVersion,
            "1.1.0",
            Self.because("the content index version", "a DAISY audiobook may need its pages read again")
        )
    }

    /// The note at pictures without a description (FR62), as content.md holds
    /// it: how many pictures it stands for, and the check that tells the words
    /// from an edit.
    func testTheNoteAtPicturesWithoutADescription() {
        let why = Self.because("the note at a picture without a description", "an older text's notes are read as the author's words")
        for (count, words, marker) in [
            (1, "Image, no description.", "<!-- picture: none 0000000000000001 71defd2e -->"),
            (2, "2 images, no descriptions.", "<!-- picture: none 0000000000000002 c0c7fd44 -->"),
        ] {
            XCTAssertEqual(PictureWording.noDescription(ofPictures: count), words, why)
            XCTAssertEqual(MarkdownPictureMarker.undescribed(count: count, text: words).markdown, marker, why)
            XCTAssertEqual(MarkdownPictureMarker.decode(marker)?.undescribedCount, count, why)
        }
    }

    /// Each page reader's version: the formats with pages, and that no
    /// other format has one.
    func testThePageReaderVersions() {
        // Pictures of pages and comic book archives (FMT34) have their pages from their first reading.
        let withPages = [
            "epub", "html", "pdf", "docx", "daisy", "rtf", "rtfd", "doc", "odt", "wordml", "braille", "txt", "kfx", "mobi",
            "picture", "comic",
            // A slide deck's slides are its pages from its first reading (FMT33, FMT36).
            "slides",
            // A Keynote presentation's slides are its pages, from its first reading.
            "iworkKeynote",
            // Pages and Numbers documents and sheets have no pages; their version only has them read again.
            "iworkPages", "iworkNumbers", "spreadsheet",
            // Markdown gains its first stamp for the reading of footnotes (FMT66).
            "markdown",
        ]
        let forces = "every book of that format is read again at the next launch (V05, V07)"
        var versions: [String: String] = [:]
        var withoutPages: Set<String> = []
        for format in BookFormat.allCases {
            if let version = PageReaderVersions.current(for: format) {
                versions[format.rawValue] = version
            } else {
                withoutPages.insert(format.rawValue)
            }
        }
        // EPUB and HTML were at 1.0.1 from October 24, 2026: their converter
        // left a page-break element's number out of the label of a heading
        // that holds one, which changed those books' reading text. On
        // November 4, 2026 they went to 1.0.2, where a label of only the
        // word "Page" names no page and an EPUB page list that labels none
        // of its pages is passed over, and then to 1.0.3, where a label's
        // leading "Page" is taken off; both changed those books' pages, and
        // their text where a page-break element holds its page's number.
        // Since December 21, 2026 a picture alone in a table cell read with
        // commas stays in the text (B171): EPUB is at 1.0.4, HTML at 1.0.6,
        // and Kindle at 1.1.3, for books with such tables. DAISY is at 1.0.2
        // for that, for the words, pictures, links, and producer's notes of
        // DAISY 3 (B194, B201, B207), and for the line breaks and the numbers
        // of sentences of DAISY 2.02 (B201). Since December 24, 2026 a picture
        // above its caption leaves its row whole (B195): each of the four went
        // one version on, for books whose text has a row that ends at one, or
        // a picture that doesn't say that it has no description (FR62, FU116).
        XCTAssertEqual(
            versions,
            Dictionary(uniqueKeysWithValues: withPages.map { name -> (String, String) in
                // Rich text and Word 97-2003 went to TextMouth's own readers (FMT47) at 1.1.0;
                // rich text is at 1.2.0 (deleted text, a number in a cell, notes), DOCX at
                // 1.1.0 (hidden text, text boxes once, notes), 1.2.0 (hidden text of
                // table styles and document defaults), 1.3.0 (symbols by font), and 1.4.0 (a
                // line break stays one, December 22, 2026, B159), and Word 6 to Word 2003 at 1.3.0
                // (1.2.0: hidden text, piece formatting, list numbers, and text boxes; 1.3.0:
                // Word 6 and Word 95). OpenDocument text and Word 2003 XML went to TextMouth's
                // own readers at 1.1.0; Word 2003 XML is at 1.2.0 (a row marked hidden hides
                // nothing of its own) and 1.3.0 (symbols by font). Pictures by their descriptions (DR35)
                // and table styles' symbol fonts (DR20) took rich text to 1.3.0, DOCX to 1.5.0, and Word 6
                // to Word 2003 and Word 2003 XML to 1.4.0; the same mark for OpenDocument text and
                // slide decks (B257) took them to 1.2.0 and 1.1.0.
                // A rich text package's attachments (DR17) took .rtfd to 1.4.0. Links, tables, and lists'
                // numbers as a Word document's (FR125) took rich text to 1.4.0 and 1.5.0, OpenDocument text to 1.3.0.
                // The space at the ends of a link's words (B344) took DOCX to 1.6.0, for books whose text lacks it.
                // The next steps keep styled list labels and local digits (FU127), strip translated Office notes
                // from picture descriptions (FU118), join Chinese and Japanese lines (FU96) and check the first
                // HTML article finder's work (FU36). PageReaderVersions.changeToldByText limits each rereading.
                // FR83 checks Office and web book sources once for OMML or MathML.
                // B378 raises .doc to 1.4.2 for books whose stored text holds a numbered list.
                // B482 raises EPUB for books that name a text for a picture in their reading order. FU148's
                // step for words no longer read joins it, and raises HTML, Kindle books and DAISY.
                // B459 checks Word's part names. B456 checks for hidden groups in sheets.
                let raised = [
                    "epub": "1.0.8", "html": "1.0.10", "rtf": "1.4.1", "rtfd": "1.5.1", "doc": "1.4.2",
                    "docx": "1.6.3", "odt": "1.3.3", "wordml": "1.4.1", "slides": "1.1.2",
                    // Plain text went to 1.0.1 with the text decoder's steps for unmarked Unicode, and to
                    // 1.1.0 (December 22, 2026) when a line in a script without capitals stopped being a
                    // heading (B198) and a text with a paragraph on each line got its paragraphs (B210).
                    // 1.1.1 recognizes numbered Chinese, Japanese and Korean chapter lines (FU96).
                    "txt": "1.1.1",
                    // DAISY was at 1.0.1: a page with no words is labelled by its place in the
                    // whole book, not in its DTBook file. At 1.0.5 a DAISY
                    // 2.02 block keeps its words whole across tags (B365).
                    "daisy": "1.0.7",
                    // Braille reached 1.1.2 on November 23, 2026: a running head that
                    // repeats on three or more pages is left out of the text (one
                    // that differs only by a part number counts as the same), a
                    // Roman-numeral print page change line too, a centered
                    // Chapter row that runs into an indented row is a heading,
                    // and a stray long line on up to one page in twenty does not
                    // widen the page (FMT56). At 1.2.0 (November 30, 2026) the
                    // page numbers are read where each layout puts them: on
                    // line 1 in a book that shows no print page, Roman
                    // numerals included, and implied where left off (B25). At
                    // 1.3.0 (December 21, 2026) divided words are whole (DR07),
                    // lists are lists (DR08), EBAE's numbers keep their digits
                    // (B147), and British books are read with EBAE's table
                    // (B155). At 1.4.0 (December 24, 2026) divided words in
                    // doubt keep no space (FU85), lines continued by a sign,
                    // contents pages, and paragraphs set in are whole (FU88),
                    // and more of UEB's and EBAE's signs are read right
                    // (B219, B226, FU99). 1.3.0 shipped in 0.6.11 and 0.6.12,
                    // so 0.6.13 reads each braille book again once. At 1.5.0
                    // (December 25, 2026) raised and lowered numbers, British
                    // signs of arithmetic, and more words are read right
                    // (B276, B277, B282); 1.4.0 shipped in 0.6.13, so 0.6.14
                    // reads each braille book again once more. At 1.5.1
                    // contracted Hungarian reads "kicsi" as written (B317), and
                    // contracted American and British "vitamin C--that" (B338);
                    // only a book in one of those three tables is read again.
                    // 1.6.0 also keeps print names on braille pages (FR68). At 1.6.1 a
                    // blank row at a page's foot cuts no sentence, and a PEF's page
                    // numbers are found where its lines end before its page does.
                    // 1.6.1 shipped in 0.6.21. At 1.6.2 a left margin is no indent, and
                    // marks before signs and words in Italian are read as written (FU146).
                    "braille": "1.6.2",
                    // B73 rebuilds Kindle text changed by a page file. At 1.1.2 such a
                    // page begins at its word in Chinese, Japanese, and Thai too (B81).
                    "mobi": "1.1.7", "kfx": "1.0.1",
                    // Pictures of pages and comics are read again once at 1.1.0, for the lines whose
                    // letters touch (B56) and for a comic's words in the story's order (DR14).
                    "picture": "1.1.0", "comic": "1.1.0",
                    // 1.1.0 offers better recognition as a scan opens (FU98).
                    // 1.1.1 only replaces changed, wholly printed readings (T10).
                    "pdf": "1.1.1",
                    // A Keynote presentation's headings say their slides' numbers, as a deck's do (FR63).
                    "iworkKeynote": "1.1.1",
                    // Pictures marked as pictures (B258), and numbers with every digit (FU16).
                    "iworkPages": "1.1.1", "iworkNumbers": "1.1.1",
                    // 1.1.2 skips hidden OpenDocument groups (B456).
                    "spreadsheet": "1.1.2",
                ]
                return (name, raised[name] ?? "1.0.0")
            }),
            Self.because("a page reader's version, or the formats with pages", forces)
        )
        XCTAssertEqual(
            withoutPages,
            // A delimited text (FMT15) has rows, each cell as it is written.
            ["webarchive", "ssml", "audio", "csv", "webVTT", "subRip", "lrc", "ttml", "fictionBook", "email"],
            Self.because("the formats without pages", forces)
        )
    }

    /// The layout versions of the reading-text cache and of the other files
    /// a newer TextMouth could write, and an older one would refuse or
    /// ignore.
    func testTheLayoutVersions() {
        // 4 since a braille page can carry its print name (FR68), 5 since a
        // chapter says where its tables' columns are named (FR25), 6 for equation marks (FR129). An old
        // reading text is parsed from content.md again once.
        XCTAssertEqual(
            ReadingTextCache.formatVersion,
            6,
            Self.because("the reading-text cache's layout version", "this Mac's kept reading texts are dropped")
        )
        let forces = "an older TextMouth refuses or ignores what a newer one wrote"
        XCTAssertEqual(Transcript.currentVersion, 1, Self.because("the transcript's layout version", forces))
        XCTAssertEqual(FeedIndex.currentFormatVersion, 1, Self.because("the feed index's layout version", forces))
        XCTAssertEqual(FeedRecord.currentFormatVersion, 1, Self.because("the feed record's layout version", forces))
        XCTAssertEqual(TextAnchor.currentVersion, 1, Self.because("the text anchor's version", forces))
        XCTAssertEqual(AudioEditHistory.currentVersion, 1, Self.because("the audio edit list's layout version", forces))
        // Only while a save isn't finished, so that an older TextMouth makes
        // no edit twice in the audio that has it (B260).
        XCTAssertEqual(AudioEditHistory.unfinishedSaveVersion, 2, Self.because("the layout version of an unfinished save", forces))
        XCTAssertEqual(
            TranscriptCleanupRuleSet.currentFormat,
            1,
            Self.because("the cleanup rules' layout version", forces)
        )
    }

    // MARK: - Fixtures

    /// The one date every fixture uses, to the second.
    private static let date = Date(timeIntervalSince1970: 1_700_000_000)

    /// How bookInfo.json is written (`BookInfo`'s own encoder is private).
    private static var recordEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// The top-level object of `data`, a JSON document.
    private static func object(from data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The names of `value`'s stored properties. A mirror shows the storage
    /// of a property wrapper as "_name" (`BookMetadata.textEncoding`), while
    /// the property, and its key in the file, are "name". A `Book` holds its
    /// fields in a box, so its mirror is the box's (`Book.reflectedFields`).
    /// `unknownKeys` is left out: it is where a row, a record, and
    /// config.json hold the keys a later TextMouth added (V04), which are
    /// written beside the fields and never under a key of that name
    /// (`UnknownKeysTests` pins that).
    private static func propertyNames(of value: Any) -> Set<String> {
        let mirror = (value as? Book)?.reflectedFields ?? Mirror(reflecting: value)
        return Set(mirror.children.compactMap(\.label).map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 })
            .subtracting(["unknownKeys"])
    }

    /// A config with every optional setting set, so each one is a key.
    private static func configWithEverySettingSet() -> ConfigService.AppConfig {
        var config = ConfigService.AppConfig()
        config.headingPauseSeconds = 1.75
        config.showBookmarkInPlaybackControls = true
        config.showSpeedInPlaybackControls = true
        config.showExportInReaderToolbar = true
        config.includeSpeedWithTimes = true
        config.showsPageInReader = true
        config.saysPageInWhereAmI = true
        config.usesPrintPageNumbers = true
        config.highlightsEachWord = true
        config.playsFromVoiceOverPlace = true
        config.asksBeforeOpeningWebLinks = true
        config.usesBookStyle = true
        config.soundEffectsEnabled = true
        config.soundEffectsVolume = 0.5
        config.substitutionsEnabled = true
        config.repeatedSymbolThreshold = 5
        config.repeatedSymbolSet = "*-="
        config.recordingAnnouncesLevel = true
        config.recordingLevelAnnouncementSeconds = 10
        config.recordingOriginalDays = 30
        config.useInstalledFFmpeg = true
        config.audioEditorPreviewsFilters = true
        config.audioEditorPlaysAfterMoves = true
        config.shortcutDoublePressSeconds = 0.5
        config.feedRefreshAtLaunch = true
        config.feedRefreshIntervalHours = 6
        config.feedNewestCount = 3
        config.feedDeleteDownloadsDaysAfterPlayed = 7
        config.feedRefreshAlert = true
        config.feedNotifications = true
        config.offerTranscriptionAfterImport = true
        config.pictureDescriptionInstructions = "Keep it short."
        config.namesSpreadsheetColumns = true
        config.keepsSealedText = false
        config.readsHeadersAndFooters = true
        config.readsDocumentComments = true
        config.readsSlideNumbers = false
        config.showsNarratorInLibraryRows = true
        config.libraryViews = LibraryViewDefinitionList.shipped.fileEntries
        return config
    }

    /// A book with every field set, its feed link included.
    private static func bookWithEveryFieldSet() -> Book {
        let anchor = TextAnchor(before: "before", after: "after", fraction: 0.5, measuredIn: "3.0.7/1.0.0")
        let skipped = SkippedHeading(
            level: 2, label: "Heading", chapterIndex: 1, characterOffset: 7, anchor: anchor, includesSubheadings: true, length: 40
        )
        let waiting = SkippedHeading(level: 3, label: "Waiting", chapterIndex: 2, characterOffset: 9, anchor: anchor)
        let fingerprint = FileFingerprint(
            stamp: FileStamp(byteCount: 1_000, modificationTimeNanoseconds: 1_000_000_007),
            digest: "digest"
        )
        return Book(
            id: UUID(),
            title: "Title",
            author: "Author",
            format: .epub,
            filePath: "/library/book.epub",
            md5Hash: "hash",
            audioImportHash: "import",
            folderPath: "Folder",
            dateAdded: date,
            lastOpened: date.addingTimeInterval(1),
            readingPosition: ReadingPosition(
                chapterIndex: 3, headingIndex: 1, characterOffset: 30, globalCharacterOffset: 300, anchor: anchor
            ),
            bookmarks: [
                Bookmark(number: 1, chapterIndex: 1, characterOffset: 5, label: "Mark", dateCreated: date, anchor: anchor)
            ],
            totalWordCount: 100,
            totalCharacterCount: 500,
            tmbDirectoryName: "Package.tmb",
            sourceFilePath: "/sources/book.epub",
            lastPlaybackStarted: date.addingTimeInterval(2),
            lastPlaybackStopped: date.addingTimeInterval(3),
            localVoiceID: "voice",
            localWPM: 200,
            localPitch: 1.1,
            localHeadingPause: 1.25,
            skippedHeadingIDs: [skipped.id],
            skippedHeadings: [skipped],
            waitingSkippedHeadings: [waiting],
            localEndOfBookBehavior: "behavior",
            localSkipForwardUnit: "forward",
            localSkipBackwardUnit: "backward",
            formattedTextScope: "page",
            manualSortOrder: 4,
            audioDuration: 60,
            audioAlbum: "Album",
            audioGenre: "Genre",
            audioYear: "2000",
            epubPublisher: "Publisher",
            epubPublicationDate: "Published",
            epubISBN: "ISBN",
            epubLanguage: "en",
            epubIdentifier: "identifier",
            epubVersion: "3.0",
            cacheFormatVersion: "cache",
            contentIndexVersion: "index",
            textCacheFingerprint: TextCacheFingerprint(source: fingerprint, cache: fingerprint),
            editedText: EditedText(cacheDigest: "cache", takenAt: date.addingTimeInterval(4)),
            pageReaderVersion: "pages",
            metadataReaderVersion: "reader",
            handEdits: Book.HandEdits(fields: [.title], sinceImport: true),
            details: BookDetails(NamedDetails(series: "Series", number: "2", narrators: ["Narrator"])),
            feedLink: FeedBookLink(feedID: UUID(), itemID: "item"),
            brailleTable: "table.ctb",
            brailleTableVersion: "liblouis",
            brailleFileCode: "ascii-eurobraille",
            textEncoding: "windows-1251",
            textEncodingSource: .chosen,
            brailleTableOrigin: .guessed,
            htmlReading: .article,
            tableReading: .commas,
            marginReading: .both,
            webSource: WebSource(address: URL(fileURLWithPath: "/Users/reader/web/book.html"))
        )
    }

    // MARK: - The sync folder's files (FR43)

    /// The voice, speed, and pitch a place has of its own (FR23) sync under
    /// these keys, one for each kind of playback, with the choices under their
    /// saved names. A TextMouth older than the keys leaves them out.
    func testAPlacesOwnPlaybackSyncsUnderExactlyTheseKeys() throws {
        let id = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000007"))
        let texts = [PlaybackPlace.feed(id), .folder(id), .readingList].flatMap { place in
            PlaybackKind.allCases.map { SyncPlaybackValues.key(of: place, for: $0).text }
        }
        let why = Self.because("the sync key of a place's own voice, speed, and pitch", "the other devices never hear of a change")
        XCTAssertEqual(texts, [
            "feed/00000000-0000-0000-0000-000000000007/speechPlayback", "feed/00000000-0000-0000-0000-000000000007/audioPlayback",
            "folder/00000000-0000-0000-0000-000000000007/speechPlayback", "folder/00000000-0000-0000-0000-000000000007/audioPlayback",
            "readingListOption/speechPlayback", "readingListOption/audioPlayback",
        ], why)
        for text in texts {
            XCTAssertEqual(SyncKey(text: text)?.text, text, why)
            XCTAssertEqual(SyncKey(text: text).flatMap(SyncPlaybackValues.kind(of:)), text.hasSuffix("audioPlayback") ? .audio : .speech, why)
        }
        let scope = PlaybackScope(speech: PlaybackChoices(voiceID: "voice", speed: 300, pitch: 1.2))
        XCTAssertEqual(
            SyncPlaybackValues.value(of: .speech, in: scope),
            .object(["voiceID": .string("voice"), "speed": .integer(300), "pitch": .number(1.2)]), why
        )
    }

    /// A rule (FR117) syncs under an ID made from what it does, the same in
    /// every version of TextMouth, with its fields under the names its file
    /// has, and its list's order and edition under keys of their own.
    func testARuleSyncsUnderExactlyThisKeyAndValue() throws {
        let why = Self.because("a rule's sync key or value", "two versions of TextMouth take one rule for two")
        let rule = SubstitutionRule(name: "Town", pattern: "Bree", replacement: "Bray", caseSensitive: true, wholeWord: true)
        let text = SyncRules(text: TextSubstitutionService.defaultRules + [rule]).values
        XCTAssertEqual(Set(text.keys.map(\.text)), ["rule/text/a2fcc7e722c439b04c2a328f43d63d37", "ruleOrder/text"], why)
        XCTAssertEqual(text[.rule(.text, id: "a2fcc7e722c439b04c2a328f43d63d37")], .object(["rule": .object([
            "name": .string("Town"), "pattern": .string("Bree"), "replacement": .string("Bray"), "isRegex": .bool(false),
            "isEnabled": .bool(true), "caseSensitive": .bool(true), "wholeWord": .bool(true),
        ])]), why)

        let copy = #"{"version": 2, "date": "2026-12-21", "rules": [{"pattern": "Froddo", "replacement": "Frodo"}]}"#
        let cleanup = try XCTUnwrap(SyncRules(cleanup: Data(copy.utf8))).values
        let id = "2a2a891e8b480b8a1a95ba0a5a5d6549"
        XCTAssertEqual(cleanup, [
            .rule(.cleanup, id: id): .object(["rule": .object([
                "pattern": .string("Froddo"), "replacement": .string("Frodo"), "wholeWord": .bool(true),
            ])]),
            .ruleOrder(.cleanup): .array([.string(id)]),
            .ruleEdition(.cleanup): .object(["version": .integer(2), "date": .string("2026-12-21")]),
        ], why)
        XCTAssertEqual(
            Set(cleanup.keys.map(\.text)), ["rule/cleanup/\(id)", "ruleOrder/cleanup", "ruleEdition/cleanup"], why
        )
    }

    /// Each file of a sync folder holds exactly these keys, and a sync key is
    /// written as its one line of text: a later key or a renamed one is read as
    /// none by the TextMouth that made the file (section 3 of the build plan).
    func testSyncFilesHoldExactlyTheseKeys() throws {
        let entry = SyncEntry(
            key: .bookmark(book: UUID(), id: UUID()), value: .null,
            stamp: SyncStamp(wall: 1, counter: 2, device: "d"), byHand: false
        )
        let change = SyncChangeFile(formatVersion: 1, deviceID: "d", incarnation: UUID(), seq: 1, kind: .changes, count: 1, entries: [entry])
        let changeKeys = try Self.object(from: SyncFormats.encode(change))
        XCTAssertEqual(
            Set(changeKeys.keys), ["formatVersion", "deviceID", "incarnation", "seq", "kind", "count", "entries"],
            Self.because("a sync change file's key", "a device reads another's change file by these names")
        )
        let entries = try XCTUnwrap(changeKeys["entries"] as? [[String: Any]])
        let first = try XCTUnwrap(entries.first)
        XCTAssertEqual(Set(first.keys), ["key", "value", "stamp", "byHand"])
        XCTAssertEqual((first["key"] as? String)?.hasPrefix("bookmark/"), true)
        let stamp = try XCTUnwrap(first["stamp"] as? [String: Any])
        XCTAssertEqual(
            Set(stamp.keys), ["wall", "counter", "device"],
            Self.because("a sync stamp's key", "stamps of the two versions no longer order the same")
        )

        let store = SyncStoreFile(formatVersion: 1, storeID: UUID(), created: Date(), createdBy: "Mac", createdByVersion: "1")
        XCTAssertEqual(
            Set(try Self.object(from: SyncFormats.encode(store)).keys),
            ["formatVersion", "storeID", "created", "createdBy", "createdByVersion"]
        )
        let device = SyncDeviceFile(formatVersion: 1, deviceID: "d", name: "n", platform: "mac", appVersion: "1", lastSeq: 1, updated: Date())
        XCTAssertEqual(
            Set(try Self.object(from: SyncFormats.encode(device)).keys),
            ["formatVersion", "deviceID", "name", "platform", "appVersion", "lastSeq", "updated"]
        )
        let manifest = StoreManifest(
            formatVersion: 1, bookID: UUID(), files: [StoreManifest.File(path: "a", sha256: "b", blob: "c", role: "content", size: 1)]
        )
        let manifestKeys = try Self.object(from: SyncFormats.encode(manifest))
        XCTAssertEqual(Set(manifestKeys.keys), ["formatVersion", "bookID", "files"])
        // 0.6.10 and earlier wrote no more, and pass over this one (B161).
        var saying = manifest
        saying.madeFrom = [StoreManifest.beginning]
        let sayingKeys = try Self.object(from: SyncFormats.encode(saying))
        XCTAssertEqual(Set(sayingKeys.keys), ["formatVersion", "bookID", "files", "madeFrom"])
        XCTAssertEqual(sayingKeys["madeFrom"] as? [String], ["beginning"])
        // 0.6.12 and earlier pass over this one, which only a version has that was made without another's file (FU104).
        var without = saying
        without.madeWithout = ["l"]
        XCTAssertEqual(
            Set(try Self.object(from: SyncFormats.encode(without)).keys), ["formatVersion", "bookID", "files", "madeFrom", "madeWithout"]
        )
        // 0.6.11 and earlier pass over this one, which only a version with several files of the book's own has (B237).
        saying.opens = "a"
        XCTAssertEqual(Set(try Self.object(from: SyncFormats.encode(saying)).keys), ["formatVersion", "bookID", "files", "madeFrom", "opens"])
        let manifestFile = try XCTUnwrap((manifestKeys["files"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(manifestFile.keys), ["path", "sha256", "blob", "role", "size"])
        let pointer = StorePointer(
            formatVersion: 1, storeID: UUID(), bookID: UUID(), manifest: "m", uploaded: "m",
            files: [StorePointer.File(path: "a", sha256: "b", size: 1, modified: 2, onThisDevice: true)]
        )
        let pointerKeys = try Self.object(from: SyncFormats.encode(pointer))
        XCTAssertEqual(Set(pointerKeys.keys), ["formatVersion", "storeID", "bookID", "manifest", "uploaded", "files"])
        var made = pointer
        made.madeFrom = ["l"]
        made.madeHere = true
        made.notesDeletions = true
        XCTAssertEqual(
            Set(try Self.object(from: SyncFormats.encode(made)).keys),
            ["formatVersion", "storeID", "bookID", "manifest", "uploaded", "files", "madeFrom", "madeHere", "notesDeletions"]
        )
        var setAside = pointer
        setAside.madeWithout = ["l"]
        XCTAssertEqual(Set(try Self.object(from: SyncFormats.encode(setAside)).keys).subtracting(pointerKeys.keys), ["madeWithout"])
        // Only a carried correction names earlier versions of that file alone. Older apps pass over it (B366).
        var combined = manifest, holding = pointer
        let path = TextMouthPaths.transcriptFileName
        combined.carriedFrom = [path: .init(sha256: "b", versions: ["l"])]
        holding.carriedFrom = combined.carriedFrom
        for (data, usual) in [(try SyncFormats.encode(combined), manifestKeys), (try SyncFormats.encode(holding), pointerKeys)] {
            let encoded = try Self.object(from: data)
            XCTAssertEqual(Set(encoded.keys), Set(usual.keys).union(["carriedFrom"]))
            let files = try XCTUnwrap(encoded["carriedFrom"] as? [String: [String: Any]])
            let entry = try XCTUnwrap(files[path])
            XCTAssertEqual(Set(entry.keys), ["sha256", "versions"])
            XCTAssertEqual(entry["sha256"] as? String, "b")
            XCTAssertEqual(entry["versions"] as? [String], ["l"])
        }
        // Only while a step is under way that a stop can leave half done. 0.6.11 and earlier pass over them (B236).
        var underWay = pointer
        underWay.recording = StorePointer.Recording(manifest: "n", isReplaced: true)
        underWay.arriving = StorePointer.Arrival(files: pointer.files, keptBothFiles: true, landed: ["edition.txt"])
        let underWayKeys = try Self.object(from: SyncFormats.encode(underWay))
        XCTAssertEqual(Set(underWayKeys.keys).subtracting(pointerKeys.keys), ["recording", "arriving"])
        XCTAssertEqual(Set(try XCTUnwrap(underWayKeys["recording"] as? [String: Any]).keys), ["manifest", "isReplaced"])
        XCTAssertEqual(Set(try XCTUnwrap(underWayKeys["arriving"] as? [String: Any]).keys), ["files", "keptBothFiles", "landed"])
        // Only where a book has two names that differ only in capitals. 0.6.11 and earlier pass over it (B176).
        var beside = pointer
        beside.unheld = manifest.files
        XCTAssertEqual(Set(try Self.object(from: SyncFormats.encode(beside)).keys).subtracting(pointerKeys.keys), ["unheld"])
        let pointerFile = try XCTUnwrap((pointerKeys["files"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(pointerFile.keys), ["path", "sha256", "size", "modified", "onThisDevice"])
    }
}
