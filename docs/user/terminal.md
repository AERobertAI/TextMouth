# TextMouth in Terminal on the Mac
<!-- id: terminal-mac; keys: tmouth, command line, CLI, VoiceOver, braille; src: TextMouth/Platform/macOS/Terminal/TMouth.swift -->

`tmouth` prints a book, its headings or information about it, finds books in your library and converts files.
It can also unpack an archive and tell you what a saved feed contains.
It works while TextMouth is closed and leaves your place in a book alone.

## Install the link
<!-- id: terminal-link; keys: Help, install, clipboard, password, sudo, symbolic link; src: TextMouth/Platform/macOS/Terminal/TMouthMenu.swift, TextMouth/Platform/macOS/App/TextMouthApp.swift -->

1. Put TextMouth where you want to keep it and start it.
2. In Help, open **Copy tmouth Installation Command for Terminal**.
   The submenu has one item, the command itself.
   Press Return to copy it, or Escape to leave it alone.
3. Open Terminal, paste the line with Command-V and read it before you press Return.
   It makes `/usr/local/bin` if needed and puts a link there named `tmouth` that points to this copy of TextMouth.
   If `sudo` asks for your administrator password, type it and press Return.
   Terminal shows no characters as you type the password.
4. Check the link with `tmouth --help`.
   If Terminal cannot find it, try `/usr/local/bin/tmouth --help`.

Moving the app breaks the link.
The command leaves an existing `tmouth` alone, so check where it points before you replace it.
If the path to the app contains a line break or a control that changes the direction of the text, Help leaves out the command.

## Read a file
<!-- id: terminal-read; keys: read, headings, chapter, info, audio, JSON, standard output; src: TextMouth/Platform/macOS/Terminal/TMouthReading.swift, TextMouth/Services/MarkdownCacheService.swift -->

The examples use files in Terminal's current folder.
Put quotes around a name with spaces.
For a name beginning with a hyphen, put `./` before it.
For a book kept unpacked, such as an EPUB or a DAISY book, give the name of its folder.
You can also give the name of an RTFD document or the `.mbox` folder that Mail exported.

```sh
tmouth read "Crates and Pages.epub"
tmouth read "Crates and Pages.epub" --headings
tmouth read "Crates and Pages.epub" --chapter 2
tmouth read "Orders.mbox" --headings
tmouth info "Crates and Pages.epub"
tmouth info "Crates and Pages.epub" --json
```

`read` sends the words to standard output, with one `#` for a first-level heading, two for a second-level heading and so on.
In the headings list, the number before each heading is the chapter to give to `--chapter`, starting at 1.
Several headings can be in the same chapter.
For an audiobook, use `--headings` to list its chapters or `info` for details such as the duration.
Neither command plays the book.

For a file with a password, enter it when prompted in Terminal.
The command asks once with typing hidden.
It takes no password on the command line or from a pipe.
TextMouth cannot read a copy-protected Kindle or EPUB book.

## Convert a file
<!-- id: terminal-convert; keys: export, Markdown, BRF, PEF, --out, --force; src: TextMouth/Platform/macOS/Terminal/TMouthWriting.swift, TextMouth/Views/Export/TextExportWriter.swift -->

```sh
tmouth convert "Crates and Pages.epub" --to md
tmouth convert "Crates and Pages.epub" --to brf --out "Order form.brf"
```

The first command saves `Crates and Pages.md` beside the original.
The second names the new file.
Each prints the path it saved.
`tmouth --help` lists the formats available in this copy of TextMouth.
The writers use their starting options in [Export](exporting-books.md), but leave a book's pictures out.
To keep pictures, use Export… in TextMouth.

Choose an existing folder outside the library and any book package.
For an unpacked book, save the new file outside the original folder.
Use `--force` only when you mean to replace an existing output file.
The command leaves the input and any links alone.
If another program saves the output file while TextMouth is reading or asking for a password, the conversion stops and that save stays in place.

## Find a library book and its bookmarks
<!-- id: terminal-library; keys: list, search, UUID, book ID, --data-dir, bookmarks; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, TextMouth/Platform/macOS/Terminal/TMouthLibrary.swift, TextMouth/Platform/macOS/Terminal/TMouthWriting.swift -->

```sh
tmouth list
tmouth search "coil of cable"
tmouth info "Crates and Pages"
tmouth --data-dir "Library copy" list --json
```

`list` gives each book's title, author when known and ID.
`search` looks for the phrase in titles, authors and saved reading text on this Mac.
It gives the first matching passage per book when it finds one in the text.
The straight apostrophes and quotation marks of your keyboard also find a book's curly ones, and a title given to `info` is taken the same way.
A book whose reading text is in the cloud can still match by title or author.
A [book with a password](book-passwords.md) can match by title or author alone.

An existing file takes precedence over a title.
Start a path with `./`, `../` or `/` to ask for a file even if it has gone missing.
Use the ID from `list` or `search` if a title looks like a path, matches a file or belongs to several books.
For a library book, `info` includes saved bookmarks and headings when available.
For a protected library book it omits them, even if the book is open in TextMouth.
To read the book, give `tmouth read` the path to the protected file and enter the password in Terminal.
For an audiobook, `search` can find words in a saved transcript, while `info` gives the recording's chapters.
The commands read the last saved library and never add a book, change a bookmark or download missing reading text.
`--data-dir` takes the folder that contains `library.json`.

## List or extract an archive
<!-- id: terminal-archive; keys: ZIP, RAR, 7z, tar, gzip, bzip2, xz, Zstandard; src: TextMouth/Platform/macOS/Terminal/TMouthArchive.swift, TextMouth/Services/ArchiveExtraction.swift -->

```sh
tmouth archive list Books.tar.gz
tmouth archive extract Books.tar.gz --out "Unpacked books"
```

Listing checks the contents before it prints the names, so a large archive can take time.
Extraction needs a new folder.
Without `--out` the example would create a folder named Books beside the archive.
The command stops if an entry in the archive is a link, has an absolute path or uses `..` as a folder name.
For some 7z and RAR files, TextMouth cannot tell a wrong password from a damaged archive and reports both possibilities.

## Inspect a saved feed
<!-- id: terminal-feed; keys: RSS, Atom, JSON Feed, OPML, enclosure, transcript; src: TextMouth/Platform/macOS/Terminal/TMouthFeed.swift, TextMouth/Feeds/FeedParser.swift, TextMouth/Feeds/FeedOPML.swift -->

```sh
tmouth feed Episodes.xml
tmouth feed Podcasts.json --json
tmouth feed Subscriptions.opml
```

An item can have a web address, a media file, transcripts and a file of headings.
The command lists their addresses without following them.
For a list of subscriptions, use a file ending in `.opml`.

## Use the output in a script
<!-- id: terminal-scripts; keys: JSON, UTF-8, error, status, stderr, localization; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, TextMouthProductionTests/TMouthTests.swift -->

Text is UTF-8.
For `info`, `list`, `search`, `archive list` and `feed`, add `--json` for a single JSON document with English keys in every interface language.
The status is 0 on success, including a search with no matches.
An error goes to standard error with status 2 for command syntax or 1 for a command that failed.
