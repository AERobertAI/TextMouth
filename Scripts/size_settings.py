#!/usr/bin/env python3
"""size_settings.py: the compiler and linker settings that make a Release build smaller, defined once.

Both the Makefile's build rule (the Mac app) and Scripts/ios/app-size.py (the iPhone app's Release build) pass
these on xcodebuild's command line, so that they reach every target and every Swift package alike: project.yml
cannot set a package's build settings. Debug keeps its own settings. Release tests take the arguments of testable().

Measured by the study of November 23, 2026 (research/SWIFT-SIZE-FLAGS-2026-11-23.md), one unsigned Release build
with all of them against the baseline of -Osize alone: the Mac app 22,295,720 to 18,125,080 bytes, the iPhone
app 17,171,842 to 13,834,194.

A build takes them by its profile (PROFILES, below): "full" takes every setting; "light" leaves out link-time
optimization, and generates each module's code as one unit instead (LIGHT_FLAGS); "auto", the default, is full on
GitHub Actions and light anywhere else. Full link-time optimization's last step, the link, takes several GB of
memory (11.6 GB for the Mac app on GitHub's runner on December 23, 2026), which can freeze a Mac with 8 GB, so the
Makefile builds full only for `make install` and `make release`, the app that ships. A light build has no such link,
but its compiler takes much memory too: see LIGHT_FLAGS.

Usage (Python 3 standard library only):
    python3 -I -B Scripts/size_settings.py          # the settings as shell-quoted words, for the Makefile
    python3 -I -B Scripts/size_settings.py --list   # one NAME=VALUE per line
    python3 -I -B Scripts/size_settings.py --without NAME[,NAME]   # leave settings out
    python3 -I -B Scripts/size_settings.py --profile full|light|auto   # the profile (default auto)
    python3 -I -B Scripts/size_settings.py --which  # the profile the build would take: full or light
    python3 -I -B Scripts/size_settings.py --testable  # one argument per line for testing a Release build
    python3 -I -B Scripts/size_settings.py --help   # the usage
A name --without does not know, a profile --profile does not know, or any other argument, is refused with exit
status 2.
"""
import os
import shlex
import sys

# Each entry: (name, value, what it does and what it saved). Order is the order passed to xcodebuild.
# Reflection metadata is left at its default, with names (see the note below SETTINGS).
# The savings are the study's, in bytes on the Mac app and the iPhone app, measured on top of the others.
SETTINGS = (
    # Full link-time optimization of the Swift code, packages included: the optimizer sees the whole program at
    # link time and drops what nothing reaches. Alone it saved 3,852,848 bytes on the Mac and 2,827,168 on the
    # iPhone, the largest single saving; it makes the link longer and the optimizer's output only testable in
    # Release (Scripts/test/release-goldens.sh).
    ("SWIFT_LTO", "YES"),
    # The same for the C code (LAME, liblouis, the braille helper): 67,072 bytes on the Mac with the next setting.
    ("LLVM_LTO", "YES"),
    # -Oz for the C code, the smallest: LAME and liblouis run a little slower, which no one hears.
    ("GCC_OPTIMIZATION_LEVEL", "z"),
    # The experimental compiler flags, in FRONTEND_FLAGS below, are joined into this one setting.
)

# NOT adopted: SWIFT_REFLECTION_METADATA_LEVEL=without-names (the study's 132,096 bytes alone on the Mac). It drops the names of enum cases and stored properties, so `"\(error)"` and
# `String(describing:)` then show only a type's name: 28 debug-log lines print an error or a case that way, and the
# user's problem reports depend on those lines. Every future error enum would need its name written out by hand for
# 0.13 MB, so names stay (the orchestrator's decision of November 23, 2026). Three places that stored or logged a
# name through reflection are written out anyway (PhoneImportQuestion.Choice.id, AudioEditError.caseName,
# RecordingCaptureError.description), pinned by ReflectionNamesTests.

# Experimental frontend flags, each passed as `-Xfrontend FLAG`, with what it does and saved. Together they saved
# 151,712 bytes on the Mac app on top of full LTO (the study measured the pair, not each alone).
FRONTEND_FLAGS = (
    # Do not keep a runtime record (a protocol conformance, a type) that nothing refers to.
    "-conditional-runtime-records",
    # Make public symbols internal at link time, so the optimizer may drop them. The app links no client of its own
    # public API, so nothing needs them; but the hosted test bundle links against the app's symbols and does, so
    # testable() leaves this flag out.
    "-internalize-at-link",
)

