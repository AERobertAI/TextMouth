#!/usr/bin/env python3
"""The probe app-sizes with the full size settings, those of `make install` and the release candidate (TL124, FR128).

Link-time optimization drops what nothing in the app names, so this is where an action of Shortcuts can vanish from the
program and stay in the app's metadata. Run as a shared-list mac-tests program, on a GitHub Actions runner only:
`python3 -I -B Scripts/agents/probes/app-sizes-full/run.py OUT MINUTES`.
"""
import importlib.util
import sys
from pathlib import Path

sys.dont_write_bytecode = True
SPEC = importlib.util.spec_from_file_location("app_sizes", Path(__file__).resolve().parents[1] / "app-sizes" / "run.py")
app_sizes = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(app_sizes)

if __name__ == "__main__":
    sys.exit(app_sizes.main(sys.argv[1:], profile="full"))
