# TL83: an iPhone type-check retries once from empty module caches after a stale module (GPT-6.3 Astra)

Slug: `astra-tl83`. Issue: TL83 (`issuelib show TL83`), assigned to you.
Branch: `fix/tl83-typecheck-stale-module-astra`, made for you from local `main`.

**The problem.** `Scripts/ios/typecheck.py` unpacks each ref with `git archive | tar -x`, so its files carry their commit's time. Its shared incremental build folder for iPhone tests checks (`build/typecheck/ios-tests/spm`) keeps the explicit precompiled modules of the last check. A ref whose C header is older than another ref's module then fails: "file '…/TextMouthFFmpegSession.h' has been modified since the module file … needs to be rebuilt". Its summary says "did not finish, and no error in its log was recognized". Three agents hit it this morning (board #9155, #9156, #9157).

## Items (one commit each, with its tools tests)

1. **Retry once.** When a check's build fails and every error is a module-cache failure, empty that build folder's module caches and build once more. A module-cache failure is any kind `Scripts/agents/runner_module_cache.py`'s `cache_failure` names; call `stale_cache_only` or `cache_failure`, never a copy. Use the cache folders `runner_module_cache` lists (its `SwiftExplicitPrecompiledModules`, `ModuleCache.noindex` and the rest). A second failure of any kind is the result, with no third build. The summary says when a retry happened and why.
2. **Name the line.** A failure that stays a cache failure is reported with its line ("has been modified since the module file …"), never as "no error in its log was recognized".
3. **Tests** in `Scripts/agents/tests/test_typecheck.py`, with stand-in logs and no real build:
   - a cache failure, then a passing retry;
   - two cache failures, reported with the line;
   - a real compile error, never retried;
   - a mix of a real error and a cache failure, never retried.

   Each test fails with its fix undone: say how you checked.

Don't unpack with `tar -m`: it would make every check rebuild everything.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL83`; `Scripts/ios/typecheck.py` (its build call and `summarize`); `Scripts/agents/runner_module_cache.py`; how `Scripts/agents/run-ios-build.py` uses it; `Scripts/agents/tests/test_typecheck.py`.

## Stop

Run the tools tests: `python3 -I -B -m unittest discover -s Scripts/agents/tests`, all passing. Then merge main with `--no-ff`. This task has no train and no type-check: it changes only Scripts/. End your turn with your report, at most 30 lines, with the documentation wording for `docs/developer/` (edit no Markdown).
