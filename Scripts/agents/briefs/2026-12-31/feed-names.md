# feed-names on feature/0622-feed-names

Read wave.md beside this brief and B390.
Start from try/0622-wave1 at eedfe664f and stay on that base.

1. Preserve the individual authors of feed items where the source gives separate names.
   Cover Atom, JSON Feed and repeated RSS names where applicable.
   Keep the joined field compatible where callers still expect it.
2. Carry the individual names into library books on both platforms, using the existing author list.
   Keep hand edits and one name that holds a comma.
   Check a refresh and a new item, including parser tests and at least one import test in existing files.

Own the feed parsers, feed import code and related tests.
Do not edit core book types, sync, other formats or shared localization.
Report hooks needed, any limits on older downloads and proposed wording for the docs.
Run the quick check with --since eedfe664f and prepare the GitHub parts.
Use fixtures, no network or live library.
