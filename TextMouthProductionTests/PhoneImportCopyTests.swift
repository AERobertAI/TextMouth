import os
import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// `PhoneImportCopyPlan`, `PhoneImportStallWatch`, `PhoneImportCopyItem`, and
/// `PhoneImportCopyRun`: the iPhone's coordinated copy, run here on the Mac
/// over real files in the test's sandbox, through a real `NSFileCoordinator`.
/// Nothing here is in iCloud, so no download is ever waited on, and every wait
/// has a limit.
@MainActor
final class PhoneImportCopyTests: XCTestCase {

    // MARK: - The Plan

    /// Simulate a disk that distinguishes case even on the simulator's
    /// usual Mac volume. Every spelling of an earlier format wins.
    func testEveryCaptionExtensionCanKeepMixedCapitalsInAnArchive() {
        let folder = URL(fileURLWithPath: "/Users/reader/Tracks", isDirectory: true)
        let pairing = TranscriptPairing.inFolder(folder, reportUnmatched: true)
        for (ending, format) in [("Vtt", TimedTextFormat.webVTT), ("sRt", .subRip), ("TtmL", .ttml),
                                 ("DfXp", .ttml), ("iTT", .ttml), ("LrC", .lrc)] {
            let caption = "Talk.1." + ending
            let found = pairing.foundFile(forTrack: "Disc 2/Talk.1.wav") { url in
                let name = url.lastPathComponent
                if name == caption || (format == .webVTT && name == "Talk.1.srt") { return name }
                return nil
            }
            XCTAssertEqual(found?.name, "Disc 2/" + caption)
            XCTAssertEqual(found?.format, format)
        }
    }

    /// A disk can hold two names that a case-insensitive lookup would
    /// take for one. The order the folder lists them in decides nothing.
    func testAnArchivedCompanionNeedsOneMatchUnlessTheStemIsExact() {
        let folder = URL(fileURLWithPath: "/Users/reader/Books", isDirectory: true)
        let cases: [(owner: String, others: [String], wanted: String?)] = [
            ("Book.mobi", ["book.ApNx"], "book.ApNx"),
            ("Straße.azw3", ["STRASSE.apnx"], "STRASSE.apnx"),
            ("Book.mobi", ["book.apnx", "BOOK.azw3"], nil),
            ("Book.mobi", ["book.apnx", "BOOK.apnx"], nil),
            ("Book.mobi", ["book.apnx", "Book.ApNx", "BOOK.azw3"], "Book.ApNx"),
            ("Track.wv", ["TRACK.wVc", "Track.mp3"], "TRACK.wVc"),
            ("Track.wv", ["track.wvc", "track.wv"], nil),
            ("Track.wv", ["track.wvc", "TRACK.WvC"], nil),
            ("Track.wv", ["track.wvc", "Track.WvC"], "Track.WvC"),
        ]
        var random = SeededGenerator(state: 449)
        for example in cases {
            let audio = example.owner.hasSuffix(".wv")
            let owners = audio ? OwnAudioFormat.wavPack.fileExtensions : BookFormat.mobi.fileExtensions
            for _ in 0..<8 {
                let names = ([example.owner] + example.others).shuffled(using: &random)
                let found = CompanionFiles.file(
                    beside: folder.appendingPathComponent(example.owner, isDirectory: false),
                    withExtension: audio ? "wvc" : "apnx", ownerExtensions: owners, names: names
                ) { names.contains($0.lastPathComponent) }
                XCTAssertEqual(found?.lastPathComponent, example.wanted, "\(names)")
            }
        }
    }

