"""swift_package.py: what a script that runs swiftc on the project's own files must pass for its modules, read
from project.yml so that it is written once (R108).

Since the modules refactor (R108, M3) TextMouth's modules declare `package` types and members. A compile sees
them only in the project's package: swiftc's `-package-name`, set to what every target is built with, project.yml's
SWIFT_PACKAGE_NAME. And a source that imports one of the modules (`import TextMouthBase`) links that module's
static library, with the libraries of the modules below it, which it may reach through it: the modules in the
order TEXTMOUTH_MODULES_LOAD loads them, lowest first.

Used by Scripts/l10n/verify_packs.py, Scripts/test/markup-stack-proof.py, and Scripts/test/kf8-fuzz/build-reader.py,
each of which compiles a few of the project's files with swiftc itself. Python 3 standard library only.
"""
import re
from pathlib import Path

# The repository: this file is Scripts/swift_package.py.
ROOT = Path(__file__).resolve().parent.parent
PROJECT = ROOT / "project.yml"

# A Swift import of a module as a whole line, attributes such as @testable allowed.
IMPORT = re.compile(r"^[ \t]*(?:@\w+[ \t]+)*import[ \t]+(\w+)[ \t]*$", re.MULTILINE)


def _setting(name, project):
    """The value of the build setting `name` in `project`, or exit naming the setting it lacks."""
    match = re.search(rf"^[ \t]*{name}:[ \t]*(.+?)[ \t]*$", Path(project).read_text(encoding="utf-8"), re.MULTILINE)
    if not match:
        raise SystemExit(f"swift_package: {project} sets no {name}")
    return match.group(1).strip('"')


def package_name(project=PROJECT):
    """SWIFT_PACKAGE_NAME: the package every target of the project is compiled in."""
    return _setting("SWIFT_PACKAGE_NAME", project)


def package_flags(project=PROJECT):
    """The swiftc arguments that compile files in the project's package, so they see its `package` declarations."""
    return ["-package-name", package_name(project)]


def modules(project=PROJECT):
    """The project's own modules, lowest first, as TEXTMOUTH_MODULES_LOAD loads them."""
    return re.findall(r"lib(\w+)\.a", _setting("TEXTMOUTH_MODULES_LOAD", project))


def imported_modules(sources, project=PROJECT):
    """The project's modules that any of `sources` imports, lowest first."""
    imported = set()
    for source in sources:
        imported.update(IMPORT.findall(Path(source).read_text(encoding="utf-8")))
    return [module for module in modules(project) if module in imported]


def libraries(sources, products, project=PROJECT):
    """The static libraries in the folder `products` that a compile of `sources` links: the highest module they
    import and every module below it, which it may reach, lowest first. None when they import none."""
    order = modules(project)
    imported = imported_modules(sources, project)
    if not imported:
        return []
    highest = order.index(imported[-1])
    return [Path(products) / f"lib{module}.a" for module in order[:highest + 1]]
