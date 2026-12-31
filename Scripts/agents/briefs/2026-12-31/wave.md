# Work on 0.6.22

The user asked us to “run checkers on all there work and use the GitHub setup to test.”
The pause has ended for these assignments.
The last full Mac run had 23,125 tests, 303 skipped and no failures.

Use your named worktree and branch from `try/0622-wave1`.
Follow AGENTS.md and the board.
Read the issue, the relevant pages via doclib, and docs/developer/testing-github-list.md.
Stay within your task's files, leave other agents' changes and issue files alone, and post findings with a path.
Never read or copy the live library.
Use a literal path for every rm, alone in its call.
Use existing test files where possible.
Commit each numbered task separately with its tests.
Before reporting check the wave tip, run git diff --check and doclib affected, then check the changed sources through the main checkout's build/orchestrator/dec21/turn.py with check_files.py --deep, macos only for Q84.
Run no app or simulator on this Mac.
Write build/lists/SLUG.json with targeted tests, check it with mac-list.py send --dry-run, and leave sending to the orchestrator.
Report as in AGENTS.md, including what was never run, docs wording and outstanding risks.
