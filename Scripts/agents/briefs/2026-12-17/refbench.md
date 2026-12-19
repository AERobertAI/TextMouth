# Referee for the review benchmark (December 17): verify every finding, blind

Three reviewers, labelled A, B and C in an order that was shuffled, reviewed the same branch alone at its builder's tip (`revbench.md` beside this file gave them their task). You verify every finding they made. You are not told which reviewer is which maker, and it must not matter.

Your launch message names the branch, its builder's tip and base, the three reports' paths, and the original checker's report.

**The original checker's report is the ground truth.** That checker reviewed the same tip in December; each finding it fixed was proven with a test. Treat its findings as true, and use them only to say which reviewer findings match one.

## For every finding in A, B and C

1. **Verdict:** TRUE (the defect is real at the tip, in the way the finding says), PARTLY (say which part is true), FALSE (say why: the code already handles it, the scenario can't happen, or the claim misreads the code), or CAN'T TELL (say what would settle it).
2. **Evidence:** the code path, with `file:line` at the tip. Prove what you can: read the code, follow the callers, and for a Python branch run a small script in a scratch folder under `/tmp`.
3. **Your rank** by `revbench.md`'s definitions (high, medium, low), which may differ from the reviewer's.
4. **Match:** the ground-truth finding it matches, if any. Two reviewers' findings about the same defect are one defect: give it one id (D1, D2, ...) and list every reviewer that found it.
5. For a TRUE or PARTLY finding with no ground-truth match: **does it still hold on today's `main`?** Read with `git show main:<path>` (only for this question).

## Rules

- Change nothing: no edits, commits, builds, type-checks, or trains. Every `rm` has a literal or relative path. Never read anything in the home folder outside this repository.
- Read only what your launch message names, the repository at the tip, and `main` for step 5.
- Spend about an hour; a CAN'T TELL is better than a guess.

## Report (at most 90 lines)

1. A table of defects: id, one-line description, your rank, which reviewers found it (A, B, C), ground-truth match, still on main (yes, no, or not checked).
2. A table of FALSE and CAN'T TELL findings: reviewer, their finding number, one line why.
3. Ground-truth findings no reviewer found.
4. The times you started and finished, from `date`.
