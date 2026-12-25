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
from datetime import date
from pathlib import Path

# Python writes a module's .pyc as it imports it, so the importer must turn that off before importing its siblings.
sys.dont_write_bytecode = True
# Isolated Python omits the script's directory from the import path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import catalog
import glossary
import ids
import l10n
import translate
from swiftscan import areas


def read_json(path, kind):
    """Require the expected JSON container before using a scratch file."""
    data = json.loads(catalog.read_text(path))
    if not isinstance(data, kind):
        raise l10n.Refused(f"{path} must contain a JSON {kind.__name__}")
    return data


def write_json(path, data):
    """Keep Unicode readable and the previous file intact until the write completes."""
    path.parent.mkdir(parents=True, exist_ok=True)
    catalog.write_text_atomic(path, json.dumps(data, indent=1, ensure_ascii=False) + "\n")


def working_catalog(args):
    """Load a named catalog or the one in the selected checkout."""
    args.catalog = args.catalog or args.root / ids.CATALOG_PATH
    cat = l10n.load_catalog(args)
    language(args.lang, cat)
    return cat


def empty_directory(path):
    """Never mix two runs' assignments or renumber a reviewer's outstanding fixes."""
    if path.exists() and any(path.iterdir()):
        raise l10n.Refused(f"use an empty directory for {path}")
    path.mkdir(parents=True, exist_ok=True)


# Keep neighbouring scanner features in the order of the six assignments
# in the translation checklist. New features still get a place at the end.
FEATURES = ("library", "reading-list", "bookmarks", "search",
            "storage-cloud", "settings", "feeds", "import",
            "audio-editor", "recording", "transcription", "sleep-timer",
            "reader", "formats", "braille", "shortcuts-menus",
            "export", "speech-voices", "iphone")


def area_order(keys, locations):
    """Assign a shared ID once, to the first of its features in checklist order."""
    order = list(dict.fromkeys([*FEATURES, *areas.area_names()]))
    rank = {area: n for n, area in enumerate(order)}
    groups = {area: [] for area in order}
    for key in keys:
        files = locations.get(key, [])
        if not isinstance(files, list) or any(not isinstance(place, dict) or not isinstance(place.get("file"), str) for place in files):
            raise l10n.Refused(f"malformed location for {key}", l10n.EXIT_USAGE)
        choices = (areas.area_of(place["file"]) for place in files)
        owner = min(choices, key=rank.get, default=areas.OTHER)
        groups[owner].append(key)
    return [(area, key) for area, group in groups.items() for key in group]


def chunks(ordered, size):
    """Cut near a feature boundary while leaving feasible sizes for the rest.

    Use the fewest files that respect the ceiling. If the total cannot fit
    the lower bound, allow one short final file. An explicit size is exact
    except for that remainder.
    """
    low, high = (size, size) if size else (650, 750)
    start = 0
    while start < len(ordered):
        left = len(ordered) - start
        count = (left + high - 1) // high
        if count == 1:
            yield ordered[start:]
            return
        # Make a balanced cut unless a nearby area boundary avoids splitting a feature.
        first = max(low, left - (count - 1) * high)
        last = min(high, left - (count - 1) * low) if left >= count * low else high
        target = max(first, min(last, round(left / count)))
        edges = (n for n in range(first, last + 1) if ordered[start + n - 1][0] != ordered[start + n][0])
        length = min(edges, key=lambda n: abs(n - target), default=target)
        yield ordered[start:start + length]
        start += length


def partition(args):
    """Write disjoint JSON lists covering exactly the IDs todo still offers."""
    cat = working_catalog(args)
    keys = translate.pending_keys(cat, args.lang)
    if args.size == 0:
        raise l10n.Refused("--size must be positive", l10n.EXIT_USAGE)
    if args.locations:
        locations, loaded, _ = l10n.load_locations(args)
        if not loaded:
            raise l10n.Refused(f"cannot read {args.locations}", l10n.EXIT_USAGE)
    else:
        # Scan this checkout without running sync or writing its catalog or locations.
        found, _, _ = l10n.syncing.read_code(args.root)
        locations = l10n.syncing.locations_of(found)
    ordered = area_order(keys, locations)
    empty_directory(args.out)
    for number, group in enumerate(chunks(ordered, args.size), 1):
        names = list(dict.fromkeys(area for area, _ in group))
        path = args.out / f"area{number:02d}-{names[0]}.keys.json"
        write_json(path, [key for _, key in group])
        print(f"{path}: {len(group)} IDs ({', '.join(names)})")
    print(f"{len(keys)} IDs pending for {args.lang}")


