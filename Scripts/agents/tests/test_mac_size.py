"""Tests of the Mac app's size build: the Makefile's EXTRA_SETTINGS, and mac_size.py, which builds `make release` through
it in the size job of a run on GitHub and measures the app.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Nothing here builds. The Makefile is run as `make -n` (which prints a build's commands and runs none of them) in a
temporary folder that holds only copies of the Makefile and Scripts/size_settings.py, as Scripts/check-selftest.sh's
copy_makefile makes one: with no project beside it, nothing could build there even if a command ran. mac_size.py's build
command is replaced by a small Python child that prints what a build prints and makes what a build makes, in a temporary
folder that stands for the repository.
"""
import contextlib
import io
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import AGENTS  # noqa: F401  (sets sys.path as the other script tests do)
import mac_size  # noqa: E402
import merge_ios_shards  # noqa: E402

# The repository's root: this file is in Scripts/agents/tests.
REPO = AGENTS.parents[1]


@contextlib.contextmanager
def makefile_sandbox():
    """A temporary folder holding only copies of the Makefile and the size settings' script, as a Path."""
    with tempfile.TemporaryDirectory() as folder:
        sandbox = Path(folder)
        shutil.copyfile(REPO / "Makefile", sandbox / "Makefile")
        (sandbox / "Scripts").mkdir()
        shutil.copyfile(REPO / "Scripts" / "size_settings.py", sandbox / "Scripts" / "size_settings.py")
        yield sandbox


def make_in(sandbox, *arguments):
    """(exit status, what it printed) of `make` with `arguments` in `sandbox`. GITHUB_ACTIONS is left out, as on a Mac,
    so the profile `auto` would be light: the release target must make the build full whatever the environment."""
    environment = {name: value for name, value in os.environ.items() if name != "GITHUB_ACTIONS"}
    result = subprocess.run(["make", *arguments], cwd=sandbox, capture_output=True, text=True, timeout=60,
                            env=environment)
    return result.returncode, result.stdout + result.stderr


# The build's time stamps, fixed on every dry run's command line (which overrides the Makefile's `:=`). The Makefile takes
# BUILD_NUMBER and BUILD_DATE from `date` to the second, so two dry runs that straddle a second printed different
# xcodebuild lines, and a test comparing them failed now and then (the tools suite of December 5, 2026).
FIXED_STAMPS = ("BUILD_NUMBER=20261205000000", "BUILD_DATE=2026-12-05T00:00:00Z")


def dry_run(*arguments):
    """(exit status, what it printed) of `make -n` with `arguments` in a Makefile sandbox, with FIXED_STAMPS, so that two
    dry runs of the same command print the same lines."""
    with makefile_sandbox() as sandbox:
        return make_in(sandbox, "-n", *FIXED_STAMPS, *arguments)


def xcodebuild_command(printed):
    """The xcodebuild command of the build rule in what `make -n` printed: from `xcodebuild` to its `build` action."""
    found = re.search(r"xcodebuild \\\n.*?\n\s*build > ", printed, re.S)
    if found is None:
        raise AssertionError(f"make -n printed no xcodebuild build command:\n{printed}")
    return found.group(0)


