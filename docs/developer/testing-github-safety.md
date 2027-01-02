# Tests on GitHub Actions: safety
<!-- id: tests-github-safety-page; keys: workflow safety, read-only token, TestBuild; src: -->

Part of [Tests on GitHub Actions](testing-github.md).

## Safety
<!-- id: safety; keys: security, permissions, token, secrets, pull request, fork, pinned actions, refspec; src: Scripts/agents/github_run.py, .github/workflows/test-build.yml, .github/workflows/tests.yml, .github/workflows/check.yml, .github/actions/setup-xcode/action.yml, .github/actions/next-part/action.yml, Scripts/agents/tests/test_workflow.py, Scripts/agents/tests/test_github_run.py -->

The workflow reads the repository and nothing else: a read-only token, no secrets, GitHub's own actions pinned to commit hashes, and a trigger of a push to `TestBuild` alone, so a pull request or a fork starts no job.
`Scripts/agents/github_run.py` pushes only `<commit>:refs/heads/TestBuild` (with `--no-follow-tags`, so no tag goes with it), builds that refspec from a constant, makes the commit from tracked files with git's plumbing, and checks before it pushes:
- that no object the push would send, in the tip's tree or in the history behind it that origin does not have, has a path under `build/`, `humanQuestions/`, or `humanReports/` (names are read NUL-separated, so quoted ones are checked too);
- that, once `test-build.yml` is on origin's main (it is, so the guard is on), the tree's `.github/workflows/` and `.github/actions/` are the same as main's, so a merged branch cannot widen the workflow's permissions or add a step; and
- that origin's push URL is this repository's.

`.github/workflows/check.yml` (`make check`) runs for pushes to `main` and for pull requests, and not for `TestBuild`; a test keeps it so.
The workflow tests (`Scripts/agents/tests/test_workflow.py`) pin these rules for the four files (`test-build.yml`, the shared `tests.yml`, and the local actions `setup-xcode` and `next-part`) and for the jobs `check.yml` calls them with:
- that `tests.yml` has no concurrency group of its own (one could cancel the caller's runs),
- that `check.yml` is in a group that is not `test-build`,
- that the request given as an input reaches a job only through the environment, and
- that every action is GitHub's own and pinned to a hash (in `check.yml` too).

Workflow changes can be proved on `TestBuild` only for what `test-build.yml` shares with `check.yml`; the gate job, the `older` job and the call from `check.yml` itself run only for a push to main or a pull request.
The program of the `older` job (`Scripts/agents/probes/older-mac/run.py`) can also be tried as a program of a shared list, on the newest macOS: without an app it builds one.

The tests of all of this are in `Scripts/agents/tests`: the fake `gh`, the bare throwaway repository used as the push target, and the pretend clock mean none reaches GitHub or waits.
