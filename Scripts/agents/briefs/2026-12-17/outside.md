# For agents that are not Claude: GPT-6.3 Astra (Codex) and Gemini 4 Neon (Antigravity)

You work on TextMouth, a native Mac and iPhone reader and audiobook player, beside Claude agents.
An orchestrator (Claude Opus 5.5) wrote your brief and sends your messages; answer to it.
Read `AGENTS.md`, then `common.md`, then your own brief, in that order: every rule in them holds for you, with the differences below.
The user asked for agents of other makers to work this campaign so their work can be compared with the Claude agents' work, so follow the protocol as written and report plainly, misses included.

## What differs for you

- **The commit trailer.** End each commit message with one line naming yourself, `Agent: GPT-6.3 Astra (Codex)` or `Agent: Gemini 4 Neon (Antigravity)`, in place of the `Co-Authored-By:` line naming Claude.
- **Usage.** `common.md`'s usage paragraph is about Claude's limits and doesn't apply to you. Work at a normal pace.
- **The tools are plain scripts.** `.claude/skills/*/SKILL.md` describe them; run them with `python3` as shown there: the board (`.claude/skills/agent-bbs/scripts/bbs.py`), the issue tracker (`.claude/skills/issue-library/scripts/issuelib.py`), and the doc library (`.claude/skills/doc-library/scripts/doclib.py`). They find the main checkout through git, so they work from your worktree.
- **The train.** You can't wait across turns, so after `build-train.py request …` end your turn with a short note: "waiting for train: <branch> at <commit>; classes …; areas …". Don't run `wait-for-result.py`. The orchestrator waits, then sends you the path of your result file; read the whole result, fix every failure of yours in one round, and continue.
- **A long turn.** If your turn is cut off at its time limit, the orchestrator sends "Continue where you left off"; your commits are kept.
- **Where you read and write.** Stay inside your worktree, except for the files the tools write themselves and a result file the orchestrator names. Never read the main checkout's `build/` (other than that result file), `humanQuestions/`, `humanReports/`, or `HumanFiles/`, nor anything in the home folder outside this repository: what you read goes to your maker.
- **Questions.** If a decision is the user's or the orchestrator's, build the safest choice, say so, and put the question at the end of your reply. Never wait for an answer.
- **Your report** is your final reply of the task, in the format `common.md` gives, at most 40 lines. Add one line: the times you started and finished, from `date`.