class ExtraSettingsTests(unittest.TestCase):
    """EXTRA_SETTINGS reaches the build rule's xcodebuild line, and is empty unless a command line gives it."""

    def test_the_size_jobs_release_build_has_the_link_map_and_every_size_setting_and_no_signing(self):
        command = mac_size.build_command()
        self.assertEqual(command[:2], ["make", "release"])
        status, printed = dry_run(*command[1:])
        self.assertEqual(status, 0, printed)
        xcodebuild = xcodebuild_command(printed)
        self.assertIn("LD_GENERATE_MAP_FILE=YES", xcodebuild)
        self.assertIn("-configuration Release", xcodebuild)
        # The profile `full`, which `release` sets, though a Mac's `auto` is light.
        self.assertIn("SWIFT_LTO=YES", xcodebuild)
        self.assertIn("SWIFT_OPTIMIZATION_LEVEL=-Osize", xcodebuild)
        # SIGN_APP=: leaves the copy with Xcode's own ad hoc signature, as `make check` builds it.
        self.assertIn(': "build/TextMouth.app"', printed)
        self.assertNotIn("make-signing-identity.sh", printed)

    def test_no_build_has_extra_settings_unless_its_command_line_gives_them(self):
        for target in ("build", "release"):
            with self.subTest(target=target):
                status, printed = dry_run(target)
                self.assertEqual(status, 0, printed)
                self.assertNotIn("LD_GENERATE_MAP_FILE", printed)
                plain = xcodebuild_command(printed)
                self.assertIn('CURRENT_PROJECT_VERSION="20261205000000"', plain,
                              "the stamps are FIXED_STAMPS, or the comparison below depends on the clock")
                status, printed = dry_run(target, "EXTRA_SETTINGS=")
                self.assertEqual(xcodebuild_command(printed), plain, "the default is empty")

    def test_the_extra_settings_are_the_xcodebuild_lines_own_settings_before_the_action(self):
        status, printed = dry_run("build", "EXTRA_SETTINGS=FIRST=1 SECOND=2")
        self.assertEqual(status, 0, printed)
        command = xcodebuild_command(printed)
        self.assertRegex(command, r"FIRST=1 SECOND=2 \\\n", "given as written, each a setting of its own")
        self.assertLess(command.index("FIRST=1"), command.index("build > "))


class PathTests(unittest.TestCase):
    """The paths mac_size.py reads are the ones the Makefile and Xcode write."""

    def test_the_app_and_the_derived_data_are_the_makefiles(self):
        with makefile_sandbox() as sandbox:
            # A rule of the test's own, in a second makefile, prints the Makefile's values as make expands them.
            (sandbox / "show.mk").write_text("show-paths:\n\t@echo '$(APP_BUNDLE)|$(DERIVED_BUILD_DIR)|$(APP_NAME)|$(CONFIG)'\n")
            status, printed = make_in(sandbox, "-f", "Makefile", "-f", "show.mk", "show-paths")
        self.assertEqual(status, 0, printed)
        self.assertEqual(printed.strip().splitlines()[-1],
                         f"{mac_size.APP}|{mac_size.DERIVED_DATA}|{mac_size.APP_NAME}|Release")

    def test_the_link_map_is_where_xcode_writes_the_app_targets_own(self):
        # Xcode's default LD_MAP_FILE_PATH: $(TARGET_TEMP_DIR)/$(PRODUCT_NAME)-LinkMap-$(CURRENT_VARIANT)-$(CURRENT_ARCH).txt,
        # where a Mac build's TARGET_TEMP_DIR is <derived data>/Build/Intermediates.noindex/<project>.build/<configuration>/
        # <target>.build. project.yml names the project, the app's target, and its product.
        import yaml  # PyYAML, which Scripts/ios/check-licenses.py and its tests need too
        project = yaml.safe_load((REPO / "project.yml").read_text(encoding="utf-8"))
        target = project["targets"][mac_size.APP_NAME]
        self.assertEqual(target["platform"], "macOS")
        self.assertEqual(target["type"], "application")
        product = target["settings"]["base"]["PRODUCT_NAME"]
        self.assertEqual(mac_size.LINK_MAP,
                         mac_size.DERIVED_DATA / "Build" / "Intermediates.noindex" / f"{project['name']}.build" / "Release"
                         / f"{mac_size.APP_NAME}.build" / f"{product}-LinkMap-normal-arm64.txt")

    def test_the_executable_is_the_app_targets_product_and_the_xcodebuild_log_the_makefiles(self):
        import yaml  # PyYAML, as above
        project = yaml.safe_load((REPO / "project.yml").read_text(encoding="utf-8"))
        product = project["targets"][mac_size.APP_NAME]["settings"]["base"]["PRODUCT_NAME"]
        self.assertEqual(mac_size.EXECUTABLE, mac_size.APP / "Contents" / "MacOS" / product)
        with makefile_sandbox() as sandbox:
            (sandbox / "show.mk").write_text("show-log:\n\t@echo '$(BUILD_LOG)'\n")
            status, printed = make_in(sandbox, "-f", "Makefile", "-f", "show.mk", "show-log")
        self.assertEqual(status, 0, printed)
        self.assertEqual(printed.strip().splitlines()[-1], str(mac_size.XCODEBUILD_LOG))

    def test_the_kept_files_folder_is_the_macs_own(self):
        ios_build = mac_size.load_ios_build()
        self.assertNotEqual(mac_size.FILES_FOLDER, ios_build.FILES_FOLDER, "the two builds' files have the same names")
        self.assertNotIn(mac_size.FILES_FOLDER, (mac_size.SUMMARY_FILE, mac_size.LOG_FILE, mac_size.BUILD_LOG_FILE))

    def test_the_files_it_writes_are_the_ones_the_join_reads(self):
        self.assertEqual((mac_size.SUMMARY_FILE, mac_size.LOG_FILE), ("mac-size-summary.txt", "mac-size.log"))
        self.assertNotIn(mac_size.SUMMARY_FILE, (merge_ios_shards.SIZE_SUMMARY_FILE, merge_ios_shards.SIZE_LOG_FILE))
        self.assertNotIn(mac_size.LOG_FILE, (merge_ios_shards.SIZE_SUMMARY_FILE, merge_ios_shards.SIZE_LOG_FILE))


