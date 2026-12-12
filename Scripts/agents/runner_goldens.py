"""runner_goldens.py: records the document goldens on a GitHub runner and brings them back through the run's log.

A request sent by hand (github_run.run_remotely) with "update_goldens": true, and "no_skips": true so that the two
macOS-dependent golden tests run at all, makes run-on-runner.py give the test host TEXTMOUTH_UPDATE_GOLDENS=1
(Scripts/test/update-goldens.sh's variable), which has DocumentGoldenTests write TestData/golden/*.golden into the
runner's checkout instead of comparing. The runner's checkout is gone when the job ends and the workflow uploads only
the log, the summary, and the request, so `emit` prints every golden into the log, each as a framed block of base64
lines, and `extract` reads those blocks back out of the downloaded run.log into a folder on the Mac.

The frame, one block per golden:

    GOLDENS-BEGIN <file name> <sha256 of the bytes> <byte count>
    GOLDENS-DATA <base64 of up to CHUNK_BYTES bytes>        (as many lines as the file needs)
    GOLDENS-END <file name>

`extract` checks each block's length and checksum, so a log cut off or mixed with other output (xcodebuild prints the
test host's lines beside its own) never writes half a golden; and when any block is refused it writes nothing and names
the refused blocks, so a set with a golden missing is never taken for a whole one. Send the request as one shard: every
shard prints every golden of its own checkout, and where a name comes twice the last block wins. Python 3 standard
library only, and importing it leaves no __pycache__ folder.

Usage on the Mac: python3 -I -B Scripts/agents/runner_goldens.py extract RUN_LOG DESTINATION_FOLDER
"""
import base64
import hashlib
import sys
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

# The goldens' folder, relative to the repository's root, and their extension.
GOLDEN_FOLDER = "TestData/golden"
GOLDEN_SUFFIX = ".golden"
# The frame's three words.
BEGIN, DATA, END = "GOLDENS-BEGIN", "GOLDENS-DATA", "GOLDENS-END"
# The bytes one DATA line carries before base64 (a line of 96 characters).
CHUNK_BYTES = 72


def frame(name, content):
    """The lines that carry the golden `name` (a file name) holding the bytes `content`, in the frame above."""
    digest = hashlib.sha256(content).hexdigest()
    lines = [f"{BEGIN} {name} {digest} {len(content)}"]
    for start in range(0, len(content), CHUNK_BYTES):
        lines.append(f"{DATA} {base64.b64encode(content[start:start + CHUNK_BYTES]).decode('ascii')}")
    lines.append(f"{END} {name}")
    return lines


def emit(root, log):
    """Appends every golden under `root`/TestData/golden to the file `log`, framed, and returns how many. The log is the
    run's own (run.log), so the downloaded run holds them; a golden the run did not change is carried too, and `extract`
    leaves the comparison with the committed ones to git."""
    golden_folder = Path(root) / GOLDEN_FOLDER
    names = sorted(path.name for path in golden_folder.glob("*" + GOLDEN_SUFFIX))
    with open(log, "a", encoding="utf-8") as handle:
        for name in names:
            handle.write("\n".join(frame(name, (golden_folder / name).read_bytes())) + "\n")
    return len(names)


def refusal(block):
    """Why the finished `block` (the reader's record of one begin-to-end run of lines) is not a whole golden, as a short
    phrase, or None when it is whole: a plain golden file name, base64 data, the length and the checksum it names."""
    content = bytes(block["bytes"])
    if block["name"] != Path(block["name"]).name or not block["name"].endswith(GOLDEN_SUFFIX):
        return "not a plain golden file name"
    if not block["ok"]:
        return "data that is not base64"
    if len(content) != block["size"]:
        return f"holds {len(content)} bytes, not the {block['size']} it names"
    if hashlib.sha256(content).hexdigest() != block["sha"]:
        return "its checksum does not match"
    return None