def git(root, *args):
    """Run git only in the chosen checkout, including when called from a hook."""
    result = subprocess.run(["git", *args], cwd=root, capture_output=True, text=True,
                            env=l10n.repo_paths.git_environment(), timeout=120)
    if result.returncode:
        raise l10n.Refused(f"git {args[0]} failed: {result.stderr or result.stdout}")
    return result.stdout


def integration_tree(args, target=None):
    """Refuse a mistaken subdirectory, main, detached HEAD, a branch other than --into, or outstanding edits."""
    root = args.root
    if Path(git(root, "rev-parse", "--show-toplevel").strip()).resolve() != root:
        raise l10n.Refused("--worktree must name the root of the integration checkout")
    branch = git(root, "branch", "--show-current").strip()
    if not branch or branch == "main":
        raise l10n.Refused("switch to an integration branch before committing")
    # A mistyped --worktree can name another clean checkout: commit only on the branch the caller named.
    if branch != args.into:
        raise l10n.Refused(f"{root} has {branch} checked out, not {args.into}")
    if git(root, "status", "--porcelain", "--untracked-files=no"):
        raise l10n.Refused("commit or set aside tracked edits in the integration worktree first")
    # Scratch files elsewhere are fine. Never adopt an untracked output as
    # part of a review, or follow a redirected review or glossary directory.
    if target is not None:
        if target.resolve() != target:
            raise l10n.Refused(f"refusing a redirected output: {target}")
        name = str(target.relative_to(root))
        if target.exists() and not git(root, "ls-files", "--", name):
            raise l10n.Refused(f"set aside the untracked {name} first")
    if not args.trailer.strip():
        raise l10n.Refused("supply a commit trailer")


def language(code, cat=None):
    """Check a target code before using it as a language or a review file name."""
    if not re.fullmatch(r"[A-Za-z0-9]+(?:[-_][A-Za-z0-9]+)*", code):
        raise l10n.Refused(f"invalid language code {code!r}")
    return translate.batch_language(cat or catalog.Catalog.empty(), code)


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


def is_ancestor(root, older, newer):
    """Whether `older` is already in `newer`'s history."""
    result = subprocess.run(["git", "merge-base", "--is-ancestor", "--", older, newer],
                            cwd=root, capture_output=True, text=True,
                            env=l10n.repo_paths.git_environment(), timeout=120)
    if result.returncode not in (0, 1):
        raise l10n.Refused(f"git merge-base failed: {result.stderr or result.stdout}")
    return result.returncode == 0


def assigned_ids(cat, branch, files):
    """The active IDs assigned to `branch` by `files`, or every active ID when `files` is empty."""
    active = set(cat.translatable())
    mine = {key for path in files for key in l10n.keys_from_file(path)} if files else active
    if not mine:
        raise l10n.Refused(f"{branch} needs at least one active ID")
    if mine - active:
        raise l10n.Refused(f"{branch} has unknown or inactive IDs: {l10n.describe(sorted(mine - active))}")
    return mine


def check_branch(root, base, branch, code, files):
    """Check the entire diff against the fork point and the assigned IDs at the tip.

    Return the exact commit checked, so a moving branch cannot change the merge.
    No ID files means a whole-language consistency pass.
    """
    language(code)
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
    mine = assigned_ids(before, branch, files)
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


def commit_file(args, path, title):
    """Commit the one file this step produced, including a newly created record."""
    name = str(path.relative_to(args.root))
    git(args.root, "add", "--", name)
    if git(args.root, "diff", "--cached", "--name-only", "--", name):
        git(args.root, "commit", "-m", f"{title}\n\n{args.trailer}", "--", name)


def merge_tip(args, tip, branch, code):
    """Merge the exact snapshot that passed the branch check, or undo a merge git could not finish."""
    message = f"Merge {branch} for {code}\n\n{args.trailer}"
    try:
        git(args.root, "merge", "--no-ff", "-m", message, tip)
    except l10n.Refused as error:
        # Where both sides changed one piece, the catalog's driver leaves our side in the file, with no conflict
        # markers, and git stops: committing that by mistake would drop the translator's text. So undo the merge.
        if (args.root / git(args.root, "rev-parse", "--git-path", "MERGE_HEAD").strip()).exists():
            git(args.root, "merge", "--abort")
        raise l10n.Refused(f"{error}\n{branch} is not merged; the merges before it stand")
    print(f"Merged {branch} at {tip[:9]}")