    /// One loose pick can also name two different owners on the
    /// iPhone. The exact spelling wins whichever one was chosen first.
    /// Without it, leave the companion separate for the usual refusal.
    func testTwoSpellingsOfTheSourceDoNotShareACompanion() {
        for (ending, companion) in [("wv", "wvc"), ("mobi", "apnx"), ("mp3", "VtT"), ("wav", "sRt")] {
            for owners in [["Cue", "CUE"], ["CUE", "Cue"]] {
                let books = owners.map { $0 + "." + ending }
                let both = books + owners.reversed().map { $0 + "." + companion }
                XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: both), [0, 1, 1, 0], "\(both)")
                for name in ["Cue", "CUE", "cue"] {
                    let names = books + [name + "." + companion]
                    let expected = owners.firstIndex(of: name) ?? books.count
                    XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: names), [0, 1, expected], "\(names)")
                }
            }
        }
    }

    /// An iPhone's disk can hold a companion in the book's own capitals and
    /// another in different ones. The exact name goes with the book wherever
    /// it stands in the selection, and the other stays by itself.
    func testTheExactCompanionWinsInEveryOrderOfTheSelection() {
        let folder = URL(fileURLWithPath: "/Users/reader/Shelf", isDirectory: true)
        for (owner, exact, other) in [
            ("Book.azw3", "Book.apnx", "BOOK.apnx"), ("Book.azw3", "Book.sdr/Book.apnx", "BOOK.sdr/Book.apnx"),
            ("Talk.mp3", "Talk.vtt", "TALK.vtt"), ("Talk.wav", "Talk.srt", "talk.SRT"), ("Cue.wv", "Cue.wvc", "cue.wvc"),
        ] {
            for names in [
                [owner, exact, other], [owner, other, exact], [exact, owner, other],
                [exact, other, owner], [other, owner, exact], [other, exact, owner],
            ] {
                let files = names.map { folder.appendingPathComponent($0, isDirectory: false) }
                let folders = PhoneImportCopyPlan.folderSharing(forItemsNamed: files.map(\.lastPathComponent)) { files[safe: $0] }
                XCTAssertEqual(folders, names.map { names.firstIndex(of: $0 == exact ? owner : $0) ?? -1 }, "\(names)")
            }
        }
    }

    /// Two recordings can each have captions in more than one format.
    /// A third spelling can't choose one, even with a common parent.
    func testLooseCaptionsUseTheExactRecordingOrStaySeparate() {
        let names = ["Track.mp3", "TRACK.mp3", "TRACK.VtT", "Track.srt", "TRACK.Srt", "track.ItT"]
        let parent = URL(fileURLWithPath: "/Users/reader/Notes", isDirectory: true)
        let places = PhoneImportCopyPlan.copyPlaces(forItemsNamed: names) { index in
            guard names.indices.contains(index) else { return nil }
            return parent.appendingPathComponent(names[index], isDirectory: false)
        }
        XCTAssertEqual(places.map(\.folder), [0, 1, 1, 0, 1, 5])
        XCTAssertEqual(places.map(\.name), ["Track.mp3", "TRACK.mp3", "TRACK.vtt", "Track.srt", "TRACK.srt", "track.ItT"])
    }

    /// A found correction never accounts for another folder's copy on
    /// a disk that can hold both folders.
    func testChosenCompanionsKeepDistinctParentFolders() {
        let folder = URL(fileURLWithPath: "/Users/reader/Audio", isDirectory: true)
        let book = folder.appendingPathComponent("Disc/Track.wv", isDirectory: false)
        let companion = folder.appendingPathComponent("Disc/track.wvc", isDirectory: false)
        let other = folder.appendingPathComponent("disc/track.wvc", isDirectory: false)
        let remaining = CompanionFiles.droppingCompanionsChosenWithTheirFiles(
            [book, other, companion], isCompanion: { $0.pathExtension == "wvc" }, companionOf: { _ in companion }
        )
        XCTAssertEqual(remaining, [book, other])
    }

    /// A ZIP preserves the spellings the user chose. The page map
    /// should reach both the book and the check for unclaimed files.
    func testAnArchivedKindlePageMapCanDifferByCase() throws {
        let pages = Data(KindlePageFileTests.pageFile(pageMap: "(1,a,17)", positions: [25]))
        let archive = try makeTemporaryZip(prefix: "FoldedPages", entries: [
            "Shelf/Book.mobi": Data(MOBIFixture().data()), "Shelf/book.ApNx": pages
        ])
        defer { try? FileManager.default.removeItem(at: archive) }
        let result = try FileImportService.importZip(from: archive)
        for book in result.books { addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) } }
        XCTAssertEqual(result.failures.map(\.fileName), [])
        XCTAssertFalse(result.lacksSound)
        let book = try XCTUnwrap(result.books.first)
        let kept = try XCTUnwrap(KindlePageFile.companion(of: book.bookFileURL))
        XCTAssertEqual(try Data(contentsOf: kept), pages)
        XCTAssertEqual(KindlePageFile.beside(book.bookFileURL)?.pages.map(\.label), ["17"])

        // A normally imported map is already under the name the old
        // reader expected. Revise only a package it could not read.
        var prior = book
        prior.pageReaderVersion = "1.1.6"
        XCTAssertTrue(PageReaderVersions.isOutdated(prior))
        let needsReading = try XCTUnwrap(PageReaderVersions.changeToldByText(of: prior))
        XCTAssertFalse(needsReading("The first receipt."))
        let alternate = kept.deletingLastPathComponent().appendingPathComponent("BOOK.ApNx")
        if !FileManager.default.fileExists(atPath: alternate.path) {
            try FileManager.default.moveItem(at: kept, to: alternate)
            XCTAssertTrue(needsReading("The first receipt."))
        }
    }

    /// Each item's scratch folder is its own, under `tmp/PhoneImport`.
    func testScratchFoldersAreUnderPhoneImport() {
        let temporary = URL(fileURLWithPath: "/private/var/mobile/tmp", isDirectory: true)
        let id = UUID()
        XCTAssertEqual(PhoneImportCopyPlan.scratchRoot(in: temporary).path, "/private/var/mobile/tmp/PhoneImport")
        XCTAssertEqual(
            PhoneImportCopyPlan.scratchFolder(in: temporary, id: id).path,
            "/private/var/mobile/tmp/PhoneImport/\(id.uuidString)"
        )
    }

    /// A Kindle book's page file picked with it shares the book's scratch
    /// folder, so the book's import finds it beside the book (DR13); every
    /// other item, a page file without its book among them, has its own.
    func testAPageFilePickedWithItsBookSharesItsFolder() {
        XCTAssertEqual(
            PhoneImportCopyPlan.folderSharing(
                forItemsNamed: ["harbour.APNX", "Notes.txt", "Harbour.mobi", "Other.apnx", "Harbour.azw3"]),
            [2, 1, 2, 3, 4]
        )
    }

    /// Two editions can have the same name in different folders. A page
    /// file in a third folder belongs to neither book, nor to nearby audio.
    func testKindlePageFilesStayWithTheirOwnEditions() {
        let files = ["Old/Quay.azw3", "New/quay.APNX", "Third/Quay.apnx", "New/Quay.mobi", "Old/Quay.apnx", "Third/Track.mp3"]
            .map { URL(fileURLWithPath: "/Users/reader/" + $0, isDirectory: false) }
        let places = PhoneImportCopyPlan.copyPlaces(forItemsNamed: files.map(\.lastPathComponent)) {
            files.indices.contains($0) ? files[$0] : nil
        }
        XCTAssertEqual(places.map(\.folder), [0, 3, 2, 3, 0, 5])
        XCTAssertEqual(places.map(\.name), ["Quay.azw3", "Quay.apnx", "Quay.apnx", "Quay.mobi", "Quay.apnx", "Track.mp3"])
    }

    /// Only the Kindle's own subsidiary folder stands for the book's
    /// parent. A similarly named file in an unrelated .sdr stays separate.
    func testPickedPageInKindleFolderIsCopiedBesideTheBook() {
        let files = ["Quay.azw3", "Other.sdr/Quay.apnx", "Quay.sdr/quay.APNX"]
            .map { URL(fileURLWithPath: "/Users/reader/" + $0, isDirectory: false) }
        let places = PhoneImportCopyPlan.copyPlaces(forItemsNamed: files.map(\.lastPathComponent)) {
            files.indices.contains($0) ? files[$0] : nil
        }
        XCTAssertEqual(places.map(\.folder), [0, 1, 0])
        XCTAssertEqual(places.map(\.name), ["Quay.azw3", "Quay.apnx", "Quay.apnx"])
    }

    /// The announcement and the books handed off for the restart record
    /// count a matched page file with its book, even before any download.
    func testPageFilesCountWithTheirBooksFromAnnouncementToHandOff() {
        let root = URL(fileURLWithPath: "/Users/reader", isDirectory: true)
        let book = root.appendingPathComponent("Quay.mobi")
        let file = root.appendingPathComponent("quay.APNX")
        let other = root.appendingPathComponent("Other.epub")
        XCTAssertEqual(PhoneImportWording.starting([file, book]), "Importing Quay")
        XCTAssertEqual(PhoneImportWording.starting([book, other, file]), "Importing 2 books")
        XCTAssertEqual(LibraryViewModel.bookSources([file, book]).books, [book])
        XCTAssertEqual(LibraryViewModel.bookSources([file, other]).books, [file, other])
    }

    /// A page file picked with its book is copied as the book's name with `.apnx`, whatever the
    /// case of its own name and extension, so the book's import finds it (FU53).
    func testAPageFileIsCopiedUnderItsBooksName() {
        XCTAssertEqual(
            copyNames(["harbour.APNX", "Harbour.azw3"]),
            ["Harbour.apnx", "Harbour.azw3"])
        XCTAssertEqual(
            copyNames(["Harbour.mobi", "Harbour.Apnx", "Notes.txt"]),
            ["Harbour.mobi", "Harbour.apnx", "Notes.txt"])
    }

    /// A page file picked without its book, or with a book of another name, keeps its name.
    func testAPageFileWithoutItsBookKeepsItsName() {
        XCTAssertEqual(
            copyNames(["Other.APNX", "Harbour.azw3"]),
            ["Other.APNX", "Harbour.azw3"])
    }

    /// Of two page files picked for one book the first shares the book's folder and takes its
    /// name; the other has a folder of its own and keeps its own name, as a page file picked
    /// without its book does, so neither copy meets the other, and the import refuses the second
    /// under the name it was picked by, as the Mac's does.
    func testASecondPageFileForOneBookHasAFolderOfItsOwnAndKeepsItsName() {
        let names = ["Harbour.apnx", "harbour.APNX", "Harbour.azw3"]
        XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: names), [2, 1, 2])
        XCTAssertEqual(copyNames(names), ["Harbour.apnx", "harbour.APNX", "Harbour.azw3"])
        let more = ["Harbour.azw3", "harbour.Apnx", "Notes.apnx", "HARBOUR.apnx"]
        XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: more), [0, 0, 2, 3])
        XCTAssertEqual(copyNames(more), ["Harbour.azw3", "Harbour.apnx", "Notes.apnx", "HARBOUR.apnx"])
    }

    /// A book picked twice under one name: the page file goes with the first, and is named for it;
    /// each book keeps its own name in its own folder.
    func testABookPickedTwiceGivesItsPageFileToTheFirst() {
        let names = ["Harbour.azw3", "Harbour.azw3", "harbour.APNX"]
        XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: names), [0, 1, 0])
        XCTAssertEqual(copyNames(names), ["Harbour.azw3", "Harbour.azw3", "Harbour.apnx"])
    }

    /// A page file is paired with its book as a disk that ignores case compares their names (case
    /// folding): a capital sigma and a final one, or SS and ß, lowercase to different letters but
    /// name one file on a Mac's disk, so the iPhone pairs them too and names the copy after the book.
    func testAPageFileIsPairedAsADiskThatIgnoresCaseComparesNames() {
        XCTAssertEqual(copyNames(["Οδος.azw3", "ΟΔΟΣ.APNX"]), ["Οδος.azw3", "Οδος.apnx"])
        XCTAssertEqual(copyNames(["STRASSE.mobi", "straße.apnx"]), ["STRASSE.mobi", "STRASSE.apnx"])
    }

    /// A name with more dots pairs by all of it but its last extension, and its page file's copy
    /// keeps every dot; a name that is all extension (`.apnx`) has no extension to Foundation, so
    /// it is neither a book nor a page file and keeps its own folder; an é written as one
    /// character pairs with one written as two.
    func testNamesWithMoreDotsWithNoStemOrInAnotherUnicodeForm() {
        XCTAssertEqual(copyNames(["Harbour.v2.azw3", "harbour.V2.APNX"]), ["Harbour.v2.azw3", "Harbour.v2.apnx"])
        XCTAssertEqual(copyNames(["Harbour.v2.azw3", "Harbour.v3.apnx"]), ["Harbour.v2.azw3", "Harbour.v3.apnx"])
        XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: [".azw3", ".apnx", "Harbour.azw3"]), [0, 1, 2])
        XCTAssertEqual(copyNames(["Caf\u{E9}.azw3", "CAFE\u{301}.apnx"]), ["Caf\u{E9}.azw3", "Caf\u{E9}.apnx"])
    }

    /// Room means twice the size free; an unknown amount is given the
    /// benefit of the doubt; the doubling never overflows.
    func testRoomIsTwiceTheSize() {
        XCTAssertEqual(PhoneImportCopyPlan.neededBytes(forSourceBytes: 1_000), 2_000)
        XCTAssertTrue(PhoneImportCopyPlan.hasRoom(availableBytes: 2_000, sourceBytes: 1_000))
        XCTAssertFalse(PhoneImportCopyPlan.hasRoom(availableBytes: 1_999, sourceBytes: 1_000))
        XCTAssertTrue(PhoneImportCopyPlan.hasRoom(availableBytes: nil, sourceBytes: 1_000))
        XCTAssertEqual(PhoneImportCopyPlan.neededBytes(forSourceBytes: .max), .max)
    }

    /// An iCloud placeholder stands for its real file; no other name does.
    func testPlaceholderNames() {
        XCTAssertEqual(PhoneImportCopyPlan.realFileName(ofPlaceholder: ".Dune.epub.icloud"), "Dune.epub")
        XCTAssertNil(PhoneImportCopyPlan.realFileName(ofPlaceholder: "Dune.epub"))
        XCTAssertNil(PhoneImportCopyPlan.realFileName(ofPlaceholder: ".icloud"))
        XCTAssertNil(PhoneImportCopyPlan.realFileName(ofPlaceholder: ".hidden"))
        XCTAssertNil(PhoneImportCopyPlan.realFileName(ofPlaceholder: "....icloud"))
    }

    /// A file inside a folder is told apart from the folder itself and from
    /// a folder whose name only begins the same.
    func testIsInside() {
        let inbox = URL(fileURLWithPath: "/tmp/Documents/Inbox", isDirectory: true)
        XCTAssertTrue(PhoneImportCopyPlan.isInside(URL(fileURLWithPath: "/tmp/Documents/Inbox/Dune.epub"), folder: inbox))
        XCTAssertFalse(PhoneImportCopyPlan.isInside(inbox, folder: inbox))
        XCTAssertFalse(PhoneImportCopyPlan.isInside(URL(fileURLWithPath: "/tmp/Documents/Inbox2/Dune.epub"), folder: inbox))
    }

    /// The root has children but is never one of its own children. A web
    /// address with the right path is still not a file in the Inbox.
    func testOnlyFilesStrictlyBelowTheFolderCount() throws {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        let web = try XCTUnwrap(URL(string: "https://example.invalid/Inbox/book.txt"))
        XCTAssertTrue(MaintenanceFileAccess.isItem(inbox, inside: root))
        XCTAssertTrue(PhoneImportCopyPlan.isInside(inbox, folder: root))
        XCTAssertFalse(MaintenanceFileAccess.isItem(root, inside: root))
        XCTAssertFalse(PhoneImportCopyPlan.isInside(root, folder: root))
        XCTAssertFalse(MaintenanceFileAccess.isItem(web, inside: inbox))
        XCTAssertFalse(PhoneImportCopyPlan.isInside(web, folder: inbox))
        // Keep the boundary at a whole slash, including when the next
        // character starts with a combining mark. Decode percent signs once.
        for suffix in ["../other.txt", "%2E%2E/other.txt", "%CC%81x"] {
            let outside = try XCTUnwrap(URL(string: "file:///Inbox/" + suffix))
            XCTAssertFalse(MaintenanceFileAccess.isItem(outside, inside: inbox), suffix)
            XCTAssertFalse(PhoneImportCopyPlan.isInside(outside, folder: inbox), suffix)
        }
        let encodedSlash = try XCTUnwrap(URL(string: "file:///Inbox%2Fbook.txt"))
        XCTAssertFalse(MaintenanceFileAccess.isItem(encodedSlash, inside: inbox))
        XCTAssertFalse(PhoneImportCopyPlan.isInside(encodedSlash, folder: inbox))
        let literal = inbox.appendingPathComponent("%2E%2E")
        XCTAssertTrue(PhoneImportCopyPlan.isInside(literal, folder: inbox))
    }

    // MARK: - The Stall Limit

    /// A file that grows as it downloads is seen to, asked twice through the
    /// same item: a `URL` would give its first answer again, and a download of
    /// more than two minutes would read as stalled.
    func testTheMarkerSeesAFileGrow() throws {
        let file = try makeSandboxDirectory("growing").appendingPathComponent("The Long Crossing.m4b")
        try Data(count: 4_096).write(to: file)
        let item = try PhoneImportCopyItem.plan(for: file)
        let first = item.marker()
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(count: 1_000_000))
        try handle.close()
        XCTAssertGreaterThanOrEqual(item.marker().localBytes, first.localBytes + 1_000_000)
    }

    /// No change in the marker for two minutes is a stall; any change starts
    /// the count again; the first marker is only the baseline.
    func testStallWatch() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var watch = PhoneImportStallWatch(startingAt: start)
        let still = PhoneImportStallWatch.Marker(downloadedFiles: 0, localBytes: 0)
        watch.note(still, at: start.addingTimeInterval(5))
        XCTAssertFalse(watch.hasStalled(at: start.addingTimeInterval(119)))
        XCTAssertTrue(watch.hasStalled(at: start.addingTimeInterval(120)))

        watch.note(PhoneImportStallWatch.Marker(downloadedFiles: 0, localBytes: 4_096), at: start.addingTimeInterval(100))
        XCTAssertFalse(watch.hasStalled(at: start.addingTimeInterval(219)))
        XCTAssertTrue(watch.hasStalled(at: start.addingTimeInterval(220)))
    }

    /// Nobody looks at a download while iOS has TextMouth suspended. Of that hour 20 seconds count, beside the
    /// minute before it, so 40 are left once the listener is back.
    func testTheTimeTextMouthWasSuspendedIsNoStall() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var watch = PhoneImportStallWatch(startingAt: start)
        for second in stride(from: 5.0, through: 60, by: 5) { watch.look(at: start.addingTimeInterval(second)) }
        watch.look(at: start.addingTimeInterval(3_660))
        XCTAssertFalse(watch.hasStalled(at: start.addingTimeInterval(3_699)))
        XCTAssertTrue(watch.hasStalled(at: start.addingTimeInterval(3_700)))
    }

    /// B138: iCloud may show no bytes until a file is whole. While it says it
    /// is fetching, the wait goes on past the limit; once it stops saying so,
    /// the two minutes count from the last time it did.
    func testAFileBeingFetchedIsNotStalled() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var watch = PhoneImportStallWatch(startingAt: start)
        let fetching = PhoneImportStallWatch.Marker(downloadedFiles: 0, localBytes: 0, isFetching: true)
        for seconds in stride(from: 5.0, through: 600, by: 5) {
            watch.note(fetching, at: start.addingTimeInterval(seconds))
            XCTAssertFalse(watch.hasStalled(at: start.addingTimeInterval(seconds)))
        }
        let stopped = PhoneImportStallWatch.Marker(downloadedFiles: 0, localBytes: 0)
        watch.note(stopped, at: start.addingTimeInterval(605))
        watch.note(stopped, at: start.addingTimeInterval(719))
        XCTAssertFalse(watch.hasStalled(at: start.addingTimeInterval(719)))
        XCTAssertTrue(watch.hasStalled(at: start.addingTimeInterval(720)))
    }

    /// A wait that iCloud alone vouches for is told of once in each two
    /// minutes, counted from the last thing the files showed, and no more once
    /// iCloud has stopped.
    func testALongWaitIsToldOfEveryTwoMinutes() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var watch = PhoneImportStallWatch(startingAt: start)
        var told: [Int] = []
        for second in stride(from: 5, through: 600, by: 5) {
            // The files grow once, after 100 seconds; iCloud stops after 460.
            let marker = PhoneImportStallWatch.Marker(downloadedFiles: 0, localBytes: second < 100 ? 0 : 4_096, isFetching: second < 460)
            let date = start.addingTimeInterval(Double(second))
            watch.note(marker, at: date)
            if watch.takesReminder(at: date) { told.append(second) }
        }
        XCTAssertEqual(told, [220, 340])
        XCTAssertTrue(watch.hasStalled(at: start.addingTimeInterval(600)))
    }

    /// Only iCloud's "downloading", without an error and with a connection,
    /// marks a file as being fetched.
    func testTheMarkerAsksICloudWhetherItIsFetching() throws {
        let file = try makeSandboxDirectory("fetching").appendingPathComponent("The Long Crossing.m4b")
        try Data().write(to: file)
        let item = try PhoneImportCopyItem.plan(for: file)

        XCTAssertTrue(item.marker(cloud: cloudSaying(isDownloading: true)).isFetching)
        XCTAssertFalse(item.marker(cloud: cloudSaying(isDownloading: true), isOnline: false).isFetching)
        XCTAssertFalse(item.marker(cloud: cloudSaying(isDownloading: false)).isFetching)
        XCTAssertFalse(item.marker(cloud: cloudSaying(isDownloading: true, error: "No room")).isFetching)
    }

    /// B138, through a whole run: a file that shows no new bytes for many
    /// minutes while iCloud says it is fetching it is copied once it arrives.
    func testARunWaitsForAFileICloudIsStillFetching() throws {
        var waited: [TimeInterval] = []
        let minutes = OSAllocatedUnfairLock(initialState: 0)
        let outcome = try outcomeOfASlowDownload(
            cloud: cloudSaying(isDownloading: true, counting: minutes), minute: { minutes.withLock { $0 } }, arrivingAt: 10,
            stillDownloading: { waited.append($0) }
        )
        // The listener hears of the wait, for the first time after the two minutes that once ended it.
        XCTAssertEqual(waited.first, PhoneImportStallWatch.limit)
        XCTAssertGreaterThan(waited.count, 1)
        guard case .copied(let copies) = outcome else { return XCTFail("Not copied: \(String(describing: outcome))") }
        XCTAssertEqual(copies.map(\.lastPathComponent), ["The Long Crossing.epub"])
    }

    /// A run that finds half an hour gone at its next look goes on waiting, and copies the file that arrives then.
    /// A cloud drive other than iCloud says nothing of what it fetches, so only the time speaks.
    func testARunOutlastsASuspension() throws {
        let looks = OSAllocatedUnfairLock(initialState: 0)
        let outcome = try outcomeOfASlowDownload(
            cloud: cloudSaying(isDownloading: false, counting: looks), minute: { looks.withLock { $0 > 2 ? 30 : 0 } }, arrivingAt: 30
        )
        guard case .copied = outcome else { return XCTFail("Given up: \(String(describing: outcome))") }
    }

    /// A file that shows nothing and that iCloud isn't fetching is still
    /// given up after the limit.
    func testARunGivesUpAFileNobodyIsFetching() throws {
        let minutes = OSAllocatedUnfairLock(initialState: 0)
        let outcome = try outcomeOfASlowDownload(
            cloud: cloudSaying(isDownloading: false, counting: minutes), minute: { minutes.withLock { $0 } }
        )
        XCTAssertEqual(outcome, .stalled(name: "The Long Crossing"))
    }

    /// A stalled download used to end the entire selection. The next cloud
    /// file can arrive, and the books on either side retain their places.
    func testAStalledDownloadLeavesOtherDownloadsAndLocalBooksInOrder() throws {
        let minutes = OSAllocatedUnfairLock(initialState: 0)
        var reasons: [String] = []
        let outcome = try outcomeOfASlowDownload(
            cloud: cloudSaying(isDownloading: false, counting: minutes), minute: { minutes.withLock { $0 } },
            togetherWith: ["Start.txt", ".Second.epub.icloud", "End.txt"], ended: { reasons = $0.leftOut.map(\.reason) }
        )
        guard case .copied(let copies) = outcome else { return XCTFail("Expected three copies, got \(String(describing: outcome))") }
        XCTAssertEqual(reasons, [PhoneImportWording.downloadFailed("The Long Crossing")])
        XCTAssertEqual(copies.map(\.lastPathComponent), ["Start.txt", "Second.epub", "End.txt"])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.dropFirst().first)), Data("downloaded".utf8))
    }

    /// A file provider that never answers holds up neither the limit nor the
    /// end of the run, which Cancel Import takes too.
    func testARunGivesUpAFileWhoseProviderHangs() throws {
        let hanging = DispatchSemaphore(value: 0)
        defer { hanging.signal() }
        let cloud = UbiquitousItemStatusProvider(readMetadata: { _, _ in
            // Limited, so that a broken run holds no thread for good.
            _ = hanging.wait(timeout: .now() + 60)
            throw CocoaError(.fileReadUnknown)
        })
        let began = Date()
        var checks = 0
        let outcome = try outcomeOfASlowDownload(cloud: cloud, minute: { checks += 1; return checks })
        XCTAssertEqual(outcome, .stalled(name: "The Long Crossing"))
        XCTAssertLessThan(Date().timeIntervalSince(began), 25, "The run ended only once the provider or the file let it")
    }

    // MARK: - Planning an Item

    /// A file is one item of one file, named as it is, with its size.
    func testPlanningAFile() throws {
        let folder = try makeSandboxDirectory("PhoneImportPlanFile")
        let file = folder.appendingPathComponent("Dune.epub")
        try Data(repeating: 7, count: 300).write(to: file)

        let item = try PhoneImportCopyItem.plan(for: file)

        XCTAssertFalse(item.isFolder)
        XCTAssertEqual(item.name, "Dune.epub")
        XCTAssertEqual(item.files.map(\.relativePath), ["Dune.epub"])
        XCTAssertEqual(item.byteCount, 300)
        XCTAssertFalse(item.needsDownload)
    }

    /// A folder is one item of each of its files, by their paths inside it,
    /// in order, with a placeholder named for its real file.
    func testPlanningAFolder() throws {
        let sandbox = try makeSandboxDirectory("PhoneImportPlanFolder")
        let book = sandbox.appendingPathComponent("Radio Drama", isDirectory: true)
        try FileManager.default.createDirectory(at: book.appendingPathComponent("Disc 1"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 10).write(to: book.appendingPathComponent("Disc 1/01.mp3"))
        try Data(repeating: 2, count: 20).write(to: book.appendingPathComponent("02.mp3"))
        try Data().write(to: book.appendingPathComponent(".03.mp3.icloud"))

        let item = try PhoneImportCopyItem.plan(for: book)

        XCTAssertTrue(item.isFolder)
        XCTAssertEqual(item.name, "Radio Drama")
        XCTAssertEqual(item.files.map(\.relativePath), ["02.mp3", "03.mp3", "Disc 1/01.mp3"])
        XCTAssertEqual(item.byteCount, 30)
        XCTAssertTrue(item.needsDownload, "A placeholder is only in the cloud")
    }

    /// Every file of a folder is planned at its own place, in a folder whose path begins with "/private", as the Files
    /// picker's do: a subfolder's placeholder, which was planned at the folder's top, where the first tracks of two
    /// discs met; and a link, which was planned where it leads, so that its copy met the file it leads to (FU39).
    func testAFolderKeepsItsPlaceholdersAndLinksInTheirPlaces() throws {
        let files = FileManager.default
        let sandbox = try makeSandboxDirectory("PhoneImportPlanPlaces")
        let path = try XCTUnwrap(sandbox.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let book = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("Radio Drama", isDirectory: true)
        for disc in ["Disc 1", "Disc 2"] {
            try files.createDirectory(at: book.appendingPathComponent(disc), withIntermediateDirectories: true)
            try Data().write(to: book.appendingPathComponent("\(disc)/.01.mp3.icloud"))
        }
        try Data("theme".utf8).write(to: book.appendingPathComponent("Disc 1/02.mp3"))
        try Data("bonus".utf8).write(to: sandbox.appendingPathComponent("Bonus.mp3"))
        try files.createSymbolicLink(atPath: "\(book.path)/Theme.mp3", withDestinationPath: "Disc 1/02.mp3")
        try files.createSymbolicLink(atPath: "\(book.path)/Disc 2/02.mp3", withDestinationPath: "../../Bonus.mp3")

        // The link belongs to the folder. Its destination must never be taken for a file sent in the Inbox.
        let link = book.appendingPathComponent("Disc 2/02.mp3")
        XCTAssertTrue(MaintenanceFileAccess.isItem(link, inside: book))
        XCTAssertFalse(PhoneImportCopyPlan.isInside(link, folder: book))

        let planned = try PhoneImportCopyItem.plan(for: book).files

        XCTAssertEqual(
            planned.map(\.relativePath),
            ["Disc 1/01.mp3", "Disc 1/02.mp3", "Disc 2/01.mp3", "Disc 2/02.mp3", "Theme.mp3"]
        )
        for file in planned {
            XCTAssertTrue(file.source.path.hasSuffix("/Radio Drama/\(file.relativePath)"), "Read from \(file.source.path)")
        }
    }

    /// A folder that can't be listed now fails the run, which names it: a disc of the book chosen, whose tracks were
    /// left out without a word, or the book itself, which read as an empty folder (FU39). A hidden one, as a USB
    /// stick's trash, is no part of a book, but in a TextMouth package it may hold the originals of its tracks.
    func testAFolderThatCannotBeListedFailsTheRun() throws {
        let files = FileManager.default
        let sandbox = try makeSandboxDirectory("PhoneImportUnlisted")
        /// Takes every permission from the folder at `path` in the sandbox, until the test ends.
        func lock(_ path: String) throws {
            let folder = sandbox.appendingPathComponent(path, isDirectory: true).path
            addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
            try files.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
        }
        /// What the run over the item named `name` in the sandbox says of its failure; nil if it didn't fail.
        func failure(of name: String) -> String? {
            let run = PhoneImportCopyRun(
                sources: [sandbox.appendingPathComponent(name, isDirectory: true)],
                temporaryDirectory: sandbox.appendingPathComponent("tmp", isDirectory: true), availableBytes: { _ in .max })
            guard case .failed(name, let description) = waitForOutcome(of: run) else { return nil }
            return description
        }
        let originals = "Harbor Radio.tmb/\(ImportAudioConverter.keptOriginalsFolderName)"
        for folder in ["Radio Drama/Disc 1", "Radio Drama/Disc 2", "Radio Drama/.Trashes/501", originals] {
            try files.createDirectory(at: sandbox.appendingPathComponent(folder), withIntermediateDirectories: true)
            try Data("track".utf8).write(to: sandbox.appendingPathComponent("\(folder)/01.mp3"))
        }

        try lock("Radio Drama/.Trashes/501")
        let planned = try PhoneImportCopyItem.plan(for: sandbox.appendingPathComponent("Radio Drama", isDirectory: true)).files
        XCTAssertEqual(planned.map(\.relativePath), ["Disc 1/01.mp3", "Disc 2/01.mp3"])

        for (locked, item) in [("Radio Drama/Disc 2", "Radio Drama"), ("Radio Drama", "Radio Drama"), (originals, "Harbor Radio.tmb")] {
            try lock(locked)
            let description = try XCTUnwrap(failure(of: item), "\(locked) was passed over")
            XCTAssertTrue(description.contains((locked as NSString).lastPathComponent), description)
        }
    }

    // MARK: - A Run

    /// A file and a folder are copied, keeping their names and the folder's
    /// shape, each in a scratch folder of its own, and the run says so once.
    func testARunCopiesFilesAndFolders() throws {
        let sandbox = try makeSandboxDirectory("PhoneImportRun")
        let file = sandbox.appendingPathComponent("Dune.epub")
        try Data("the spice".utf8).write(to: file)
        let book = sandbox.appendingPathComponent("Radio Drama", isDirectory: true)
        try FileManager.default.createDirectory(at: book.appendingPathComponent("Disc 1"), withIntermediateDirectories: true)
        try Data("track".utf8).write(to: book.appendingPathComponent("Disc 1/01.mp3"))
        let temporary = sandbox.appendingPathComponent("tmp", isDirectory: true)
        var statuses: [PhoneImportCopyRun.Status?] = []
        let run = PhoneImportCopyRun(
            sources: [file, book],
            temporaryDirectory: temporary,
            availableBytes: { _ in .max },
            statusChanged: { statuses.append($0) }
        )

        let outcome = try XCTUnwrap(waitForOutcome(of: run))

        guard case .copied(let copies) = outcome else { return XCTFail("Not copied: \(outcome)") }
        XCTAssertEqual(copies.map(\.lastPathComponent), ["Dune.epub", "Radio Drama"])
        XCTAssertEqual(try Data(contentsOf: copies[0]), Data("the spice".utf8))
        XCTAssertEqual(try Data(contentsOf: copies[1].appendingPathComponent("Disc 1/01.mp3")), Data("track".utf8))
        let root = PhoneImportCopyPlan.scratchRoot(in: temporary).standardizedFileURL.resolvingSymlinksInPath().path
        for copy in copies {
            XCTAssertTrue(PhoneImportCopyPlan.isInside(copy, folder: URL(fileURLWithPath: root)), copy.path)
        }
        XCTAssertNotEqual(copies[0].deletingLastPathComponent(), copies[1].deletingLastPathComponent())
        XCTAssertEqual(statuses.compactMap { $0?.name }, ["Dune", "Radio Drama"])
        XCTAssertEqual(statuses.last.flatMap { $0 }, nil, "The card hears the run is over")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "The original is never touched")
    }

    /// A folder with a link inside is copied whole: the link stays a link at its own place, which the import then
    /// treats as it does on the Mac (FU39). The copy of an empty folder ends too, for the import to say what it lacks.
    func testARunCopiesAFolderWithALinkAndAnEmptyFolder() throws {
        let files = FileManager.default
        let sandbox = try makeSandboxDirectory("PhoneImportRunLink")
        let book = sandbox.appendingPathComponent("Radio Drama", isDirectory: true)
        let empty = sandbox.appendingPathComponent("Harbor Notes", isDirectory: true)
        for folder in [book.appendingPathComponent("Disc 1", isDirectory: true), empty] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("track".utf8).write(to: book.appendingPathComponent("Disc 1/01.mp3"))
        try files.createSymbolicLink(atPath: "\(book.path)/Theme.mp3", withDestinationPath: "Disc 1/01.mp3")

        let copies = try scratchCopies([book, empty], in: sandbox)

        XCTAssertEqual(copies.map(\.lastPathComponent), ["Radio Drama", "Harbor Notes"])
        let copy = try XCTUnwrap(copies.first).path
        XCTAssertEqual(try files.subpathsOfDirectory(atPath: copy).sorted(), ["Disc 1", "Disc 1/01.mp3", "Theme.mp3"])
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: "\(copy)/Theme.mp3"), "Disc 1/01.mp3")
        XCTAssertEqual(try files.subpathsOfDirectory(atPath: XCTUnwrap(copies.last).path), [])
    }

    /// A page file picked as `harbour.APNX` with `Harbour.azw3` is copied beside the book as
    /// `Harbour.apnx`, the spelling the book's import looks for first, which a disk that tells
    /// case apart needs (FU53). A second page file for the book is copied into a folder of its
    /// own under its own name, overwrites nothing, and is left for the import to refuse, as one
    /// picked without its book is.
    func testARunCopiesAPageFileWhereItsBookFindsIt() throws {
        let sandbox = try makeSandboxDirectory("PhoneImportRunPageFile")
        let otherFolder = try makeSandboxDirectory("PhoneImportRunPageFileOther")
        let book = sandbox.appendingPathComponent("Harbour.azw3")
        let page = sandbox.appendingPathComponent("harbour.APNX")
        let secondPage = otherFolder.appendingPathComponent("Harbour.apnx")
        try Data("book".utf8).write(to: book)
        try Data("first".utf8).write(to: page)
        try Data("second".utf8).write(to: secondPage)
        let temporary = sandbox.appendingPathComponent("tmp", isDirectory: true)
        let run = PhoneImportCopyRun(sources: [book, page, secondPage], temporaryDirectory: temporary, availableBytes: { _ in .max })

        let outcome = try XCTUnwrap(waitForOutcome(of: run))

        guard case .copied(let copies) = outcome, copies.count == 3 else { return XCTFail("Not copied: \(outcome)") }
        let (bookCopy, pageCopy, secondPageCopy) = (copies[0], copies[1], copies[2])
        XCTAssertEqual(copies.map(\.lastPathComponent), ["Harbour.azw3", "Harbour.apnx", "Harbour.apnx"])
        let bookFolder = bookCopy.deletingLastPathComponent().path
        XCTAssertEqual(pageCopy.deletingLastPathComponent().path, bookFolder, "The first page file is beside the book")
        XCTAssertNotEqual(secondPageCopy.deletingLastPathComponent().path, bookFolder, "The second has a folder of its own")
        // The names as the disk keeps them: a disk that ignores case lists each as it was written.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bookFolder).sorted(), ["Harbour.apnx", "Harbour.azw3"])
        XCTAssertEqual(try Data(contentsOf: pageCopy), Data("first".utf8))
        XCTAssertEqual(try Data(contentsOf: secondPageCopy), Data("second".utf8))
        // The book's import finds the first beside the book and keeps it, so it is no book of its
        // own; the second stays an item of its own, refused as a page file picked alone is.
        XCTAssertEqual(KindlePageFile.companion(of: bookCopy)?.path, pageCopy.path)
        XCTAssertEqual(KindlePageFile.droppingPageFilesChosenWithTheirBooks(copies), [bookCopy, secondPageCopy])
    }

    /// Without room for twice the size, nothing is copied.
    func testARunWithoutRoomCopiesNothing() throws {
        let sandbox = try makeSandboxDirectory("PhoneImportNoRoom")
        let file = sandbox.appendingPathComponent("Dune.epub")
        try Data(repeating: 1, count: 1_000).write(to: file)
        let temporary = sandbox.appendingPathComponent("tmp", isDirectory: true)
        let run = PhoneImportCopyRun(sources: [file], temporaryDirectory: temporary, availableBytes: { _ in 1_999 })

        XCTAssertEqual(waitForOutcome(of: run), .noRoom)
        XCTAssertFalse(FileManager.default.fileExists(atPath: PhoneImportCopyPlan.scratchRoot(in: temporary).path))
    }

    /// Cancelled as it starts, a run ends cancelled, once, and copies nothing.
    func testACancelledRunEndsCancelled() throws {
        let sandbox = try makeSandboxDirectory("PhoneImportCancel")
        let file = sandbox.appendingPathComponent("Dune.epub")
        try Data("the spice".utf8).write(to: file)
        let temporary = sandbox.appendingPathComponent("tmp", isDirectory: true)
        let run = PhoneImportCopyRun(sources: [file], temporaryDirectory: temporary, availableBytes: { _ in .max })

        XCTAssertEqual(waitForOutcome(of: run, cancellingAtOnce: true), .cancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: PhoneImportCopyPlan.scratchRoot(in: temporary).path))
    }

    /// Cancelled while its files are still being listed, a run ends at once, and the plan that comes later starts
    /// nothing: a file provider that never lists a folder can't hold up Cancel Import, or the imports after it (FU39).
    func testARunCancelledWhileItIsPlannedEndsAtOnce() throws {
        let sandbox = try makeSandboxDirectory("PhoneImportCancelPlan")
        let file = sandbox.appendingPathComponent("Dune.epub")
        try Data("the spice".utf8).write(to: file)
        let temporary = sandbox.appendingPathComponent("tmp", isDirectory: true)
        // The free space is asked for on the queue that lists the files, so it holds the plan up as a slow listing does.
        let listing = DispatchSemaphore(value: 0)
        var run: PhoneImportCopyRun? = PhoneImportCopyRun(sources: [file], temporaryDirectory: temporary, availableBytes: { _ in
            // Limited, so that a failed test can't hold the queue for good.
            _ = listing.wait(timeout: .now() + 30)
            return .max
        })
        weak var planning: PhoneImportCopyRun?
        planning = run
        var outcomes: [PhoneImportCopyRun.Outcome] = []
        run?.start { outcomes.append($0) }

        run?.cancel()

        XCTAssertEqual(outcomes, [.cancelled], "Cancel Import waits for the listing")
        run = nil
        listing.signal()
        XCTAssertTrue(eventually { planning == nil }, "The plan never ended")
        XCTAssertEqual(outcomes, [.cancelled])
        XCTAssertFalse(FileManager.default.fileExists(atPath: PhoneImportCopyPlan.scratchRoot(in: temporary).path))
    }

    /// A file that isn't there fails the run, naming it.
    func testAMissingFileFailsTheRun() throws {
        let sandbox = try makeSandboxDirectory("PhoneImportMissing")
        let missing = sandbox.appendingPathComponent("Gone.epub")
        let run = PhoneImportCopyRun(sources: [missing], temporaryDirectory: sandbox, availableBytes: { _ in .max })

        guard case .failed(let name, _) = waitForOutcome(of: run) else { return XCTFail("Not failed") }
        XCTAssertEqual(name, "Gone.epub")
    }

    /// Neither a listing failure nor a failed coordinated copy should take
    /// the later book's place. Both originals survive, even with one name.
    func testMissingAndUnreadableFilesKeepTheirPlacesOutOfTheInboxSettlement() throws {
        let inbox = try makeSandboxDirectory("PhonePartialInbox")
        let a = inbox.appendingPathComponent("A/Book.txt")
        let b = inbox.appendingPathComponent("B/Book.txt")
        let unreadable = inbox.appendingPathComponent("Moved.txt")
        let elsewhere = inbox.appendingPathComponent("Elsewhere.txt")
        let gone = inbox.appendingPathComponent("Gone.txt")
        for file in [a, b] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.deletingLastPathComponent().lastPathComponent.utf8).write(to: file)
        }
        let original = Data("kept".utf8)
        try original.write(to: unreadable)
        let run = PhoneImportCopyRun(
            sources: [a, unreadable, gone, b], temporaryDirectory: inbox, availableBytes: { _ in .max },
            statusChanged: { status in
                // The listing succeeded. Make the coordinated read fail
                // without depending on the test host's permission checks.
                guard status?.name == ImportProgressWording.displayName(ofFileNamed: unreadable.lastPathComponent) else { return }
                do { try FileManager.default.moveItem(at: unreadable, to: elsewhere) }
                catch { XCTFail("Could not move the fixture \(error)") }
            })
        guard case .copied(let books) = waitForOutcome(of: run) else { return XCTFail("Both books should have arrived") }
        XCTAssertEqual(try books.map { try Data(contentsOf: $0) }, [Data("A".utf8), Data("B".utf8)])
        XCTAssertEqual(run.copiedSources, [a, b])
        XCTAssertEqual(run.leftOut.map(\.source), [unreadable, gone])
        for (file, reason) in run.leftOut { XCTAssertTrue(reason.contains(file.lastPathComponent), reason) }
        var sent = PhoneSentFiles(inbox: inbox)
        sent.handOver(run.copiedSources, copiedTo: run.copies, books: books, cancellation: ImportCancellation())
        XCTAssertEqual(sent.underWay, [a, b])
        XCTAssertEqual(sent.ended(try XCTUnwrap(books.last), wholeIn: [UUID()]), b)
        XCTAssertEqual(try Data(contentsOf: elsewhere), original)
        XCTAssertEqual(try Data(contentsOf: a), Data("A".utf8))
        XCTAssertEqual(try Data(contentsOf: b), Data("B".utf8))
    }

    /// A list with a missing selected member stays out as a unit. Its other
    /// track cannot become a separate book. The unrelated audio beside
    /// the list and the text can both come in, in their original order.
    func testAnIncompleteSelectionDoesNotSplitTheListIntoTracks() throws {
        let folder = try makeSandboxDirectory("PhonePartialList")
        let list = folder.appendingPathComponent("Talk.m3u")
        let track = folder.appendingPathComponent("First.mp3")
        let extra = folder.appendingPathComponent("Other.mp3")
        let text = folder.appendingPathComponent("Notes.txt")
        let missing = folder.appendingPathComponent("Second.mp3")
        try Data("First.mp3\nSecond.mp3".utf8).write(to: list)
        try Data([1]).write(to: track)
        try Data([2]).write(to: extra)
        try Data("Notes".utf8).write(to: text)
        let sources = [track, list, text, missing, extra]
        let copies = try scratchCopies(sources, in: folder)
        XCTAssertEqual(copies.map(\.lastPathComponent), ["Notes.txt", "Other.mp3"])

        // The missing selection need not belong to the list at all.
        try Data("First.mp3".utf8).write(to: list)
        let complete = try scratchCopies(sources, in: folder)
        XCTAssertEqual(complete.map(\.lastPathComponent), ["Talk.m3u", "Notes.txt", "Other.mp3"])
    }

    /// A scratch tree may hold independent books, even when a complete
    /// and an incomplete list use the same track. Keep that track once
    /// for the complete lists and never hand off the orphaned one.
    func testAFailedTrackLeavesOtherListsInTheirChosenOrder() throws {
        let folder = try makeSandboxDirectory("PartialPlaylists")
        let files = ["First.mp3", "Lost.m3u", "Gone.mp3", "Good.cue", "Good.m3u", "Extra.mp3", "Only.mp3"]
            .map { folder.appendingPathComponent($0) }
        for url in files {
            let contents: String
            switch url.lastPathComponent {
            case "Gone.mp3": continue
            case "Lost.m3u": contents = "First.mp3\nOnly.mp3\nGone.mp3"
            case "Good.cue": contents = "FILE \"First.mp3\" MP3\n TRACK 01 AUDIO\n INDEX 01 00:00:00"
            case "Good.m3u": contents = "First.mp3"
            default: contents = url.lastPathComponent
            }
            try Data(contents.utf8).write(to: url)
        }
        let run = PhoneImportCopyRun(sources: files, temporaryDirectory: folder, availableBytes: { _ in .max })
        guard case .copied(let books) = waitForOutcome(of: run) else { return XCTFail("Two lists and one track should arrive") }
        XCTAssertEqual(books.map(\.lastPathComponent), ["Good.cue", "Good.m3u", "Extra.mp3"])
        XCTAssertEqual(run.copiedSources.map(\.lastPathComponent), ["First.mp3", "Good.cue", "Good.m3u", "Extra.mp3"])
        XCTAssertEqual(run.leftOut.map(\.source.lastPathComponent), ["Lost.m3u", "Gone.mp3", "Only.mp3"])
        for (copy, source) in zip(run.copies, run.copiedSources) {
            XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: source))
        }

        // In the Inbox, First.mp3 is needed again when Lost.m3u is
        // retried. All three books handed to the queue did come in.
        var sent = PhoneSentFiles(inbox: folder)
        sent.handOver(
            run.copiedSources, copiedTo: run.copies, books: books,
            cancellation: ImportCancellation(), allCopied: run.leftOut.isEmpty
        )
        for book in books { XCTAssertNotNil(sent.ended(book, wholeIn: [UUID()])) }
        let settled = try XCTUnwrap(sent.settle(stillListed: { _ in true }, importedPaths: [], saving: { true }))
        XCTAssertEqual(Set(settled.whole.map(\.lastPathComponent)), Set(books.map(\.lastPathComponent)))
        XCTAssertTrue(settled.untold.isEmpty)
        let shared = folder.appendingPathComponent("First.mp3")
        XCTAssertEqual(try Data(contentsOf: shared), Data("First.mp3".utf8))
    }

    /// Cancelling between files must not turn previous copies or pending
    /// failures into a partial import. The copier sweeps its own scratch.
    func testCancelAfterOneCopyAndOneFailureHandsNothingToTheLibrary() throws {
        let folder = try makeSandboxDirectory("PhoneCancelPartial")
        let first = folder.appendingPathComponent("First.txt")
        let last = folder.appendingPathComponent("End.txt")
        try Data("first".utf8).write(to: first)
        try Data("end".utf8).write(to: last)
        weak var active: PhoneImportCopyRun?
        let run = PhoneImportCopyRun(
            sources: [first, folder.appendingPathComponent("Missing.txt"), last], temporaryDirectory: folder,
            availableBytes: { _ in .max }, statusChanged: { status in
                if status?.name == "End" { active?.cancel() }
            })
        active = run
        XCTAssertEqual(waitForOutcome(of: run), .cancelled)
        XCTAssertTrue(run.copies.isEmpty)
        XCTAssertTrue(run.copiedSources.isEmpty)
        XCTAssertEqual(try Data(contentsOf: first), Data("first".utf8))
        XCTAssertEqual(try Data(contentsOf: last), Data("end".utf8))
    }

    // MARK: - Volumes (B281)

    /// The volumes of a RAR archive chosen together are copied into one folder under their own names, so the archive opens
    /// from its first: two sets at once, one of each naming, beside another file, each in a folder of its own.
    func testARunCopiesTheVolumesOfAnArchiveWhereItsFirstFindsThem() throws {
        let sandbox = try makeSandboxDirectory("PhoneImportVolumes")
        let newNames = (1...6).map { "solid_multivol.part0\($0).rar" }
        let oldNames = ["stored_multivol_rar300.rar", "stored_multivol_rar300.r00", "stored_multivol_rar300.r01", "stored_multivol_rar300.r02"]
        let note = sandbox.appendingPathComponent("Note.txt")
        try Data("note".utf8).write(to: note)
        // Chosen in no particular order, as a picker may give them.
        let sources = try (newNames.reversed() + oldNames).map { try RARSamples.url($0) } + [note]
        let temporary = sandbox.appendingPathComponent("tmp", isDirectory: true)
        let run = PhoneImportCopyRun(sources: sources, temporaryDirectory: temporary, availableBytes: { _ in .max })

        guard case .copied(let copies) = try XCTUnwrap(waitForOutcome(of: run)) else { return XCTFail("Not copied") }

        XCTAssertEqual(Set(copies), Set(run.copies), "a volume is left out before the library can say whether it is read")
        let (books, later, _, _) = LibraryViewModel.bookSources(copies)
        XCTAssertEqual(
            Set(books.map(\.lastPathComponent)), ["solid_multivol.part01.rar", "stored_multivol_rar300.rar", "Note.txt"],
            "Only the first volume of each archive is a book"
        )
        for book in books where book.pathExtension == "rar" {
            let read = try OwnArchives.open(at: book).laterFiles
            XCTAssertEqual(Set(read.map(\.path)), Set(later[book, default: []].map(\.path)), book.lastPathComponent)
            XCTAssertFalse(read.isEmpty)
        }
        XCTAssertEqual(Set(books.map { $0.deletingLastPathComponent().path }).count, 3, "Each archive has a folder of its own")
    }

    /// The second volume sent again replaces only its scratch name.
    /// Settlement must still know which of the two Inbox files was read.
    func testResentVolumeIsReadAndAccountedForUnderItsOwnInboxName() throws {
        try checkResentVolume(first: "Records.part1.rar", second: "Records.part2.rar", retry: "Records.part2-1.rar")
        try checkResentVolume(first: "Records 1.rar", second: "Records 2.rar", retry: "Records 2-1.rar")
    }

    /// Exercise both the ordinary opening and Try Again with numeric names.
    private func checkResentVolume(first firstName: String, second: String, retry retryName: String) throws {
        let inbox = try makeSandboxDirectory("Inbox")
        let first = inbox.appendingPathComponent(firstName)
        let old = inbox.appendingPathComponent(second)
        let retry = inbox.appendingPathComponent(retryName)
        let volumes = RAR5Builder.volumes("Entries.txt", data: Array("Posted on Friday.\n".utf8), count: 2)
        try Data(try XCTUnwrap(volumes.first)).write(to: first)
        try Data(try XCTUnwrap(volumes.last)).write(to: retry)
        try Data().write(to: old)
        let byParts = RARVolumeNames.isPartName(firstName)
        let selection = byParts ? PhoneSentFiles.volumeSelection([retry], in: inbox)
            : PhoneSentFiles.withCompanions([retry], in: inbox)
        let run = PhoneImportCopyRun(
            sources: selection.files, temporaryDirectory: try makeSandboxDirectory("copies"), availableBytes: { _ in .max })
        guard case .copied(let copies) = try XCTUnwrap(waitForOutcome(of: run, volumeNames: selection.names)) else {
            return XCTFail("The volume set was not copied")
        }
        let sources = LibraryViewModel.bookSources(copies)
        XCTAssertEqual(sources.books.count, 1)
        let book = try XCTUnwrap(sources.books.first)
        let later = try OwnArchives.open(at: book).laterFiles
        let scratchName = try XCTUnwrap(byParts ? second : RARVolumeNames.nextOld(after: firstName))
        XCTAssertEqual(later.map(\.lastPathComponent), [scratchName])
        var sent = PhoneSentFiles(inbox: inbox)
        sent.handOver(selection.files, copiedTo: run.copies, books: copies, cancellation: ImportCancellation())
        let ids = [UUID()]
        for copy in [book] + later { _ = sent.ended(copy, wholeIn: ids) }
        let result = try XCTUnwrap(sent.settle(stillListed: { ids.contains($0) }, importedPaths: [], saving: { true }))
        XCTAssertEqual(Set(result.whole.map(\.lastPathComponent)), [first.lastPathComponent, retry.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: old), Data())
    }

    /// A number alone proves nothing. Only the set marked as volumes
    /// joins, even when the picker gives its last volume first.
    func testNumberedRARFilesJoinOnlyWhenTheirHeadersAgree() throws {
        let folder = try makeSandboxDirectory("Numbered")
        let volumes = RAR5Builder.volumes("Accounts.txt", data: Array("A short list of purchases.".utf8), count: 3)
        let whole = RAR5Builder.archive([])
        let names = ["Accounts 01.rar", "Accounts 02.rar", "Accounts 03.rar", "Accounts 04.rar", "Notes 1.rar", "Notes 2.rar"]
        let files = try zip(names, volumes + [whole, whole, whole]).map { name, bytes in
            let file = folder.appendingPathComponent(name)
            try Data(bytes).write(to: file)
            return file
        }
        let run = PhoneImportCopyRun(
            sources: Array(files.reversed()), temporaryDirectory: try makeSandboxDirectory("copies"), availableBytes: { _ in .max })
        guard case .copied(let copies) = try XCTUnwrap(waitForOutcome(of: run)) else {
            return XCTFail("The selected files were not copied")
        }
        let sources = LibraryViewModel.bookSources(copies)
        XCTAssertEqual(Set(sources.books.map(\.lastPathComponent)), ["Accounts 01.rar", "Accounts 04.rar", "Notes 1.rar", "Notes 2.rar"])
        let first = try XCTUnwrap(sources.books.first { $0.lastPathComponent == "Accounts 01.rar" })
        let read = try OwnArchives.open(at: first).laterFiles
        XCTAssertEqual(read.count, 2)
        XCTAssertEqual(Set(read), Set(sources.laterVolumes[first] ?? []))
        XCTAssertEqual(copies, run.copies, "Every file is still accounted for in selection order")
        for (file, copy) in zip(files.reversed(), run.copies) {
            XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: copy))
        }
    }

    /// Checking a large selection also hears Cancel before any move.
    func testCancelWhileCheckingNumberedVolumes() throws {
        let folder = try makeSandboxDirectory("Numbered")
        let files = ["Text 1.rar", "Text 2.rar"].map { folder.appendingPathComponent($0) }
        let cancellation = ImportCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) {
            try PhoneImportCopyPlan.joiningNumberedVolumes(files, from: files)
        }) { XCTAssertTrue($0 is ImportCancelled) }
    }

    /// Which volumes go beside which first: two sets of one name stay apart by their folders, a gap keeps its set
    /// together, letter case takes the first's spelling, and a volume without its first, another archive's file, or a
    /// plain ".rar" numbered like a volume stays where it is.
    func testVolumesAreGroupedWithTheirOwnFirst() {
        XCTAssertEqual(
            copyNames(["Book.part1.rar", "book.PART2.rar", "Old.RAR", "old.r00"]),
            ["Book.part1.rar", "Book.part2.rar", "Old.RAR", "Old.R00"], "the reader keeps the case of the first's extension")
        XCTAssertEqual(
            PhoneImportCopyPlan.folderSharing(forItemsNamed: ["a.part2.rar", "a.part1.rar", "a.part4.rar", "b.r00", "a.epub"]),
            [1, 1, 1, 3, 4], "part4 stays with its set, though part3 is missing; b.r00 has no first")
        XCTAssertEqual(
            PhoneImportCopyPlan.folderSharing(forItemsNamed: ["Volume 1.rar", "Volume 2.rar"]), [0, 1])
        let folders = ["/Users/reader/A", "/Users/reader/B", "/Users/reader/B", "/Users/reader/A"]
        let names = ["x.part1.rar", "x.part1.rar", "x.part2.rar", "x.part2.rar"]
        XCTAssertEqual(
            PhoneImportCopyPlan.folderSharing(forItemsNamed: names) { URL(fileURLWithPath: folders[$0] + "/" + names[$0]) },
            [0, 1, 1, 0])
        // From another folder, a volume joins the only first of its name, and none when there are two.
        let apart = { (index: Int) -> URL? in URL(fileURLWithPath: "/Users/reader/\(index)/file") }
        XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: ["y.part1.rar", "y.part2.rar"], source: apart), [0, 0])
        XCTAssertEqual(
            PhoneImportCopyPlan.folderSharing(forItemsNamed: ["y.part1.rar", "y.part1.rar", "y.part2.rar"], source: apart),
            [0, 1, 2])
    }

    /// One offered type can cover many volumes. TextMouth's iPhone declaration
    /// alone covers .r00 through .s99, with only one preferred extension.
    func testThePickerCanChooseOldVolumes() {
        let extensions = Set(PhoneImportCopyPlan.olderVolumeTypes.flatMap { $0.tags[.filenameExtension] ?? [] })
        let required: Set<String> = ["r00", "r99", "s00", "s99"]
        XCTAssertEqual(required.subtracting(extensions), [])
    }

    // MARK: - Helpers

    /// The names the items named `names` are copied under, as a run plans them.
    private func copyNames(_ names: [String]) -> [String] {
        PhoneImportCopyPlan.copyPlaces(forItemsNamed: names).map(\.name)
    }

    /// A provider that says every file is an iCloud file still only in the
    /// cloud, being downloaded or not, with `error` as its download error.
    /// Each time it is asked, `minutes` goes up by one.
    private func cloudSaying(
        isDownloading: Bool, error: String? = nil, counting minutes: OSAllocatedUnfairLock<Int>? = nil
    ) -> UbiquitousItemStatusProvider {
        UbiquitousItemStatusProvider(readMetadata: { _, _ in
            minutes?.withLock { $0 += 1 }
            var metadata = UbiquitousItemStatusProvider.Metadata()
            metadata.isUbiquitousItem = true
            metadata.isDownloading = isDownloading
            metadata.downloadError = error
            metadata.isDataless = true
            return metadata
        })
    }

    /// The outcome of a run over a file that is listed by an iCloud
    /// placeholder, whose read is held back by a coordinated write, as a
    /// download holds it. The run's clock says `minute`, and the write ends at
    /// `arrival`. Each further placeholder already has its file on disk.
    private func outcomeOfASlowDownload(
        cloud: UbiquitousItemStatusProvider, minute: @escaping @MainActor () -> Int, arrivingAt arrival: Int = .max,
        togetherWith others: [String] = [], ended: (PhoneImportCopyRun) -> Void = { _ in },
        stillDownloading: @escaping @MainActor (TimeInterval) -> Void = { _ in }
    ) throws -> PhoneImportCopyRun.Outcome? {
        let sandbox = try makeSandboxDirectory("PhoneImportSlow")
        let file = sandbox.appendingPathComponent("The Long Crossing.epub")
        try Data("still coming".utf8).write(to: file)
        let placeholder = sandbox.appendingPathComponent(".The Long Crossing.epub.icloud")
        try Data().write(to: placeholder)
        var chosen = others.map { sandbox.appendingPathComponent($0) }
        for item in chosen {
            try Data().write(to: item)
            if let real = PhoneImportCopyPlan.realFileName(ofPlaceholder: item.lastPathComponent) {
                try Data("downloaded".utf8).write(to: sandbox.appendingPathComponent(real))
            }
        }
        chosen.insert(placeholder, at: min(1, chosen.count))

        let writing = DispatchSemaphore(value: 0)
        let arrived = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &error) { _ in
                writing.signal()
                // Limited, so a broken run can't hold the file for good.
                _ = arrived.wait(timeout: .now() + 30)
            }
        }
        defer { arrived.signal() }
        XCTAssertEqual(writing.wait(timeout: .now() + 10), .success)

        let run = PhoneImportCopyRun(
            sources: chosen, temporaryDirectory: sandbox.appendingPathComponent("tmp", isDirectory: true),
            availableBytes: { _ in .max },
            now: {
                let now = minute()
                if now >= arrival { arrived.signal() }
                return Date(timeIntervalSinceReferenceDate: Double(now) * 60)
            },
            stallCheckInterval: 0.01, cloud: cloud, reachability: .online, stillDownloading: stillDownloading)
        defer { ended(run) }
        return waitForOutcome(of: run)
    }

    /// Starts `run`, cancelling it at once when asked, and waits up to the
    /// download stall limit for its one outcome; nil if none came.
    private func waitForOutcome(
        of run: PhoneImportCopyRun, cancellingAtOnce: Bool = false, volumeNames: [URL: String] = [:]
    ) -> PhoneImportCopyRun.Outcome? {
        let ended = expectation(description: "The run ends")
        ended.assertForOverFulfill = true
        var outcome: PhoneImportCopyRun.Outcome?
        run.start(volumeNames: volumeNames) { result in
            guard outcome == nil else { return XCTFail("A copy finished twice") }
            outcome = result
            ended.fulfill()
        }
        if cancellingAtOnce { run.cancel() }
        wait(for: [ended], timeout: PhoneImportStallWatch.limit)
        return outcome
    }
}

