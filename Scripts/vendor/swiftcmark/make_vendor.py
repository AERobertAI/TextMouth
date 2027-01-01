#!/usr/bin/env python3
"""make_vendor.py: writes Vendor/swift-cmark from a checkout of swift-cmark.

Usage: python3 -I Scripts/vendor/swiftcmark/make_vendor.py --source DIR [--output DIR] [--check]

  --source DIR  (required) a checkout of swift-cmark (the folder that holds its
                Package.swift, src, and extensions), at the revision pinned below:
                clone https://github.com/swiftlang/swift-cmark.git and check out
                that revision. No build makes one any more: Xcode made it while
                swift-cmark was a package, and it is none since the copy.
  --output DIR  where the copy goes. Default: Vendor/swift-cmark of this checkout.
  --no-revision-check  do not compare the checkout's revision with the pinned one
                (for tests, whose small release has no git history).
  --check       write nothing; exit 1 if the output differs from what the script
                would write (a file differs, is missing, or is extra).

The copy is swift-cmark's own files, byte for byte but for the two named below,
and nothing else: the C sources and headers its two library products, cmark-gfm
(src) and cmark-gfm-extensions (extensions), compile, the two module maps
through which Swift imports them (src/include and extensions/include, whose
paths project.yml puts on the Swift include path), the two `.inc` tables the C
files include, and the licence (COPYING). Left out are what the package itself
leaves out of its targets (the re2c sources `*.re`, which the committed
scanners.c and ext_scanners.c are generated from, CMakeLists.txt, and the `.in`
templates), the command-line tool, the API tests, and everything else in the
release (its tests, fuzzer, benchmarks, manual pages, and build scripts). A file
REVISION names the release, the repository, and the commit, which this script
checks the source against.

What is changed (TL148): the table of HTML's entities (src/entities.inc) is
written in a smaller form that holds the same entities, and the lines of
src/houdini_html_u.c that read a row of it read that form. The release's is a
pointer and eight bytes for each entity, beside the names: 50 KB of each app.
The copy's is one text, and the place of each entity in it: 29 KB, with no
pointer for the system to set when an app starts.

Why it is copied: since the Markdown parser was split into a library of its
own (FR76), that library found cmark's headers in the folder where Xcode
downloads packages, a path an Xcode update could move (Xcode 27.2 broke
`make install` in November). The user's yes of December 6, 2026 had the code
copied in, as SwiftSoup's was, before the libraries reach main.

To upgrade swift-cmark, change RELEASE_VERSION and RELEASE_REVISION below, run
this script on the new release, and run MarkdownTreeTests and
MarkdownWalkCorpusTests: the Markdown output must not change. The script stops
with a message when the checkout is not at the pinned revision.
"""
import argparse
import re
import sys
from pathlib import Path

sys.dont_write_bytecode = True

# The release this script was written for: swift-cmark 0.9.0 (the tag's commit), the one Package.resolved pinned
# before the copy.
RELEASE_VERSION = "0.9.0"
RELEASE_REVISION = "08ddb528923cc1a6527e02b7a1aee9e516ca749a"
RELEASE_URL = "https://github.com/swiftlang/swift-cmark.git"

HERE = Path(__file__).resolve().parent
# The repository this script is in (Scripts/vendor/swiftcmark/ is three folders down).
REPOSITORY = HERE.parent.parent.parent
DEFAULT_OUTPUT = REPOSITORY / "Vendor" / "swift-cmark"

# The folders the copy takes files from, each with the file suffixes (and whole names) it takes. A file matches when
# its name ends in a suffix. `.c` and `.h` are the package's own sources; `.inc` are the two tables the C files
# include; module.modulemap is the Clang module map of an include folder.
#   src                the cmark-gfm product's sources (the package target's path)
#   src/include        its public headers, and the module map that names them
#   extensions         the cmark-gfm-extensions product's sources
#   extensions/include its public header and module map
SOURCE_FOLDERS = {
    "src": (".c", ".h", ".inc"),
    "src/include": (".h", "module.modulemap"),
    "extensions": (".c", ".h"),
    "extensions/include": (".h", "module.modulemap"),
}
# The licence, copied to the copy's top as COPYING (the file the app's licence list ships).
LICENSE_NAME = "COPYING"
# The file that names the release, and the text of it.
REVISION_NAME = "REVISION"