def branches(args):
    """Check every assignment and report each refusal; merge only when every branch passed."""
    merging = args.command != "check-branch"
    if merging:
        integration_tree(args)
    base = args.base
    if base is None:
        if git(args.root, "branch", "--show-current").strip() == "main":
            raise l10n.Refused("this checkout is on main; pass --base REF or --worktree pointing to the integration checkout")
        base = "HEAD"
    checked, assigned, refused = [], set(), []
    for branch, code, *files in args.branch:
        try:
            tip, mine = check_branch(args.root, base, branch, code, files)
            if any((code, key) in assigned for key in mine):
                raise l10n.Refused(f"{branch}: overlapping assignments for {code}")
        except l10n.Refused as error:
            refused.append(error)
            continue
        assigned.update((code, key) for key in mine)
        checked.append((tip, branch, code))
    if refused:
        summary = f"{len(refused)} of {len(args.branch)} branches refused" + ("; nothing merged" if merging else "")
        raise l10n.Refused("\n".join(map(str, refused)) + "\n" + summary, max(error.status for error in refused))
    if merging:
        for item in checked:
            merge_tip(args, *item)


def proposed_terms(data, code, changes):
    """Overlay language entries in memory, keeping other languages and term metadata.

    A change that keeps an entry's text keeps the fields it does not name (its match
    stems, note and check), so restating a word never loses them; a new word is
    unconfirmed (check) unless the change says otherwise.
    """
    terms = {term["term"]: term for term in data["terms"]}
    for name, change in changes.items():
        term = terms.get(name, {"term": name})
        translations = term.get("translations", {})
        entry = {key: change[key] for key in ("text", "match", "check", "note") if key in change}
        old = translations.get(code)
        if old and old.get("text") == entry.get("text"):
            entry = {**old, **entry}
        else:
            entry.setdefault("check", True)
        terms[name] = {**term, "translations": {**translations, code: entry}}
    candidate = glossary.Glossary(data.get("doNotTranslate", []), terms.values())
    if candidate.problems():
        raise l10n.Refused("; ".join(candidate.problems()))
    return candidate


def collisions(candidate, known, code, changes):
    """Keep established words first, then changed terms in proposal order, then new ones."""
    groups = {}
    for term in candidate.terms:
        entry = term["translations"].get(code)
        if entry:
            groups.setdefault(glossary.fold(entry["text"]), []).append(term["term"])
    order = {name: index for index, name in enumerate(changes)}
    dropped = set()
    for names in groups.values():
        if len(names) == 1:
            continue
        keeper = min(names, key=lambda name: (name not in known, order.get(name, -1)))
        for name in names:
            if name == keeper or name not in changes:
                continue
            dropped.add(name)
            # An extra spelling for the same word belongs on the retained entry.
            if name not in known and keeper in known and changes[name].get("match"):
                if keeper not in changes:
                    changes[keeper] = {"term": keeper, **known[keeper]["translations"][code]}
                entry = changes[keeper]
                fragments = glossary.Glossary.fragments(entry) + changes[name]["match"]
                entry["match"] = list(dict.fromkeys(fragments))
    return dropped


def fitted(data, code, source):
    """Drop proposals that change a settled word or conflict, until each translated term also uses its English subterms."""
    known = {term["term"]: term for term in data["terms"]}
    changes, dropped = {}, []
    for change in read_json(source, list):
        if not isinstance(change, dict) or not isinstance(change.get("term"), str) or not change["term"].strip():
            raise l10n.Refused(f"{source}: each change needs a term and text")
        name = change["term"]
        if name in changes:
            raise l10n.Refused(f"{source}: repeated term {name!r}")
        changes[name] = change
    # A word with no check flag is settled: a pass proposes another in its report,
    # and a person changes it in glossary.json, so a change of its text is dropped.
    for name, change in list(changes.items()):
        old = known.get(name, {}).get("translations", {}).get(code)
        if old and not old.get("check") and "text" in change and change["text"] != old["text"]:
            dropped.append(name)
            del changes[name]
    # Each retry removes at least one proposal. Rebuild from the original so a
    # rejected change to an existing term restores its previous translation.
    while True:
        candidate = proposed_terms(data, code, changes)
        victims = collisions(candidate, known, code, changes)
        if not victims:
            for term in candidate.terms:
                name = term["term"]
                entry = term["translations"].get(code)
                if not entry:
                    continue
                missing = candidate.unused_terms(name, entry["text"], code)
                if missing:
                    if name in changes:
                        victims.add(name)
                    else:
                        # An unchanged compound can expose a bad change to its shorter term.
                        victims.update(t["term"] for t, e in candidate.found_in(name, code)
                                       if e["text"] in missing and t["term"] in changes)
        if not victims:
            return {**data, "terms": candidate.terms}, list(changes.values()), dropped
        dropped.extend(sorted(victims))
        for name in victims:
            del changes[name]


