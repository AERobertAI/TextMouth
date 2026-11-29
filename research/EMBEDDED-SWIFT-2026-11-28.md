# Embedded Swift for TextMouth's readers, November 28, 2026

Research, not a build.
The user's question: could the readers and parsers be written in Embedded Swift to make the app smaller?
They had heard that Embedded Swift is weak at Unicode strings and not meant for native apps.
Labels: **(web)** read on the page this session, **(read)** read in this repository or measured here, **(recalled)** and **(estimate)** not checked.
The docs at `docs.swift.org/embedded` load their text with JavaScript; their DocC JSON (`…/data/documentation/embedded/<page>.json`) was read instead, and those are the links below.

## Answer in brief

- **No.** It would not make the app smaller, and it might make it larger.
- Both things the user heard are about right:
  - Unicode-aware `String` work needs a separate tables library, linked by hand.
  - The docs say not to mix Embedded code with full Swift code. They say desktop targets are "not the typical targets", and only for experimentation.
- The main saving Embedded Swift offers is a runtime of under a kilobyte instead of megabytes. On Apple platforms that saving is zero, because the Swift runtime and Foundation are already in the OS, not in the app.
- An Embedded module would also have to carry its own copies of things the OS provides free today:
  - the standard library code it uses;
  - the Unicode tables;
  - replacements for `XMLParser`, `Data`, and the text encodings.
- Xcode 27.2 cannot compile Embedded Swift at all; it needs a swift.org toolchain.
- Better levers exist, below.
  The largest is reflection metadata `none` applied to the parser code alone, in its own module. That needs no new language.

## 1. What Embedded Swift is, in Swift 6.4

