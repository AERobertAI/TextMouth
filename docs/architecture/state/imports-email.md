# Imports: saved mail
<!-- id: imports-email-page; keys: FMT45, EML, mbox, mailbox, MIME, RFC 4155; src: TextMouth/Parsers/EmailParser.swift, TextMouth/Parsers/EmailMailbox.swift, TextMouth/Parsers/EmailMIME.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What a listener gets is in [the list of formats](../../user/formats-list.md).

## The mail reader
<!-- id: mail-reader; keys: EmailParser, EmailPart, HTMLReadingText, multipart, format=flowed, attachment, charset; src: TextMouth/Parsers/EmailParser.swift, TextMouth/Parsers/EmailMIME.swift, TextMouth/Parsers/EmailWording.swift, TextMouth/Parsers/HTMLReadingText.swift, TextMouthProductionTests/EmailParserTests.swift -->

`BookFormat.email` is one book: an .eml file with one message, or an .mbox file with a heading for each (FMT45).

- `EmailParser.markdown(url:)` writes the text cache, and `parse(url:)` reads the same Markdown when a book opens without one.
  Every line goes through `MarkdownLiteral.escaped`, so nothing in a message can become a heading, a page marker, a picture or a link.
- `EmailParser.metadata(url:)` gives an .eml its title and author, from Subject and From; a mailbox keeps its file's name.
- `EmailMailbox.read(_:consume:)` hands over one message at a time and takes off one layer of the ">" that mailboxes put before "From ".
- `EmailPart` reads headers and parts: encoded words, folded and continued fields, base64 and quoted-printable.
  Valid UTF-8 wins over the charset a part names, but for UTF-16, UTF-32 and the seven-bit encodings.
- Of a part's alternatives the plain text is read, wherever it stands, else the HTML's words by `HTMLReadingText`, which never loads anything.
  A heading inside a message's HTML is no heading of the book.
- Plain text that says "format=flowed" is joined into its paragraphs, each keeping its depth of quotation (`EmailParagraph`).
- An attachment is named and never opened, but for an attached message, which has a heading of its own and is read.
- Limits: 256 KB of headers, 1 MB for a mailbox's line, 12 levels of parts, 4,096 parts side by side, and 100,000 parts and 500,000 paragraphs in all.
  One message, and the text of the whole book, each stay within `DocumentByteLimit`.
- What is damaged is refused as `EmailDamage`, whose log line quotes nothing of the message.
  So is a line or a block of headers that is too long, each by a case of its own that names its limit, while a message that is too long is a `DocumentTooLargeError`.

## A mailbox that Mail exports
<!-- id: exported-mailbox-folder; keys: Apple Mail, Export Mailbox, folder, table_of_contents, importSources, isFromFolder; src: TextMouth/Parsers/EmailMailbox.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouthProductionTests/EmailParserTests.swift -->

Mail exports a mailbox as a folder "X.mbox" around a file "mbox" without an extension and a list, "table_of_contents".

- `EmailMailbox.exportedFile(in:)` knows such a folder by a regular file of that name; a link is none.
- `FileImportService.importFileWithReport` imports it as one book by a link with the folder's name in a scratch folder (`importExportedMailbox`), and `importHash(of:)` knows it by its messages alone.
  The folder is never deleted (`ImportedBook.isFromFolder`).
- `LibraryViewModel.importSources(for:)` gives each mailbox directly in a chosen folder, or in a plain folder directly in it, a book of its own.
  In an archive `importCandidates(in:unpacking:)` finds them at any depth.

## The types the pickers offer
<!-- id: mail-file-types; keys: importedFileTypes, UTType, com.textmouth.eml, com.textmouth.mbox, Finder, Files app; src: TextMouth/Services/FileImportService.swift, TextMouth/Resources/Info.plist, TextMouth/Platform/iOS/Info.plist -->

Another app can own an extension, so `FileImportService.importedFileTypes(_:for:conformingTo:)` offers up to three types for one: the import in force, the one Info.plist declares, and the one the system prefers for the extension.
Mail (`com.textmouth.eml`, `com.textmouth.mbox`) goes through it, and so do XML documents such as .fb2 and .fodt.
`supportedTypes` offers PLS and XSPF playlists and WavPack's correction files in the same three ways, in a list of its own (B305).