extension PhoneImportCopyTests {
    /// Language suffixes do not select a transcript. Only the exact stem
    /// from this track's folder may be copied as its matching companion.
    func testCaptionSelectionKeepsItsOriginalNeighbors() {
        let names = ["01.vtt", "01.mp3", "01.en.srt", "01.fr.srt", "01.SRT"]
        let places = PhoneImportCopyPlan.copyPlaces(forItemsNamed: names) { index in
            URL(fileURLWithPath: index == 0 ? "/Other/01.vtt" : "/Lesson/item", isDirectory: false)
        }
        XCTAssertEqual(places.map(\.folder), [0, 1, 1, 1, 1])
        XCTAssertEqual(places.map(\.name), ["01.vtt", "01.mp3", "01.en.srt", "01.fr.srt", "01.srt"])
    }

    /// Put both caption types beside their track on a case-sensitive disk.
    /// A duplicate never overwrites the first, and a Kindle book of the same
    /// name still gets only its own page file.
    func testPickedCaptionsShareTheirAudioFolderAndKeepStandaloneNames() {
        let names = ["roll.SRT", "Roll.mobi", "Roll.M4A", "ROLL.Vtt", "roll.vtt", "roll.apnx", "Solo.SRT"]
        let places = PhoneImportCopyPlan.copyPlaces(forItemsNamed: names)
        XCTAssertEqual(places.map(\.folder), [2, 1, 2, 2, 4, 1, 6])
        XCTAssertEqual(places.map(\.name), ["Roll.srt", "Roll.mobi", "Roll.M4A", "Roll.vtt", "roll.vtt", "Roll.apnx", "Solo.SRT"])
    }

