#!/usr/bin/env python3
"""make_vendor.py: writes Vendor/swift-cmark from a checkout of swift-cmark.

Usage: python3 -I Scripts/vendor/swiftcmark/make_vendor.py [--source DIR] [--output DIR] [--check]

  --source DIR  a checkout of swift-cmark (the folder that holds its Package.swift,
                src, and extensions). Default: the checkout Xcode's package
                resolution made in the main checkout's build/DerivedData, which
                must be at the revision pinned below.
  --output DIR  where the copy goes. Default: Vendor/swift-cmark of this checkout.
  --no-revision-check  do not compare the checkout's revision with the pinned one
                (for tests, whose small release has no git history).
  --check       write nothing; exit 1 if the output differs from what the script
                would write (a file differs, is missing, or is extra).

The copy is swift-cmark's own files, byte for byte, and nothing else: the C
sources and headers its two library products, cmark-gfm (src) and
cmark-gfm-extensions (extensions), compile, the two module maps through which
Swift imports them (src/include and extensions/include, whose paths project.yml
puts on the Swift include path), the two `.inc` tables the C files include,
and the licence (COPYING). Left out are what the package itself leaves out of
its targets (the re2c sources `*.re`, which the committed scanners.c and
ext_scanners.c are generated from, CMakeLists.txt, and the `.in` templates),
the command-line tool, the API tests, and everything else in the release (its
tests, fuzzer, benchmarks, manual pages, and build scripts). A file REVISION
names the release, the repository, and the commit, which this script checks
the source against.

Why it is copied: since the Markdown parser was split into a library of its
own (FR76), that library found cmark's headers in the folder where Xcode
downloads packages, a path an Xcode update could move (Xcode 27.2 broke
`make install` in November). The user's yes of December 6, 2026 had the code
copied in, as SwiftSoup's was, before the libraries reach main.

To upgrade swift-cmark, change RELEASE_VERSION and RELEASE_REVISION below, run
this script on the new release, and run MarkdownCorpusTests: the Markdown
output must not change. The script stops with a message when the checkout is
not at the pinned revision.
"""
import argparse
import sys
from pathlib import Path

sys.dont_write_bytecode = True

# The release this script was written for: swift-cmark 0.9.0 (the tag's commit), the one Package.resolved pinned
# before the copy.
RELEASE_VERSION = "0.9.0"
RELEASE_REVISION = "08ddb528923cc1a6527e02b7a1aee9e516ca749a"
RELEASE_URL = "https://github.com/swiftlang/swift-cmark.git"

HERE = Path(__file__).resolve().parent
# repo_paths.py is in Scripts/agents (two folders up); python3 -I leaves it out of sys.path.
sys.path.insert(0, str(HERE.parent.parent / "agents"))
import repo_paths  # noqa: E402  (imported by path, after sys.path is set)

# The repository this script is in (Scripts/vendor/swiftcmark/ is three folders down).
REPOSITORY = HERE.parent.parent.parent
# The main checkout, which holds the package checkout Xcode made; a linked worktree of the repository sits under
# its .claude/worktrees.
MAIN_CHECKOUT = repo_paths.main_checkout()
DEFAULT_SOURCE = MAIN_CHECKOUT / "build" / "DerivedData" / "SourcePackages" / "checkouts" / "swift-cmark"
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


class VendorError(Exception):
    """A problem the person upgrading must fix; the message says what."""


def revision_file_text():
    """The text of REVISION: the release, its repository, and its commit, one to a line."""
    return f"swift-cmark {RELEASE_VERSION}\n{RELEASE_URL}\n{RELEASE_REVISION}\n"


def read_bytes(path):
    """The bytes of `path`, exactly as stored (the copy is byte for byte)."""
    return path.read_bytes()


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
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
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
