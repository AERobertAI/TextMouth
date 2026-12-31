# docs-reading on docs/0622-reading

Start from try/0622-wave1.
Read the notes for the affected work, then check the current wording against the code.
Edit only the pages under docs/ and their indexes, one commit per topic.

1. Document FU146's search and transcript changes where a reader and a developer need them.
2. Document B390's multiple authors and the related EPUB fixes B393 and B394.
   Cover refresh, sorting, search, compact rows, full lists, export, command line and the limits on editing.
3. Document the sync and protection changes B395 and B397 and the picture cache check B392.
4. Describe the return test change for Q84 where it matters to people writing tests.

Follow the writing guide, doclib affected, doclib check, make lint-docs and git diff --check.
Report all checks and unresolved facts.
This is a documentation pass with no build or issue edits.
