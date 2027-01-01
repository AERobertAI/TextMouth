#!/usr/bin/env python3
"""install-app.py: puts a new app in an installed one's place. The old app stays until the new one is there whole (TL137).

`make install` runs it. It copies the new app beside the installed one, under a hidden name that isn't an app's, and then
lets the two change places in one step. So a copy that fails (a full disk, say) or is stopped costs nothing, and there is no
moment without an app. What is under the hidden name afterwards, half a copy or the old app, is removed; if the script
itself was killed, the next run removes it.

Usage: python3 -I -B Scripts/install-app.py NEW INSTALLED
  NEW         the app to install, such as build/TextMouth.app
  INSTALLED   where it goes, such as /Applications/TextMouth.app

Exit status: 0 when INSTALLED is the new app; 1 when it is what it was before, with the reason; 2 for a usage error.
Python 3 standard library only.
"""
import ctypes
import os
import signal
import subprocess
import sys
from pathlib import Path

# renamex_np's flag that exchanges two paths of one volume in one step (rename(2)); APFS, the system's own, can do it.
RENAME_SWAP = 0x2


def swap(one, other):
    """Exchanges what is at the paths `one` and `other` in one step, or raises OSError and changes nothing."""
    library = ctypes.CDLL(None, use_errno=True)
    if library.renamex_np(os.fsencode(one), os.fsencode(other), RENAME_SWAP):
        number = ctypes.get_errno()
        raise OSError(number, os.strerror(number))


def install(new, installed):
    """Puts a copy of the app `new` at `installed`; raises OSError or CalledProcessError when it can't, with the app that
    was at `installed` still there."""
    # On the same volume, or the two could not change places. Without .app in its name, nothing takes it for an app.
    staged = installed.with_name(f".{installed.stem}.installing")
    remove_staged = ["rm", "-rf", str(staged)]
    # What a killed run left must be gone, or cp would copy into it.
    subprocess.run(remove_staged, check=True)
    try:
        subprocess.run(["cp", "-R", str(new), str(staged)], check=True)
        if os.path.lexists(installed):
            swap(staged, installed)
        else:
            staged.rename(installed)
    finally:
        # Half a copy, or the old app. Neither may outlive a second Ctrl-C; one that stays costs room until the next
        # install, and fails nothing.
        signal.signal(signal.SIGINT, signal.SIG_IGN)
        subprocess.run(remove_staged, check=False)


def main(argv):
    """Installs as the command line says, and returns the exit status."""
    if len(argv) != 2 or not all(argv):
        print("usage: install-app.py NEW INSTALLED", file=sys.stderr)
        return 2
    new, installed = map(Path, argv)
    there = os.path.lexists(installed)
    try:
        install(new, installed)
    except (OSError, subprocess.CalledProcessError, KeyboardInterrupt) as error:
        reason = "it was interrupted" if isinstance(error, KeyboardInterrupt) else str(error)
        kept = "The app that was there still is" if there else "Nothing was installed"
        print(f"install-app: could not install {installed}: {reason}. {kept}.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
