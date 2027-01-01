# Orchestrator on fix/0622-map

Follow fix-wave.md for common rules and checks.
Use fix/0622-spine with the tracker assignments.

1. B483. Refresh the formatted document map made by a reader that missed a chapter.
   Read the same EPUB with its old map present, then check the recovered chapter against the map on disk.
   Keep saved reading text and the book itself intact.

Change FormattedBookSource.swift and FormattedBookSourceTests.swift.
Have fix-check-parsing review the change with B442.