### Status
- It is still experimental. The docs' landing page says "Embedded Swift is experimental. Public releases of Swift do not support Embedded Swift, yet" ([landing](https://docs.swift.org/embedded/data/documentation/embedded.json)) **(web)**.
- The release posts for 6.2 and 6.4, and the Embedded posts for 6.3 and 6.4, list improvements; none of them calls it stable **(web)**:
  [6.2](https://swift.org/blog/swift-6.2-released/), [6.3](https://swift.org/blog/embedded-swift-improvements-coming-in-swift-6.3), [6.4](https://swift.org/blog/embedded-swift-improvements-coming-in-swift-6.4/), [6.4 released](https://swift.org/blog/swift-6.4-released/).
- It is turned on with `-enable-experimental-feature Embedded -wmo`. Builds without whole-module optimization are "intentionally unsupported long-term" ([status](https://docs.swift.org/embedded/data/documentation/embedded/status.json)) **(web)**.
- Its ABI is not stable: "do not mix code built with different compiler versions" ([ABI](https://docs.swift.org/embedded/data/documentation/embedded/abi.json)) **(web)**.
- `#if hasFeature(Embedded)` and `@_unavailableInEmbedded` are "not considered source stable" ([conditional compilation](https://docs.swift.org/embedded/data/documentation/embedded/conditionalcompilation.json)) **(web)**.
- Apple's toolchain does not include it.
  A Swift team member wrote: "Wasm and Embedded Swift are not supported in the Xcode toolchain, you'll have to use toolchains from swift.org" ([forums, September 2025](https://forums.swift.org/t/embedded-swift-build-errors-on-macos-26-xcode-26/82128)) **(web)**.
  - Probe on this Mac, Xcode 27.2 (Swift 6.4.2): `swiftc -enable-experimental-feature Embedded -wmo` fails with "unable to load standard library" for `arm64-apple-macos14`, `arm64-apple-ios26`, and `arm64-apple-none-macho` alike.
  - The toolchain has no `lib/swift/embedded` folder **(read)**.

### What it leaves out or limits
Every row is from the status page ([status](https://docs.swift.org/embedded/data/documentation/embedded/status.json)) **(web)** unless another link is given.
- **Existentials and `any`.** Since 6.4, every `any P` and `Any` may be formed ([6.4](https://swift.org/blog/embedded-swift-improvements-coming-in-swift-6.4/)) **(web)**.
  - Still not allowed: casting to an existential (`as? any P`), opening one, or calling a generic function on one ([existentials](https://docs.swift.org/embedded/data/documentation/embedded/existentials.json)) **(web)**.
  - In 6.2 only class-bound existentials were allowed **(web, the 6.2 status file)**.
- **Reflection (`Mirror`), `Codable`, Objective-C interop, library evolution:** "intentionally unsupported long-term".
  - `Array.description` and printing arbitrary values go with them.
- **Generics:** every generic must be fully specialized; there is no unspecialized code at run time ([existentials](https://docs.swift.org/embedded/data/documentation/embedded/existentials.json)) **(web)**.
  - Non-final generic class methods are not allowed ([page](https://docs.swift.org/embedded/data/documentation/embedded/nonfinalgenericmethods.json)) **(web)**.
- **Throwing:** untyped `throws` now works. It boxes an `any Error`, which "typically requires a heap allocation", so typed throws are preferred ([6.4](https://swift.org/blog/embedded-swift-improvements-coming-in-swift-6.4/)) **(web)**.
  - In 6.2 untyped `throws` was "intentionally unsupported" **(web, the 6.2 status file)**.
- **Concurrency:** "Partial, experimental (basics of actors and tasks work in single-threaded concurrency mode)"; 6.4 added throwing tasks and task groups **(web)**.
- **Not yet supported:** weak and unowned references, parameter packs.
  - Key paths work only as compile-time constants to stored properties.
  - Assertion messages must be `StaticString`.
- **Indirect enums** are not in the table; the page says "Anything not listed below: Yes" **(web)**, so presumably yes, unconfirmed.
- **Foundation:** no page mentions it. It is not available in Embedded mode, and no FoundationEssentials build for it exists **(recalled)**.

### Strings and Unicode
- Full `String`, with interpolation, arrived in 6.2 ([6.2](https://swift.org/blog/swift-6.2-released/), [WWDC25 245](https://developer.apple.com/videos/play/wwdc2025/245/)) **(web)**.
- The Unicode data tables are a separate archive, `libswiftUnicodeDataTables.a`, which the program must link by hand ([strings](https://docs.swift.org/embedded/data/documentation/embedded/strings.json)) **(web)**. They are needed for:
  - comparing Strings for equality, and sorting them;
  - hashing, and so a String as a dictionary key;
  - `String.count`;
  - `split()`, iterating characters, and indexing;
  - `uppercased()` and `lowercased()`.
- They are not needed for:
  - `StaticString`;
  - creating, joining, interpolating, and printing Strings;
  - the `.utf8`, `.utf16`, and `.unicodeScalars` views.
- So normalization, grapheme breaking, and comparison work, but only with the tables linked in. Without them the link fails on `_swift_stdlib_getNormData` and similar symbols **(web)**.
- Their size: the docs say only "non-negligible" **(web)**. No figure in kilobytes was found.
  In a normal app the same tables live in the OS's `libswiftCore` and cost the app nothing **(recalled)**.

## 2. Can an app for Apple platforms use it?

- **Mixing is advised against.** "Do not mix Embedded Swift code with full Swift code, as the ABIs are different" ([ABI](https://docs.swift.org/embedded/data/documentation/embedded/abi.json)) **(web)**.
  - The calling convention is the same "as of today", but "there should not be expectations that the ABI of Embedded Swift is compatible".
  - Symbols are mangled `$e…`, not `$s…`.
  - Class metadata and witness tables differ.
  - The Swift Evolution vision document names "a single component / library is built using Embedded Swift for an environment that otherwise has other code" as a use case.
    It leaves how the two modes would work together as an open question ([vision](https://github.com/swiftlang/swift-evolution/blob/main/visions/embedded-swift.md)) **(web)**.
- **The boundary is the C ABI.** Exporting with `@_cdecl`, `@_extern`, or `@_expose` "will match the right calling conventions that C/C++ expects" ([ABI](https://docs.swift.org/embedded/data/documentation/embedded/abi.json)) **(web)**.
  - `@c` (SE-0495) formalizes `@_cdecl` in 6.3 ([6.3](https://swift.org/blog/embedded-swift-improvements-coming-in-swift-6.3)) **(web)**.
  - No Swift type crosses the boundary: not `String`, `Data`, arrays, enums, or errors.
- **The cost of the boundary.** Each book's text, chapters, headings, and errors would cross as pointers and lengths, or as a hand-written C struct.
  - Every `String` crosses as UTF-8 bytes and is copied back into a new `String` on the far side.
  - A parser's result tree (`DocumentContent`, chapters, heading levels, page markers) would need a flat encoding of its own and a decoder on the app side: a second format to keep in step **(estimate)**.
  - The bytes and the conversion cost little time next to a parse; the cost is the code and the bugs.
- **How libraries link.** An Embedded library ships its source in the `.swiftmodule`, and the client compiles it ([libraries](https://docs.swift.org/embedded/data/documentation/embedded/libraries.json)) **(web)**.
  - 6.3 calls that model "not fully defined", with "various practical problems" ([6.3](https://swift.org/blog/embedded-swift-improvements-coming-in-swift-6.3)) **(web)**.
  - It assumes the final executable is built as Swift ([forums](https://forums.swift.org/t/embedded-swift-linkage-model/81441)) **(web)**.
- **Intended targets.** The docs call it "suitable for resource-constrained environments" ([introduction](https://docs.swift.org/embedded/data/documentation/embedded/introduction.json)) **(web)**.
  - Desktop targets "are not the typical targets for Embedded Swift" and serve for "experimentation" ([macOS guide](https://docs.swift.org/embedded/data/documentation/embedded/macosguide.json)) **(web)**.
  - WWDC24 names microcontrollers, kernel code, and the Secure Enclave ([WWDC24 10197](https://developer.apple.com/videos/play/wwdc2024/10197/)) **(web)**.
  - No page says in so many words "not for apps", and no forum thread was found of anyone shipping an Embedded module inside an iOS or macOS app.
- **Tools.**
  - Xcode: no, as above.
  - SwiftPM: `.enableExperimentalFeature("Embedded")` with `-wmo` as an unsafe flag, the form forum posts use ([forums](https://forums.swift.org/t/stdlib-platform-module-symbols-not-found-in-embedded-mode/78545)) **(web, search snippet)**.
    A package with unsafe flags cannot be a dependency by version **(recalled)**.
  - TextMouth builds with Xcode and XcodeGen, so the Embedded module would need its own swift.org toolchain, built outside Xcode, on this Mac and on GitHub's runners alike.

## 3. What TextMouth's parsers lean on

Counts over the 199 Swift files in `TextMouth/Parsers/`, as the number of files that use each thing **(read)**:
- `import Foundation`: 196.
- `Data`: 68. `URL`: 59. `FileHandle`: 11. `FileManager`: 16.
- `XMLParser`: 28. `XMLDocument` or `PortableXML`: 11.
- `String.Encoding` and other encoding work: 32. `NSString` or `NSAttributedString`: 21.
- Unicode-aware work: `Character` or `.count`, 159; `unicodeScalars`, 51; case and normalization calls, 53.
  - All of these need the tables in Embedded mode.
- `throws`: 115 files, 624 uses. Error types: 40.
- `any` existentials: 16. `Codable` or JSON: 5. `async`: 4. `@objc` or `NSObject`: 7, mostly `XMLParser` delegates.
- `Sendable`: 42. These are meant for the app's concurrency, not the parse itself.
- `SwiftSoup`: 17. `ZIPFoundation`: 13. Both are full-Swift packages built on Foundation.
- `PDFKit`, `Vision`, `AVFoundation`: 2, 1, and 2.
- The app's `…Wording` enums, for user-visible reasons: 26 files.
  - These tie the parsers to the app module, whatever the language mode.
- Reader services: `ArchiveExtraction` uses ZIPFoundation and `FileManager`.
  - The FFmpeg wrappers call C through the sandboxed helper; that is C interop, which Embedded allows. Their callers are `async` app code.
  - `OggHeaderReader` and the encoding code are byte work.

### Four parsers, judged
- **EPUB** (`EPUBParser*.swift`, 1,544 lines): very hard.
  - It needs ZIP and inflate (ZIPFoundation, on Foundation), an HTML tree (SwiftSoup, with classes and existentials), the XML package documents, and `FileManager`.
  - A port means a new ZIP reader, a new HTML parser, and a new XML parser, all of them extra code in the app where today Foundation's costs nothing.
- **DOCX** (`DOCXParser*.swift`, 3,342 lines): hard.
  - It is ZIPFoundation plus `XMLParser`'s SAX delegate (an `NSObject`), styles, numbering, and Unicode text building.
  - A port needs its own XML tokenizer, with entity refusal as strict as `XMLInputGuard`'s.
- **MOBI** (`MOBI*.swift`, 2,220 lines): the most portable, but only halfway.
  - The PalmDB records, PalmDOC LZ77, HUFF/CDIC, and the indexes are byte work on memory-mapped `Data` that would port to `[UInt8]` spans.
  - `MOBIBook` then hands HTML to SwiftSoup and `HTMLToMarkdownConverter`, which stay in full Swift, so its output still crosses the boundary as HTML.
- **PDF text** (`PDF*.swift`, about 2,000 lines): impossible.
  - It is PDFKit and Vision text recognition, Apple frameworks that Embedded code cannot call.
- **CSV**: not on main yet (the `sheets` agent's FMT15 today).
  Plain text goes through `TextFileDecoder` (1,078 lines), which uses `String.Encoding` for the legacy code pages. In Embedded mode those would need conversion tables of the app's own.

## 4. Size

### Today
- Train `1128-1829`, the iPhone Release build with the size settings **(read)**:
  - app 18.5 MB (18,483,491 bytes); executable 15.2 MB;
  - braille tables pack 1.9 MB; strings pack 1.2 MB.
- Of the executable's linked symbols (17.0 MB counted by `Scripts/ios/app-size.py`'s link-map pass), by library **(read)**:
  - TextMouth's own code, `TextMouthiOS`: 12.3 MB (72.4%);
  - FFmpeg: 3.5 MB; SwiftSoup: 0.5 MB;
  - LAME, cmark, liblouis, ZIPFoundation: 0.1 MB each.
  - `libswiftCore.tbd` and `Foundation.tbd` account for 12 KB and 9 KB of stubs: the runtime and Foundation are the OS's, not the app's.
- The link map shows the app as one object under full LTO, so no per-file figure exists.
- By line share, the parsers and reader services are 20 to 22% of the app's lines, about 2.5 to 2.7 MB of the 12.3 MB **(estimate)**.
  Without comments and blank lines they are 19%, about 2.3 MB **(estimate)**.

### What Embedded Swift could save
- It removes three things, at most **(estimate)**:
  - the runtime: zero here, since the OS has it;
  - type metadata, reflection, and witness tables for the parser types;
  - unspecialized generic code.
- It adds, against today **(estimate)**:
  - its own copy of every standard library routine the parsers use, since its library compiles into the client while full Swift calls the OS's;
  - the Unicode tables;
  - full specialization of every generic;
  - Swift replacements for `XMLParser`, `XMLDocument`, `String.Encoding`, and ZIP, plus the C-ABI glue on both sides.
- An upper bound for the metadata saving: reflection `none` across the whole app saved 3.3 MB of the iPhone app under LTO (`research/SWIFT-SIZE-FLAGS-2026-11-23.md`) **(read)**. The parsers' share of that would be perhaps 0.5 to 0.7 MB **(estimate)**.
- The net is likely about zero, or a gain in size, for a rewrite of a fifth of the app.

## 5. Line share

Counted with `wc -l` on main `3a9dc91ad` **(read)**:
- `TextMouth/Parsers/`: 61,161 lines in 199 files; app Swift under `TextMouth/`: 333,080. Both match the brief.
  Without comments and blank lines: 35,655 of 188,793, or 18.9%.
- Reader services:
  - The archive, FFmpeg, Ogg, `textutil`, audio converter, and MP3 tag files: 5,816 lines.
  - With `FileImportService*` (5,438): 11,254, close to the brief's 10,700.
- Shares:
  - Parsers alone: 18.4%.
  - With reader services: 20.1% to 21.7%.
  - With today's new readers (about 12,500 lines, on the same total): (61,161 + 11,254 + 12,500) / 345,580 = 24.6%.
  - So the brief's "about 22%, about a quarter after the merges" holds.

## 6. Recommendation

Not worth it. In order of value:
1. **Reflection metadata `none` on the parsers alone.** `-disable-reflection-metadata` is a per-module flag, and SwiftUI's need for field metadata was what stopped it app-wide (`research/SWIFT-SIZE-FLAGS-2026-11-23.md`) **(read)**.
   - Moving the parsers into a static-library target of their own, still full Swift and still under full LTO, would let it apply there alone. Perhaps 0.5 MB on each app **(estimate)**.
   - Cost: the parsers' 26 files that use the app's `…Wording` enums, and their model types, must move with them or behind a small interface.
   - Check first that no parser type goes through `Mirror` or `String(describing:)` for anything the user hears.
   - Measure with one GitHub size build before the move.
2. **Keep using Foundation in the parsers.** `XMLParser`, `Data`, and `String.Encoding` are in the OS and cost the app nothing; replacing them with Swift adds bytes.
   Drop Foundation only where a hot loop is slow, which is a speed question, not a size one.
3. **The lean audit's parser items** (`research/LEAN-AUDIT-2026-11-28.md`, Parsers): one byte-reading helper, one CRC-32 table, one whitespace collapse.
   They are worth doing for clarity; their saving is small, tens of KB at most **(estimate)**.
4. **Generics.** `-Osize` and full LTO are already on (`Scripts/size_settings.py`).
   - Specializations are 1.36 MB app-wide, and the earlier study judged marking them "never specialize" to "save little and cost speed" **(read)**.
   - `@inline(never)` on a few large generic parser helpers called from many places could shave a little, but only a size build can show it.
   - `@_specialize` adds specializations, so it is for speed, not size.
5. **The bigger items are elsewhere.** FFmpeg's 3.5 MB (trim its decoders, `research/FFMPEG-MINIMAL-RESEARCH-2026-11-16.md`), the 1.9 MB braille pack, and the 1.2 MB strings pack each outweigh any parser rewrite.

## What was not verified

- No Embedded Swift code was compiled, since Xcode 27.2 has no Embedded standard library and installing a swift.org toolchain was out of scope.
  The size effects in sections 4 and 6 are estimates.
- The Unicode tables' size in kilobytes.
- Whether anyone ships an Embedded module inside an iOS or macOS app.
- The per-module reflection saving: it needs one GitHub size build with the parsers split out.
