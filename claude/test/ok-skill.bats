#!/usr/bin/env bats
# Tests for the ok skill (claude/skills/ok/SKILL.md) and its link. /ok closes a board
# worker when no work is left.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SKILL="$REPO/claude/skills/ok/SKILL.md"

# The skill text on one line, so that a phrase can wrap.
flat() { tr -s ' \n' ' ' <"$SKILL"; }

@test "make links the ok skill" {
  run make -n -C "$REPO" PWD="$REPO" HOME="$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR/.claude/skills/ok"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ln -s $REPO/claude/skills/ok $BATS_TEST_TMPDIR/.claude/skills/ok"* ]]
}

@test "the links target holds the ok skill" {
  grep -q '^links:.*\$(HOME)/\.claude/skills/ok\b' "$REPO/Makefile"
}

@test "the ok skill is user-invoked" {
  grep -qx 'name: ok' "$SKILL"
  grep -qx 'disable-model-invocation: true' "$SKILL"
}

# A worker claude has an allow rule only for dispatch.sh tell.
@test "the ok skill allows dispatch.sh left" {
  grep -qx 'allowed-tools: Bash(bash ~/.claude/skills/board-orchestrator/dispatch.sh left)' "$SKILL"
  grep -qF '`bash ~/.claude/skills/board-orchestrator/dispatch.sh left`' "$SKILL"
}

@test "the ok skill asks Close anyway?" {
  grep -qF 'Close anyway?' "$SKILL"
}

# The worker allow rule for tell has the absolute path of the first prompt: a command with
# ~ does not match it, and Claude asks for a permission.
@test "the ok skill closes with the exact close command of the first prompt" {
  grep -qF 'run the close command of your first prompt, exactly as it is' "$SKILL"
  run grep -F 'dispatch.sh tell' "$SKILL"
  [ "$status" -eq 1 ]
}

@test "the ok skill keeps an open PR only when the report has a follow-up" {
  flat | grep -qF 'except when the report has a follow-up task for that PR under `## Vault changes`.'
}

# On 2026-11-27, /ok closed a worker with RESULT: WAITS FOR USER and two open PRs: that
# report made the open PRs not left.
@test "the ok skill counts a report that waits for the user as left" {
  flat | grep -qF 'starts with `RESULT: WAITS FOR USER`, the user must act. It is left'
  run grep -F 'The card then stays open' "$SKILL"
  [ "$status" -eq 1 ]
}

# A worker can take /ok as an answer of the user and write RESULT: DONE in the report.
@test "the ok skill keeps the RESULT line of the report" {
  flat | grep -qF '`/ok` with no words is not an answer of the user: keep the RESULT line unless the work changed.'
}

# The same worker took the branch of an open PR as not left.
@test "the ok skill lets the PR check decide on the branch of an open PR" {
  flat | grep -qF 'When the PR of that branch is open, step 4 tells if the branch is left.'
}

@test "the ok skill with no words does not do the remaining work" {
  flat | grep -qF 'With no words, do not do the remaining work: do not rebase, push or merge.'
}

# /ok WORDS: the words answer the last questions, and the worker closes when the work of
# the answer is done.
@test "the ok skill takes words after /ok" {
  grep -qx 'argument-hint: "\[answer to your last questions\]"' "$SKILL"
  grep -qF '$ARGUMENTS' "$SKILL"
}

@test "the words of /ok answer the open questions, then the checks run" {
  flat | grep -qF 'The words are the answer of the user to the questions of your last text that have no answer.'
  flat | grep -qF 'When the work of the answer is done, do steps 2 to 8 with no new `/ok`.'
}

@test "the words of /ok keep the rules of the worker and wait for a long job" {
  flat | grep -qF 'with all the rules of your first prompt and of CLAUDE.md'
  flat | grep -qF 'Keep the close for the end of that work.'
}

@test "a new question or a no to the close stops the close of /ok WORDS" {
  flat | grep -qF 'When the work asks the user a new question, ask it, end your turn and do not close.'
  flat | grep -qF 'When the words tell you not to close, do not close.'
}

# The first prompt of a worker runs steps 2 to 6 for a relayed close (dispatch.sh): the
# answer of /ok WORDS stays out of these steps.
@test "steps 2 to 6 of the ok skill stay the checks of a relayed close" {
  grep -q '^2\. Make the report current\.' "$SKILL"
  grep -q '^3\. Run `bash ~/.claude/skills/board-orchestrator/dispatch.sh left`' "$SKILL"
  grep -q '^6\. Check this conversation\.' "$SKILL"
}
