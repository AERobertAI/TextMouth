#!/usr/bin/env python3
"""app-size.py: measures a built app bundle's size, and builds the iPhone app's Release build to measure.

The user's limits, for the Mac app and the iPhone app alike (the two are kept at parity): 30 MB is the real limit
and 40 MB the strict one. `make check` measures the Mac app with `app_size` in Scripts/check.sh: the sum of the
sizes of the regular files in the bundle, in decimal megabytes (1 MB = 1,000,000 bytes). This tool measures the same
way, for a Mac or an iPhone app, and adds what only the iPhone app has:

  (a) the app           the sum of the regular files' sizes, as check.sh's `app_size` adds them up
  (b) the IPA           the app zipped under Payload/, as an .ipa is (needs --ipa, or the build subcommand)
  (c) the download      an estimate of the App Store download: the IPA with each Mach-O file counted at its full
                        size, since the App Store encrypts executables and encrypted bytes do not compress
  (d) the biggest files the largest regular files in the bundle, and (with a link map) each module's share of the
                        executable: a Swift symbol counts for the module its mangled name gives, any other symbol for
                        the library it was linked from, and the lines add up to the executable's size

Usage (Python 3 standard library only; run from anywhere):
    python3 -I -B Scripts/ios/app-size.py measure APP [--ipa] [--ipa-out FILE] [--link-map FILE] [--top N] [--json]
    python3 -I -B Scripts/ios/app-size.py build [--profile auto|light|full] [--derived-data DIR] [--limit-minutes N] [--json]
    python3 -I -B Scripts/ios/app-size.py --selftest

`build` runs an unsigned Release build of the target TextMouthiOS for the iphoneos SDK (the arm64 device) into
DERIVED_DATA, then measures the app with the IPA and the link map. It does not take the heavy-work lock itself: on
this Mac `make ios-size` runs it through Scripts/agents/run_locked.py, and on a GitHub runner there is no lock.
Exit status: 0 measured (even over the limits: the report says so), 1 the build failed or no app was found, 2 a bad
command line, 3 with --check and the app larger than the strict limit (40 MB; between 30 and 40 MB it says so and exits 0).
"""
import argparse
import bisect
import collections
import contextlib
import glob
import io
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

# The repository's root: this file is in Scripts/ios.
ROOT = Path(__file__).resolve().parents[2]
# The target, product names, and Release build settings (the size settings among them, defined once in
# Scripts/size_settings.py) that this tool shares with Scripts/ios/install-on-device.py: Scripts/ios/iphone_release.py,
# which needs Scripts/ on the path too.
sys.path.insert(0, str(ROOT / "Scripts"))
sys.path.insert(0, str(ROOT / "Scripts" / "ios"))
import iphone_release  # noqa: E402
import size_settings  # noqa: E402

# One megabyte, as Scripts/check.sh counts it.
MEGABYTE = 1_000_000


def limits_from_gate(text):
    """The two limits, in megabytes, that the text of Scripts/check.sh defines once for the Mac's gate and this tool's:
    (APP_SIZE_WARNING_MB, APP_SIZE_LIMIT_MB). Raises ValueError when either is missing."""
    found = [re.search(rf"^readonly {name}=(\d+)$", text, re.MULTILINE) for name in ("APP_SIZE_WARNING_MB", "APP_SIZE_LIMIT_MB")]
    if not all(found):
        raise ValueError("Scripts/check.sh does not define APP_SIZE_WARNING_MB and APP_SIZE_LIMIT_MB")
    return int(found[0].group(1)), int(found[1].group(1))


# The user's limits, in megabytes: the real one, and the strict one. Read from check.sh, their one definition, so the
# Mac's app and the iPhone's cannot drift apart.
LIMIT_MB, STRICT_LIMIT_MB = limits_from_gate((ROOT / "Scripts" / "check.sh").read_text())
# Where the device build keeps its derived data unless --derived-data says otherwise: an absolute folder, and the one
# definition of it (`make ios-size` and `make check` pass none), since xcodebuild resolves a relative path against its own
# folders, not this tool's (board finding 6513).
DEFAULT_DERIVED_DATA = ROOT / "build" / "ios-size-DerivedData"
# How many of the biggest files the report lists.
DEFAULT_TOP = 15
# The target and SDK of the device build. It names the target and the SDK, not the scheme and a destination: a scheme
# needs a destination, and `-destination generic/platform=iOS` needs the iOS platform installed, which a Mac with only
# Xcode's SDKs, like the one the agents use, lacks. The target is the one the scheme TextMouthiOS builds. A target build
# takes no -derivedDataPath, so the folders a derived-data folder holds are named one by one, in the same layout (products
# in Build/Products/Release-iphoneos, objects and the link map in Build/Intermediates.noindex, and the module cache in
# ModuleCache.noindex, where a runner's stale-cache check (Scripts/agents/runner_module_cache.py) looks). The folder name Xcode gives its products. The product's name is
# TextMouth, as project.yml sets it (the Mac app has the same name).
TARGET = iphone_release.TARGET
SDK = iphone_release.SDK
PRODUCTS_FOLDER = iphone_release.PRODUCTS_FOLDER
APP_NAME = iphone_release.APP_NAME
# The longest a build may take, in minutes, unless --limit-minutes says otherwise.
DEFAULT_BUILD_LIMIT_MINUTES = 40
# The first four bytes of a Mach-O file (thin, 32 and 64 bit, in either byte order), and of a universal ("fat") one.
THIN_MACHO_MAGICS = {b"\xfe\xed\xfa\xce", b"\xfe\xed\xfa\xcf", b"\xce\xfa\xed\xfe", b"\xcf\xfa\xed\xfe"}
FAT_MACHO_MAGIC = b"\xca\xfe\xba\xbe"
# A universal file has at most a handful of architectures; a Java class file also starts with 0xCAFEBABE, and its
# next four bytes (the version) are far larger than this.
MAX_FAT_ARCHITECTURES = 16
# The size of a universal file's entry for each architecture, after its 8-byte header: five big-endian 32-bit numbers
# (the CPU type, its subtype, the slice's offset, its size, and its alignment). The 64-bit form (0xCAFEBABF), for files
# over 4 GB, is not read.
FAT_ARCH_SIZE = 20


def megabytes(byte_count):
    """`byte_count` in decimal megabytes, as the text "12.3" (to a tenth, as check.sh prints it)."""
    return f"{byte_count / MEGABYTE:.1f}"


def describe(byte_count):
    """A size as "12.3 MB (12,345,678 bytes)": the bytes settle a size that rounds to a limit itself."""
    return f"{megabytes(byte_count)} MB ({byte_count:,} bytes)"


def fat_architecture_count(head):
    """How many architectures a universal ("fat") file holds, read from its first 8 bytes, `head`; 0 when they are not a
    universal file's (a Java class file, which also starts with 0xCAFEBABE, has a far larger number next)."""
    count = int.from_bytes(head[4:8], "big") if head[:4] == FAT_MACHO_MAGIC and len(head) >= 8 else 0
    return count if count <= MAX_FAT_ARCHITECTURES else 0


def is_macho(path):
    """True when the file at `path` starts like a Mach-O executable, library, or universal binary. An unreadable file
    is not one."""
    try:
        with open(path, "rb") as handle:
            head = handle.read(8)
    except OSError:
        return False
    return head[:4] in THIN_MACHO_MAGICS or fat_architecture_count(head) > 0


