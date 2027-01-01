import Foundation

// BookDataTravel.swift: the one table that says, of every piece of data a book has, whether it
// travels with the book to the listener's other devices or stays on this one (FU25). The user's
// rule: "everything is generalized to travel with its book". A key of the library's row, a key of
// the package's record, or a file of the package that this table does not name fails
// `BookDataTravelTests`, so nobody adds per-book data without deciding.
// research/SYNC-BOOK-DATA-2026-11-30.md is the inventory this table was written from.

/// Whether each piece of a book's data travels, and how. Pure: a table and its look-ups.
enum BookDataTravel {
    /// What carries a piece of data to another device.
    enum Carrier: Equatable, Sendable {
        /// One of the book's typed registers (`SyncBookField`).
        case register(SyncBookField)
        /// The book's bookmarks, one register each (`SyncKey.bookmark`).
        case bookmarks
        /// A shared value, by its name (`BookSharedValues`, `SyncKey.bookValue`): the general
        /// register a per-book choice travels by with no sync code of its own.
        case sharedValue(String)
        /// The details any book may have, a shared value each (`BookSharedValues.details`).
        case details
        /// The content a book's first row on another device is made from (`SyncContent`).
        case content
        /// The package's files (B37, `StoreBackup.travels`).
        case files
    }

    /// The decision for one piece of data.
    enum Verdict: Equatable, Sendable {
        /// It travels, by `Carrier`.
        case travels(Carrier)
        /// It stays on this device, for the reason given (a sentence for the reader of this table).
        case stays(String)

        /// Whether the data travels.
        var travels: Bool {
            if case .travels = self { return true }
            return false
        }
    }

    // MARK: Reasons shared by several keys

    private static let derived = "Each device reads it from the book's own file." // l10n: no (a reason for developers)
    private static let ownPath = "A path or a name on one device." // l10n: no (a reason for developers)
    private static let ownHistory = "This device's own playback history; the place and last opened travel." // l10n: no (a reason for developers)
    private static let feedItem = "A feed's items are each device's own downloads (FR56)." // l10n: no (a reason for developers)
    private static let bookkeeping = "The record's own bookkeeping on this device." // l10n: no (a reason for developers)

    // MARK: The library's row

    /// Every key of a library row (`Book.knownKeyNames`), with its verdict.
    static let rowKeys: [String: Verdict] = [
        "id": .travels(.register(.presence)),
        "title": .travels(.register(.title)),
        "author": .travels(.register(.author)),
        "format": .travels(.content),
        "filePath": .stays(ownPath),
        "md5Hash": .travels(.content),
        "audioImportHash": .travels(.content),
        "folderPath": .travels(.register(.folder)),
        "dateAdded": .travels(.content),
        "lastOpened": .travels(.register(.lastOpened)),
        "readingPosition": .travels(.register(.position)),
        "bookmarks": .travels(.bookmarks),
        "totalWordCount": .travels(.content),
        "totalCharacterCount": .stays(derived),
        "tmbDirectoryName": .stays(ownPath),
        "sourceFilePath": .stays(ownPath),
        "lastPlaybackStarted": .stays(ownHistory),
        "lastPlaybackStopped": .stays(ownHistory),
        "localVoiceID": .travels(.register(.voice)),
        "localWPM": .travels(.register(.rate)),
        "localHeadingPause": .travels(.sharedValue("headingPause")),
        "localPitch": .travels(.register(.pitch)),
        "skippedHeadingIDs": .travels(.register(.skippedHeadings)),
        "skippedHeadings": .travels(.register(.skippedHeadings)),
        "waitingSkippedHeadings": .travels(.register(.skippedHeadings)),
        "localEndOfBookBehavior": .travels(.register(.endOfBook)),
        "localSkipForwardUnit": .travels(.register(.skipForward)),
        "localSkipBackwardUnit": .travels(.register(.skipBackward)),
        "formattedTextScope": .travels(.sharedValue("formattedTextScope")),
        "manualSortOrder": .stays("The manual order needs order keys, as the reading list has; a feature of its own."), // l10n: no (a reason for developers)
        "audioDuration": .travels(.content),
        "audioAlbum": .travels(.register(.album)),
        "audioGenre": .travels(.register(.genre)),
        "audioYear": .travels(.register(.year)),
        "epubPublisher": .travels(.register(.publisher)),
        "epubPublicationDate": .travels(.register(.publicationDate)),
        "epubISBN": .travels(.details),
        "epubLanguage": .travels(.details),
        "epubIdentifier": .stays(derived),
        "epubVersion": .stays(derived),
        "cacheFormatVersion": .stays(derived),
        "contentIndexVersion": .stays(derived),
        "textCacheFingerprint": .stays(derived),
        "editedText": .stays("It describes this device's content.md; the edit itself travels as a file of the package."), // l10n: no (a reason for developers)
        "pageReaderVersion": .stays(derived),
        "metadataReaderVersion": .stays(derived),
        "handEdits": .stays("Each detail's register says whether a person made it (`SyncEntry.byHand`)."), // l10n: no (a reason for developers)
        // FR110 and FR114: the series, the book's number there, and the narrator.
        "details": .travels(.details),
        "feedLink": .stays(feedItem),
        "brailleTable": .travels(.sharedValue("brailleTable")),
        "brailleTableVersion": .travels(.sharedValue("brailleTable")),
        "brailleTableOrigin": .travels(.sharedValue("brailleTable")),
        "brailleFileCode": .travels(.sharedValue("brailleFileCode")),
        "textEncoding": .travels(.sharedValue("textEncoding")),
        "textEncodingSource": .travels(.sharedValue("textEncoding")),
        "htmlReading": .travels(.sharedValue("htmlReading")),
        // B26: how a book's tables are read, which decides its text and so every place in it.
        "tableReading": .travels(.sharedValue("tableReading")),
        // DR15 and DR16: what is read of its margins, which decides its text too.
        "marginReading": .travels(.sharedValue("marginReading")),
        // Until Add from URL phase 2 brings its `source` register (FR69), whose address and reload travel.
        // The address and the reload schedule travel by the source register (FR69); what a server said of
        // a web copy (validators, digests, check times) stays each device's own (`SyncBookField.source`).
        "webSource": .travels(.register(.source)),
    ]

