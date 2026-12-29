"""Tests of Scripts/size_settings.py: the Release size settings every Release build passes, defined once.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

They pin what the study of November 23, 2026 recommended (and left out), the shell-quoted form the Makefile
reads, the flag the goldens' build leaves out, the profiles (full, light, and auto: full on GitHub Actions and
light on a Mac), and that the iPhone build and the Makefile both use this list. One test builds a small program with
the settings and runs it: the optimizer's step that they leave out let a change to a copy reach the original (B374).
"""
import contextlib
import importlib.util
import io
import os
import re
import shlex
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import AGENTS  # noqa: F401  (sets sys.path as the other script tests do)

# size_settings.py and app-size.py are in Scripts and Scripts/ios, beside Scripts/agents.
SCRIPTS = AGENTS.parent


def load(name, path):
    """The module at `path`, loaded under `name`."""
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


size_settings = load("size_settings", SCRIPTS / "size_settings.py")
FULL, LIGHT, AUTO = size_settings.FULL, size_settings.LIGHT, size_settings.AUTO


def run(argv):
    """(exit status, standard output, standard error) of size_settings.main(argv)."""
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        status = size_settings.main(argv)
    return status, out.getvalue(), err.getvalue()


@contextlib.contextmanager
def on_github(yes):
    """The process's environment as on GitHub Actions (GITHUB_ACTIONS=true) when `yes`, else as on a Mac."""
    with mock.patch.dict(os.environ):
        if yes:
            os.environ["GITHUB_ACTIONS"] = "true"
        else:
            os.environ.pop("GITHUB_ACTIONS", None)
        yield


def swift_words(found, module):
    """The words that the settings `found` pass the compiler of `module`. As Xcode does, it replaces each $(NAME) and
    $(NAME:default=VALUE) by the setting of that name, the innermost first; one that nothing sets stands for nothing."""
    values = dict(item.split("=", 1) for item in found)
    values["PRODUCT_MODULE_NAME"] = module
    text, count = values["OTHER_SWIFT_FLAGS"], 1
    while count:
        text, count = re.subn(r"\$\((\w+)(?::default=([^()]*))?\)", lambda macro: values.get(macro[1]) or macro[2] or "", text)
    return shlex.split(text)


class OptimizerTests(unittest.TestCase):
    """What Swift's optimizer makes of a copy that is changed inside a closure, in a program built as the apps are."""

    # The ways to change a copy, which the apps' own tests use too, and a program that says which went wrong.
    WAYS = SCRIPTS.parent / "TextMouthModuleTests" / "CopyInClosureWays.swift"
    MAIN = """let wrong = await CopyInClosureWays.wrong(with: CommandLine.arguments.count)
print(wrong.isEmpty ? "right" : "wrong: " + wrong.joined(separator: ", "))
"""

    def said(self, profile, module, without=()):
        """What the program prints, built with the Swift flags that `profile` has for `module`, less those named in `without`."""
        flags = swift_words(size_settings.settings(without, profile), module)
        with tempfile.TemporaryDirectory() as folder:
            main, program = Path(folder) / "main.swift", Path(folder) / "ways"
            main.write_text(self.MAIN, encoding="utf-8")
            command = ["xcrun", "swiftc", "-swift-version", "6", "-Osize", "-whole-module-optimization",
                       *flags, str(self.WAYS), str(main), "-o", str(program)]
            built = subprocess.run(command, capture_output=True, text=True, cwd=folder)
            self.assertEqual(built.returncode, 0, built.stderr)
            return subprocess.run([str(program)], capture_output=True, text=True, check=True).stdout.strip()

    @unittest.skipUnless(shutil.which("xcrun"), "needs Xcode's Swift compiler")
    def test_a_copy_changed_in_a_closure_leaves_the_original_as_it_was(self):
        for profile in (FULL, LIGHT):
            for module in ("TextMouth", "TextMouthParsers"):
                self.assertEqual(self.said(profile, module), "right", (profile, module))
        if self.said(FULL, "TextMouth", without=size_settings.LEFT_OUT_STEPS) == "right":
            self.skipTest("this Xcode's optimizer is right by itself: LEFT_OUT_STEPS may no longer be needed (B374)")


