# author-edit on fix/0622-author-edit

Read wave.md beside this brief, with feature/0622-author-list as your base.
Do not merge or rebase any other branch.

1. Resolve B394 in the EPUB writers on both platforms.
   An explicit edit to the current single name changes the first author, leaving coauthors in order.
   Clearing the author must read back as no author, as in the library.
   Preserve unrelated contributors, narrators, roles, refinements and sort names, and the title-only behavior in B393.
   Check ordinary creators, meta credits and author contributors, with tests of both writers and rereading.
   If a proposed edit would touch unrelated metadata, report the precise limit and avoid a lossy transformation.

Confine changes to the EPUB parser and package editor and their tests.
Run the deep quick check with --since 7f9e2579f, then prepare the GitHub parts.
The orchestrator handles the library model, the interface, and the actual GitHub run.
