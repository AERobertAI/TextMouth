import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// The words of Export (FR05): what each kind of item is called, why a book
/// in the cloud is not exported, and what an export says when it ends, each
/// built once for the screen and VoiceOver alike.
///
/// Every text is localized (FR34); the English is the key, and a count in a
/// sentence is the sentence's own plural string.
///
/// The enum itself is declared with the export's writers
/// (`TextMouth/Export/BookExportWording.swift`), with the words they write
/// into a file or give as the reason a file was not written.
extension BookExportWording {
    // MARK: Kinds

    /// What `kind` is called: the start of its checkbox's label in the
    /// Export dialog.
    static func name(of kind: BookExportKind) -> String {
        switch kind {
        case .audio:
            // Translators: Audiobook format name; Export checkbox; spoken-audio file name suffix ("Title - Audio").
            return InterfaceText.line("common.audio", "Audio")
        case .headings:
            // Translators: Headings sheet title, reader toolbar button, and Export dialog checkbox.
            return InterfaceText.line("common.headings", "Headings")
        case .bookmarks:
            // Translators: Bookmarks menu, toolbar button, sheet/rotor title, Export checkbox, shortcut group heading.
            return InterfaceText.line("common.bookmarks", "Bookmarks")
        case .originalRecording:
            // Translators: Export dialog checkbox: recording before edits.
            return InterfaceText.line("bookExport.name.originalRecording", "Original recording")
        case .originalAudio:
            // Translators: Export dialog checkbox: audio before first edit.
            return InterfaceText.line("bookExport.name.originalAudio", "Original audio (before edits)")
        case .transcript:
            // Translators: Book Settings transcript-source row label; Export dialog checkbox.
            return InterfaceText.line("common.transcript", "Transcript")
        case .originalFile:
            // Translators: Export dialog checkbox: book file as imported.
            return InterfaceText.line("bookExport.name.originalFile", "Original file")
        case .markdown:
            // Translators: Export dialog checkbox: book text as Markdown.
            return InterfaceText.line("bookExport.name.markdown", "Text as Markdown")
        case .plainText:
            // Translators: Export dialog checkbox: spoken text as plain text.
            return InterfaceText.line("bookExport.name.plainText", "Text as plain text")
        case .spokenAudio:
            // Translators: Export dialog checkbox: text spoken into one audio file.
            return InterfaceText.line("bookExport.name.spokenAudio", "Text as spoken audio")
        }
    }

    /// What the checkbox of `kind` exports: its hint.
    static func hint(for kind: BookExportKind) -> String {
        switch kind {
        case .audio:
            // Translators: The hint of the Audio checkbox in the Export dialog.
            return InterfaceText.line("bookExport.hint.audio", "The book's audio: its file, or its tracks in a folder named after the book, each named for its chapter.")
        case .headings:
            return chapterListChoiceHint(for: .standard, source: .headings)
        case .bookmarks:
            return chapterListChoiceHint(for: .audacityLabels, source: .bookmarks)
        case .originalFile:
            // Translators: The hint of the Original file checkbox in the Export dialog.
            return InterfaceText.line("bookExport.hint.originalFile", "The book's file as imported; for an audiobook, its audio files before TextMouth converted them.")
        case .markdown:
            return markdownChoiceHint
        case .plainText:
            // Translators: Export dialog: Text as plain text checkbox hint.
            return InterfaceText.line("bookExport.hint.plainText", "The words TextMouth reads aloud, as plain text, each chapter under its title.")
        case .spokenAudio:
            // Translators: Export dialog: Text as spoken audio checkbox hint.
            return InterfaceText.line("bookExport.hint.spokenAudio", "The book's text spoken by its voice into one audio file, with a chapter for each heading.")
        case .originalRecording:
            // Translators: Export dialog: Original recording checkbox hint.
            return InterfaceText.line("bookExport.hint.originalRecording", "The recording as it was made, before any edits.")
        case .originalAudio:
            // Translators: Export Original audio checkbox hint. "Original audio": setting name.
            return InterfaceText.line("bookExport.hint.originalAudio", "The book's audio as it was before its first edit, which TextMouth keeps while the Original audio setting does.")
        case .transcript:
            // Translators: The hint of the Transcript checkbox in the Export dialog.
            return InterfaceText.line("bookExport.hint.transcript", "The transcript, with its text as Markdown for an audiobook.")
        }
    }

    // MARK: Convert To

    /// The name of the Convert to picker beside the Text as Markdown
    /// checkbox.
    static var convertToLabel: String {
        // Translators: Export dialog: text format picker label beside checkbox.
        InterfaceText.line("bookExport.convertToLabel", "Convert to")
    }