def glossary_text(original, data):
    """Keep the shipped glossary's header and single line per term for small diffs."""
    header, marker, _ = original.partition('  "terms": [\n')
    if marker:
        rows = ",\n".join("    " + json.dumps(term, ensure_ascii=False) for term in data["terms"])
        text = header + marker + rows + "\n  ]\n}\n"
        if json.loads(text) == data:
            return text
    return json.dumps(data, ensure_ascii=False, indent=2) + "\n"


def test_glossary(root, path, text):
    """Run the integration checkout's glossary tests and always put back the original bytes."""
    original = catalog.read_text(path)
    tests = path.parent / "tests"
    if not any(tests.glob("test_glossary*.py")):
        raise l10n.Refused(f"no glossary tests in {tests}")
    catalog.write_text_atomic(path, text)
    try:
        result = subprocess.run([sys.executable, "-I", "-B", "-m", "unittest", "discover",
                                 "-s", str(tests), "-p", "test_glossary*.py"],
                                cwd=root, capture_output=True, text=True, timeout=120)
        if result.returncode or "Ran 0 tests" in result.stderr:
            raise l10n.Refused("glossary tests failed:\n" + result.stderr[-2500:])
    finally:
        catalog.write_text_atomic(path, original)


def consistency(args):
    """Preflight every pass and its glossary before merging or committing anything."""
    path = args.root / glossary.GLOSSARY_PATH.relative_to(l10n.ROOT)
    integration_tree(args, path)
    if args.command == "fit-glossary" and args.out and args.out.exists():
        raise l10n.Refused(f"choose a new file for the accepted list: {args.out}")
    glossary.Glossary.load(path)
    original = catalog.read_text(path)
    data = json.loads(original)
    merging = args.command == "merge-consistency"
    passes = args.branch if merging else [(None, args.lang, args.changes)]
    checked, plans = [], {}
    for branch, code, source in passes:
        language(code)
        if code in plans:
            raise l10n.Refused(f"two consistency passes for {code}")
        if merging:
            tip, _ = check_branch(args.root, args.base, branch, code, [])
            checked.append((tip, branch, code))
        previous = data
        data, accepted, dropped = fitted(data, code, source)
        text = glossary_text(original, data) if data != previous else original
        test_glossary(args.root, path, text)
        plans[code] = text, accepted, dropped
        original = text
    def commit_plan(code):
        """Write and commit one language's fitted glossary changes."""
        text, accepted, dropped = plans[code]
        if not merging and args.out:
            write_json(args.out, accepted)
        summary = f"{code}: {len(accepted)} glossary entries, dropped: {', '.join(dropped) or 'none'}"
        if text != catalog.read_text(path):
            catalog.write_text_atomic(path, text)
            commit_file(args, path, f"Fit {summary}")
        print(summary)

    if merging:
        for tip, branch, code in checked:
            merge_tip(args, tip, branch, code)
            commit_plan(code)
    else:
        commit_plan(args.lang)


def displayed(value):
    """Keep all plural forms on one line, with line breaks visible to the reviewer."""
    if isinstance(value, dict):
        value = " | ".join(f"{category}: {text}" for category, text in value.items())
    return value.replace("\n", "⏎")


