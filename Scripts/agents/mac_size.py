#!/usr/bin/env python3
"""mac_size.py: builds the Mac app as it ships and measures it, in the size job of a run on GitHub (TL44's Mac half).

The workflow's `size` job (.github/workflows/tests.yml) runs this when the request says "mac_size": true, which
`build-train.py request --mac-size` sets. The build is the Makefile's own (build_command): `make release`, which is
Release with every size setting (SIZE_PROFILE=full, Scripts/size_settings.py), with SIGN_APP=: (no signing but Xcode's
own ad hoc signature, as `make check` builds the app it measures on the gate) and EXTRA_SETTINGS=LD_GENERATE_MAP_FILE=YES
(the linker's map of each executable). It then measures build/TextMouth.app with Scripts/ios/app-size.py (measure_app and
summary_lines, labeled "Mac app": the analysis is app-size.py's alone, never repeated here) and writes into the output
folder:

  mac-size-summary.txt  the lines a train reads: "Size: Mac app: ..." (the headline), then "Size detail: ..." lines (the
                        executable's architectures, the biggest files, the executable by library, the minutes), or one
                        "Size: not measured: ..." line that says why
  mac-size.log          the build's errors, then its last lines, which the join passes on beside the summary
  mac-build.log         make's whole output, kept on the runner only
  mac-files/            the build's own files, which the size job uploads as the artifact "size-files" (kept three
                        days, never downloaded by the trains): the executable, its link map, and xcodebuild's whole log
                        (FILES_FOLDER, run-ios-build.py's keep_files), so that a size can be taken apart on a Mac

A build that fails, or that outlives --limit-minutes, gives the one "not measured" line, and the script still exits 0:
the measurement is information and fails nothing else. It exits 2 when it cannot run: anywhere but on a GitHub Actions
runner (full link-time optimization's link can take more memory than a Mac with 8 GB has, and froze one on November
24, 2026), or with an output folder it cannot make.

join() is the other half, run in the workflow's join through merge_shards.py: it passes the size job's lines on into the
result the Mac downloads, or one "not measured" line when the job uploaded none.

Usage (on a runner, from the repository root): python3 -I -B Scripts/agents/mac_size.py [--out DIR] [--limit-minutes N]
"""
import argparse
import importlib.util
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parent
sys.path.insert(0, str(AGENTS))
import merge_ios_shards  # noqa: E402  (the path above must be set first)
import runner_module_cache  # noqa: E402

# The repository's root, where make runs.
ROOT = AGENTS.parents[1]
# What the Makefile builds and where, relative to the root: its APP_BUNDLE (the copy `make release` leaves, which
# `make check` measures too), DERIVED_BUILD_DIR, and APP_NAME. A test reads them back from the Makefile.
APP = Path("build") / "TextMouth.app"
DERIVED_DATA = Path("build") / "DerivedData"
APP_NAME = "TextMouth"
# The app's executable, and the whole log of the build's xcodebuild: the Makefile's BUILD_LOG for the configuration Release
# (a test reads it back). make's own output, mac-build.log, holds only the command and xcodebuild's last lines.
EXECUTABLE = APP / "Contents" / "MacOS" / APP_NAME
XCODEBUILD_LOG = Path("build") / "xcodebuild-Release.log"
# Where Xcode writes the app's link map when LD_GENERATE_MAP_FILE is YES: its default LD_MAP_FILE_PATH,
# $(TARGET_TEMP_DIR)/$(PRODUCT_NAME)-LinkMap-$(CURRENT_VARIANT)-$(CURRENT_ARCH).txt, in the folder of the project TextMouth
# and the configuration Release (a Mac build's has no platform in its name), for the target TextMouth. Each target writes
# its own, so the app's two helper tools (TextMouthBraille, TextMouthFFmpeg) leave theirs in their own folders: a single
# LD_MAP_FILE_PATH given on the command line would be every target's, and the last to link would win. arm64 is the
# runner's architecture and the Mac app's only one (`file` on an installed build says "Mach-O 64-bit executable arm64");
# architectures_line checks that in every measurement, since a universal build's other slice is in no link map.
LINK_MAP = (DERIVED_DATA / "Build" / "Intermediates.noindex" / f"{APP_NAME}.build" / "Release" / f"{APP_NAME}.build"
            / f"{APP_NAME}-LinkMap-normal-arm64.txt")