    /// The name of the Convert to picker beside the checkbox of `kind`:
    /// "Convert transcript to" beside Transcript (FMT23) and "Convert
    /// headings to" beside Headings (FMT24), so no two pickers sound alike
    /// when one export shows them, "Convert audio to" beside Audio (FMT30),
    /// and `convertToLabel` beside any other.
    /// (Bookmarks, of one format, have no picker.)
    static func convertToLabel(for kind: BookExportKind) -> String {
        switch kind {
        case .transcript:
            // Translators: Export dialog: transcript format picker label beside Transcript.
            return InterfaceText.line("bookExport.convertToLabel.transcript", "Convert transcript to")
        case .headings:
            // Translators: Export dialog: headings format picker label beside Headings.
            return InterfaceText.line("bookExport.convertToLabel.headings", "Convert headings to")
        case .audio: return AudioExportWording.convertToLabel
        default: return convertToLabel
        }
    }

    /// What `kind` is called while its text is converted to `conversionName`:
    /// "Text as HTML". A kind whose text is not converted, or no conversion
    /// (nil), keeps `name(of:)`.
    static func name(of kind: BookExportKind, convertedTo conversionName: String?) -> String {
        guard let conversionName else { return name(of: kind) }
        if kind.writesChapterList || kind == .audio {
            return nameAs(name(of: kind), conversionName)
        }
        guard kind.convertsText else { return name(of: kind) }
        // Translators: Export text checkbox label (converted). %@: format ("HTML", "RTF").
        return InterfaceText.line("bookExport.name", "Text as \(conversionName)")
    }

    /// `kindName` written as `conversionName`: "Headings as CUE sheet",
    /// "Transcript as WebVTT", "Audio as MP3".
    private static func nameAs(_ kindName: String, _ conversionName: String) -> String {
        // Translators: Export checkbox label. %1$@: item ("Headings", "Transcript"). %2$@: format ("CUE sheet", "WebVTT").
        InterfaceText.line("bookExport.nameAs", "\(kindName) as \(conversionName)")
    }

    /// What the checkbox of `kind` exports while its text is converted to
    /// `conversionName`. A kind whose text is not converted, or no
    /// conversion (nil), keeps `hint(for:)`.
    static func hint(for kind: BookExportKind, convertedTo conversionName: String?) -> String {
        guard let conversionName, kind.convertsText else { return hint(for: kind) }
        // Translators: Export text checkbox hint (converted). %@: format ("HTML", "RTF").
        return InterfaceText.line("bookExport.hint", "The book's text as \(conversionName), made from its Markdown.")
    }

    // MARK: A Book's Headings and Bookmarks (FMT24, FMT06)

    /// What the picker's hint says while `format` is chosen for a list of
    /// `source`, and what its checkbox exports in it.
    static func chapterListChoiceHint(for format: ChapterListFormat, source: ChapterListSource) -> String {
        switch (format, source) {
        case (.cueSheet, _):
            // Translators: Export dialog Headings hint (CUE sheet). "Audio": checkbox name.
            return InterfaceText.line("bookExport.chapterListChoiceHint.exports", "Each heading's title and start, as a CUE sheet naming the audio as Audio exports it.")
        case (.audacityLabels, .headings):
            // Translators: Export dialog Headings checkbox hint (Audacity labels).
            return InterfaceText.line("bookExport.chapterListChoiceHint.audacity", "Each heading's title and start, as Audacity labels, for a book with one audio file.")
        case (.audacityLabels, .bookmarks):
            // Translators: The hint of the Bookmarks checkbox in the Export dialog.
            return InterfaceText.line("bookExport.chapterListChoiceHint.bookmark", "Each bookmark's name and place, as Audacity labels, for a book with one audio file.")
        }
    }

    /// The name a bookmark without one of its own takes in exported labels:
    /// "Bookmark 3", as the reader announces it.
    static func untitledBookmark(number: Int) -> String {
        // The number names the bookmark, so it is written without grouping.
        // Translators: Bookmark name in list, VoiceOver move, and exported labels. %@: number, no grouping.
        InterfaceText.line("common.bookmarkValue", "Bookmark \(String(number))")
    }

    // MARK: A Transcript's Convert To (FMT23)

    /// The two transcript formats that show a paragraph's start time.
    static var timedMarkdown: String {
        // Translators: Transcript export format. Markdown: format name.
        InterfaceText.line("bookExport.timedMarkdown", "Markdown with times")
    }

    /// The plain text choice with paragraph times included.
    static var timedPlainText: String {
        // Translators: Transcript export format (plain text, .txt).
        InterfaceText.line("bookExport.timedPlainText", "Plain text with times")
    }

    /// What the times in a transcript export mean.
    static var paragraphTimeHint: String {
        // Translators: Hint for timed transcript export choices.
        InterfaceText.line("bookExport.paragraphTimeHint", "Shows each available paragraph start time from the beginning of the audiobook.")
    }