def review_dump(args):
    """Number translated entries once in assignment order, in groups of 150."""
    cat = working_catalog(args)
    keys = dict.fromkeys(key for path in args.files for key in l10n.keys_from_file(path))
    active = set(cat.translatable())
    entries, index = [], {}
    for key in keys:
        if key not in active:
            continue
        text = translate.translation_of(cat, key, args.lang)
        if text is None:
            continue
        number = len(entries) + 1
        index[number] = key
        english = displayed(translate.translation_of(cat, key, cat.source_language) or key)
        lines = [f"[{number}] en: {english}", f"     {args.lang}: {displayed(text)}"]
        note = cat.strings[key].get("comment", "").replace("\n", " ")
        if note and len(english) <= 40:
            lines.append("     note: " + (note if len(note) <= 80 else note[:80] + "…"))
        entries.append("\n".join(lines))
    empty_directory(args.out)
    write_json(args.out / "index.json", {"language": args.lang, "ids": index})
    for start in range(0, len(entries), 150):
        path = args.out / f"chunk-{start // 150 + 1:02d}.txt"
        catalog.write_text_atomic(path, "\n".join(entries[start:start + 150]) + "\n")
    print(f"{len(entries)} strings in {args.out}")


def review_record(path, code):
    """Read a review's record of attempts, refusing one written for another language.

    The record names its language, so merge-review can never file one language's fixes
    under another's part (a record path is the caller's to give).
    """
    record = read_json(path, dict)
    if record.get("language") != code or not isinstance(record.get("attempts"), list):
        raise l10n.Refused(f"{path} is not a review record for {code}")
    return record


def review_batch(args):
    """Turn numbered fixes into apply items and an append-only history of attempts."""
    cat = working_catalog(args)
    index = read_json(args.out / "index.json", dict)
    if index.get("language") != args.lang or not isinstance(index.get("ids"), dict):
        raise l10n.Refused("review language differs from the dump")
    path = args.out / "record.json"
    record = review_record(path, args.lang) if path.exists() else {"language": args.lang, "attempts": []}
    items = []
    for fix in read_json(args.fixes, list):
        if not isinstance(fix, dict) or not {"n", "translation", "why"} <= fix.keys():
            raise l10n.Refused("each fix needs n, translation and why")
        key = index["ids"].get(str(fix["n"]))
        if key not in cat.strings:
            raise l10n.Refused(f"no entry {fix['n']} in the dump and catalog")
        shape, english = translate.english_shape(cat, key)
        before = translate.translation_of(cat, key, args.lang)
        if shape == "other" or before is None:
            raise l10n.Refused(f"{key} has no reviewable text")
        items.append({"key": key, "english": english, "translation": fix["translation"], "why": fix["why"]})
        # Old records used English as the key. Keep it for readers, and identify fixes by ID.
        record["attempts"].append({"id": key, "key": translate.english_reference_text(english), "english": english,
                                   "before": before, "after": fix["translation"], "why": fix["why"]})
    batch = args.out / f"batch-{args.fixes.name}"
    write_json(batch, {"language": args.lang, "items": items})
    write_json(path, record)
    print(f"{len(items)} fixes in {batch}, {len(record['attempts'])} attempts in {path}")


def merge_review(args):
    """Read both records before merging. Preserve the first text and the last proposal per ID."""
    branch, code, *files = args.branch
    language(code)
    path = args.root / "Scripts/l10n/reviews" / f"{code}.json"
    integration_tree(args, path)
    tip = git(args.root, "rev-parse", "--verify", "--end-of-options", f"{branch}^{{commit}}").strip()
    already_merged = is_ancestor(args.root, tip, "HEAD")
    if already_merged:
        mine = assigned_ids(catalog_at(args.root, "HEAD"), branch, files)
    else:
        tip, mine = check_branch(args.root, args.base, branch, code, files)
    data = read_json(path, dict) if path.exists() else {"language": code, "reviews": []}
    if (data.get("language") != code or not isinstance(data.get("reviews"), list)
            or any(not isinstance(r, dict) or not isinstance(r.get("part"), int) for r in data["reviews"])):
        raise l10n.Refused(f"invalid review file {path}")
    merged = {}
    for fix in review_record(args.record, code)["attempts"]:
        if not isinstance(fix, dict) or not {"id", "english", "before", "after", "why"} <= fix.keys():
            raise l10n.Refused("invalid review record")
        if fix["id"] not in mine:
            raise l10n.Refused(f"unassigned review ID {fix['id']}")
        merged.setdefault(fix["id"], fix).update(after=fix["after"], why=fix["why"])
    described = args.area or [Path(path).stem for path in files] or ["the whole language"]
    if not already_merged:
        merge_tip(args, tip, branch, code)
    # Replace this part only, omitting reversions and proposals the catalog did not take.
    cat = catalog.Catalog.load(args.root / ids.CATALOG_PATH)
    kept = [fix for key, fix in sorted(merged.items()) if fix["before"] != fix["after"]
            and translate.translation_of(cat, key, code) == fix["after"]]
    reviews = [review for review in data["reviews"] if review["part"] != args.part]
    reviews.append({"part": args.part, "areas": described, "reviewer": args.reviewer,
                    "date": date.today().isoformat(), "fixes": kept})
    data["reviews"] = sorted(reviews, key=lambda review: review["part"])
    write_json(path, data)
    commit_file(args, path, f"Record {len(kept)} fixes for {code}, part {args.part}")
    print(f"{len(kept)} of {len(merged)} fixes kept in {path.name}")