# The files this writes into the output folder (see the module's docstring); the join and the trains use the same names.
SUMMARY_FILE = "mac-size-summary.txt"
LOG_FILE = "mac-size.log"
BUILD_LOG_FILE = "mac-build.log"
# The folder, inside the output folder, that keeps the build's own files for the size job's upload (see the docstring).
FILES_FOLDER = "mac-files"
# What the lines call the app, beside the iPhone's "iPhone app".
LABEL = "Mac app"
# Why there is no size when the script never wrote its result: the line it writes before it starts.
UNFINISHED = ("the Mac app's build or its measuring did not finish (the size job's step was stopped first, or "
              "mac_size.py failed: the size job's log says which)")
# The build's limit, in minutes. The gate's own build of the same app (`make check`'s step 3, `make build SIGN_APP=:` with
# the profile full, every source compiled) took 20.4 and 29.4 minutes under Xcode 27.2 (check.yml runs 46669509096 and
# 46502553756, December 1 and November 30, 2026), so 45 is about one and a half times the slower; the workflow's step
# adds the kill's grace and the measuring.
LIMIT_MINUTES = 45
# A build past its limit is asked to end, then killed this many seconds later.
KILL_GRACE_SECONDS = 60
# How much of the build's log mac-size.log keeps: its errors, then its last lines (as run-ios-build.py keeps the device
# build's last 200).
ERRORS_KEPT = 40
LOG_LINES_KEPT = 200
# The CPU types a Mach-O header names (<mach/machine.h>'s CPU_TYPE_X86_64 and CPU_TYPE_ARM64), by the names Xcode's ARCHS
# gives them; any other is named by its number.
CPU_TYPE_NAMES = {0x01000007: "x86_64", 0x0100000C: "arm64"}
# The first four bytes of a thin Mach-O file, 32 or 64 bit, and the byte order of its header's numbers (Apple's arm64 and
# x86_64 files are little-endian). app-size.py's THIN_MACHO_MAGICS are the same four; a test keeps them in step.
THIN_MACHO_BYTE_ORDERS = {b"\xfe\xed\xfa\xce": "big", b"\xfe\xed\xfa\xcf": "big",
                          b"\xce\xfa\xed\xfe": "little", b"\xcf\xfa\xed\xfe": "little"}
# A universal file's header (<mach-o/fat.h>), big-endian: its magic, the number of architectures, then one entry for each,
# its CPU type first. FAT_MAGIC's entries (fat_arch) are 20 bytes, with the slice's size in bytes 12 to 16; FAT_MAGIC_64's
# (fat_arch_64), for files past 4 GB, are 32, with the size in bytes 16 to 24. Each magic gives (entry bytes, size bytes).
FAT_ENTRY_LAYOUTS = {b"\xca\xfe\xba\xbe": (20, slice(12, 16)), b"\xca\xfe\xba\xbf": (32, slice(16, 24))}
# The most architectures a universal file is taken to have: a Java class file also starts with 0xCAFEBABE, and its next
# four bytes (its version) are far more. app-size.py's MAX_FAT_ARCHITECTURES, kept in step by a test.
MAX_FAT_ARCHITECTURES = 16


def build_command():
    """The Mac build, as the Makefile's release target makes it (see the module's docstring)."""
    return ["make", "release", "SIGN_APP=:", "EXTRA_SETTINGS=LD_GENERATE_MAP_FILE=YES"]


def signal_group(process, sent):
    """Sends `sent` to every process of the group `process` leads; a group with no process left is not an error."""
    try:
        os.killpg(process.pid, sent)
    except ProcessLookupError:
        pass


def stop_group(process):
    """Stops `process` and every process of its group (it leads one: run_build starts it in a session of its own), so
    that make, its shell, xcodebuild, and xcodebuild's compilers all end. SIGTERM first, which xcodebuild answers by
    cancelling its build; then, once make has ended or KILL_GRACE_SECONDS have passed, SIGKILL for whatever of the group
    is left, since a compiler may outlive the make that started it."""
    signal_group(process, signal.SIGTERM)
    try:
        process.wait(timeout=KILL_GRACE_SECONDS)
    except subprocess.TimeoutExpired:
        pass
    signal_group(process, signal.SIGKILL)
    process.wait()


