# author-sync on fix/0622-author-sync

Follow wave.md beside this brief, with feature/0622-author-list as your base.
Do not rebase or merge another branch into it.

1. Fix B395 for the shared author list.
   Keep the old single author value as the first name.
   Carry the optional list held in BookDetails.authors through sync, including to a new placeholder.
   Check older records, unreadable details, hand edits and clearing or retiring protected details.
   Add projection and apply tests using existing files.
   Keep all changes within sync and its tests, and report where another layer needs help.

Use the quick check with --since 7f9e2579f and both platforms.
Leave the GitHub list for the orchestrator.
Report any part of the design that could cause a loss of names or reveal a protected book's details.
