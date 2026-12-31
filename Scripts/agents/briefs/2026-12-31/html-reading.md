# html-reading on fix/0622-html-reading

Read wave.md and FU146, under Search and reading.
Begin from try/0622-wave1 at 2b30800bd.
Make a separate follow-up branch and stay on that base.

1. Check which HTML import and search paths speak the fallback text of audio, video, noscript or template.
   Keep the rest of the page, including ruby base text, and exclude ruby pronunciation notes.
   Keep speech, search, navigation and formatted text offsets consistent across both apps.
   Cover the actual fault in realistic test fixtures in existing files and guard nearby behavior.
   If a format already handles an element correctly, leave that path alone.
   Report whether old caches need refreshing and any impact on existing books before any version bump.

Own only the relevant shared parsing, mapping and test files.
Use --since 2b30800bd for the quick check and prepare GitHub parts for both platforms.
Keep the worktree and release your claims.