# A link map of the Mac app's shape: the app target's object, a static library's, and a symbol the link dead-stripped.
LINK_MAP_TEXT = """\
# Path: /runner/build/DerivedData/Build/Products/Release/TextMouth.app/Contents/MacOS/TextMouth
# Arch: arm64
# Object files:
[  0] linker synthesized
[  1] /runner/build/DerivedData/Build/Intermediates.noindex/TextMouth.build/Release/TextMouth.build/Objects-normal/arm64/App.o
[  2] /runner/build/DerivedData/Build/Products/Release/libmp3lame.a(util.o)
# Sections:
# Address\tSize    \tSegment\tSection
0x100000000\t0x00001000\t__TEXT\t__text
# Symbols:
# Address\tSize    \tFile  Name
0x100000000\t0x00000300\t[  1] _main
0x100000300\t0x00000100\t[  2] _lame_init
# Dead Stripped Symbols:
#        \tSize    \tFile  Name
<<dead>>\t0x00099999\t[  1] _gone
"""

# A stand-in for `make release`, run from the folder that stands for the repository: it prints a line, makes the app at
# argv[1] (an executable and an Info.plist) and, when argv[2] is not empty, writes the link map's text (argv[3]) there.
# The executable is a thin arm64 Mach-O file (its magic and CPU type, little-endian, then noise), or the bytes argv[4]
# gives in hexadecimal.
BUILDS_THE_APP = """\
import os, sys
from pathlib import Path
print("==> Building TextMouth (Release)...")
app = Path(sys.argv[1])
(app / "Contents" / "MacOS").mkdir(parents=True)
thin_arm64 = b"\\xcf\\xfa\\xed\\xfe\\x0c\\x00\\x00\\x01" + os.urandom(20_000)
executable = bytes.fromhex(sys.argv[4]) if len(sys.argv) > 4 else thin_arm64
(app / "Contents" / "MacOS" / "TextMouth").write_bytes(executable)
(app / "Contents" / "Info.plist").write_text("<plist/>")
if sys.argv[2]:
    Path(sys.argv[2]).parent.mkdir(parents=True)
    Path(sys.argv[2]).write_text(sys.argv[3])
"""