    /// LRC and TTML files share their track's folder too, and two of TTML's
    /// extensions beside one track both do, each copied under its own.
    func testPickedLRCAndTTMLFilesShareTheirAudioFolder() {
        let places = PhoneImportCopyPlan.copyPlaces(forItemsNamed: ["reel.DFXP", "Reel.mp3", "Reel.lrc", "Reel.ttml"])
        XCTAssertEqual(places.map(\.folder), [1, 1, 1, 1])
        XCTAssertEqual(places.map(\.name), ["Reel.dfxp", "Reel.mp3", "Reel.lrc", "Reel.ttml"])
    }
}

extension PhoneImportCopyTests {
    /// Use the real coordinated run that both the Files picker and Open In start.
    private func scratchCopies(_ files: [URL], in sandbox: URL) throws -> [URL] {
        let run = PhoneImportCopyRun(
            sources: files, temporaryDirectory: sandbox.appendingPathComponent("tmp", isDirectory: true),
            availableBytes: { _ in .max })
        guard case .copied(let copies) = waitForOutcome(of: run) else { throw CocoaError(.fileReadUnknown) }
        return copies
    }

    /// The readers see only what was picked. Two lists may share the same track.
    func testListsSeeTracksOnlyWhenPickedTogether() throws {
        let sandbox = try makeSandboxDirectory("PhoneLists")
        let list = sandbox.appendingPathComponent("Book.m3u")
        let sheet = sandbox.appendingPathComponent("Book.cue")
        let track = sandbox.appendingPathComponent("01.mp3")
        try Data("01.mp3".utf8).write(to: list)
        try Data("FILE \"01.mp3\" MP3\n TRACK 01 AUDIO\n INDEX 01 00:00:00".utf8).write(to: sheet)
        try Data([1]).write(to: track)
        for selection in [[list, sheet], [track, sheet, list]] {
            let copies = try scratchCopies(selection, in: sandbox)
            let playlist = try XCTUnwrap(copies.first(where: M3UPlaylist.isPlaylist))
            let cue = try XCTUnwrap(copies.first(where: CueSheet.isCueSheet))
            let resolution = try M3UPlaylist.read(at: playlist).resolve(inFolder: playlist.deletingLastPathComponent())
            let files = try CueSheetArrangement.resolvedFiles(of: CueSheet.read(at: cue), at: cue)
            XCTAssertEqual(copies.count, 2)
            if selection.contains(track) {
                XCTAssertEqual(resolution.tracks.map(\.path), ["01.mp3"])
                let arranged = try CueSheetArrangement.arranging(sheetAt: cue, measure: { _ in [:] })
                XCTAssertEqual(arranged.files.map(\.path), ["01.mp3"])
                XCTAssertEqual(arranged.segments.count, 1)
            } else {
                XCTAssertEqual(resolution.skipped.map(\.reason), [.missing])
                XCTAssertEqual(files.skipped.map(\.reason), [.missing])
            }
        }
    }

