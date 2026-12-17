#!/usr/bin/env python3
"""Coordinate a language wave from an integration worktree (TL20).

Run python3 -I -B Scripts/l10n/wave.py COMMAND --help for each step.
ID files have the same format as l10n.py todo --keys-from. Paths supplied
on the command line are relative to the caller's current directory.
"""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

# Isolated Python omits the script's directory from the import path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import catalog
import ids
import l10n
import translate


def git(root, *args):
    """Run git only in the chosen checkout, including when called from a hook."""
    result = subprocess.run(["git", *args], cwd=root, capture_output=True, text=True,
                            env=l10n.repo_paths._git_environment(), timeout=120)
    if result.returncode:
        raise l10n.Refused(f"git {args[0]} failed: {result.stderr or result.stdout}")
    return result.stdout


def integration_tree(args):
    """Refuse a mistaken subdirectory, main, detached HEAD or outstanding edits."""
    root = args.root
    if Path(git(root, "rev-parse", "--show-toplevel").strip()).resolve() != root:
        raise l10n.Refused("--worktree must name the root of the integration checkout")
    branch = git(root, "branch", "--show-current").strip()
    if not branch or branch == "main":
        raise l10n.Refused("switch to an integration branch before committing")
    if git(root, "status", "--porcelain", "--untracked-files=no"):
        raise l10n.Refused("commit or set aside tracked edits in the integration worktree first")
    if not args.trailer.strip():
        raise l10n.Refused("supply a commit trailer")


def language(code):
    """Check a target code before using it as a language or a review file name."""
    if not re.fullmatch(r"[A-Za-z0-9]+(?:[-_][A-Za-z0-9]+)*", code):
        raise l10n.Refused(f"invalid language code {code!r}")
    return translate.batch_language(catalog.Catalog.empty(), code)


def catalog_at(root, revision):
    """Read a committed snapshot, leaving the caller's files and index alone."""
    data = catalog.loads(git(root, "show", f"{revision}:{ids.CATALOG_PATH}"))
    if not isinstance(data, dict) or not isinstance(data.get("strings"), dict):
        raise l10n.Refused(f"{revision} has no catalog strings")
    cat = catalog.Catalog(data)
    problems = cat.shape_problems()
    if problems:
        raise l10n.Refused(f"{revision} has malformed entries: {l10n.describe(sorted(problems))}")
    return cat


def except_language(entry, code):
    """Keep all entry metadata and every other localization for comparison."""
    rest = dict(entry)
    translations = dict(rest.pop("localizations", {}))
    translations.pop(code, None)
    return rest, translations


def check_branch(root, base, branch, code, files):
    """Check the entire diff against the fork point and the assigned IDs at the tip.

    Return the exact commit checked, so a moving branch cannot change the merge.
    No ID files means a whole-language consistency pass.
    """
    tip = git(root, "rev-parse", "--verify", "--end-of-options", f"{branch}^{{commit}}").strip()
    fork = git(root, "merge-base", "--", base, tip).strip()
    paths = git(root, "diff", "--name-only", "-z", fork, tip, "--").split("\0")
    if paths != [ids.CATALOG_PATH, ""]:
        raise l10n.Refused(f"{branch} must change only {ids.CATALOG_PATH}, found {paths[:-1]}")
    before, after = catalog_at(root, fork), catalog_at(root, tip)
    if before.without(before.strings).data != after.without(after.strings).data:
        raise l10n.Refused(f"{branch} changed the catalog header")
    if before.strings.keys() != after.strings.keys():
        raise l10n.Refused(f"{branch} added or removed IDs")
    active = set(before.translatable())
    mine = {key for path in files for key in l10n.keys_from_file(path)} if files else active
    if not mine or mine - active:
        raise l10n.Refused(f"{branch} needs active IDs, unknown or inactive: {l10n.describe(sorted(mine - active))}")
    changed = {key for key, entry in after.strings.items() if entry != before.strings[key]}
    if changed - mine:
        raise l10n.Refused(f"{branch} changed unassigned IDs: {l10n.describe(sorted(changed - mine))}")
    other = [key for key in changed if except_language(before.strings[key], code) != except_language(after.strings[key], code)]
    if other:
        raise l10n.Refused(f"{branch} changed more than {code}: {l10n.describe(sorted(other))}")
    # Restrict the shipping checks to this assignment. Other translators may still be working.
    subset = after.without(after.strings.keys() - mine)
    problems = l10n.check_language(subset, code)
    if problems:
        raise l10n.Refused(f"{branch}: {len(problems)} problems\n" + "\n".join(problems[:5]))
    print(f"{branch}: {len(changed)} changed, {len(mine)} checked for {code}")
    return tip, mine


def branches(args):
    """Check every assignment before the first merge, stopping on the first refusal."""
    merging = args.command != "check-branch"
    if merging:
        integration_tree(args)
    checked, assigned = [], set()
    for branch, code, path in args.branch:
        language(code)
        tip, mine = check_branch(args.root, args.base, branch, code, [path])
        if any((code, key) in assigned for key in mine):
            raise l10n.Refused(f"{branch}: overlapping assignments for {code}")
        assigned.update((code, key) for key in mine)
        checked.append((tip, branch, code))
    if merging:
        for tip, branch, code in checked:
            message = f"Merge {branch} for {code}\n\n{args.trailer}"
            git(args.root, "merge", "--no-ff", "-m", message, tip)
            print(f"Merged {branch} at {tip[:9]}")


def parser():
    """Define each command and share the options that select its checkout."""
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(required=True, dest="command")

    def add(name, summary, handler, writes=False):
        """Only a command with an explicit integration checkout and trailer can commit."""
        sub = commands.add_parser(name, help=summary, description=summary)
        sub.set_defaults(handler=handler, base="HEAD")
        sub.add_argument("--worktree", required=writes, help="checkout root (default: this script's checkout)")
        if writes:
            sub.add_argument("--trailer", required=True, help="attribution line for every commit")
        return sub

    for name, summary in (("check-branch", "check translator branches against their assignments"),
                          ("merge-wave", "check all translator branches and merge them in order")):
        sub = add(name, summary, branches, writes=name == "merge-wave")
        sub.add_argument("--branch", nargs=3, action="append", required=True, metavar=("NAME", "LANG", "IDS"),
                         help="a branch, its language and its ID file (repeat for each translator)")
        if name == "check-branch":
            sub.add_argument("--base", default="HEAD", help="compare from the merge base with this ref (default HEAD)")
    return cli


def main(argv=None):
    """Use the exit statuses of l10n.py and report input errors without a traceback."""
    args = parser().parse_args(argv)
    args.root = ids.repo_root(args.worktree)
    try:
        args.handler(args)
        return l10n.EXIT_OK
    except l10n.Refused as error:
        print(f"wave: {error}", file=sys.stderr)
        return error.status
    except (OSError, ValueError, subprocess.TimeoutExpired, translate.Problems) as error:
        print(f"wave: {error}", file=sys.stderr)
        return l10n.EXIT_USAGE


if __name__ == "__main__":
    sys.exit(main())
