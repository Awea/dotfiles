#!/usr/bin/env bats
# Tests for the comment, squash and new-name rules in claude/CLAUDE.md.
# Run: bats claude/test/

rules="$BATS_TEST_DIRNAME/../CLAUDE.md"

@test "an agent matches the comment number and style of the file" {
  grep -qxF '# Code comments' "$rules"
  grep -qF -- '- Match the comments of the file: their number and their style. A file with few comments' "$rules"
  grep -qF 'gets few new comments. A query gets the comment style of the other queries of the repo.' "$rules"
  grep -qF -- '- Write a comment only for a reason that the code does not show. Do not repeat the code.' "$rules"
  grep -qF -- '- A comment tells what the code does now. Do not name the task, the card, the review or' "$rules"
  grep -qF 'the past change in it, for example "after the reorg". The commit message tells these.' "$rules"
}

@test "a squash is a fixup into the commit that added the code" {
  skill="$BATS_TEST_DIRNAME/../skills/branch-review/SKILL.md"
  grep -qF -- '- A squash puts each fix into the commit of the branch that added that code. Do not keep' "$skill"
  grep -qF 'the fixes as one new commit. A squash rule in the repo `CLAUDE.md` comes first.' "$skill"
  grep -qF -- '- Make each fix with `git commit --fixup=<commit>`. When a fix changes the code of 2' "$skill"
  grep -qF 'commits, make one fixup commit for each. Then run' "$skill"
  grep -qF '`GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash <base>`. After a conflict, run' "$skill"
  grep -qF '`GIT_EDITOR=true git rebase --continue`.' "$skill"
  grep -qF -- '- When the branch is already on the remote, push the squash with' "$skill"
  grep -qF '`git push --force-with-lease`. Never pull the old commits back.' "$skill"
}

@test "a push question lists the commits, also after a squash" {
  grep -qF 'short: the body is a list, or the PR style of the repo when it has one. When you ask for' "$rules"
  grep -qF 'a push, also after a squash, list the commits with `git log --oneline <base>..HEAD`.' "$rules"
  run grep -qF 'When you ask for a push with no PR' "$rules"
  [ "$status" -eq 1 ]
}

@test "a reply explains a new name and shows the set to pick from" {
  grep -qF -- '- Explain each name that the user did not use or see before. Explain it in the sentence' "$rules"
  grep -qF 'where it first appears: a tool, a skill, an ADR, a code name or a term of yours. For' "$rules"
  grep -qF -- '- When the user must pick items from a set, show the set in the same reply as a numbered' "$rules"
  grep -qF 'list: its items are the answer options. Do not ask "what to leave out?" with no list.' "$rules"
}