    /// What the Transcript checkbox's picker calls its first choice, its
    /// default: the transcript as TextMouth keeps it, today's export.
    static var transcriptJSONChoiceName: String {
        // Translators: Export Transcript picker first choice (JSON and Markdown files).
        InterfaceText.line("bookExport.transcriptJSONChoiceName", "JSON and Markdown")
    }

    /// What the picker's hint says while JSON and Markdown is chosen.
    static var transcriptJSONChoiceHint: String {
        // Translators: Export Transcript picker hint (JSON and Markdown).
        InterfaceText.line("bookExport.transcriptJSONChoiceHint", "The transcript as TextMouth keeps it, in JSON, with its text as Markdown.")
    }

    /// Why a book's captions were not written when its transcript keeps no
    /// times, only its text (S4): "The book has no timed transcript to write
    /// as captions.", after the file's name in the export's failure sentence.
    static var noTimedTranscriptReason: String {
        // Translators: Export failure reason for captions (after file name).
        InterfaceText.line("bookExport.noTimedTranscriptReason", "The book has no timed transcript to write as captions.")
    }

    /// A text writer needs the transcript's Markdown even if its JSON is here.
    static var noTranscriptTextReason: String {
        // Translators: Transcript text export error. Markdown: format name.
        InterfaceText.line("bookExport.noTranscriptTextReason", "The transcript's Markdown text is unavailable.")
    }

    /// The selection was still on the screen when the book lost this item.
    static var noLongerAvailable: String {
        // Translators: Export error after item name (gone since dialog opened).
        InterfaceText.line("bookExport.noLongerAvailable", "This item is no longer available to export.")
    }

    /// A sheet must never refer to another recording after a failed export.
    static var missingCueAudio: String {
        // Translators: Chapter list export error. CUE: file format name.
        InterfaceText.line("bookExport.missingCueAudio", "An audio file this CUE sheet needs wasn't exported.")
    }

    /// What the picker's hint says while `format` is chosen: what reads the
    /// format, and how its captions are laid out.
    static func transcriptChoiceHint(for format: TranscriptExportFormat) -> String {
        switch format {
        case .webVTT:
            // Translators: Export Transcript picker hint (WebVTT). %@: "WebVTT".
            return InterfaceText.line("bookExport.transcriptChoiceHint.webVTT", "Captions in \(format.name), which web browsers and most players read: one file, timed from the start of the audio.")
        case .subRip:
            // Translators: Export Transcript picker hint (SubRip). %1$@: "SubRip". %2$@: extension ("srt").
            return InterfaceText.line("bookExport.transcriptChoiceHint.subRip", "Captions in \(format.name) (.\(format.fileExtension)), which nearly every player reads: one file, timed from the start of the audio.")
        }
    }

    /// What the Transcript checkbox is called while its transcript is
    /// written as `conversionName`, a format of captions or a text writer:
    /// "Transcript as WebVTT", "Transcript as HTML".
    static func transcriptName(as conversionName: String) -> String {
        nameAs(name(of: .transcript), conversionName)
    }

    /// What the Transcript checkbox exports while its transcript is written
    /// as captions in `format`: its hint.
    static func transcriptHint(as format: TranscriptExportFormat) -> String {
        // Translators: Export Transcript checkbox hint (captions). %@: format ("WebVTT", "SubRip").
        InterfaceText.line("bookExport.transcriptHint", "The transcript as \(format.name) captions, one file timed from the start of the audio.")
    }

    /// What the Transcript checkbox exports while its text is written by the
    /// text writer named `writerName` (TODO 3984): its hint, "The
    /// transcript's text as HTML, made from the Markdown TextMouth reads it
    /// from."
    static func transcriptTextHint(as writerName: String) -> String {
        // Translators: Export Transcript checkbox hint (text). %@: format ("HTML", "RTF").
        InterfaceText.line("bookExport.transcriptTextHint", "The transcript's text as \(writerName), made from its Markdown.")
    }

    // MARK: The Dialog

    /// The commands' title in the File menu and the reader's toolbar.
    static var commandTitle: String {
        // Translators: Export command in menus, reader toolbar, audio editor shortcut, and Export Audio sheet.
        InterfaceText.line("common.export", "Export…")
    }

    /// The title of the library's context-menu command for `count` books:
    /// "Export…" for one, "Export 3 Books…" for a selection of several.
    static func commandTitle(count: Int) -> String {
        count > 1
            // Translators: Library context menu item (multi-book export). %lld: book count.
            ? InterfaceText.line("bookExport.commandTitle", "Export \(number: count) Books…")
            : commandTitle
    }

    /// What File > Export… says when no Library window or book is open, as
    /// when only Settings is, so there is nothing it could export.
    static var noWindowOpen: String {
        // Translators: File, Export notice when no Library or book window is open.
        InterfaceText.line("bookExport.noWindowOpen", "No Library window or book is open, so there is nothing to export.")
    }