    /// A late download in a subfolder, the same title in another location,
    /// and a traversal attempt. Neither a sibling nor an unlisted track is lost.
    func testPlaylistTreesPreserveOrderAndKeepOtherBooksSeparate() throws {
        let sandbox = try makeSandboxDirectory("PhonePlaylistTrees")
        let first = sandbox.appendingPathComponent("A/Book.m3u8")
        let second = sandbox.appendingPathComponent("B/Book.m3u8")
        let track = sandbox.appendingPathComponent("A/Disc 2/01.mp3")
        let other = sandbox.appendingPathComponent("B/Disc 2/01.mp3")
        let extra = sandbox.appendingPathComponent("A/extra.mp3")
        let start = sandbox.appendingPathComponent("A/start.mp3")
        for file in [track, other] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try Data("Disc%202/01.mp3\n#EXTINF:5,Return\nstart.mp3".utf8).write(to: first)
        try Data("Disc 2/01.mp3\n%2e%2e/A/extra.mp3".utf8).write(to: second)
        try Data([1]).write(to: track)
        try Data([2]).write(to: other)
        try Data([3]).write(to: extra)
        try Data([4]).write(to: start)
        let copies = try scratchCopies([other, start, first, extra, second, track], in: sandbox)
        XCTAssertEqual(copies.map(\.lastPathComponent), ["Book.m3u8", "extra.mp3", "Book.m3u8"])
        let a = try XCTUnwrap(copies.first)
        let b = try XCTUnwrap(copies.last)
        let one = try M3UPlaylist.read(at: a).resolve(inFolder: a.deletingLastPathComponent())
        let two = try M3UPlaylist.read(at: b).resolve(inFolder: b.deletingLastPathComponent())
        XCTAssertEqual(one.tracks.map(\.path), ["Disc 2/01.mp3", "start.mp3"])
        XCTAssertEqual(one.tracks.last?.title, "Return")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(one.tracks.first).url), Data([1]))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(two.tracks.first).url), Data([2]))
        XCTAssertEqual(two.skipped.map(\.reason), [.outsideFolder])
    }

    /// PLS and XSPF use the same resolver. A stream must not claim audio.
    func testOtherListsUseSharedReadersAndLeaveUnrelatedTracks() throws {
        let sandbox = try makeSandboxDirectory("PhoneOtherLists")
        let files = ["list.pls", "list.xspf", "live.m3u8", "a.mp3", "b.mp3", "c.mp3"].map {
            sandbox.appendingPathComponent($0)
        }
        let contents = [
            "[playlist]\nFile1=a.mp3", "<playlist xmlns=\"http://xspf.org/ns/0/\"><trackList><track><location>b.mp3</location></track></trackList></playlist>",
            "#EXT-X-VERSION:3\nc.mp3", "a", "b", "c"
        ]
        for (file, content) in zip(files, contents) { try Data(content.utf8).write(to: file) }
        // A stream still claims no local track if another selection fails.
        for chosen in [files, files + [sandbox.appendingPathComponent("missing.mp3")]] {
            let copies = try scratchCopies(chosen, in: sandbox)
            XCTAssertEqual(copies.map(\.lastPathComponent), ["list.pls", "list.xspf", "live.m3u8", "c.mp3"])
        }
    }
}