# A stand-in for a build past its limit: it starts a child that ignores SIGTERM (as a compiler busy in a link might not
# end at once), writes the child's process number to argv[2] once the child has said, in argv[1], that it ignores the
# signal, and waits. Only SIGKILL to the whole process group ends the child.
OUTLIVES_ITS_LIMIT = """\
import subprocess, sys, time
from pathlib import Path
ready = Path(sys.argv[1])
child = subprocess.Popen([sys.executable, "-I", "-c",
    "import signal, sys, time; from pathlib import Path; signal.signal(signal.SIGTERM, signal.SIG_IGN); "
    "Path(sys.argv[1]).write_text('ready'); time.sleep(60)", str(ready)])
while not ready.exists():
    time.sleep(0.02)
Path(sys.argv[2]).write_text(str(child.pid))
time.sleep(60)
"""


def gone(pid, seconds=10):
    """Whether the process `pid` ends within `seconds` (launchd reaps an orphan soon after it is killed)."""
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        time.sleep(0.05)
    return False


# Mach-O CPU types (<mach/machine.h>), and a universal file's header as lipo writes it, for the tests below.
X86_64, ARM64 = 0x01000007, 0x0100000C
FAT_MAGIC, FAT_MAGIC_64 = b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"


def fat_header(slices, magic=FAT_MAGIC):
    """The header of a universal file holding `slices`, (CPU type, bytes) pairs, in order, as <mach-o/fat.h> lays it out:
    big-endian, each entry's CPU type, subtype, offset, size, and alignment; 64-bit offsets and sizes, and a reserved
    word, for FAT_MAGIC_64. The slices themselves are left out: only the header is read."""
    wide = magic == FAT_MAGIC_64
    header = magic + len(slices).to_bytes(4, "big")
    offset = 16_384
    for cpu_type, size in slices:
        header += cpu_type.to_bytes(4, "big") + (0).to_bytes(4, "big")
        header += offset.to_bytes(8 if wide else 4, "big") + size.to_bytes(8 if wide else 4, "big")
        header += (14).to_bytes(4, "big") + (b"\0" * 4 if wide else b"")
        offset += size
    return header