    /// What File > Export… says when a Library window or a book is open, but
    /// another window, such as Settings, is in front.
    static var noWindowInFront: String {
        // Translators: File, Export notice when neither Library nor book window is in front.
        InterfaceText.line("bookExport.noWindowInFront", "Switch to a Library or book window, then choose Export again.")
    }

    /// The dialog's title: "Export Moby-Dick" for one book, "Export 3
    /// Books" for several.
    static func title(bookTitles: [String]) -> String {
        guard bookTitles.count == 1, let title = bookTitles.first else {
            // Translators: Export dialog title (multiple books). %lld: book count.
            return InterfaceText.line("bookExport.title.books", "Export \(number: bookTitles.count) Books")
        }
        // Translators: Export dialog title (one book). %@: book title.
        return InterfaceText.line("bookExport.title.named", "Export \(title)")
    }

    /// What the dialog shows while it finds what the books hold.
    static var listing: String {
        // Translators: Export dialog loading message while scanning books.
        InterfaceText.line("bookExport.listing", "Finding what can be exported…")
    }

    /// The name of the group of checkboxes.
    static var choicesLabel: String {
        // Translators: The name of the group of checkboxes in the Export dialog.
        InterfaceText.line("bookExport.choicesLabel", "What to export")
    }

    /// What the dialog says when the books hold nothing to export.
    static var nothingToExport: String {
        // Translators: Export dialog empty message when nothing can be exported.
        InterfaceText.line("bookExport.nothingToExport", "There is nothing to export.")
    }

    /// A kind's checkbox label, which the screen shows and VoiceOver
    /// speaks: its name, then, for several books, how many hold it on this
    /// Mac, or, for one book, how many files it is when more than one; its
    /// size ("about" for reading text, made from the Markdown it is sized
    /// by); and what is in the cloud. As in "Original file, 1.2 MB", "Audio,
    /// 12 files, 340 MB", "Audio, 2 books, 680 MB, 1 book in the cloud", or
    /// "Text as Markdown, in the cloud". A converted text says no size:
    /// "Text as HTML", "Text as RTF, 2 books, 1 book in the cloud".
    /// Nor does a transcript written as captions or by a text writer
    /// (FMT23), which says no count of files either, being one file for each
    /// book: "Transcript as WebVTT", "Transcript as HTML". Spoken audio, one
    /// file whose size is unknown until it is spoken (FMT43), says neither a
    /// size nor a file count: "Text as spoken audio", or "Text as spoken
    /// audio, in the cloud". Nor do an audiobook's headings, one file written
    /// in the format chosen (FMT24): "Headings as CUE sheet". Audio converted
    /// (FMT30) says how many files it becomes: "Audio as MP3, 12 files".
    /// - Parameters:
    ///   - kind: The checkbox's kind.
    ///   - bookCount: How many books the dialog exports from.
    ///   - availableItemCount: How many of them hold it on this Mac.
    ///   - fileCount: How many files those items are.
    ///   - byteCount: Their size in bytes.
    ///   - inCloudCount: How many books hold it only in the cloud.
    ///   - conversionName: The name of the writer the kind's text is
    ///     converted to ("HTML"), or of the format an audiobook's headings
    ///     are written in ("CUE sheet"), which the label says and leaves the size
    ///     out for: a converted file's size is not known until it is written,
    ///     and the Markdown's would mislead (RTF of Cyrillic text is about
    ///     3.2 times larger, Word 97-2003 two or more times); nil for the
    ///     kind as it is.
    ///   - transcriptConversionName: The name of what the transcript is
    ///     written as (FMT23), a format of captions ("WebVTT") or a text
    ///     writer ("HTML"), which the label names; nil for the transcript as
    ///     TextMouth keeps it. Every other kind ignores it.
    static func choiceLabel(
        kind: BookExportKind,
        bookCount: Int,
        availableItemCount: Int,
        fileCount: Int,
        byteCount: Int64,
        inCloudCount: Int,
        convertedTo conversionName: String? = nil,
        transcriptAs transcriptConversionName: String? = nil
    ) -> String {
        let transcriptConversion = kind == .transcript ? transcriptConversionName : nil
        // A chapter list (FMT24) is always written, never copied, so it has
        // no size before it is written either.
        let converted = (conversionName != nil && (kind.convertsText || kind == .audio)) || kind.writesChapterList || transcriptConversion != nil
        // Spoken audio is one file, whose size is unknown until it is spoken.
        let spoken = kind == .spokenAudio
        var parts = [transcriptConversion.map(transcriptName(as:)) ?? name(of: kind, convertedTo: conversionName)]
        if bookCount > 1 {
            if availableItemCount > 0 {
                parts.append(CountWording.books(availableItemCount))
            }
        } else if fileCount > 1, !spoken, transcriptConversion == nil {
            parts.append(files(fileCount))
        }
        // A converted or spoken file's size is unknown until it is written,
        // and the Markdown's would mislead, so neither says one.
        if availableItemCount > 0, !converted, !spoken {
            let size = byteCount.interfaceFileSize()
            parts.append(kind == .plainText ? aboutSize(size) : size)
        }
        if inCloudCount > 0 {
            parts.append(bookCount > 1 ? booksInTheCloud(inCloudCount) : inTheCloud)
        }
        return SentenceWording.commaJoined(parts)
    }