extension PhoneImportCopyTests {
    /// Reject missing tracks before an import stages a shortened book. Both
    /// readers use the same advice and keep duplicates out of the count.
    func testAnIncompleteListNamesTheGapAndBothWaysToRetry() throws {
        let sandbox = try makeSandboxDirectory("PhoneMissingTracks")
        let list = sandbox.appendingPathComponent("Parts.m3u")
        let track = sandbox.appendingPathComponent("one.mp3")
        let cue = sandbox.appendingPathComponent("Parts.cue")
        try Data("one.mp3\none.mp3\ntwo.mp3\nthree.mp3".utf8).write(to: list)
        try Data([1]).write(to: track)
        try Data("FILE two.mp3 MP3\n TRACK 01 AUDIO\n INDEX 01 00:00:00".utf8).write(to: cue)
        XCTAssertEqual(PhoneImportWording.starting([list, track]), "Importing 2 files")
        let copies = try scratchCopies([list, track, cue], in: sandbox)
        let copied = try XCTUnwrap(copies.first)
        let sheet = try XCTUnwrap(copies.last)
        let skipped = try M3UPlaylist.read(at: copied).resolve(inFolder: copied.deletingLastPathComponent()).skipped
        XCTAssertThrowsError(try PhoneImportRefusal.requireTracks(skipped)) { error in
            XCTAssertEqual(error as? PhoneImportRefusal, .missingTracks(count: 2, first: "two.mp3"))
        }
        XCTAssertNoThrow(try PhoneImportRefusal.requireTracks(skipped.filter { $0.reason == .listedBefore }))
        XCTAssertThrowsError(try CueSheetArrangement.arranging(
            sheetAt: sheet, checkingFiles: PhoneImportRefusal.requireTracks, measure: { _ in [:] }
        )) { error in
            XCTAssertEqual(error as? PhoneImportRefusal, .missingTracks(count: 1, first: "two.mp3"))
        }
        let advice = PhoneImportRefusal.missingTracks(count: 1, first: "two.mp3").sentence(naming: "Parts")
        XCTAssertEqual(advice, "“Parts” is missing 1 file, starting with “two.mp3”. To add the whole book, choose all its files together or use Import Folder…")
        #if os(iOS)
        for url in copies {
            XCTAssertThrowsError(try FileImportService.importChosenFile(from: url, toFolder: "", observer: nil)) { error in
                XCTAssertTrue(error.localizedDescription.contains("two.mp3"), error.localizedDescription)
                XCTAssertTrue(error.localizedDescription.contains("Import Folder…"), error.localizedDescription)
            }
        }
        #endif
    }
}