# For correctness, not for size: steps of Swift's optimizer that every Release build leaves out, in both profiles and
# in the tests of a Release build, each passed as `-Xllvm -sil-disable-pass=STEP`.
#
# compute-escape-effects notes for each function whether what it is given can get out of it. For a closure it notes that
# nothing can, and leaves out that the function calls it. Later steps then took a copy's own hold on its storage away, and
# a change to the copy inside the closure changed the original too: an array, or a value like `Boxed` and `Book` that
# copies its storage when it is written (B374; Xcode 27.2, Swift 6.4.2).
# Leaving the step out costs no size: the machine code of four of version 0.6.17's libraries got 116 (Base), 352 (Archives),
# 780 (Export) and 2,348 bytes (Parsers) smaller in a light build on December 28, 2026.
#
# test_size_settings.py builds a small program with these settings and asks it. It also says when an Xcode no longer has
# the fault, so that the step can come back.
LEFT_OUT_STEPS = ("compute-escape-effects",)

# For size: steps of the optimizer that a module goes without in both profiles, unless MODULES_WITH_EVERY_STEP names it.
#
# closure-specialization makes a copy of a function for each closure that is passed to it: of a sort for each order, of a search
# for each condition. Without it they share one copy, which calls its closure. LLVM_OPTIONS has what that saved, and its cost.
LEFT_OUT_FOR_SIZE = ("closure-specialization",)
# The modules that keep the steps of LEFT_OUT_FOR_SIZE, each with the reason.
MODULES_WITH_EVERY_STEP = (
    # The app's own module: its sorts and its audio callbacks would call their closures too, and what that costs is not
    # measured (December 29, 2026), since it needs more memory to compile than a Mac with 8 GB has. In the light iPhone app of
    # version 0.6.20, 824,048 of its bytes were such copies; in the libraries a quarter to a half of theirs went.
    "TextMouth",
)
# One setting on xcodebuild's command line reaches every module, so it asks each for its own answer: TEXTMOUTH_SIZE_STEPS_NO
# holds the words that leave the steps out, and nothing defines TEXTMOUTH_SIZE_STEPS_YES, which then stands for no words at all.
# In a build of two one-line modules with Xcode 27.2, the compiler got the words for one and not for the one named TextMouth.
SIZE_STEPS = "TEXTMOUTH_SIZE_STEPS_"
WITH_EVERY_STEP = "TEXTMOUTH_WITH_EVERY_STEP_"
SIZE_STEPS_OF_MODULE = f"$({SIZE_STEPS}$({WITH_EVERY_STEP}$(PRODUCT_MODULE_NAME):default=NO))"

# What LLVM, which makes the machine code, is asked for in both profiles, each passed as `-Xllvm OPTION`.
LLVM_OPTIONS = (
    # LLVM's outliner takes a row of instructions that stands in several functions out into one, which they all call. By default
    # it leaves the functions alone that another module may hold too: a generic's specializations, and the copies and releases
    # of a type's values. They were 7.5 % of the app module's bytes in the light iPhone app of version 0.6.20, and 6 to 18 % of
    # each library's.
    # A full build makes its machine code at the link, and clang passes this option to every link by itself (`clang -###`
    # shows it), so only a light build changes. LLVM refuses an option that it is given twice: never add it to the linker's.
    #
    # Measured on December 29, 2026 (Xcode 27.2): four libraries, each compiled for the Mac as a light build does and linked
    # alone, in bytes. The last column adds what LEFT_OUT_FOR_SIZE does.
    #                        without      with this    and that
    #   TextMouthBase        383,714      368,946      365,879
    #   ZIPFoundation        145,945      142,013      136,379
    #   SwiftSoup            844,918      827,586      817,206
    #   TextMouthArchives    646,444      630,836      625,744
    # It costs a call wherever a piece was taken out, which shows in a loop that runs for each byte. With both, reading HTML
    # took 1.1 % more work, printing it 4.6 %, an archive 2.5 % at the most, and lossless audio 2.3 %, once the loops of the
    # RAR reader (RARWindow, RARPPMdHeap; one had taken 35 % more) and the True Audio reader's (TTABitReader) were repaired.
    "-enable-linkonceodr-outlining",
)