    /// `count` files: "2 files", as a checkbox's label counts a book's audio.
    private static func files(_ count: Int) -> String {
        // Translators: File count in Export checkbox, missing playlist/CUE files, iPhone deletes, or downloads. %lld: count.
        InterfaceText.line("common.countFiles", "\(number: count) files")
    }

    /// `size` of a text that is sized by its Markdown: "about 12 KB".
    private static func aboutSize(_ size: String) -> String {
        // Translators: Time estimate or approximate Export text size. %@: duration like "6 minutes" or size like "12 KB".
        InterfaceText.line("common.aboutValue", "about \(size)")
    }

    /// `count` books held only in the cloud: "2 books in the cloud".
    private static func booksInTheCloud(_ count: Int) -> String {
        // Translators: Export checkbox label part. %@: book count ("2 books").
        InterfaceText.line("bookExport.booksInTheCloud", "\(CountWording.books(count)) in the cloud")
    }

    /// The part of a checkbox's label for the one book whose item is only in
    /// the cloud.
    private static var inTheCloud: String {
        // Translators: Export checkbox label part (single book item only in cloud).
        InterfaceText.line("bookExport.inTheCloud", "in the cloud")
    }

    /// The line naming the folder the items go to: "Export to: Documents".
    static func destination(folderName: String) -> String {
        // Translators: Export dialog destination line. %@: folder name (as in Finder).
        InterfaceText.line("bookExport.destination", "Export to: \(folderName)")
    }

    /// The button that chooses the folder, and its hint.
    static var chooseFolderTitle: String {
        // Translators: Export dialog button to pick destination folder.
        InterfaceText.line("bookExport.chooseFolderTitle", "Choose Folder…")
    }
    static var chooseFolderHint: String {
        // Translators: The hint of the Choose Folder button in the Export dialog.
        InterfaceText.line("bookExport.chooseFolderHint", "Chooses the folder the checked items are exported to.")
    }

    /// The button that exports, and its hint.
    static var exportTitle: String {
        // Translators: Export dialog confirm button; reader toolbar Export button title.
        InterfaceText.line("bookExport.export", "Export")
    }
    static var exportHint: String {
        // Translators: The hint of the Export button in the Export dialog.
        InterfaceText.line("bookExport.exportHint", "Exports the checked items to the folder.")
    }
    /// The Export button's hint while a braille table just chosen in the
    /// options is still being checked, which an export waits for (review R5).
    static var exportWaitsHint: String {
        // Translators: Export button hint while a chosen braille table is being checked.
        InterfaceText.line("bookExport.exportWaitsHint", "Exports the checked items once the braille table just chosen is checked.")
    }

    // MARK: Share or Save to a Folder (FR72)

    /// The choice at the top of the Export screen between sharing and saving: its label, the name of each value, and its hint.
    static var modeLabel: String {
        // Translators: Export screen: Share or save picker label.
        InterfaceText.line("bookExport.modeLabel", "Share or save")
    }
    static var modeShare: String {
        // Translators: Export screen Share or save choice: open share sheet.
        InterfaceText.line("bookExport.modeShare", "Share")
    }
    static var modeSave: String {
        // Translators: Export screen Share or save choice: save to folder.
        InterfaceText.line("bookExport.modeSave", "Save to a Folder")
    }
    static var modeHint: String {
        // Translators: Export screen: hint of Share or save picker.
        InterfaceText.line("bookExport.modeHint", "Share opens the share sheet after exporting. Save to a Folder writes into a folder.")
    }

    /// The Export button's title when the choice is Share: it exports, then opens the share sheet.
    static var shareTitle: String {
        // Translators: Export button title when sharing files.
        InterfaceText.line("bookExport.shareTitle", "Share…")
    }

    /// The Export button's hint when the choice is Share.
    static var shareHint: String {
        // Translators: Export dialog Share button hint.
        InterfaceText.line("bookExport.shareHint", "Exports the checked items, then opens the share sheet.")
    }

    /// What the dialog says when it cannot make the folder an export is written to before it is shared.
    static var shareFolderFailed: String {
        // Translators: Export dialog error: temporary share folder failed.
        InterfaceText.line("bookExport.shareFolderFailed", "Couldn't prepare the files to share.")
    }

    /// What the Stop button does to an export under way.
    static var stopHint: String {
        // Translators: The hint of the Stop button in the Export dialog.
        InterfaceText.line("bookExport.stopHint", "Stops the export. The file being made is not kept.")
    }

