#!/usr/bin/env bats
# Tests for the reviewer agent type (claude/agents/reviewer.md) and its link.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
AGENT="$REPO/claude/agents/reviewer.md"

# frontmatter: the lines between the first two --- lines of the agent file
frontmatter() { awk '/^---$/ { n++; next } n == 1' "$AGENT"; }

@test "make links the reviewer agent" {
  run make -n -C "$REPO" PWD="$REPO" HOME="$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR/.claude/agents/reviewer.md"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ln -s $REPO/claude/agents/reviewer.md $BATS_TEST_TMPDIR/.claude/agents/reviewer.md"* ]]
}

@test "the links target holds the reviewer agent" {
  grep -q '^links:.*\$(HOME)/\.claude/agents/reviewer\.md' "$REPO/Makefile"
}

@test "the reviewer agent has its model, effort and read-only tools" {
  run frontmatter
  [ "$status" -eq 0 ]
  grep -qx 'name: reviewer' <<<"$output"
  grep -qx 'model: opus' <<<"$output"
  grep -qx 'effort: high' <<<"$output"
  tools=$(grep '^tools:' <<<"$output")
  for t in Read Grep Glob Bash; do [[ "$tools" == *"$t"* ]] || return 1; done
  for t in Edit Write NotebookEdit; do [[ "$tools" != *"$t"* ]] || return 1; done
}

@test "the reviewer writes no findings only when nothing is open" {
  grep -q 'When no old finding is open and you have no new finding, write only `no findings`' "$AGENT"
  grep -q 'The main agent can reject a finding with a reason' "$AGENT"
}

@test "the global rules keep the final review and point to the review-loop skill" {
  rules="$REPO/claude/CLAUDE.md"
  skill="$REPO/claude/skills/review-loop/SKILL.md"
  grep -q 'Run a final whole-branch review once for each branch' "$rules"
  grep -q 'This review is the final whole-branch review of a superpowers skill.' "$REPO/claude/skills/branch-review/SKILL.md"
  grep -qF 'Load the `review-loop` skill' "$rules"
  run grep -qE 'Run the (review loop|Fable review) only when' "$rules"
  [ "$status" -eq 1 ]
  grep -q '^description: .*When the user asks for the review loop, send each new range' "$AGENT"
  grep -qx 'name: review-loop' "$skill"
  grep -qE '^description: .*review loop.*Fable review.*by hand' "$skill"
  grep -q 'Run the review loop only when the user asks for it' "$skill"
  grep -q 'send the rejected findings with their reasons' "$skill"
  grep -q 'Run the Fable review only when the user asks for it' "$skill"
  run grep -q 'replaces the final whole-branch review of a superpowers skill' "$rules"
  [ "$status" -eq 1 ]
  run grep -q 'in the same turn as the work' "$rules"
  [ "$status" -eq 1 ]
}

@test "the reviewer reads the coding standards of the repo" {
  grep -q '(`CLAUDE.md`, `AGENTS.md`, `CODING_STANDARDS.md`)' "$AGENT"
  grep -q '`CODING_STANDARDS.md` holds the rules that only a review can check: enforce each one' "$AGENT"
}

@test "the reviewer runs each new test on the code before the fix" {
  grep -q 'Run each new test on the code before the fix' "$AGENT"
  grep -q 'git worktree add --detach' "$AGENT"
  grep -q 'git worktree remove --force' "$AGENT"
  grep -q 'A new test that passes on the code before the fix cannot fail' "$AGENT"
  grep -q 'Run each new test of that range on the code before its fix' "$AGENT"
  grep -q 'and you remove it before you report' "$AGENT"
  grep -q 'Run the 4 steps in one Bash call' "$AGENT"
  grep -qF 'wt=$(mktemp -d) && git worktree add --detach' "$AGENT"
}

@test "the reviewer compares each new mechanism with the codebase and cites each rule" {
  grep -q 'For each new mechanism of the range, find how the codebase and its dependencies' "$AGENT"
  grep -q 'grep them in the main checkout' "$AGENT"
  grep -q 'a guard that no caller needs' "$AGENT"
  grep -q 'also gives the `path:line` of the existing pattern' "$AGENT"
  grep -q '`CODING_STANDARDS.md:line` of the rule' "$AGENT"
}

@test "native execution runs no review per task" {
  rules="$REPO/claude/CLAUDE.md"
  grep -qF 'execution, run no review per task: the final review and the review before each push' "$rules"
  run grep -qF 'after the per-task reviews' "$rules"
  [ "$status" -eq 1 ]
}

@test "a reviewer of a small range runs at medium effort" {
  rules="$REPO/claude/CLAUDE.md"
  skill="$REPO/claude/skills/branch-review/SKILL.md"
  grep -qF '`medium` for a `reviewer` of a small range (see the' "$rules"
  grep -qF '  `branch-review` skill).' "$rules"
  grep -qF -- '- A small range has 200 inserted and deleted lines or less, the sum of the 2 numbers of' "$skill"
  grep -qF '`git diff --shortstat <range>`. Pass `effort: "medium"` to a new `reviewer` of a small' "$skill"
  grep -qF '200 inserted and deleted lines or less, the sum of the 2 numbers of' "$AGENT"
  grep -qF '## A small range' "$AGENT"
  grep -qF 'For a small range, grep the repo in step 3, not its dependencies, and do not tell in the' "$AGENT"
}

@test "a new reviewer of a small range runs on Sonnet, the final review on Opus" {
  skill="$REPO/claude/skills/branch-review/SKILL.md"
  grep -qF -- '- Pass `model: "sonnet"` to a new `reviewer` of a small range, except to the final' "$skill"
  grep -qF 'whole-branch review. Else pass no model: the reviewer file sets Opus.' "$skill"
}

@test "the reviewer checks that each claim of the range names its source" {
  grep -q 'a number, a cause or a state in a doc, a comment or a commit message with no source' "$AGENT"
  grep -q 'a guess written as a fact, or a link to a file' "$AGENT"
  grep -q 'Give the proof of each finding' "$AGENT"
  grep -q 'Write a finding that you did not prove as a guess' "$AGENT"
}
