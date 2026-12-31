# return-registration on fix/0622-return-registration

Read wave.md and Q87.
Begin from try/0622-wave1 at 2b30800bd.
Make a separate follow-up branch and stay on that base.

1. Inspect BookSettingsSheetTests and KeptCopiesSheetTests.
   Find a reliable and observable check of a sheet being registered for return.
   If the risk is real, cover the stale case and keep the existing focus checks.
   Use a small read-only test hook in VoiceOverFocus.swift if needed.
   Leave production behavior untouched.

Run the Mac quick check only, with --since 2b30800bd.
Provide repeated GitHub parts that exercise the affected methods and the original classes.
Keep the worktree and release your claims.
