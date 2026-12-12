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
test host's lines beside its own) never writes half a golden. Python 3 standard library only, and importing it leaves
no __pycache__ folder.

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


def parse_blocks(lines):
    """The goldens in `lines` as a dictionary of file name to bytes. A block that is incomplete, whose length or checksum
    is wrong, or whose name is not a plain golden file name, is left out; the lines of other output between a block's lines
    are ignored (each wanted line begins with one of the frame's words, after any prefix up to the word)."""
    found, current = {}, None
    for line in lines:
        # xcodebuild may put a prefix (a timestamp, the test host's name) before the test host's own line.
        for word in (BEGIN, DATA, END):
            at = line.find(word + " ")
            if at >= 0:
                break
        else:
            continue
        fields = line[at:].split()
        if fields[0] == BEGIN and len(fields) == 4 and fields[3].isdigit():
            current = {"name": fields[1], "sha": fields[2], "size": int(fields[3]), "bytes": bytearray(), "ok": True}
        elif fields[0] == DATA and current is not None and len(fields) == 2:
            try:
                current["bytes"] += base64.b64decode(fields[1], validate=True)
            except ValueError:
                current["ok"] = False
        elif fields[0] == END and current is not None and len(fields) == 2 and fields[1] == current["name"]:
            content = bytes(current["bytes"])
            plain = current["name"] == Path(current["name"]).name and current["name"].endswith(GOLDEN_SUFFIX)
            if (current["ok"] and plain and len(content) == current["size"]
                    and hashlib.sha256(content).hexdigest() == current["sha"]):
                found[current["name"]] = content
            current = None
    return found


def extract(log, destination):
    """Writes each golden in the file `log` into the folder `destination` (made when missing) and returns their names, in
    order. Where a name appears twice (a retried run), the last block wins."""
    goldens = parse_blocks(Path(log).read_text(encoding="utf-8", errors="replace").splitlines())
    destination = Path(destination)
    destination.mkdir(parents=True, exist_ok=True)
    for name, content in goldens.items():
        (destination / name).write_bytes(content)
    return sorted(goldens)


def main(argv):
    """Runs `extract` from the command line; prints how many goldens it wrote."""
    if len(argv) != 3 or argv[0] != "extract":
        print("usage: runner_goldens.py extract RUN_LOG DESTINATION_FOLDER", file=sys.stderr)
        return 2
    names = extract(argv[1], argv[2])
    print(f"runner_goldens: {len(names)} goldens written to {argv[2]}")
    return 0 if names else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