def read_blocks(lines):
    """Reads the goldens in `lines`: returns (found, refused), where `found` is a dictionary of file name to bytes and
    `refused` lists, in order, the blocks left out, each as (file name, why) (the name is "?" when the begin line is
    malformed, and the why then says the line's number). A block is refused when it is incomplete (no end line, or another
    begin line first), its length or checksum is wrong, its data is not base64, or its name is not a plain golden file
    name. The lines of other output between a block's lines are ignored (each wanted line begins with one of the frame's
    words, after any prefix up to the word)."""
    found, refused, current = {}, [], None
    for number, line in enumerate(lines, start=1):
        # xcodebuild may put a prefix (a timestamp, the test host's name) before the test host's own line.
        for word in (BEGIN, DATA, END):
            at = line.find(word + " ")
            if at >= 0:
                break
        else:
            continue
        fields = line[at:].split()
        if fields[0] == BEGIN:
            if current is not None:
                refused.append((current["name"], "no end line before the next block"))
            # A begin line that is not well formed also closes the block before it: its data lines are no one's.
            if len(fields) == 4 and fields[3].isdigit():
                current = {"name": fields[1], "sha": fields[2], "size": int(fields[3]), "bytes": bytearray(), "ok": True}
            else:
                current = None
                refused.append(("?", f"a malformed begin line, line {number}"))
        elif fields[0] == DATA and current is not None and len(fields) == 2:
            try:
                current["bytes"] += base64.b64decode(fields[1], validate=True)
            except ValueError:
                current["ok"] = False
        elif fields[0] == END and current is not None and len(fields) == 2 and fields[1] == current["name"]:
            why = refusal(current)
            if why is None:
                found[current["name"]] = bytes(current["bytes"])
            else:
                refused.append((current["name"], why))
            current = None
    if current is not None:
        refused.append((current["name"], "no end line: the log is cut off"))
    return found, refused


def parse_blocks(lines):
    """The goldens in `lines` as a dictionary of file name to bytes; the blocks `read_blocks` refuses are left out."""
    return read_blocks(lines)[0]


def extract(log, destination):
    """Writes each golden in the file `log` into the folder `destination` (made when missing) and returns their names, in
    order. Where a name appears twice (a retried run), the last good block wins. Raises ValueError, naming every refused
    block, and writes nothing, when a block was refused and its golden has no good block elsewhere in the log (a block
    that a retry made good is no loss): a set with a golden missing is never handed back as if it were whole. A log that
    cannot be read raises ValueError too."""
    try:
        text = Path(log).read_text(encoding="utf-8", errors="replace")
    except OSError as error:
        raise ValueError(f"cannot read the log {log}: {error.strerror or error}") from error
    goldens, refused = read_blocks(text.splitlines())
    lost = [f"{name}: {why}" for name, why in refused if name not in goldens]
    if lost:
        raise ValueError("nothing written, blocks refused: " + "; ".join(lost))
    destination = Path(destination)
    destination.mkdir(parents=True, exist_ok=True)
    for name, content in goldens.items():
        (destination / name).write_bytes(content)
    return sorted(goldens)


def main(argv):
    """Runs `extract` from the command line; prints how many goldens it wrote, or why it wrote none. Exits 0 when it
    wrote some, 1 when the log held none, could not be read, or had a block refused, and 2 for a wrong command line."""
    if len(argv) != 3 or argv[0] != "extract":
        print("usage: runner_goldens.py extract RUN_LOG DESTINATION_FOLDER", file=sys.stderr)
        return 2
    try:
        names = extract(argv[1], argv[2])
    except ValueError as error:
        print(f"runner_goldens: {error}", file=sys.stderr)
        return 1
    if not names:
        print(f"runner_goldens: no goldens in {argv[1]} (the request needs update_goldens and the class DocumentGoldenTests)",
              file=sys.stderr)
        return 1
    print(f"runner_goldens: {len(names)} goldens written to {argv[2]}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
