#!/usr/bin/env python3
"""make_vendor.py: writes Vendor/SwiftReadability from a SwiftReadability checkout.

Usage: python3 -I Scripts/vendor/swiftreadability/make_vendor.py --source DIR [--output DIR] [--check]

  --source DIR  a checkout of https://github.com/lake-of-fire/swift-readability
                at the revision pinned below (the folder that holds its
                Sources and LICENSE).
  --output DIR  where the copy goes. Default: Vendor/SwiftReadability of this
                checkout.
  --check       write nothing; exit 1 if the output differs from what the
                script would write (a file differs, is missing, or is extra).

SwiftReadability is a Swift port of Mozilla's Readability (Firefox's Reader
View) over SwiftSoup. TextMouth compiles it INSIDE its vendored SwiftSoup
module (project.yml's SwiftSoupLibrary lists both folders), because it uses
SwiftSoup's internal names (`UTF8Arrays`, `utf8Array`, `tagNameUTF8`,
`getElementsByTag`, and about a dozen more) that the vendored SwiftSoup keeps
internal so the compiler can drop what the app never reaches. Inside the module
those names are in reach, and no line of SwiftSoup changes.

The copy is SwiftReadability's own source with these edits AND NOTHING ELSE:

  1. `import SwiftSoup` lines are removed: the files are part of that module.
  2. Every `public` is removed. The module's one door to the extractor is
     Sources/TextMouthDoor/ReaderArticle.swift, which is TextMouth's own file
     and which this script never writes or removes.
  3. `@_spi(Bench)` lines are removed: the attribute is refused on a
     declaration that is no longer public.

Copied unchanged: the port's LICENSE (BSD 3-Clause), and, as NOTICE-Mozilla-Readability,
the Apache 2.0 notice of Mozilla's Readability, which the port follows and whose
notice the checkout keeps in tmp-readability/LICENSE.md.

Left out: ReadabilityJavaScriptResource.swift with Resources/ (Mozilla's
JavaScript, which TextMouth never runs), the benchmark target, and the tests
with their fixtures (real sites' pages, which stay out of this repository).
"""
import argparse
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


def vendored(text):
    """`text`, one source file, with the three edits the module docstring lists."""
    kept = [line for line in text.split("\n") if not DROPPED_LINE.match(line)]
    return "\n".join(PUBLIC.sub("", line) for line in kept)


def planned(source):
    """What the output holds, as {relative path: text}: each copied source file, edited, and the two notices, unchanged."""
    files = {}
    for path in sorted((source / PACKAGE_SOURCES).glob("*.swift")):
        if path.name not in LEFT_OUT:
            files[PACKAGE_SOURCES / path.name] = vendored(path.read_text(encoding="utf-8"))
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
    arguments = parser.parse_args()

    if not (arguments.source / PACKAGE_SOURCES).is_dir():
        sys.exit(f"make_vendor: {arguments.source} holds no {PACKAGE_SOURCES}")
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