def parser():
    """Define each command and share the options that select its checkout."""
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(required=True, dest="command")

    def add(name, summary, handler, writes=False):
        """Only a command with an explicit integration checkout, branch and trailer can commit."""
        sub = commands.add_parser(name, help=summary, description=summary)
        sub.set_defaults(handler=handler, base="HEAD")
        sub.add_argument("--worktree", required=writes, help="integration checkout root" if writes
                         else "checkout root (default: this script's checkout)")
        if writes:
            sub.add_argument("--into", required=True, metavar="BRANCH",
                             help="the integration branch, which the worktree must have checked out")
            sub.add_argument("--trailer", required=True, help="attribution line for every commit")
        return sub

    for name, summary in (("check-branch", "check translator branches against their assignments"),
                          ("merge-wave", "check all translator branches and merge them in order")):
        sub = add(name, summary, branches, writes=name == "merge-wave")
        sub.add_argument("--branch", nargs=3, action="append", required=True, metavar=("NAME", "LANG", "IDS"),
                         help="a branch, its language and its ID file (repeat for each translator)")
        if name == "check-branch":
            sub.add_argument("--base", default=None,
                             help="compare from the merge base with this ref (default: checkout's HEAD; required on main)")
    passes = add("merge-consistency", "check and merge whole languages and fit their terms", consistency, writes=True)
    passes.add_argument("--branch", nargs=3, required=True, action="append", metavar=("NAME", "LANG", "CHANGES"),
                        help="branch, language and glossary changes file (repeat for each pass)")
    fit = add("fit-glossary", "fit, test and commit one language's glossary changes", consistency, writes=True)
    fit.add_argument("--lang", required=True)
    fit.add_argument("changes", help="JSON list of {term, text} with optional match, note and check")
    fit.add_argument("--out", type=Path, help="save the accepted change list in a new file")
    for name, summary, handler in (
        ("partition", "split pending IDs by app area into translator assignments", partition),
        ("review-dump", "write numbered review chunks and an ID index", review_dump),
        ("review-batch", "write a batch for l10n.py apply and append to record.json", review_batch),
    ):
        sub = add(name, summary, handler)
        sub.add_argument("--catalog", type=Path, help="catalog to read instead of the checkout's")
        sub.add_argument("--lang", required=True)
        sub.add_argument("--out", type=Path, required=True, help="assignment or review directory")
        if handler == partition:
            sub.add_argument("--locations", help="locations.json from sync (default: scan this checkout)")
            sub.add_argument("--size", type=l10n.count_option, help="IDs per file, except the last (default 650 to 750)")
        elif handler == review_dump:
            sub.add_argument("files", nargs="+", metavar="IDS")
        else:
            sub.add_argument("fixes", type=Path, help="JSON list of {n, translation, why} fixes")
    review = add("merge-review", "check and merge one review part and commit its record", merge_review, writes=True)
    review.add_argument("--branch", nargs="+", required=True, metavar="ARG",
                        help="NAME LANG [IDS ...]; with no IDS, every ID of the language (part 4)")
    review.add_argument("--part", type=int, required=True, choices=range(1, 5))
    review.add_argument("--record", type=Path, required=True, help="review-batch's record.json")
    review.add_argument("--reviewer", required=True)
    review.add_argument("--area", action="append", help="area description (repeat, default ID file names)")
    return cli


def main(argv=None):
    """Use the exit statuses of l10n.py and report input errors without a traceback."""
    cli = parser()
    args = cli.parse_args(argv)
    if args.command == "merge-review" and len(args.branch) < 2:
        cli.error("--branch needs NAME LANG [IDS ...]")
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