    // MARK: The package's record

    /// The record's keys that are a row's key under another name.
    private static let recordTwins: [String: String] = [
        "bookID": "id",
        "publisher": "epubPublisher",
        "publicationDate": "epubPublicationDate",
        "isbn": "epubISBN",
        "language": "epubLanguage",
    ]

    /// The record's keys that no row holds.
    private static let recordOnlyKeys: [String: Verdict] = [
        "originalFileName": .stays(ownPath),
        "movedToLibrary": .stays(feedItem),
        "isNew": .stays(bookkeeping),
        "revision": .stays(bookkeeping),
        "transcript": .stays("A note of the transcript's file, which travels; each device writes its own."), // l10n: no (a reason for developers)
    ]

    /// The verdict for the key `name` of a package record's metadata or state (`BookMetadata`,
    /// `BookState`): its own, or that of the row's key it mirrors. Nil for a key nobody classified.
    static func verdict(forRecordKey name: String) -> Verdict? {
        recordOnlyKeys[name] ?? rowKeys[recordTwins[name] ?? name]
    }

    // MARK: The package's files

    /// The files and folders TextMouth itself keeps at the top of a package, beside the book's own
    /// files, by name; the kept copies whose names end in a time are matched by `verdict(forFile:)`.
    /// A feature that adds a file to a package adds its name here.
    static let ownFileNames: [String] = [
        TextMouthPaths.bookInfoFileName,
        TextMouthPaths.contentIndexFileName,
        TextMouthPaths.contentMarkdownFileName,
        TextMouthPaths.transcriptFileName,
        TextMouthPaths.transcriptBeforeCleanupFileName,
        TextMouthPaths.pictureDescriptionsFileName,
        TextMouthPaths.pictureDescriptionsBeforeDescribingFileName,
        TextMouthPaths.podcastChaptersFileName,
        TextMouthPaths.podcastChaptersSetAsideFileName,
        TextMouthPaths.cachedAudioFolderName,
        TextMouthPaths.removedFromLibraryMarkerName,
        BookOrigin.fileName,
        BookOrigin.originalTakeFileName,
        AudioEditPackage.folderName,
        StorePointer.fileName,
        EditedTextTravel.fileName,
    ]

    /// The verdict for the entry `name` at the top of a package. A name that can be the book's own
    /// file travels, as do the files TextMouth keeps beside it for the listener; a hidden name this
    /// table does not know is nil, which the classification test refuses.
    static func verdict(forFile name: String) -> Verdict? {
        switch name {
        case TextMouthPaths.bookInfoFileName:
            return .stays("The device's own record; what it holds travels by the registers.") // l10n: no (a reason for developers)
        case TextMouthPaths.contentIndexFileName, TextMouthPaths.contentMarkdownFileName:
            return .stays(derived)
        case TextMouthPaths.cachedAudioFolderName:
            return .stays("Prepared speech is a cache, made again.") // l10n: no (a reason for developers)
        case TextMouthPaths.removedFromLibraryMarkerName, StorePointer.fileName, ".DS_Store":
            return .stays("This device's own state of the package.") // l10n: no (a reason for developers)
        case TextMouthPaths.podcastChaptersSetAsideFileName, EditedTextTravel.fileName:
            return .travels(.files)
        default:
            break
        }
        if TextMouthPaths.isKeptTextCopy(name) {
            return .stays("A safety copy of text saved on this device.") // l10n: no (a reason for developers)
        }
        // The same rule leaves out a copy of an edit history inside audioEdits (`StoreBackup.isDeviceCopy`).
        if StoreBackup.isDeviceCopy(name) {
            return .stays("A copy this device keeps for itself: the descriptions a describing run replaced, or a file it could not use.") // l10n: no (a reason for developers)
        }
        if name.hasPrefix(ProtectionRemoval.temporaryPrefix) {
            return .stays("A book without its password never leaves the library (FR41).") // l10n: no (a reason for developers)
        }
        // Hidden, and not one of the names above: nobody decided.
        if name.hasPrefix(".") { return nil }
        // The book's own files, and what TextMouth keeps beside them for the listener: the transcript,
        // the descriptions, the chapters, a recording's origin and take, the audio edits.
        return .travels(.files)
    }
}
