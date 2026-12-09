#!/usr/bin/env bats
# Tests for the Rex rules: the rex-workflow skill holds them, claude/CLAUDE.md points to it.
# Run: bats claude/test/

rules="$BATS_TEST_DIRNAME/../skills/rex-workflow/SKILL.md"
global="$BATS_TEST_DIRNAME/../CLAUDE.md"
review="$BATS_TEST_DIRNAME/../skills/review-loop/SKILL.md"

@test "the global rules point to the skill in a Rex terminal, and say what to do outside Rex" {
  grep -qF 'In a Rex terminal (`REX_BLOCK` set), load the `rex-workflow` skill' "$global"
  grep -qF 'Outside Rex, or before the skill is loaded, run a slow command' "$global"
  run grep -qF 'rex run -s' "$global"
  [ "$status" -eq 1 ]
}

@test "the skill names its cases in its description" {
  grep -qx 'name: rex-workflow' "$rules"
  grep -qE '^description: .*REX_BLOCK.*slow command.*pane below.*open a file' "$rules"
}

@test "the Rex block has the rex run line" {
  grep -qF 'rex run -s "$REX_SESSION" --focus=false --keep-open --interactive --label <n> --cwd <dir> --json -- ~/.bin/rex-starter "$REX_BLOCK" ~/.bin/when-free <cmd>' "$rules"
}

@test "the Rex block has the rex wait line" {
  grep -qF 'rex wait <block> --for 110s --json' "$rules"
}

@test "the Rex block has the rex capture line" {
  grep -qF 'rex capture -b <block> --trim | tail -40' "$rules"
}

@test "the Rex block has the rex block close line" {
  grep -qF 'rex block close <block>' "$rules"
}

@test "the Rex block has the rex-resource line" {
  grep -qF '~/.bin/rex-resource <n> <dir> -- <cmd>' "$rules"
}

@test "the Rex block has the reviewr-target line" {
  grep -qF '`~/.config/rex/bin/reviewr-target <worktree root>`.' "$review"
  run grep -qF 'reviewr-target <worktree root> <' "$review"
  [ "$status" -eq 1 ]
}

@test "the Rex block keeps the block ID, waits again, keeps shared resources, names tabs" {
  grep -qF 'not the label' "$rules"
  grep -qF 'On a time-out, wait again.' "$rules"
  grep -qF 'Do not close a shared resource' "$rules"
  grep -qF 'tab name' "$rules"
}

@test "no hc or herdr-app rule is left" {
  run grep -nE '`hc |hc (run|wait|read|label|get)|HC_TERMINAL_ID|herdr-app' "$rules"
  [ "$status" -eq 1 ]
}

@test "no rex rule uses --focus without =false" {
  run bash -c "grep -n 'rex run -' '$rules' | grep -v -- '--focus=false'"
  [ "$output" = "" ]
}

@test "the Rex block tells a time-out from the end of the command, names jobs, reads a resource" {
  grep -qF '{"exit_code":N,…}' "$rules"
  grep -qF 'A time-out prints no JSON' "$rules"
  grep -qF 'for example `shop323-test`, never `fix` or `test`' "$rules"
  grep -qF '`rex capture -s <session> -b <block> --trim | tail -40`. Do not close a shared resource.' "$rules"
}

@test "the reviewr bullets use the Renux condition" {
  grep -qF 'In Renux (`REX_BLOCK` set), run' "$review"
  grep -qF 'Outside Renux, give the worktree root and the short SHA of the base' "$review"
  grep -qF 'presses `B`, types the short SHA of the base commit' "$review"
}

@test "the skill writes the tab name of a job, and the pane rules of the global replies" {
  grep -qF -- '- Write the tab name of a job, not its block ID.' "$rules"
  grep -qF 'When the user must run commands, type them in the pane below.' "$rules"
  grep -qF 'A command that asks for a password also goes' "$rules"
  grep -qF 'In Rex, type it in the pane below (`rex-workflow` skill).' "$global"
  grep -qF 'When the user must run commands outside Rex, give all of them' "$global"
}

@test "the reviewr handoff is its own rule, for a user ask and for the end of the loop" {
  grep -qxF '## Reviewr handoff' "$review"
  grep -qF 'when the user asks to review it by hand' "$review"
  grep -qF 'Do not check out the branch and do not change your folder for it.' "$review"
  grep -qF 'ends, hand the branch to the user (see Reviewr handoff below).' "$review"
  run grep -qF 'Reviewr handoff' "$global"
  [ "$status" -eq 1 ]
}

@test "the Rex block has the rex-tab-name line" {
  grep -qF '~/.bin/rex-tab-name <branch>' "$rules"
  grep -qF 'A board worker skips it' "$rules"
}

@test "the Rex block has the rex-summary line" {
  grep -qF '~/.bin/rex-summary "<sentence>"' "$rules"
  grep -qF 'A subagent skips it' "$rules"
}

@test "the Rex block has the branches-open line" {
  grep -qF '~/.config/rex/bin/branches-open <repo>' "$rules"
}

@test "the Replies block writes a block ID as a renux block link" {
  grep -qF '[e0760707](renux://block/e0760707)' "$rules"
}

@test "the Rex block asks for the role of a resource or a job with --title" {
  grep -qF 'Give the role of a resource or a job with `--title <role>`' "$rules"
  grep -qF '`postgres :24931`' "$rules"
}