    /// The progress of an export under way: "Exporting 3 of 40 items…", or
    /// "Exporting…" before it has counted them.
    static func progress(done: Int, total: Int) -> String {
        total > 0
            // Translators: Export progress. %1$lld: items written. %2$@: total count ("40 items").
            ? InterfaceText.line("bookExport.progress.exportingCount", "Exporting \(number: done) of \(items(total))…")
            // Translators: Export progress before items are counted.
            : InterfaceText.line("bookExport.progress.exporting", "Exporting…")
    }

    /// The progress of one book's text conversion (DR23): "Exporting chapter 3
    /// of 12…", naming the chapter being read into the file.
    static func chapterProgress(number: Int, of total: Int) -> String {
        // Chapter numbers name places in the book, so they are written without grouping.
        // Translators: Text export progress. %1$@: chapter number. %2$@: total chapters (no digit grouping).
        InterfaceText.line("bookExport.progress.chapter", "Exporting chapter \(String(number)) of \(String(total))…")
    }

    /// The progress of one book's text conversion once its chapters are read
    /// (DR23), which a long book's pictures or braille can take a while.
    static var writingFile: String {
        // Translators: Text export progress after all chapters are read.
        InterfaceText.line("bookExport.progress.writingFile", "Writing the file…")
    }

    /// Why Export refuses the folder chosen: it is TextMouth's own data
    /// directory, or inside it.
    static var destinationInLibrary: String {
        // Translators: Export dialog folder error (inside TextMouth library).
        InterfaceText.line("bookExport.destinationInLibrary", "Export can't write into TextMouth's library folder. Choose another folder.")
    }

    /// The folder chooser's title, message, and button.
    static var panelTitle: String {
        // Translators: Export folder chooser title.
        InterfaceText.line("bookExport.panelTitle", "Export To")
    }
    static var panelMessage: String {
        // Translators: Export folder chooser message. "New Folder": chooser button.
        InterfaceText.line("bookExport.panelMessage", "Choose the folder to export to. New Folder makes one.")
    }
    static var panelPrompt: String {
        // Translators: Export folder chooser confirm button.
        InterfaceText.line("bookExport.panelPrompt", "Choose")
    }

    // MARK: The Reader's Toolbar

    /// The reader toolbar's Export button: its title, its spoken label, and
    /// its hint.
    static var toolbarTitle: String {
        // Translators: Export dialog confirm button; reader toolbar Export button title.
        InterfaceText.line("bookExport.export", "Export")
    }
    static var toolbarLabel: String {
        // Translators: The spoken label of the Export button in a reader's toolbar.
        InterfaceText.line("bookExport.toolbarLabel", "Export this book")
    }
    static var toolbarHint: String {
        // Translators: The hint of the Export button in a reader's toolbar.
        InterfaceText.line("bookExport.toolbarHint", "Opens the Export dialog: the book's audio, its text, or its own file.")
    }

    /// The Playback settings section holding the reader toolbar's options,
    /// and its checkbox showing the Export button: the title on screen, the
    /// label VoiceOver speaks, and the hint.
    static var settingSection: String {
        // Translators: Playback settings section heading for reader toolbar options.
        InterfaceText.line("bookExport.settingSection", "Reader Toolbar")
    }
    static var settingTitle: String {
        // Translators: Playback settings: title of reader toolbar Export checkbox.
        InterfaceText.line("bookExport.settingTitle", "Show Export in the reader toolbar")
    }
    static var settingLabel: String {
        // Translators: Playback settings: spoken label of reader toolbar Export checkbox.
        InterfaceText.line("bookExport.settingLabel", "Show the Export button in the reader toolbar")
    }
    static var settingHint: String {
        // Translators: Playback settings Export button checkbox hint. "File, Export": menu command.
        InterfaceText.line("bookExport.settingHint", "Adds an Export button to each reader's toolbar. File, Export works either way.")
    }

    // MARK: Words Written Into an Exported File

    // What TextMouth writes into an exported file for people to read is in
    // the interface language at the time of the export (FR34, question 10).
    // A file format's own syntax is not (the writers mark it).

    /// The name of the file holding a book's original recording, as it is
    /// exported: "Moby-Dick - Original Recording.m4a".
    static func originalRecordingFileName(stem: String, fileExtension: String) -> String {
        // Translators: Exported recording file name. %1$@: filename-safe book title. %2$@: extension ("m4a").
        InterfaceText.line("bookExport.originalRecordingFileName", "\(stem) - Original Recording.\(fileExtension)")
    }

    /// The name of the folder holding a book's audio from before its first
    /// edit, as it is exported: "Moby-Dick - Original Audio".
    static func originalAudioFolderName(stem: String) -> String {
        // Translators: Exported folder name (pre-edit audio). %@: filename-safe book title.
        InterfaceText.line("bookExport.originalAudioFolderName", "\(stem) - Original Audio")
    }

