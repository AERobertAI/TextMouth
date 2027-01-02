# TextMouth in Terminal on the Mac
<!-- id: terminal-mac; keys: tmouth, command line, CLI, VoiceOver, braille; src: TextMouth/Platform/macOS/Terminal/TMouth.swift -->

`tmouth` prints a book, its headings or information about it, finds books in your library and converts files.
It can also unpack an archive and tell you what a saved feed contains.
For your library it can [add files](#adding-files-to-the-library), [open a book](#opening-a-book) and [remove books](#removing-books).
It leaves your place in a book alone.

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

## Commands that need TextMouth open
<!-- id: terminal-running-app; keys: background, starts TextMouth, in front, did not answer, another version, update, --data-dir; src: TextMouth/Platform/macOS/Terminal/AppCaller.swift, TextMouth/Platform/macOS/Terminal/TMouthTalk.swift -->

Only TextMouth itself changes your library, so it does the work of `tmouth import`, `tmouth open` and `tmouth delete`.
If it is closed, the command opens it, says "TextMouth is open now." and leaves it open.
Terminal stays in front, so you can answer a question right away.
Only `tmouth open` brings TextMouth to the front, once the book opens.
These commands use the library that TextMouth has open and take no `--data-dir`.

"Quit TextMouth and open it again." means that the open TextMouth is another version than the command, as after an update.
The command says that TextMouth did not answer after a minute without a reply, or when TextMouth quits during the work.
The work may then be done or not, so look with `tmouth list`.

## Adding files to the library
<!-- id: terminal-import; keys: tmouth import, --folder, originals, progress, Control-C, permission, Documents, Downloads; src: TextMouth/Platform/macOS/Terminal/TMouthImport.swift, TextMouth/Platform/macOS/Terminal/TerminalImport.swift -->

```sh
tmouth import "Crates and Pages.epub"
tmouth import *.epub Orders.zip "Talking book" --folder "Book club"
```

The command adds files and folders [as TextMouth does in its window](adding-books.md), one after another.
It gives the title and ID of each book that comes in.
If a file doesn't come in, or only in part, you hear why and the command goes on with the next.
The originals stay as they are, whatever you chose for [After Importing a Book](settings-storage.md#import-behavior).
A [book with a password](book-passwords.md) comes in locked.

Give `--folder` the name of a folder in your library, including any parent folders separated by `/`.
The command doesn't make a new one.

After ten seconds without news you hear how far the import is, and then every half minute if that has changed.
Control-C cancels the import, as Cancel Import does in the Library window.
The books that came in before it stay in the library.

TextMouth reads the files, not Terminal.
So macOS may first ask, in a window of its own, whether TextMouth may read files in your Documents, Downloads or Desktop folder.

### Questions during an import
<!-- id: terminal-import-questions; keys: --keep-both, --replace, --separate-books, --one-audiobook, --unpacked-books, --everything, duplicate, password; src: TextMouth/Platform/macOS/Terminal/TMouthImport.swift, TextMouth/Platform/macOS/Terminal/TerminalImport.swift, TextMouth/Platform/macOS/Terminal/ImportTalk.swift -->

What TextMouth would ask in its window, the command asks in Terminal.
Type the letter it names and press Return, or press Return alone to leave the file out.
A flag answers the question beforehand, for every file you name:

- `--keep-both` or `--replace` for [a book that is in the library already](duplicate-books.md);
- `--separate-books` or `--one-audiobook` for [a large archive](reads-text-files.md#rar-archives);
- `--unpacked-books` or `--everything` for [a folder with unpacked books and single files](adding-books.md#a-folder-of-several-books).

Where nobody can answer, as in a script, the file stays out and the command names the flags.
For an archive with a password, type the password when the command asks for it.
Terminal shows no characters as you type, and TextMouth doesn't remember the password.

An archive or a folder can bring several books.
The command doesn't ask about those that your library has, but leaves them out and gives the ID of each.
With `--keep-both` or `--replace` they come in too.
A TextMouth package (.tmb) of a book that your library has stays out with any flag.

Two offers of the window aren't made in Terminal: a new folder for the books of an archive, and [transcribing an audiobook](duplicate-books.md#offer-to-transcribe-after-importing).

## Opening a book
<!-- id: terminal-open; keys: tmouth open, reader, bring to front, Finder, double-click, several books; src: TextMouth/Platform/macOS/Terminal/TMouthOpen.swift, TextMouth/Platform/macOS/Terminal/AppCaller.swift -->

```sh
tmouth open "Crates and Pages"
tmouth open "Crates and Pages.epub"
```

The first command opens a book of your library by its title or ID.
The second adds the file to the library and then opens it, with the questions and flags of [`tmouth import`](#adding-files-to-the-library).
If your library has that file's book already, the command opens the book without asking.
If the file has changed since you added it, the command asks whether to keep both books or replace the old one.
Return alone then opens neither.

A file and a title are told apart [as for `tmouth info`](#find-a-library-book-and-its-bookmarks).
If an archive or a folder brings several books, none of them opens.
You get the ID of each, to open the one you want.
TextMouth itself asks for the password of a book that has one.

## Removing books
<!-- id: terminal-delete; keys: delete, rm, Trash, --force, --keep-files, --yes, open now, did not answer; src: TextMouth/Platform/macOS/Terminal/TMouthDelete.swift, TextMouth/Platform/macOS/Terminal/AppCaller.swift, TextMouth/Platform/macOS/Terminal/LibraryViewModel+AppRequests.swift -->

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

A book stays while it is open, plays or is being worked on, and so does an episode or article of a feed.
After Edit Text a book stays until you have quit TextMouth, which can't tell when you are done in your editor.
The command says why and goes on to the next book.
If the Trash doesn't take the files, the book stays too.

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

The status is 0 on success, including a search with no matches.
An error goes to standard error with status 2 for command syntax or 1 for a command that failed.
Even one failed file, or one book that stays, gives status 1 after all of them have been tried.
So does a file that came in only in part, or that the library had already.
After Control-C the status is 130.
If the program receiving the output stops accepting it, `tmouth` stops before the next file.

### Results of import, open and delete
<!-- id: terminal-rows; keys: JSON, row, input, action, error, candidates, not-tried, in-library; src: TextMouth/Platform/macOS/Terminal/TMouthTalk.swift, TextMouth/Platform/macOS/Terminal/TMouthImport.swift, TextMouth/Platform/macOS/Terminal/TMouthOpen.swift, TextMouth/Platform/macOS/Terminal/TMouthDelete.swift, TextMouth/Platform/macOS/Terminal/AppRequest.swift -->

Where nobody can answer a question, `tmouth delete` needs `--yes`, and `tmouth import` and `tmouth open` [a flag](#questions-during-an-import).
With `--json` each of the three lists a row for each book or file, also for those that stayed as they were.
`input` is the number of the name you gave, and `title` and `id` are the book's.
Where `success` is true, `action` is `added`, `replaced`, `opened`, `trash`, `delete` or `keep-files`.
Where it is false, `error` takes the place of `action`, and for a file `file` is its name and `message` the reason in words:

- `not-found`, or `several-books` with their IDs as `candidates`;
- `in-library` for a file whose book the library has, with that book's title and ID;
- `incomplete` for a file that came in only in part, in a second row for its book;
- `declined` for a question you didn't agree to, and `cancelled` for an import that was cancelled;
- `open`, `busy` or `feed-item` for a book that has to stay, and `changed` for one that is no longer what the command found;
- `failed` if a file couldn't be added, or if a book's files couldn't go, so that it stays;
- `not-saved` if the library couldn't be saved: a book you added isn't in it, and one you removed can be listed again, without its files, the next time TextMouth opens;
- `no-folder` if the library has no folder of that name, `unavailable` if it can't be changed now, and `no-answer` if TextMouth didn't answer.

After the last three and after `cancelled`, the rest are `not-tried`.
A book or file you named twice has one row, and an archive has one for each of its books.
