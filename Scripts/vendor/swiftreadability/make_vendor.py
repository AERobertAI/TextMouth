#!/usr/bin/env python3
"""make_vendor.py: writes Vendor/SwiftReadability from a SwiftReadability checkout.

Usage: python3 -I Scripts/vendor/swiftreadability/make_vendor.py --source DIR [--output DIR] [--check | --write-patch]

  --source DIR  a checkout of https://github.com/lake-of-fire/swift-readability
                at the revision pinned below (the folder that holds its
                Sources and LICENSE).
  --output DIR  where the copy goes. Default: Vendor/SwiftReadability of this
                checkout.
  --check       write nothing; exit 1 if the output differs from what the
                script would write (a file differs, is missing, or is extra).
  --write-patch write textmouth.patch, beside this script, from the output as
                it is now: how its files differ from the copy without
                TextMouth's edits. Run it after editing a vendored file.

SwiftReadability is a Swift port of Mozilla's Readability (Firefox's Reader
View) over SwiftSoup. TextMouth compiles it INSIDE its vendored SwiftSoup
module (project.yml's SwiftSoupLibrary lists both folders), because it uses
SwiftSoup's internal names (`UTF8Arrays`, `utf8Array`, `tagNameUTF8`,
`getElementsByTag`, and about a dozen more) that the vendored SwiftSoup keeps
internal so the compiler can drop what the app never reaches. Inside the module
those names are in reach, and no line of SwiftSoup changes.

The copy is SwiftReadability's own source with these edits AND NOTHING ELSE
(edit 4 is the only one that changes a statement):

  1. `import SwiftSoup` lines are removed: the files are part of that module.
  2. Every `public` is removed. The module's one door to the extractor is
     Sources/TextMouthDoor/ReaderArticle.swift, which is TextMouth's own file
     and which this script never writes or removes.
  3. `@_spi(Bench)` lines are removed: the attribute is refused on a
     declaration that is no longer public.
  4. TextMouth's own edits, textmouth.patch beside this script, are applied: a
     unified diff against the copy edits 1 to 3 make, each hunk of which must
     fit exactly where it says (an upgrade that moves the code stops the
     script). Vendor/SwiftReadability/README.md lists what they change and why.

Copied unchanged: the port's LICENSE (BSD 3-Clause), and, as NOTICE-Mozilla-Readability,
the Apache 2.0 notice of Mozilla's Readability, which the port follows and whose
notice the checkout keeps in tmp-readability/LICENSE.md.

Left out: ReadabilityJavaScriptResource.swift with Resources/ (Mozilla's
JavaScript, which TextMouth never runs), the benchmark target, and the tests
with their fixtures (real sites' pages, which stay out of this repository).
"""
import argparse
import difflib
import re
import sys
from pathlib import Path

sys.dont_write_bytecode = True

# The revision this script was written for (the repository tags no releases).
REVISION = "dc2f411e5aefeadd56c19f5a7664f5c9ae509a96"

HERE = Path(__file__).resolve().parent
# The repository this script is in (Scripts/vendor/swiftreadability/ is three folders down).
REPOSITORY = HERE.parent.parent.parent
DEFAULT_OUTPUT = REPOSITORY / "Vendor" / "SwiftReadability"

# The package's own folder of sources, and where its copy goes in the output.
PACKAGE_SOURCES = Path("Sources") / "SwiftReadability"
# Where the checkout keeps the notice of Mozilla's Readability, and the name its copy gets.
UPSTREAM_NOTICE = Path("tmp-readability") / "LICENSE.md"
UPSTREAM_NOTICE_COPY = Path("NOTICE-Mozilla-Readability")
# The files of the package that are not copied.
LEFT_OUT = {"ReadabilityJavaScriptResource.swift"}

# A line that only imports SwiftSoup, or only carries the benchmark's SPI attribute.
DROPPED_LINE = re.compile(r"^\s*(?:import SwiftSoup|@_spi\(Bench\))\s*$")
# The word `public` before a declaration, with the space after it.
PUBLIC = re.compile(r"\bpublic\s+")

# TextMouth's own edits to the copy, as a unified diff of the files under PACKAGE_SOURCES.
PATCH = HERE / "textmouth.patch"
# A hunk's header: where it starts in the old file, and how many old lines it covers (1 when left out).
HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+\d+(?:,\d+)? @@")