class ArchitectureTests(unittest.TestCase):
    """executable_architectures reads a Mach-O file's header, and architectures_line names what it found."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.app_size = mac_size.load_ios_build().load_app_size()

    def file(self, data):
        """A file holding `data`, as a Path."""
        path = self.folder / "TextMouth"
        path.write_bytes(data)
        return path

    def test_a_thin_little_endian_file_is_its_one_architecture_with_the_whole_files_bytes(self):
        path = self.file(b"\xcf\xfa\xed\xfe" + ARM64.to_bytes(4, "little") + bytes(1_000))
        self.assertEqual(mac_size.executable_architectures(path), [("arm64", 1_008)])
        path = self.file(b"\xce\xfa\xed\xfe" + X86_64.to_bytes(4, "little"))
        self.assertEqual(mac_size.executable_architectures(path), [("x86_64", 8)])

    def test_a_thin_big_endian_file_reads_its_cpu_type_big_endian_and_names_an_unknown_one_by_number(self):
        path = self.file(b"\xfe\xed\xfa\xce" + (0x12).to_bytes(4, "big"))
        self.assertEqual(mac_size.executable_architectures(path), [("CPU type 0x00000012", 8)])

    def test_a_universal_file_gives_each_slice_in_its_order_with_the_slices_own_bytes(self):
        # exp/modules' Mac executable of December 5, 2026, which made the app 42.5 MB.
        path = self.file(fat_header([(X86_64, 22_474_576), (ARM64, 16_157_520)]))
        self.assertEqual(mac_size.executable_architectures(path), [("x86_64", 22_474_576), ("arm64", 16_157_520)])

    def test_a_64_bit_universal_file_reads_its_wider_entries(self):
        path = self.file(fat_header([(ARM64, 5_000_000_000), (X86_64, 7)], magic=FAT_MAGIC_64))
        self.assertEqual(mac_size.executable_architectures(path), [("arm64", 5_000_000_000), ("x86_64", 7)])

    def test_a_file_that_is_not_mach_o_is_refused(self):
        # A Java class file starts with 0xCAFEBABE too, and its version is far more than a count of architectures.
        for data in (b"\xca\xfe\xba\xbe\x00\x00\x00\x41" + bytes(4_000), b"#!/bin/sh\necho\n", b"\xcf\xfa\xed", b"",
                     FAT_MAGIC + bytes(4)):
            with self.subTest(data=data[:8]), self.assertRaisesRegex(ValueError, "^TextMouth is not a Mach-O file$"):
                mac_size.executable_architectures(self.file(data))

    def test_a_universal_header_cut_short_is_refused(self):
        path = self.file(fat_header([(X86_64, 10), (ARM64, 10)])[:-1])
        with self.assertRaisesRegex(ValueError, "^TextMouth's universal header is cut short$"):
            mac_size.executable_architectures(path)

    def test_the_magics_and_the_limit_are_app_sizes(self):
        self.assertEqual(set(mac_size.THIN_MACHO_BYTE_ORDERS), self.app_size.THIN_MACHO_MAGICS)
        self.assertIn(self.app_size.FAT_MACHO_MAGIC, mac_size.FAT_ENTRY_LAYOUTS)
        self.assertEqual(mac_size.MAX_FAT_ARCHITECTURES, self.app_size.MAX_FAT_ARCHITECTURES)

    def test_the_line_names_one_architecture(self):
        path = self.file(b"\xcf\xfa\xed\xfe" + ARM64.to_bytes(4, "little"))
        self.assertEqual(mac_size.architectures_line(path, self.app_size), "Size detail: the executable is for arm64 alone.")

    def test_the_line_names_each_slice_of_a_universal_file_with_its_size(self):
        path = self.file(fat_header([(ARM64, 16_157_520), (X86_64, 22_474_576), (0x12, 1_000)]))
        self.assertEqual(mac_size.architectures_line(path, self.app_size),
                         "Size detail: the executable is universal, a whole copy of the code for each of 3 architectures: "
                         "arm64 16.2 MB (16,157,520 bytes), x86_64 22.5 MB (22,474,576 bytes), CPU type 0x00000012 0.0 MB "
                         "(1,000 bytes); the link map, and so the executable's split below, covers arm64 alone.")

    def test_the_line_says_why_it_could_not_read_them_and_never_raises(self):
        line = mac_size.architectures_line(self.folder / "missing", self.app_size)
        self.assertTrue(line.startswith("Size detail: the executable's architectures could not be read: "), line)
        self.assertIn("No such file or directory", line)
        self.assertEqual(mac_size.architectures_line(self.file(b"text"), self.app_size),
                         "Size detail: the executable's architectures could not be read: TextMouth is not a Mach-O file.")


class BuildCase(unittest.TestCase):
    """A temporary folder stands for the repository (mac_size.ROOT), with the output folder in it."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.out = self.root / "build" / "remote-size"
        self.out.mkdir(parents=True)
        root = mock.patch.object(mac_size, "ROOT", self.root)
        root.start()
        self.addCleanup(root.stop)

    def builds(self, script, *arguments):
        """Makes mac_size's build `script`, run by this Python with `arguments`, until the test ends."""
        command = mock.patch.object(mac_size, "build_command", return_value=[sys.executable, "-I", "-c", script, *arguments])
        command.start()
        self.addCleanup(command.stop)

    def measured(self, limit_minutes=5):
        """mac_size.measured_lines in the output folder, its printing kept out of the test's output."""
        with contextlib.redirect_stdout(io.StringIO()):
            return mac_size.measured_lines(self.out, limit_minutes)


