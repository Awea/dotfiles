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
  flat | grep -qF '`/ok` is not an answer of the user: keep the RESULT line unless the work changed.'
}

# The same worker took the branch of an open PR as not left.
@test "the ok skill lets the PR check decide on the branch of an open PR" {
  flat | grep -qF 'When the PR of that branch is open, step 4 tells if the branch is left.'
}

@test "the ok skill does not do the remaining work" {
  grep -qi 'do not rebase, push or merge' "$SKILL"
}