def vendored(text):
    """`text`, one source file, with the three edits the module docstring lists."""
    kept = [line for line in text.split("\n") if not DROPPED_LINE.match(line)]
    return "\n".join(PUBLIC.sub("", line) for line in kept)


def patch_text(before, after):
    """The unified diff that turns the files `before` into `after` ({file name: text}), files in name order."""
    lines = []
    for name in sorted(before):
        lines += difflib.unified_diff(before[name].split("\n"), after[name].split("\n"), f"a/{name}", f"b/{name}", lineterm="")
    return "\n".join(lines) + "\n" if lines else ""


def patched(files, patch):
    """`files` ({file name: text}) with the unified diff `patch` applied; stops when a hunk does not fit exactly."""
    result = dict(files)
    name, lines, shift, at, old, new = None, None, 0, None, [], []

    def close_hunk():
        """Puts the hunk read so far into its file, after checking the lines it replaces are the file's."""
        nonlocal shift
        if at is None:
            return
        start = at - 1 + shift if old else at + shift
        if lines[start:start + len(old)] != old:
            sys.exit(f"make_vendor: {PATCH.name} does not fit {name} at line {at}")
        lines[start:start + len(old)] = new
        shift += len(new) - len(old)

    def close_file():
        """Ends the file being patched."""
        close_hunk()
        if name is not None:
            result[name] = "\n".join(lines)

    for line in patch.split("\n"):
        header = HUNK.match(line)
        if line.startswith("--- a/"):
            close_file()
            name, at, shift = line[len("--- a/"):], None, 0
            if name not in result:
                sys.exit(f"make_vendor: {PATCH.name} names {name}, which the copy does not hold")
            lines = result[name].split("\n")
        elif line.startswith("+++ "):
            continue
        elif header:
            close_hunk()
            at, old, new = int(header.group(1)), [], []
        elif at is not None and line[:1] in (" ", "-", "+"):
            if line[0] != "+":
                old.append(line[1:])
            if line[0] != "-":
                new.append(line[1:])
    close_file()
    return result


def unpatched(source):
    """The package's copied source files with edits 1 to 3, as {file name: text}."""
    paths = sorted((source / PACKAGE_SOURCES).glob("*.swift"))
    return {path.name: vendored(path.read_text(encoding="utf-8")) for path in paths if path.name not in LEFT_OUT}


def planned(source):
    """What the output holds, as {relative path: text}: each copied source file, edited, and the two notices, unchanged."""
    patch = PATCH.read_text(encoding="utf-8") if PATCH.is_file() else ""
    files = {PACKAGE_SOURCES / name: text for name, text in patched(unpatched(source), patch).items()}
    files[Path("LICENSE")] = (source / "LICENSE").read_text(encoding="utf-8")
    files[UPSTREAM_NOTICE_COPY] = (source / UPSTREAM_NOTICE).read_text(encoding="utf-8")
    return files


def differences(output, files):
    """Why `output` is not what the script would write: one line per file that differs, is missing, or is extra."""
    problems = []
    for relative, text in files.items():
        target = output / relative
        if not target.is_file():
            problems.append(f"missing: {relative}")
        elif target.read_text(encoding="utf-8") != text:
            problems.append(f"differs: {relative}")
    present = {path.relative_to(output) for path in (output / PACKAGE_SOURCES).glob("*") if path.is_file()}
    problems += [f"extra: {relative}" for relative in sorted(present - set(files))]
    return problems


def main():
    parser = argparse.ArgumentParser(description="Writes Vendor/SwiftReadability from a SwiftReadability checkout.")
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--write-patch", action="store_true")
    arguments = parser.parse_args()

    if not (arguments.source / PACKAGE_SOURCES).is_dir():
        sys.exit(f"make_vendor: {arguments.source} holds no {PACKAGE_SOURCES}")

    if arguments.write_patch:
        before = unpatched(arguments.source)
        after = {name: (arguments.output / PACKAGE_SOURCES / name).read_text(encoding="utf-8") for name in before}
        PATCH.write_text(patch_text(before, after), encoding="utf-8")
        print(f"make_vendor: wrote {PATCH.name}")
        return

    files = planned(arguments.source)

    if arguments.check:
        problems = differences(arguments.output, files)
        for problem in problems:
            print(problem)
        sys.exit(1 if problems else 0)

    for relative, text in files.items():
        target = arguments.output / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")
    print(f"make_vendor: wrote {len(files)} files to {arguments.output} (SwiftReadability {REVISION[:12]})")


if __name__ == "__main__":
    main()
