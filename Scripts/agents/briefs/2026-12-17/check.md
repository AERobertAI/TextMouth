# Checker (Opus): check and fix one built branch before its merge

Your launch message names your slug (`<name>check`), the branch you check and its tip, its builder's brief and report, its issues, and the train areas. **Your branch:** `git switch -c <branch>-check <tip>`, then check `git log -1`.
You are the user's rule of November 26: every branch is checked by a reviewer that fixes what it finds before it merges.

## Your task

1. **Check the builder's claims.** Read its brief and its report: is every item of the brief done, and does each test prove what it names?
2. **Review as a checker,** ranking each finding high (a crash, data loss, a wrong result a person meets, a security hole), medium (a real bug in a narrower case, or a test that cannot fail), or low. Look hardest at what the builder's brief named; then at edge cases, the iPhone half (`common.md`), what VoiceOver and braille read, interface lines left unlocalized, and lean code: repeated code and slow algorithms, with their sizes in lines. Mark each finding **builder's** (in this branch's change) or **pre-existing** (there before it).
3. **Break-proofs,** in a scratch copy: undo each fix and confirm its tests fail for that reason. A test that would crash or trap runs only on GitHub (`common.md`); where only the hosted app can show a break, prove it by reading and say so.
4. **Fix** every high and medium finding of the builder's on your branch, each with its test, one commit each; fix a small low one or list it. A pre-existing finding you don't fix becomes a line in your report for the orchestrator to file.
5. **Docs** the builder listed or missed (`doclib affected`).

Judge the work, not its maker: the commits may name the agent that built them (Claude, GPT-6.3 Astra, or Gemini 4 Neon). The user asked for a comparison of makers, so your counts below matter: never soften or sharpen a finding for who made it.

## Verification, if you change code

As `common.md` says: `make typecheck-tests REF=<commit>` (and the iPhone type-checks for shared code), `make lint-tests`, `make lint-docs` if you touched docs, the tools tests, and one train with the builder's classes and yours (`--areas` from your launch message). A branch that changes only `Scripts/` needs no train.

## Read first

`AGENTS.md`; `common.md` beside this file; the builder's brief and report; `issuelib show <issues>`.

## Report (at most 40 lines)

1. First line: whether you changed code, and which files.
2. **Counts:** the builder's findings by rank (high, medium, low), then the pre-existing ones; whether every item of the builder's brief was done.
3. Each finding: its rank, builder's or pre-existing, its place (`file:line`), and what you did (fixed in `<commit>`, or listed).
4. The break-proofs.
5. Each train's id and its exact Executed lines (Mac and iPhone), or the tools tests' counts.
6. What you left for the merge, and your branch's tip.
