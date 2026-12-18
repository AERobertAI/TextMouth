# TL84: a type-check retries once when any error is a module-cache failure (GPT-6.3 Astra)

Slug: `astra-tl83` (the same conversation as TL83). Issue: TL84 (`issuelib show TL84`), assigned to you.
Branch: `fix/tl84-typecheck-retry-any-stale-astra`, made for you from local `main`, in the same worktree path as TL83.

**The gap.** Your TL83 retry fires only when every error of a failed build is a module-cache failure. A stale module can also cause an ordinary-looking error: when the shared module was built from main's `TextMouthFFmpegSession.h`, a branch that calls B66's new `tmff_mpeg4_audio` also fails with "cannot find 'tmff_mpeg4_audio' in scope". b66check's iPhone check of b24e81ebf failed exactly so (board #9213), and nothing retried.

## Items (one commit each, with its tools tests)

1. Retry once when **any** error of the failed build is a module-cache failure (`runner_module_cache.cache_failure`), after emptying the caches as TL83 does. The retry's result is the verdict. A build with no cache failure is still never retried, and nothing is retried twice.
2. The summary still names the retry and its reason. Keep the census unchanged: a cache failure never excludes a test file.
3. Tests in `Scripts/agents/tests/test_typecheck.py`: a cache failure plus a "cannot find … in scope" error is retried; a real error alone is never retried; a second failure is reported with its errors. Undo the change and say which tests fail.

Change your TL83 tests that asserted "a mix of a real error and a cache failure is never retried": that is the rule this task replaces. Say so in your report.

## Stop

Tools tests (`python3 -I -B -m unittest discover -s Scripts/agents/tests`) all passing; merge main with `--no-ff`. No train and no type-check: it changes only Scripts/. Don't merge into main: the orchestrator merges it after today's gate B. End your turn with your report, at most 25 lines, with the documentation wording (edit no Markdown).
