# fix-depth on fix/0622-depth

Read fix-wave.md beside this file and Q90, Q89, Q98.

1. Q90. Guard the remaining unsafe heading-link test before it can run on a developer Mac. Retain both fixtures and assert the guard as appropriate.
2. Q89 and Q98. Restore safe traversal of deeply nested NCC while preserving inline labels, hidden/ruby/whitespace semantics and the normal depth limit. Address the recursive HTML walk and the SwiftSoup ownerDocument lookup. Cover both regressions, use GitHub only for deep fixtures, and keep ordinary shallow checks. Own DAISY NCC, relevant reading helpers and tests. Leave EPUB-specific code and vendor code alone.
