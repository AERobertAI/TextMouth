#!/usr/bin/env python3
"""Writes the two tables in which the system looks up the lines of the app's actions in Shortcuts and Siri (FR128).

The app reads its own words from Strings.pack. But Shortcuts, Spotlight, and Siri show an action, and know its phrases, while
the app does not run: they take each line from a table in the app's `<language>.lproj`, by the key that Xcode wrote into the
app's `Metadata.appintents`:

    Intents.strings        the actions' titles, descriptions, parameters, and summaries
    AppShortcuts.strings   the phrases said to Siri; Apple names this one

They hold only the lines that the files of TextMouth/Intents name (interface_calls.py reads them), in the words of the String
Catalog, so that an action is called what the app calls its own command. A line that a language has no translation of goes in
English, as the app itself says it.

The build phase "Write the actions' tables" of both apps (project.yml, PackInterfaceText) runs this before the compile. Once the
app is linked, Xcode trains Siri for the phrases of each language whose table is in the product, and waits for no later phase.

Usage: python3 -I -B Scripts/l10n/action_tables.py --out RESOURCES [--root REPOSITORY]
RESOURCES is the folder of the app that holds its .lproj folders. Exit 0 when the tables are in place, 1 on a refusal, each
named with its place. Standard library only; it runs under the system's Python 3.9.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path
from typing import Dict, List, Tuple

# A build must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import catalog  # noqa: E402  (imported by path, after sys.path is set)
import interface_calls  # noqa: E402
import pack  # noqa: E402
from swiftscan import classify  # noqa: E402

CATALOG = Path("TextMouth/Localization/Localizable.xcstrings")


def action_lines(root: Path) -> List[interface_calls.Call]:
    """The lines of the app's actions that the system looks up, in the order of the code. Raises PackError with what is wrong
    with any of them."""
    files = sorted((root / classify.ACTIONS_FOLDER).rglob("*.swift"))
    calls = interface_calls.calls_in_tree(root, [path.relative_to(root).as_posix() for path in files])
    problems = interface_calls.problems_of(root, calls, set(), notes=False)
    if problems:
        raise pack.PackError(problems)
    return [call for found in calls.values() for call in found if call.table != interface_calls.TABLE]


def tables_of(lines: List[interface_calls.Call], cat: catalog.Catalog) -> Dict[Tuple[str, str], Dict[str, str]]:
    """{(language, table): {key: text}} of `lines` in every language of the catalog, each text as the pack would take it.
    Raises PackError for a line the catalog lacks, and for a translation that does not hold the line's placeholders."""
    tables: Dict[Tuple[str, str], Dict[str, str]] = {}
    problems: List[str] = []
    for line in lines:
        if line.id not in cat.strings:
            problems.append(f"{line.where()}: the catalog has no {line.id} (run `make l10n-sync`)")
            continue
        for language in [cat.source_language, *cat.languages()]:
            where = f"{line.id} [{language}]"
            localization = cat.strings[line.id].get("localizations", {}).get(language)
            text = pack.compile_localization(localization, language, where, problems) or line.english
            wrong = ["an action's line has no plural forms"] if isinstance(text, tuple) else pack.entry_problems(
                text, language, pack.english_reference(line.english), True)
            problems += [f"{where}: {sentence}" for sentence in wrong]
            if not wrong:
                tables.setdefault((language, line.table), {})[line.key()] = line.as_in_table(text)
    if problems:
        raise pack.PackError(problems)
    return tables


def write_tables(root: Path, out: Path) -> Tuple[int, int]:
    """Writes the tables of the app's actions into the .lproj folders of `out`, leaving each that is right already as it is.
    Returns how many tables there are, and how many were written."""
    tables = tables_of(action_lines(root), catalog.Catalog.load(root / CATALOG))
    written = 0
    for (language, table), entries in tables.items():
        path = out / f"{language}.lproj" / f"{table}.strings"
        text = pack.strings_text(f"Scripts/l10n/action_tables.py from the String Catalog ({language})", entries)
        if not path.is_file() or path.read_text(encoding="utf-8") != text:
            pack.write_atomically(path, text)
            written += 1
    return len(tables), written


def main() -> int:
    """Writes the tables and says how many; returns the exit status."""
    parser = argparse.ArgumentParser(description="Writes the tables the system reads the lines of the app's actions from.")
    parser.add_argument("--out", type=Path, required=True, help="the folder of the app that holds its .lproj folders")
    parser.add_argument("--root", type=Path, default=HERE.parent.parent, help="the repository (default: this one)")
    args = parser.parse_args()
    try:
        count, written = write_tables(args.root, args.out)
    except pack.PackError as error:
        return pack.refuse(error)
    print(f"the actions' tables: {count} in {args.out}, {written} written")
    return 0


if __name__ == "__main__":
    sys.exit(main())