def run_build(command, log, limit_minutes, folder=None):
    """Runs `command` from `folder` (the repository's root when None), with its whole output in `log`; returns (its exit
    status, whether the limit stopped it). A signal to make alone would leave xcodebuild building, so the command leads a
    process group of its own, and a build past the limit is stopped whole (stop_group)."""
    with open(log, "wb") as sink:
        process = subprocess.Popen(command, cwd=folder or ROOT, stdout=sink, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            return process.wait(timeout=limit_minutes * 60), False
        except subprocess.TimeoutExpired:
            stop_group(process)
            return process.returncode, True


def load_ios_build():
    """Scripts/agents/run-ios-build.py, loaded by path (its name has hyphens): its parse_errors reads any xcodebuild log's
    errors, and its load_app_size loads Scripts/ios/app-size.py, for the Mac as for the iPhone's size build."""
    spec = importlib.util.spec_from_file_location("run_ios_build", AGENTS / "run-ios-build.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def cpu_type_name(cpu_type):
    """The name of the Mach-O CPU type `cpu_type`: CPU_TYPE_NAMES's, or its number, as "CPU type 0x00000012"."""
    return CPU_TYPE_NAMES.get(cpu_type, f"CPU type 0x{cpu_type:08x}")


def executable_architectures(path):
    """The architectures of the Mach-O file at `path`, in the file's order, as (name, bytes) pairs: one for a thin file,
    with the whole file's bytes, and one for each slice of a universal file, with the slice's own. Raises ValueError for
    a file that is neither, or whose universal header is cut short, and OSError for one it cannot read."""
    with open(path, "rb") as handle:
        head = handle.read(8)
        magic = head[:4] if len(head) == 8 else b""
        if magic in THIN_MACHO_BYTE_ORDERS:
            # A thin file's CPU type follows its magic, in the magic's byte order.
            cpu_type = int.from_bytes(head[4:8], THIN_MACHO_BYTE_ORDERS[magic])
            return [(cpu_type_name(cpu_type), os.fstat(handle.fileno()).st_size)]
        layout = FAT_ENTRY_LAYOUTS.get(magic)
        count = int.from_bytes(head[4:8], "big") if layout else 0
        if not 1 <= count <= MAX_FAT_ARCHITECTURES:
            raise ValueError(f"{Path(path).name} is not a Mach-O file")
        entry_bytes, size_bytes = layout
        table = handle.read(count * entry_bytes)
    if len(table) < count * entry_bytes:
        raise ValueError(f"{Path(path).name}'s universal header is cut short")
    entries = [table[start:start + entry_bytes] for start in range(0, len(table), entry_bytes)]
    return [(cpu_type_name(int.from_bytes(entry[:4], "big")), int.from_bytes(entry[size_bytes], "big"))
            for entry in entries]


def architectures_line(path, app_size):
    """The detail line that names the architectures of the executable at `path` (app_size is Scripts/ios/app-size.py,
    for its prefix and its sizes): one, as the Mac app ships, or each slice of a universal file with its size, since
    each holds a whole copy of the code and the link map covers arm64 alone; or why they could not be read. It never
    raises: the line is information, as the whole measurement is."""
    try:
        slices = executable_architectures(path)
    except (OSError, ValueError) as error:
        return f"{app_size.SUMMARY_DETAIL_PREFIX}the executable's architectures could not be read: {error}."
    if len(slices) == 1:
        return f"{app_size.SUMMARY_DETAIL_PREFIX}the executable is for {slices[0][0]} alone."
    each = ", ".join(f"{name} {app_size.describe(size)}" for name, size in slices)
    return (f"{app_size.SUMMARY_DETAIL_PREFIX}the executable is universal, a whole copy of the code for each of "
            f"{len(slices)} architectures: {each}; the link map, and so the executable's split below, covers arm64 alone.")


def write_log(path, log_text, errors):
    """Writes mac-size.log: the build's errors (the first ERRORS_KEPT), then its last LOG_LINES_KEPT lines, each part
    under a heading, so that a failure can be read from the uploaded files alone."""
    tail = log_text.splitlines()[-LOG_LINES_KEPT:]
    path.write_text(f"===== the Mac app's build: its errors ({len(errors)}) =====\n"
                    + "".join(error + "\n" for error in errors[:ERRORS_KEPT])
                    + f"===== the Mac app's build: its last {LOG_LINES_KEPT} lines =====\n"
                    + "".join(line + "\n" for line in tail), encoding="utf-8")


def measured_lines(out, limit_minutes):
    """Builds the Mac app, measures it, and returns the lines of mac-size-summary.txt: the measurement's, or one
    "Size: not measured" line that says why. Writes mac-build.log and mac-size.log into `out` as it goes."""
    ios_build = load_ios_build()
    command = build_command()
    print("command:", " ".join(command), flush=True)
    started = time.monotonic()
    status, stopped = run_build(command, out / BUILD_LOG_FILE, limit_minutes)
    log_text = (out / BUILD_LOG_FILE).read_text(encoding="utf-8", errors="replace")
    errors = ios_build.parse_errors(log_text, ROOT)
    write_log(out / LOG_FILE, log_text, errors)
    # However the build ended, its own files for the size job's upload: the executable and the link map, when the build
    # got that far, and xcodebuild's whole log.
    ios_build.keep_files(out / FILES_FOLDER, [ROOT / EXECUTABLE, ROOT / LINK_MAP, ROOT / XCODEBUILD_LOG])
    if stopped:
        return [merge_ios_shards.size_not_measured(f"the Mac app's build was stopped after {limit_minutes:g} minutes")]
    if status != 0:
        first = f": {errors[0]}" if errors else ""
        return [merge_ios_shards.size_not_measured(
            f"the Mac app's build failed (make status {status}, {len(errors)} errors{first})")]
    app = ROOT / APP
    if not app.is_dir():
        # The Makefile's build rule tests for the app before it copies it, so this would be a change to that rule.
        return [merge_ios_shards.size_not_measured(f"the Mac app's build made no {APP}")]
    app_size = ios_build.load_app_size()
    link_map = ROOT / LINK_MAP
    try:
        result = app_size.measure_app(app, link_map=link_map if link_map.is_file() else None)
    except (OSError, ValueError) as error:
        return [merge_ios_shards.size_not_measured(f"measuring the built Mac app failed: {error}")]
    lines = app_size.summary_lines(result, label=LABEL, profile=app_size.size_settings.FULL)
    # The architectures come first among the details: a universal build doubles the app, and its link map shows one half.
    lines.insert(1, architectures_line(ROOT / EXECUTABLE, app_size))
    if not link_map.is_file():
        lines.append(f"{app_size.SUMMARY_DETAIL_PREFIX}the build wrote no link map at {LINK_MAP}, so the executable is "
                     f"not split by library.")
    minutes = (time.monotonic() - started) / 60
    lines.append(f"{app_size.SUMMARY_DETAIL_PREFIX}the Mac app's build and the measuring took {minutes:.1f} minutes.")
    return lines


def write_summary(folder, lines):
    """Writes `lines` as SUMMARY_FILE in `folder`, which it makes when it is missing: one line each."""
    folder.mkdir(parents=True, exist_ok=True)
    (folder / SUMMARY_FILE).write_text("".join(line + "\n" for line in lines), encoding="utf-8")


def join(size_dir, out_dir):
    """Passes the size job's Mac lines on into the joined result in `out_dir`: its mac-size-summary.txt's size lines, and
    its mac-size.log beside them. A job that uploaded no summary (it failed before the Mac app's build, or was cancelled)
    gives one "Size: not measured" line saying so, as the trains read a failed measurement. The join runs this only for a
    request that asked for the Mac app's size. Returns the lines written."""
    size_dir, out_dir = Path(size_dir), Path(out_dir)
    found = merge_ios_shards.read_lines(size_dir / SUMMARY_FILE)
    if found is None:
        lines = [merge_ios_shards.size_not_measured(
            "the size job reported nothing for the Mac app (it failed before the Mac app's build, or was cancelled)")]
    else:
        lines = merge_ios_shards.size_lines(found)
    write_summary(out_dir, lines)
    if (size_dir / LOG_FILE).is_file():
        shutil.copyfile(size_dir / LOG_FILE, out_dir / LOG_FILE)
    return lines


def main(argv):
    """Builds and measures (see the module's docstring), prints the summary, and exits 0 whenever it was written."""
    parser = argparse.ArgumentParser(prog="mac_size.py", description=__doc__.splitlines()[0])
    parser.add_argument("--out", default="build/remote-size", help="the output folder, relative to the repository root")
    parser.add_argument("--limit-minutes", type=float, default=LIMIT_MINUTES, help="the build's limit")
    args = parser.parse_args(argv)
    if not runner_module_cache.on_github_runner(os.environ):
        print("mac_size.py runs only on a GitHub Actions runner (GITHUB_ACTIONS is not \"true\" here): `make release` "
              "links with full link-time optimization, which can take more memory than this Mac has.", file=sys.stderr)
        return 2
    out = (ROOT / args.out).resolve()
    try:
        out.mkdir(parents=True, exist_ok=True)
    except OSError as error:
        print(f"mac_size: cannot make {out}: {error}", file=sys.stderr)
        return 2
    # Written first, and replaced at the end: a step that its own time limit stops (or a script that fails) leaves this line,
    # which the upload after it still sends, so the train says why there is no size.
    write_summary(out, [merge_ios_shards.size_not_measured(UNFINISHED)])
    lines = measured_lines(out, args.limit_minutes)
    write_summary(out, lines)
    print("".join(line + "\n" for line in lines), end="")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