# What the linker is asked for in both profiles, each passed as `-Xlinker OPTION`.
LINKER_OPTIONS = (
    # Each message that an app sends to Objective-C objects goes through a piece of code for its name, which the linker makes: of 32
    # bytes, or of 12 with this option, which adds a jump. The light iPhone app of version 0.6.20 had 781 of them: 15,620 bytes
    # less. ld's manual doesn't name the option; Apple showed it in "Improve app size and runtime performance" at WWDC 2022.
    "-objc_stubs_small",
)

# The flags no test bundle can link against, in either profile (see release-goldens.sh).
LEFT_OUT_FOR_TESTS = ("-internalize-at-link",)

# Link-time optimization is for the app under test, not for the tests themselves. On GitHub's Mac on December 27, 2026 (run
# 52158409766) the app's own link took 24 minutes and 16.5 GB. The hosted test bundle's compile took 58 minutes and 20.4 GB, and
# its link stood at 27.4 GB after 128 minutes, when the run's time was over and no test had begun.
# Settings on xcodebuild's command line reach every target alike, so this value asks each target for the ending of its product,
# which is "xctest" for a test bundle. `xcodebuild -showBuildSettings` gives NO for both Mac test bundles, and YES for the app and
# its helpers.
LTO_BUT_IN_TESTS = "$(TEXTMOUTH_LTO_$(WRAPPER_EXTENSION):default=YES)"
NO_LTO_IN_TESTS = "TEXTMOUTH_LTO_xctest=NO"

# The profiles a build may take (the user's decisions of November 24, 2026). Full link-time optimization's link
# takes several GB of memory, and with other apps open it froze a Mac with 8 GB, so the builds a Mac makes for
# development (`make build`, `make check`, the golden tests, `make ios-size`) are light, and the app that ships
# is full: `make install` and `make release` on a Mac, and every build on GitHub Actions.
FULL = "full"
LIGHT = "light"
AUTO = "auto"
PROFILES = (FULL, LIGHT, AUTO)

# What a light build keeps of SETTINGS: what makes no work at link time.
LIGHT_SETTINGS = ("GCC_OPTIMIZATION_LEVEL",)

# The frontend flags of a light build, each passed as FRONTEND_FLAGS' are: one of its own, then the full build's.
#
# Measured on GitHub's runner (3 cores, Xcode 27.2) on December 23, 2026, on the light iPhone app of version 0.6.11, with
# the branch that brought these flags in (runs 51460745053 and 51471168600; Scripts/agents/runner_size_trial.py). That
# branch's three other savings are in every line but the first, so the first two lines do not give one flag's own saving.
#   before the branch                     32,033,417 bytes
#   -conditional-runtime-records alone    31,748,945
#   -internalize-at-link alone            31,101,649
#   one unit and the records              26,318,209
#   all three, the light build now        25,693,769   (the full build before the branch: 25,698,857)
# The light Mac app was not measured, nor was any light build's memory or time on a Mac with 8 GB.
LIGHT_FLAGS = (
    # Generate each module's machine code as one unit. A whole-module build optimizes a module's Swift as one, then
    # hands LLVM one unit for each source file, on several threads; the code every unit needs for itself (the copies
    # and releases of a type's values, a generic's specializations) is then in each of their objects. As one unit it
    # is there once, and LLVM's own passes see the whole module. The first file's object then holds the module, and
    # the others hold nothing (libtool notes that they have no symbols). A full build has no use for it: its link
    # joins every unit anyway.
    # It costs memory and time. The app module's compiler reached 9.3 GB at its peak where it had reached 7.1 (the
    # process's own footprint, which counts what macOS compressed), and the Parsers module's 4.1 GB where it had reached
    # 3.0; and one thread generates a module's code instead of several, so the app was built in 16.0 minutes where the
    # same job built it in 9.9 without this flag.
    # Swift Build has a setting that sounds like this one, SWIFT_USE_PARALLEL_WHOLE_MODULE_OPTIMIZATION=NO. It passes
    # only -num-threads 1, which still makes one object for each file: tried with Xcode 27.2 on a library of three
    # files, it left the code the same size, and this flag took it from 31,276 bytes to 14,736.
    "-enable-single-module-llvm-emission",
    # These two cost no memory that was measured. On top of the others, -internalize-at-link took 624,440 bytes off, 344,064 of
    # them from the link-edit data, and the linker's peak from 451 to 179 MB.
    *FRONTEND_FLAGS,
)