class SizeSettingsTests(unittest.TestCase):
    def test_the_recommended_set_and_nothing_the_study_rejected(self):
        found = size_settings.settings(profile=FULL)
        self.assertEqual(found[:3], ["SWIFT_LTO=YES", "LLVM_LTO=YES", "GCC_OPTIMIZATION_LEVEL=z"])
        flags = found[3]
        self.assertTrue(flags.startswith("OTHER_SWIFT_FLAGS=$(inherited) "))
        self.assertIn("-Xfrontend -conditional-runtime-records", flags)
        self.assertIn("-Xfrontend -internalize-at-link", flags)
        # Saved nothing in the study, and "none" was left for a person to check in the app.
        for rejected in ("-enable-llvm-vfe", "-enable-llvm-wme", "=none"):
            self.assertNotIn(rejected, " ".join(found))

    def test_reflection_metadata_keeps_its_names(self):
        # The debug log prints errors and enum cases through reflection; without-names would show only the type.
        for profile in (FULL, LIGHT):
            self.assertFalse(any("REFLECTION" in item for item in size_settings.settings(profile=profile)), profile)

    def test_the_makefile_form_is_shell_quoted_words(self):
        # One word per setting, the spaces of a value kept inside its word.
        for profile in (FULL, LIGHT):
            found = size_settings.settings(profile=profile)
            self.assertEqual(shlex.split(" ".join(shlex.quote(item) for item in found)), found, profile)

    def test_the_goldens_leave_out_internalize_at_link_alone(self):
        found = size_settings.settings(without=size_settings.LEFT_OUT_FOR_TESTS, profile=FULL)
        whole = size_settings.settings(profile=FULL)
        self.assertNotEqual(found, whole)
        self.assertEqual(found, [each.replace(" -Xfrontend -internalize-at-link", "") for each in whole])

    def test_the_goldens_command_has_every_setting_of_its_profile_but_that_flag(self):
        # The script's own dry run, which prints the command and builds nothing. A test bundle cannot link against an
        # app built with the flag, in the light profile (a Mac) as in the full one (GitHub).
        script = SCRIPTS / "test" / "release-goldens.sh"
        for github in (False, True):
            with on_github(github):
                printed = subprocess.run([str(script), "--dry-run", "--no-slot"], capture_output=True, text=True,
                                         check=True).stdout
                status, testable, error = run(["--testable"])
                self.assertEqual((status, error), (0, ""))
                expected = size_settings.settings(without=(*size_settings.LEFT_OUT_FOR_TESTS, "SWIFT_LTO", "LLVM_LTO"))
                whole = size_settings.settings()
            command = shlex.split(printed)
            self.assertIn("test", command, github)
            for setting in expected:
                self.assertIn(setting, command, github)
            self.assertNotIn("internalize", printed, github)
            self.assertIn("internalize", " ".join(whole), "or this test says nothing")
            # A candidate and the golden tests must use the same testable Release settings.
            flags = testable.splitlines()
            self.assertEqual(flags[:2], ["-configuration", "Release"])
            self.assertEqual(command[command.index("-configuration"):][:len(flags)], flags)
            for flag in [*expected, "SWIFT_OPTIMIZATION_LEVEL=-Osize", "ENABLE_TESTABILITY=YES", "LD_EXPORT_SYMBOLS=YES",
                         "DEAD_CODE_STRIPPING=NO", "DEPLOYMENT_POSTPROCESSING=NO", "STRIP_INSTALLED_PRODUCT=NO",
                         "CLANG_COVERAGE_MAPPING=NO"]:
                self.assertIn(flag, flags)

    def test_only_the_app_under_test_is_optimized_at_link_time(self):
        # A test bundle's own link took over 27 GB and two hours on GitHub (TL22). A light build has no such link at all.
        full = size_settings.testable(FULL)
        for name in ("SWIFT_LTO", "LLVM_LTO"):
            self.assertIn(f"{name}={size_settings.LTO_BUT_IN_TESTS}", full)
            self.assertNotIn(f"{name}=YES", full)
        self.assertEqual(full.count(size_settings.NO_LTO_IN_TESTS), 1)
        # The setting that a test bundle's target asks for, and the app's doesn't.
        asked = size_settings.LTO_BUT_IN_TESTS.replace("$(WRAPPER_EXTENSION)", "xctest")
        self.assertIn(size_settings.NO_LTO_IN_TESTS.partition("=")[0] + ":default=YES", asked)
        self.assertNotIn("LTO", " ".join(size_settings.testable(size_settings.LIGHT)))

    def test_the_packaging_commands_build_the_app_without_a_test_bundle(self):
        # The iPhone's two builds and the Makefile's rule pass every setting of the profile, -internalize-at-link too.
        app_size = load("app_size", SCRIPTS / "ios" / "app-size.py")
        install = load("install_on_device", SCRIPTS / "ios" / "install-on-device.py")
        makefile = (SCRIPTS.parent / "Makefile").read_text()
        # The build rule's command, the only one of the Makefile's that passes the settings.
        rule = makefile.partition("\nbuild: generate\n")[2].partition("xcodebuild ")[2].partition(" > ")[0].split()
        self.assertIn("$(SIZE_SETTINGS)", rule)
        self.assertEqual(makefile.count("$(SIZE_SETTINGS)"), 1)
        for words in (app_size.build_command("/tmp/derived")[1:],
                      install.xcodebuild_command("/repo", "/tmp/derived", "TEAM", "UDID", LIGHT)[1:], rule):
            self.assertIn("build", words)
            self.assertTrue({"test", "build-for-testing", "test-without-building"}.isdisjoint(words), words)
        # A scheme's build makes only the targets its BuildAction names: the app, and no test bundle.
        for scheme in ("TextMouth", "TextMouthiOS"):
            path = SCRIPTS.parent / "TextMouth.xcodeproj" / "xcshareddata" / "xcschemes" / f"{scheme}.xcscheme"
            action = path.read_text().partition("<BuildAction")[2].partition("</BuildAction>")[0]
            self.assertEqual(re.findall(r'BlueprintName = "(\w+)"', action), [scheme])

    def test_leaving_out_every_flag_and_step_leaves_no_other_swift_flags(self):
        named = (*size_settings.FRONTEND_FLAGS, *size_settings.LEFT_OUT_STEPS, *size_settings.LLVM_OPTIONS,
                 *size_settings.LEFT_OUT_FOR_SIZE)
        self.assertFalse(any("SWIFT_FLAGS" in item or "TEXTMOUTH" in item for item in size_settings.settings(without=named, profile=FULL)))
        self.assertIsNone(size_settings.swift_flags((), (), (), ()))
        self.assertTrue(set(named) <= size_settings.known_names(), "each can be named on the command line")

    def test_every_release_build_and_its_tests_leave_the_optimizers_step_out(self):
        for profile in (FULL, LIGHT):
            for found in (size_settings.settings(profile=profile), size_settings.testable(profile)):
                flags, = (item for item in found if item.startswith("OTHER_SWIFT_FLAGS="))
                self.assertIn("-Xllvm -sil-disable-pass=compute-escape-effects", flags, profile)

    def test_every_release_build_and_its_tests_ask_llvm_for_its_options_once(self):
        # LLVM refuses an option that it is given twice, and the build then fails.
        self.assertIn("-enable-linkonceodr-outlining", size_settings.LLVM_OPTIONS)
        for option in size_settings.LLVM_OPTIONS:
            for profile in (FULL, LIGHT):
                for found in (size_settings.settings(profile=profile), size_settings.testable(profile)):
                    flags, = (item for item in found if item.startswith("OTHER_SWIFT_FLAGS="))
                    self.assertEqual(flags.split().count(option), 1, profile)
                    self.assertIn(f"-Xllvm {option}", flags, profile)
                self.assertNotIn(option, " ".join(size_settings.settings(without=(option,), profile=profile)), profile)

    def test_every_module_but_the_apps_own_goes_without_the_step_that_copies_functions_for_closures(self):
        step = "-sil-disable-pass=closure-specialization"
        for profile in (FULL, LIGHT):
            for found in (size_settings.settings(profile=profile), size_settings.testable(profile)[2:]):
                for library in ("TextMouthBase", "TextMouthParsers", "SwiftSoup", "ZIPFoundation"):
                    words = swift_words(found, library)
                    self.assertEqual(words.count(step), 1, (profile, library))
                    self.assertEqual(words[words.index(step) - 1], "-Xllvm", (profile, library))
                app = swift_words(found, "TextMouth")
                self.assertNotIn(step, app, profile)
                # What every module gets reaches the app's own too, and nothing of the choice itself is left in the words.
                self.assertIn("-sil-disable-pass=compute-escape-effects", app, profile)
                self.assertFalse([word for word in app if "$" in word or "TEXTMOUTH" in word], profile)
            self.assertNotIn(step, " ".join(size_settings.settings(without=("closure-specialization",), profile=profile)), profile)

    def test_every_release_build_asks_the_linker_for_small_message_stubs(self):
        option = "OTHER_LDFLAGS=$(inherited) -Xlinker -objc_stubs_small"
        for profile in (FULL, LIGHT):
            self.assertIn(option, size_settings.settings(profile=profile), profile)
            self.assertIn(option, size_settings.testable(profile), profile)
            for name in ("-objc_stubs_small", "OTHER_LDFLAGS"):
                self.assertNotIn("LDFLAGS", " ".join(size_settings.settings(without=(name,), profile=profile)), (profile, name))

    def test_auto_is_full_on_github_actions_and_light_anywhere_else(self):
        self.assertEqual(size_settings.resolved(AUTO, {"GITHUB_ACTIONS": "true"}), FULL)
        for environ in ({}, {"GITHUB_ACTIONS": "false"}, {"GITHUB_ACTIONS": ""}, {"CI": "true"}):
            self.assertEqual(size_settings.resolved(AUTO, environ), LIGHT, environ)
        # A profile named outright is that profile, wherever the build runs.
        for environ in ({}, {"GITHUB_ACTIONS": "true"}):
            self.assertEqual(size_settings.resolved(FULL, environ), FULL, environ)
            self.assertEqual(size_settings.resolved(LIGHT, environ), LIGHT, environ)

    def test_a_light_build_keeps_only_what_costs_no_memory_at_link_time(self):
        # Full link-time optimization's link takes several GB, so no setting of it may reach a light build.
        found = size_settings.settings(profile=LIGHT)
        self.assertEqual(found[0], "GCC_OPTIMIZATION_LEVEL=z")
        self.assertEqual([item.partition("=")[0] for item in found],
                         ["GCC_OPTIMIZATION_LEVEL", "OTHER_SWIFT_FLAGS", "TEXTMOUTH_SIZE_STEPS_NO", "TEXTMOUTH_WITH_EVERY_STEP_TextMouth",
                          "OTHER_LDFLAGS"])
        self.assertNotIn("LTO", " ".join(found))
        self.assertEqual(size_settings.settings(profile=AUTO, environ={}), found)
        self.assertEqual(size_settings.settings(profile=AUTO, environ={"GITHUB_ACTIONS": "true"}),
                         size_settings.settings(profile=FULL))

    def test_a_light_build_generates_each_modules_code_as_one_unit(self):
        flag = "-enable-single-module-llvm-emission"
        self.assertIn(f"-Xfrontend {flag}", size_settings.settings(profile=LIGHT)[1])
        # A full build's link joins the units anyway, and a build may leave the flag out by its name.
        self.assertNotIn(flag, " ".join(size_settings.settings(profile=FULL)))
        self.assertNotIn(flag, " ".join(size_settings.settings(without=(flag,), profile=LIGHT)))
        self.assertIn(flag, size_settings.known_names())

    def test_a_light_build_takes_the_full_builds_flags_too_and_each_can_be_left_out_alone(self):
        light = size_settings.LIGHT_FLAGS
        self.assertEqual(light, ("-enable-single-module-llvm-emission", *size_settings.FRONTEND_FLAGS))
        for flag in light:
            self.assertIn(f"-Xfrontend {flag}", size_settings.settings(profile=LIGHT)[1])
            left = size_settings.settings(without=(flag,), profile=LIGHT)[1]
            self.assertEqual([each for each in light if each not in left], [flag])

    def test_swift_builds_own_setting_is_not_mistaken_for_it(self):
        # SWIFT_USE_PARALLEL_WHOLE_MODULE_OPTIMIZATION=NO only passes -num-threads 1, which still makes one object for
        # each file: measured with Xcode 27.2, it changes no size.
        for profile in (FULL, LIGHT):
            self.assertNotIn("PARALLEL_WHOLE_MODULE", " ".join(size_settings.settings(profile=profile)), profile)

    def test_an_unknown_profile_is_refused(self):
        with self.assertRaises(size_settings.UsageError):
            size_settings.resolved("fulll", {})
        for argv in (["--profile", "fulll"], ["--profile=Full"], ["--profile"], ["--profile="], ["--which", "extra"]):
            status, out, err = run(argv)
            self.assertEqual((status, out), (2, ""), argv)
            self.assertIn("usage: size_settings.py", err, argv)

    def test_which_prints_the_profile_the_build_would_take(self):
        with on_github(False):
            self.assertEqual(run(["--which"]), (0, "light\n", ""))
            self.assertEqual(run(["--profile", "full", "--which"]), (0, "full\n", ""))
        with on_github(True):
            self.assertEqual(run(["--which"]), (0, "full\n", ""))
            self.assertEqual(run(["--profile=light", "--which"]), (0, "light\n", ""))

    def test_no_argument_prints_the_makefile_form(self):
        for github in (False, True):
            with on_github(github):
                expected = " ".join(shlex.quote(item) for item in size_settings.settings()) + "\n"
                self.assertEqual(run([]), (0, expected, ""), github)

    def test_help_prints_the_usage_and_no_settings(self):
        for argv in (["--help"], ["-h"], ["--list", "--help"]):
            status, out, err = run(argv)
            self.assertEqual((status, err), (0, ""), argv)
            self.assertIn("usage: size_settings.py", out, argv)
            self.assertNotIn("SWIFT_LTO=YES", out, argv)

    def test_without_takes_its_value_after_a_space_or_an_equals_sign(self):
        # The goldens' build passes the flag as the next argument; the equals form was ignored before.
        expected = "\n".join(size_settings.settings(without=size_settings.LEFT_OUT_FOR_TESTS, profile=FULL)) + "\n"
        for argv in (
            ["--profile", "full", "--list", "--without", "-internalize-at-link"],
            ["--profile=full", "--list", "--without=-internalize-at-link"],
            ["--without=-internalize-at-link", "--list", "--profile", "full"],
        ):
            self.assertEqual(run(argv), (0, expected, ""), argv)
        # Several names, in one value or in two.
        both = "\n".join(size_settings.settings(without=("SWIFT_LTO", "-internalize-at-link"), profile=FULL)) + "\n"
        self.assertEqual(run(["--profile", "full", "--list", "--without", "SWIFT_LTO,-internalize-at-link"]),
                         (0, both, ""))
        self.assertEqual(run(["--profile", "full", "--list", "--without=SWIFT_LTO", "--without",
                              "-internalize-at-link"]), (0, both, ""))

    def test_a_command_line_it_does_not_know_is_refused(self):
        # A misspelled name used to leave its setting in without a word: the goldens' build could then not link.
        for argv in (
            ["--without", "-internalise-at-link"],
            ["--list", "--without=SWIFT_LTO,LTO"],
            ["--without"],
            ["--without="],
            ["--without", ","],
            ["--lst"],
            ["extra"],
        ):
            status, out, err = run(argv)
            self.assertEqual((status, out), (2, ""), argv)
            self.assertIn("usage: size_settings.py", err, argv)
        status, _, err = run(["--without", "-internalise-at-link,SWIFT_LTO"])
        self.assertIn("names no setting or flag: -internalise-at-link", err)
        self.assertNotIn("SWIFT_LTO\n", err.split("usage:")[0])

    def test_the_iphone_build_passes_the_same_settings(self):
        # The iPhone's size build takes the profile "auto", as the Makefile's development builds do.
        app_size = load("app_size", SCRIPTS / "ios" / "app-size.py")
        for github in (False, True):
            with on_github(github):
                command = app_size.build_command("/tmp/derived")
                for item in size_settings.settings():
                    self.assertIn(item, command, github)
                self.assertEqual("SWIFT_LTO=YES" in command, github)

    def test_app_size_build_names_the_profile_on_every_size_line(self):
        """TL90. The three headlines must describe the flags Xcode got, even with the default overridden."""
        app_size = load("app_size", SCRIPTS / "ios" / "app-size.py")
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as folder:
            derived = Path(folder)
            products = derived / "Build" / "Products" / app_size.PRODUCTS_FOLDER
            products.mkdir(parents=True)
            app_size.make_sample_bundle(products)
            for github, arguments, expected_profile in (
                (False, [], LIGHT), (True, [], FULL),
                (False, ["--profile", FULL], FULL), (True, ["--profile", LIGHT], LIGHT),
            ):
                with on_github(github), mock.patch.object(app_size.subprocess, "Popen") as build:
                    build.return_value.wait.return_value = 0
                    out = io.StringIO()
                    with contextlib.redirect_stdout(out):
                        status = app_size.main(["build", "--derived-data", str(derived), "--summary", *arguments])
                    self.assertEqual(status, 0, expected_profile)
                    build.assert_called_once()
                    # Compare the real launch arguments with the profile's settings independently of build_command.
                    command, = build.call_args.args
                    for setting in size_settings.settings(profile=expected_profile):
                        self.assertIn(setting, command)
                    self.assertEqual("SWIFT_LTO=YES" in command, expected_profile == FULL)
                    headlines = [line for line in out.getvalue().splitlines() if line.startswith(app_size.SUMMARY_PREFIX)]
                    self.assertEqual(len(headlines), 3, headlines)
                    self.assertTrue(headlines[0].startswith(f"Size: iPhone app ({expected_profile} build): "), headlines[0])
                    self.assertTrue(headlines[1].startswith(f"Size: iPhone app ({expected_profile} build) IPA: "), headlines[1])
                    self.assertTrue(
                        headlines[2].startswith(f"Size: iPhone app ({expected_profile} build) App Store download, estimated"),
                        headlines[2],
                    )

    def test_the_makefile_passes_them_to_the_build_rule_for_release_only(self):
        makefile = (SCRIPTS.parent / "Makefile").read_text()
        self.assertIn("SIZE_PROFILE = auto", makefile)
        self.assertIn(
            '$(if $(filter Release,$(CONFIG)),$(or $(shell python3 -I -B Scripts/size_settings.py --profile '
            '"$(SIZE_PROFILE)"),$(error ', makefile)
        self.assertIn("$(SIZE_SETTINGS)", makefile)

    def test_install_and_release_build_the_app_that_ships_with_every_setting(self):
        makefile = (SCRIPTS.parent / "Makefile").read_text()
        for target in ("install", "release"):
            self.assertIn(f"{target}: SIZE_PROFILE = full", makefile)
            self.assertIn(f"{target}: full-build-note build", makefile)


if __name__ == "__main__":
    unittest.main()