class MeasuredLinesTests(BuildCase):
    """The build, and the lines of mac-size-summary.txt it gives: the measurement's, or one "not measured" line."""

    def test_a_built_app_is_measured_by_app_size_with_its_link_map_and_labeled_mac_app(self):
        self.builds(BUILDS_THE_APP, str(mac_size.APP), str(mac_size.LINK_MAP), LINK_MAP_TEXT)
        ios_build = mac_size.load_ios_build()
        app_size = ios_build.load_app_size()
        # The measuring is app-size.py's: the test watches what it is given, and builds the expected lines with it.
        with mock.patch.object(mac_size, "load_ios_build", return_value=ios_build), \
                mock.patch.object(ios_build, "load_app_size", return_value=app_size), \
                mock.patch.object(app_size, "measure_app", wraps=app_size.measure_app) as measure:
            lines = self.measured()
        app, link_map = self.root / mac_size.APP, self.root / mac_size.LINK_MAP
        measure.assert_called_once_with(app, link_map=link_map)
        expected = app_size.summary_lines(app_size.measure_app(app, link_map=link_map), label="Mac app", profile="full")
        # The executable's architectures come first among the details (ArchitectureTests reads them).
        expected.insert(1, "Size detail: the executable is for arm64 alone.")
        self.assertEqual(lines[:-1], expected)
        self.assertTrue(lines[0].startswith("Size: Mac app (full build): "), lines[0])
        self.assertIn("in 2 files, within the 30 MB limit.", lines[0])
        self.assertRegex(lines[-1], r"^Size detail: the Mac app's build and the measuring took \d+\.\d minutes\.$")
        self.assertIn("==> Building TextMouth (Release)...", (self.out / mac_size.BUILD_LOG_FILE).read_text())

    def test_a_universal_executable_is_named_with_each_slice_first_among_the_details(self):
        universal = fat_header([(X86_64, 22_474_576), (ARM64, 16_157_520)])
        self.builds(BUILDS_THE_APP, str(mac_size.APP), str(mac_size.LINK_MAP), LINK_MAP_TEXT, universal.hex())
        lines = self.measured()
        self.assertTrue(lines[0].startswith("Size: Mac app (full build): "), lines[0])
        self.assertEqual(lines[1], "Size detail: the executable is universal, a whole copy of the code for each of 2 "
                                   "architectures: x86_64 22.5 MB (22,474,576 bytes), arm64 16.2 MB (16,157,520 bytes); "
                                   "the link map, and so the executable's split below, covers arm64 alone.")

    def test_an_app_built_without_a_link_map_is_measured_and_the_lines_say_why_it_is_not_split(self):
        self.builds(BUILDS_THE_APP, str(mac_size.APP), "", "")
        lines = self.measured()
        self.assertTrue(lines[0].startswith("Size: Mac app (full build): "), lines[0])
        self.assertIn(f"Size detail: the build wrote no link map at {mac_size.LINK_MAP}, so the executable is not split "
                      f"by library.", lines)
        self.assertFalse(any("by library (" in line for line in lines), lines)

    def test_a_failed_build_gives_one_not_measured_line_with_its_first_error_and_logs_them_all(self):
        failing = (f"import sys\nfor _ in range(2):\n    print({str(self.root)!r} + '/TextMouth/App.swift:3:7: error: "
                   f"cannot find x in scope')\nprint('error: the second')\nsys.exit(2)\n")
        self.builds(failing)
        self.assertEqual(self.measured(), [
            "Size: not measured: the Mac app's build failed (make status 2, 2 errors: TextMouth/App.swift:3:7: error: "
            "cannot find x in scope)."])
        log = (self.out / mac_size.LOG_FILE).read_text()
        self.assertIn("===== the Mac app's build: its errors (2) =====\nTextMouth/App.swift:3:7: error: cannot find x in "
                      "scope\nerror: the second\n", log)
        self.assertIn("===== the Mac app's build: its last 200 lines =====", log)

    def test_a_build_that_ends_well_without_the_app_is_not_measured(self):
        self.builds("print('nothing made')")
        self.assertEqual(self.measured(), [f"Size: not measured: the Mac app's build made no {mac_size.APP}."])

    def test_a_build_past_its_limit_is_stopped_whole_and_not_measured(self):
        ready, pid_file = self.root / "ready", self.root / "child.pid"
        self.builds(OUTLIVES_ITS_LIMIT, str(ready), str(pid_file))
        with mock.patch.object(mac_size, "KILL_GRACE_SECONDS", 1):
            lines = self.measured(limit_minutes=0.05)
        self.assertEqual(lines, ["Size: not measured: the Mac app's build was stopped after 0.05 minutes."])
        self.assertTrue(pid_file.exists(), "the child said it ignored SIGTERM before the limit: 3 seconds")
        self.assertTrue(gone(int(pid_file.read_text())), "a child that ignores SIGTERM must end with the group")

    def test_a_measuring_that_fails_gives_a_not_measured_line(self):
        self.builds(BUILDS_THE_APP, str(mac_size.APP), "", "")
        ios_build = mac_size.load_ios_build()
        app_size = ios_build.load_app_size()
        with mock.patch.object(mac_size, "load_ios_build", return_value=ios_build), \
                mock.patch.object(ios_build, "load_app_size", return_value=app_size), \
                mock.patch.object(app_size, "measure_app", side_effect=OSError("unreadable")):
            lines = self.measured()
        self.assertEqual(lines, ["Size: not measured: measuring the built Mac app failed: unreadable."])

    def test_the_builds_executable_link_map_and_xcodebuild_log_are_kept_for_the_size_jobs_upload(self):
        self.builds(BUILDS_THE_APP, str(mac_size.APP), str(mac_size.LINK_MAP), LINK_MAP_TEXT)
        # The Makefile's build rule writes xcodebuild's log; the stand-in build prints make's own lines alone.
        log = self.root / mac_size.XCODEBUILD_LOG
        log.write_text("Ld TextMouth normal (in target 'TextMouth' from project 'TextMouth')\n")
        self.assertTrue(self.measured()[0].startswith("Size: Mac app (full build): "), "measured as before")
        kept = self.out / mac_size.FILES_FOLDER
        self.assertEqual(sorted(path.name for path in kept.iterdir()),
                         sorted([mac_size.APP_NAME, mac_size.LINK_MAP.name, mac_size.XCODEBUILD_LOG.name]))
        self.assertEqual((kept / mac_size.APP_NAME).read_bytes(), (self.root / mac_size.EXECUTABLE).read_bytes())
        self.assertEqual((kept / mac_size.LINK_MAP.name).read_text(), LINK_MAP_TEXT)
        self.assertEqual((kept / mac_size.XCODEBUILD_LOG.name).read_text(), log.read_text())

    def test_a_failed_build_keeps_xcodebuilds_log_alone(self):
        self.builds("import sys; print('error: the link failed'); sys.exit(2)")
        (self.root / mac_size.XCODEBUILD_LOG).write_text("error: the link failed\n")
        self.assertTrue(self.measured()[0].startswith("Size: not measured: the Mac app's build failed"))
        self.assertEqual([path.name for path in (self.out / mac_size.FILES_FOLDER).iterdir()],
                         [mac_size.XCODEBUILD_LOG.name])