extension PhoneImportCopyTests {
    /// A correction can arrive first. Never give it to an MP3, to a
    /// different folder's book, or a second time to the import queue.
    func testCorrectionFollowsOnlyItsWavPackFile() throws {
        let sandbox = try makeSandboxDirectory("PhoneCorrection")
        let other = try makeSandboxDirectory("PhoneOtherCorrection")
        let wv = sandbox.appendingPathComponent("Interview.wv")
        let mp3 = sandbox.appendingPathComponent("Interview.mp3")
        let correction = sandbox.appendingPathComponent("interview.WVC")
        let orphan = other.appendingPathComponent("Interview.wvc")
        for file in [wv, mp3, correction, orphan] { try Data([1]).write(to: file) }
        let copies = try scratchCopies([correction, mp3, orphan, wv], in: sandbox)
        XCTAssertEqual(copies.map(\.lastPathComponent), ["Interview.mp3", "Interview.wvc", "Interview.wv"])
        let audio = try XCTUnwrap(copies.last)
        let companion = try XCTUnwrap(OwnAudioConverter.companion(of: audio))
        XCTAssertEqual(companion.lastPathComponent, "Interview.wvc")
        XCTAssertFalse(copies.contains(companion))
        let alone = try XCTUnwrap(copies.first { $0.pathExtension == "wvc" })
        XCTAssertEqual(PhoneImportWording.starting([wv, correction]), "Importing 2 files")
        XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: ["X.wvc", "X.wv", "X.WVC"]), [1, 1, 2])
        XCTAssertEqual(PhoneImportCopyPlan.folderSharing(forItemsNamed: ["X.mp3", "X.wvc"]), [0, 1])
        // The same selection reaches the Mac without a phone scratch copy.
        // Give the other folder its own recording. Its name agrees even
        // on a case-sensitive disk. The first recording is now unselected.
        let otherAudio = other.appendingPathComponent("Interview.wv")
        try Data([1]).write(to: otherAudio)
        let chosen = [orphan, mp3, correction, otherAudio]
        XCTAssertEqual(LibraryViewModel.bookSources(chosen).books, [mp3, correction, otherAudio])
        XCTAssertEqual(LibraryViewModel.bookSources([correction, mp3]).books, [correction, mp3])
        XCTAssertNotEqual(companion, alone)
        XCTAssertThrowsError(try FileImportService.importChosenFile(from: alone, toFolder: "", observer: nil)) {
            XCTAssertEqual($0.localizedDescription, "“Interview” is a correction file. Choose it together with the .wv file of the same name.")
        }
    }
}

