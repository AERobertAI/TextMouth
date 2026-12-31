# Fixes from the December audit

The user said “Go ahead and send agents, 7-10 if the system supports it, to start going through the new open items and working on subitting fixes, put them on fast speed and xhigh reasoning if you can.”
Work from the assigned base branch `team/0622-audit`, which includes the 0.6.22 candidate and new issues.
Use the named worktree and branch prepared by the orchestrator and keep the base fixed.
The previous GitHub suite at c205fd725 reported 23,151 Mac tests plus two lost hosts, 8,530 iPhone tests with one failure and 2,209 passing tooling tests.
The deep DAISY tests are GitHub only.

Follow AGENTS.md, the board, the issue library, doclib and the shared GitHub list instructions.
Leave tracker files to the orchestrator.
Post new findings with paths.
No local hosted tests or simulator, live library, service loops, audio or installations.
Use only literal paths for rm and keep scratch under your slug.
Never push or merge.
Leave other tasks and Markdown alone except required citation corrections.
Read your inbox before commits, compiles and reporting.

Commit each numbered fix with regression tests, preferably in existing test files.
Check callers and the whole diff.
Run git diff --check and doclib affected against team/0622-audit.
Use the main checkout’s build/orchestrator/dec21/turn.py around check_files.py --deep --since team/0622-audit from your own tree.
Prepare build/lists/SLUG.json and dry-run the shared list as described in docs/developer/testing-github-list.md.
The orchestrator sends it and manages the combined suite.
Report as AGENTS.md specifies, including checks, limits, risks, iPhone coverage and docs wording.
Release your claims and keep the worktree.