class MainTests(BuildCase):
    """The script's command line: it runs on a runner only, and exits 0 whenever it wrote its summary."""

    def run_main(self, *argv, on_runner="true"):
        """(exit status, standard output, standard error) of mac_size.main(argv), with GITHUB_ACTIONS=`on_runner`."""
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": on_runner}), contextlib.redirect_stdout(out), \
                contextlib.redirect_stderr(err):
            status = mac_size.main(list(argv))
        return status, out.getvalue(), err.getvalue()

    def test_off_a_runner_it_builds_nothing_and_exits_2(self):
        with mock.patch.object(mac_size, "run_build", side_effect=AssertionError("built off a runner")):
            for value in ("", "false"):
                with self.subTest(GITHUB_ACTIONS=value):
                    status, _, err = self.run_main(on_runner=value)
                    self.assertEqual(status, 2)
                    self.assertIn("only on a GitHub Actions runner", err)
        self.assertFalse((self.out / mac_size.SUMMARY_FILE).exists())

    def test_a_failed_build_still_writes_the_summary_prints_it_and_exits_0(self):
        self.builds("import sys; print('error: no space left'); sys.exit(1)")
        status, printed, _ = self.run_main()
        self.assertEqual(status, 0)
        line = "Size: not measured: the Mac app's build failed (make status 1, 1 errors: error: no space left).\n"
        self.assertEqual((self.out / mac_size.SUMMARY_FILE).read_text(), line)
        self.assertTrue(printed.endswith(line), printed)

    def test_the_summary_says_why_there_is_no_size_while_the_build_runs(self):
        # What the upload finds if the step's own limit stops the script before it writes its result.
        self.builds("print(open('build/remote-size/mac-size-summary.txt').read())")
        status, _, _ = self.run_main("--out", "build/remote-size")
        self.assertEqual(status, 0)
        self.assertIn(merge_ios_shards.size_not_measured(mac_size.UNFINISHED),
                      (self.out / mac_size.BUILD_LOG_FILE).read_text())

    def test_the_output_folder_is_made_when_missing(self):
        self.builds("print('nothing made')")
        status, _, _ = self.run_main("--out", "build/elsewhere")
        self.assertEqual(status, 0)
        self.assertTrue((self.root / "build" / "elsewhere" / mac_size.SUMMARY_FILE).is_file())