    /// The name of the folder holding the audio files an audiobook was
    /// imported with, before TextMouth converted them, as it is exported:
    /// "Moby-Dick - Original Files".
    static func originalFilesFolderName(stem: String) -> String {
        // Translators: Exported folder name (pre-conversion audio). %@: filename-safe book title.
        InterfaceText.line("bookExport.originalFilesFolderName", "\(stem) - Original Files")
    }

    // MARK: When an Export Ends

    /// How an export names the folder `url`: as Finder shows it, such as
    /// "Documents". On the iPhone, the folder's localized name
    /// (`PhoneExportFolder.name(of:)`): `displayName(atPath:)` may name a
    /// folder of iCloud Drive as its path spells it.
    static func folderName(of url: URL) -> String {
        #if os(macOS)
        FileManager.default.displayName(atPath: url.path)
        #else
        PhoneExportFolder.name(of: url)
        #endif
    }

    /// What an export says once it ends, `outcome`, into the folder named
    /// `folderName`: how many items it wrote, as in "Exported 3 items to
    /// Documents.", then whether it was stopped, the pictures and chapters
    /// it left out, the books with plain paragraphs, what it could not write
    /// and why, and the books it left in the cloud.
    /// Each part is a sentence of its own; an export that wrote nothing and
    /// met nothing says so.
    /// `folderName` is nil for files written for sharing (FR72), which the sentence says went to the share sheet.
    static func finished(_ outcome: BookExportOutcome, folderName: String?) -> String {
        var sentences: [String] = []
        let count = outcome.exported.count
        if count > 0 {
            if let folderName {
                // Translators: Export done summary. %1$@: count ("3 items"). %2$@: Finder folder name.
                sentences.append(InterfaceText.line("bookExport.finished.exported", "Exported \(items(count)) to \(folderName)."))
            } else {
                // Translators: Export done summary (shared). %@: count ("3 items").
                sentences.append(InterfaceText.line("bookExport.finished.shared", "Exported \(items(count)) to the share sheet."))
            }
        } else if outcome.failures.isEmpty && outcome.booksInCloud.isEmpty {
            sentences.append(outcome.wasCancelled
                // Translators: Export summary when stopped before writing anything.
                ? InterfaceText.line("bookExport.finished.stopped", "Export stopped. Nothing was exported.")
                // Translators: Export summary when nothing was written.
                : InterfaceText.line("bookExport.finished.nothing", "Nothing was exported."))
        }
        if outcome.wasCancelled && count > 0 {
            // Translators: Export summary sentence when stopped mid-export.
            sentences.append(InterfaceText.line("bookExport.finished.before", "The export was stopped before the rest."))
        }
        sentences += picturesLeftOut(outcome.pictureLosses)
        sentences += chaptersLeftOut(outcome.chapterLosses)
        if !outcome.booksWithPlainChapters.isEmpty {
            // Give every title, including those covered by one answer
            // earlier in the export. Count books, not chapters or files.
            let books = outcome.booksWithPlainChapters
            let titles = CountWording.list(books.map { $0.title.nonBlank ?? untitled })
            // Translators: Export finished notice (deep nesting flattened). %1$lld: book count. %2$@: book titles.
            sentences.append(InterfaceText.line("bookExport.finished.asWritten", "In \(number: books.count) books (\(titles)), deeply nested text was saved as plain paragraphs with its formatting marks."))
        }
        if let failures = failureSentence(outcome.failures) {
            sentences.append(failures)
        }
        if !outcome.booksInCloud.isEmpty {
            sentences.append(LibraryCloudWording.notDownloaded(titles: outcome.booksInCloud.map(\.title)))
        }
        return SentenceWording.joined(sentences)
    }

    /// The sentence naming the files an export could not write, with why;
    /// nil for none. Every failure is named, up to three; past that, the
    /// first stands for the rest.
    static func failureSentence(_ failures: [BookExportFailure]) -> String? {
        guard let first = failures.first else { return nil }
        // One failure, "<name>: <reason>", with the reason's closing full stop dropped.
        let described = { (failure: BookExportFailure) in
            SentenceWording.labelled(failure.name, sentenceBody(failure.reason))
        }
        switch failures.count {
        case 1:
            // Translators: Export summary (1 failure). %@: item name and reason.
            return InterfaceText.line("bookExport.failureSentence.oneFile", "Couldn't export \(described(first)).")
        case 2...3:
            let all = SentenceWording.semicolonJoined(failures.map(described))
            // Translators: Export summary (2–3 failures). %1$@: count ("2 items"). %2$@: semicolon-separated items and reasons.
            return InterfaceText.line("bookExport.failureSentence.severalFiles", "Couldn't export \(items(failures.count)): \(all).")
        default:
            // Translators: Export summary (several failures). %1$@: count ("5 items"). %2$@: first item and reason.
            return InterfaceText.line("bookExport.failureSentence.other", "Couldn't export \(items(failures.count)). The first was \(described(first)).")
        }
    }