def regular_files(app):
    """Every regular file in the bundle at `app`, as (path relative to the bundle, size in bytes), sorted by path.
    A symbolic link is not a regular file and a link to a folder is not followed, exactly as `find -type f` in
    check.sh's `app_size` treats them, so the totals agree."""
    app = Path(app)
    found = []
    for folder, _, names in os.walk(app, followlinks=False):
        for name in names:
            path = Path(folder) / name
            info = os.lstat(path)
            if stat.S_ISREG(info.st_mode):
                found.append((str(path.relative_to(app)), info.st_size))
    return sorted(found)


def make_ipa(app, files, destination):
    """Zips the bundle at `app` as an .ipa is: every regular file of `files` under Payload/<the bundle's name>/, deflated.
    `destination` is a path to write the .ipa to, or a seekable binary stream. Returns the per-file sizes as a list of
    (archive name, compressed size, uncompressed size, whether it is a Mach-O file), in the archive's order, and the
    archive's size in bytes."""
    app = Path(app)
    entries = []
    with zipfile.ZipFile(destination, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for relative, _ in files:
            name = f"Payload/{app.name}/{relative}"
            archive.write(app / relative, name)
            info = archive.getinfo(name)
            entries.append((name, info.compress_size, info.file_size, is_macho(app / relative)))
        # The central directory is written when the archive closes; its size is counted from the file afterwards.
    if isinstance(destination, (str, os.PathLike)):
        size = os.path.getsize(destination)
    else:
        size = destination.getbuffer().nbytes
    return entries, size


def store_estimate(ipa_bytes, entries):
    """The estimated App Store download: the IPA with each Mach-O file counted at its full size instead of its deflated
    size, because the App Store encrypts executables and encrypted bytes do not compress."""
    deflated = sum(compressed for _, compressed, _, macho in entries if macho)
    full = sum(size for _, _, size, macho in entries if macho)
    return ipa_bytes - deflated + full


# ---------------------------------------------------------------------------
# The executable by module, read from the linker's map.
# ---------------------------------------------------------------------------

# A link map's list of object files: "[  3] /path/to/libFoo.a(bar.o)".
OBJECT_LINE = re.compile(r"^\[\s*(\d+)\]\s+(.*)$")
# A link map's section: "0x100004000<TAB>0x00001000<TAB>__TEXT<TAB>__text".
SECTION_LINE = re.compile(r"^0x([0-9A-Fa-f]+)\s+0x([0-9A-Fa-f]+)\s+(\S+)\s+(\S+)")
# A link map's symbol: "0x100004000<TAB>0x00000010<TAB>[  3] _name".
SYMBOL_LINE = re.compile(r"^0x([0-9A-Fa-f]+)\s+0x([0-9A-Fa-f]+)\s+\[\s*(\d+)\]\s?(.*)$")
# What the report reads of a linker's map: `objects`, {index: path} of the files linked; `sections`, a list of (address,
# size, section name) of the output's sections; and `symbols`, a list of (address, size, object index, name) of the
# symbols the link kept, in the map's order.
LinkMap = collections.namedtuple("LinkMap", "objects sections symbols")
# The sections whose symbols are memory that starts as zeros, which takes no bytes in the file: static data set to zero
# (__bss), C's tentative definitions (__common), and thread-local zero-fill (__thread_bss). Apple's linker gives every
# zero-fill symbol one of these names, in whichever data segment it puts it. Counted as file bytes, they made the
# libraries' lines add up to 1.7 MB more than the executable (train 1205-0845).
ZERO_FILL_SECTIONS = frozenset({"__bss", "__common", "__thread_bss"})
# What the report calls the parts of the executable that are no module or library of the program's own.
LINKER_SYNTHESIZED = "linker synthesized"
SYSTEM_STUBS = "stubs and pointers for the system's libraries"
LTO_OBJECT = "link-time optimization's own object, module unknown"
NO_SYMBOL = "in no symbol: headers, link-edit data, padding"
TOO_MANY = "more than the file holds: a zero-fill section this tool does not know"
# The object that link-time optimization compiles the bitcode into: Xcode passes `-object_path_lto <product>_lto.o`, and a
# linker given no path names it lto.o (ld64) or ld-temp.o (lld); a linker that splits the work may number its parts. "lto"
# is a word of the name, so that a source file such as Alto.c is not taken for it.
LTO_OBJECT_NAME = re.compile(r"(?:^|[_.-])lto(?:[_.-][^/]*)?\.o(?:\.\d+)?$|^ld-temp\.o$")
# A Swift symbol's mangled name, after the underscore every C name takes in Mach-O: "$s", then, when the entity's outermost
# context is a module named in full, that name's length and its letters ("_$s16TextMouthParsers4Book..."). A context of
# the standard library or of an imported C or Objective-C type is a letter instead ("$sSS", "$sSo"), which this leaves.
SWIFT_MODULE_PREFIX = re.compile(r"^_?\$s(\d+)")
# The first bytes of an object compiled for link-time optimization, which is LLVM bitcode: raw ("BC" 0xC0DE), or in the
# wrapper Apple's tools write (0x0B17C0DE, little-endian).
BITCODE_MAGICS = (b"BC\xc0\xde", b"\xde\xc0\x17\x0b")
# A static library's member, as a link map names it: "/path/libFoo.a(bar.o)".
ARCHIVE_MEMBER = re.compile(r"^(.*\.a)\(.*\)$")
# A Swift package's product, which Xcode links as one merged object in the products folder ("Products/Release-iphoneos/
# cmark-gfm.o").
PACKAGE_PRODUCT = re.compile(r"/Products/[^/]+/([^/]+)\.o$")
# A static library's first bytes, and the end of each member's 60-byte header.
ARCHIVE_MAGIC = b"!<arch>\n"
ARCHIVE_HEADER_END = b"`\n"


def library_of(object_path):
    """The name of the library an object file of the link map comes from: the static library's file name for one of its
    members (`libFoo.a(bar.o)`: libFoo.a), the product's name for a Swift package's product, else the file's own name."""
    if archive := ARCHIVE_MEMBER.match(object_path):
        return os.path.basename(archive.group(1))
    if product := PACKAGE_PRODUCT.search(object_path):
        return product.group(1)
    return os.path.basename(object_path)


def read_link_map(text):
    """A LinkMap of a linker's map (`-Xlinker -map`, or Xcode's LD_GENERATE_MAP_FILE). The symbols the link dead-stripped,
    listed after "# Dead Stripped Symbols", are not read."""
    objects, sections, symbols = {}, [], []
    part = None
    for line in text.splitlines():
        if line.startswith("#"):
            # A part starts with its heading; the line of column names under it starts with "#" too.
            for heading, name in (("# Object files", "objects"), ("# Sections", "sections"), ("# Symbols", "symbols"),
                                  ("# Dead Stripped", "dead")):
                if line.startswith(heading):
                    part = name
            if part == "dead":
                break
            continue
        if part == "objects" and (match := OBJECT_LINE.match(line)):
            objects[int(match.group(1))] = match.group(2).strip()
        elif part == "sections" and (match := SECTION_LINE.match(line)):
            sections.append((int(match.group(1), 16), int(match.group(2), 16), match.group(4)))
        elif part == "symbols" and (match := SYMBOL_LINE.match(line)):
            symbols.append((int(match.group(1), 16), int(match.group(2), 16), int(match.group(3)), match.group(4)))
    return LinkMap(objects, sections, symbols)


def mangled_module(name):
    """The module a Swift symbol's mangled `name` begins with, or None: for a C or Objective-C symbol, a literal, or a Swift
    symbol whose outermost context is the standard library or an imported C type (a specialization or an extension of one,
    which whichever module's object holds it made)."""
    match = SWIFT_MODULE_PREFIX.match(name)
    if not match:
        return None
    length = int(match.group(1))
    module = name[match.end():match.end() + length]
    return module if len(module) == length and module.isidentifier() else None


def object_kind(path):
    """What the object file at `path` (as a link map names it) is: "synthesized" (what the linker made itself), "lto" (the
    object link-time optimization compiled), "archive" (a static library's member), "product" (a Swift package's product,
    one merged object), "system" (a dylib, a .tbd stub, or a framework the app links), or "target" (an object of the app's
    own target: Xcode links no other target's objects one by one)."""
    if path == LINKER_SYNTHESIZED:
        return "synthesized"
    if LTO_OBJECT_NAME.search(os.path.basename(path)):
        return "lto"
    if ARCHIVE_MEMBER.match(path):
        return "archive"
    if PACKAGE_PRODUCT.search(path):
        return "product"
    if os.path.basename(path).endswith((".dylib", ".tbd")) or ".framework/" in path:
        return "system"
    return "target"


def library_module(path, kind):
    """The module that a static library's member or a Swift package's product at `path` stands for: the library's name
    without "lib" and ".a" ("libTextMouthParsers.a(EPUB.o)": TextMouthParsers), or the product's ("ZIPFoundation"); None for
    an object of any other `kind` (object_kind)."""
    if kind not in ("archive", "product"):
        return None
    library = library_of(path)
    return library[3:-2] if kind == "archive" and library.startswith("lib") and library.endswith(".a") else library


def module_label(module, app_module):
    """The report's name for `module`'s line: the app's own module says that it is the app's."""
    return f"{module} (the app)" if module == app_module else module


def object_label(path, kind, app_module, named):
    """The line a symbol of the object at `path`, of `kind` (object_kind), counts in when its name gives none of the
    program's modules: `named` holds the program's modules that some symbol's name gives."""
    fixed = {"synthesized": LINKER_SYNTHESIZED, "lto": LTO_OBJECT, "system": SYSTEM_STUBS,
             "target": module_label(app_module, app_module)}
    if kind in fixed:
        return fixed[kind]
    # A Swift library's line is its module's, so that its symbols without a Swift name (literal strings) join the rest.
    module = library_module(path, kind)
    return module_label(module, app_module) if module in named else library_of(path)


def by_size(totals):
    """The (name, bytes) pairs of the dict `totals`, the biggest first, and by name among equals."""
    return sorted(totals.items(), key=lambda item: (-item[1], item[0]))


# How a link map's symbols divide among the program's modules (executable_by_module): `modules` and `zero_fill`, lists of
# (line, bytes), the biggest first; `moved_bytes`, the bytes of Swift symbols counted for another module than the one
# their object stands for; and `kept_bytes`, the kept symbols' sizes added up as the map gives them.
ModuleSplit = collections.namedtuple("ModuleSplit", "modules zero_fill moved_bytes kept_bytes")


def counted_symbols(link_map):
    """Each kept symbol of `link_map` that counts some of its section's bytes, as (object index, name, section, bytes), in
    the order of addresses.

    A symbol counts only the bytes of its section that no symbol at a lower address, or listed before it at the same one,
    counted already: an alias or a folded copy counts once, a size past its section's end stops there, and a symbol in no
    section counts nothing. A symbol of a zero-fill section (ZERO_FILL_SECTIONS) is given too: its bytes are memory, and
    none of the file."""
    sections = sorted(link_map.sections)
    starts = [start for start, _, _ in sections]
    # The highest address a symbol has counted up to. Sections never overlap, so in the order of addresses one mark serves
    # them all.
    covered = 0
    for start, size, index, name in sorted(link_map.symbols, key=lambda symbol: symbol[0]):
        found = bisect.bisect_right(starts, start) - 1
        if found < 0:
            continue
        section_start, section_size, section = sections[found]
        begin, end = max(start, covered), min(start + size, section_start + section_size)
        if end <= begin:
            continue
        covered = end
        yield index, name, section, end - begin


def executable_by_module(link_map, app_module):
    """The executable's bytes by module, from its LinkMap, as a ModuleSplit.

    A Swift symbol counts for the module its mangled name begins with, when that is one of the program's own: the app's
    (`app_module`, the executable's name) or that of a library or package the map links. So a generic's specialization, or
    a symbol that link-time optimization compiled into its own object, counts for the module whose code it is. Any other
    symbol (C, Objective-C, a literal string, Swift code of the standard library or the SDK specialized here) counts for
    what the object the map lists it under belongs to: a library by its name (by its module's, for a Swift library), the
    app, the linker, the system libraries' stubs, or link-time optimization's own object.

    Each symbol counts the bytes counted_symbols gives it. One in a zero-fill section takes memory but no byte of the
    file, so it counts in `zero_fill`, not in `modules`."""
    kinds = {index: object_kind(path) for index, path in link_map.objects.items()}
    own = {app_module} | {library_module(link_map.objects[index], kind) for index, kind in kinds.items()}
    named = own.intersection(mangled_module(name) for _, _, _, name in link_map.symbols) - {None}
    labels = {index: object_label(link_map.objects[index], kind, app_module, named) for index, kind in kinds.items()}
    modules, zero_fill = {}, {}
    moved = 0
    for index, name, section, size in counted_symbols(link_map):
        module = mangled_module(name)
        own_line = labels.get(index, "unknown")
        line = module_label(module, app_module) if module in named else own_line
        if section in ZERO_FILL_SECTIONS:
            zero_fill[line] = zero_fill.get(line, 0) + size
            continue
        modules[line] = modules.get(line, 0) + size
        moved += size if line != own_line else 0
    return ModuleSplit(by_size(modules), by_size(zero_fill), moved, sum(size for _, size, _, _ in link_map.symbols))


def archive_slice(handle):
    """Where the static library in the open file `handle` lies, as (start, end): the whole file for a plain library (end
    None), or, in a universal ("fat") file such as the toolchain's libclang_rt.ios.a, the first slice that is a static
    library, since every slice of one library is compiled alike and counting each would count its members again. None
    when the file holds no static library."""
    head = handle.read(len(ARCHIVE_MAGIC))
    if head == ARCHIVE_MAGIC:
        return 0, None
    entries = handle.read(fat_architecture_count(head) * FAT_ARCH_SIZE)
    for index in range(len(entries) // FAT_ARCH_SIZE):
        entry = entries[index * FAT_ARCH_SIZE:(index + 1) * FAT_ARCH_SIZE]
        offset, size = int.from_bytes(entry[8:12], "big"), int.from_bytes(entry[12:16], "big")
        handle.seek(offset)
        if handle.read(len(ARCHIVE_MAGIC)) == ARCHIVE_MAGIC:
            return offset, offset + size
    return None


def archive_member_kinds(path):
    """How many members of the static library at `path` are LLVM bitcode, compiled for link-time optimization, and how
    many are machine code (Mach-O): (bitcode, machine code). A universal file's library is read in one slice
    (archive_slice). The library's symbol table, and any other member, counts for neither; a file that cannot be read,
    or is no static library, gives what was counted before the fault."""
    bitcode = machine = 0
    try:
        with open(path, "rb") as handle:
            if (where := archive_slice(handle)) is None:
                return 0, 0
            library_start, library_end = where
            handle.seek(library_start + len(ARCHIVE_MAGIC))
            # The members follow one another to the slice's end, or to the file's end in a plain library.
            while ((library_end is None or handle.tell() + 60 <= library_end) and len(header := handle.read(60)) == 60
                   and header[58:] == ARCHIVE_HEADER_END):
                name, size = header[:16].decode("ascii").strip(), int(header[48:58].decode("ascii"))
                start = handle.tell()
                # A long name ("#1/<length>", as Apple's libtool writes one) takes the first bytes of the member.
                handle.seek(start + (int(name[3:]) if name.startswith("#1/") else 0))
                head = handle.read(4)
                if head in BITCODE_MAGICS:
                    bitcode += 1
                elif head in THIN_MACHO_MAGICS:
                    machine += 1
                # A member's bytes are padded to an even length.
                handle.seek(start + size + size % 2)
    except (OSError, UnicodeDecodeError, ValueError):
        pass
    return bitcode, machine


def lto_inputs(link_map):
    """The static libraries the map links, each as (file name, bitcode members, machine-code members) (archive_member_kinds),
    in the order of their names. A library whose file cannot be read here (a map measured away from its build) is left
    out."""
    paths = {ARCHIVE_MEMBER.match(path).group(1) for path in link_map.objects.values() if object_kind(path) == "archive"}
    found = [(os.path.basename(path), *archive_member_kinds(path)) for path in paths]
    return sorted(entry for entry in found if entry[1] or entry[2])


def measure_app(app, want_ipa=False, ipa_out=None, link_map=None, top=DEFAULT_TOP):
    """Measures the bundle at `app` and returns a dict with its numbers: `app_bytes`, `file_count`, `top_files` (path
    and bytes of the biggest `top`), and, when `want_ipa` is true or `ipa_out` is given, `ipa_bytes` and
    `store_bytes`; with `link_map` (a path), `executable_bytes` and the split of the executable by module
    (executable_by_module: `modules` and `zero_fill`, lists of (line, bytes), and `moved_bytes`), with `lto_inputs`
    (lto_inputs). With `ipa_out` the .ipa is kept at that path; otherwise it is built in memory and dropped."""
    files = regular_files(app)
    result = {
        "app": str(app),
        "app_bytes": sum(size for _, size in files),
        "file_count": len(files),
        "top_files": sorted(files, key=lambda item: (-item[1], item[0]))[:top],
    }
    if want_ipa or ipa_out:
        entries, ipa_bytes = make_ipa(app, files, str(ipa_out) if ipa_out else io.BytesIO())
        result["ipa_bytes"] = ipa_bytes
        result["store_bytes"] = store_estimate(ipa_bytes, entries)
        result["macho_bytes"] = sum(size for _, _, size, macho in entries if macho)
    if link_map:
        # The executable is named for the bundle, at its top on the iPhone and in Contents/MacOS on the Mac; so is the
        # app's own Swift module.
        name = Path(app).stem
        parsed = read_link_map(Path(link_map).read_text(errors="replace"))
        result.update(executable_by_module(parsed, name)._asdict())
        result["lto_inputs"] = lto_inputs(parsed)
        result["executable_bytes"] = next((size for relative, size in files
                                           if relative in (name, f"Contents/MacOS/{name}")), None)
    return result


def verdict(byte_count):
    """How a size stands against the limits, in a few words."""
    if byte_count > STRICT_LIMIT_MB * MEGABYTE:
        return f"over the strict {STRICT_LIMIT_MB} MB limit"
    if byte_count > LIMIT_MB * MEGABYTE:
        return f"over the {LIMIT_MB} MB limit, within the strict {STRICT_LIMIT_MB} MB"
    return f"within the {LIMIT_MB} MB limit"


def build_label(label, profile=None):
    """`label` with the build's size-settings profile when known, such as "iPhone app (light build)" or "Mac app (full build)"."""
    return f"{label} ({profile} build)" if profile else label


def format_report(result, label="App", profile=None):
    """The measurement as lines of text, each a whole sentence a reader hears on its own (no table needed). `label`
    names the app, such as "iPhone app". When `profile` (or `result["profile"]`) is set, each size line names the build
    it measured ("light build" or "full build")."""
    name = build_label(label, profile if profile is not None else result.get("profile"))
    lines = [f"{name}: {describe(result['app_bytes'])} in {result['file_count']} files, {verdict(result['app_bytes'])}."]
    if "ipa_bytes" in result:
        lines.append(f"{name} IPA: {describe(result['ipa_bytes'])}.")
        lines.append(f"{name} App Store download, estimated (Mach-O files at full size): {describe(result['store_bytes'])}, "
                     f"{verdict(result['store_bytes'])}.")
    for path, size in result["top_files"]:
        lines.append(f"  {describe(size)}  {path}")
    if "modules" in result:
        lines += module_report(result)
    return lines


def module_report(result):
    """The lines of the executable by module (measure_app's `modules` and the rest), each a whole sentence or a share:
    the biggest DEFAULT_TOP modules, the rest in one line, and the bytes in no symbol, which make the shares add up to the
    executable's size; then the zero-fill, the Swift symbols counted for another module than their object's, and which
    libraries were compiled for link-time optimization."""
    modules, executable = result["modules"], result.get("executable_bytes")
    counted = sum(size for _, size in modules)
    total = executable or counted or 1

    def share(size, name):
        """One line of the split: its share of the whole, its size, and its name."""
        return f"  {size / total * 100:.1f}%  {describe(size)}  {name}"

    whole = f"all {describe(executable)} of it" if executable else f"the {describe(counted)} its symbols hold"
    lines = [f"Executable by module, {whole}: a Swift symbol counts for the module its name gives, any other symbol "
             f"for its library."]
    lines += [share(size, name) for name, size in modules[:DEFAULT_TOP]]
    rest = modules[DEFAULT_TOP:]
    if rest:
        lines.append(share(sum(size for _, size in rest), f"{len(rest)} more, each {describe(rest[0][1])} or less"))
    if executable:
        lines.append(share(executable - counted, NO_SYMBOL if executable >= counted else TOO_MANY))
    zero = sum(size for _, size in result["zero_fill"])
    if zero:
        parts = [f"{name} {describe(size)}" for name, size in result["zero_fill"]]
        lines.append(f"Zero-fill, memory that starts as zeros and takes no bytes in the file: {describe(zero)}: "
                     f"{'; '.join(parts)}.")
    # What the libraries' lines once added up to, more than the executable: here is where those bytes went.
    lines.append(f"The map's kept symbols add up to {describe(result['kept_bytes'])}: {describe(counted)} in the lines "
                 f"above, {describe(zero)} of zero-fill, and {describe(result['kept_bytes'] - counted - zero)} the map "
                 f"gives twice or past a section's end.")
    lines.append(f"Swift symbols the map lists under another module's object (specializations, inlined copies, link-time "
                 f"optimization's own object), counted for the module their names give: {describe(result['moved_bytes'])}.")
    inputs = result.get("lto_inputs") or []
    # A library with members of both kinds goes with the bitcode, its share of members beside it, so the second list
    # names only the libraries with no bitcode at all.
    bitcode = [name if machine == 0 else f"{name} ({count} of {count + machine} members)"
               for name, count, machine in inputs if count]
    machine_only = [name for name, count, _ in inputs if not count]
    if inputs:
        lines.append(f"Link-time optimization: LLVM bitcode in {', '.join(bitcode) or 'no library'}; libraries of "
                     f"machine code alone: {', '.join(machine_only) or 'none'}.")
    return lines


# What a line of a run's ios-summary.txt starts with when it carries the size: the three headline lines (the app, the IPA,
# the download) first, then the detail lines (the biggest files, the libraries). Scripts/agents/merge_ios_shards.py
# reads these two prefixes back, for the joined report.
SUMMARY_PREFIX = "Size: "
SUMMARY_DETAIL_PREFIX = "Size detail: "


def summary_lines(result, label="iPhone app", profile=None):
    """The measurement as the lines a run's ios-summary.txt carries: the headlines (what format_report says first),
    each starting SUMMARY_PREFIX, then each file and library line starting SUMMARY_DETAIL_PREFIX."""
    lines = format_report(result, label, profile=profile)
    headlines = 3 if "ipa_bytes" in result else 1
    return ([SUMMARY_PREFIX + line for line in lines[:headlines]]
            + [SUMMARY_DETAIL_PREFIX + line.strip() for line in lines[headlines:]])


def find_link_map(derived_data):
    """The link map of the device build in `derived_data`, or None when Xcode wrote none."""
    pattern = f"{derived_data}/Build/Intermediates.noindex/*/{PRODUCTS_FOLDER}/{TARGET}.build/*LinkMap-normal-arm64.txt"
    found = sorted(glob.glob(pattern))
    return found[0] if found else None


def build_command(derived_data, profile=size_settings.AUTO):
    """The argv of the device build: Release of the target TextMouthiOS for the iphoneos SDK, arm64, unsigned, small code
    (-Osize and the size settings of Scripts/size_settings.py's profile, "auto" by default: the full profile on GitHub Actions, the light one on a Mac, as the Makefile's development builds take them), no coverage, a link map, and the strip an archive does
    (DEPLOYMENT_POSTPROCESSING=YES: a plain build leaves the symbol table in the executable, 14.1 MB of the iPhone app's
    27.5 MB on November 16, 2026, and the App Store's app is archived; the target's own STRIP_INSTALLED_PRODUCT=YES and
    STRIP_STYLE=all then apply, and the Mac app's Release settings in project.yml say the same)."""
    return ["xcodebuild", "build", "-project", "TextMouth.xcodeproj", "-target", TARGET, "-configuration", "Release",
            "-sdk", SDK, "-clonedSourcePackagesDirPath", f"{derived_data}/SourcePackages",
            f"SYMROOT={derived_data}/Build/Products", f"OBJROOT={derived_data}/Build/Intermediates.noindex",
            f"MODULE_CACHE_DIR={derived_data}/ModuleCache.noindex", *iphone_release.release_settings(profile=profile),
            "CODE_SIGNING_ALLOWED=NO", "LD_GENERATE_MAP_FILE=YES"]


def run_build(derived_data, limit_minutes, profile):
    """Runs the device build from the repository's root, with xcodebuild's output on this one's, and returns its exit
    status (124 when it outlived `limit_minutes` and was stopped)."""
    process = subprocess.Popen(build_command(derived_data, profile), cwd=ROOT)
    try:
        return process.wait(timeout=limit_minutes * 60)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()
        return 124


def absolute_derived_data(path):
    """`path` (a --derived-data argument) as an absolute path, a relative one taken from the folder the tool was run in:
    xcodebuild is given MODULE_CACHE_DIR, OBJROOT, and SYMROOT inside it, and resolves a relative one against its own
    working folders (a build service's bundle, a package checkout), where the build fails with "Permission denied"."""
    return os.path.abspath(path)


def exit_status(app_bytes, check):
    """The exit status for a measured app: 3 when `check` is asked and the app is over the strict limit, else 0 (a size
    between the limits only warns, in the report)."""
    return 3 if check and app_bytes > STRICT_LIMIT_MB * MEGABYTE else 0


def main(argv=None):
    """The command line: `measure`, `build`, or `--selftest`."""
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--selftest", action="store_true", help="run the tool's own tests and exit")
    sub = parser.add_subparsers(dest="command")
    measure = sub.add_parser("measure", help="measure a built .app")
    measure.add_argument("app")
    measure.add_argument("--ipa", action="store_true", help="also zip it as an .ipa and estimate the download")
    measure.add_argument("--ipa-out", help="keep the .ipa at this path (implies --ipa)")
    measure.add_argument("--link-map", help="a linker map to split the executable by library")
    measure.add_argument("--top", type=int, default=DEFAULT_TOP)
    measure.add_argument("--profile", choices=(size_settings.FULL, size_settings.LIGHT), default=None,
                         help="name the size-settings profile that built the app (light or full)")
    measure.add_argument("--json", action="store_true")
    measure.add_argument("--summary", action="store_true", help="print the lines a run's ios-summary.txt carries")
    measure.add_argument("--check", action="store_true", help="exit 3 when the app is over the strict limit")
    build = sub.add_parser("build", help="build the iPhone app for a device, then measure it")
    build.add_argument("--profile", choices=size_settings.PROFILES, default=size_settings.AUTO,
                       help="size settings to build with (default: full on GitHub Actions, light elsewhere)")
    build.add_argument("--derived-data", default=str(DEFAULT_DERIVED_DATA),
                       help="the build's derived data folder (default: build/ios-size-DerivedData of the repository)")
    build.add_argument("--limit-minutes", type=int, default=DEFAULT_BUILD_LIMIT_MINUTES)
    build.add_argument("--top", type=int, default=DEFAULT_TOP)
    build.add_argument("--json", action="store_true")
    build.add_argument("--summary", action="store_true", help="print the lines a run's ios-summary.txt carries")
    build.add_argument("--check", action="store_true", help="exit 3 when the app is over the strict limit")
    args = parser.parse_args(argv)
    if args.selftest:
        return selftest()
    if args.command == "build":
        profile = size_settings.resolved(args.profile)
        started = time.monotonic()
        args.derived_data = absolute_derived_data(args.derived_data)
        status = run_build(args.derived_data, args.limit_minutes, profile)
        if status != 0:
            print(f"iPhone app size: the device build failed (exit status {status}).", file=sys.stderr)
            return 1
        app = Path(args.derived_data) / "Build" / "Products" / PRODUCTS_FOLDER / APP_NAME
        result_args = dict(want_ipa=True, link_map=find_link_map(args.derived_data), top=args.top)
        label = "iPhone app"
        build_minutes = (time.monotonic() - started) / 60
    elif args.command == "measure":
        profile = args.profile
        app = Path(args.app)
        result_args = dict(want_ipa=args.ipa, ipa_out=args.ipa_out, link_map=args.link_map, top=args.top)
        label = "App"
        build_minutes = None
    else:
        parser.print_usage(sys.stderr)
        return 2
    if not app.is_dir():
        print(f"app-size: no app at {app}", file=sys.stderr)
        return 1
    result = measure_app(app, **result_args)
    if profile is not None:
        result["profile"] = profile
    if build_minutes is not None:
        result["build_minutes"] = round(build_minutes, 1)
    if args.json:
        print(json.dumps(result, indent=2))
    elif args.summary:
        print("\n".join(summary_lines(result, label)))
    else:
        print("\n".join(format_report(result, label)))
    return exit_status(result["app_bytes"], args.check)


# ---------------------------------------------------------------------------
# Self-tests: a made-up bundle in a temporary folder, no real build.
# ---------------------------------------------------------------------------

# A made-up linker map, in the shape Xcode's LD_GENERATE_MAP_FILE writes, of a full-LTO link: {products} stands for the
# folder of the static libraries, which the self-test writes. What each symbol tests is said beside it, after "<-", which
# the self-test cuts off.
SAMPLE_LINK_MAP = """# Path: /x/TextMouth
# Arch: arm64
# Object files:
[  0] linker synthesized
[  1] /x/Intermediates/TextMouth.build/Release-iphoneos/TextMouthiOS.build/Objects-normal/arm64/App.o
[  2] {products}/libmp3lame.a(util.o)
[  3] {products}/libmp3lame.a(vbrtag.o)
[  4] {products}/libTextMouthParsers.a(EPUB.o)
[  5] /x/Products/Release-iphoneos/cmark-gfm.o
[  6] /x/Intermediates/TextMouth.build/Release-iphoneos/TextMouthiOS.build/Objects-normal/arm64/TextMouth_lto.o
[  7] /x/SDKs/iPhoneOS.sdk/usr/lib/swift/libswiftCore.tbd
# Sections:
# Address\tSize    \tSegment\tSection
0x100000000\t0x00001000\t__TEXT\t__text
0x100001000\t0x00000100\t__TEXT\t__cstring
0x100004000\t0x00000040\t__DATA\t__data
0x100004040\t0x00000800\t__DATA\t__bss
# Symbols:
# Address\tSize    \tFile  Name
0x100000000\t0x00000100\t[  1] _main  <- the app's C entry point: the app's object's line
0x100000100\t0x00000200\t[  2] _lame_init  <- a C library: its file's name
0x100000300\t0x00000100\t[  3] _lame_tag
0x100000400\t0x00000080\t[  4] _$s16TextMouthParsers4BookV4openyyF  <- a Swift library: its module's name
0x100000400\t0x00000080\t[  4] _$s16TextMouthParsers4BookV4openyyFAlias  <- an alias at the same address: nothing
0x100000480\t0x00000060\t[  1] _$s16TextMouthParsers4BookV4openyyFSi_Tg5  <- a specialization in the app's object: Parsers
0x1000004E0\t0x00000020\t[  6] _$s9TextMouth5ShelfV5countSivg  <- link-time optimization's object, named for the app
0x100000500\t0x00000030\t[  6] _OUTLINED_FUNCTION_0  <- link-time optimization's object, no module
0x100000530\t0x00000010\t[  0] _stub_helper  <- the linker's own
0x100000540\t0x0000000C\t[  7] _swift_retain  <- a stub for a system library
0x10000054C\t0x00000040\t[  5] _cmark_parse  <- a Swift package's product
0x100000F00\t0x00000200\t[  1] _$sSS9TextMouthE4trimSSyF  <- runs past its section's end; an extension of String: the app
0x100001000\t0x00000020\t[  4] literal string: chapter  <- a string of a Swift library: its module's line
0x100003000\t0x00000010\t[  1] _gap  <- in no section: nothing
0x100004000\t0x00000040\t[  1] _$s9TextMouth7versionSSvp  <- data of the app
0x100004040\t0x00000700\t[  2] _lame_tables  <- zero-fill of a C library
0x100004740\t0x00000100\t[  4] _$s16TextMouthParsers5cacheSaySiGvp  <- zero-fill of a Swift library
# Dead Stripped Symbols:
#        \tSize    \tFile  Name
<<dead>>\t0x00099999\t[  1] _gone
"""


def write_archive(path, members):
    """Writes a static library at `path` holding `members`, a list of (name, bytes), as Apple's libtool lays one out: a
    name that fits the header's 16 characters in the header, a longer one as "#1/<length>" before the member's bytes,
    and each member padded to an even length."""
    with open(path, "wb") as handle:
        handle.write(ARCHIVE_MAGIC)
        for name, data in members:
            encoded = name.encode()
            short = len(encoded) <= 16 and " " not in name
            field, body = (name, data) if short else (f"#1/{len(encoded)}", encoded + data)
            handle.write(f"{field:<16}{0:<12}{0:<6}{0:<6}{644:<8}{len(body):<10}".encode() + ARCHIVE_HEADER_END + body
                         + (b"\n" if len(body) % 2 else b""))


def make_sample_bundle(folder):
    """Makes a made-up iPhone bundle in `folder`: a Mach-O executable of random bytes (which do not compress), a
    compressible text file, a symbolic link that must not count, and a file in a subfolder. Returns the bundle's path
    and the sizes of its regular files."""
    app = Path(folder) / APP_NAME
    (app / "Licenses" / "Lib").mkdir(parents=True)
    executable = b"\xcf\xfa\xed\xfe" + os.urandom(40_000)
    (app / "TextMouth").write_bytes(executable)
    (app / "Info.plist").write_bytes(b"<plist>" + b"abc" * 5_000 + b"</plist>")
    (app / "Licenses" / "Lib" / "LICENSE").write_bytes(b"licence text\n" * 100)
    os.symlink("Info.plist", app / "Link.plist")
    return app, {"TextMouth": len(executable), "Info.plist": 7 + 15_000 + 8, "Licenses/Lib/LICENSE": 1_300}


def selftest():
    """Checks the measuring on a made-up bundle. Returns 0 when every check holds, and prints each failure."""
    failures = []

    def check(condition, message):
        """Records `message` as a failure when `condition` is false."""
        if not condition:
            failures.append(message)

    with tempfile.TemporaryDirectory() as folder:
        app, sizes = make_sample_bundle(folder)
        total = sum(sizes.values())
        # (a) The app: the regular files' sizes added, the symbolic link not counted, as `find -type f` does.
        result = measure_app(app, want_ipa=True, link_map=None, top=2)
        check(result["app_bytes"] == total, f"app bytes {result['app_bytes']} is not {total}")
        check(result["file_count"] == 3, f"file count {result['file_count']} is not 3 (a link must not count)")
        # (d) The biggest files, biggest first, cut to `top`.
        check([path for path, _ in result["top_files"]] == ["TextMouth", "Info.plist"],
              f"top files were {result['top_files']}")
        # (b) The IPA: smaller than the app (the text compresses), and the file's real size when it is kept.
        kept = Path(folder) / "TextMouth.ipa"
        again = measure_app(app, ipa_out=kept)
        check(again["ipa_bytes"] == kept.stat().st_size, "the kept .ipa's size is not the one reported")
        check(again["ipa_bytes"] == result["ipa_bytes"], "an in-memory and a kept .ipa differ in size")
        check(result["ipa_bytes"] < result["app_bytes"] + 1_000, "the IPA is larger than the app plus its headers")
        with zipfile.ZipFile(kept) as archive:
            names = archive.namelist()
        check(f"Payload/{APP_NAME}/TextMouth" in names, f"the IPA's names are {names}")
        check(all(name.startswith(f"Payload/{APP_NAME}/") for name in names), "an entry is outside Payload/")
        # (c) The download: the executable counts at full size, so it is the IPA plus what its deflating saved.
        saved = sizes["TextMouth"] - next(compressed for name, compressed, _, _ in
                                          make_ipa(app, regular_files(app), io.BytesIO())[0]
                                          if name.endswith("/TextMouth"))
        check(result["store_bytes"] == result["ipa_bytes"] + saved, "the download estimate is not the IPA plus the executable's saving")
        check(result["macho_bytes"] == sizes["TextMouth"], "only the executable is Mach-O in the sample")
        # Mach-O detection: a thin magic, a fat one, a Java class, text, an empty file.
        probe = Path(folder) / "probe"
        for content, expected in ((b"\xcf\xfa\xed\xfe" + b"x" * 8, True),
                                  (b"\xca\xfe\xba\xbe\x00\x00\x00\x02rest", True),
                                  (b"\xca\xfe\xba\xbe\x00\x00\x00\x34rest", False),
                                  (b"hello world", False), (b"", False)):
            probe.write_bytes(content)
            check(is_macho(probe) == expected, f"is_macho({content[:8]!r}) is not {expected}")
        # The static libraries the sample map links: one of machine code and bitcode, whose names take both forms, beside
        # a symbol table that is neither; and one of bitcode alone.
        write_archive(Path(folder) / "libmp3lame.a", [("__.SYMDEF SORTED", b"\x08\x00\x00\x00table"),
                                                      ("util.o", b"\xcf\xfa\xed\xfe" + b"\x00" * 9),
                                                      ("a-long-member-name-vbrtag.o", BITCODE_MAGICS[1] + b"\x00" * 8)])
        write_archive(Path(folder) / "libTextMouthParsers.a", [("EPUB.o", BITCODE_MAGICS[0] + b"\x00" * 4)])
        map_text = "\n".join(re.sub(r"\s+<-.*$", "", line) for line in SAMPLE_LINK_MAP.format(products=folder).splitlines())
        map_file = Path(folder) / "map.txt"
        map_file.write_text(map_text)
        parsed = read_link_map(map_text)
        check(len(parsed.objects) == 8 and len(parsed.sections) == 4 and len(parsed.symbols) == 17
              and parsed.symbols[-1][3] == "_$s16TextMouthParsers5cacheSaySiGvp", f"the map was read as {parsed}")
        # Each symbol by the module its name gives, else by its object; an alias, a symbol in no section, and the bytes
        # past a section's end count nothing; zero-fill counts apart, not as bytes of the file.
        split = executable_by_module(parsed, "TextMouth")
        check(split.modules == [("libmp3lame.a", 0x300), ("TextMouth (the app)", 0x260), ("TextMouthParsers", 0x100),
                                ("cmark-gfm", 0x40), (LTO_OBJECT, 0x30), (LINKER_SYNTHESIZED, 0x10), (SYSTEM_STUBS, 0xC)],
              f"the modules were {split.modules}")
        check(split.zero_fill == [("libmp3lame.a", 0x700), ("TextMouthParsers", 0x100)], f"zero-fill was {split.zero_fill}")
        # The specialization in the app's object and the symbol of link-time optimization's object named for the app.
        check(split.moved_bytes == 0x60 + 0x20, f"moved bytes were {split.moved_bytes}")
        check(split.kept_bytes == 4_220, f"kept bytes were {split.kept_bytes}")
        check(lto_inputs(parsed) == [("libTextMouthParsers.a", 1, 0), ("libmp3lame.a", 1, 1)],
              f"the libraries' members were {lto_inputs(parsed)}")
        check(archive_member_kinds(map_file) == (0, 0) and archive_member_kinds(Path(folder) / "none.a") == (0, 0),
              "a file that is no static library has members")
        # A universal library, as the toolchain ships libclang_rt.ios.a, is read in its first slice that is a static
        # library: a slice of another kind is passed over, and bytes laid out like members after the slice don't count.
        thin = Path(folder) / "thin.a"
        write_archive(thin, [("a.o", b"\xcf\xfa\xed\xfe" + b"\x00" * 4), ("b.o", b"\xcf\xfa\xed\xfe" + b"\x00" * 4)])
        slices = [b"\xcf\xfa\xed\xfe" + b"\x00" * 12, thin.read_bytes(), thin.read_bytes()[len(ARCHIVE_MAGIC):]]
        entries, body, first = b"", b"", 8 + FAT_ARCH_SIZE * len(slices)
        for piece in slices:
            entries += bytes(8) + (first + len(body)).to_bytes(4, "big") + len(piece).to_bytes(4, "big") + bytes(4)
            body += piece
        universal = Path(folder) / "libclang_rt.ios.a"
        universal.write_bytes(FAT_MACHO_MAGIC + len(slices).to_bytes(4, "big") + entries + body)
        check(archive_member_kinds(universal) == (0, 2),
              f"a universal library's members were {archive_member_kinds(universal)}")
        with_map = measure_app(app, link_map=map_file)
        check(with_map["executable_bytes"] == sizes["TextMouth"], "the executable's size is not found by the app's name")
        # A Mac app keeps its executable in Contents/MacOS.
        mac_executable = Path(folder) / "Mac" / APP_NAME / "Contents" / "MacOS" / "TextMouth"
        mac_executable.parent.mkdir(parents=True)
        mac_executable.write_bytes(b"\xcf\xfa\xed\xfe" + b"\x00" * 96)
        check(measure_app(mac_executable.parents[2], link_map=map_file)["executable_bytes"] == 100,
              "the Mac app's executable is not found in Contents/MacOS")
        # The report names the sizes, the limits, and the modules, whose lines add up to the executable's size.
        report = format_report({**result, **with_map}, "iPhone app")
        text = "\n".join(report)
        check("iPhone app:" in text and f"within the {LIMIT_MB} MB limit" in text, f"report was {text}")
        check("libmp3lame.a" in text and "App Store download" in text, "report lacks a part")
        shares = [int(match.group(1).replace(",", "")) for line in report
                  if (match := re.match(r"^  [\d.]+%  [\d.]+ MB \(([\d,]+) bytes\)  ", line))]
        check(sum(shares) == sizes["TextMouth"] and f"({sizes['TextMouth'] - 1_772:,} bytes)  {NO_SYMBOL}" in text,
              f"the module lines do not add up to the executable's {sizes['TextMouth']:,} bytes: {report}")
        check("takes no bytes in the file: 0.0 MB (2,048 bytes): libmp3lame.a 0.0 MB (1,792 bytes); TextMouthParsers"
              in text and "their names give: 0.0 MB (128 bytes)." in text, f"the zero-fill or the moved bytes: {text}")
        # The old overcount accounted for: the kept symbols are the lines' bytes, the zero-fill, and the bytes given twice
        # (the alias), past a section's end, or in no section.
        check("add up to 0.0 MB (4,220 bytes): 0.0 MB (1,772 bytes) in the lines above, 0.0 MB (2,048 bytes) of zero-fill, "
              "and 0.0 MB (400 bytes) the map gives twice" in text, f"the kept symbols' line: {text}")
        check("LLVM bitcode in libTextMouthParsers.a, libmp3lame.a (1 of 2 members); libraries of machine code alone: "
              "none." in text, f"the link-time optimization line: {text}")
    # More symbols than the file holds (a zero-fill section the tool does not know) say so, rather than a share below zero.
    over = module_report({"modules": [("x", 10)], "zero_fill": [], "moved_bytes": 0, "kept_bytes": 10,
                          "executable_bytes": 4})
    check(any(TOO_MANY in line for line in over), f"an overfull split said {over}")
    # A library of machine code alone is named in the second list; one with both kinds stays with the bitcode.
    mixed = module_report({"modules": [], "zero_fill": [], "moved_bytes": 0, "kept_bytes": 0,
                           "lto_inputs": [("libA.a", 0, 3), ("libB.a", 2, 1)]})
    check(mixed[-1] == "Link-time optimization: LLVM bitcode in libB.a (2 of 3 members); libraries of machine code "
                       "alone: libA.a.", f"the link-time optimization line with a library of machine code: {mixed}")
    # The module a mangled name gives: a module in full, never the standard library's letter, a C name, or a cut name.
    for name, expected in (("_$s16TextMouthParsers4BookV", "TextMouthParsers"), ("$s9TextMouth3fooyyF", "TextMouth"),
                           ("_$sSS9TextMouthE4trimSSyF", None), ("_main", None), ("_$s99Short", None),
                           ("literal string: $s9TextMouth", None)):
        check(mangled_module(name) == expected, f"mangled_module({name!r}) is not {expected!r}")
    # What each kind of object is, as a link map names it.
    for path, expected in (("linker synthesized", "synthesized"), ("/x/T.build/Objects-normal/arm64/TextMouth_lto.o", "lto"),
                           ("/x/lto.o", "lto"), ("/x/ld-temp.o", "lto"), ("/x/T-lto-2.o", "lto"),
                           ("/x/lto.o.3", "lto"), ("/x/T.build/Objects-normal/arm64/Alto.o", "target"), ("/x/libA.a(lto.o)", "archive"),
                           ("/x/Products/Release-iphoneos/ZIPFoundation.o", "product"), ("/x/Foundation.tbd", "system"),
                           ("/x/UIKit.framework/UIKit", "system"), ("/x/T.build/Objects-normal/arm64/App.o", "target")):
        check(object_kind(path) == expected, f"object_kind({path!r}) is not {expected!r}")
    # The summary lines: three headlines, then details, each with its prefix.
    lines = summary_lines({**result, **with_map}, "iPhone app")
    check(len([line for line in lines if line.startswith(SUMMARY_PREFIX)]) == 3, f"headline lines were {lines}")
    check(all(line.startswith((SUMMARY_PREFIX, SUMMARY_DETAIL_PREFIX)) for line in lines), f"a line has no prefix: {lines}")
    check(any(line.startswith(SUMMARY_DETAIL_PREFIX) and "libmp3lame.a" in line for line in lines), "no library detail line")
    # Every size line names the build profile when one is given or carried in the measurement (TL90).
    for profile in (size_settings.LIGHT, size_settings.FULL):
        named = summary_lines({**result, **with_map}, "iPhone app", profile=profile)
        check(named[0].startswith(f"Size: iPhone app ({profile} build): "), f"{profile} app line was {named[0]}")
        check(named[1].startswith(f"Size: iPhone app ({profile} build) IPA: "), f"{profile} IPA line was {named[1]}")
        check(named[2].startswith(f"Size: iPhone app ({profile} build) App Store download, estimated"),
              f"{profile} download line was {named[2]}")
        from_result = format_report({**result, "profile": profile}, "iPhone app")
        check(from_result[0].startswith(f"iPhone app ({profile} build): "), f"{profile} from result was {from_result[0]}")
    # The limits' words.
    check(f"within the {LIMIT_MB} MB limit" == verdict(LIMIT_MB * MEGABYTE), "30 MB itself is within the limit")
    check(f"over the {LIMIT_MB} MB limit" in verdict(LIMIT_MB * MEGABYTE + 1), "30 MB and a byte is over the limit")
    check(f"over the strict {STRICT_LIMIT_MB} MB limit" == verdict(STRICT_LIMIT_MB * MEGABYTE + 1), "40 MB and a byte is over the strict limit")
    check(exit_status(STRICT_LIMIT_MB * MEGABYTE, True) == 0 and exit_status(STRICT_LIMIT_MB * MEGABYTE + 1, True) == 3
          and exit_status(STRICT_LIMIT_MB * MEGABYTE + 1, False) == 0 and exit_status((LIMIT_MB + 1) * MEGABYTE, True) == 0,
          "--check's status is 3 only above the strict limit")
    check(describe(18_453_210) == "18.5 MB (18,453,210 bytes)", f"describe gave {describe(18_453_210)}")
    # The build's argv: the device SDK, unsigned, a link map, the scheme.
    argv = build_command("/x/dd")
    check("MODULE_CACHE_DIR=/x/dd/ModuleCache.noindex" in argv and "DEPLOYMENT_POSTPROCESSING=YES" in argv and "SYMROOT=/x/dd/Build/Products" in argv and "OBJROOT=/x/dd/Build/Intermediates.noindex" in argv
          and "-derivedDataPath" not in argv and "iphoneos" in argv and "TextMouthiOS" in argv and "-scheme" not in argv and "ARCHS=arm64" in argv and "-destination" not in argv and "CODE_SIGNING_ALLOWED=NO" in argv and "LD_GENERATE_MAP_FILE=YES" in argv,
          f"build command was {argv}")
    # The derived data folder reaches xcodebuild absolute, whichever way it was given (a relative one failed `make ios-size`).
    check(DEFAULT_DERIVED_DATA.is_absolute() and absolute_derived_data(str(DEFAULT_DERIVED_DATA)) == str(DEFAULT_DERIVED_DATA),
          "the default derived data folder is not absolute")
    check(absolute_derived_data("build/ios-size-DerivedData") == os.path.join(os.getcwd(), "build", "ios-size-DerivedData"),
          "a relative --derived-data was not made absolute")
    relative_argv = build_command(absolute_derived_data("build/x"))
    check(all(os.path.isabs(part.split("=", 1)[1]) for part in relative_argv if part.startswith(("SYMROOT=", "OBJROOT=", "MODULE_CACHE_DIR=")))
          and os.path.isabs(relative_argv[relative_argv.index("-clonedSourcePackagesDirPath") + 1]),
          f"a build path stayed relative: {relative_argv}")
    # main() hands the build that absolute folder: a build that fails at once stands in for the real one, and records it.
    given = []
    real_run_build = globals()["run_build"]
    globals()["run_build"] = lambda derived_data, limit_minutes, profile: (given.append(derived_data), 1)[1]
    try:
        with contextlib.redirect_stderr(io.StringIO()):
            main(["build", "--derived-data", "build/x"])
            main(["build"])
    finally:
        globals()["run_build"] = real_run_build
    check(len(given) == 2 and all(os.path.isabs(path) for path in given) and given[1] == str(DEFAULT_DERIVED_DATA),
          f"main gave the build {given}, not absolute folders")
    # The limits are read from check.sh, which defines each once.
    check(limits_from_gate("readonly APP_SIZE_WARNING_MB=12\nreadonly APP_SIZE_LIMIT_MB=34\n") == (12, 34),
          "the limits were not read from a script's text")
    try:
        limits_from_gate("readonly APP_SIZE_WARNING_MB=12\n")
        check(False, "a script without the strict limit was accepted")
    except ValueError:
        pass
    check(limits_from_gate((ROOT / "Scripts" / "check.sh").read_text()) == (LIMIT_MB, STRICT_LIMIT_MB),
          "the limits here are not check.sh's")
    for failure in failures:
        print(f"app-size selftest FAILED: {failure}")
    if not failures:
        print("app-size selftest passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