# The table of HTML's entities, which `compact_entities` writes in a smaller form, and one row of it in the release:
# the name, and the UTF-8 bytes of its text with the NUL that ends them.
ENTITIES_NAME = "src/entities.inc"
ENTITY_ROW = re.compile(rb'^\{\(unsigned char\*\)"([A-Za-z0-9]+)", \{((?:[0-9]+, )+)0\}\},$', re.MULTILINE)
# The one file that reads the table, and the lines that do: as the release has them, and as the copy has them.
LOOKUP_NAME = "src/houdini_html_u.c"
RELEASE_LOOKUP = b"""\
  int cmp =
      strncmp((const char *)s, (const char *)cmark_entities[i].entity, len);
  if (cmp == 0 && cmark_entities[i].entity[len] == 0) {
    return (const unsigned char *)cmark_entities[i].bytes;
"""
COPY_LOOKUP = b"""\
  /* TextMouth: entity i's name, and after the name's NUL its text (see entities.inc). */
  const char *entity = cmark_entities + cmark_entity_places[i];
  int cmp = strncmp((const char *)s, entity, len);
  if (cmp == 0 && entity[len] == 0) {
    return (const unsigned char *)entity + len + 1;
"""


class VendorError(Exception):
    """A problem the person upgrading must fix; the message says what."""


def revision_file_text():
    """The text of REVISION: the release, its repository, and its commit, one to a line."""
    return f"swift-cmark {RELEASE_VERSION}\n{RELEASE_URL}\n{RELEASE_REVISION}\n"


def read_bytes(path):
    """The bytes of `path`, exactly as stored (no line ending is changed)."""
    return path.read_bytes()


def compact_entities(table):
    """The release's table of entities, `table`, in the copy's form: one text that holds each entity's name and its text,
    both ended by a NUL, and the place in it where each entity begins. The order stays, since the lookup halves the table.

    Raises VendorError when a row is not read as one, or when a place does not fit the 16 bits it is given."""
    limits = re.findall(rb"^#define CMARK_.*$", table, re.MULTILINE)
    rows, places, length = [], [], 0
    for name, values in ENTITY_ROW.findall(table):
        text = bytes(int(value) for value in values.split(b",")[:-1])
        places.append(length)
        length += len(name) + len(text) + 2
        # Three octal digits each, so that no character after an escape is ever read as part of it.
        rows.append(b'"%s\\000%s\\000"' % (name, b"".join(b"\\%03o" % byte for byte in text)))
    if b"#define CMARK_NUM_ENTITIES %d" % len(rows) not in limits:
        raise VendorError(f"{ENTITIES_NAME} holds {len(rows)} rows of the known form, not the number it says")
    if length > 0xFFFF:
        raise VendorError(f"the entities take {length} bytes, more than a place of 16 bits can name")
    lines = [b", ".join(b"%d" % place for place in places[start:start + 16]) for start in range(0, len(places), 16)]
    return b"\n".join([
        b"/* Written by TextMouth's Scripts/vendor/swiftcmark/make_vendor.py from the release's own table of the same entities. */",
        b"", *limits, b"",
        b"/* Each entity's name and the text it stands for, both ended by a NUL, in the order of the names. */",
        b"static const char cmark_entities[] =", *rows, b";", b"",
        b"/* Where each entity begins in cmark_entities. */",
        b"static const unsigned short cmark_entity_places[CMARK_NUM_ENTITIES] = {", b",\n".join(lines), b"};", b""])


def compact_lookup(code):
    """The release's `LOOKUP_NAME`, `code`, reading the copy's form of the table. Raises VendorError unless it holds the
    lines that read the release's form exactly once."""
    if code.count(RELEASE_LOOKUP) != 1:
        raise VendorError(f"{LOOKUP_NAME} does not read the table of entities as it did: look at RELEASE_LOOKUP")
    return code.replace(RELEASE_LOOKUP, COPY_LOOKUP)


