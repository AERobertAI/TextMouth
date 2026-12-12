# Check parity's docs branch, and finish it (Opus, Markdown only)

Slug: `paritycheck`. Issue: DOC04 (`issuelib show DOC04`; assigned to `parity`, whose work you check).
Branch: make `docs/iphone-parity-check` from **docs/iphone-parity** at 55674ae0c (`git switch -c docs/iphone-parity-check 55674ae0c`), then merge main (the commit your launch message names) with `--no-ff`. You build nothing and run no train.

## What parity did

`parity` (Opus) audited every Mac feature the iPhone lacks, with the reason for each, in `research/IPHONE-PARITY-2026-12-11.md`, and made 33 user pages and `docs/architecture/platforms.md` say what the iPhone does (DOC04): 25 commits, Markdown only. Its report is `<main checkout>/build/orchestrator/dec11/parity-report.md`; read it first.
The user's rule behind it (December 11): "if something is not added to the IOS port for the changelog the reason must be explained why it wasn't done. if the reason is the agent hadn't got to it, please hold the release until feature parody is met on both platforms for the feature."
Since then the orchestrator filed issues for the gaps that had none, on main: FR84 to FR94, Q61, and B64 (`issuelib show` each).
One correction to parity's report: `dr13` and `dr29` did not run tonight; their briefs wait for next week, so nobody else edits `reads-pages-and-limits.md` or `editing-audio.md` tonight.

## Items (one commit per page or small group)

1. **Check every changed line against the code**, page by page (`git diff main...docs/iphone-parity`): each "the iPhone has" or "the iPhone doesn't", each quoted refusal or interface line (find it in its `…Wording` enum), each menu or button name as VoiceOver says it, each path and type. Fix what is wrong on your branch; list each fix in the report.
2. **Check the audit's reasons:** each "platform" gap cites Apple's documentation or an SDK header that says what the audit says (read the header in Xcode's SDK, `$(xcode-select -p)`); each "the user's decision" quotes the user's words from `humanQuestions/`, `Issues/`, or `research/`. A reason you can't confirm becomes "not built yet" or is marked as the audit's reading.
3. **Markers for the new issues:** each section that describes a gap now tracked by FR84 to FR94, Q61, or B64 gets `status: incomplete` and those issues in its marker (`docs/agents/writing-docs.md`, Section markers); the audit names each gap's issue too.
4. **The changelog:** add to `docs/user/changelog.md`, in each 0.6.x item parity listed, the one sentence that says what the iPhone does (parity's report, "The 0.6.x changelog items that don't mention the iPhone"), after checking each against the code. The orchestrator asked for this; edit nothing else in the changelog.
5. **The pages parity left unreviewed:** `speed-and-memory`, `this-macs-folders`, `config-json`, and `reads-pages-and-limits`: add what the iPhone does where they lack it.

## Rules

- Read `AGENTS.md`, `docs/agents/writing-docs.md`, and `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; checking is work the user allows after 95% is used too).
- Run `make lint-docs` and `python3 -I -B .claude/skills/doc-library/scripts/doclib.py check` before each commit.
- Name each part of the app by what VoiceOver says for it. No Mac-specific path in a tracked file. Stage named files only; never push or merge; never use AskUserQuestion.
- Never read the user's library; edit no code; if you find a bug in the code, report it with its file and line.

## Report

At most 50 lines: the branch, its tip, the commits; the fixes by page, with what was wrong; the reasons you changed or marked; the changelog sentences added; code bugs found; what you could not verify.
