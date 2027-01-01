# Orchestrator on fix/0622-safety

Follow fix-wave.md for the common rules and checks.
Use team/0622-audit together with the tracker assignments.
Keep changes in the named test files and any other legacy scenarios with the same problem.

1. Q94. Give empty results an ordinary XCTest failure before indexing them on Mac and iPhone.
2. Q95. Protect legacy scenarios against failed writes and absent shortcuts, checking the other compiled scenarios for equivalent traps.

Review the changed tests, verify them with the project's lints, quick checks and shared GitHub suite, and have fix-check-controls review the diff.
Inspect Q97 separately, without relaxing the shortcut assertion or introducing arbitrary waits.
