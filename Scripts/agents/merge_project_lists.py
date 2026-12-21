#!/usr/bin/env python3
"""merge_project_lists.py: git's merge driver for project.yml (TL91).

project.yml names the iPhone's test files one by one, in the order of their names. When two branches each add a file and
the two names are neighbours, git calls that a conflict, and a build train leaves out a branch that conflicts. This driver
merges as git does and then settles that one kind of conflict: where both sides only added lines that each name a Swift
file (`- Folder/Name.swift`), at one depth, it keeps the lines of both, each once. Every other conflict stays one, with
git's own markers.

git runs it as `merge_project_lists.py %O %A %B %L %P`: the base, ours, theirs, the markers' length and the file's path.
`make project-merge-driver` defines it once in the repository's config, and .gitattributes names it for project.yml.
The result goes into the file of "ours", as git asks of a driver.

Exit status: 0 when nothing is left to settle, 1 when a conflict stays, 129 when the merge itself could not run.
"""
import re
import subprocess
import sys
from pathlib import Path

# A list's line that names one Swift file and says nothing else: its indentation, then the file's path.
FILE_LINE = re.compile(r"^( +)- ([\w+./-]+\.swift)$")
# How git marks a driver that failed, rather than one that found a conflict (gitattributes, "merge drivers").
FAILED = 129


def joined(ours, theirs):
    """Both sides' added lines as one list, or None when they are more than names of Swift files at one depth.

    The lines come in the order of the files' names when each side has that order, and ours before theirs otherwise. A line
    that both sides added comes once.
    """
    names = [FILE_LINE.match(line) for line in ours + theirs]
    if not all(names) or len({match.group(1) for match in names}) != 1:
        return None

    def file_name(line):
        """The name the list is ordered by: the file's own, without its folder."""
        return FILE_LINE.match(line).group(2).rsplit("/", 1)[-1]

    together = list(dict.fromkeys(ours + theirs))
    in_order = all(side == sorted(side, key=file_name) for side in (ours, theirs))
    return sorted(together, key=file_name) if in_order else together


def settle(text, size):
    """The merged text with every conflict settled that `joined` can settle, and how many conflicts are left.

    `text` is what `git merge-file --diff3` prints, whose markers are `size` characters long. A conflict that stays is written
    in git's usual two parts, without the base's lines.
    """
    start, base, middle, end = ("<" * size + " ", "|" * size, "=" * size, ">" * size + " ")
    result, left = [], 0
    lines = iter(text.split("\n"))
    for line in lines:
        if not line.startswith(start):
            result.append(line)
            continue
        # One conflict: ours up to the base's marker, the base up to the middle, theirs up to the end.
        parts = {"ours": [], "base": [], "theirs": []}
        part, closing = "ours", None
        for inner in lines:
            if part == "ours" and inner.startswith(base):
                part = "base"
            elif part == "base" and inner == middle:
                part = "theirs"
            elif part == "theirs" and inner.startswith(end):
                closing = inner
                break
            else:
                parts[part].append(inner)
        if closing is None:
            raise ValueError("a conflict has no end")
        both = None if parts["base"] else joined(parts["ours"], parts["theirs"])
        if both is None:
            left += 1
            both = [line, *parts["ours"], middle, *parts["theirs"], closing]
        result += both
    return "\n".join(result), left


def main(argv):
    """Merges the three files that git names, and writes the result over ours."""
    if len(argv) != 5:
        print(__doc__.splitlines()[0] + " It takes git's %O %A %B %L %P.", file=sys.stderr)
        return FAILED
    base, ours, theirs, size, path = argv
    merged = subprocess.run(["git", "merge-file", "-p", "--diff3", f"--marker-size={size}", "-L", "ours", "-L", "base",
                             "-L", "theirs", ours, base, theirs], capture_output=True, text=True, encoding="utf-8")
    # git merge-file ends with the number of conflicts, at most 127; more is an error.
    if merged.returncode > 127:
        print(f"merge_project_lists: {path}: {merged.stderr.strip()}", file=sys.stderr)
        return FAILED
    try:
        text, left = settle(merged.stdout, int(size))
    except ValueError as error:
        print(f"merge_project_lists: {path}: {error}", file=sys.stderr)
        return FAILED
    Path(ours).write_text(text, encoding="utf-8")
    if left:
        print(f"merge_project_lists: {path}: {left} conflict{'' if left == 1 else 's'} to settle by hand", file=sys.stderr)
    return 1 if left else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
