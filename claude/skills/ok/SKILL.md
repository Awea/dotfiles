---
name: ok
description: Close this board worker when no work is left. Check the report, git, the PR and the open questions first. With words, answer the last questions with them first.
argument-hint: "[answer to your last questions]"
disable-model-invocation: true
allowed-tools: Bash(bash ~/.claude/skills/board-orchestrator/dispatch.sh left)
---

The user typed `/ok`: the user thinks that the work of this board worker is finished.
Check that no work is left, then ask the orchestrator to close this worker.

The words that the user typed after `/ok`, empty when there are none: «$ARGUMENTS»

- With no words, do not do the remaining work: do not rebase, push or merge. Do steps 1
  to 8.
- With words, do step 1, then "Answer first" below, then steps 2 to 8.

## Answer first

- The words are the answer of the user to the questions of your last text that have no
  answer. A number picks the option with that number. When no question waits for an
  answer, the words are an instruction of the user.
- When the words answer yes to "Close anyway?", run the close command of step 7 and end
  your turn. When the words tell you not to close, do not close.
- Do the work that the answer asks, with all the rules of your first prompt and of
  CLAUDE.md: the review before a push, the push policy, the report. This work can take
  more than one turn, for example a wait for a reviewer or a CI job. Keep the close for
  the end of that work.
- When the work asks the user a new question, ask it, end your turn and do not close.
- When the work of the answer is done, do steps 2 to 8 with no new `/ok`. The words are
  an answer of the user: in step 2, write the report again when the work changed.

## Checks

1. Run `echo "$BOARD_ROLE"`. When it is not `worker`, write
   "/ok works only in a board worker." and stop.
2. Make the report current. Your first prompt gives the report path and the command that
   sends it. When there is no report, or the work changed after the last report (a
   commit, a push, a PR, an answer of the user), write the full report again and send it.
   `/ok` with no words is not an answer of the user: keep the RESULT line unless the work
   changed.
3. Run `bash ~/.claude/skills/board-orchestrator/dispatch.sh left`. Exit 0: git has no
   left work. Exit 3: each line is a left thing. Another exit: tell the user the error
   and stop.
   - `uncommitted: <worktree>`: changes that are not committed.
   - `branch: <branch> of <repo>` or `detached: <worktree>`: commits that the default
     branch does not have. When the forge shows the PR of that branch as merged (a
     squash merge), it is not left. When the PR of that branch is open, step 4 tells if
     the branch is left.
   - `report: none`: step 2 failed. It is left.
4. Check each PR of this work on the forge. An open PR is left, except when the report
   has a follow-up task for that PR under `## Vault changes`.
5. Read the first line of the report. When the report starts with
   `RESULT: WAITS FOR USER`, the user must act. It is left, also when step 3 and step 4
   find nothing. In step 8, its line tells what the user must do, from the report. When
   the report starts with `RESULT: WAITS FOR AGENT`, the CI or another worker has not
   answered yet. It is left too.
6. Check this conversation. These are left:
   - a question to the user that has no answer
   - a background command, a job or a reviewer agent that still runs
7. When nothing is left, run the close command of your first prompt, exactly as it is
   written there ("When the user tells you to close, run: ..."). Its allow rule has that
   exact form. Then end your turn with no text.
8. When something is left, write one line for each left thing. Then end your turn with
   this question alone on its last line: Close anyway?
   - On a yes, run the close command of step 7 and end your turn.
   - On another answer, do what the user says. Do not close.
