import Foundation

/// The names of the files and folders TextMouth keeps in a book's package (a
/// .tmb folder) beside the book's own content, and the tests a package's
/// entries are told by. A parser that reads a package's folder (a DAISY
/// book's inventory, an audiobook's tracks) must pass over TextMouth's own
/// files, so the names live with the parsers, below the app (FR76).
/// `TextMouthPaths`, `BookOrigin`, `AudioEditPackage`, `RecordingTakeFiles`,
/// `LibraryIndexQuarantine`, and `FileImportService` keep their names for
/// them as one-line aliases, so the app reads the same values.
package enum PackageFileNames {
    /// Name of a package's record, which holds its book's metadata, state,
    /// and bookmarks. See `BookInfo`.
    package static let bookInfoFileName = "bookInfo.json"

    /// Name of the file holding a package's content index (PERF15), beside
    /// bookInfo.json, which no longer holds it. See `BookInfo`.
    package static let contentIndexFileName = "contentIndex.json"

    /// Name of the marker recording that a package's book was removed from
    /// the library while the package stayed on disk. See
    /// `RemovedFromLibraryMarker`.
    package static let removedFromLibraryMarkerName = "removedFromLibrary.json"

    /// Name of a package's text as the reader reads it: a text book's
    /// cached Markdown, or a transcribed audiobook's transcript text.
    package static let contentMarkdownFileName = "content.md"

    /// Older sync readers ignore changes to any path starting this way,
    /// even when the part after the dot is a book's extension (B141).
    package static func hasTextCachePrefix(_ path: String) -> Bool {
        path.hasPrefix(contentMarkdownFileName + ".")
    }

    /// Name of a transcribed audiobook's transcript inside its package
    /// (FR05). See `Transcript` and `TranscriptStore`.
    package static let transcriptFileName = "transcript.json"

    /// The marker between content.md's name and the time in the name of a
    /// copy Edit Text keeps of the user's edited text beside it (FR05), as
    /// in "content.md.edited-20261004T123012Z" (`BookTextEditSessions`).
    /// Such a copy is TextMouth's own file, never part of the book
    /// (`isPackageContentName`).
    package static let keptTextCopyMarker = ".edited-"

    /// Whether `name`, an entry at the top of a package, is a copy Edit Text
    /// kept of the user's edited text (`keptTextCopyMarker`).
    package static func isKeptTextCopy(_ name: String) -> Bool {
        name.hasPrefix(contentMarkdownFileName + keptTextCopyMarker)
    }

    /// A pre-replacement record or index kept beside a later save.
    package static func isKeptMetadataCopy(_ name: String) -> Bool {
        name.hasPrefix(bookInfoFileName + keptTextCopyMarker)
            || name.hasPrefix(contentIndexFileName + keptTextCopyMarker)
    }

    /// A local file that might be an edit or an earlier download. The
    /// digest makes a second attempt reuse the same copy after a stop.
    package static let keptDownloadPrefix = "storeCopy" + keptTextCopyMarker

    /// Reserve only the exact name, never a book whose title happens
    /// to start with the same words.
    package static func isKeptDownload(_ name: String) -> Bool {
        guard name.hasPrefix(keptDownloadPrefix) else { return false }
        let digest = name.dropFirst(keptDownloadPrefix.count)
        return digest.count == 64 && digest.allSatisfy(\.isHexDigit)
    }

    /// Whether `name`, an entry at the top of a package, is a copy kept
    /// beside a later save of any of the book's files: its text, its
    /// transcript, its record, its index, or a file found during download.
    /// It goes along when another package takes the place of this one.
    package static func isKeptCopy(_ name: String, source: String? = nil) -> Bool {
        guard isKeptTextCopy(name) || isKeptMetadataCopy(name)
                || name.hasPrefix(transcriptFileName + keptTextCopyMarker) || isKeptDownload(name) else { return false }
        // A folder document owns its descendants too.
        return !isSource(topLevelName(name), of: source)
    }

    /// Top-level name of a package entry or a manifest's relative path.
    package static func topLevelName(_ path: String) -> String {
        path.split(separator: "/", maxSplits: 1).first.map(String.init) ?? path
    }

    /// A row, record or manifest can name a book imported before these
    /// names were reserved. Protect its file even on case-insensitive volumes.
    package static func isSource(_ name: String, of source: String?) -> Bool {
        source?.caseInsensitiveCompare(name) == .orderedSame
    }

    /// Name of the transcript a cleanup replaced, kept beside it so Undo
    /// Cleanup can put it back (FR05, `TranscriptStore.cleanUp`).
    package static let transcriptBeforeCleanupFileName = transcriptFileName + ".before-cleanup"

    /// Name of a book's picture descriptions inside its package. See
    /// `PictureDescriptionRecord` and `PictureDescriptionStore`.
    package static let pictureDescriptionsFileName = "descriptions.json"

    /// Name of the picture descriptions that describing a book again
    /// replaced, kept beside them so that it can be undone
    /// (`PictureDescriptionStore.write(_:into:keepingPrevious:)`).
    package static let pictureDescriptionsBeforeDescribingFileName = pictureDescriptionsFileName + ".before-describing"

    /// Whether `name`, an entry at the top of a package, is the book's
    /// picture descriptions, the descriptions kept before it was described
    /// again, or a copy kept beside them of ones that could not be used
    /// (`PictureDescriptionStore`, as in
    /// "descriptions.json.unreadable-20261128T101500Z"): TextMouth's own
    /// files, never part of the book (`isPackageContentName`).
    package static func isPictureDescriptionsFile(_ name: String) -> Bool {
        name == pictureDescriptionsFileName || name == pictureDescriptionsBeforeDescribingFileName
            || name.hasPrefix(pictureDescriptionsFileName + unreadableCopyMarker)
    }

    /// Whether `name`, an entry at the top of a package, is the audiobook's
    /// transcript, the transcript kept before its cleanup, or a copy kept
    /// beside a later save or one that could not be used (`TranscriptStore`, as in
    /// "transcript.json.unreadable-20261004T101500Z"): TextMouth's own
    /// files, never part of the book (`isPackageContentName`).
    package static func isTranscriptFile(_ name: String, source: String? = nil) -> Bool {
        name == transcriptFileName || name == transcriptBeforeCleanupFileName
            || name.hasPrefix(transcriptFileName + unreadableCopyMarker)
            || (name.hasPrefix(transcriptFileName + keptTextCopyMarker) && !isSource(name, of: source))
    }

    /// Name of a podcast episode's chapters, kept beside its audio in its
    /// package by its download (FMT25), in the normalized form
    /// `PodcastChapters.normalizedJSON()` writes, and read when the audio is
    /// analyzed (`BookContentAnalysisService.analyzeAudio`). TextMouth's own
    /// file, never part of the book (`isPackageContentName`).
    package static let podcastChaptersFileName = "podcastChapters.json"

    /// Whether `name`, relative to the package, is a top-level Kindle
    /// page file (`.apnx`, in any capitals; `KindlePageFile`), kept beside the
    /// book's copy so later reads find its printed page numbers (DR13) and
    /// never part of the book's own content (`isPackageContentName`).
    package static func isKindlePageFile(_ name: String) -> Bool {
        !name.contains("/") && (name as NSString).pathExtension.lowercased() == KindlePageFile.fileExtension
    }

    /// The name of the folder inside a .tmb package holding the speech
    /// prepared for the book (`TextMouthPaths.cachedAudioDir(in:)`). Packages on disk use
    /// it, so it never changes.
    package static let cachedAudioFolderName = "cachedAudio"

    /// Separates a file's own name from the timestamp in the name of the copy
    /// kept of it when it could not be used, as in
    /// "transcript.json.unreadable-20261004T101500Z": the library index's
    /// marker (`LibraryIndexQuarantine.nameMarker`), which a package's
    /// transcript and picture descriptions use too.
    package static let unreadableCopyMarker = ".unreadable-"

    /// The file name of a recording's origin record at the package root (`BookOrigin`).
    package static let originFileName = "origin.json"

    /// The file name of a recording's original take at the package root (`BookOrigin`).
    package static let originalTakeFileName = "original-take.caf"

    /// The folder at the package root holding the audio edit history (`AudioEditPackage`).
    package static let audioEditsFolderName = "audioEdits"

    /// The folder, inside `audioEditsFolderName`, of punch-in takes.
    package static let audioEditTakesFolderName = "takes"

    /// The extension of every recording take's file (`RecordingTakeFiles`).
    package static let recordingTakeExtension = "caf"

    /// Whether the entry `name` in a package can be the book's own content:
    /// anything that is not hidden and is not one of the files TextMouth
    /// keeps beside the content (bookInfo.json and the content index beside
    /// it, the content.md text cache and the copies Edit Text keeps of it, a
    /// recording's origin record and its original take (`BookOrigin`), the
    /// audio edit history's folder (`AudioEditPackage`), an audiobook's
    /// transcript and the copies kept of an unusable one
    /// (`isTranscriptFile`), a podcast episode's chapters
    /// (`podcastChaptersFileName`), the book's picture
    /// descriptions and the copies kept of them
    /// (`isPictureDescriptionsFile`), a Kindle book's page file
    /// (`isKindlePageFile`), the cachedAudio folder,
    /// and the removal marker).
    package static func isPackageContentName(_ name: String, source: String? = nil) -> Bool {
        !name.hasPrefix(".")
            && name != bookInfoFileName
            && name != contentIndexFileName
            && name != contentMarkdownFileName
            && name != originFileName
            && name != originalTakeFileName
            && name != audioEditsFolderName
            && name != cachedAudioFolderName
            && name != removedFromLibraryMarkerName
            && name != podcastChaptersFileName
            && !isKeptCopy(name, source: source)
            && !isTranscriptFile(name, source: source)
            && !isPictureDescriptionsFile(name)
            && !isKindlePageFile(name)
    }

    /// Whether the entry at `path` in an archive lies inside a TextMouth
    /// package: whether a folder on its path is named .tmb, in any capitals.
    /// An archive holding a package is a batch (`FileImportService.importZip`), in which the
    /// package imports with its record, so it is neither an audiobook's
    /// tracks (`LibraryViewModel.isAudioZip(url:)`) nor one DAISY book
    /// (`DAISYParser.isDAISYZip(url:)`), whatever the package holds. A file
    /// named like a package is not a folder on any path.
    package static func liesInTMBPackage(_ path: String) -> Bool {
        // Every part but the last names a folder; a folder entry's path
        // ends in "/", so its own name is a part before the last, "".
        path.split(separator: "/", omittingEmptySubsequences: false)
            .dropLast()
            .contains { (String($0) as NSString).pathExtension.lowercased() == "tmb" }
    }

    /// Whether `name` is a hidden file named by a UUID, as TextMouth names a file that it is still writing in a package:
    /// the audio of an edit or a conversion, and an EPUB with its new metadata. A stop leaves it there, as large as the
    /// book.
    package static func isHalfWritten(_ name: String) -> Bool {
        name.hasPrefix(".") && UUID(uuidString: String(name.dropFirst().prefix(36))) != nil
    }

    /// Whether `name`, one of the book's files `names`, is the EPUB that a TextMouth before 0.6.11 was writing there with
    /// new metadata when it was stopped (B182): a UUID and ".epub", beside an EPUB of another name. It is never the
    /// book's file. A listener's own file can have such a name too, so the name alone is no reason to delete one.
    package static func isStrayEPUB(_ name: String, among names: [String]) -> Bool {
        /// Whether `name` is one that such a save gave.
        func isGiven(_ name: String) -> Bool {
            guard name.hasSuffix(".epub") else { return false }
            let identifier = String(name.dropLast(5))
            return UUID(uuidString: identifier)?.uuidString == identifier
        }
        return isGiven(name) && names.contains { !isGiven($0) && ($0 as NSString).pathExtension.lowercased() == "epub" }
    }

    /// What every staged package's name starts with: an import stages its
    /// book in a hidden package beside the library's (`ImportStaging`).
    package static let stagedPackageNamePrefix = ".import-"
    /// What every staged package's name ends with.
    package static let stagedPackageNameSuffix = ".tmb"

    /// Whether `name` is one an import gives its staged package:
    /// `.import-`, a UUID, then `.tmb`.
    package static func isStagedPackageName(_ name: String) -> Bool {
        guard name.hasPrefix(stagedPackageNamePrefix), name.hasSuffix(stagedPackageNameSuffix) else { return false }
        let identifier = name.dropFirst(stagedPackageNamePrefix.count).dropLast(stagedPackageNameSuffix.count)
        return UUID(uuidString: String(identifier)) != nil
    }
}
