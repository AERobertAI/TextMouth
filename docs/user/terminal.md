# TextMouth in Terminal on the Mac
<!-- id: terminal-mac; keys: tmouth, command line, CLI, VoiceOver, braille; src: TextMouth/Platform/macOS/Terminal/TMouth.swift -->

`tmouth` prints a book, its headings or information about it, finds books in your library and converts files.
It can also unpack an archive, tell you what a saved feed contains and [remove books from your library](#removing-books).
It leaves your place in a book alone.
Only `tmouth delete` needs TextMouth to be open, and opens it if it is closed.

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

## Ask about one command
<!-- id: terminal-options; keys: short flags, options, version, help, groups; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, TextMouth/Base/BuildIdentity.swift -->

```sh
tmouth convert -h
tmouth archive list --help
tmouth --version
```

Use `-h` or `--help` after a command to hear just its instructions and the flags it takes.
Use `tmouth --version` to hear the version of TextMouth that the link starts.
If you mistype a flag, the error names it and gives the choices for that command.

You can type `-j` for `--json`, `-c` for `--chapter`, `-t` for `--to`, `-o` for `--out`, `-f` for `--force`, `-k` for `--keep-files` and `-y` for `--yes`.
You can join short flags.
Put one that takes a value last, as in `-ft md` for `--force --to md`.
The value can follow the letter with no space, so `-tmd`, `-t md` and `--to=md` mean the same thing.
For an output name beginning with a hyphen, attach it to the flag, as in `--out=-draft.txt`.
Put `--` before a file or search word that begins with a hyphen, as in `tmouth read -- -notes.txt`.
Even a single `-` after `--` counts as a name or search word.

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
tmouth read "Crates and Pages.epub" -c2
tmouth read "Orders.mbox" --headings
tmouth info "Crates and Pages.epub"
tmouth info "Crates and Pages.epub" --json
```

`read` sends the words to standard output, with one `#` for a first-level heading, two for a second-level heading and so on.
In the headings list, the number before each heading is the chapter to give to `--chapter`, starting at 1.
Several headings can be in the same chapter.
For an audiobook, use `--headings` to list its chapters or `info` for details such as the duration.
Neither command plays the book.
`info` lists every author the document names separately.
In the JSON from `info`, `list` and `search`, `author` is the first name or `null`.
For several authors, `authors` lists all of them in order, including the first.

For a file with a password, enter it when prompted in Terminal.
The command asks once with typing hidden.
It takes no password on the command line or from a pipe.
TextMouth cannot read a copy-protected Kindle or EPUB book.

## Read from a pipe
<!-- id: terminal-pipe; keys: clipboard, pbpaste, standard input, --from, UTF-8, OPML; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, TextMouth/Platform/macOS/Terminal/TMouthReading.swift, TextMouth/Platform/macOS/Terminal/TMouthFeed.swift -->

Use a single `-` in place of one file.
For example, the first command prints the text you copied to the clipboard.

```sh
pbpaste | tmouth read -
pbpaste | tmouth info - --from md -j
pbpaste | tmouth convert - --from html -o Notes.docx
cat Subscriptions.xml | tmouth feed -
```

`read`, `info` and `convert` take UTF-8 plain text from a pipe.
For Markdown add `--from md`, or for HTML add `--from html`.
Those options apply only to the pipe.
`feed -` tells a feed from an OPML subscription list by its contents.
The same size limits apply as for files.
Without input, the command tells you at once instead of waiting for you to type.

## Convert a file
<!-- id: terminal-convert; keys: export, Markdown, BRF, PEF, --out, --force; src: TextMouth/Platform/macOS/Terminal/TMouthWriting.swift, TextMouth/Views/Export/TextExportWriter.swift -->

```sh
tmouth convert "Crates and Pages.epub" --to md
tmouth convert "Crates and Pages.epub" --to brf --out "Order form.brf"
tmouth convert book.epub -o book.docx
```

The first command saves `Crates and Pages.md` beside the original.
The second names the new file.
The third takes the format from the new file's extension.
If you give both `--to` and `--out`, `--to` decides the format.
For a pipe, `tmouth convert - -t txt` saves `stdin.txt` in Terminal's current folder.
Each prints the path it saved.
`tmouth convert -h` lists the formats available in this copy of TextMouth.
The writers use their starting options in [Export](exporting-books.md).
They keep [the book's authors](exporting-books.md#titles-authors-and-links) even when you convert a file outside the Library.
EPUB and tagged PDF keep pictures.
If the writer leaves any out, `tmouth convert` names up to three in its error output or says why it left them all out.

Choose an existing folder outside the library and any book package.
For an unpacked book, save the new file outside the original folder.
Use `--force` only when you mean to replace an existing output file.
The command leaves the input, hard links to it and symbolic links alone.
If you create or change the output file while TextMouth reads, it skips that conversion and keeps your save.

## Give several files at once
<!-- id: terminal-batches; keys: wildcard, folder, conversion, errors, order; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, TextMouth/Platform/macOS/Terminal/TMouthWriting.swift -->

```sh
tmouth read One.md Two.md
tmouth info *.epub -j
tmouth convert *.epub -t txt
tmouth convert *.epub -t txt -o Copies
tmouth feed Today.xml Yesterday.xml
tmouth archive list One.zip Two.zip
```

These commands take the files in the order Terminal gives them.
If one fails, you hear its name and the command goes on to the next.
For several files, `info` takes filenames only.

The first conversion puts a text file beside each EPUB.
The second puts all the text files in the existing folder "Copies".
An existing folder takes a single book's file the same way, so `*.epub` may match just one.
For several inputs, always give `-t` a format.
Even with `-f`, the command protects every input and each file it has already saved.
It also protects a later book's output if you save it while an earlier book waits for a password.

## Find a library book and its bookmarks
<!-- id: terminal-library; keys: list, search, UUID, book ID, --data-dir, bookmarks; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, TextMouth/Platform/macOS/Terminal/TMouthLibrary.swift, TextMouth/Platform/macOS/Terminal/TMouthWriting.swift -->

```sh
tmouth list
tmouth list --folder "Book club" --limit 5
tmouth search "coil of cable"
tmouth search "coil of cable" --folder Orders/July --limit 2
tmouth info "Crates and Pages"
tmouth --data-dir "Library copy" list --json
```

`list` gives the title, up to two authors and the number of any others, then the ID.
`search` looks in the title, every author's name and the saved reading text on this Mac.
It gives the first matching passage per book when it finds one in the text.
For the author fields in `--json` output, see [Read a file](#read-a-file).

With either command, give `--folder` the folder's name in the library, including any parent folders separated by `/`.
It includes books in all the folders inside that one.
Give `--limit` a positive whole number to stop after that many matching books, in library order.
The straight apostrophes and quotation marks of your keyboard also find a book's curly ones, and a title given to `info` is taken the same way.
A book whose reading text is in the cloud can still match by title or author.
A [book with a password](book-passwords.md) can match by title or first author alone.

An existing file takes precedence over a title.
Start a path with `./`, `../` or `/` to ask for a file even if it has gone missing.
Use the ID from `list` or `search` if a title looks like a path, matches a file or belongs to several books.
For a library book, `info` gives all the authors and includes saved bookmarks and headings when available.
For a protected library book, it omits the other authors, bookmarks and headings, even if the book is open in TextMouth.
To see the authors or read the text, give `tmouth info` or `tmouth read` the protected file's path and enter the password in Terminal.
For an audiobook, `search` can find words in a saved transcript, while `info` gives the recording's chapters.
These commands read the last saved library and never add a book, change a bookmark or download missing reading text.
`--data-dir` takes the folder that contains `library.json`.

## Removing books
<!-- id: terminal-delete; keys: delete, rm, Trash, --force, --keep-files, --yes, open now, did not answer; src: TextMouth/Platform/macOS/Terminal/TMouthDelete.swift, TextMouth/Platform/macOS/Terminal/AppCaller.swift, TextMouth/Platform/macOS/Terminal/LibraryViewModel+AppRequests.swift; status: incomplete; issues: B391 -->

```sh
tmouth delete "Crates and Pages"
tmouth delete "Crates and Pages" "Order form" 8A7CCBE8-B291-4A8F-9F6B-146E54226F37
tmouth delete -fy "Order form"
```

The first command asks you, then removes the book and moves its files to the Trash.
Type `y` and press Return to remove it.
Return alone, or any answer but `y` or `yes`, keeps the book.
The second asks about each of three books in turn, the last one named by its ID.
The third asks nothing and deletes the files permanently.

- `-f` or `--force` deletes the files permanently.
- `-k` or `--keep-files` only removes the book from the library, as Remove from Library Only does.
- `-y` or `--yes` asks nothing, and goes with either of the others, as in `-ky`.

Only these flags say what becomes of the files, whatever you chose under [Removal Behavior](settings-storage.md#removal-behavior-and-library-statistics).
The question tells you if the files stay for [another book that uses them](removing-books.md#two-books-that-use-the-same-files), and if sync also deletes the book on your other devices.

Give the whole title, in capitals or not, or the ID from `tmouth list`.
If a title belongs to several books, you get the title, authors and ID of each.
The list and the question name the authors as `tmouth list` does, but only the first for a book with a password or a file that is only in the cloud.
If any name fits no book or several, the command removes none of the books you named.

If TextMouth is closed, the command opens it, says "TextMouth is open now." and leaves it open.
TextMouth can come to the front by that: go back to Terminal to answer the question.
A book stays while it is open, plays or is being worked on, and so does an episode or article of a feed.
After Edit Text a book stays until you have quit TextMouth, which can't tell when you are done in your editor.
The command says why and goes on to the next book.
If the Trash doesn't take the files, the book stays too.

"Quit TextMouth and open it again." means that the open TextMouth is another version than the command, as after an update.
The command says that TextMouth did not answer after a minute without a reply, or when TextMouth quits during a removal.
The book may then be gone or not, so look for it with `tmouth list`.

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
<!-- id: terminal-scripts; keys: JSON, UTF-8, error, status, stderr, localization; src: TextMouth/Platform/macOS/Terminal/TMouth.swift, TextMouth/Platform/macOS/Terminal/TMouthDelete.swift, TextMouthProductionTests/TMouthTests.swift -->

Text is UTF-8.
For `info`, `list`, `search`, `archive list` and `feed`, add `--json` for a single JSON document with English keys in every interface language.
For several files, the document is a list of the successful results in order.
For example, two archives give two lists of names inside one list.

`tmouth delete` needs `--yes` where nobody can answer its question.
With `--json` it lists a row for each book, also for those that stayed.
A book you named twice has one row.
`input` is the number of the name you gave, `title` and `id` are the book's, and `action` is `trash`, `delete` or `keep-files`.
Where `success` is false, `error` takes the place of `action`:

- `not-found`, or `several-books` with their IDs as `candidates`;
- `open`, `busy` or `feed-item` for a book that has to stay, `declined` for one you kept, and `changed` for one that is no longer what the question said;
- `failed` if its files couldn't go, so that the book stays;
- `not-saved` if they did but the library couldn't be saved, so that the book can be listed again, without its files, the next time TextMouth opens;
- `unavailable` if the library can't be changed now, and `no-answer` if TextMouth didn't answer; the books after it are `not-tried`.

The status is 0 on success, including a search with no matches.
An error goes to standard error with status 2 for command syntax or 1 for a command that failed.
Even one failed file, or one book that stays, gives status 1 after all of them have been tried.
If the program receiving the output stops accepting it, `tmouth` stops before the next file.