    // MARK: Pictures Left Out

    /// How many names a sentence on pictures left out gives before it counts the rest.
    private static let namesGiven = 3

    /// The sentences on the pictures an export left out of the files it wrote (DR22): one for each file, or, past three
    /// files, one that names them.
    static func picturesLeftOut(_ losses: [BookExportPictureLoss]) -> [String] {
        guard losses.count > namesGiven else { return losses.map(pictureSentence) }
        // Translators: Export summary (pictures omitted). %@: file list ("A.epub, … and 4 more").
        return [InterfaceText.line("bookExport.picturesLeftOut.files", "Left pictures out of \(shortList(losses.map(\.fileName))).")]
    }

    /// The sentence on the pictures left out of one file: which, or why it has none at all.
    private static func pictureSentence(_ loss: BookExportPictureLoss) -> String {
        switch loss.missing {
        case .allInCloud:
            // Translators: Export summary (pictures skipped; source in cloud). %@: exported file name.
            return InterfaceText.line("bookExport.picturesLeftOut.inCloud", "Left the pictures out of \(loss.fileName): the book's own file isn't downloaded.")
        case .allUnreadable:
            // Translators: Export summary (source file damaged). %@: exported file name.
            return InterfaceText.line("bookExport.picturesLeftOut.unreadable", "Left the pictures out of \(loss.fileName): the book's own file couldn't be read.")
        case .allOfTheirKind:
            // Translators: Export summary (book format pictures unsupported). %@: exported file name.
            return InterfaceText.line("bookExport.picturesLeftOut.ofTheirKind", "Left the pictures out of \(loss.fileName): TextMouth can't export pictures from this kind of book yet.")
        case .pictures(let pictures):
            // Translators: Export summary (pictures skipped). %1$lld: count. %2$@: file name. %3$@: picture list ("a.tif and b.bmp").
            return InterfaceText.line("bookExport.picturesLeftOut.named", "Left \(number: pictures.count) pictures out of \(loss.fileName): \(shortList(pictures.map(\.name))).")
        }
    }

    /// The sentences on the chapters converted audio files are without
    /// (FMT30): one naming the files whose chapters couldn't be written, and
    /// one for each, up to three, of a format that holds only so many.
    static func chaptersLeftOut(_ losses: [BookExportChapterLoss]) -> [String] {
        let without = losses.filter { $0.kept == 0 }.map(\.fileName)
        let short = losses.filter { $0.kept > 0 }.prefix(namesGiven).map { loss in
            // Translators: Export summary (chapter cap). %1$@: file name. %2$@: kept count ("255"). %3$@: total chapters.
            InterfaceText.line("audioExport.chaptersLeftOut.some", "\(loss.fileName) has only the first \(loss.kept.interfaceFormatted()) of \(loss.total.interfaceFormatted()) chapters, the most its format holds.")
        }
        guard !without.isEmpty else { return short }
        // Translators: Export summary (chapters omitted). %@: file list ("A.wav, … and 4 more").
        return [InterfaceText.line("audioExport.chaptersLeftOut.all", "Couldn't write the chapters of \(shortList(without)).")] + short
    }

    /// The notice before export (B301) names up to three missing tracks
    /// and counts the rest. Only a single name goes inside quotes.
    static func tracksMissing(_ tracks: [String]) -> String {
        guard let first = tracks.first else { return "" }
        if tracks.count == 1 { return AudioExportError.missingTrack(first).localizedDescription }
        // Translators: Export dialog notice. %@: missing track file names (two or more).
        return InterfaceText.line("audioExport.missingTracks", "The tracks \(shortList(tracks)) are missing from the book.")
    }

    /// `names` as a sentence lists them, "A, B, and C"; past three, the first three and how many more there are.
    static func shortList(_ names: [String]) -> String {
        guard names.count > namesGiven else { return CountWording.list(names) }
        let given = SentenceWording.commaJoined(Array(names.prefix(namesGiven)))
        // Translators: Shortened list of names or skipped quoted titles in a sentence. %1$@: comma-separated items. %2$lld: remaining count.
        return InterfaceText.line("libraryTransition.feedItemsLeft.more", "\(given), and \(number: names.count - namesGiven) more")
    }

    /// `count` items: "1 item", "3 items".
    static func items(_ count: Int) -> String {
        // Translators: Count in feed conflict, mixed feed, export, or archive total (after "120 of"). %lld: count.
        InterfaceText.line("common.countItems", "\(number: count) items")
    }

    /// `text` without the period the system's messages end with, so it can
    /// sit inside a sentence of ours.
    private static func sentenceBody(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
    }
}
