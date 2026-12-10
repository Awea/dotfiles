#!/usr/bin/env bats
# Tests for the retro skill (claude/skills/retro/SKILL.md) and its link.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SKILL="$REPO/claude/skills/retro/SKILL.md"

@test "make links the retro skill" {
  run make -n -C "$REPO" PWD="$REPO" HOME="$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR/.claude/skills/retro"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ln -s $REPO/claude/skills/retro $BATS_TEST_TMPDIR/.claude/skills/retro"* ]]
}

@test "the links target holds the retro skill" {
  grep -q '^links:.*\$(HOME)/\.claude/skills/retro\b' "$REPO/Makefile"
}

@test "the retro skill is user-invoked and gives its source" {
  grep -qx 'disable-model-invocation: true' "$SKILL"
  grep -q '^<!-- Source: https://github.com/mattpocock/skills/blob/[0-9a-f]\{40\}/skills/engineering/retro/SKILL.md (MIT, Matt Pocock) -->' "$SKILL"
}

# writing-for-agents is user-invoked here, so the Skill tool cannot load it.
@test "retro reads the writing-for-agents guide as a file" {
  grep -q 'Read `~/.claude/skills/writing-for-agents/SKILL.md`' "$SKILL"
  run grep -q 'Call the Skill tool with `writing-for-agents`' "$SKILL"
  [ "$status" -eq 1 ]
}

# The retros of 11-26 to 12-04 gave cards that cost $771 (retro of 2026-12-06).
@test "retro runs at most once in 7 days and writes the file that the check finds" {
  grep -q 'ls ~/.local/state/board-orchestrator-hc/retro-\*.md' "$SKILL"
  grep -q 'less than 7 days before today' "$SKILL"
  grep -q 'read the "Not carded" list of the newest retro file' "$SKILL"
  grep -q 'Write the retro to `~/.local/state/board-orchestrator-hc/retro-YYYY-MM-DD-<topic>.md`' "$SKILL"
}

@test "retro ranks by gain and proposes at most 5 cards, one for the small fixes" {
  grep -q 'in order of gain' "$SKILL"
  grep -q 'at most 5 cards' "$SKILL"
  grep -q 'one card for all the small fixes' "$SKILL"
  grep -qF 'The global `CLAUDE.md` must stay under 15,000 B' "$SKILL"
  run grep -q 'in order of severity' "$SKILL"
  [ "$status" -eq 1 ]
}
