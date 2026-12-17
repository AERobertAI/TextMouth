# DR32: take the iPhone text rules' check branch to ready (Sonnet)

Slug: `dr32train`. Issue: DR32 (`issuelib show DR32`), assigned to you.
**Your branch is an existing one:** `feature/dr32-iphone-text-rules-check`, tip **7748cc72c** (`git switch feature/dr32-iphone-text-rules-check`). Its old worktree was removed; nothing else has it checked out.

DR32 (pronunciation lexicon import and text rules on the iPhone) was built and checked on December 12 and 13. Its last train, 1213-0535, passed every class it asked for (Mac 10,891 tests, 0 failures; iPhone 4,396 tests, 3 interface failures in other branches' classes). It missed the December 13 gates and is now behind main by gates B1c and B2.

## Items

1. **Merge main** (`git merge --no-ff main`). Expect conflicts in `Scripts/agents/ios-class-times.json` (keep every class's entry from both sides; the file must stay valid JSON, sorted as main sorts it) and `TextMouth.xcodeproj/project.pbxproj` (take main's copy, then `make generate`). Settle any other conflict by keeping both sides' intent, and say what you chose.
2. **Q64's helper.** Gate B1c's Q64 replaced every `for _ in 0..<n where !ready()` wait in the iPhone interface tests with one shared `repeatUntil` helper and added a lint rule against new ones. If DR32's interface tests have such a loop, switch it to the helper (`make lint-tests` names any).
3. **Check and train.** `make typecheck-tests REF=<tip>`, `make typecheck-ios`, `make typecheck-ios-tests`, `make lint-tests`, the tools tests; then one train with `--areas phone --classes <DR32's classes, from the branch's own test files>` and `--ios-size`. Fix any failure in DR32's classes in one round and ask again.

## Read first

`AGENTS.md`; `common.md` (with the usage override: keep working until the API refuses you); `git log --oneline main..HEAD` for what the branch holds; its last result, `build/orchestrator/train/results/dr32train.md` in the main checkout.

## Report

At most 30 lines: the merge (conflicts and how you settled them), the new tip, the type-checks, the train's id and exact Executed lines (Mac and iPhone), the iPhone app's size, and whether every failure was outside DR32's classes. End with READY or NOT READY.
