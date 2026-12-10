#!/usr/bin/env bats
# Tests for the size of claude/CLAUDE.md and for the skills that hold its case rules.
# Each session and each subagent loads the global CLAUDE.md. A rule for one case goes to
# a skill, which the model loads only in that case.
# Run: bats claude/test/

rules="$BATS_TEST_DIRNAME/../CLAUDE.md"
skills="$BATS_TEST_DIRNAME/../skills"

@test "the global CLAUDE.md stays under 15,000 B" {
  size=$(($(wc -c <"$rules")))
  echo "claude/CLAUDE.md: $size B"
  [ "$size" -lt 15000 ]
}

@test "each moved block has its skill and its pointer" {
  for s in rex-workflow review-loop live-data branch-review; do
    [ -f "$skills/$s/SKILL.md" ]
    grep -q "^name: $s\$" "$skills/$s/SKILL.md"
    grep -q '^description: ' "$skills/$s/SKILL.md"
    grep -qF "\`$s\` skill" "$rules"
  done
}

@test "no pointer to a moved section is left" {
  run grep -nE '\(see (Rex|Reviewr handoff)\)|^## (Rex|Reviewr handoff)$' "$rules"
  [ "$status" -eq 1 ]
}

@test "make links links each moved skill" {
  for s in rex-workflow review-loop live-data branch-review; do
    grep -qF "\$(HOME)/.claude/skills/$s " "$BATS_TEST_DIRNAME/../../Makefile"
    grep -qF "\$(HOME)/.claude/skills/$s:" "$BATS_TEST_DIRNAME/../../Makefile"
  done
}

@test "the live-data skill holds the board-ro, Loki, AppSignal and Aiven rules, the global rules keep forge-find" {
  skill="$skills/live-data/SKILL.md"
  grep -qF 'board-ro sql <db> "<query>"' "$skill"
  grep -qF 'Before you claim that a query or a data rule works' "$skill"
  grep -qF 'Loki: count the lines with `count_over_time` first.' "$skill"
  grep -qF 'Aiven `aiven_service_metrics_fetch`' "$skill"
  grep -qF 'Agents only read a shared database' "$skill"
  run grep -qE 'board-ro (sql|list|tzkt|nomad)|count_over_time|aiven_service' "$rules"
  [ "$status" -eq 1 ]
  grep -qF '~/.bin/forge-find [-s all] [-t pulls] <words>' "$rules"
  grep -qF '~/.bin/forge-pr create -t <title> -F <body file>' "$rules"
}

@test "the superpowers rules sit in the using-superpowers override, not in the global rules" {
  override="$BATS_TEST_DIRNAME/../plugin-overrides/superpowers/skills/using-superpowers/SKILL.md"
  grep -qxF '## Our rules for the superpowers skills' "$override"
  grep -qF 'Never commit a spec or a plan.' "$override"
  grep -qF 'run `~/.bin/self-compact "<focus>"` before you execute' "$override"
  grep -qF 'After native execution, the final whole-branch review' "$override"
  run grep -qE '^## Superpowers$|^# Plugins$|self-compact' "$rules"
  [ "$status" -eq 1 ]
}

@test "the moves keep each rule that applies outside the moved case" {
  grep -qF 'not `gh pr create --draft`' "$rules"
  grep -qF '`io-top --watch`' "$rules"
  grep -qF 'idle dev servers' "$rules"
  grep -qF 'before you claim or push a query or a data rule' "$rules"
  grep -qF 'replaces the Final Review of executing-plans. Start one `reviewer`' \
    "$BATS_TEST_DIRNAME/../plugin-overrides/superpowers/skills/using-superpowers/SKILL.md"
}

@test "the branch-review skill holds the review, fixup and push steps, the global rules keep the duty" {
  skill="$skills/branch-review/SKILL.md"
  grep -qF 'Resume a reviewer at most 2 times with `SendMessage`.' "$skill"
  grep -qF -- '- A small range has 200 inserted and deleted lines or less, the sum of the 2 numbers of' "$skill"
  grep -qF 'This review is the final whole-branch review of a superpowers skill.' "$skill"
  grep -qF 'Skip the review when no new code exists since the last review' "$skill"
  grep -qF -- '- Make each fix with `git commit --fixup=<commit>`.' "$skill"
  grep -qF '`git push --force-with-lease`. Never pull the old commits back.' "$skill"
  grep -qF -- '- Push in a call of its own, with no git commit, merge, cherry-pick, revert or am in it.' "$skill"
  run grep -qE 'Resume a reviewer|A small range has|--fixup|--force-with-lease|Push in a call of its own' "$rules"
  [ "$status" -eq 1 ]
  run grep -qF 'Resume a reviewer at most 2 times' "$skills/review-loop/SKILL.md"
  [ "$status" -eq 1 ]
  grep -qF -- '- Run a final whole-branch review once for each branch, before its first push or merge,' "$rules"
  grep -qF 'Load the `branch-review` skill before a' "$rules"
  override="$BATS_TEST_DIRNAME/../plugin-overrides/superpowers/skills/using-superpowers/SKILL.md"
  grep -qF 'the final whole-branch review of the `branch-review` skill' "$override"
}
