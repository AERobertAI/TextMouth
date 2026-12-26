# Exporting a transcript as captions
<!-- id: export-transcript-captions; keys: VTT, SRT, captions, subtitles; src: TextMouth/Export/TimedTextWriters.swift, TextMouth/Models/BookExportWording+App.swift -->

Part of [TextMouth's documentation](../../README.md).

The iPhone's Export sheet has the same Convert transcript to row, with the same choices, after a book's Transcript switch (see [Exporting on the iPhone](exporting-on-iphone.md)).

## The Convert transcript to pop-up
<!-- id: export-convert-transcript-pop-up; keys: Convert transcript to, Transcript checkbox; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Views/Export/BookExportSheet.swift -->

The Transcript checkbox has its own pop-up, "Convert transcript to", so it never sounds like the "Convert to" pop-up of the text (see [Exporting books](exporting-books.md)).
VoiceOver reaches it right after the checkbox.

## The transcript's choices
<!-- id: export-transcript-choices; keys: JSON, WebVTT, SubRip, text writers; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Export/TimedTextWriters.swift -->

Its choices are JSON and Markdown, then Markdown with times, Plain Text, and Plain text with times, then each text writer, such as HTML, RTF, or EPUB, then WebVTT and SubRip.

## JSON and Markdown
<!-- id: export-transcript-json; keys: transcript.json, default transcript export; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Services/BookExportService.swift -->

JSON and Markdown is the first choice and the default.
It gives the transcript as TextMouth keeps it.

## Markdown or plain text with each paragraph's time
<!-- id: export-transcript-with-times; keys: Markdown with times, Plain text with times, paragraph start time, timestamp; src: TextMouth/Views/Export/TextExportWriter.swift, TextMouth/Models/BookExportWording+App.swift, TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Services/BookExportService.swift -->

Markdown with times and Plain text with times write the transcript's text as one file, with the time each paragraph starts at before its first word, as in "00:12:05.340 The ferry leaves at noon."
The time is in hours, minutes, seconds, and thousandths of a second, and counts from the beginning of the audiobook, through all its tracks.
Their hint is "Shows each available paragraph start time from the beginning of the audiobook."
A paragraph whose time TextMouth doesn't know is written without one, and a chapter's title has none.
Plain Text writes the same words without times.
The file is named "Moby-Dick - Transcript.md" or "Moby-Dick - Transcript.txt", and no JSON file goes with it.

## A text writer for a transcript
<!-- id: export-transcript-as-text; keys: HTML, RTF, EPUB, transcript text; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Services/BookExportService.swift -->

A text writer writes the transcript's text, made from the Markdown TextMouth reads it from, as it does for the text of a book.
EPUB is among them.

## WebVTT
<!-- id: export-webvtt; keys: .vtt, UTF-8, WebVTTWriter; src: TextMouth/Export/TimedTextWriters.swift, TextMouth/Models/BookExportWording+App.swift -->

WebVTT: "Captions in WebVTT, which web browsers and most players read: one file, timed from the start of the audio."

## SubRip
<!-- id: export-subrip; keys: .srt, byte-order mark, CR LF, SubRipWriter; src: TextMouth/Export/TimedTextWriters.swift, TextMouth/Models/BookExportWording+App.swift -->

SubRip: "Captions in SubRip (.srt), which nearly every player reads: one file, timed from the start of the audio."

## The checkbox for captions
<!-- id: export-captions-checkbox; keys: Transcript as WebVTT, no size, file count; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Views/Export/BookExportSheet.swift -->

While captions are chosen, the checkbox reads "Transcript as WebVTT", with no size and no file count.
A WebVTT file is plain UTF-8.
A SubRip file begins with the UTF-8 byte-order mark and ends each line with CR LF.

## SubRip's escapes
<!-- id: export-subrip-escapes; keys: character references, greater-than sign, less-than sign, ampersand escape; src: TextMouth/Export/TimedTextWriters.swift -->

SubRip has no standard way to escape text, so TextMouth writes as character references the few strings that a player or reader would take for something else, and TextMouth's reader decodes them:

- the ">" that ends "-->", as &gt;;
- a "<" with a ">" after it, which would look like a tag, as &lt;;
- a "{" followed by a backslash, as &#123;;
- an "&" that begins what a reader would decode, as &amp;.

## Players that show the references as written
<!-- id: export-subrip-players; keys: raw references, player display; src: TextMouth/Export/TimedTextWriters.swift -->

Other players may show those references as written.

## A transcript with no times
<!-- id: export-captions-no-times; keys: Couldn't export, untimed transcript, Markdown-only transcript; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Services/BookExportService.swift -->

A transcript that keeps its text and no times, such as one that holds only Markdown, can't be written as captions.
The export says "Couldn't export … - Transcript.vtt: The book has no timed transcript to write as captions."

## A transcript with no text
<!-- id: export-transcript-no-text; keys: Markdown text is unavailable, transcript.json only, Couldn't export; src: TextMouth/Services/BookExportService.swift, TextMouth/Models/BookExportWording+App.swift -->

When the book has only the transcript's JSON file, and not the text TextMouth writes from it, JSON and Markdown exports that file alone, and WebVTT and SubRip work as usual.
Every other choice fails with "Couldn't export … - Transcript.md: The transcript's Markdown text is unavailable.", with the ending of the format chosen.
Open the audiobook once, so that TextMouth writes the text again, then export.

## A transcript only in the cloud
<!-- id: export-transcript-in-cloud; keys: not downloaded, Download Now; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Services/BookExportService.swift -->

A transcript only in the cloud is not downloaded.
The export names the book, as in "Moby-Dick isn't downloaded.
Download it first: select it in the library, then choose Download Now."
