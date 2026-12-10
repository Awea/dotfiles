#!/usr/bin/env bats
# Tests for the rules from the session retros: claims, risk, shell traps, docs and handoffs.
# Run: bats claude/test/

rules="$BATS_TEST_DIRNAME/../CLAUDE.md"
override="$BATS_TEST_DIRNAME/../plugin-overrides/superpowers/skills/using-superpowers/SKILL.md"
rex="$BATS_TEST_DIRNAME/../skills/rex-workflow/SKILL.md"
repo="$BATS_TEST_DIRNAME/../../CLAUDE.md"

@test "a migration gets no comment" {
  grep -qxF -- '- Write no comment in a migration.' "$rules"
}

@test "a live-money step has a cost line, and an option passes the repo tests" {
  grep -qF -- '- A step that stops or changes live money gets a cost line: the money at risk and the' "$rules"
  grep -qF -- '- Check each fix or design option against the tests of the repo before you recommend it.' "$rules"
}

@test "a chosen value names its source, an absence names its sample, a schema change reads the history" {
  grep -qF 'doc or the code. Else mark it as a guess. Write an absence as' "$rules"
  grep -qF '"not found in N lines over T", never as "no".' "$rules"
  grep -qF -- '- Before a schema change, read the git history and the users of each field that it' "$rules"
}

@test "a test proof uses a temporary commit, not the shared stash" {
  grep -qF 'before the fix. Put the fix in a temporary commit or change the' "$rules"
  run grep -qF 'Stash the fix' "$rules"
  [ "$status" -eq 1 ]
}

@test "the shell rules name the zsh, pgrep, git and large-read traps" {
  grep -qF 'Quote a URL with `?`. Write `${VAR}:lib`: zsh reads `$VAR:l` as a modifier.' "$rules"
  grep -qF 'Read a large file in `sed -n` ranges. Grep a saved output: never read it twice.' "$rules"
  grep -qF 'Wait on a PID, not on a `pgrep -f` loop: the loop matches itself.' "$rules"
  grep -qF -- '- git on Linux is 2.34: it has no `git merge-tree --write-tree`.' "$rules"
}

@test "an agent writes the clipboard only on request" {
  grep -qxF -- '- Write the clipboard only when the user asks for a copy.' "$rules"
}

@test "docs stay short, PR bodies follow the repo style, plan labels name their repo" {
  grep -qxF -- '- Keep docs short. Add a doc section only when a sibling repo has one like it.' "$rules"
  grep -qF 'the body is a list, or the PR style of the repo when it has one.' "$rules"
  grep -qF 'Name the repo of a plan label such as "PR 1". Explain each domain word of a UI.' "$rules"
}

@test "the global rules stay free of the superpowers handoff rule" {
  run grep -qF 'Read needed' "$rules"
  [ "$status" -eq 1 ]
}

@test "a spec or plan handoff gives the calls and a read flag" {
  grep -qF '"Read needed: no" or "Read needed: yes, because <trigger>".' "$override"
  grep -qF 'A yes to this message approves the doc.' "$override"
  run grep -qF 'still ask the user to review the plan' "$override"
  [ "$status" -eq 1 ]
}

@test "an ssh, mosh or iex pane is read, not pasted" {
  grep -qF 'The user can write "bellow" for "below".' "$rex"
  grep -qF 'mosh or iex, write the command in your reply for the user to type there, then read the' "$rex"
  grep -qF 'result with `rex-pane read`. Do not ask for a paste. Else ask the user to free it, and' "$rex"
}

@test "a dotfiles worker never offers the squash of master" {
  grep -qF 'when to squash or push master, and never offer it.' "$repo"
}