class UsageError(Exception):
    """A command line this script does not understand: it is refused, never guessed at."""


def resolved(profile=AUTO, environ=None):
    """FULL or LIGHT, the profile a build of `profile` takes: "auto" is full on GitHub Actions, which sets
    GITHUB_ACTIONS to "true" on every runner, and light anywhere else. Raises UsageError for a profile it does not
    know, so that no typo can choose one without a word."""
    if profile not in PROFILES:
        raise UsageError(f"--profile is one of {', '.join(PROFILES)}, not {profile!r}")
    if profile != AUTO:
        return profile
    environ = os.environ if environ is None else environ
    return FULL if environ.get("GITHUB_ACTIONS") == "true" else LIGHT


def without_steps(steps):
    """The words that leave each of the optimizer's `steps` out."""
    return [f"-Xllvm -sil-disable-pass={step}" for step in steps]


def swift_flags(frontend_flags, left_out_steps=LEFT_OUT_STEPS, llvm_options=LLVM_OPTIONS, for_size=LEFT_OUT_FOR_SIZE):
    """The build setting that passes each of `frontend_flags`, leaves the optimizer's `left_out_steps` out and asks LLVM for
    `llvm_options`, or None when there is none of them. With steps in `for_size` it asks for the module's own words too,
    which `size_steps` defines."""
    words = [f"-Xfrontend {flag}" for flag in frontend_flags]
    words += without_steps(left_out_steps)
    words += [f"-Xllvm {option}" for option in llvm_options]
    words += [SIZE_STEPS_OF_MODULE] if for_size else []
    return "OTHER_SWIFT_FLAGS=$(inherited) " + " ".join(words) if words else None


def linker_flags(options):
    """The build setting that gives the linker each of `options`, in a list, or an empty list when there is none."""
    return ["OTHER_LDFLAGS=$(inherited) " + " ".join(f"-Xlinker {option}" for option in options)] if options else []


def size_steps(steps):
    """The settings that SIZE_STEPS_OF_MODULE reads: the words that leave `steps` out, and the modules that keep them."""
    if not steps:
        return []
    return [f"{SIZE_STEPS}NO={' '.join(without_steps(steps))}", *(f"{WITH_EVERY_STEP}{module}=YES" for module in MODULES_WITH_EVERY_STEP)]


def settings(without=(), profile=AUTO, environ=None):
    """The settings of `profile` as `NAME=VALUE` strings, in order. `without` names settings (by name), frontend
    flags (by flag), LLVM's and the linker's options (by option) and the optimizer's left-out steps (by step) that a build should
    do without: a step named there is taken again. OTHER_SWIFT_FLAGS and OTHER_LDFLAGS each go with the last that they hold. A
    light build keeps only LIGHT_SETTINGS, and passes LIGHT_FLAGS in place of FRONTEND_FLAGS."""
    full = resolved(profile, environ) == FULL

    def kept(names):
        """Those of `names` that `without` doesn't name."""
        return [name for name in names if name not in without]

    out = [f"{name}={value}" for name, value in SETTINGS
           if name not in without and (full or name in LIGHT_SETTINGS)]
    for_size = kept(LEFT_OUT_FOR_SIZE)
    passed = swift_flags(kept(FRONTEND_FLAGS if full else LIGHT_FLAGS), kept(LEFT_OUT_STEPS), kept(LLVM_OPTIONS), for_size)
    if passed and "OTHER_SWIFT_FLAGS" not in without:
        out += [passed, *size_steps(for_size)]
    return out + (linker_flags(kept(LINKER_OPTIONS)) if "OTHER_LDFLAGS" not in without else [])


def testable(profile=AUTO):
    """Arguments shared by release-goldens.sh and both candidate builds. A test bundle needs the app's
    internal declarations, exported symbols and unstripped code, even with full link-time optimization, which
    the bundle itself goes without (LTO_BUT_IN_TESTS)."""
    chosen = settings(LEFT_OUT_FOR_TESTS, profile)
    for_the_app = [each.replace("_LTO=YES", "_LTO=" + LTO_BUT_IN_TESTS) for each in chosen]
    if for_the_app != chosen:
        for_the_app.append(NO_LTO_IN_TESTS)
    return ["-configuration", "Release", "SWIFT_OPTIMIZATION_LEVEL=-Osize", *for_the_app,
            "ENABLE_TESTABILITY=YES", "LD_EXPORT_SYMBOLS=YES", "DEAD_CODE_STRIPPING=NO", "DEPLOYMENT_POSTPROCESSING=NO",
            "STRIP_INSTALLED_PRODUCT=NO", "CLANG_COVERAGE_MAPPING=NO"]