class JoinTests(unittest.TestCase):
    """join: the size job's Mac lines pass into the joined result, or one "not measured" line says none came."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.size, self.out = Path(folder.name) / "size", Path(folder.name) / "out"

    def test_the_size_jobs_lines_and_log_are_passed_on(self):
        self.size.mkdir()
        lines = ["Size: Mac app: 19.4 MB (19,422,458 bytes) in 812 files, within the 30 MB limit.",
                 "Size detail: 9.9 MB (9,900,000 bytes)  Contents/MacOS/TextMouth"]
        (self.size / mac_size.SUMMARY_FILE).write_text("\n".join(["a stray line", *lines]) + "\n")
        (self.size / mac_size.LOG_FILE).write_text("the build's last lines\n")
        self.assertEqual(mac_size.join(self.size, self.out), lines)
        self.assertEqual((self.out / mac_size.SUMMARY_FILE).read_text(), "".join(line + "\n" for line in lines))
        self.assertEqual((self.out / mac_size.LOG_FILE).read_text(), "the build's last lines\n")

    def test_a_job_that_uploaded_nothing_gives_one_not_measured_line(self):
        expected = [merge_ios_shards.size_not_measured("the size job reported nothing for the Mac app (it failed before "
                                                       "the Mac app's build, or was cancelled)")]
        self.assertEqual(mac_size.join(self.size, self.out), expected)
        self.assertEqual((self.out / mac_size.SUMMARY_FILE).read_text(), expected[0] + "\n")
        self.assertFalse((self.out / mac_size.LOG_FILE).exists())

    def test_the_join_leaves_the_iphones_files_alone(self):
        self.out.mkdir()
        (self.out / "ios-summary.txt").write_text("iPhone build: PASSED\n")
        mac_size.join(self.size, self.out)
        self.assertEqual((self.out / "ios-summary.txt").read_text(), "iPhone build: PASSED\n")


if __name__ == "__main__":
    unittest.main()