def checkout_revision(source):
    """The commit `source` is checked out at, read from its git folder (HEAD holds the commit when it is detached,
    as Xcode leaves a package's checkout), or None when the folder has no readable history."""
    head = source / ".git" / "HEAD"
    if not head.is_file():
        return None
    text = head.read_text(encoding="utf-8").strip()
    if text.startswith("ref: "):
        ref = source / ".git" / text[len("ref: "):]
        return ref.read_text(encoding="utf-8").strip() if ref.is_file() else None
    return text


def planned_files(source, check_revision=True):
    """The files the script writes, as {path relative to the output: bytes}.

    Raises VendorError when the checkout is not at the pinned revision (unless `check_revision` is off), lacks a
    folder or the licence, or holds no source in a folder."""
    if check_revision:
        found = checkout_revision(source)
        if found != RELEASE_REVISION:
            raise VendorError(f"{source} is at revision {found}, not the pinned {RELEASE_REVISION} "
                              f"(swift-cmark {RELEASE_VERSION}): check out that revision, or change the pin")
    files = {}
    for folder, suffixes in SOURCE_FOLDERS.items():
        path = source / folder
        if not path.is_dir():
            raise VendorError(f"{source} has no {folder} folder: give --source the swift-cmark checkout")
        # A folder's own files only: src/include is not read as part of src.
        taken = sorted(child for child in path.iterdir() if child.is_file() and child.name.endswith(suffixes))
        if not taken:
            raise VendorError(f"{path} holds no {', '.join(suffixes)} file")
        for child in taken:
            files[f"{folder}/{child.name}"] = read_bytes(child)
    for name, changed in ((ENTITIES_NAME, compact_entities), (LOOKUP_NAME, compact_lookup)):
        if name not in files:
            raise VendorError(f"{source} has no {name}")
        files[name] = changed(files[name])
    license_path = source / LICENSE_NAME
    if not license_path.is_file():
        raise VendorError(f"{source} has no {LICENSE_NAME}")
    files[LICENSE_NAME] = read_bytes(license_path)
    files[REVISION_NAME] = revision_file_text().encode("utf-8")
    return files


def existing_files(output):
    """The files of `output` the script would own, as relative paths: those in its folders, the licence, and REVISION."""
    found = set()
    for folder in SOURCE_FOLDERS:
        path = output / folder
        if path.is_dir():
            found.update(f"{folder}/{child.name}" for child in path.iterdir() if child.is_file())
    for name in (LICENSE_NAME, REVISION_NAME):
        if (output / name).is_file():
            found.add(name)
    return found


def main(argv=None):
    """Writes the copy, or with --check compares it; returns the exit status."""
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--source", type=Path, required=True, metavar="DIR",
                        help="a checkout of swift-cmark at the pinned revision (required)")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--no-revision-check", action="store_true", help="skip the pinned-revision check (for tests)")
    options = parser.parse_args(argv)
    try:
        files = planned_files(options.source, not options.no_revision_check)
    except VendorError as problem:
        print(f"make_vendor: {problem}", file=sys.stderr)
        return 2

    # Files already in the output that the script would not write (a file the release dropped): reported, never deleted.
    stale = sorted(existing_files(options.output) - set(files))
    differing = [name for name, data in sorted(files.items())
                 if not (options.output / name).is_file() or read_bytes(options.output / name) != data]
    if options.check:
        for name in differing:
            print(f"differs: {name}")
        for name in stale:
            print(f"extra: {name}")
        print(f"{len(files)} files planned, {len(differing)} differ, {len(stale)} extra")
        return 1 if differing or stale else 0

    for name, data in files.items():
        target = options.output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    print(f"wrote {len(files)} files to {options.output} (swift-cmark {RELEASE_VERSION}); {len(differing)} changed")
    for name in stale:
        print(f"stale (not in the release any more, delete by hand): {name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