USAGE = """usage: size_settings.py [--list] [--without NAME[,NAME...]] [--profile full|light|auto] [--which]
       size_settings.py --testable

--testable prints one xcodebuild argument per line to test the auto profile in Release.

Prints the Release size settings of a profile, as shell-quoted words on one line (the Makefile's form), or one
NAME=VALUE per line with --list. --without leaves out settings by name (SWIFT_LTO), and frontend flags and the options
of LLVM and the linker as they are written (-internalize-at-link), joined by commas; the name of a step that the
optimizer leaves out (compute-escape-effects) brings that step back, for a measurement only. --profile chooses the
profile: full takes every setting, light leaves out link-time optimization and has one flag of its own, and auto (the
default) is full on GitHub Actions and light anywhere else. --which prints the profile the build would take, full or
light, in place of the settings. The value of --without and of --profile is the next argument, or follows an equals sign."""


def known_names():
    """Every name --without takes: each setting's name, each frontend flag of either profile, each step that the
    optimizer leaves out, each option of LLVM's and the linker's, and the two settings that hold them all."""
    return ({name for name, _ in SETTINGS} | set(FRONTEND_FLAGS) | set(LIGHT_FLAGS) | set(LEFT_OUT_STEPS)
            | set(LEFT_OUT_FOR_SIZE) | set(LLVM_OPTIONS) | set(LINKER_OPTIONS)
            | {"OTHER_SWIFT_FLAGS", "OTHER_LDFLAGS"})


def option_value(argv, index, option):
    """`(value, next index)` of `option` at `argv[index]`, whose value is the next argument or follows an equals
    sign; None when `argv[index]` is not that option. Raises UsageError when the value is missing."""
    argument = argv[index]
    if argument == option:
        if index + 1 == len(argv):
            raise UsageError(f"{option} needs a value")
        return argv[index + 1], index + 2
    if argument.startswith(option + "="):
        return argument[len(option) + 1:], index + 1
    return None


def parse(argv):
    """`(list_form, without, profile, which)` from the command line. Raises UsageError for an argument it does not
    know, a --without with no name, or a name that is neither a setting nor a flag, so that no typo can leave a
    setting in without a word; a profile it does not know is refused by `resolved`. A parser of options is not
    used because the flags begin with a dash, which it would read as an option of its own:
    `--without -internalize-at-link` leaves out the same flag as testable()."""
    list_form, which, profile = False, False, AUTO
    without = []
    index = 0
    while index < len(argv):
        argument = argv[index]
        if argument == "--list":
            list_form, index = True, index + 1
        elif argument == "--which":
            which, index = True, index + 1
        elif (found := option_value(argv, index, "--without")) is not None:
            value, index = found
            names = [name for name in value.split(",") if name]
            if not names:
                raise UsageError("--without needs a name, or names joined by commas")
            unknown = [name for name in names if name not in known_names()]
            if unknown:
                raise UsageError("--without names no setting or flag: " + ", ".join(unknown))
            without += names
        elif (found := option_value(argv, index, "--profile")) is not None:
            profile, index = found
        else:
            raise UsageError("unknown argument: " + argument)
    return list_form, tuple(without), profile, which


def main(argv):
    """Prints the settings of the profile: shell-quoted on one line by default (what the Makefile's $(shell)
    takes), one per line with --list, less those --without names; or the profile the build would take, for
    --which; or the usage, for -h or --help. Returns the exit status: 0, or 2 for a command line it refuses, with
    nothing on standard output."""
    if "-h" in argv or "--help" in argv:
        print(USAGE)
        return 0
    if argv == ["--testable"]:
        print("\n".join(testable()))
        return 0
    try:
        list_form, without, profile, which = parse(argv)
        chosen = resolved(profile)
    except UsageError as error:
        print(f"size_settings.py: {error}\n\n{USAGE}", file=sys.stderr)
        return 2
    if which:
        print(chosen)
    elif list_form:
        print("\n".join(settings(without, chosen)))
    else:
        print(" ".join(shlex.quote(item) for item in settings(without, chosen)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
