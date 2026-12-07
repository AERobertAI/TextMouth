#!/usr/bin/env python3
"""build-reader.py OUTPUT [WORKFOLDER]: builds the reader program `fuzz.py` runs, from this repository's sources.

    python3 -I Scripts/test/kf8-fuzz/build-reader.py /path/to/reader /path/to/work

It compiles the Kindle reader, the shared HTML converter, the Markdown chapter parser, and the EPUB reader's
chapter type with `swiftc` (optimized, Swift 5 mode), linked against the packages an earlier Release build left in
`build/DerivedData/Build/Products/Release` (or under `$KF8_FUZZ_BUILD`; SwiftSoup, cmark-gfm, ZIPFoundation, and the
project's modules the files import, such as TextMouthBase), with `Stubs.swift` for the app types around them. It is heavy: run it under the heavy-work lock, as every build of this Mac is:

    python3 -I Scripts/agents/run_locked.py kf8-reader python3 -I Scripts/test/kf8-fuzz/build-reader.py ...

WORKFOLDER (default: next to OUTPUT) holds the module cache and a copy of the chapter types; its files are
overwritten by every build. Nothing is deleted.
"""
import os
import subprocess
import sys

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))

# swift_package.py is in Scripts; python3 -I leaves that folder out of sys.path.
sys.path.insert(0, ROOT + "/Scripts")
import swift_package  # noqa: E402  (imported by path, after sys.path is set)
# The folder holding DerivedData: this repository's build folder, or another checkout's when an agent's worktree
# has none of its own (set KF8_FUZZ_BUILD to that checkout's `build` folder).
BUILD = os.environ.get("KF8_FUZZ_BUILD", ROOT + "/build")
PRODUCTS = BUILD + "/DerivedData/Build/Products/Release"
CHECKOUTS = BUILD + "/DerivedData/SourcePackages/checkouts"

PARSERS = """MOBIBook MOBIError MOBIHeaders MOBIHuffman MOBIIndex MOBIMarkup MOBIPalmDatabase MOBIParser MOBIText KF8Book KF8Layout
KFXSignature MarkupGuard MarkupScanner MarkupNesting HTMLToMarkdownConverter HTMLReadingText MarkdownParser MarkdownTree MarkdownEmphasis MarkdownHeadingAnnotation MarkdownLiteral
MarkdownMarker MarkdownMarkerWriter MarkdownPageMarker PublicationSemantics ParserUtilities DocumentByteLimit ArchiveEntryReader
XMLInputGuard EPUBParser EPUBParser+Navigation ExtractionReport PackageSAXParser PDFExtractionDiagnostics
BookPages EPUBMetadata AuthorPlaceholder""".split()


def sources():
    """The repository's Swift files the reader compiles as they are: the PARSERS words and the UTF-16 offsets."""
    return [f"{ROOT}/TextMouth/Parsers/{name}.swift" for name in PARSERS] + [ROOT + "/TextMouth/Base/StringUTF16Offsets.swift"]


def compile_command(output, work):
    """The swiftc command that builds the reader into `output`, with the module cache and the chapter types in `work`.

    The files are compiled in the project's package (R108): they use `package` declarations, their own and those of
    the project's modules they import, whose modules and static libraries the Release build left in PRODUCTS."""
    files = sources() + [work + "/Chapters.swift", HERE + "/Main.swift", HERE + "/Stubs.swift"]
    # SwiftSoup and cmark-gfm (with its extensions) are vendored static libraries (libSwiftSoup.a, libcmark-gfm.a);
    # the ZIPFoundation package leaves an object.
    objects = [f"{PRODUCTS}/libSwiftSoup.a", f"{PRODUCTS}/libcmark-gfm.a", f"{PRODUCTS}/ZIPFoundation.o"]
    # The libraries of the project's modules the files import, and of those below them.
    objects += [str(library) for library in swift_package.libraries(sources(), PRODUCTS)]
    return [
        "swiftc", "-swift-version", "5", *swift_package.package_flags(), "-I", PRODUCTS,
        "-I", ROOT + "/Vendor/swift-cmark/src/include",
        "-I", ROOT + "/Vendor/swift-cmark/extensions/include",
        "-I", CHECKOUTS + "/ZIPFoundation/Sources/CZLib",
        "-module-cache-path", work + "/modcache", "-parse-as-library", "-lz", "-lc++",
        "-O", "-o", output,
    ] + files + objects


def main():
    output = os.path.abspath(sys.argv[1])
    work = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else os.path.dirname(output)
    os.makedirs(work + "/modcache", exist_ok=True)
    # Chapter and Heading are in DocumentContent.swift beside types that pull in the whole app: copy just them.
    text = open(ROOT + "/TextMouth/Parsers/DocumentContent.swift").read()
    with open(work + "/Chapters.swift", "w") as handle:
        handle.write("import Foundation\n" + text[text.index("struct Chapter {"):text.index("extension String {")])
    sys.exit(subprocess.run(compile_command(output, work), check=False).returncode)


if __name__ == "__main__":
    main()