extension PhoneImportCopyTests {
    /// The same scratch copies reach importChosenFile from the picker and
    /// Open In. Keep a standalone web page readable even when named index.
    func testLonePackageIndexesExplainImportFolderButOrdinaryHTMLStillOpens() throws {
        let sandbox = try makeSandboxDirectory("PhoneIndexes")
        let navigation = try XCTUnwrap(DAISYPackageFixtures.navigationBook["ncc.html"])
        let files = [
            ("Book.bopf", "<package/>"),
            ("ncc.html", navigation),
            ("NCC.HTM", navigation),
            ("package.opf", "<package xmlns=\"http://www.idpf.org/2007/opf\"><manifest/></package>"),
            ("index.html", "<html><head><link rel=publication href=package.opf></head></html>")
        ]
        let sources = try files.map { name, contents in
            let url = sandbox.appendingPathComponent(name)
            try Data(contents.utf8).write(to: url)
            return url
        }
        let copies = try scratchCopies(sources, in: sandbox)
        XCTAssertEqual(copies.count, files.count)
        for file in copies {
            XCTAssertEqual(FileImportService.indexFileAction(for: file, onPhone: true), .refuseChooseTheFolder)
            #if os(iOS)
            XCTAssertThrowsError(try FileImportService.importChosenFile(from: file, toFolder: "", observer: nil)) {
                XCTAssertTrue($0.localizedDescription.contains("Import Folder…"), $0.localizedDescription)
            }
            #endif
        }
        let index = try XCTUnwrap(copies.last)
        try Data("<html><body>Reading hours</body></html>".utf8).write(to: index)
        XCTAssertEqual(FileImportService.indexFileAction(for: index, onPhone: true), .importAsFile)
    }

    /// A whole DAISY book, even in a folder with an index-like name,
    /// still brings its chapters. Only a lone phone selection is refused.
    func testDAISYNavigationFileKeepsTheFolderAndMacRoutes() throws {
        let sandbox = try makeSandboxDirectory("PhoneDAISY")
        let folder = try DAISYPackageFixtures.writeFolder(
            DAISYPackageFixtures.navigationBook, named: "NCC.HTM", in: sandbox
        )
        let navigation = folder.appendingPathComponent("ncc.html")
        XCTAssertEqual(FileImportService.indexFileAction(for: navigation, onPhone: false), .importAsFile)
        XCTAssertEqual(FileImportService.indexFileAction(for: navigation, onPhone: true), .refuseChooseTheFolder)
        let copy = try XCTUnwrap(scratchCopies([folder], in: sandbox).first)
        XCTAssertEqual(FileImportService.indexFileAction(for: copy, onPhone: true), .importAsFile)
        let book = try DAISYPackageInventory.make(for: copy)
        XCTAssertEqual(book.paths, DAISYPackageFixtures.navigationBookFiles)
        XCTAssertTrue(book.missingPaths.isEmpty)
    }

    #if os(iOS)
    /// The Files picker asks for the types the iPhone registers for Open In.
    func testPickerOffersCompanionsAndLists() {
        let offered = Set(FileImportService.supportedTypes.map(\.identifier))
        for identifier in ["com.textmouth.bopf-package", "com.textmouth.wavpack-correction",
                           "com.textmouth.pls-playlist", "com.textmouth.xspf-playlist",
                           "com.textmouth.cue-sheet", "com.textmouth.opf-package", "public.html", "public.m3u-playlist"] {
            XCTAssertTrue(offered.contains(identifier), identifier)
        }
    }
    #endif
}

#if os(iOS)
extension PhoneImportCopyTests {
    /// Follow a real selection into the library and an Open In request into
    /// the reader recorder. The chapter names must come from the lists.
    func testPickerAndOpenInPublishOnlyTheListedBooksWithTheirChapters() throws {
        let model = try makeLibraryForImports()
        let opened = OpenedBooks(recordingFor: model)
        let folder = try makeSandboxDirectory("PhoneListChapters")
        let first = folder.appendingPathComponent("one.wav")
        let second = folder.appendingPathComponent("two.wav")
        try ToneWriting.writeWAVE([.silence(2)], to: first, sampleRate: 44_100)
        try ToneWriting.writeWAVE([.silence(1)], to: second, sampleRate: 44_100)
        let list = folder.appendingPathComponent("Parts.m3u")
        try Data("#EXTM3U\n#EXTINF:1,Intro\ntwo.wav\n#EXTINF:2,Interview\none.wav\n".utf8).write(to: list)
        let picked = try scratchCopies([first, list, second], in: folder)
        let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: .readingList, folderPath: ""))
        PhoneImportCopier.handOver(picked, protected: [], to: .library(request), into: model) {}
        waitForQueuedImports(in: model)
        XCTAssertEqual(model.library.books.count, 1, model.errorMessage ?? "")
        let playlistBook = try XCTUnwrap(model.readingListBooks.first)
        // The phone's copied list must also play on without a pause (B306).
        let loaded = try BookContentAnalysisService.load(book: playlistBook)
        XCTAssertEqual(loaded.content.chapters.map(\.title), ["Intro", "Interview"])
        XCTAssertEqual(loaded.index.audioLayout, .multiFile)
        XCTAssertEqual(ChapterPauses.betweenTracks(of: loaded.index, inAudioFolder: playlistBook.bookFileURL), .none)
        XCTAssertTrue(opened.ids.isEmpty)

        let cue = folder.appendingPathComponent("Interview.cue")
        try Data("""
        FILE "one.wav" WAVE
          TRACK 01 AUDIO
            TITLE "Question"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Answer"
            INDEX 01 00:01:00
        """.utf8).write(to: cue)
        let sent = try scratchCopies([cue, first], in: folder)
        PhoneImportCopier.handOver(sent, protected: [], to: .opened(.importAndOpen), into: model) {}
        waitForQueuedImports(in: model)
        XCTAssertEqual(model.library.books.count, 2, model.errorMessage ?? "")
        let cueBook = try XCTUnwrap(model.library.books.first { $0.id != playlistBook.id })
        XCTAssertEqual(opened.ids, [cueBook.id])
        XCTAssertEqual(try BookContentAnalysisService.load(book: cueBook).content.chapters.map(\.title), ["Question", "Answer"])
    }

    /// A folder chosen with Import Folder… is imported from its copy alone, so TextMouth's access to the folder may end
    /// with the copying: an unpacked workbook whose folder is gone by then arrives whole. A folder that holds no book is
    /// refused by its own name, in the Mac's words (FU39).
    func testAChosenFolderIsImportedFromItsCopyAlone() throws {
        let model = try makeLibraryForImports()
        let sandbox = try makeSandboxDirectory("PhoneChosenFolders")
        let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: .folders, folderPath: ""))
        /// Copies a folder of `files` as the picker's choice, removes the folder, and imports the copy.
        func importFolder(of files: [String: String], named name: String) throws {
            let folder = try DAISYPackageFixtures.writeFolder(files, named: name, in: sandbox)
            let copies = try scratchCopies([folder], in: sandbox)
            try FileManager.default.removeItem(at: folder)
            PhoneImportCopier.handOver(copies, protected: [], to: .library(request), into: model) {}
            waitForQueuedImports(in: model)
        }

        try importFolder(of: excelFolderFiles(), named: "Tide Tables")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        let book = try XCTUnwrap(model.library.books.first)
        XCTAssertEqual(book.title, "Tide Tables")
        XCTAssertEqual(book.format, .spreadsheet)
        XCTAssertTrue(try openedContent(of: book).allText.contains(PublicationFolderFixtures.workbookSentence))

        try importFolder(of: ["notes.txt": "Nothing to read here."], named: "Harbor Notes")
        XCTAssertEqual(model.errorTitle, ImportProgressWording.nothingImportedTitle)
        XCTAssertEqual(
            model.errorMessage,
            "Could not import “Harbor Notes”. Checking its format failed: “Harbor Notes” holds no unpacked book "
                + "and no audio tracks to import as one book. It holds 1 .txt file."
        )
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
    }
}
#endif
