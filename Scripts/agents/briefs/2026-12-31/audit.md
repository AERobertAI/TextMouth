# December 31 read-only audit

The user requested Astra 6.3 at Max for a full audit of issues, oversights, gaps and size opportunities, "with out fixing them yet".
Review c205fd725, the combined candidate under test, including existing code outside this wave.
Follow AGENTS.md, read the architecture and the pertinent docs and tracker.
Register on the board by worktree name as an independent reviewer.
Do not change code, tracked files, the tracker or other people's work.
Write your report only to the ignored main checkout's build/orchestrator/dec31/audit/SLUG.md.
Use one entry per distinct root cause with a short title, impact, priority, platforms, exact code references, evidence, reproducer or manual trace, tests checked, verification limits and any existing issue IDs.
For size, separate actual shipped bytes, source sizes, memory and disk use.
Quantify with evidence and state the cost of the change.
Check falsifying cases and duplicates.
List coverage, any sampling, unresolved areas and unconfirmed leads separately.
Report findings promptly on the board and flag any iPhone gap to the orchestrator.
The orchestrator opens all issues and compiles the final report.
