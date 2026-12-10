#!/usr/bin/env bats
# Tests for the rules in claude/CLAUDE.md that prevent a permission question to the user.
# Run: bats claude/test/

rules="$BATS_TEST_DIRNAME/../CLAUDE.md"

@test "the fixes of the final review go to a reviewer before the push" {
  skill="$BATS_TEST_DIRNAME/../skills/branch-review/SKILL.md"
  grep -qF -- '- Before each push, review the new code that no reviewer saw, for example your fixes of' "$skill"
  grep -qF 'the findings of the final review. Send the commit range of that code to the same' "$skill"
  grep -qF 'range. Wait for its answer. Do this check also when the user did not ask for the review' "$skill"
  grep -qF 'findings, report them and ask the user before the push.' "$skill"
  run grep -qF 'Before a later push' "$skill"
  [ "$status" -eq 1 ]
}

@test "a push runs in a call of its own" {
  skill="$BATS_TEST_DIRNAME/../skills/branch-review/SKILL.md"
  grep -qF -- '- Push in a call of its own, with no git commit, merge, cherry-pick, revert or am in it.' "$skill"
  rex="$BATS_TEST_DIRNAME/../skills/rex-workflow/SKILL.md"
  grep -qF 'For a board worker in Renux, the board-orchestrator hook `guard.sh` checks that a' "$rex"
  grep -qF 'review saw the code of each push. When the push asks the user anyway (the ask policy),' "$rex"
  grep -qF 'it adds the review reason to that question. Else it refuses the push and tells you how' "$rex"
  run grep -qF 'branch policy' "$rules"
  [ "$status" -eq 1 ]
}

@test "a command does not remove its temporary files" {
  grep -qF -- '- Write the temporary files of a command to the scratchpad, not to `/tmp`, and leave' "$rules"
  grep -qF 'them there. Do not remove them with `rm` in the command. An `rm` of a path with a' "$rules"
  grep -qF 'variable, or in a command that Claude Code cannot parse, makes Claude Code ask the user.' "$rules"
}
