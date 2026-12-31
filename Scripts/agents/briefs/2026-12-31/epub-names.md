# epub-names on fix/0622-epub-names

Read wave.md beside this brief.
B390 begins with the user's EPUB of thirteen authors.

1. In the EPUB parser and NamedDetails, carry every author, in order, through both metadata reads in both apps.
   Expose `package var authors: [String]?` on NamedDetails for the complete list when there are multiple names.
   Keep the old author field as the first and preserve old decoding and fallback behavior.
   Respect roles and refinements, ignore placeholders and duplicates, and keep names containing commas whole.
   Test mixed roles, untyped creators, fallback sources and the thirteen names in existing parser tests.

Leave the app models, search, display, refresh and persistence to the orchestrator.
Check that an ordinary edit to the title leaves the other creators intact.
Report any issue with writing back.
